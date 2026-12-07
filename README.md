# 🍪 CookieCrave Backend

**A FastAPI + Supabase backend for a cookie bakery: kiosk ordering, catalog, cart, payments, fulfillment, inventory, riders, and reporting.**

> **Kiosk pivot (December 2026): customer accounts are being removed.** Ordering is guest/kiosk-style: no customer sign-in, no customer profile, no `customers` table. Only staff/admin authenticate. The `customer` endpoint, `Customer*` DTOs, and `CustomerRepository` have been **deleted**, but the removal is **incomplete** — dangling `cust_id` and `customers` references still break startup and the SQL schema. See [Known Issues](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) and [Fix Plan](FIX_PLAN.md#01-p0-6--remove-the-dead-customer-imports-and-router).

> **Status: 🚧 mid-refactor — the app currently fails at import.** The deleted `CustomerRepository` is still imported by `app/repository/__init__.py`. See [Known Issues](KNOWN_ISSUES.md) for the open P0 blockers and [Fix Plan](FIX_PLAN.md) for the ordered repair path. Everything in this documentation describes the code **as it exists today**, including the broken parts.

> **Fixing it?** Read in this order: **[KNOWN_ISSUES.md](KNOWN_ISSUES.md)** (what is broken and why) → **[FIX_PLAN.md](FIX_PLAN.md)** (phased checklist) → **[TESTING.md](TESTING.md)** (how to prove each fix). For a quick mental model, start with **[ARCHITECTURE.md](ARCHITECTURE.md)** and **[DATABASE.md](DATABASE.md)**.

---

## What this service does

CookieCrave is a bakery order-management API. It serves one storefront flow and one operations audience:

| Consumer | Needs |
|---|---|
| **Guest / kiosk user** | Browse products, build an order (delivery or pickup), pay by cash or GCash, look up their own order. **No account, no sign-in.** |
| **Staff / admins** | Authenticate with Supabase Auth. Manage products, BOM recipes, inventory, riders, fulfillments, and weekly reports. |

> The customer-account side is gone. There is no `/api/customers`, no `Customer` model, and no customer repository. Guest contact details belong to the **order** (`delivery.contact_name` / `contact_number`), not to a persistent profile.

The backend is a thin, layered Python service over **Supabase (PostgreSQL + Auth + Storage)**. It does not run its own database. Supabase is the system of record; FastAPI owns validation, orchestration, and business rules.

---

## Tech stack

| Layer | Technology | Notes |
|---|---|---|
| Language | Python 3.11 | `requirements.txt` pins everything |
| Web framework | FastAPI 0.135 | Auto-generated OpenAPI at `/docs` |
| Server | Uvicorn | `uvicorn app.main:app --reload` |
| Database | PostgreSQL (Supabase) | Schema versioned in `app/db/*.sql` |
| DB access | `supabase-py` / PostgREST | No ORM; repositories wrap the client |
| Auth | Supabase Auth (JWT) | JWKS validation in `app/api/auth.py` |
| Validation | Pydantic v2 + pydantic-settings | Models in `app/dto`, wire schema in `app/schema` |
| Migrations | Plain SQL + `psycopg2` script | `scripts/init_db.py` |
| Password/secret handling | `SecretStr` | `app/config.py` |

---

## Architecture at a glance

```mermaid
flowchart LR
    subgraph Client
        K["Kiosk / guest browser<br/>(no account)"]
        FE["Staff dashboard<br/>localhost:3000"]
    end

    subgraph API["FastAPI · app/"]
        R["API routers<br/>app/api/endpoints"]
        A["Staff auth<br/>app/api/auth.py"]
        S["Services<br/>app/service"]
        RP["Repositories<br/>app/repository"]
        M["Pydantic models<br/>app/dto · app/schema"]
    end

    subgraph Supabase
        PG[("PostgreSQL<br/>public schema")]
        AUTH["Supabase Auth<br/>JWT + JWKS"]
        STORAGE["Storage<br/>product images"]
    end

    K -->|"HTTPS · no token"| R
    FE -->|"HTTPS + Bearer / cookie"| R
    R --> A
    R --> S
    R --> RP
    S --> RP
    R --> M
    S --> M
    RP -->|"PostgREST"| PG
    A -->|"JWKS verify"| AUTH
    R -.->|"image URLs"| STORAGE
```

**Layering rule:** `endpoint → service → repository → Supabase`. Endpoints validate HTTP input and shape responses. Services hold multi-step business logic. Repositories are the only code that talks to the database. See [ARCHITECTURE.md](ARCHITECTURE.md).

---

## Quick start

### Prerequisites

- Python 3.11+
- A Supabase project (URL + keys)
- PowerShell, Bash, or any shell

### 1. Clone and enter the backend

```powershell
cd CookieCrave-backend
```

### 2. Create the virtual environment

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1        # Windows PowerShell
# source .venv/bin/activate          # macOS / Linux
```

### 3. Install dependencies

```powershell
pip install -r requirements.txt
```

### 4. Configure environment

```powershell
Copy-Item .env.example .env
# then edit .env with your real Supabase values
```

> ⚠️ `.env.example` is **stale**. It uses `SUPABASE_ANON_KEY` / `SUPABASE_SERVICE_ROLE_KEY`, but `app/config.py` requires `SUPABASE_KEY` / `SUPABASE_KEY_ADMIN`. See [CONFIGURATION.md](CONFIGURATION.md#3-environment-variable-contract).

### 5. Initialize the database

```powershell
python -m scripts.init_db
```

This executes every `app/db/*.sql` file in sorted order. It is **not idempotent** — `CREATE TABLE` statements will fail on an existing database. See [DATABASE.md](DATABASE.md#7-initialization).

### 6. Run the API

```powershell
uvicorn app.main:app --reload --port 8000
```

- API root: <http://localhost:8000/>
- Swagger UI: <http://localhost:8000/docs>
- ReDoc: <http://localhost:8000/redoc>

> **Current reality:** step 6 fails with `ModuleNotFoundError: No module named 'app.repository.customer_repo'` — `app/repository/__init__.py` still imports the deleted customer repository. After that, `main.py` imports the deleted customer router, then `main.py:14` imports a nonexistent `router` from the fully commented-out `auth.py`. Fix [P0-6](FIX_PLAN.md#01-p0-6--remove-the-dead-customer-imports-and-router) first.

### 7. Optional: load sample data

```powershell
python -m scripts.add_sample_data
```

> ⚠️ `scripts/sample_data.sql` targets an **older schema** (`ord_pay_meth`, `ord_f_type`, `invoices`) and omits required primary keys. It will fail on a fresh database. See [KNOWN_ISSUES.md](KNOWN_ISSUES.md#p2-4--sample-data-targets-an-old-schema).

---

## Documentation index

All documentation lives at the repository root, next to this README.

| Document | What it covers |
|---|---|
| **[ARCHITECTURE.md](ARCHITECTURE.md)** | System context, layering, request lifecycle, module map, design decisions |
| **[DATABASE.md](DATABASE.md)** | Every table, column, constraint, enum, relationship, ERD, and schema drift |
| **[MODELS.md](MODELS.md)** | Every Pydantic model, field rules, and DB mapping |
| **[API.md](API.md)** | Complete endpoint reference: 57 remaining routes, auth status, payloads, quirks |
| **[AUTH.md](AUTH.md)** | Supabase JWT flow for staff/admin, guest-order access model, cookie handling |
| **[SERVICES.md](SERVICES.md)** | Order, supply-chain, and report service behavior |
| **[REPOSITORIES.md](REPOSITORIES.md)** | `BaseRepository` contract and every concrete repository |
| **[DATA_FLOWS.md](DATA_FLOWS.md)** | End-to-end flows: kiosk order, order creation, stock deduction, reporting |
| **[CONFIGURATION.md](CONFIGURATION.md)** | Environment variables, CORS, dependency notes, scripts, troubleshooting |
| **[KNOWN_ISSUES.md](KNOWN_ISSUES.md)** | Prioritized audit with file/line evidence and impact |
| **[FIX_PLAN.md](FIX_PLAN.md)** | Phased, checkbox-driven repair plan with verification commands |
| **[TESTING.md](TESTING.md)** | Current test coverage (none) and the proposed test matrix |
| **[CRITICAL_ISSUES.md](CRITICAL_ISSUES.md)** | Original full-stack review (frontend + backend), kept for history |

---

## Project structure

```text
CookieCrave-backend/
├── app/
│   ├── main.py                     # FastAPI app, CORS, router registration
│   ├── config.py                   # pydantic-settings, .env loading
│   ├── api/
│   │   ├── auth.py                 # JWT decode, require_admin, verify_ownership
│   │   ├── deps.py                 # Supabase client + service/repo factories
│   │   └── endpoints/              # One router per resource
│   │       ├── admin.py            # POST /admin/invite-staff
│   │       ├── auth.py             # /auth router — all routes currently commented out
│   │       ├── bom.py              # /bom
│   │       ├── cart.py             # /cart
│   │       ├── fullfillment.py     # /fulfillment, /delivery, /pickup
│   │       ├── inventory.py        # /inventory
│   │       ├── orders.py           # /orders
│   │       ├── products.py         # /products
│   │       ├── report.py           # /reports
│   │       └── riders.py           # /riders
│   │       # ❌ customer.py deleted (kiosk pivot)
│   ├── db/                         # 01_staff.sql … 09_gcash_payments.sql, 10_rpc.sql
│   │   └── supabase_client.py      # anon + admin clients
│   ├── dto/                        # Pydantic domain models
│   │   ├── bom.py, cart.py, enums.py, fullfillement.py,
│   │   ├── gcash.py, inventory.py, order.py, products.py,
│   │   └── report.py, rider.py, staff.py
│   │   # ❌ customer.py deleted (kiosk pivot)
│   ├── repository/                 # Supabase data access
│   │   ├── base_repo.py            # Generic CRUD
│   │   └── *_repo.py               # ❌ customer_repo.py deleted
│   ├── schema/
│   │   └── orders.py               # Wire schemas + legacy PostgREST join shapes
│   └── service/
│       ├── order_service.py
│       ├── report_service.py
│       └── supply_chain_service.py
├── scripts/
│   ├── init_db.py                  # Runs app/db/*.sql in order
│   ├── add_sample_data.py          # Runs sample_data.sql
│   └── sample_data.sql
├── requirements.txt
├── .env.example
└── *.md                            # ← all documentation lives here
```

---

## API at a glance

Base path: `/api` (except `GET /`).

| Router | Routes | Auth today | Purpose |
|---|---:|---|---|
| `/auth` | 0 | — | Router still registered, but every route is commented out |
| `/products` | 5 | Public reads, admin writes | Catalog + live availability |
| `/orders` | 8 | Admin list/details; public get/create; legacy `verify_ownership` elsewhere | Create, list, update, bill, admin view |
| `/cart` | 5 | **Open** | Order line items |
| `/inventory` | 7 | **Open** | Stock, restock, order deduction |
| `/bom` | 7 | **Open** | Recipes linking products to ingredients |
| `/fulfillment` | 5 | **Open** | Delivery / pickup discriminator |
| `/delivery` | 6 | **Open** | Delivery details + rider assignment |
| `/pickup` | 5 | **Open** | Pickup schedule |
| `/riders` | 6 | **Open** | Rider CRUD (+ broken location route) |
| `/reports` | 1 | **Open** | Weekly order/revenue summary |
| `/admin` | 1 | Admin | Invite staff (currently broken table casing) |
| ~~`/customers`~~ | ~~5~~ | — | **Removed with customer accounts (kiosk pivot)** |

Full details, payloads, and per-route warnings: **[API.md](API.md)**.

---

## Core data model (11 tables, customer table removed)

```mermaid
erDiagram
    FULFILLMENT ||--o{ ORDERS : fulfills
    FULFILLMENT ||--o| DELIVERY : "is a"
    FULFILLMENT ||--o| PICK_UP : "is a"
    RIDER ||--o{ DELIVERY : delivers
    ORDERS ||--o{ CART : contains
    PRODUCTS ||--o{ CART : "ordered as"
    PRODUCTS ||--o{ BOM : "made from"
    INVENTORY ||--o{ BOM : "used in"
    ORDERS ||--o| GCASH_PAYMENTS : "paid via"
    STAFF {
        uuid staff_id PK
        varchar staff_email UK
        varchar role
    }
    ORDERS {
        serial ord_id PK
        uuid cust_id "legacy, pending removal"
        int fulfillment_id FK
        numeric total_amount
    }
```

> `customers` has been deleted. `orders.cust_id` survives as a **legacy column and FK** pointing at the missing table; it must be dropped (or redefined) as part of the kiosk migration. See [DATABASE.md §3.2](DATABASE.md#32-customers--removed-kiosk-pivot) and [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

Full DDL notes and drift: **[DATABASE.md](DATABASE.md)**.

---

## Environment variables

`app/config.py` **requires** all six of these at import time. Missing any one aborts startup.

| Variable | Required | Used by | Purpose |
|---|---|---|---|
| `SUPABASE_URL` | ✅ | `app/db/supabase_client.py` | Supabase project URL |
| `SUPABASE_KEY` | ✅ | `supabase` client | Anon/public key (RLS-bound) |
| `SUPABASE_KEY_ADMIN` | ✅ | `supabase_admin` client | Service-role key (bypasses RLS) |
| `DATABASE_URL` | ✅ | config only | Pooled Postgres URI |
| `DIRECT_URL` | ✅ | `scripts/init_db.py` | Direct Postgres URI for DDL |
| `SUPABASE_JWT_SECRET` | ✅ | config only | Legacy JWT secret (not currently read) |

Optional/consumed elsewhere: `NEXT_PUBLIC_*` values belong to the frontend. See [CONFIGURATION.md](CONFIGURATION.md).

---

## Scripts

| Command | What it does | Safe to re-run? |
|---|---|---|
| `python -m scripts.init_db` | Executes `app/db/*.sql` in lexical order | ❌ No |
| `python -m scripts.add_sample_data` | Executes `scripts/sample_data.sql` | ❌ No (and stale) |

---

## Testing

There are currently **zero automated tests**. `TESTING.md` defines the first smoke suite:

- Guest order create/lookup (no token)
- `POST /api/inventory/deduct-by-order/{id}` idempotency
- JWT guard coverage per router
- Schema/contract checks for order fields and status enums

See **[TESTING.md](TESTING.md)**.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `ModuleNotFoundError: No module named 'app.repository.customer_repo'` | `repository/__init__.py` still imports the deleted customer repository | [P0-6](FIX_PLAN.md#01-p0-6--remove-the-dead-customer-imports-and-router) |
| `ModuleNotFoundError: No module named 'app.api.endpoints.customer'` | `main.py` still imports the deleted customer router | Remove the import + `include_router` |
| `ImportError: cannot import name 'router' from 'app.api.endpoints.auth'` | `auth.py` is fully commented out and defines no `router` | Restore a minimal `router` or remove the import + `include_router` |
| `FileNotFoundError: .env file not found` | `.env` missing at backend root | Copy `.env.example` → `.env` |
| `ValidationError` for `SUPABASE_KEY` / `SUPABASE_KEY_ADMIN` | `.env.example` key names don't match config | Rename keys per [CONFIGURATION.md](CONFIGURATION.md#3-environment-variable-contract) |
| Admin routes always 403 | `require_admin` reads `staff` with the anon client and/or role is `manager` | Use service client + allow intended roles |
| GCash order leaves orphan rows | No transaction around fulfillment → order → cart → payment | [Phase 3.1](FIX_PLAN.md#31-transactional-order-creation) |
| `relation "customers" does not exist` | `orders.cust_id` FK still references the deleted table | Drop/redefine the column; see [DATABASE.md §6](DATABASE.md#6-proposed-reconciliation-ddl) |

---

## Project health

| Area | State |
|---|---|
| Compiles (`compileall`) | ✅ Pass |
| Imports (`import app.main`) | ❌ Fails |
| App boots | ❌ No |
| OpenAPI docs | ❌ Unreachable |
| Auth coverage | 🔴 10 of 57 remaining routes declare a guard (app does not boot) |
| Kiosk migration | 🟠 Customer code deleted; `cust_id`/`customers` references still break imports and SQL |
| Schema ↔ model agreement | 🔴 Multiple drift points |
| Automated tests | 🔴 None |
| Layer separation | 🟢 Repo → service → endpoint is consistently used |

The good news: the layering is sound and the domain is well understood. Most defects are contract drift and missing guards, not architectural rewrites. Work the [FIX_PLAN.md](FIX_PLAN.md) top to bottom.

---

## Naming note

The project is branded **CookieCrave**, but the API title and several comments say **CookieKrave**. This is cosmetic but appears in `app/main.py`, SQL comments, and the original review. Standardize on one name before launch.

---

## Contributing

- Keep the layer rule: routers never call Supabase directly; repositories never contain business rules.
- Every new router gets an auth dependency at **router level** (`dependencies=[Depends(...)]`) unless it is explicitly public.
- Add a Pydantic model + repository method + service method + endpoint + test for each new resource.
- Run `python -m compileall -q app` before committing. Once the app boots, also run `uvicorn app.main:app` and hit `/docs`.

---

<p align="center"><em>Built for a cookie bakery. Documented so the next fix is obvious.</em></p>
