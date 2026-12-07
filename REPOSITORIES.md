# Repositories

**All database access goes through `app/repository/`.** Repositories wrap `supabase-py` (PostgREST) and translate rows into Pydantic models.

There is no ORM, no session, and no unit-of-work. Each method executes one PostgREST request.

> **Current blocker:** `app/repository/__init__.py:4` still imports `CustomerRepository` from the **deleted** `customer_repo.py`. Because every module imports repositories through the package `__init__`, this single line prevents the entire app from importing. See [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

## 1. `BaseRepository`

**File:** `app/repository/base_repo.py`

```python
T = TypeVar("T", bound=BaseModel)   # read model
C = TypeVar("C", bound=BaseModel)   # create model
U = TypeVar("U", bound=BaseModel)   # update model

class BaseRepository(Generic[T, C, U]):
    def __init__(self, supabase, table_name, model_class, pk_field="id"):
        self.table = supabase.table(table_name)
        self.model_class = model_class
        self.pk_field = pk_field
```

### Contract

| Method | Signature | Behavior |
|---|---|---|
| `get_all` | `() -> list[T]` | `select("*")`; validates every row |
| `get_by_id` | `(id: UUID \| str \| int) -> T \| None` | `select("*").eq(pk_field, id)`; returns `None` if empty |
| `get_where` | `(field, value) -> list[T]` | `select("*").eq(field, value)`; used for composite/associative reads |
| `create` | `(data: C) -> T` | `model_dump(mode="json")` → `insert` → validates `data[0]` |
| `update` | `(id, data: U) -> list[dict]` | `model_dump(exclude_none=True)` → `update().eq(pk, id)`; returns raw rows |
| `delete` | `(id) -> list[dict]` | `delete().eq(pk, id)`; returns raw rows |
| `validate_existence` | `(result: APIResponse) -> bool` | Raises `RuntimeError` if `count is None`, else `count > 0` |

### Design notes

- **Generic typing** prevents `model_dump` being called on an untyped object.
- **`exclude_none=True` on update** means a `None` field cannot clear a column to `NULL`. It also means "not provided" and "explicit null" are indistinguishable.
- **`create` assumes one row is returned.** If PostgREST returns `[]` (e.g., RLS blocks the insert), `result[0]` raises `IndexError`.
- **`update` returns raw data**, not models. Endpoints do `updated_records[0]`; an empty list raises `IndexError` before the endpoint's "if not updated_records" guard.
- **No pagination, ordering, or filtering** beyond `get_where`.
- **No transaction support.** Multi-table writes are composed in services with no rollback.
- **`self.table` is a request builder** stored on the instance. Each method starts a new query, so this is safe in `supabase-py` v2, but it couples the repo to a specific client implementation.

---

## 2. Repository inventory

| Repository | Table | `pk_field` | Models |
|---|---|---|---|
| ~~`CustomerRepository`~~ | ~~`customers`~~ | ~~`cust_id`~~ | **Deleted**; stale import in `repository/__init__.py` |
| `ProductRepository` | `products` | `prod_id` | `Product`, `ProductCreate`, `ProductUpdate` |
| `InventoryRepository` | `inventory` | `inv_id` | `Inventory`, `InventoryCreate`, `InventoryUpdate` |
| `BOMRepository` | `bom` | `bom_id` | `Bom`, `BomCreate`, `BomUpdate` |
| `OrderRepository` | `orders` | `ord_id` | `Order`, `OrderCreate`, `OrderUpdate` |
| `CartRepository` | `cart` | `cust_id` ⚠️ | `Cart`, `CartCreate`, `CartUpdate` |
| `FulfillmentRepository` | `fulfillment` | `fulfillment_id` | `Fulfillment*` |
| `DeliveryRepository` | `delivery` | `fulfillment_id` | `Delivery*` |
| `PickUpRepository` | `pick_up` | `fulfillment_id` | `PickUp*` |
| `GCashRepository` | `gcash_payments` | `ord_id` | `GCashPayment*` |
| `RiderRepository` | `rider` | `rider_id` | `Rider*` |
| `StaffRepository` | `staff` | `staff_id` | `Staff*` |

---

## 3. `CustomerRepository` — removed

**File:** `app/repository/customer_repo.py` — ❌ **deleted** with the kiosk pivot.

There is no customer repository anymore. The table is gone, the DTOs are gone, and `/api/customers` routes are gone. Its old methods (`get_by_email`, `get_by_phone`, `is_email_taken`, `is_phone_registered`, `is_user_registered`) no longer exist.

**What remains:**

| Location | Residual reference | Fix |
|---|---|---|
| `app/repository/__init__.py:4` | `from .customer_repo import CustomerRepository` | Delete the import + `__all__` entry |
| `app/repository/__init__.py:21` | `"CustomerRepository"` in `__all__` | Delete |
| `app/api/deps.py:8` | `from app.repository import *` still triggers the broken package import; the `get_customer_repository` factory was already removed | Replace the star import with explicit imports |
| `app/api/endpoints/auth.py` | Entire module commented out; no `router` object. Old `CustomerRepository(...)` calls survive only in comments (lines 50, 106) | Restore a minimal router or remove the `main.py` import; delete commented handlers |

Guest contact data belongs in `delivery` / `pick_up`, not in a customer repository.

---

## 4. `ProductRepository`

**File:** `app/repository/product_repo.py`

| Method | Behavior |
|---|---|
| `get_available_product()` | `select("*").eq("prod_available", True)` → raw `APIResponse` |
| `search_product_by_name(query)` | `select("*").ilike("prod_name", f"{query}%")` → raw `APIResponse` |

### Notes

- These methods return the raw Supabase response, not models. The endpoint manually validates with `Product.model_validate`.
- Prefix-only search (`"App"` matches "Apple" but not "Green Apple").
- No pagination or ordering.
- `create` inherits the base method and will fail because `ProductCreate` lacks `prod_id` and the DB has no default.

---

## 5. `InventoryRepository`

**File:** `app/repository/inventory_repo.py`

### `adjust_stock(inv_id, amount: Decimal)`

```python
current = self.get_by_id(inv_id)
if current:
    new_stock = current.inv_stock + amount
    payload = {"inv_stock": float(new_stock)}
    return self.table.update(payload).eq("inv_id", inv_id).execute()
```

- Read-modify-write: **not atomic**. Two concurrent deductions can lose an update.
- Converts `Decimal` to `float` at the boundary; fine for display, risky for money-like quantities.
- No sufficiency check; the DB check constraint rejects negative stock.
- Returns `None` if the item does not exist (endpoint then reports a generic 500).
- Does not update `inv_rt` or record a reason.

**Recommended:** an RPC with `update inventory set inv_stock = inv_stock - $1 where inv_id = $2 and inv_stock >= $1 returning *;` and a ledger insert.

---

## 6. `BOMRepository`

**File:** `app/repository/bom_repo.py`

| Method | Behavior |
|---|---|
| `get_stock(prod_id)` | `get_where("prod_id", prod_id)` → ingredients for a product |
| `get_products_using_ingredient(inv_id)` | Raw select by `inv_id`; returns `Bom` rows, **not products** |
| `create_bulk(bom_in)` | Maps `BomBulkCreate` to a flat list, single `insert(bulk_data)` |

### Notes

- `create_bulk` is the only true batch insert in the codebase.
- Converts `Decimal` → `float` for each quantity.
- No uniqueness check on `(prod_id, inv_id)`; duplicates allowed.
- No transaction with product creation; a product and its recipe are separate requests.

---

## 7. `OrderRepository`

**File:** `app/repository/orders_repo.py`

| Method | Behavior |
|---|---|
| `get_orders_by_customer(cust_id)` ⚠️ | `select("*").eq("cust_id", cust_id)` → `list[Order]` — **obsolete** with guest ordering |
| `get_orders_between(week_start, week_end)` | `select("*").gte("ord_time", start).lte("ord_time", end)` → `list[Order]` |
| `get_orders_with_details(limit, offset)` | Nested PostgREST join, ordered by `ord_time desc`, ranged |

### `get_orders_with_details` query

```python
self.table.select("""
    ord_id,
    ord_time,
    total_amount,
    order_status,
    customers!inner (
        cust_id, cust_firstname, cust_lastname, cust_email
    ),
    cart (
        quantity:cart_quan,
        products (
            prod_id, prod_name, prod_price_per_item:prod_price
        )
    )
""").order("ord_time", desc=True).range(offset, offset + limit - 1)
```

- `customers!inner` **cannot resolve**: the `customers` table was deleted. Replace it with `delivery` / `pick_up` fields or remove the join.
- `cart` is a left join by default, so orders without cart lines still appear.
- Aliases `cart_quan → quantity` and `prod_price → prod_price_per_item`.
- `total_amount` **does exist** in `07_orders.sql`; the select is valid.
- Relies on PostgREST detecting FKs from `cart.prod_id`; the `orders.cust_id` FK is dangling.
- No count query, so the client cannot know total pages.
- `get_orders_by_customer` is only reachable from the obsolete `GET /orders/customer/{customer_id}` route and should be deleted with [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

## 8. `CartRepository`

**File:** `app/repository/cart_repo.py`

```python
super().__init__(supabase, "cart", Cart, "cust_id")   # ⚠️ cart has no cust_id
```

| Method | Behavior | Status |
|---|---|---|
| `get_items_by_order(order_id)` | `get_where("ord_id", order_id)` | ✅ |
| `create_order_line(order_id, items)` | Loops and inserts one row per item | ✅ but N+1 |
| `check_item_in_cart(order_id, product_id)` | Selects `order_id` / `product_id` | 🐞 wrong columns |

### Issues

1. **Wrong primary key.** Base `get_by_id` / `delete` filter on `cust_id`, which does not exist. Any inherited use fails.
2. **Wrong column names.** `check_item_in_cart` uses `order_id` and `product_id`; the table has `ord_id` and `prod_id`.
3. **N+1 inserts.** `create_order_line` issues one request per item. Use a single bulk insert.
4. **No deduplication.** Repeated inserts create duplicate `(ord_id, prod_id)` rows.
5. **Endpoint casing bug.** `DELETE /cart/...` uses uppercase `"ORD_ID"` / `"PROD_ID"` directly on the table builder.
6. **No quantity validation.** `cart_quan` can be 0 or negative.

---

## 9. Fulfillment repositories

**File:** `app/repository/fullfillment_repo.py`

| Class | Table | PK | Custom methods |
|---|---|---|---|
| `FulfillmentRepository` | `fulfillment` | `fulfillment_id` | — |
| `DeliveryRepository` | `delivery` | `fulfillment_id` | `get_deliveries_by_rider(rider_id)` |
| `PickUpRepository` | `pick_up` | `fulfillment_id` | — |

### Notes

- `DeliveryRepository` and `PickUpRepository` use `fulfillment_id` as their primary key, matching the 1:1 subtype design.
- `create` on delivery/pickup fails because the create models omit `fulfillment_id` (see [MODELS.md](MODELS.md#8-fulfillment-models--appdtofullfillementpy)).
- No repository composes "create fulfillment + subtype" atomically.
- `get_deliveries_by_rider` returns models.

---

## 10. `GCashRepository`

**File:** `app/repository/gcash_repo.py`

```python
class GCashRepository(BaseRepository[GCashPayment, GCashPaymentCreate, GCashPaymentUpdate]):
    def __init__(self, supabase):
        super().__init__(supabase, "gcash_payments", GCashPayment, "ord_id")

    def get_by_order(self, ord_id):
        return self.get_by_id(ord_id)
```

- `ord_id` is both PK and FK, so the base lookup works.
- No method to verify a reference number or reconcile payments.
- No unique constraint on `reference_no`; duplicates possible.

---

## 11. `RiderRepository`

**File:** `app/repository/rider_repo.py`

```python
class RiderRepository(BaseRepository[Rider, RiderCreate, RiderUpdate]):
    def __init__(self, supabase):
        super().__init__(supabase, "rider", Rider, "rider_id")

    # def update_location(self, rider_id: int, new_location: str):
    #     return self.table.update({"current_location": new_location})...
```

- `update_location` is **commented out**, but `PATCH /riders/{id}/location` calls it → `AttributeError`.
- There is no `current_location` column in the schema either.
- `rider_id` is `int` in the DB but `str` in the model.

---

## 12. `StaffRepository`

**File:** `app/repository/staff_repo.py`

| Method | Behavior |
|---|---|
| `get_by_email(email)` | `get_where("staff_email", email)` → first `Staff` or `None` |
| `get_by_role(role)` | `get_where("role", role)` → `list[Staff]` |

### Notes

- `get_by_email` is used by `require_admin`.
- The repository is constructed with the **anon** client in `deps.py`; RLS can block it.
- `StaffCreate` lacks `staff_id`, so inherited `create` cannot insert.
- `get_by_role` is unused.

---

## 13. Error behavior summary

| Situation | Repository result | Endpoint result |
|---|---|---|
| Row not found (`get_by_id`) | `None` | 404 if checked |
| Row not found (`update`/`delete`) | `[]` | `IndexError` → 500 (guard often runs first) |
| Insert blocked by RLS | `[]` | `IndexError` → 500 |
| Invalid column | PostgREST error exception | 500 |
| FK violation | PostgREST error exception | 500 |
| Check constraint violation | PostgREST error exception | 500 |
| `count` missing | `RuntimeError` | 500 |

There is no mapping from Postgres error codes to HTTP statuses. A unique violation returns 500; statuses are only mapped when an endpoint pre-checks (and a race between the check and insert still returns 500).

---

## 14. Repository conventions & fixes

### Conventions

1. One repository per table.
2. Constructor takes a `Client` and calls `super().__init__(...)`.
3. Custom queries return models, not raw `APIResponse` (the two product search methods violate this).
4. No business rules.
5. Every method that can return empty must document it.

### Priority fixes

- [ ] **Unblock imports:** remove `CustomerRepository` from `repository/__init__.py` and replace `deps.py`'s star import with explicit imports. (`customer_service.py` is already deleted.)
- [ ] `OrderRepository`: replace `customers!inner` with guest/delivery fields; delete `get_orders_by_customer`.
- [ ] `CartRepository`: change `pk_field` to `ord_id` (or add a real `cart_id`), and fix `check_item_in_cart` columns.
- [ ] `RiderRepository`: implement `update_location` **and** add the column, or delete the route.
- [ ] `InventoryRepository.adjust_stock`: move to an atomic RPC with sufficiency check.
- [ ] `CartRepository.create_order_line`: single bulk insert.
- [ ] `BaseRepository`: raise a typed `NotFoundError` instead of returning `[]` from update/delete.
- [ ] Add pagination helpers (`limit`, `offset`, `order`).

---

**Related docs:** [DATABASE.md](DATABASE.md) · [MODELS.md](MODELS.md) · [SERVICES.md](SERVICES.md)
