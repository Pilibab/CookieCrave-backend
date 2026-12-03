# Data Flows

**End-to-end traces of the operations that matter.** Each flow shows what the code does today, where it breaks, and what the target should be.

---

## 1. First login & identity sync

```mermaid
sequenceDiagram
    autonumber
    participant U as User
    participant FE as Next.js
    participant SA as Supabase Auth
    participant API as FastAPI /auth/me
    participant DB as PostgreSQL

    U->>FE: Sign in with Google / email
    FE->>SA: OAuth / password grant
    SA-->>FE: access_token + refresh_token
    FE->>FE: store token (header and/or sb-access-token cookie)
    FE->>API: GET /api/auth/me
    API->>API: verify JWT via JWKS
    API->>DB: select staff where staff_id = sub (service role)
    alt staff
        API-->>FE: {user: {role: "admin"}}
    else customer
        API->>DB: select customers where cust_id = sub
        alt new customer
            API->>DB: insert customer from JWT metadata
        end
        API-->>FE: {user: {role: "customer"}}
    end
    FE->>FE: route to customer UI or admin dashboard
```

**Writes:** one `customers` row on first customer login. None for staff.

**Failure points**

| Point | Result |
|---|---|
| JWT invalid/expired | 401; frontend should refresh and retry |
| Missing `sub`/`email` | 401 |
| DB error | 500; no partial customer row because insert is a single statement |
| Duplicate email race | 500 (unique violation), not a friendly conflict |
| Staff row exists with different `staff_id` | Treated as customer |
| Staff row role `manager`/`baker` | Reported as `admin` by `/auth/me`, but blocked by `require_admin` |

**Target:** keep `/auth/me` as the single provisioning point, but return the actual role and use `staff_id` consistently for admin checks.

---

## 2. Product browsing with live availability

```mermaid
sequenceDiagram
    autonumber
    participant FE as Storefront
    participant API as GET /api/products
    participant PR as ProductRepository
    participant SC as SupplyChainService
    participant BR as BOMRepository
    participant IR as InventoryRepository
    participant DB as PostgreSQL

    FE->>API: GET /api/products?available_only=true
    API->>PR: get_available_product() / get_all() / search()
    PR->>DB: select products
    DB-->>PR: rows
    loop each product
        API->>SC: update_availability(prod_id)
        SC->>BR: get_stock(prod_id)
        BR->>DB: select bom where prod_id
        loop each ingredient
            SC->>IR: get_by_id(inv_id)
            IR->>DB: select inventory
        end
        SC-->>API: true if any ingredient short
    end
    API->>API: product.prod_available = not short
    API-->>FE: list[Product]
```

**Reads:** `products`, then `bom` + `inventory` per product.

**Behavior**
- `search` takes precedence over `available_only`.
- Availability is computed per **single unit** of the product.
- The computed `prod_available` is returned but **not saved**.
- If `available_only=true`, the list is filtered again after computation.

**Problems**
- N+1 queries; a 50-product catalog with 5 ingredients each issues ~300 queries.
- An ingredient missing from `inventory` is treated as sufficient.
- Does not account for the quantity a customer intends to order.
- No caching; every storefront load recomputes everything.

**Target:** a database view or RPC that returns products with a computed `can_make` flag in one query, or a cached availability table updated on stock changes.

---

## 3. Order placement (current)

```mermaid
sequenceDiagram
    autonumber
    participant FE as Checkout
    participant API as POST /api/orders
    participant OS as OrderService
    participant FR as FulfillmentRepository
    participant OR as OrderRepository
    participant CR as CartRepository
    participant GR as GCashRepository
    participant DB as PostgreSQL

    FE->>API: {cust_id, total_amount, ord_pay_meth, ord_f_type, prod_ids, reference_no}
    API->>OS: create_order(payload)
    OS->>FR: insert fulfillment(type)
    FR->>DB: insert
    DB-->>FR: fulfillment_id
    OS->>OR: insert order(cust_id, total_amount, payment_method, fulfillment_id)
    OR->>DB: insert
    alt insert fails (missing total_amount column)
        DB-->>OS: error
        OS-->>API: {status: "Failed"}
        Note over DB: fulfillment row remains (orphan)
    end
    DB-->>OR: order row
    OS->>OS: Counter(prod_ids) → quantities
    loop each product
        OS->>CR: insert cart(ord_id, prod_id, cart_quan)
        CR->>DB: insert
    end
    alt GCash
        OS->>OS: require reference_no
        OS->>GR: insert gcash_payments(ord_id, ref, amount)
        GR->>DB: insert
    end
    OS-->>API: {status: "Success", order_id, time}
    API-->>FE: 201
```

**Writes:** `fulfillment` → `orders` → `cart[]` → optional `gcash_payments`.

**Trust boundary:** everything in the request is client-controlled. The server validates shapes, not truth.

**Failure matrix**

| Step fails | Rows left behind |
|---|---|
| Fulfillment insert | none |
| Order insert | orphan `fulfillment` |
| Cart insert (one product) | orphan `fulfillment` + `orders`, partial cart |
| GCash missing reference | orphan `fulfillment` + `orders` + full cart |
| GCash insert | orphan `fulfillment` + `orders` + cart |
| Response serialization | all rows committed; client sees 500 and may retry → duplicates |

**Not performed**
- No price lookup or total recomputation.
- No stock check or deduction.
- No BOM validation.
- No product availability check.
- No delivery/pickup detail row.
- No payment verification.
- No idempotency key.

**Target flow**

```mermaid
sequenceDiagram
    autonumber
    participant FE as Checkout
    participant API as POST /api/orders
    participant DB as PostgreSQL RPC

    FE->>API: {fulfillment_type, items[], payment_method, reference_no}
    API->>API: cust_id = jwt.sub
    API->>DB: create_order_tx(cust_id, type, method, ref, items)
    DB->>DB: lock product/inventory rows
    DB->>DB: verify availability + compute total
    DB->>DB: insert fulfillment + order + cart + payment + ledger
    alt any failure
        DB-->>API: exception → rollback all
    end
    DB-->>API: order
    API-->>FE: 201 {order_id, total}
```

---

## 4. Fulfillment details (delivery / pickup)

Current order creation stops at the root `fulfillment` row. The subtype tables are separate and must be populated by additional requests.

```mermaid
flowchart LR
    O["POST /api/orders"] -->|"creates"| F["fulfillment<br/>type = Delivery | Pick_Up"]
    F -.->|"NOT created"| D["delivery<br/>rider, address, contact"]
    F -.->|"NOT created"| P["pick_up<br/>time, location"]
    D -.->|"POST /api/delivery"| X["❌ fails: no fulfillment_id in body"]
    P -.->|"POST /api/pickup"| Y["❌ fails: no fulfillment_id in body"]
```

**Why the subtype endpoints fail**

`DeliveryCreate` and `PickUpCreate` inherit from bases that do **not** include `fulfillment_id`; the read models add it. `BaseRepository.create` inserts only the create model's fields, so the `NOT NULL` FK is omitted.

**Fix:** add `fulfillment_id` to both create models and require it in the request, or create the subtype inside the order RPC.

---

## 5. GCash payment

```mermaid
flowchart TD
    A["Order payload: ord_pay_meth = GCash"] --> B{"reference_no present?"}
    B -->|no| C["raise ValueError"]
    C --> D["OrderService catches → status Failed"]
    D --> E["HTTP 400"]
    Note over D: fulfillment + order + cart already inserted
    B -->|yes| F["insert gcash_payments<br/>ord_id, reference_no, amount=client total"]
    F --> G["Success"]
```

**Properties**
- One payment per order (`ord_id` is the PK).
- Amount is copied from the client, not recomputed.
- No uniqueness on `reference_no`.
- No verification with GCash.
- Deleting the order cascades the payment.
- If the same order id is submitted twice, the second insert fails (PK conflict) after creating a second order? No — each order gets a new `ord_id`, so duplicate submissions create two orders and two payments with the same reference.

**Target:** verify reference format, enforce uniqueness, reconcile against a GCash statement or webhook, store the amount from the server-computed total.

---

## 6. Inventory deduction (current)

```mermaid
sequenceDiagram
    autonumber
    participant FE as Admin UI
    participant API as POST /inventory/deduct-by-order/{id}
    participant SC as SupplyChainService
    participant CR as CartRepository
    participant BR as BOMRepository
    participant IR as InventoryRepository
    participant DB as PostgreSQL

    FE->>API: deduct order 42
    API->>SC: update_inventory(42)
    SC->>CR: get_items_by_order(42)
    CR->>DB: select cart where ord_id = 42
    loop each cart line
        SC->>BR: get_stock(prod_id)
        BR->>DB: select bom where prod_id
        loop each ingredient
            SC->>IR: adjust_stock(inv_id, -bom_quan_req × cart_quan)
            IR->>DB: select inventory
            IR->>DB: update inventory set inv_stock = new
        end
    end
    API-->>FE: 200 message
```

**Problems**
- **Non-idempotent:** every call deducts again.
- **Not atomic:** failure mid-loop leaves partial deductions.
- **Race:** read-modify-write loses concurrent updates.
- **No sufficiency check:** over-deduction hits the DB check constraint → 500.
- **No ledger:** no record of consumption per order.
- **Manual trigger:** order creation does not deduct; the frontend must call this endpoint (and the review found it calls it twice on completion).

**Target**

1. Add `inventory_deducted_at` to `orders` (or a unique ledger row per order).
2. Deduct inside the status transition to `Preparing`, once.
3. Use `select … for update` + `update … where inv_stock >= needed`.
4. Insert `inventory_ledger(order_id, inv_id, quantity, reason, created_at)`.
5. Return `409` with the shortfall if stock is insufficient.

---

## 7. Order status lifecycle

The database enum is the source of truth:

```mermaid
stateDiagram-v2
    [*] --> Pending
    Pending --> Preparing
    Preparing --> Out_for_Delivery: Delivery
    Preparing --> Completed: Pick_Up
    Out_for_Delivery --> Completed
    Pending --> Cancelled
    Preparing --> Cancelled
    Out_for_Delivery --> Cancelled
    Completed --> [*]
    Cancelled --> [*]
```

**Current code**
- `POST /orders` always creates `Pending`.
- `PUT /orders/{id}` accepts any `OrderUpdate` value, including transitions the diagram forbids (e.g., `Completed → Pending`), and even `cust_id`/`total_amount` changes.
- No endpoint records who changed the status or when.
- No side effects on transition (no stock deduction, no `ord_fulfillment_time` set).
- The model also accepts `Confirmed`, `Baking`, `For Pickup`, which the DB rejects.

**Target:** a dedicated `PATCH /orders/{id}/status` endpoint with an allowed-transition table, role checks, and side effects (deduct stock on `Preparing`, set `ord_fulfillment_time` on `Completed`).

---

## 8. Weekly report

```mermaid
sequenceDiagram
    autonumber
    participant FE as Admin dashboard
    participant API as GET /reports/weekly
    participant RS as ReportService
    participant OR as OrderRepository
    participant DB as PostgreSQL

    FE->>API: ?week_start=2026-12-01
    API->>API: parse ISO date (422 if invalid)
    API->>RS: get_weekly_summary(date)
    RS->>RS: week_end = start + 6 days
    RS->>OR: get_orders_between(start, end)
    OR->>DB: select * where ord_time >= start and ord_time <= end
    DB-->>OR: orders
    RS->>RS: completed = status == "Completed"
    RS->>RS: revenue = sum(completed.total_amount)
    RS-->>API: WeeklySummary
    API-->>FE: JSON
```

**Problems**
- `lte(end)` uses midnight, excluding Sunday daytime.
- Revenue uses `total_amount`, absent from the DDL.
- "Revenue" is based on order creation time, not completion time.
- Loads all rows into Python; no SQL aggregation.
- Public endpoint exposes financials.

**Target:** SQL aggregate with a half-open `timestamptz` range, completion-based revenue, admin-only access.

---

## 9. Customer profile update

```mermaid
flowchart LR
    A["PUT /api/customers/{id}"] --> B["get_current_user"]
    B --> C{"any valid JWT"}
    C -->|yes| D["CustomerUpdate"]
    D --> E["repo.update(id, data)"]
    E --> F["200 Customer"]
```

**Problems**
- No check that `{id}` equals `jwt.sub`.
- Any authenticated user can update any customer.
- `exclude_none=True` means fields cannot be cleared.
- Email uniqueness race → 500.

**Target:** ignore the path id for customers and use `/api/customers/me`, or compare `{id}` to `sub` (admins may bypass).

---

## 10. Admin staff invite

```mermaid
flowchart TD
    A["POST /api/admin/invite-staff?email&name"] --> B["require_admin"]
    B --> C["supabase_admin.auth.admin.invite_user_by_email"]
    C --> D["new_user_id"]
    D --> E["insert into 'STAFF' (uppercase)"]
    E --> F["❌ relation \"STAFF\" does not exist"]
```

**Problems**
- Import error prevents startup.
- Uppercase quoted table/columns do not match the lowercase schema.
- Invited role `manager` is not accepted by `require_admin`.
- If the insert fails after the invite, the Auth user exists without a staff row.

**Target:** insert into `staff` with lowercase columns, assign the intended role, and wrap invite + insert in a compensating flow (delete the Auth user if the row insert fails).

---

## 11. Failure & orphan-state map

| Operation | Partial state possible | Cleanup exists? |
|---|---|---|
| Create order | fulfillment, order, cart, payment | ❌ |
| Deduct inventory | some ingredients deducted | ❌ |
| Invite staff | Auth user without staff row | ❌ |
| Delete order | payment cascades; cart/fulfillment remain | ❌ |
| Delete customer | blocked by orders | — |
| Delete product | blocked by cart/bom | — |
| Update customer | none | — |
| Create delivery/pickup | none (fails before insert) | — |

**Recommended invariant:** every multi-table operation is a single Postgres function/RPC. If it cannot be an RPC, add a compensating action and an idempotency key.

---

## 12. Read/write summary

| Flow | Tables read | Tables written | Transactional? |
|---|---|---|---|
| Login sync | `staff`, `customers` | `customers` | Single insert |
| Browse products | `products`, `bom`, `inventory` | — | — |
| Create order | — | `fulfillment`, `orders`, `cart`, `gcash_payments` | ❌ |
| Final bill | `orders`, `cart`, `products` | — | — |
| Deduct inventory | `cart`, `bom`, `inventory` | `inventory` | ❌ |
| Weekly report | `orders` | — | — |
| Customer update | `customers` | `customers` | Single update |
| Staff invite | Supabase Auth | `staff` | ❌ |

---

**Related docs:** [SERVICES.md](SERVICES.md) · [API.md](API.md) · [DATABASE.md](DATABASE.md) · [FIX_PLAN.md](FIX_PLAN.md)
