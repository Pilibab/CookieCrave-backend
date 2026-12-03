# API Reference

**FastAPI · base path `/api` · 63 routes · OpenAPI at `/docs` (once the app boots)**

This is the complete route inventory with request/response shapes, auth requirements, and known defects. It reflects the current code, not the intended design.

---

## 1. Conventions

| Item | Value |
|---|---|
| Base URL (dev) | `http://localhost:8000` |
| API prefix | `/api` (all routers except `GET /`) |
| Content type | `application/json` |
| Auth | `Authorization: Bearer <supabase-jwt>` **or** `sb-access-token` cookie |
| Validation errors | `422` with FastAPI's `{"detail": [...]}` |
| Business errors | `400` / `404` / `403` / `500` with `{"detail": "message"}` |
| Success delete | `{"message": "…"}` |
| Docs | `/docs`, `/redoc`, `/openapi.json` |

> Auth is **opt-in per route**. Only 10 of 63 routes declare a guard, 4 more declare a malformed one, and 3 routers currently fail to import. See [AUTH.md](AUTH.md) and the coverage matrix below.

---

## 2. Route inventory

### Root

| Method | Path | Auth | Handler |
|---|---|---|---|
| `GET` | `/` | Public | `main.root` |

### Auth

| Method | Path | Auth | Handler |
|---|---|---|---|
| `GET` | `/api/auth/me` | JWT | `endpoints.auth.sync_user_profile` |

### Admin

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/admin/invite-staff` | Admin | `endpoints.admin.invite_staff_member` |

### Customers

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/customers` | **Public** | `create_customer` |
| `GET` | `/api/customers` | Admin | `get_all_customers` |
| `GET` | `/api/customers/{customer_id}` | JWT | `get_customer_by_id` |
| `PUT` | `/api/customers/{customer_id}` | JWT | `update_customer` |
| `DELETE` | `/api/customers/{customer_id}` | JWT | `delete_customer` |

### Products

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/products` | Admin | `create_product` |
| `GET` | `/api/products` | Public | `get_products` |
| `GET` | `/api/products/{product_id}` | Public | `get_product_by_id` |
| `PUT` | `/api/products/{product_id}` | Admin | `update_product` |
| `DELETE` | `/api/products/{product_id}` | Admin | `delete_product` |

### Orders

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/orders` | **Public** | `create_order` |
| `GET` | `/api/orders` | **Public** | `get_all_orders` |
| `GET` | `/api/orders/{order_id}` | **Public** | `get_order_by_id` |
| `GET` | `/api/orders/customer/{customer_id}` | ⚠️ Broken | `get_orders_by_customer` |
| `PUT` | `/api/orders/{order_id}` | ⚠️ Broken | `update_order` |
| `GET` | `/api/orders/{order_id}/bill` | ⚠️ Broken | `get_final_bill` |
| `DELETE` | `/api/orders/{order_id}` | ⚠️ Broken | `delete_order` |
| `GET` | `/api/orders/admin/details` | Admin | `get_admin_orders_debug` |

### Cart

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/cart` | **Public** | `create_cart_item` |
| `GET` | `/api/cart` | **Public** | `get_all_cart_items` |
| `GET` | `/api/cart/order/{order_id}` | **Public** | `get_cart_items_by_order` |
| `DELETE` | `/api/cart/order/{order_id}/product/{product_id}` | **Public** | `delete_cart_item` |
| `POST` | `/api/cart/order/{order_id}/bulk` | **Public** | `create_order_line_items` |

### Inventory

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/inventory` | **Public** | `create_inventory` |
| `GET` | `/api/inventory` | **Public** | `get_inventories` |
| `GET` | `/api/inventory/{inv_id}` | **Public** | `get_inventory_by_id` |
| `POST` | `/api/inventory/deduct-by-order/{order_id}` | **Public** | `deduct_inventory_by_order` |
| `DELETE` | `/api/inventory/{inv_id}` | **Public** | `delete_inventory` |
| `PATCH` | `/api/inventory/{inv_id}/adjust-stock` | **Public** | `adjust_inventory_stock` |
| `PUT` | `/api/inventory/{inv_id}` | **Public** | `update_inventory` |

### BOM

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/bom` | **Public** | `create_bom_bulk` |
| `GET` | `/api/bom` | **Public** | `get_all_bom` |
| `GET` | `/api/bom/{bom_id}` | **Public** | `get_bom_by_id` |
| `GET` | `/api/bom/product/{product_id}` | **Public** | `get_stock_for_product` |
| `GET` | `/api/bom/ingredient/{inventory_id}` | **Public** | `get_products_using_ingredient` |
| `PUT` | `/api/bom/{bom_id}` | **Public** | `update_bom` |
| `DELETE` | `/api/bom/{bom_id}` | **Public** | `delete_bom` |

### Fulfillment

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/fulfillment` | **Public** | `create_fulfillment` |
| `GET` | `/api/fulfillment` | **Public** | `get_all_fulfillments` |
| `GET` | `/api/fulfillment/{fulfillment_id}` | **Public** | `get_fulfillment_by_id` |
| `PUT` | `/api/fulfillment/{fulfillment_id}` | **Public** | `update_fulfillment` |
| `DELETE` | `/api/fulfillment/{fulfillment_id}` | **Public** | `delete_fulfillment` |

### Delivery

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/delivery` | **Public** | `create_delivery` |
| `GET` | `/api/delivery` | **Public** | `get_all_deliveries` |
| `GET` | `/api/delivery/{fulfillment_id}` | **Public** | `get_delivery_by_id` |
| `GET` | `/api/delivery/rider/{rider_id}` | **Public** | `get_deliveries_by_rider` |
| `PUT` | `/api/delivery/{fulfillment_id}` | **Public** | `update_delivery` |
| `DELETE` | `/api/delivery/{fulfillment_id}` | **Public** | `delete_delivery` |

### Pickup

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/pickup` | **Public** | `create_pickup` |
| `GET` | `/api/pickup` | **Public** | `get_all_pickups` |
| `GET` | `/api/pickup/{fulfillment_id}` | **Public** | `get_pickup_by_id` |
| `PUT` | `/api/pickup/{fulfillment_id}` | **Public** | `update_pickup` |
| `DELETE` | `/api/pickup/{fulfillment_id}` | **Public** | `delete_pickup` |

### Riders

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/riders` | **Public** | `create_rider` |
| `GET` | `/api/riders` | **Public** | `get_all_riders` |
| `GET` | `/api/riders/{rider_id}` | **Public** | `get_rider_by_id` |
| `PUT` | `/api/riders/{rider_id}` | **Public** | `update_rider` |
| `PATCH` | `/api/riders/{rider_id}/location` | **Public** | `update_rider_location` |
| `DELETE` | `/api/riders/{rider_id}` | **Public** | `delete_rider` |

### Reports

| Method | Path | Auth | Handler |
|---|---|---|---|
| `GET` | `/api/reports/weekly` | **Public** | `get_weekly_summary` |

---

## 3. Auth coverage matrix

| Guard | Routes | Notes |
|---|---:|---|
| None (public) | 49 | Includes all writes to cart, inventory, BOM, fulfillment, delivery, pickup, riders |
| `get_current_user` | 4 | `/auth/me`, customer read/update/delete |
| `require_admin` | 6 | customer list, product create/update/delete, order admin details, admin invite |
| Broken `verify_ownership` | 4 | Order update/delete/bill/customer list — currently crash at startup |
| **Total** | **63** | 10 declared guards, 4 malformed |

> Four order routes are counted as broken rather than guarded. See §6.4. Three routers (`admin`, `customer`, `auth`) also fail to import, so **no route is reachable today**.

---

## 4. Root & auth

### `GET /`

Public health/hello.

**200**
```json
{ "message": "Welcome to CookieKrave Backend API!" }
```

---

### `GET /api/auth/me`

Validates the JWT and returns a normalized profile. Lazily provisions a `customers` row on first login.

**Auth:** Bearer token or `sb-access-token` cookie.

**Behavior**
1. Requires `sub` and `email` claims (401 otherwise).
2. Looks up `staff` by `staff_id = sub` using the **service-role** client.
3. If found → returns `role: "admin"`.
4. If not found → checks `customers` by `sub`; if absent, creates one from JWT metadata:
   - name from `user_metadata.full_name` / `name` / email local-part
   - `HumanName` splits first/middle/last and title-cases
   - provider from `app_metadata.provider` (default `"google"`)
   - phone from `phone` or `"Not Provided"`
5. Returns `role: "customer"`.

**200**
```json
{
  "user": {
    "id": "uuid",
    "email": "user@example.com",
    "name": "Ada Lovelace",
    "image": "https://…",
    "role": "customer"
  }
}
```

**Errors:** `401` missing claims, `500` database/sync failure.

**Defects**
- Imports `get_current_user` from `app.api.deps` (missing) → **app does not import**.
- `staff` lookup is by id, but `require_admin` looks up by email. An invited staff member whose Auth id matches works here; a staff row with a different id would not.
- `role` is hard-coded to `"admin"` for any staff row, ignoring `manager`/`baker`.

---

### `POST /api/admin/invite-staff`

**Auth:** Admin.

**Query parameters**

| Name | Type | Required |
|---|---|---|
| `email` | `str` | ✅ |
| `name` | `str` | ✅ |

No request body.

**Behavior:** calls `supabase_admin.auth.admin.invite_user_by_email(email)`, then inserts into table `"STAFF"` with columns `"STAFF_ID"`, `"STAFF_NAME"`, `"STAFF_EMAIL"`, `"ROLE"` and role `manager`.

**200**
```json
{ "status": "success", "message": "Invitation email dispatched to user@example.com" }
```

**Defects**
- Imports `require_admin` from the wrong module → **app does not import**.
- Postgres folds unquoted identifiers to lowercase; `"STAFF"` is quoted in PostgREST and will not resolve to `staff`. The insert fails.
- Invited role is `manager`, but `require_admin` only accepts `admin`, so invitees cannot use admin routes.
- `invite_user_by_email` is synchronous in supabase-py v2; calling it without awaiting may be fine, but verify against the installed version.

---

## 5. Customers

### `POST /api/customers`

**Auth:** none (⚠️).

**Body — `CustomerCreate`**

```json
{
  "cust_id": "8f1c2c9e-…",
  "cust_firstname": "Ada",
  "cust_lastname": "Lovelace",
  "cust_middlename": null,
  "cust_email": "ada@example.com",
  "cust_social_provider": "google",
  "cust_cont_no": "+639171234567"
}
```

`cust_id` is **required** and client-supplied. Duplicate email → `400 "Email address already registered."`; duplicate phone (if provided) → `400 "Contact number already registered."`.

**201** → `Customer` (includes `cust_cd`).

**Risks:** unauthenticated account creation with arbitrary UUID; no check that the UUID belongs to a real Auth user.

---

### `GET /api/customers`

**Auth:** Admin. **200** → `list[Customer]`. Returns every row (no pagination).

### `GET /api/customers/{customer_id}`

**Auth:** JWT. **200** → `Customer`; `404` if absent. **No ownership check** — any authenticated user can read any customer by UUID.

### `PUT /api/customers/{customer_id}`

**Auth:** JWT. Body `CustomerUpdate` (all optional). **No ownership check.** `404` / `200 Customer`.

### `DELETE /api/customers/{customer_id}`

**Auth:** JWT. **No ownership check.** `404` / `200 {"message": "…"}`. FK restrictions from `orders` will likely cause a 500 once the customer has orders.

---

## 6. Products

### `POST /api/products`

**Auth:** Admin. Body `ProductCreate` (no `prod_id`).

```json
{
  "prod_name": "Classic Choco Chip",
  "prod_desc": "Soft-baked cookie with dark chocolate chips",
  "prod_price": 45.0,
  "prod_available": true,
  "prod_sl": "2026-05-10",
  "prod_image_url": "https://…"
}
```

**201** → `Product`.

⚠️ **Currently fails:** `products.prod_id` has no default/identity, and the body cannot supply it. Expect a not-null violation.

### `GET /api/products`

**Auth:** none.

**Query parameters**

| Name | Type | Default | Behavior |
|---|---|---|---|
| `search` | `str` | — | Case-insensitive **prefix** match (`prod_name ILIKE 'term%'`); takes precedence over `available_only` |
| `available_only` | `bool` | `false` | DB filter, then live BOM check, then post-filter |

**Behavior:** fetches products, then for each product calls `SupplyChainService.update_availability(prod_id)` (one BOM query + one inventory query per ingredient). Mutates `prod_available` in the response only; does not persist.

**200** → `list[Product]`.

**Performance:** N+1 queries proportional to products × ingredients. No pagination.

### `GET /api/products/{product_id}`

**Auth:** none. **200** → `Product`; `404`.

### `PUT /api/products/{product_id}`

**Auth:** Admin. Body `ProductUpdate`. `404` / `500` / `200 Product`.

### `DELETE /api/products/{product_id}`

**Auth:** Admin. `404` / `200`. FK restrictions from `cart`/`bom` may block.

---

## 7. Orders

### `POST /api/orders`

**Auth:** none (⚠️).

**Body — `CreateOrderRequest`**

```json
{
  "cust_id": "8f1c2c9e-…",
  "total_amount": 145.0,
  "ord_pay_meth": "GCash",
  "ord_f_type": "Delivery",
  "prod_ids": [101, 101, 102],
  "reference_no": "GC-123456789"
}
```

- `prod_ids` is a **multiset**; duplicates are counted by `Counter` and become `cart_quan`.
- `reference_no` is required when `ord_pay_meth == "GCash"`.
- `ord_f_type` must be `Delivery` or `Pick_Up`.

**201**
```json
{
  "status": "Success",
  "order_id": 42,
  "time": "2026-12-03T10:15:30"
}
```

**400**
```json
{ "status": "Failed", "error": "GCash payment requires a reference number." }
```
(The endpoint raises `HTTPException(400, detail=result["error"])`, so the actual response is `{"detail": "…"}`.)

**Side effects (in order):**
1. Insert `fulfillment(fulfillment_type)`.
2. Insert `orders(cust_id, total_amount, payment_method, fulfillment_id)`.
3. Insert one `cart` row per distinct product.
4. If GCash, insert `gcash_payments(ord_id, reference_no, amount)`.

**Defects**
- No auth; caller chooses `cust_id`.
- Caller chooses `total_amount`; never recomputed from products.
- Not transactional: failures after step 1 leave orphan rows.
- Only the root `fulfillment` row is created; no `delivery`/`pick_up` details.
- No stock check or deduction; no BOM validation.
- `total_amount` is not a column in the current DDL.
- Status is not accepted in the request; always defaults to `Pending`.

---

### `GET /api/orders`

**Auth:** none (⚠️). Returns **all** orders, no pagination. Response `list[Order]`.

⚠️ Selects `total_amount`, which is absent from the DDL → request fails.

### `GET /api/orders/{order_id}`

**Auth:** none (⚠️). `200 Order` / `404`.

### `GET /api/orders/customer/{customer_id}`

**Auth:** intended ownership. **Currently crashes at import** because `dependencies=Depends(verify_ownership)` is not a list.

Even if wrapped in a list, `verify_ownership` expects an `order_id` parameter, not `customer_id`. FastAPI would treat `order_id` as a required **query** parameter and compare that single order's owner to the JWT. Semantically wrong.

**Intended response:** `list[Order]` for the customer.

### `PUT /api/orders/{order_id}`

**Auth:** intended ownership. Same broken dependency syntax.

Body `OrderUpdate` allows changing `cust_id`, `total_amount`, `payment_method`, and `order_status`. No transition rules, no audit trail.

### `GET /api/orders/{order_id}/bill`

**Auth:** intended ownership. Same broken dependency syntax.

**Behavior:** loads the order, loads cart rows, loads each product, computes line subtotals and grand total.

**200 — `FinalBillResponse`**
```json
{
  "order_no": 42,
  "date": "2026-12-03T10:15:30",
  "total": 145.0,
  "items": [
    { "product": "Classic Choco Chip", "quantity": 2, "prod_price": 45.0, "subtotal": 90.0 },
    { "product": "Red Velvet Cream", "quantity": 1, "prod_price": 55.0, "subtotal": 55.0 }
  ]
}
```

`404` if the order does not exist. Missing products are silently skipped.

### `DELETE /api/orders/{order_id}`

**Auth:** intended ownership. Same broken dependency syntax. Deletes only the `orders` row; dependent `cart`/`gcash_payments`/`fulfillment` rows are not handled (GCash cascades; cart and fulfillment restrict).

### `GET /api/orders/admin/details`

**Auth:** Admin.

**Query parameters**

| Name | Type | Default | Bounds |
|---|---|---|---|
| `page` | `int` | `1` | `ge=1` |
| `page_size` | `int` | `20` | `1..100` |

**Behavior:** one PostgREST query joining `orders → customers!inner → cart → products`, ordered by `ord_time desc`, ranged. `OrderService._format_orders_dto` converts rows into `OrderResponse` dicts.

**200** → `list[OrderResponse]`.

⚠️ Selects `orders.total_amount` → fails on current DDL.

---

## 8. Cart

Cart rows are order line items. There is no separate "shopping cart" table for pre-order use; `ord_id` must already exist.

### `POST /api/cart`

**Auth:** none (⚠️). Body `CartCreate`:

```json
{ "ord_id": 42, "prod_id": 101, "cart_quan": 2 }
```

**201** → `Cart`. Duplicate `(ord_id, prod_id)` rows are allowed. No `cart_quan > 0` validation.

### `GET /api/cart`

**Auth:** none (⚠️). Returns every row.

### `GET /api/cart/order/{order_id}`

**Auth:** none (⚠️). Returns `list[Cart]`; empty list if none.

### `DELETE /api/cart/order/{order_id}/product/{product_id}`

**Auth:** none (⚠️). **Broken twice:**
1. `CartRepository.check_item_in_cart` queries columns `order_id` and `product_id`, which do not exist (actual: `ord_id`, `prod_id`).
2. The delete uses uppercase `"ORD_ID"` / `"PROD_ID"`; PostgREST is case-sensitive.

Expect a 500/PostgREST error.

### `POST /api/cart/order/{order_id}/bulk`

**Auth:** none (⚠️).

**Body:** `list[dict[str, int]]`, expected lowercase keys by the repo:

```json
[
  { "prod_id": 101, "cart_quan": 2 },
  { "prod_id": 102, "cart_quan": 1 }
]
```

The docstring says `"PROD_ID"` / `"CART_QUAN"`; that is wrong. Missing keys raise `KeyError` → 500.

**201** → the full cart for the order.

---

## 9. Inventory

### `POST /api/inventory`

**Auth:** none (⚠️). Body `InventoryCreate`.

```json
{ "inv_ing_name": "All-Purpose Flour", "inv_stock": 50.0, "inv_uom": "kg", "inv_rt": 5.0 }
```

**201** → `Inventory`.

### `GET /api/inventory`

**Auth:** none (⚠️). Returns all rows.

### `GET /api/inventory/{inv_id}`

**Auth:** none (⚠️). `200` / `404`.

### `POST /api/inventory/deduct-by-order/{order_id}`

**Auth:** none (⚠️).

Deducts ingredients for every cart line using the BOM:
`inv_stock -= bom_quan_req × cart_quan` for each ingredient.

**200**
```json
{ "message": "Inventory updated for order 42." }
```

**Defects**
- Non-idempotent: calling twice deducts twice.
- No sufficiency check; the DB `CHECK (inv_stock >= 0)` turns over-deduction into a 500.
- Not transactional across ingredients.
- No record of which order consumed what.

### `DELETE /api/inventory/{inv_id}`

**Auth:** none (⚠️). `404` / `200`. FK from `bom` may block.

### `PATCH /api/inventory/{inv_id}/adjust-stock`

**Auth:** none (⚠️).

**Query parameter:** `amount` (Decimal, required). Positive = restock, negative = usage.

`PATCH /api/inventory/3/adjust-stock?amount=-2.5`

**200** → updated `Inventory`. `404` / `500`.

### `PUT /api/inventory/{inv_id}`

**Auth:** none (⚠️). Body `InventoryUpdate`. Empty payload → `400 "No valid fields provided for update."`; `404`; `200 Inventory`.

---

## 10. BOM

### `POST /api/bom`

**Auth:** none (⚠️).

**Body — `BomBulkCreate`**
```json
{
  "prod_id": 101,
  "ingredients": [
    { "inv_id": 1, "bom_quan_req": 0.25 },
    { "inv_id": 2, "bom_quan_req": 0.1 }
  ]
}
```

Empty `ingredients` → `400 "Ingredients collection cannot be empty."`. Inserts all rows in one PostgREST batch.

**201** → `list[Bom]`. `500` on DB error.

### `GET /api/bom`

**Auth:** none (⚠️). All rows.

### `GET /api/bom/{bom_id}`

**Auth:** none (⚠️). `200` / `404`.

### `GET /api/bom/product/{product_id}`

**Auth:** none (⚠️). Ingredients/quantities for a product. Empty list if none.

### `GET /api/bom/ingredient/{inventory_id}`

**Auth:** none (⚠️). Despite the summary ("products using an ingredient"), returns **BOM rows**, not products.

### `PUT /api/bom/{bom_id}`

**Auth:** none (⚠️). Body `BomUpdate`. `404` / `500` / `200`.

### `DELETE /api/bom/{bom_id}`

**Auth:** none (⚠️). `404` / `200`.

---

## 11. Fulfillment / Delivery / Pickup

### `POST /api/fulfillment`

**Auth:** none (⚠️). Body:
```json
{ "fulfillment_type": "Delivery" }
```
`Delivery` or `Pick_Up` only (pattern). **201** → `Fulfillment`.

### `GET /api/fulfillment`

**Auth:** none (⚠️). All rows.

### `GET /api/fulfillment/{fulfillment_id}`

**Auth:** none (⚠️). `200` / `404`.

### `PUT /api/fulfillment/{fulfillment_id}`

**Auth:** none (⚠️). Body `FulfillmentUpdate`. `404` / `500` / `200`.

### `DELETE /api/fulfillment/{fulfillment_id}`

**Auth:** none (⚠️). `404` / `200`. FK from `orders` may block.

---

### `POST /api/delivery`

**Auth:** none (⚠️).

**Body — `DeliveryCreate`**
```json
{
  "rider_id": 1,
  "address": "123 Rizal St, Legazpi City",
  "contact_name": "Ada Lovelace",
  "contact_number": "+639171234567",
  "note": "Near the blue gate",
  "floor_unit_num": "2F"
}
```

⚠️ **Cannot succeed:** `DeliveryCreate` has no `fulfillment_id`, but `delivery.fulfillment_id` is `NOT NULL`. The insert omits it. Add `fulfillment_id` to the create model (or accept it as a path/query parameter).

### `GET /api/delivery`

**Auth:** none (⚠️). All rows.

### `GET /api/delivery/{fulfillment_id}`

**Auth:** none (⚠️). `200` / `404`.

### `GET /api/delivery/rider/{rider_id}`

**Auth:** none (⚠️). Deliveries assigned to a rider.

### `PUT /api/delivery/{fulfillment_id}`

**Auth:** none (⚠️). Body `DeliveryUpdate`. `404` / `500` / `200`.

### `DELETE /api/delivery/{fulfillment_id}`

**Auth:** none (⚠️). `404` / `200`.

---

### `POST /api/pickup`

**Auth:** none (⚠️).

**Body — `PickUpCreate`**
```json
{
  "preferred_time": "2026-12-05T14:00:00",
  "pick_up_location": "CookieKrave Main Branch - Daraga"
}
```

⚠️ **Cannot succeed** for the same reason as delivery: `PickUpCreate` lacks `fulfillment_id`, which is `NOT NULL`.

### `GET /api/pickup`

**Auth:** none (⚠️). All rows.

### `GET /api/pickup/{fulfillment_id}`

**Auth:** none (⚠️). `200` / `404`.

### `PUT /api/pickup/{fulfillment_id}`

**Auth:** none (⚠️). Body `PickUpUpdate`. `404` / `500` / `200`.

### `DELETE /api/pickup/{fulfillment_id}`

**Auth:** none (⚠️). `404` / `200`.

---

## 12. Riders

### `POST /api/riders`

**Auth:** none (⚠️).

**Body — `RiderCreate`**
```json
{ "rider_id": "1", "rider_name": "John Doe", "rider_contact_num": "+639111222333" }
```

`rider_id` is a **string** in the model but an **int** in the DB. A numeric string may be coerced by PostgREST; non-numeric ids fail.

**201** → `Rider`.

### `GET /api/riders`

**Auth:** none (⚠️). All rows.

### `GET /api/riders/{rider_id}`

**Auth:** none (⚠️). `200` / `404`.

### `PUT /api/riders/{rider_id}`

**Auth:** none (⚠️). Body is the **full `Rider` model**, including `rider_id`. Not a partial update. `404` / `500` / `200`.

### `PATCH /api/riders/{rider_id}/location`

**Auth:** none (⚠️).

**Query parameter:** `new_location` (str, required).

⚠️ **Always fails:** `RiderRepository.update_location` is commented out, and there is no `current_location` column. Expect `AttributeError` → 500.

### `DELETE /api/riders/{rider_id}`

**Auth:** none (⚠️). `404` / `200`. FK from `delivery` may block.

---

## 13. Reports

### `GET /api/reports/weekly`

**Auth:** none (⚠️).

**Query parameter:** `week_start` (`YYYY-MM-DD`, optional). Defaults to the current week's Monday.

**Behavior**
- Computes `week_end = week_start + 6 days`.
- Queries `orders` where `ord_time >= week_start` and `ord_time <= week_end` (date strings; the `lte` bound is midnight at the start of Sunday, so Sunday daytime orders are excluded).
- Revenue = sum of `total_amount` for `Completed` orders.
- Counts by the five DB statuses.

**200 — `WeeklySummary`**
```json
{
  "week_start": "2026-12-01",
  "week_end": "2026-12-07",
  "total_orders": 12,
  "completed_orders": 9,
  "total_revenue": "4320.00",
  "orders_by_status": {
    "Pending": 1,
    "Preparing": 1,
    "Out for Delivery": 0,
    "Completed": 9,
    "Cancelled": 1
  }
}
```

`422` for an invalid date. ⚠️ Fails if `orders.total_amount` is missing.

---

## 14. Known broken routes (quick list)

| Route | Why |
|---|---|
| `GET /api/auth/me` | Imports `get_current_user` from wrong module → app import fails |
| `POST /api/admin/invite-staff` | Imports `require_admin` from wrong module; uppercase `"STAFF"` table |
| `GET/PUT/DELETE /api/customers*` | Import failure in router (app-wide) |
| `PUT/DELETE/GET customer/bill /api/orders*` | `dependencies=Depends(...)` not a list → TypeError at startup |
| `GET /api/orders`, `/api/orders/{id}`, `/api/orders/admin/details` | Select missing `total_amount` column |
| `POST /api/orders` | Inserts missing `total_amount`; non-transactional |
| `POST /api/products` | Missing `prod_id` generation |
| `DELETE /api/cart/...` | Wrong column names (`order_id`/`product_id`, uppercase) |
| `POST /api/delivery` | Missing `fulfillment_id` in create model |
| `POST /api/pickup` | Missing `fulfillment_id` in create model |
| `PATCH /api/riders/{id}/location` | Missing repo method and DB column |
| `POST /api/inventory/deduct-by-order/{id}` | Non-idempotent; can violate stock check |

---

## 15. Suggested API contract fixes

1. **Router-level auth** on everything except `GET /`, `GET /products*`, and `POST /auth/me` (which validates internally).
2. **Derive identity** from `sub`; remove `cust_id` from `CreateOrderRequest`.
3. **Compute totals** from `cart` + `products`; remove `total_amount` from the request.
4. **Rename legacy fields** `ord_pay_meth` → `payment_method`, `ord_f_type` → `fulfillment_type`.
5. **Return consistent errors** (`{"detail": ...}`) and map DB constraint violations to `409`.
6. **Paginate** list endpoints (`limit`/`offset`, default 20, max 100).
7. **Add `fulfillment_id`** to delivery/pickup create models.
8. **Fix ownership dependency** to take `customer_id` and compare to `sub` (or scope the query by `sub`).
9. **Add a health endpoint** (`GET /health`) that checks config and DB connectivity.
10. **Version the API** (`/api/v1`) before external consumers depend on it.

---

**Related docs:** [AUTH.md](AUTH.md) · [MODELS.md](MODELS.md) · [SERVICES.md](SERVICES.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md)
