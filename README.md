# 🍪 CookieCrave Backend

**A FastAPI + Supabase backend for a cookie bakery: catalog, cart, orders, payments, fulfillment, inventory, riders, and reporting.**

> **Status: 🚧 mid-refactor — the app currently fails at import.** See [Known Issues](KNOWN_ISSUES.md) for the two P0 startup blockers and [Fix Plan](FIX_PLAN.md) for the ordered repair path. Everything in this documentation describes the code **as it exists today**, including the broken parts.

> **Fixing it?** Read in this order: **[KNOWN_ISSUES.md](KNOWN_ISSUES.md)** (what is broken and why) → **[FIX_PLAN.md](FIX_PLAN.md)** (phased checklist) → **[TESTING.md](TESTING.md)** (how to prove each fix). For a quick mental model, start with **[ARCHITECTURE.md](ARCHITECTURE.md)** and **[DATABASE.md](DATABASE.md)**.

---

## What this service does

CookieCrave is a bakery order-management API. It supports two very different consumers:

| Consumer | Needs |
|---|---|
| **Customers** | Browse products, place orders (delivery or pickup), pay by cash or GCash, track orders |
| **Staff / admins** | Manage products, BOM recipes, inventory, riders, fulfillments, customers, and weekly reports |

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
| Validation | Pydantic v2 + pydantic-settings | Models in `app/model`, wire schema in `app/schema` |
| Migrations | Plain SQL + `psycopg2` script | `scripts/init_db.py` |
| Password/secret handling | `SecretStr` | `app/config.py` |

---

## Architecture at a glance

```mermaid
flowchart LR
    subgraph Client
        FE["Next.js frontend<br/>localhost:3000"]
    end

    subgraph API["FastAPI · app/"]
        R["API routers<br/>app/api/endpoints"]
        A["Auth dependencies<br/>app/api/auth.py"]
        S["Services<br/>app/service"]
        RP["Repositories<br/>app/repository"]
        M["Pydantic models<br/>app/model · app/schema"]
    end

    subgraph Supabase
        PG[("PostgreSQL<br/>public schema")]
        AUTH["Supabase Auth<br/>JWT + JWKS"]
        STORAGE["Storage<br/>product images"]
    end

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

> **Current reality:** step 6 fails with `ImportError: cannot import name 'require_admin' from 'app.api.deps'`. Fix [P0-1](FIX_PLAN.md#p0-1--fix-auth-imports) first.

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
| **[API.md](API.md)** | Complete endpoint reference: 63 routes, auth status, payloads, quirks |
| **[AUTH.md](AUTH.md)** | Supabase JWT flow, staff/admin checks, ownership, cookie handling |
| **[SERVICES.md](SERVICES.md)** | Order, supply-chain, report, and customer service behavior |
| **[REPOSITORIES.md](REPOSITORIES.md)** | `BaseRepository` contract and every concrete repository |
| **[DATA_FLOWS.md](DATA_FLOWS.md)** | End-to-end flows: login sync, order creation, stock deduction, reporting |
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
│   │       ├── auth.py             # GET /auth/me (lazy customer sync)
│   │       ├── bom.py              # /bom
│   │       ├── cart.py             # /cart
│   │       ├── customer.py         # /customers
│   │       ├── fullfillment.py     # /fulfillment, /delivery, /pickup
│   │       ├── inventory.py        # /inventory
│   │       ├── orders.py           # /orders
│   │       ├── products.py         # /products
│   │       ├── report.py           # /reports
│   │       └── riders.py           # /riders
│   ├── db/
│   │   ├── 00_staff.sql … 09_gcash_payments.sql
│   │   └── supabase_client.py      # anon + admin clients
│   ├── model/                      # Pydantic domain models
│   │   ├── bom.py, cart.py, customer.py, fullfillement.py,
│   │   ├── gcash.py, inventory.py, order.py, products.py,
│   │   └── report.py, rider.py, staff.py
│   ├── repository/                 # Supabase data access
│   │   ├── base_repo.py            # Generic CRUD
│   │   └── *_repo.py
│   ├── schema/
│   │   └── orders.py               # Wire schemas + PostgREST join shapes
│   └── service/
│       ├── order_service.py
│       ├── customer_service.py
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
| `/auth` | 1 | JWT | Validate token, lazy-create customer, return role |
| `/customers` | 5 | Mixed | CRUD customers |
| `/products` | 5 | Public reads, admin writes | Catalog + live availability |
| `/orders` | 8 | Mostly **open / broken** | Create, list, update, bill, admin view |
| `/cart` | 5 | **Open** | Order line items |
| `/inventory` | 7 | **Open** | Stock, restock, order deduction |
| `/bom` | 7 | **Open** | Recipes linking products to ingredients |
| `/fulfillment` | 5 | **Open** | Delivery / pickup discriminator |
| `/delivery` | 6 | **Open** | Delivery details + rider assignment |
| `/pickup` | 5 | **Open** | Pickup schedule |
| `/riders` | 6 | **Open** | Rider CRUD (+ broken location route) |
| `/reports` | 1 | **Open** | Weekly order/revenue summary |
| `/admin` | 1 | Admin | Invite staff (currently broken table casing) |

Full details, payloads, and per-route warnings: **[API.md](API.md)**.

---

## Core data model (12 tables)

```mermaid
erDiagram
    CUSTOMERS ||--o{ ORDERS : places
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
```

> `staff` is intentionally standalone; it mirrors Supabase Auth users who are employees.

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

- `POST /api/orders` happy path
- `POST /api/inventory/deduct-by-order/{id}` idempotency
- JWT guard coverage per router
- Schema/contract checks for `total_amount` and status enums

See **[TESTING.md](TESTING.md)**.

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `ImportError: cannot import name 'require_admin' from 'app.api.deps'` | Auth dependencies moved to `app.api.auth` but imports weren't updated | [P0-1](FIX_PLAN.md#p0-1--fix-auth-imports) |
| `TypeError: 'Depends' object is not iterable` | `dependencies=Depends(...)` instead of `dependencies=[Depends(...)]` in `orders.py` | [P0-2](FIX_PLAN.md#p0-2--fix-dependency-list-syntax) |
| `FileNotFoundError: .env file not found` | `.env` missing at backend root | Copy `.env.example` → `.env` |
| `ValidationError` for `SUPABASE_KEY` / `SUPABASE_KEY_ADMIN` | `.env.example` key names don't match config | Rename keys per [CONFIGURATION.md](CONFIGURATION.md#3-environment-variable-contract) |
| `column orders.total_amount does not exist` | Model/repo expects a column absent from `07_orders.sql` | [P0-3](FIX_PLAN.md#p0-3--resolve-the-total_amount-schema-drift) |
| Admin routes always 403 | `require_admin` reads `staff` with the anon client and/or role is `manager` | Use service client + allow intended roles |
| GCash order leaves orphan rows | No transaction around fulfillment → order → cart → payment | [Phase 3.1](FIX_PLAN.md#31-transactional-order-creation) |

---

## Project health

| Area | State |
|---|---|
| Compiles (`compileall`) | ✅ Pass |
| Imports (`import app.main`) | ❌ Fails |
| App boots | ❌ No |
| OpenAPI docs | ❌ Unreachable |
| Auth coverage | 🔴 10 of 63 routes declare a guard (app does not boot) |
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
