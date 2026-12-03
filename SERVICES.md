# Services

**Business logic lives in `app/service/`.** Four modules exist; only three are used.

| Service | File | Used by | Purpose |
|---|---|---|---|
| `OrderService` | `order_service.py` | Orders endpoints, DI | Create orders, final bill, admin dashboard DTO |
| `SupplyChainService` | `supply_chain_service.py` | Products + inventory endpoints | BOM availability, stock deduction |
| `ReportService` | `report_service.py` | Reports endpoint | Weekly aggregation |
| `SupplyChainService` ⚠️ | `customer_service.py` | **Unused** | Lazy-create social customer (misnamed class) |

---

## 1. `OrderService`

**File:** `app/service/order_service.py`

### Dependencies

```python
OrderService(
    order_repo: OrderRepository,
    prod_repo: ProductRepository,
    cart_repo: CartRepository,
    fulfillment_repo: FulfillmentRepository,
    gcash_repo: GCashRepository,
)
```

Built by `app/api/deps.py:get_order_service` with the shared anon Supabase client.

### 1.1 `create_order(order_details: dict)`

Accepts the raw `CreateOrderRequest.model_dump()`.

```mermaid
sequenceDiagram
    autonumber
    participant EP as POST /api/orders
    participant S as OrderService
    participant FR as FulfillmentRepository
    participant OR as OrderRepository
    participant CR as CartRepository
    participant GR as GCashRepository
    participant DB as Supabase

    EP->>S: create_order(payload)
    S->>FR: create(FulfillmentCreate(type))
    FR->>DB: insert fulfillment
    DB-->>FR: fulfillment_id
    S->>OR: create(OrderCreate(cust_id, total, payment_method, fulfillment_id))
    OR->>DB: insert orders
    DB-->>OR: order row
    S->>S: Counter(prod_ids) → quantities
    S->>CR: create_order_line(order_id, items)
    loop each distinct product
        CR->>DB: insert cart row
    end
    alt payment_method == "GCash"
        S->>S: require reference_no
        S->>GR: create(GCashPaymentCreate(order_id, ref, amount))
        GR->>DB: insert gcash_payments
    end
    S-->>EP: {status: "Success", order_id, time}
```

**Inputs used**

| Key | Source | Trusted? |
|---|---|---|
| `cust_id` | request body | ❌ client-chosen |
| `total_amount` | request body | ❌ client-chosen |
| `ord_pay_meth` | request body | ✅ validated as string only |
| `ord_f_type` | request body | ✅ validated by `FulfillmentCreate` pattern |
| `prod_ids` | request body | ⚠️ only counts duplicates; no existence/availability check |
| `reference_no` | request body | ⚠️ required for GCash, not verified |

**Behavior**

- Duplicate product ids become quantities: `[101, 101, 102]` → `101 ×2`, `102 ×1`.
- Creates the **root** `fulfillment` row only. `delivery` / `pick_up` rows are not created.
- Inserts cart rows one at a time (N PostgREST calls).
- GCash payment amount is copied from the client total.
- Does **not** check stock, BOM, product availability, or prices.
- Does **not** deduct inventory.
- Does **not** set `order_status`; the DB default `Pending` applies.
- Does **not** set `ord_fulfillment_time`.

**Failure handling**

```python
except Exception as e:
    return {"status": "Failed", "error": str(e)}
```

- Catches everything, including programming errors.
- **No rollback.** A failure after the fulfillment insert leaves an orphan fulfillment; after the order insert, an orphan order and fulfillment; after cart inserts, a partial cart.
- The endpoint turns this into HTTP 400 with the raw exception text, which can leak schema details.

**Concrete failure modes**

| Failure point | Result |
|---|---|
| `total_amount` column missing | order insert fails → orphan fulfillment |
| `prod_id` FK invalid | cart insert fails → orphan order + fulfillment |
| GCash without reference | error **after** order/cart inserts → orphan order |
| GCash insert fails (duplicate `ord_id`, amount overflow) | orphan order + cart |
| Client disconnects mid-request | partial writes remain |

### 1.2 `get_final_bill(order_id)`

```mermaid
flowchart LR
    A["order = order_repo.get_by_id"] --> B{"exists?"}
    B -->|no| E["raise ValueError"]
    B -->|yes| C["items = cart_repo.get_items_by_order"]
    C --> D["for each item: product = prod_repo.get_by_id"]
    D --> F["line_total = cart_quan × prod_price"]
    F --> G["FinalBillResponse"]
```

- Returns `order_no`, `date`, `total`, `items[]`.
- Skips cart lines whose product no longer exists.
- Uses **current** product prices, not a price snapshot at order time.
- N+1 queries: one product lookup per cart line.
- `total` is recomputed and may differ from `orders.total_amount` (which is client-supplied and currently not even stored).

### 1.3 `get_admin_dashboard_orders(page, page_size)`

- Computes `offset = (page - 1) * page_size`.
- Calls `OrderRepository.get_orders_with_details(limit, offset)` — one PostgREST query with nested `customers!inner`, `cart`, and `products`.
- Passes rows through `_format_orders_dto`.

### 1.4 `_format_orders_dto(raw_rows)`

Validates raw rows with `TypeAdapter(list[RawOrder])`, then builds `OrderResponse` dicts:

```json
{
  "ord_id": 42,
  "ord_time": "…",
  "total_amount": 145.0,
  "order_status": "Pending",
  "customer": {
    "cust_id": "…",
    "customer_name": "Ada Lovelace",
    "email": "ada@example.com"
  },
  "cart_items": [
    {
      "prod_id": 101,
      "prod_name": "Classic Choco Chip",
      "quantity": 2,
      "prod_price_per_item": 45.0,
      "subtotal": 90.0
    }
  ]
}
```

**Notes**
- `customer_name` is `firstname + lastname` with `strip()`.
- Missing `customers`/`cart`/`products` are tolerated with `or {}` / `.get(..., [])`.
- `RawOrder` requires `total_amount`; validation fails if the column is missing.
- Returns plain dicts, not `OrderResponse` instances.

### 1.5 `OrderService` issues

| # | Issue | Impact |
|---|---|---|
| 1 | Client-controlled `cust_id` and `total_amount` | Identity spoofing, price manipulation |
| 2 | No transaction | Orphaned rows |
| 3 | Broad `except Exception` | Masks bugs; leaks DB errors |
| 4 | No stock/BOM checks | Orders can be placed for unavailable products |
| 5 | No fulfillment subtype row | Delivery/pickup data missing |
| 6 | N+1 in bill | Slow for large carts |
| 7 | No price snapshot | Historical bills change when prices change |
| 8 | `total_amount` not in DB | Core flow fails |
| 9 | No idempotency key | Double-submit creates duplicate orders |

### 1.6 Recommended target

```python
def create_order(self, current_user, payload):
    cust_id = current_user["sub"]                 # never from body
    items = normalize(payload.prod_ids)
    products = self.prod_repo.get_many(items)     # one query
    total = sum(p.price * qty for p, qty in ...)  # server-side
    return self.rpc("create_order_tx", {...})     # single transaction
```

Postgres RPC sketch:

```sql
create or replace function create_order_tx(
    p_cust_id uuid,
    p_fulfillment_type text,
    p_payment_method text,
    p_reference_no text,
    p_items jsonb
) returns orders
language plpgsql
as $$
declare
    v_fulfillment_id int;
    v_order orders;
    v_total numeric(10,2);
begin
    -- lock stock, validate availability, compute total, insert everything
    -- raise exception on any failure → automatic rollback
end;
$$;
```

---

## 2. `SupplyChainService`

**File:** `app/service/supply_chain_service.py`

### Dependencies

```python
SupplyChainService(
    bom_repo: BOMRepository,
    inventory_repo: InventoryRepository,
    cart_repo: CartRepository,
)
```

Built independently in `products.py` and `inventory.py`.

### 2.1 `update_availability(prod_id) -> bool`

Checks whether a product can be made from current stock.

```python
bom_list = bom_repo.get_stock(prod_id)          # all ingredients for product
for ingredient in bom_list:
    inventory_item = inventory_repo.get_by_id(ingredient.inv_id)
    if ingredient.bom_quan_req > inventory_item.inv_stock:
        return True                              # short
return False                                     # sufficient
```

**Semantics:** returns `True` if **any** ingredient's per-unit requirement exceeds stock. The docstring claims the opposite ("Returns True if any required ingredient's quantity meets or exceeds available stock"), so trust the code, not the docstring.

**Used by:** `GET /api/products` (all products) and `available_only=true`.

**Issues**
- Checks only the per-unit BOM quantity, not the quantity the customer wants.
- One query per ingredient (N+1).
- Treats missing inventory rows as sufficient (`if inventory_item:` guard is skipped).
- Does not consider `inv_rt` (reorder threshold) or already-reserved stock.
- The result is not persisted; the `prod_available` column is ignored after the DB filter.

### 2.2 `update_inventory(order_id)`

Deducts ingredients for every cart line.

```mermaid
flowchart TD
    A["items = cart.get_items_by_order(order_id)"] --> B["for each cart item"]
    B --> C["recipe = bom.get_stock(prod_id)"]
    C --> D["for each ingredient"]
    D --> E["total_needed = bom_quan_req × cart_quan"]
    E --> F["inventory.adjust_stock(inv_id, -total_needed)"]
    F --> D
    D --> B
```

**Issues**

| Issue | Impact |
|---|---|
| Non-idempotent | Calling twice deducts twice |
| No sufficiency check | DB `CHECK (inv_stock >= 0)` raises → 500 mid-loop |
| No transaction | Some ingredients deducted before failure |
| No ledger | Cannot audit which order consumed what |
| No reservation model | Concurrent orders can oversell |
| Read-modify-write in `adjust_stock` | Lost update under concurrency |
| Negative amount can go below zero in app | DB rejects, but error is opaque |

**Recommended**

- Deduct exactly once on a specific status transition (`Pending → Preparing`), tracked server-side (e.g., `inventory_deducted_at` on `orders` or an `inventory_ledger` table).
- Wrap in an RPC that locks rows (`select … for update`), checks sufficiency, and inserts ledger rows.
- Return `409 Conflict` with the short ingredients when stock is insufficient.

---

## 3. `ReportService`

**File:** `app/service/report_service.py`

### `get_weekly_summary(week_start: date | None)`

```python
if week_start is None:
    today = date.today()
    week_start = today - timedelta(days=today.weekday())  # Monday
week_end = week_start + timedelta(days=6)                 # Sunday

orders = order_repo.get_orders_between(week_start, week_end)
completed = [o for o in orders if o.order_status == "Completed"]
revenue = sum(Decimal(o.total_amount) for o in completed)

return WeeklySummary(
    week_start=week_start,
    week_end=week_end,
    total_orders=len(orders),
    completed_orders=len(completed),
    total_revenue=revenue,
    orders_by_status={status: count for status in OrderStatus},
)
```

**Behavior**
- Defaults to the current ISO week (Monday–Sunday).
- Counts **all** orders created in the range, regardless of status.
- Revenue only from `Completed`.
- Uses `orders.total_amount`, which is missing from the DB.

**Issues**

| Issue | Impact |
|---|---|
| `lte("ord_time", week_end.isoformat())` | Compares against `YYYY-MM-DD 00:00:00`; excludes Sunday daytime orders |
| Date range on `ord_time` (creation) | "Weekly revenue" means orders *created* this week, not completed this week |
| No timezone handling | `timestamp without time zone`; server timezone decides |
| Missing `total_amount` | Endpoint fails |
| Loads every order into Python | Fine at small scale; should aggregate in SQL |
| No index on `ord_time` | Full scan as data grows |

**Recommended**

```sql
select
    count(*)                                        as total_orders,
    count(*) filter (where order_status = 'Completed') as completed_orders,
    coalesce(sum(total_amount) filter (where order_status = 'Completed'), 0) as total_revenue
from orders
where ord_time >= $1 and ord_time < $2;  -- half-open range, timezone-aware
```

Use a half-open range (`>= Monday 00:00`, `< next Monday 00:00`) and `timestamptz`.

---

## 4. `customer_service.py` (misnamed, unused)

**File:** `app/service/customer_service.py`

```python
class SupplyChainService:                 # ⚠️ wrong name
    def __init__(self, cust_repo: CustomerRepository):
        self.cust_repo = cust_repo

    def create_social_customer_if_absent(self, cust_info, social_id):
        if not self.cust_repo.is_user_registered(social_id):
            return self.cust_repo.create(CustomerCreate(**cust_info))
        return self.cust_repo.get_by_id(social_id)
```

**Status:** not imported anywhere. The same logic is implemented inline in `GET /api/auth/me` using `supabase_admin`.

**Issues**
- Class name collides with the real `SupplyChainService`.
- `cust_info` must already include `cust_id`; the parameter `social_id` is only used for the existence check.
- No error handling; a duplicate email raises.
- Should be renamed `CustomerService`, moved into the `/auth/me` flow, and covered by tests — or deleted.

---

## 5. Service conventions

When adding a service:

1. Accept repositories via `__init__` (constructor injection).
2. Return Pydantic models or plain dicts that match a declared response model.
3. Raise domain exceptions (`ValueError`, custom) and let the endpoint map them to HTTP codes.
4. Never read `Request`, `HTTPException`, or headers in a service.
5. Keep transactions at the database/RPC boundary, not in Python loops.
6. Add a unit test with fake repositories before wiring the endpoint.

---

**Related docs:** [REPOSITORIES.md](REPOSITORIES.md) · [DATA_FLOWS.md](DATA_FLOWS.md) · [API.md](API.md) · [FIX_PLAN.md](FIX_PLAN.md)
