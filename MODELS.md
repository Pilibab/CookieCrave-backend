# Models

**Pydantic v2 models in `app/dto/` and wire schemas in `app/schema/`.**

There are two model namespaces:

| Namespace | Purpose | Example |
|---|---|---|
| `app/dto/` | Domain/table shapes used by repositories, services, and responses | `Order`, `ProductCreate` |
| `app/schema/` | Shapes specific to a request or a PostgREST join | `CreateOrderRequest`, `RawOrder` |

All domain models set `model_config = ConfigDict(from_attributes=True)` (directly or by inheritance), which lets Pydantic read dicts/objects returned by Supabase.

> **Kiosk pivot:** `app/dto/customer.py` was deleted. `Customer*` models no longer exist. The remaining customer-shaped types (`RawCustomer`, `CustomerTarget`, `OrderBase.cust_id`, `CreateOrderRequest.cust_id`) are legacy and slated for removal — see [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

## 1. Model map

| Model file | DB table | Read model | Create model | Update model |
|---|---|---|---|---|
| ~~`customer.py`~~ | ~~`customers`~~ | ~~`Customer`~~ | ~~`CustomerCreate`~~ | ~~`CustomerUpdate`~~ |
| `products.py` | `products` | `Product` | `ProductCreate` | `ProductUpdate` |
| `inventory.py` | `inventory` | `Inventory` | `InventoryCreate` | `InventoryUpdate` |
| `bom.py` | `bom` | `Bom` | `BomCreate`, `BomBulkCreate` | `BomUpdate` |
| `order.py` | `orders` | `Order` | `OrderCreate` | `OrderUpdate` |
| `cart.py` | `cart` | `Cart` | `CartCreate` | `CartUpdate` |
| `fullfillement.py` | `fulfillment`, `delivery`, `pick_up` | `Fulfillment`, `Delivery`, `PickUp` | `*Create` | `*Update` |
| `gcash.py` | `gcash_payments` | `GCashPayment` | `GCashPaymentCreate` | `GCashPaymentUpdate` |
| `rider.py` | `rider` | `Rider` | `RiderCreate` | `RiderUpdate` |
| `staff.py` | `staff` | `Staff` | `StaffCreate` | `StaffUpdate` |
| `enums.py` | *(Python only)* | `OrderStatus`, `PaymentMethod`, `order_status_transitions` | — | — |
| `report.py` | *(aggregate)* | `WeeklySummary` | — | — |
| `schema/orders.py` | *(wire)* | `OrderResponse`, `RawOrder` | `CreateOrderRequest` | — |

---

## 2. Customer models — removed

`app/dto/customer.py` was deleted with the kiosk pivot. There is no `CustomerBase`, `CustomerCreate`, `CustomerUpdate`, or `Customer` model anymore.

What replaced them:

| Old model/field | Kiosk replacement |
|---|---|
| `Customer.cust_id` | None — guests are anonymous |
| `cust_firstname` / `cust_lastname` | `Delivery.contact_name` |
| `cust_email` | Not collected |
| `cust_cont_no` | `Delivery.contact_number` |
| `cust_social_provider` | None |
| `cust_cd` | Order timestamps (`ord_time`) |

Residual customer-shaped types in other modules are documented in [§13](#13-wire-schemas--appschemaorderspy) and must be removed with the pending cleanup.

---

## 3. Product models — `app/dto/products.py`

### `ProductBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `prod_name` | `str` | ✅ | `min_length=5`, `max_length=64` |
| `prod_desc` | `str` | ✅ | `min_length=5`, `max_length=255` |
| `prod_price` | `float` | ✅ | `ge=0.0` |
| `prod_available` | `bool` | ❌ | default `True` |
| `prod_sl` | `date` | ✅ | Shelf life |
| `prod_image_url` | `str \| None` | ❌ | default Supabase `default_no_img.png`, `max_length=512` |

### `ProductCreate`

Inherits `ProductBase` and adds **nothing**. Because `products.prod_id` has no identity/serial default, this model cannot produce a valid insert on the current DDL.

### `Product`

Adds `prod_id: int`.

### `ProductUpdate`

All fields optional with the same validation constraints.

**Drift:** `prod_price` is a `float` in Python but `numeric(7,2)` in PostgreSQL. Monetary values should use `Decimal` to avoid binary float artifacts. Max representable price is `99999.99`.

---

## 4. Inventory models — `app/dto/inventory.py`

### `UnitType`

```python
class UnitType(str, enum.Enum):
    PCS = "pcs"
    ML  = "ml"
    G   = "g"
    KG  = "kg"
```

Matches the Postgres `unit_type` enum.

### `InventoryBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `inv_ing_name` | `str` | ✅ | `min_length=1`, `max_length=64` |
| `inv_stock` | `Decimal` | ❌ | default `0.000`, `ge=0`, `decimal_places=3` |
| `inv_uom` | `UnitType` | ✅ | enum |
| `inv_rt` | `Decimal` | ❌ | default `0.00`, `ge=0`, `decimal_places=2` |

### `Inventory`

Adds `inv_id: int`.

### `InventoryUpdate`

All fields optional with the same constraints.

**Note:** `adjust_stock` bypasses these models and writes a raw `float` payload. The DB check constraint enforces non-negativity.

---

## 5. BOM models — `app/dto/bom.py`

### `BomBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `prod_id` | `int` | ✅ | FK → products |
| `inv_id` | `int` | ✅ | FK → inventory |
| `bom_quan_req` | `Decimal` | ✅ | `gt=0`, `decimal_places=3` |

### `Bom`

Adds `bom_id: int`.

### `BomComponentCreate`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `inv_id` | `int` | ✅ | |
| `bom_quan_req` | `Decimal` | ✅ | `gt=0`, `decimal_places=3` |

### `BomBulkCreate`

| Field | Type | Required | Description |
|---|---|---|---|
| `prod_id` | `int` | ✅ | Product receiving the recipe |
| `ingredients` | `list[BomComponentCreate]` | ✅ | Can be empty in Pydantic; endpoint rejects empty |

### `BomUpdate`

`prod_id`, `inv_id`, `bom_quan_req` — all optional; quantity keeps `gt=0`.

### `BomCreate`

Inherits `BomBase`; retained for the generic `BaseRepository` signature.

**Note:** No uniqueness is enforced on `(prod_id, inv_id)`. Bulk create can insert duplicate ingredient rows.

---

## 6. Order models — `app/dto/order.py`

### `OrderBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `cust_id` | `UUID` | ✅ | **Legacy** customer account id; no guest equivalent |
| `total_amount` | `float` | ✅ | `ge=0`; column exists in `07_orders.sql` |
| `payment_method` | `PaymentMethod` (`Literal["Cash", "GCash"]`) | ❌ | default `"Cash"` |
| `order_status` | `OrderStatus` | ❌ | default `OrderStatus.pending`; exactly the 5 DB values |

### `OrderCreate`

Adds `fulfillment_id: int` (required). The comment says it is "always set by service before insert".

### `Order`

Adds `ord_id: int`, `ord_time: datetime`, `ord_fulfillment_time: datetime | None`.

### `OrderUpdate`

All fields optional: `cust_id`, `total_amount`, `payment_method`, `order_status`. `payment_method` is a separate `Literal["Cash", "GCash"]` here, while reads use the shared `PaymentMethod`. No status-transition validation is enforced on update.

**Kiosk drift:**
- `cust_id` is still required even though guests have no account. The target removes it from `OrderBase`, `OrderCreate`, `OrderUpdate`, and the SQL table.
- `total_amount` is still accepted from the client. The target computes it server-side.
- The old seven-status behavior is gone from this model; `OrderStatus` matches the DB enum. A dead `order_status_transitions` `Literal` in `app/dto/enums.py` still lists `Confirmed`/`Baking`/`For Pickup`, but nothing imports it.

---

## 7. Cart models — `app/dto/cart.py`

### `CartBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `ord_id` | `int` | ✅ | FK → orders |
| `prod_id` | `int` | ✅ | FK → products |
| `cart_quan` | `int` | ❌ | default `1`; **no `gt=0` validation** |

### `Cart` / `CartCreate`

No additional fields. The DB has no surrogate key, so `Cart` has no `cart_id`.

### `CartUpdate`

`cart_quan: int = 1`.

**Notes**
- A quantity of `0` or a negative value passes Pydantic and reaches the DB (which also has no check).
- There is no model for the logical composite key `(ord_id, prod_id)`.

---

## 8. Fulfillment models — `app/dto/fullfillement.py`

### `FulfillmentBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `fulfillment_type` | `str` | ✅ | pattern `^(Delivery\|Pick_Up)$` |

### `FulfillmentCreate` / `Fulfillment`

`Fulfillment` adds `fulfillment_id: int`.

### `DeliveryBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `rider_id` | `int` | ✅ | FK → rider |
| `address` | `str` | ✅ | `max_length=255` |
| `contact_name` | `str \| None` | ❌ | `max_length=100` |
| `contact_number` | `str \| None` | ❌ | `max_length=20` |
| `note` | `str \| None` | ❌ | `max_length=500` |
| `floor_unit_num` | `str \| None` | ❌ | `max_length=50` |

`Delivery` adds `fulfillment_id: int`.

### `PickUpBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `preferred_time` | `datetime \| None` | ❌ | |
| `pick_up_location` | `str \| None` | ❌ | `max_length=255` |

`PickUp` adds `fulfillment_id: int`.

### Update models

`FulfillmentUpdate`, `DeliveryUpdate`, `PickUpUpdate` mirror the create models with every field optional.

**Notes**
- The module filename has three `l`s (`fullfillement.py`).
- `OrderService.create_order` creates only the `fulfillment` root; it never creates `delivery` or `pick_up` rows. Clients must call `/api/delivery` or `/api/pickup` separately.

---

## 9. GCash models — `app/dto/gcash.py`

### `GCashPaymentCreate`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `ord_id` | `int` | ✅ | PK/FK → orders |
| `reference_no` | `str` | ✅ | `max_length=50` |
| `amount` | `float` | ✅ | **no `ge=0`** |

### `GCashPayment`

Adds `paid_at: datetime`.

### `GCashPaymentUpdate`

`ord_id`, `reference_no`, `amount` — all optional; `amount` has `ge=0`.

**Notes**
- `amount` is client-supplied and copied from `total_amount`; it is not independently verified.
- Create accepts negative amounts while update rejects them — inconsistent.
- `amount` is `numeric(7,2)`, so values above `99,999.99` fail at the DB.

---

## 10. Rider models — `app/dto/rider.py`

### `RiderBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `rider_name` | `str` | ✅ | `min_length=5`, `max_length=100` |
| `rider_contact_num` | `str` | ✅ | `min_length=5`, `max_length=20` |

### `RiderCreate`

Adds `rider_id: str` (`min_length=1`, `max_length=64`). The DB column is `int`.

### `RiderUpdate`

`rider_name`, `rider_contact_num` — optional.

### `Rider`

Adds `rider_id: str`.

**Drift:** id type mismatch (`str` vs `int`). `PUT /riders/{id}` expects a full `Rider` model, not `RiderUpdate`, so it requires `rider_id` in the body and is not a true partial update.

---

## 11. Staff models — `app/dto/staff.py`

### `StaffBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `staff_name` | `str` | ✅ | `min_length=1`, `max_length=64` |
| `staff_email` | `EmailStr` | ✅ | Unique in DB |
| `role` | `str` | ❌ | default `'admin'`, pattern `^(admin\|manager\|baker)$` |

### `Staff`

Adds `staff_id: UUID`.

### `StaffCreate`

`staff_name`, `staff_email`, optional `role` (default `'admin'`). **No `staff_id`** — cannot be used with the generic create against the current DDL.

### `StaffUpdate`

`staff_name`, `role` — optional. Email is immutable.

**Security note:** defaulting new staff to `admin` in both the model and DB is privilege-escalation-prone. Prefer `baker`/`manager` and require explicit elevation.

---

## 12. Report models — `app/dto/report.py` and `app/dto/enums.py`

### `OrderStatus` (in `app/dto/enums.py`)

```python
class OrderStatus(str, Enum):
    pending = "Pending"
    preparing = "Preparing"
    out_for_delivery = "Out for Delivery"
    completed = "Completed"
    cancelled = "Cancelled"
```

Matches the DB enum exactly. It also provides `next()`, `cancel()`, and `transition(target)` helpers. `app/dto/report.py` imports `OrderStatus` from `app.dto.enums`, and `ReportService` imports it (re-exported) from `app.dto.report`.

> ⚠️ `app/dto/report.py:5` was historically `from dto.enums import OrderStatus` (missing `app.`). It now uses `from app.dto.enums import OrderStatus`.

### `WeeklySummary`

| Field | Type | Default |
|---|---|---|
| `week_start` | `date` | required |
| `week_end` | `date` | required |
| `total_orders` | `int` | required |
| `completed_orders` | `int` | required |
| `total_revenue` | `Decimal` | `0.00` |
| `orders_by_status` | `dict[OrderStatus, int]` | required |

**Note:** `ReportService` reads `order.total_amount`, which now exists in the DB. The report route is still unauthenticated.

---

## 13. Wire schemas — `app/schema/orders.py`

This file documents the shape of the PostgREST join used by the admin dashboard, plus the order-create request.

### Raw PostgREST shapes (`TypedDict`)

| Type | Fields |
|---|---|
| `RawCustomer` ⚠️ | `cust_id: str`, `cust_firstname: str`, `cust_lastname: str`, `cust_email: str` — **legacy**, mirrors the deleted `customers` join |
| `RawProduct` | `prod_id: int`, `prod_name: str`, `prod_price_per_item: float` |
| `RawCartItem` | `quantity: int`, `products: RawProduct` |
| `RawOrder` | `ord_id`, `ord_time: str`, `total_amount: float`, `order_status: str`, `customers: RawCustomer` ⚠️, `cart: list[RawCartItem]` |

`prod_price_per_item` is an **alias** created in `OrderRepository.get_orders_with_details`:

```python
prod_price_per_item:prod_price
```

`quantity` is likewise aliased from `cart_quan`.

> With `customers` deleted, `RawCustomer` and the `customers` key on `RawOrder` describe a join that no longer works. Replace them with delivery/pickup contact fields or drop them.

### Target API shapes (`TypedDict`)

| Type | Fields |
|---|---|
| `CustomerTarget` ⚠️ | `cust_id`, `customer_name`, `email` — **legacy**, no kiosk equivalent |
| `CartItemTarget` | `prod_id`, `prod_name`, `quantity`, `prod_price_per_item`, `subtotal` |
| `OrderResponse` | `ord_id`, `ord_time`, `total_amount`, `order_status`, `customer` ⚠️, `cart_items` |

### `CreateOrderRequest`

| Field | Type | Required | Notes |
|---|---|---|---|
| `cust_id` | `UUID` | ✅ | **Legacy**; guest orders have no account |
| `total_amount` | `float` | ✅ | Should be computed server-side; no `ge=0` |
| `ord_pay_meth` | `PaymentMethod` | ✅ | Legacy name; maps to `payment_method` |
| `ord_f_type` | `str` | ✅ | Legacy name; maps to `fulfillment_type` |
| `prod_ids` | `list[int]` | ✅ | Duplicates become quantities via `Counter` |
| `reference_no` | `str \| None` | ❌ | Required when `ord_pay_meth == "GCash"` |

**Naming drift:** the request uses `ord_pay_meth` / `ord_f_type`, while the DB and `Order` model use `payment_method` / `fulfillment_type`. The service manually translates.

**Kiosk drift:** `cust_id` has no meaningful guest value, yet it is required and flows into `OrderCreate` and the `orders.cust_id` FK. `total_amount` remains client-controlled.

---

## 14. Service-local models — `app/service/order_service.py`

### `BillItemDetail`

| Field | Type | Description |
|---|---|---|
| `product` | `str` | Product name |
| `quantity` | `int` | Units ordered |
| `prod_price` | `float` | Unit price |
| `subtotal` | `float` | `quantity × price` |

### `FinalBillResponse`

| Field | Type | Description |
|---|---|---|
| `order_no` | `int` | Order id |
| `date` | `datetime` | Order timestamp |
| `total` | `float` | Sum of line subtotals |
| `items` | `list[BillItemDetail]` | Line items |

These are declared in the service layer rather than `app/dto`, which is inconsistent with the rest of the codebase.

---

## 15. Validation & serialization behavior

- `BaseRepository.create` uses `data.model_dump(mode="json")`, which converts `UUID`, `date`, `datetime`, and `Decimal` to JSON-safe values.
- `BaseRepository.update` uses `data.model_dump(exclude_none=True)`, so `None` means "leave unchanged". This prevents clearing nullable fields to `NULL` through the API.
- `from_attributes=True` is set on read models, but repositories mostly pass dicts (`**row`), so it is not strictly required.
- Pydantic `EmailStr` requires the `email-validator` package (present in `requirements.txt`).
- `Decimal` fields with `decimal_places` reject excess precision at validation time; the DB would otherwise round.

---

## 16. Drift checklist for models

| Model | Mismatch | Fix direction |
|---|---|---|
| ~~`Customer*`~~ | Deleted with the kiosk pivot | ✅ Resolved |
| `OrderBase` / `OrderCreate` / `OrderUpdate` | `cust_id` required but guests have no account | Remove; replace with guest contact fields |
| `CreateOrderRequest` | Requires `cust_id`; client supplies `total_amount` | Remove `cust_id`; compute totals server-side |
| `ProductCreate` | Missing `prod_id` vs DB no default | Add identity to DB or field to model |
| `Rider*` | `rider_id: str` vs DB `int` | Pick one type |
| `Cart*` | `cart_quan` allows ≤ 0 | Add `gt=0` |
| `GCashPaymentCreate` | `amount` allows negative | Add `ge=0` |
| `CreateOrderRequest` | Legacy field names | Rename to `payment_method` / `fulfillment_type` |
| `RawCustomer` / `CustomerTarget` / `OrderResponse.customer` | Customer join no longer exists | Remove or replace with delivery/pickup fields |
| `StaffCreate` | Missing `staff_id` | Add identity/default or endpoint-specific model |

---

**Related docs:** [DATABASE.md](DATABASE.md) · [API.md](API.md) · [REPOSITORIES.md](REPOSITORIES.md)
