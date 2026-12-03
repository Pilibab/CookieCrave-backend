# Architecture

**CookieCrave Backend** — a layered FastAPI service over Supabase/PostgreSQL.

This document explains how the code is organized, how a request moves through it, and where the architecture is sound versus where it has drifted. It is written against the code as it exists today (December 2026).

---

## 1. System context

```mermaid
flowchart TB
    subgraph Browser
        U["Customer / Staff"]
    end

    subgraph Frontend["Next.js app · localhost:3000"]
        UI["Pages + components"]
        SDK["Supabase JS client"]
        API["lib/api.ts"]
    end

    subgraph Backend["FastAPI · localhost:8000"]
        FASTAPI["app.main:app"]
    end

    subgraph Supabase["Supabase project"]
        AUTH["Auth<br/>JWT, OAuth, JWKS"]
        PG[("PostgreSQL<br/>public schema")]
        STORAGE["Storage<br/>product images"]
    end

    U --> UI
    UI --> SDK
    UI --> API
    SDK -->|"sign-in / token"| AUTH
    API -->|"Authorization: Bearer<br/>or sb-access-token cookie"| FASTAPI
    FASTAPI -->|"PostgREST + service role"| PG
    FASTAPI -->|"JWKS fetch + verify"| AUTH
    UI -.->|"public image URLs"| STORAGE
```

**Boundaries**

- The frontend authenticates directly with Supabase Auth. The backend never issues tokens.
- The backend receives a Supabase-issued JWT and verifies it via JWKS.
- All persistence goes through Supabase PostgREST (`supabase-py`), except schema initialization which uses `psycopg2` + `DIRECT_URL`.
- There is no ORM, no Alembic, no background worker, and no cache layer.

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
    EP --> MODEL["Pydantic model<br/>app/model/*.py"]
    SVC --> MODEL
    REPO --> MODEL
    EP --> SCHEMA["Wire schema<br/>app/schema/*.py"]
```

| Layer | Location | Responsibility | Must **not** |
|---|---|---|---|
| **Endpoint** | `app/api/endpoints/` | HTTP verbs, status codes, dependency wiring, request/response models | Contain SQL/PostgREST calls or multi-step business logic |
| **Auth dependency** | `app/api/auth.py` | JWT verification, admin role check, order ownership | Touch business tables beyond identity checks |
| **DI factories** | `app/api/deps.py` | Build repositories/services with the right Supabase client | Hold state or business logic |
| **Service** | `app/service/` | Orchestration across repositories, calculations, rules | Know about HTTP or FastAPI |
| **Repository** | `app/repository/` | CRUD and query composition via PostgREST | Contain business policy |
| **Model** | `app/model/` | Domain shape + field validation | Know about HTTP routes |
| **Wire schema** | `app/schema/` | Shapes specific to one endpoint/join | Be reused as a domain model |
| **DB schema** | `app/db/*.sql` | Source of truth for tables, enums, constraints | Be modified without updating models |

### Layer rules in practice

- Routers sometimes bypass services and call repositories directly (`products`, `customers`, `bom`, `inventory`, `cart`, `riders`, `fulfillment`). This is acceptable for pure CRUD but means business rules can leak into routers.
- `OrderService` is the only true orchestrator: it composes fulfillment, order, cart, and GCash repositories.
- `SupplyChainService` composes BOM, inventory, and cart repositories.
- Repositories are thin wrappers; `BaseRepository` provides generic CRUD.

---

## 3. Request lifecycle

### 3.1 Generic authenticated request

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant F as FastAPI
    participant D as Dependency
    participant R as Router
    participant Repo as Repository
    participant S as Supabase
    participant PG as PostgreSQL

    C->>F: GET /api/orders/42<br/>Authorization: Bearer &lt;jwt&gt;
    F->>D: resolve get_current_user
    D->>D: read Bearer header, else sb-access-token cookie
    D->>S: fetch JWKS (cached by PyJWKClient)
    D->>D: jwt.decode(algorithms HS256/ES256, verify_aud=false)
    D-->>F: payload {sub, email, role…}
    F->>R: invoke handler
    R->>Repo: get_by_id(42)
    Repo->>S: table("orders").select("*").eq("ord_id", 42)
    S->>PG: SQL
    PG-->>S: row
    S-->>Repo: dict
    Repo-->>R: Order model
    R-->>C: 200 JSON
```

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

> **Current failure points:** `admin.py`, `customer.py`, and `auth.py` import auth dependencies from the wrong module, so startup aborts before routing. After that is fixed, `orders.py` raises `TypeError: 'Depends' object is not iterable`. See [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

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
| `app/api/deps.py` | — | `get_supabase`, `get_staff_repository`, `get_order_repository`, `get_order_service` |
| `app/api/endpoints/auth.py` | `/auth` | `GET /me`; lazy-provisions customers; detects staff |
| `app/api/endpoints/admin.py` | — | `POST /admin/invite-staff`; uses service-role client |
| `app/api/endpoints/customer.py` | `/customers` | CRUD; mixed guards |
| `app/api/endpoints/products.py` | `/products` | CRUD + live BOM availability |
| `app/api/endpoints/orders.py` | `/orders` | Create/list/get/update/delete/bill/admin details |
| `app/api/endpoints/cart.py` | `/cart` | Add/list/by-order/bulk/remove |
| `app/api/endpoints/inventory.py` | `/inventory` | CRUD + adjust + deduct-by-order |
| `app/api/endpoints/bom.py` | `/bom` | Bulk create + queries |
| `app/api/endpoints/fullfillment.py` | `/fulfillment`, `/delivery`, `/pickup` | Exports a **list** of three routers |
| `app/api/endpoints/riders.py` | `/riders` | CRUD + location (broken) |
| `app/api/endpoints/report.py` | `/reports` | Weekly summary |

> `fullfillment.py` is intentionally (?) misspelled with three `l`s. Imports and module names match the misspelling. Renaming requires updating `main.py`, `deps.py`, models, and repositories.

### 4.3 Domain models

| File | Models |
|---|---|
| `app/model/customer.py` | `CustomerBase`, `CustomerCreate`, `CustomerUpdate`, `Customer` |
| `app/model/products.py` | `ProductBase`, `ProductCreate`, `Product`, `ProductUpdate` |
| `app/model/inventory.py` | `UnitType`, `InventoryBase`, `InventoryCreate`, `Inventory`, `InventoryUpdate` |
| `app/model/bom.py` | `BomBase`, `Bom`, `BomComponentCreate`, `BomBulkCreate`, `BomUpdate`, `BomCreate` |
| `app/model/order.py` | `OrderBase`, `OrderCreate`, `Order`, `OrderUpdate` |
| `app/model/cart.py` | `CartBase`, `Cart`, `CartCreate`, `CartUpdate` |
| `app/model/fullfillement.py` | `Fulfillment*`, `Delivery*`, `PickUp*` |
| `app/model/gcash.py` | `GCashPaymentCreate`, `GCashPayment`, `GCashPaymentUpdate` |
| `app/model/rider.py` | `RiderBase`, `RiderCreate`, `RiderUpdate`, `Rider` |
| `app/model/staff.py` | `StaffBase`, `Staff`, `StaffCreate`, `StaffUpdate` |
| `app/model/report.py` | `OrderStatus`, `WeeklySummary` |
| `app/schema/orders.py` | `Raw*` TypedDicts, `OrderResponse`, `CreateOrderRequest` |

### 4.4 Services

| File | Class | Responsibility |
|---|---|---|
| `app/service/order_service.py` | `OrderService` | Create order across 4 tables, final bill, admin dashboard DTO |
| `app/service/supply_chain_service.py` | `SupplyChainService` | Deduct inventory from BOM; compute product availability |
| `app/service/report_service.py` | `ReportService` | Weekly aggregation |
| `app/service/customer_service.py` | `SupplyChainService` ⚠️ | Lazy-create social customer (class is misnamed) |

### 4.5 Repositories

| File | Class | Table | PK field |
|---|---|---|---|
| `base_repo.py` | `BaseRepository[T,C,U]` | — | configurable |
| `customer_repo.py` | `CustomerRepository` | `customers` | `cust_id` |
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
- Several endpoint modules define their **own** `get_supabase` and repo factories instead of importing from `deps.py` (e.g., `products.py`, `cart.py`, `inventory.py`, `bom.py`, `riders.py`, `fullfillment.py`, `report.py`). This duplication is harmless but makes the wiring harder to change.
- `get_staff_repository` uses the **anon** client, while `/auth/me` uses the **admin** client for the same identity lookup. If RLS is enabled, admin checks will silently fail.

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

- JWT is read from `Authorization: Bearer` or the `sb-access-token` cookie.
- Signature is verified with JWKS (`HS256` and `ES256` allowed), audience verification disabled.
- `require_admin` checks `staff.staff_email == JWT.email` and `role == "admin"`.
- `verify_ownership` checks `orders.cust_id == JWT.sub`.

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
| Auth is opt-in per route | Only 10 of 63 routes declare a dependency; 4 more are malformed | Most data is publicly readable/writable |
| Business rules in routers | `products.py` computes availability inline; `inventory.py` calls `adjust_stock` directly | Rules are hard to reuse and test |
| Client-owned money/customer | `CreateOrderRequest` accepts `cust_id` and `total_amount` | Price/identity tampering |
| Non-transactional writes | `OrderService.create_order` | Orphaned fulfillment/order/cart/payment rows |
| Schema drift | `total_amount`, status enums, rider type, sample data | Runtime 400/500s and silent wrong behavior |
| Duplicated DI | Every router redefines `get_supabase` | Inconsistent clients and harder refactors |
| No pagination except admin view | `GET /orders`, `/customers`, etc. return everything | Performance cliff as data grows |
| No tests / CI | — | Regressions are only found manually |
| Misnamed modules | `fullfillment.py`, `customer_service.SupplyChainService` | Confusing onboarding |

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

1. **Router-level auth.** Add `dependencies=[Depends(get_current_user)]` to every router except explicitly public catalog reads. Add `require_admin` at router level for admin-only routers.
2. **Server-derived identity and money.** `cust_id` comes from `sub`; `total_amount` is computed from cart + product prices inside a transaction.
3. **Single transactional RPC** for order creation (`fulfillment → order → cart → payment`).
4. **One source of truth for contracts.** Align Pydantic models, SQL, and frontend types; generate or share an OpenAPI client.
5. **Idempotent inventory.** Deduct once on a specific status transition, check sufficiency, never go negative.
6. **Centralized DI** in `deps.py`; remove per-router factories.
7. **Observability.** Structured logs, no token printing, request IDs, health endpoint.

---

## 10. How to add a new resource (convention)

1. Add `app/db/NN_resource.sql` with PK, FKs, constraints, and indexes.
2. Add `app/model/resource.py` with `Base`, `Create`, `Update`, and read models.
3. Add `app/repository/resource_repo.py` extending `BaseRepository`.
4. Add `app/service/resource_service.py` only if there is multi-step logic.
5. Add `app/api/endpoints/resource.py` with a router-level auth dependency.
6. Register the router in `app/main.py` under `/api`.
7. Add a test under `tests/` (see [TESTING.md](TESTING.md)).
8. Update [API.md](API.md), [MODELS.md](MODELS.md), and [DATABASE.md](DATABASE.md).

---

**Related docs:** [DATABASE.md](DATABASE.md) · [MODELS.md](MODELS.md) · [API.md](API.md) · [AUTH.md](AUTH.md) · [SERVICES.md](SERVICES.md) · [REPOSITORIES.md](REPOSITORIES.md)
