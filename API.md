# API Reference

**FastAPI · base path `/api` · 57 routes · OpenAPI at `/docs` (once the app boots)**

This is the complete route inventory with request/response shapes, auth requirements, and known defects. It reflects the current code, not the intended design. The `/api/customers` surface (5 routes) and `/api/auth/me` are gone/commented out after the kiosk pivot.

---

## 1. Conventions

| Item | Value |
|---|---|
| Base URL (dev) | `http://localhost:8000` |
| API prefix | `/api` (all routers except `GET /`) |
| Content type | `application/json` |
| Auth | Staff/admin only: `Authorization: Bearer <supabase-jwt>` **or** `sb-access-token` cookie. Guest routes take no token. |
| Validation errors | `422` with FastAPI's `{"detail": [...]}` |
| Business errors | `400` / `404` / `403` / `500` with `{"detail": "message"}` |
| Success delete | `{"message": "…"}` |
| Docs | `/docs`, `/redoc`, `/openapi.json` |

> Auth is **opt-in per route**. Only 10 of 57 remaining routes declare a guard; 47 are public. The app does not boot: `customer_repo` is still imported by `repository/__init__.py` (and reached through `deps.py`'s star import). `main.py` no longer imports the customer router or the commented-out `/auth` module. See [AUTH.md](AUTH.md) and the coverage matrix below.

---

## 2. Route inventory

### Root

| Method | Path | Auth | Handler |
|---|---|---|---|
| `GET` | `/` | Public | `main.root` |

### Auth

The `/auth` router is **not registered**: the module is entirely commented out and `main.py` does not import it. There are no active auth endpoints.

| Method | Path | Auth | Handler |
|---|---|---|---|
| — | — | — | *(0 active routes)* |

### Admin

| Method | Path | Auth | Handler |
|---|---|---|---|
| `POST` | `/api/admin/invite-staff` | Admin | `endpoints.admin.invite_staff_member` |

### Customers — removed

The `customers` router, `Customer*` DTOs, and `CustomerRepository` were deleted in the kiosk pivot. The five old routes no longer exist:

| Method | Old path | Status |
|---|---|---|
| `POST` | `/api/customers` | ❌ Deleted |
| `GET` | `/api/customers` | ❌ Deleted |
| `GET` | `/api/customers/{customer_id}` | ❌ Deleted |
| `PUT` | `/api/customers/{customer_id}` | ❌ Deleted |
| `DELETE` | `/api/customers/{customer_id}` | ❌ Deleted |

Guest contact details now belong on `delivery` / `pickup` rows. See [DATABASE.md §3.2](DATABASE.md#32-customers--removed-kiosk-pivot).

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
| `POST` | `/api/orders` | **Public** (guest) | `create_order` |
| `GET` | `/api/orders` | Admin | `get_all_orders` |
| `GET` | `/api/orders/{order_id}` | **Public** | `get_order_by_id` |
| `GET` | `/api/orders/customer/{customer_id}` | ⚠️ Legacy `verify_ownership` | Stacked on `update_order` (no dedicated handler) |
| `PUT` | `/api/orders/{order_id}` | ⚠️ Legacy `verify_ownership` | `update_order` |
| `GET` | `/api/orders/{order_id}/bill` | ⚠️ Legacy `verify_ownership` | `get_final_bill` |
| `DELETE` | `/api/orders/{order_id}` | ⚠️ Legacy `verify_ownership` | `delete_order` |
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
| None (public) | 47 | Includes guest order create/get, products reads, and all writes to cart, inventory, BOM, fulfillment, delivery, pickup, riders |
| `get_current_user` | 0 | `/auth/me` is commented out; no route uses it directly |
| `require_admin` | 6 | Product create/update/delete, order list, order admin details, admin invite |
| Legacy `verify_ownership` | 4 | Order update/delete/bill/customer list — can never pass without a customer JWT |
| **Total** | **57** | 10 declared guards, 47 public |

> 5 customer routes and 1 auth route were removed/commented out (63 → 57). The `admin` and `orders` modules import auth from the fixed location, but `repository/__init__.py` imports the deleted customer repo, so **no route is reachable today**.

---

## 4. Root & auth

### `GET /`

Public health/hello.

**200**
```json
{ "message": "Welcome to CookieKrave Backend API!" }
```

---

### `/api/auth/*` — no active routes

`app/api/endpoints/auth.py` is entirely commented out: it defines no `router` object. `app/main.py` no longer imports or registers it, so the module cannot block startup. There is no login, logout, refresh, or profile endpoint in this service.

Current status:

- `GET /api/auth/me` → **404** (route does not exist).
- Re-enabling the commented `from app.api.endpoints.auth import router` in `main.py` would raise `ImportError` until a real router is restored.
- The old handler lazily provisioned a `customers` row from JWT metadata. That design is obsolete with guest ordering.
- When rebuilt, `/auth/me` should return staff-only shape: `{user: {id, email, role, staff_id}}`.

See [AUTH.md §6](AUTH.md#6-auth-routes).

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
- Postgres folds unquoted identifiers to lowercase; `"STAFF"` is quoted in PostgREST and will not resolve to `staff`. The insert fails.
- Invited role is `manager`, but `require_admin` only accepts `admin`, so invitees cannot use admin routes.
- `invite_user_by_email` is synchronous in supabase-py v2; calling it without awaiting may be fine, but verify against the installed version.

---

## 5. Customers — removed

The customer surface was deleted with the kiosk pivot:

| Removed artifact | Status |
|---|---|
| `app/api/endpoints/customer.py` | ❌ Deleted |
| `app/dto/customer.py` (`Customer*` models) | ❌ Deleted |
| `app/repository/customer_repo.py` (`CustomerRepository`) | ❌ Deleted |
| `app/db/01_customers.sql` | ❌ Deleted |
| `POST/GET/PUT/DELETE /api/customers*` | ❌ Gone |

Guest identity is per order. Use `delivery.contact_name`, `delivery.contact_number`, the delivery address, or the pickup schedule instead of a customer profile. There is no customer sign-in, customer JWT, or customer-scoped authorization left.

> **Pending cleanup:** `orders.cust_id` still has a foreign key to the missing `customers` table, and `CustomerRepository` is still imported in `repository/__init__.py` (and pulled into `deps.py` by its star import). See [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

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

**Auth:** none — intended for guest/kiosk ordering. Clients send no token.

**Body — `CreateOrderRequest`**

```json
{
  "total_amount": 145.0,
  "ord_pay_meth": "GCash",
  "ord_f_type": "Delivery",
  "prod_ids": [101, 101, 102],
  "reference_no": "GC-123456789"
}
```

- `cust_id` has been removed from `CreateOrderRequest`; there is no guest identity to send.
- `total_amount` is **still required** from the client; it is never recomputed.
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
2. Insert `orders(total_amount, payment_method, fulfillment_id)`. The service no longer sends `cust_id`.
3. Insert one `cart` row per distinct product.
4. If GCash, insert `gcash_payments(ord_id, reference_no, amount)`.

**Defects**
- ⚠️ **Insert fails in practice:** `orders.cust_id` is still `NOT NULL` and has a foreign key to the deleted `customers` table. The app no longer supplies a value, so every order insert fails until the column/FK is dropped.
- Caller chooses `total_amount`; never recomputed from products.
- Not transactional: failures after step 1 leave orphan rows.
- Only the root `fulfillment` row is created; no `delivery`/`pick_up` details.
- No stock check or deduction; no BOM validation.
- Status is not accepted in the request; always defaults to `Pending`.

---

### `GET /api/orders`

**Auth:** Admin (new since the pivot). Returns **all** orders, no pagination. Response `list[Order]`.

`total_amount` **does** exist in `07_orders.sql:18`, so the select is valid. The `Order` model no longer includes the legacy `cust_id`.

### `GET /api/orders/{order_id}`

**Auth:** none (⚠️). `200 Order` / `404`.

This is the guest lookup route, but it takes a **sequential integer** and performs no order-code/contact check. Anyone can enumerate `/api/orders/1`, `/2`, `/3`.

### `GET /api/orders/customer/{customer_id}`

**Auth:** legacy `verify_ownership` (obsolete). **Should be deleted with the kiosk cleanup.**

- The decorator is stacked above `update_order`, so the route is registered but there is no dedicated handler. `verify_ownership` still expects a query `order_id`, and `update_order` still expects an `OrderUpdate` body.
- The check is `orders.cust_id == JWT.sub`; guest orders have no customer JWT, so it always returns 403.
- `OrderRepository.get_orders_by_customer` has been deleted, so there is no customer query behind the route either.

**Intended response:** `list[Order]` for the customer. In the kiosk model this route has no meaning.

### `PUT /api/orders/{order_id}`

**Auth:** legacy `verify_ownership` (obsolete). The check always fails for guests and admins, so the route is effectively unusable.

Body `OrderUpdate` allows changing `total_amount`, `payment_method`, and `order_status`. No transition rules, no audit trail.

### `GET /api/orders/{order_id}/bill`

**Auth:** legacy `verify_ownership` (obsolete). Same always-403 problem.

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

**Auth:** legacy `verify_ownership` (obsolete). Same always-403 problem. Deletes only the `orders` row; dependent `cart`/`gcash_payments`/`fulfillment` rows are not handled (GCash cascades; cart and fulfillment restrict).

### `GET /api/orders/admin/details`

**Auth:** Admin.

**Query parameters**

| Name | Type | Default | Bounds |
|---|---|---|---|
| `page` | `int` | `1` | `ge=1` |
| `page_size` | `int` | `20` | `1..100` |

**Behavior:** one PostgREST query joining `orders → cart → products`, ordered by `ord_time desc`, ranged. The query still embeds `customers!inner` and selects `cust_*` columns. `OrderService._format_orders_dto` converts rows into `OrderResponse` dicts and no longer reads a `customer` block.

**200** → `list[OrderResponse]`.

⚠️ **Fails:** `customers` no longer exists, so `customers!inner` cannot resolve. Replace the join with guest/delivery fields or remove it ([P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete)). `total_amount` itself is present in the DDL.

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

`422` for an invalid date. `orders.total_amount` exists, so the query's column reference is valid; the route is still public and exposes revenue.

---

## 14. Known broken routes (quick list)

| Route | Why |
|---|---|
| `ALL` | `ModuleNotFoundError: app.repository.customer_repo` from `repository/__init__.py:4` → app does not import |
| `/api/auth/*` | 0 active routes; whole module commented out. Not imported by `main.py`. |
| `POST /api/admin/invite-staff` | Uppercase `"STAFF"` table in PostgREST insert |
| `GET /api/orders/customer/{customer_id}` | Legacy `verify_ownership` requires a nonexistent `order_id` and a customer JWT; the decorator is stacked on `update_order` |
| `PUT`/`DELETE`/`GET .../bill` `/api/orders/{id}` | Legacy `verify_ownership` can never pass for guests or admins |
| `GET /api/orders/admin/details` | Joins deleted `customers!inner`; the formatter no longer reads a `customer` block |
| `POST /api/orders` | `orders.cust_id` is `NOT NULL` with a dangling FK, so the insert fails; non-transactional |
| `POST /api/products` | Missing `prod_id` generation (`int primary key`, no default/identity) |
| `DELETE /api/cart/...` | Wrong column names (`order_id`/`product_id`, uppercase) |
| `POST /api/delivery` | Missing `fulfillment_id` in create model |
| `POST /api/pickup` | Missing `fulfillment_id` in create model |
| `PATCH /api/riders/{id}/location` | Missing repo method and DB column |
| `POST /api/inventory/deduct-by-order/{id}` | Non-idempotent; can violate stock check |

---

## 15. Suggested API contract fixes

1. **Finish the kiosk cleanup first:** remove the `CustomerRepository` re-export, replace `deps.py`'s star import, drop `cust_id` from the SQL schema and admin join, and remove the legacy ownership route/guard. (`customer_service.py` and the DTO `cust_id` fields are already gone.)
2. **Router-level auth** on everything except `GET /`, product reads, guest order create, delivery/pickup creation, and order lookup by opaque code.
3. **Remove identity from the guest body.** There is no `cust_id`; collect contact details on `delivery` / `pickup`.
4. **Compute totals** from `cart` + `products`; remove `total_amount` from the request.
5. **Rename legacy fields** `ord_pay_meth` → `payment_method`, `ord_f_type` → `fulfillment_type`.
6. **Return consistent errors** (`{"detail": ...}`) and map DB constraint violations to `409`.
7. **Paginate** list endpoints (`limit`/`offset`, default 20, max 100).
8. **Add `fulfillment_id`** to delivery/pickup create models.
9. **Replace ownership checks** with admin-only order mutations and an unguessable guest order code/token for lookup; delete `verify_ownership`.
10. **Add a health endpoint** (`GET /health`) that checks config and DB connectivity.
11. **Version the API** (`/api/v1`) before external consumers depend on it.

---

**Related docs:** [AUTH.md](AUTH.md) · [MODELS.md](MODELS.md) · [SERVICES.md](SERVICES.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md)
