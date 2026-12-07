# Architecture

**CookieCrave Backend** — a layered FastAPI service over Supabase/PostgreSQL.

This document explains how the code is organized, how a request moves through it, and where the architecture is sound versus where it has drifted. It is written against the code as it exists today (December 2026).

---

## 1. System context

CookieCrave is now a **kiosk/guest ordering** system. Guests order without an account; only staff and admins sign in.

```mermaid
flowchart TB
    subgraph Kiosk["Kiosk / guest browser"]
        K["No account<br/>no token"]
    end

    subgraph Frontend["Staff dashboard · Next.js · localhost:3000"]
        UI["Pages + components"]
        SDK["Supabase JS client"]
        API["lib/api.ts"]
    end

    subgraph Backend["FastAPI · localhost:8000"]
        FASTAPI["app.main:app"]
    end

    subgraph Supabase["Supabase project"]
        AUTH["Auth<br/>staff/admin JWT + JWKS"]
        PG[("PostgreSQL<br/>public schema")]
        STORAGE["Storage<br/>product images"]
    end

    K -->|"public catalog + guest order"| FASTAPI
    UI --> SDK
    UI --> API
    SDK -->|"staff sign-in / token"| AUTH
    API -->|"Authorization: Bearer<br/>or sb-access-token cookie"| FASTAPI
    FASTAPI -->|"PostgREST + anon / service role"| PG
    FASTAPI -->|"JWKS fetch + verify"| AUTH
    UI -.->|"public image URLs"| STORAGE
```

**Boundaries**

- Only staff authenticate, directly against Supabase Auth. The backend never issues tokens.
- Guest identity is **per order**: contact details live on `delivery` / `pickup`, not in a `customers` table and not in a login session.
- The backend receives a Supabase-issued JWT for staff and verifies it via JWKS.
- All persistence goes through Supabase PostgREST (`supabase-py`), except schema initialization which uses `psycopg2` + `DIRECT_URL`.
- There is no ORM, no Alembic, no background worker, and no cache layer.

> **Migration state:** customer accounts are removed, but the codebase still carries `cust_id` through `orders`, `CreateOrderRequest`, `OrderCreate`, the PostgREST join in `orders_repo`, and SQL. Startup currently fails on the stale customer imports. See [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

## 2. Layered architecture

```mermaid
flowchart TD
    HTTP["HTTP request"] --> EP["Endpoint<br/>app/api/endpoints/*.py"]
    EP --> AUTH["Auth dependency<br/>app/api/auth.py"]
    EP --> DEP["DI factories<br/>app/api/deps.py"]
    EP --> SVC["Service<br/>app/service/*.py"]
    EP --> REPO["Repository<br/>app/repository/*.py"]
    SVC --> REPO
    REPO --> SB["supabase-py client"]
    SB --> PG[("PostgreSQL")]
    EP --> MODEL["Pydantic model<br/>app/dto/*.py"]
    SVC --> MODEL
    REPO --> MODEL
    EP --> SCHEMA["Wire schema<br/>app/schema/*.py"]
```

| Layer | Location | Responsibility | Must **not** |
|---|---|---|---|
| **Endpoint** | `app/api/endpoints/` | HTTP verbs, status codes, dependency wiring, request/response models | Contain SQL/PostgREST calls or multi-step business logic |
| **Auth dependency** | `app/api/auth.py` | JWT verification, admin role check | Touch business tables beyond the `staff` identity lookup |
| **DI factories** | `app/api/deps.py` | Build repositories/services with the right Supabase client | Hold state or business logic |
| **Service** | `app/service/` | Orchestration across repositories, calculations, rules | Know about HTTP or FastAPI |
| **Repository** | `app/repository/` | CRUD and query composition via PostgREST | Contain business policy |
| **Model** | `app/dto/` | Domain shape + field validation | Know about HTTP routes |
| **Wire schema** | `app/schema/` | Shapes specific to one endpoint/join | Be reused as a domain model |
| **DB schema** | `app/db/*.sql` | Source of truth for tables, enums, constraints | Be modified without updating models |

### Layer rules in practice

- Routers sometimes bypass services and call repositories directly (`products`, `bom`, `inventory`, `cart`, `riders`, `fulfillment`). This is acceptable for pure CRUD but means business rules can leak into routers.
- `OrderService` is the only true orchestrator: it composes fulfillment, order, cart, and GCash repositories.
- `SupplyChainService` composes BOM, inventory, and cart repositories.
- Repositories are thin wrappers; `BaseRepository` provides generic CRUD.
- `app/service/customer_service.py` was deleted during the kiosk pivot; no dead customer service remains.

---

## 3. Request lifecycle

### 3.1 Authenticated staff request (illustrative)

> Only **10 of 57** remaining routes declare a guard; guest routes such as `GET /api/orders/{id}` and `POST /api/orders` skip this sequence entirely. See [AUTH.md](AUTH.md).

```mermaid
sequenceDiagram
    autonumber
    participant C as Staff client
    participant F as FastAPI
    participant D as Auth dependency
    participant R as Router
    participant Repo as Repository
    participant S as Supabase
    participant PG as PostgreSQL

    C->>F: GET /api/orders/admin/details<br/>Authorization: Bearer &lt;jwt&gt;
    F->>D: resolve require_admin → get_current_user
    D->>D: read Bearer header, else sb-access-token cookie
    D->>S: fetch JWKS (cached by PyJWKClient)
    D->>D: jwt.decode(algorithms HS256/ES256, verify_aud=false)
    D->>S: select staff where staff_email = JWT.email
    D-->>F: payload {sub, email, role…} + staff row
    F->>R: invoke handler
    R->>Repo: get_admin_dashboard_orders(page, page_size)
    Repo->>S: orders.select("*, customers!inner(*), cart(*, products(*))")
    S->>PG: SQL
    PG-->>S: rows
    S-->>Repo: dicts
    Repo-->>R: rows
    R-->>C: 200 JSON
```

> The admin join still embeds `customers!inner`, which no longer exists in the schema. Until [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) is finished, the admin dashboard query cannot succeed.

### 3.2 Startup lifecycle

```mermaid
sequenceDiagram
    autonumber
    participant U as uvicorn
    participant M as app.main
    participant Cfg as app.config
    participant DB as app.db.supabase_client
    participant R as routers

    U->>M: import app.main
    M->>Cfg: import configs
    Cfg->>Cfg: load .env, validate 6 required secrets
    M->>DB: import supabase, supabase_admin
    DB->>DB: create_client(url, anon) + create_client(url, service)
    M->>R: import every endpoint module
    R-->>M: APIRouter objects
    M->>M: add CORS middleware
    M->>M: include_router(..., prefix="/api")
    M-->>U: app ready
```

> **Current failure points:** `app/main.py:4` imports `admin`, which imports `app.api.auth`, which imports `app.repository`, whose `__init__.py:4` still imports the **deleted** `customer_repo` → `ModuleNotFoundError`. Next, `app/main.py:7` imports the deleted `customer` endpoint, then `app/main.py:14` imports `router` from the fully commented-out `auth.py` → `ImportError`. Startup never reaches routing. See [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

## 4. Module map

### 4.1 Entry point

| File | Responsibility |
|---|---|
| `app/main.py` | Creates `FastAPI(title="CookieKrave API", version="1.0.0")`, configures CORS for `localhost:3000`, includes all routers under `/api`, exposes `GET /` |

### 4.2 API layer

| File | Prefix | Notes |
|---|---|---|
| `app/api/auth.py` | — | `get_current_user`, `require_admin`, `verify_ownership`; JWKS client is created at import time |
| `app/api/deps.py` | — | `get_supabase`, `get_staff_repository`, `get_order_repository`, `get_order_service`; the dead customer factory is gone, but `from app.repository import *` still pulls the broken package |
| `app/api/endpoints/auth.py` | `/auth` | **Entire module commented out — no `router` object.** `main.py:14` imports `router`, so it fails after the customer import is removed. Zero active routes. |
| `app/api/endpoints/admin.py` | — | `POST /admin/invite-staff`; uses service-role client |
| ~~`app/api/endpoints/customer.py`~~ | ~~`/customers`~~ | **Deleted** with the kiosk pivot; still imported by `app/main.py:7` |
| `app/api/endpoints/products.py` | `/products` | CRUD + live BOM availability |
| `app/api/endpoints/orders.py` | `/orders` | Create/list/get/update/delete/bill/admin details; includes guest routes and a legacy per-customer route |
| `app/api/endpoints/cart.py` | `/cart` | Add/list/by-order/bulk/remove |
| `app/api/endpoints/inventory.py` | `/inventory` | CRUD + adjust + deduct-by-order |
| `app/api/endpoints/bom.py` | `/bom` | Bulk create + queries |
| `app/api/endpoints/fullfillment.py` | `/fulfillment`, `/delivery`, `/pickup` | Exports a **list** of three routers |
| `app/api/endpoints/riders.py` | `/riders` | CRUD + location (broken) |
| `app/api/endpoints/report.py` | `/reports` | Weekly summary |

> `fullfillment.py` is intentionally (?) misspelled with three `l`s. Imports and module names match the misspelling. Renaming requires updating `main.py`, `deps.py`, models, and repositories.

### 4.3 Domain models

Active models live in **`app/dto/`**; `app/model/` no longer exists.

| File | Models |
|---|---|
| `app/dto/products.py` | `ProductBase`, `ProductCreate`, `Product`, `ProductUpdate` |
| `app/dto/inventory.py` | `UnitType`, `InventoryBase`, `InventoryCreate`, `Inventory`, `InventoryUpdate` |
| `app/dto/bom.py` | `BomBase`, `Bom`, `BomComponentCreate`, `BomBulkCreate`, `BomUpdate`, `BomCreate` |
| `app/dto/order.py` | `OrderBase`, `OrderCreate`, `Order`, `OrderUpdate` — still carries `cust_id` |
| `app/dto/cart.py` | `CartBase`, `Cart`, `CartCreate`, `CartUpdate` |
| `app/dto/fullfillement.py` | `Fulfillment*`, `Delivery*`, `PickUp*` |
| `app/dto/gcash.py` | `GCashPaymentCreate`, `GCashPayment`, `GCashPaymentUpdate` |
| `app/dto/rider.py` | `RiderBase`, `RiderCreate`, `RiderUpdate`, `Rider` |
| `app/dto/staff.py` | `StaffBase`, `Staff`, `StaffCreate`, `StaffUpdate` |
| `app/dto/report.py` | `WeeklySummary`; `OrderStatus` now lives in `app/dto/enums.py` |
| `app/dto/enums.py` | `OrderStatus` |
| `app/schema/orders.py` | `Raw*` TypedDicts (still includes `RawCustomer`), `OrderResponse`, `CustomerTarget`, `CreateOrderRequest` |
| ~~`app/dto/customer.py`~~ | **Deleted** — `CustomerBase`, `CustomerCreate`, `CustomerUpdate`, `Customer` no longer exist |

### 4.4 Services

| File | Class | Responsibility |
|---|---|---|
| `app/service/order_service.py` | `OrderService` | Create order across 4 tables, final bill, admin dashboard DTO |
| `app/service/supply_chain_service.py` | `SupplyChainService` | Deduct inventory from BOM; compute product availability |
| `app/service/report_service.py` | `ReportService` | Weekly aggregation |
| ~~`app/service/customer_service.py`~~ | ~~`SupplyChainService`~~ | **Deleted** with the kiosk cleanup |

### 4.5 Repositories

| File | Class | Table | PK field |
|---|---|---|---|
| `base_repo.py` | `BaseRepository[T,C,U]` | — | configurable |
| ~~`customer_repo.py`~~ | ~~`CustomerRepository`~~ | ~~`customers`~~ | **Deleted**; still imported by `repository/__init__.py:4` and pulled into `deps.py` via `from app.repository import *` |
| `product_repo.py` | `ProductRepository` | `products` | `prod_id` |
| `inventory_repo.py` | `InventoryRepository` | `inventory` | `inv_id` |
| `bom_repo.py` | `BOMRepository` | `bom` | `bom_id` |
| `orders_repo.py` | `OrderRepository` | `orders` | `ord_id` |
| `cart_repo.py` | `CartRepository` | `cart` | `cust_id` ⚠️ (wrong; no such column) |
| `fullfillment_repo.py` | `FulfillmentRepository` | `fulfillment` | `fulfillment_id` |
| | `DeliveryRepository` | `delivery` | `fulfillment_id` |
| | `PickUpRepository` | `pick_up` | `fulfillment_id` |
| `gcash_repo.py` | `GCashRepository` | `gcash_payments` | `ord_id` |
| `rider_repo.py` | `RiderRepository` | `rider` | `rider_id` |
| `staff_repo.py` | `StaffRepository` | `staff` | `staff_id` |

> `app/repository/__init__.py` still re-exports `CustomerRepository`, so importing **any** repository package member fails. This is the current first startup blocker.

---

## 5. Dependency injection

FastAPI dependencies are used for two things:

1. **Auth** — `get_current_user`, `require_admin`, `verify_ownership`.
2. **Object construction** — repositories and services.

```python
# app/api/deps.py (simplified)
def get_supabase():
    return supabase                       # anon client, module-level singleton

def get_order_repository(supabase=Depends(get_supabase)):
    return OrderRepository(supabase)

def get_order_service(supabase=Depends(get_supabase)):
    return OrderService(
        order_repo=OrderRepository(supabase),
        prod_repo=ProductRepository(supabase),
        cart_repo=CartRepository(supabase),
        fulfillment_repo=FulfillmentRepository(supabase),
        gcash_repo=GCashRepository(supabase),
    )
```

**Observations**

- The Supabase client is a process-wide singleton, so repositories are cheap and stateless.
- DI is centralized in `app/api/deps.py`; endpoint modules import the factories instead of redefining `get_supabase` (Resolved P3-4).
- `deps.py:8` still uses `from app.repository import *`. The dead `get_customer_repository` factory is gone, but importing `deps` still fails because the repository package itself fails to import.
- `get_staff_repository` uses the **anon** client, so RLS-protected `staff` reads can silently fail admin checks. The commented-out `/auth/me` used the **admin** client for the same lookup.

---

## 6. Cross-cutting concerns

### Configuration

`app/config.py` loads `.env` from the backend root using `pydantic-settings`. It raises `FileNotFoundError` if `.env` is missing and `ValidationError` if any of the six required keys are absent. All secrets are `SecretStr`.

### Supabase clients

| Client | Key | Intended use |
|---|---|---|
| `supabase` | `SUPABASE_KEY` (anon) | Normal requests; subject to RLS |
| `supabase_admin` | `SUPABASE_KEY_ADMIN` (service role) | Staff invites, `/auth/me` identity sync |

> The service-role key bypasses RLS. It must never reach the browser.

### CORS

Allowed origins are hard-coded to `http://localhost:3000` and `http://127.0.0.1:3000`. Production origins and the deployed frontend are not configured. `allow_credentials=True` is required for cookie-based auth.

### Error handling

- Most routers use `HTTPException` with 400/404/500.
- `OrderService.create_order` catches **all** exceptions and returns `{"status": "Failed", "error": str(e)}`; the endpoint converts that to HTTP 400. Partial writes are not rolled back.
- There is no global exception handler, no structured logging, and no request ID.

### Authentication

See [AUTH.md](AUTH.md) for the full flow. Summary:

- Staff/admin identity only. Guests never authenticate.
- JWT is read from `Authorization: Bearer` or the `sb-access-token` cookie.
- Signature is verified with JWKS (`HS256` and `ES256` allowed), audience verification disabled.
- `require_admin` checks `staff.staff_email == JWT.email` and `role == "admin"`.
- `verify_ownership` compares `orders.cust_id` to the JWT `sub`. With customer accounts removed this check can never pass for a guest order and should be deleted along with `cust_id` ([P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete)).

---

## 7. Architectural strengths

- **Clear folder boundaries.** A new developer can guess where a change belongs.
- **Generic repository.** `BaseRepository` removes repetitive CRUD and enforces one Supabase entry point.
- **Pydantic everywhere.** Request validation and response shaping are explicit; `from_attributes=True` is set consistently.
- **SQL-first schema.** `app/db/*.sql` is readable, ordered, and easy to diff.
- **Services where they matter.** Order creation and inventory deduction are isolated from HTTP.
- **Typed joins.** `app/schema/orders.py` documents the PostgREST nested response shape.

---

## 8. Architectural weaknesses

| Weakness | Evidence | Consequence |
|---|---|---|
| Auth is opt-in per route | Only 10 of 57 remaining routes declare a dependency; 4 of those use `verify_ownership` | Most data is publicly readable/writable |
| Business rules in routers | `products.py` computes availability inline; `inventory.py` calls `adjust_stock` directly | Rules are hard to reuse and test |
| Client-owned money/identity | `CreateOrderRequest` still accepts `cust_id` and `total_amount` | Price/identity tampering; guest orders have no real `cust_id` |
| Non-transactional writes | `OrderService.create_order` | Orphaned fulfillment/order/cart/payment rows |
| Incomplete kiosk migration | `customers` references in `repository/__init__.py`, `main.py`, `orders_repo.py`, `schema/orders.py`, SQL; `deps.py` still star-imports the broken package | App does not boot; order joins and inserts target a missing table |
| Schema drift | status enums, rider type, sample data | Runtime 400/500s and silent wrong behavior |
| Residual DI debt | `deps.py` star-imports the repository package | Import chain fails with a confusing name error |
| No pagination except admin view | `GET /orders`, `/inventory`, etc. return everything | Performance cliff as data grows |
| No tests / CI | — | Regressions are only found manually |
| Misnamed modules | `fullfillment.py`, `fullfillement.py` | Confusing onboarding |

The target-state recommendations and sequencing live in [FIX_PLAN.md](FIX_PLAN.md).

---

## 9. Target architecture (recommended)

```mermaid
flowchart TD
    EP["Routers<br/>router-level auth"] --> SVC["Services<br/>all business rules"]
    SVC --> RPC["Postgres RPC<br/>transactional order create"]
    SVC --> REPO["Repositories<br/>reads + simple writes"]
    REPO --> PG[("PostgreSQL")]
    RPC --> PG
    EP --> AUTH["Auth dependency<br/>verified JWT + role"]
```

Key changes:

1. **Router-level auth.** Add `dependencies=[Depends(get_current_user)]` to every staff router; keep catalog reads and guest order creation/lookup explicitly public. Remove the legacy order-ownership dependency.
2. **Server-derived money, no customer identity.** Guests submit contact/schedule details on `delivery` / `pickup`; `total_amount` is computed from cart + product prices inside a transaction. Drop `cust_id` from `CreateOrderRequest`, `OrderCreate`, and `orders`.
3. **Single transactional RPC** for order creation (`fulfillment → order → cart → payment`).
4. **One source of truth for contracts.** Align Pydantic models, SQL, and frontend types; generate or share an OpenAPI client.
5. **Idempotent inventory.** Deduct once on a specific status transition, check sufficiency, never go negative.
6. **Centralized DI** in `deps.py`; remove per-router factories and replace the repository star import with explicit imports.
7. **Observability.** Structured logs, no token printing, request IDs, health endpoint.
8. **Finish the kiosk pivot.** `customer_service.py` is already deleted; remove `customer` imports from `main.py` and `repository/__init__.py`, remove `cust_id` from the schema and the admin PostgREST join, and rework `verify_ownership` into a guest-safe lookup (order code / contact verification) or remove it.

---

## 10. How to add a new resource (convention)

1. Add `app/db/NN_resource.sql` with PK, FKs, constraints, and indexes.
2. Add `app/dto/resource.py` with `Base`, `Create`, `Update`, and read models.
3. Add `app/repository/resource_repo.py` extending `BaseRepository`.
4. Add `app/service/resource_service.py` only if there is multi-step logic.
5. Add `app/api/endpoints/resource.py`; make the auth intent explicit — staff-only (`require_admin` / `get_current_user`) or a documented guest route.
6. Register the router in `app/main.py` under `/api`.
7. Add a test under `tests/` (see [TESTING.md](TESTING.md)).
8. Update [API.md](API.md), [MODELS.md](MODELS.md), and [DATABASE.md](DATABASE.md).

---

**Related docs:** [DATABASE.md](DATABASE.md) · [MODELS.md](MODELS.md) · [API.md](API.md) · [AUTH.md](AUTH.md) · [SERVICES.md](SERVICES.md) · [REPOSITORIES.md](REPOSITORIES.md)
