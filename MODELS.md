# Models

**Pydantic v2 models in `app/model/` and wire schemas in `app/schema/`.**

There are two model namespaces:

| Namespace | Purpose | Example |
|---|---|---|
| `app/model/` | Domain/table shapes used by repositories, services, and responses | `Order`, `ProductCreate` |
| `app/schema/` | Shapes specific to a request or a PostgREST join | `CreateOrderRequest`, `RawOrder` |

All domain models set `model_config = ConfigDict(from_attributes=True)` (directly or by inheritance), which lets Pydantic read dicts/objects returned by Supabase.

---

## 1. Model map

| Model file | DB table | Read model | Create model | Update model |
|---|---|---|---|---|
| `customer.py` | `customers` | `Customer` | `CustomerCreate` | `CustomerUpdate` |
| `products.py` | `products` | `Product` | `ProductCreate` | `ProductUpdate` |
| `inventory.py` | `inventory` | `Inventory` | `InventoryCreate` | `InventoryUpdate` |
| `bom.py` | `bom` | `Bom` | `BomCreate`, `BomBulkCreate` | `BomUpdate` |
| `order.py` | `orders` | `Order` | `OrderCreate` | `OrderUpdate` |
| `cart.py` | `cart` | `Cart` | `CartCreate` | `CartUpdate` |
| `fullfillement.py` | `fulfillment`, `delivery`, `pick_up` | `Fulfillment`, `Delivery`, `PickUp` | `*Create` | `*Update` |
| `gcash.py` | `gcash_payments` | `GCashPayment` | `GCashPaymentCreate` | `GCashPaymentUpdate` |
| `rider.py` | `rider` | `Rider` | `RiderCreate` | `RiderUpdate` |
| `staff.py` | `staff` | `Staff` | `StaffCreate` | `StaffUpdate` |
| `report.py` | *(aggregate)* | `WeeklySummary` | — | — |
| `schema/orders.py` | *(wire)* | `OrderResponse`, `RawOrder` | `CreateOrderRequest` | — |

---

## 2. Customer models — `app/model/customer.py`

### `CustomerBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `cust_id` | `UUID` | ✅ | Primary key; must match Supabase Auth `sub` |
| `cust_firstname` | `str` | ✅ | `max_length=85` |
| `cust_lastname` | `str` | ✅ | `max_length=85` |
| `cust_middlename` | `str \| None` | ❌ | default `None`, `max_length=85` |
| `cust_email` | `EmailStr` | ✅ | Valid email |
| `cust_social_provider` | `str \| None` | ❌ | pattern `^(google\|facebook)$` |
| `cust_cont_no` | `str \| None` | ❌ | default `None`, `max_length=20` |

### `CustomerCreate`

Inherits **all** of `CustomerBase`, including `cust_id`. The docstring says "ID doesn't exist yet", but the field is required. The database also has no default for `cust_id`, so the client must supply the Auth UUID.

### `CustomerUpdate`

All fields optional: `cust_firstname`, `cust_lastname`, `cust_middlename`, `cust_email`, `cust_social_provider`, `cust_cont_no`. No `cust_id`.

### `Customer`

Adds `cust_cd: datetime` (creation timestamp).

**Drift:** Pydantic allows 85 characters for names; the database columns are `varchar(50)`.

---

## 3. Product models — `app/model/products.py`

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

## 4. Inventory models — `app/model/inventory.py`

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

## 5. BOM models — `app/model/bom.py`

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

## 6. Order models — `app/model/order.py`

### `OrderBase`

| Field | Type | Required | Constraints |
|---|---|---|---|
| `cust_id` | `UUID` | ✅ | Should come from JWT `sub`, currently from client |
| `total_amount` | `float` | ✅ | `ge=0`; **no DB column** |
| `payment_method` | `Literal["Cash", "GCash"]` | ❌ | default `"Cash"` |
| `order_status` | `Literal[...]` | ❌ | default `"Pending"`; 7 accepted values |

Accepted statuses: `Pending`, `Confirmed`, `Baking`, `Out for Delivery`, `For Pickup`, `Completed`, `Cancelled`.

### `OrderCreate`

Adds `fulfillment_id: int` (required). The comment says it is "always set by service before insert".

### `Order`

Adds `ord_id: int`, `ord_time: datetime`, `ord_fulfillment_time: datetime | None`.

### `OrderUpdate`

All fields optional: `cust_id`, `total_amount`, `payment_method`, `order_status`.

**Critical drift:**
- `total_amount` does not exist in `07_orders.sql`.
- `Confirmed`, `Baking`, and `For Pickup` are not in `order_status_enum`.

---

## 7. Cart models — `app/model/cart.py`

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

## 8. Fulfillment models — `app/model/fullfillement.py`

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

## 9. GCash models — `app/model/gcash.py`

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

## 10. Rider models — `app/model/rider.py`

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

## 11. Staff models — `app/model/staff.py`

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

## 12. Report models — `app/model/report.py`

### `OrderStatus`

```python
class OrderStatus(str, Enum):
    pending = "Pending"
    preparing = "Preparing"
    out_for_delivery = "Out for Delivery"
    completed = "Completed"
    cancelled = "Cancelled"
```

Matches the DB enum exactly.

### `WeeklySummary`

| Field | Type | Default |
|---|---|---|
| `week_start` | `date` | required |
| `week_end` | `date` | required |
| `total_orders` | `int` | required |
| `completed_orders` | `int` | required |
| `total_revenue` | `Decimal` | `0.00` |
| `orders_by_status` | `dict[OrderStatus, int]` | required |

**Note:** `ReportService` reads `order.total_amount`, which does not exist in the DB.

---

## 13. Wire schemas — `app/schema/orders.py`

This file documents the shape of the PostgREST join used by the admin dashboard, plus the order-create request.

### Raw PostgREST shapes (`TypedDict`)

| Type | Fields |
|---|---|
| `RawCustomer` | `cust_id: str`, `cust_firstname: str`, `cust_lastname: str`, `cust_email: str` |
| `RawProduct` | `prod_id: int`, `prod_name: str`, `prod_price_per_item: float` |
| `RawCartItem` | `quantity: int`, `products: RawProduct` |
| `RawOrder` | `ord_id`, `ord_time: str`, `total_amount: float`, `order_status: str`, `customers: RawCustomer`, `cart: list[RawCartItem]` |

`prod_price_per_item` is an **alias** created in `OrderRepository.get_orders_with_details`:

```python
prod_price_per_item:prod_price
```

`quantity` is likewise aliased from `cart_quan`.

### Target API shapes (`TypedDict`)

| Type | Fields |
|---|---|
| `CustomerTarget` | `cust_id`, `customer_name`, `email` |
| `CartItemTarget` | `prod_id`, `prod_name`, `quantity`, `prod_price_per_item`, `subtotal` |
| `OrderResponse` | `ord_id`, `ord_time`, `total_amount`, `order_status`, `customer`, `cart_items` |

### `CreateOrderRequest`

| Field | Type | Required | Notes |
|---|---|---|---|
| `cust_id` | `UUID` | ✅ | Should be derived from JWT |
| `total_amount` | `Decimal` | ✅ | Should be computed server-side; no `ge=0` |
| `ord_pay_meth` | `str` | ✅ | Legacy name; maps to `payment_method` |
| `ord_f_type` | `str` | ✅ | Legacy name; maps to `fulfillment_type` |
| `prod_ids` | `list[int]` | ✅ | Duplicates become quantities via `Counter` |
| `reference_no` | `str \| None` | ❌ | Required when `ord_pay_meth == "GCash"` |

**Naming drift:** the request uses `ord_pay_meth` / `ord_f_type`, while the DB and `Order` model use `payment_method` / `fulfillment_type`. The service manually translates.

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

These are declared in the service layer rather than `app/model`, which is inconsistent with the rest of the codebase.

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
| `Customer*` | `max_length=85` vs DB `varchar(50)` | Lower to 50 |
| `ProductCreate` | Missing `prod_id` vs DB no default | Add identity to DB or field to model |
| `OrderBase` | `total_amount` absent from DB | Add column or remove field |
| `OrderBase` | 7 statuses vs DB 5 | Shrink model or expand enum |
| `Rider*` | `rider_id: str` vs DB `int` | Pick one type |
| `Cart*` | `cart_quan` allows ≤ 0 | Add `gt=0` |
| `GCashPaymentCreate` | `amount` allows negative | Add `ge=0` |
| `CreateOrderRequest` | Legacy field names | Rename to `payment_method` / `fulfillment_type` |
| `CreateOrderRequest` | Client supplies `cust_id`/`total_amount` | Derive server-side |
| `StaffCreate` | Missing `staff_id` | Add identity/default or endpoint-specific model |

---

**Related docs:** [DATABASE.md](DATABASE.md) · [API.md](API.md) · [REPOSITORIES.md](REPOSITORIES.md)
