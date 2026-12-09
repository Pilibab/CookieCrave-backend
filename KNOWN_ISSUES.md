# Known Issues

**Backend audit — December 2026.**

This is the current, backend-focused defect register. It supersedes the backend portions of [`CRITICAL_ISSUES.md`](CRITICAL_ISSUES.md) (which remains useful for the frontend review). Every item includes evidence and a concrete fix.

Items that have been fixed are **not deleted** — they are moved to the [✅ Resolved](#-resolved) section at the bottom, with the evidence that closed them. Customer-account issues invalidated by the kiosk pivot are moved to [🪦 Obsolete](#-obsolete). Numbers are stable: a gap in the sequence (for example, no P1-3 or P1-7 in the open list) means that item is in the Obsolete or Resolved section.

**Verification performed while writing these docs:**

```text
python -m compileall -q app scripts   → COMPILE OK
python -c "import app.main"           → ModuleNotFoundError: No module named
                                        'app.repository.customer_repo'
                                        at app/repository/__init__.py:4
same import with customer_repo stubbed → IMPORT OK; 57 application routes
.env key names                        → SUPABASE_KEY / SUPABASE_KEY_ADMIN present
.env.example key names                → SUPABASE_ANON_KEY / SUPABASE_SERVICE_ROLE_KEY (mismatch)
FastAPI dependencies=Depends(...)     → fixed (all four sites now pass a list)
Static route count                    → 57 routes; 10 declare a guard; 0 reachable
                                        without the customer_repo stub
```

> **Kiosk pivot:** customer accounts were removed. The `customer` endpoint, `Customer*` DTOs, and `CustomerRepository` are deleted, but the removal is incomplete and currently blocks startup. That work is tracked as [P0-6](#p0-6--customer-removal-is-incomplete). Customer-account-specific issues that no longer apply are listed under [🪦 Obsolete](#-obsolete).

---

## Severity legend

| Level | Meaning |
|---|---|
| 🔴 **P0** | App cannot boot or the core order flow cannot work |
| 🟠 **P1** | Security or data-integrity defect that must be fixed before any deployment |
| 🟡 **P2** | Correctness/contract bug that causes wrong behavior in common paths |
| 🔵 **P3** | Quality, performance, maintainability, or polish |

---

## 🔴 P0 — Startup & core flow blockers

### P0-4 — Order creation is not transactional

**Severity:** 🔴 Critical · **Status:** Open

**File:** `app/service/order_service.py:88–130`

```python
fulfillment = self.fulfillment_repo.create(...)   # step 1
new_order   = self.order_repo.create(...)         # step 2
self.cart_repo.create_order_line(...)             # step 3 (N inserts)
self.gcash_repo.create(...)                       # step 4
except Exception:
    return {"status": "Failed", "error": str(e)}  # no rollback
```

**Impact:** any failure after step 1 leaves orphaned `fulfillment`, `orders`, `cart`, or `gcash_payments` rows. Retries create duplicates. The raw exception text is returned to the client.

**Fix:** one Postgres RPC that inserts fulfillment → order → cart → payment in a single transaction, validates stock/prices, and raises on failure. See [SERVICES.md §1.6](SERVICES.md#16-recommended-target) and [DATA_FLOWS.md §3](DATA_FLOWS.md#3-guest-order-placement-current).

**Acceptance:** simulate a GCash insert failure and verify no fulfillment/order/cart rows remain.

### P0-6 — Customer removal is incomplete

**Severity:** 🔴 Critical · **Status:** Open (partially resolved)

The kiosk pivot deleted the customer feature. The application-layer identity cleanup is mostly done, but the repository package still imports the deleted customer repository, and the order SQL/query layer still points at the missing `customers` table.

**Remaining**

| Location | Problem |
|---|---|
| `app/repository/__init__.py:4` | `from .customer_repo import CustomerRepository` → **first import failure** |
| `app/repository/__init__.py:21` | `"CustomerRepository"` still in `__all__` |
| `app/api/deps.py:8` | `from app.repository import *` still triggers the broken package import |
| `app/api/auth.py:105-118` | `verify_ownership` still compares `orders.cust_id` to the JWT `sub` |
| `app/api/endpoints/orders.py:10,70-75` | Still imports `verify_ownership`; the legacy `GET /orders/customer/{customer_id}` decorator is stacked onto `update_order` and has no handler |
| `app/api/endpoints/orders.py:82,112,123` | `PUT`, `/bill`, and `DELETE` still depend on `verify_ownership` |
| `app/repository/orders_repo.py:36-41` | Admin join still uses `customers!inner` and selects `cust_*` fields |
| `app/db/07_orders.sql:13,24-26` | `orders.cust_id` is `NOT NULL` with `fk_customer_id → customers(cust_id)` |
| `scripts/sample_data.sql:1-2,42-43` | Seeds the deleted `customers` table and `orders.cust_id` |
| `app/repository/cart_repo.py:12` | `pk_field="cust_id"` on a table with no such column (also P2-6) |

**Completed in the December cleanup**
- `app/main.py` no longer imports or registers the customer router; the dead `/auth` import and registration are commented out.
- `app/dto/order.py` and `app/schema/orders.py` no longer contain `cust_id`; `RawCustomer` and `CustomerTarget` are gone.
- `OrderService.create_order` no longer reads or writes `cust_id`; `_format_orders_dto` no longer reads a `customer` block.
- `OrderRepository.get_orders_by_customer` is gone.
- `app/service/customer_service.py` is deleted; `get_customer_repository` is gone from `deps.py`.

**Current startup chain (verified):**

```text
app.main
└── app.api.endpoints.admin
    └── app.api.auth
        └── app.api.deps
            └── app.repository.__init__:4
                └── .customer_repo  →  ModuleNotFoundError
```

This is now the **only** customer-related startup failure: `main.py` no longer imports the customer router, and it no longer imports or registers the commented-out `/auth` module. The old `app/dto/report.py` bare-import bug ([P0-5](#p0-5--appdtoreportpy-imports-the-nonexistent-top-level-dto-package)) is fixed.

**Verification (Dec 9):** pre-loading a stub for `app.repository.customer_repo` lets `import app.main` succeed and registers **57 application routes** (61 including FastAPI's four docs routes). Removing the two `repository/__init__.py` lines is therefore enough to boot the app; replacing the `deps.py` star import is still the right cleanup. The SQL/join/guard work below is still required before P0-6 can close.

**Impact:** app cannot boot because of the repository import; order inserts still fail because the SQL `orders.cust_id` column is `NOT NULL` and its FK references a table that no longer exists; the admin dashboard join cannot resolve; the legacy order-ownership routes can never pass for guests.

**Fix**
1. Remove `CustomerRepository` from `repository/__init__.py` (import + `__all__`); replace `deps.py`'s `from app.repository import *` with explicit imports.
2. Delete `verify_ownership` from `app/api/auth.py`; delete the legacy `GET /orders/customer/{customer_id}` route and its stacked decorator.
3. Remove `Depends(verify_ownership)` from `PUT`, `DELETE`, and `/bill`; make them admin-only in Phase 2.
4. Replace `customers!inner` in `orders_repo.py` with guest fulfillment fields, or remove the join.
5. Drop `fk_customer_id` and `cust_id` from the `orders` SQL (back up/backfill first).
6. Rewrite `scripts/sample_data.sql` without `customers`.
7. Fix `CartRepository`'s `pk_field` (P2-6).
8. Confirm no `customer`/`cust_id` matches remain under `app/` except comments/history.

**Acceptance:** `python -c "import app.main"` succeeds; a fresh `07_orders.sql` creates cleanly; a guest order inserts with no `cust_id`; no `customer`/`cust_id` matches remain under `app/` except historical comments.

---

## 🟠 P1 — Security & data integrity

### P1-1 — Most endpoints are unauthenticated

**Severity:** 🟠 High · **Status:** Open

Routers with **no** auth dependency at all:

| Router | File | Example exposure |
|---|---|---|
| Cart | `app/api/endpoints/cart.py:20` | Anyone can add/remove order lines |
| Inventory | `app/api/endpoints/inventory.py:35` | Anyone can delete stock, set negative adjustments |
| BOM | `app/api/endpoints/bom.py:19` | Anyone can rewrite recipes |
| Fulfillment | `app/api/endpoints/fullfillment.py:36` | Anyone can create/delete fulfillments |
| Delivery | `app/api/endpoints/fullfillment.py:41` | Anyone can read delivery addresses |
| Pickup | `app/api/endpoints/fullfillment.py:46` | Anyone can read pickup schedules |
| Riders | `app/api/endpoints/riders.py:20` | Anyone can CRUD riders |
| Reports | `app/api/endpoints/report.py:9` | Anyone can read revenue |
| Orders (guest routes) | `app/api/endpoints/orders.py:20–68` | Anyone can create orders or enumerate orders by id |
| Auth | `app/api/endpoints/auth.py` | 0 active routes; no login/logout/me |

**Impact:** full data exposure and tampering. Only 10 of 57 routes declare a guard, and the app does not import yet (P0-6), so none are currently reachable at all.

**Fix:** router-level dependencies:

```python
router = APIRouter(
    prefix="/inventory",
    tags=["inventory"],
    dependencies=[Depends(require_admin)],
)
```

Use `require_admin` for operational routers. Keep product reads and guest order create/lookup explicitly public; do not add a customer-scoped guard because customer accounts no longer exist.

**Acceptance:** an anonymous request to `/api/inventory`, `/api/reports/weekly`, and `GET /api/orders` returns 401; `GET /api/products` and `POST /api/orders` still work without a token.

---

### P1-2 — The client controls the order total

**Severity:** 🟠 High · **Status:** Open

**Evidence**
- `app/schema/orders.py:50` — `total_amount: float` is still required in `CreateOrderRequest`; `cust_id` has been removed.
- `app/service/order_service.py:80,99` — the client total is copied into `OrderCreate` and the GCash payment without recomputation.
- `app/api/endpoints/orders.py:19–37` — `POST /orders` has no auth dependency (intended for guests).

**Impact:** anyone can place an order and set the total to ₱0.01; the GCash amount copies the same value. The identity half of this issue is fixed, but the money half remains.

**Fix**
1. Compute `total_amount` from cart lines × current product prices inside the transaction.
2. Ignore/reject any client-supplied total.
3. Validate `prod_ids` exist and are available.

**Acceptance:** posting `total_amount: 0.01` still stores/charges the correct server-computed total.

---

### P1-4 — RLS is not enabled

**Severity:** 🟠 High · **Status:** Open

None of `app/db/*.sql` contains `alter table … enable row level security`. With RLS off, the anon key can read/write every table directly through PostgREST, bypassing FastAPI entirely.

**Impact:** endpoint auth alone is insufficient; anyone with the public anon key (shipped to browsers) can query Supabase directly.

**Fix:** enable RLS and add policies. See [AUTH.md §8](AUTH.md#8-database-rls) for a full policy sketch.

**Acceptance:** using only the anon key, `select * from orders` returns zero rows / permission denied. `customers` no longer exists and has no policy.

---

### P1-5 — Staff invite is broken and escalates incorrectly

**Severity:** 🟠 High · **Status:** Open

**File:** `app/api/endpoints/admin.py:10–30`

1. The bad `require_admin` import is fixed (see Resolved P0-1), but the route is still `async def` around blocking supabase calls.
2. Inserts into `"STAFF"` with `"STAFF_ID"`, `"STAFF_NAME"`, `"STAFF_EMAIL"`, `"ROLE"` (lines 21–26). Postgres folds unquoted names to lowercase; the quoted uppercase table does not exist.
3. Assigns `role = "manager"`, but `require_admin` only accepts `"admin"` (`app/api/auth.py:92`), so invitees cannot use admin routes.
4. If the staff insert fails, the Supabase Auth user remains without a staff row.

**Fix:** use lowercase `staff`/column names, choose the intended role, add `require_staff` for manager/baker routes, and delete the Auth user if the DB insert fails. Also make the route `def` (or use `asyncio.to_thread`) so the blocking calls do not stall the event loop.

**Acceptance:** invite a user, confirm a lowercase `staff` row with the expected role, and confirm that role can access its routes.

---

### P1-6 — Inventory deduction is non-idempotent and unsafe

**Severity:** 🟠 High · **Status:** Open

**Files**
- `app/service/supply_chain_service.py:20–39`
- `app/repository/inventory_repo.py:14–31`
- `app/api/endpoints/inventory.py:95–104`

**Problems**
- Every call deducts again; the frontend review found it called twice on completion.
- No stock sufficiency check; over-deduction violates `chk_current_stock` mid-loop.
- No transaction; partial deductions persist.
- Read-modify-write race (`current.inv_stock + amount`).
- No ledger/audit of which order consumed what.
- Deduction is triggered manually, not by the order lifecycle.

**Fix:** deduct once on `Pending → Preparing` inside a transaction; `select … for update`; check `inv_stock >= needed`; insert an `inventory_ledger` row; store `inventory_deducted_at` on the order.

**Acceptance:** calling the deduction twice changes stock once; insufficient stock returns 409 and changes nothing.

---

### P1-8 — Product creation cannot succeed

**Severity:** 🟠 High · **Status:** Open

- `app/db/02_products.sql:2` — `prod_id int primary key` with no `serial`/identity/default.
- `app/dto/products.py:30–35` — `ProductCreate` has no `prod_id`.

**Impact:** `POST /api/products` fails with a not-null violation on every stock schema.

**Fix:** add `generated always as identity` (or a sequence default) to `prod_id`, or add `prod_id` to `ProductCreate` and require the client to supply it. Prefer identity.

**Acceptance:** `POST /api/products` returns 201 with a generated id.

---

### P1-9 — Cart delete queries nonexistent columns

**Severity:** 🟠 High · **Status:** Open

**Files**
- `app/repository/cart_repo.py:37–43` — queries `order_id` and `product_id`; actual columns are `ord_id`, `prod_id`.
- `app/api/endpoints/cart.py:102` — deletes with uppercase `"ORD_ID"` / `"PROD_ID"`.

**Impact:** `DELETE /api/cart/order/{id}/product/{id}` always errors.

**Fix:**

```python
def check_item_in_cart(self, order_id, product_id):
    result = self.table.select("ord_id", count=CountMethod.exact) \
        .eq("ord_id", order_id).eq("prod_id", product_id).execute()
    return self.validate_existence(result)

# endpoint
repo.table.delete().eq("ord_id", order_id).eq("prod_id", product_id).execute()
```

Also change `CartRepository`'s `pk_field` from `"cust_id"` to a real key (see P2-6).

**Acceptance:** delete an existing line → 200; delete a missing line → 404.

---

### P1-10 — Rider location route always fails

**Severity:** 🟠 High · **Status:** Open

- `app/api/endpoints/riders.py:125` calls `repo.update_location(...)`.
- `app/repository/rider_repo.py:9–11` — the method is **commented out**.
- `app/db/05_riders.sql` has no `current_location` column.

**Impact:** `PATCH /api/riders/{id}/location` raises `AttributeError` → 500.

**Fix:** add the column and implement the method, or remove the route until the feature exists.

**Acceptance:** route returns 200 and persists the location, or route is gone.

---

### P1-11 — Guest order lookup has no secret and no rate limit

**Severity:** 🟠 High · **Status:** Open

**File:** `app/api/endpoints/orders.py:50–68`

`GET /api/orders/{order_id}` is public and looks up by sequential `ord_id`. There is no order code, contact check, token, or rate limit.

**Impact:** anyone can enumerate every order (`/api/orders/1`, `/2`, …), read its contents and totals, and infer daily volume. A kiosk guest cannot prove which order is theirs.

**Fix:** generate a non-sequential `order_code` (or signed lookup token) at order creation and require it for guest retrieval. Optionally require the delivery contact number as a second factor. Add rate limiting. Keep the admin list/details routes behind `require_admin`.

**Acceptance:** a request with a guessed sequential id but no correct code returns 404/403; a guest with the code can retrieve exactly their order.

---

## 🟡 P2 — Correctness & contracts

### P2-3 — Weekly report cuts off Sunday and uses creation time

**Severity:** 🟡 Medium · **Status:** Open

**File:** `app/service/report_service.py:16–22`; `app/repository/orders_repo.py:20–30`

```python
week_end = week_start + timedelta(days=6)
orders = self.order_repo.get_orders_between(week_start, week_end)
...
total_revenue=sum(Decimal(o.total_amount) for o in completed)
```

- `lte("ord_time", "2026-12-07")` means `<= 2026-12-07 00:00:00`, excluding Sunday daytime.
- Revenue is keyed to order creation, not completion.

**Fix:** use a half-open `timestamptz` range (`>= Monday 00:00`, `< next Monday 00:00`) and aggregate in SQL on completion time.

**Acceptance:** an order at Sunday 18:00 is included; totals match a manual query.

---

### P2-4 — Sample data targets an old schema

**Severity:** 🟡 Medium · **Status:** Open

**File:** `scripts/sample_data.sql`

| Line | Problem |
|---|---|
| 1–5 | Inserts into the deleted `customers` table |
| 42–46 | Inserts `orders (cust_id, ord_pay_meth, ord_f_type)`; current columns are `payment_method`, `fulfillment_id`, and `cust_id` is being removed |
| 68–73 | Inserts into `invoices`, which does not exist |
| 9–11 | Supplies product ids explicitly (works only because ids are not generated) |

**Impact:** `python -m scripts.add_sample_data` fails on a fresh database.

**Fix:** rewrite against the kiosk schema (`01_staff.sql` … `10_rpc.sql`), remove all `customers`/`cust_id` inserts, create fulfillment rows, and remove invoices. Or replace with a Supabase seed file.

**Acceptance:** seed runs cleanly on a freshly initialized DB.

---

### P2-5 — No pagination and heavy N+1 queries

**Severity:** 🟡 Medium · **Status:** Open

| Location | Issue |
|---|---|
| `app/api/endpoints/orders.py:40–42` | Returns every order |
| `app/api/endpoints/cart.py:41–55` | Returns every cart row |
| `app/api/endpoints/products.py:111–115` | 2+ queries per product/ingredient |
| `app/service/order_service.py:65–79` | One product query per cart line |
| `app/repository/cart_repo.py:28–34` | One insert per cart line |

**Impact:** latency and memory grow linearly with data. The admin orders route is the only paginated list.

**Fix:** add `limit`/`offset` (default 20, max 100) to list endpoints; batch product/inventory lookups with `in_()`; bulk-insert cart rows.

**Acceptance:** `GET /api/orders?limit=20&offset=40` returns a stable page.

---

### P2-6 — Cart repository has the wrong primary key

**Severity:** 🟡 Medium · **Status:** Open

**File:** `app/repository/cart_repo.py:12`

```python
super().__init__(supabase, "cart", Cart, "cust_id")
```

`cart` has no `cust_id` column. Inherited `get_by_id`/`delete` are broken. The custom methods use `ord_id`, so the bug is latent until base methods are used.

**Fix:** add a real `cart_id` to the table and use it, or use a composite key helper; at minimum set `pk_field="ord_id"` and avoid base single-row methods.

---

### P2-7 — Money is stored as `float` in Python

**Severity:** 🟡 Medium · **Status:** Open

**Evidence:** `app/dto/products.py:14` (`prod_price: float`), `app/dto/order.py:11` (`total_amount: float`), `app/dto/gcash.py:8` (`amount: float`), `app/service/order_service.py:72–79` (float arithmetic).

**Impact:** binary floating-point rounding in totals and bills; values may differ by cents from the database `numeric`.

**Fix:** use `Decimal` end-to-end for money; convert to `float` only at the JSON boundary if necessary (FastAPI serializes `Decimal` as a string by default — choose a consistent representation).

---

### P2-8 — Configuration names don't match the example

**Severity:** 🟡 Medium · **Status:** Open

- `app/config.py:16–21` requires `SUPABASE_KEY`, `SUPABASE_KEY_ADMIN`.
- `.env.example:17–18` defines `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`.
- A real `.env` also carries an unused `SUPABASE_ADMIN_KEY`.

**Impact:** copying `.env.example` to `.env` produces a `ValidationError` at import.

**Fix:** update `.env.example` to the exact required names and remove unused keys.

**Acceptance:** `Copy-Item .env.example .env` + fill values → app boots.

---

### P2-9 — `requirements.txt` is a `pip freeze` dump

**Severity:** 🟡 Medium · **Status:** Open

**File:** `requirements.txt`

Includes Jupyter/IPython (`ipython`, `jupyter_client`, `jupyter_core`, `nbclient`, `nbconvert`, `nbformat`), `pyiceberg`, `pipreqs`, `matplotlib-inline`, `bleach`, `tornado`, etc. None are imported by the app.

**Impact:** slow installs, large attack surface, confusing onboarding.

**Fix:** replace with the minimal direct dependency list in [CONFIGURATION.md §8](CONFIGURATION.md#8-dependencies).

---

## 🔵 P3 — Quality, performance, maintainability

### P3-1 — No tests and no CI

**Severity:** 🔵 Low · **Status:** Open

- No `tests/` directory.
- No `.github/workflows/`.
- No smoke test for `create_order` or `update_inventory`.

**Impact:** every change is verified manually; regressions like the imports in the Resolved section recur.

**Fix:** add pytest + httpx tests and a CI workflow. See [TESTING.md](TESTING.md).

---

### P3-2 — No structured logging, health check, or error envelope

**Severity:** 🔵 Low · **Status:** Open

- No active logging at all: the only `print()` calls in `app/api/endpoints/auth.py` are inside commented-out code.
- No request ID, no log levels, no JSON logs.
- No `GET /health`.
- Errors are ad-hoc `HTTPException` strings; DB errors leak through `OrderService`.

**Fix:** add `structlog`/`logging`, a request-ID middleware, `/health` (config + DB ping), and a global exception handler mapping Postgres error codes to 4xx.

---

### P3-3 — Naming inconsistencies

**Severity:** 🔵 Low · **Status:** Open

| Item | Detail |
|---|---|
| Brand | `app/main.py:17` says **CookieKrave**; project is **CookieCrave** |
| Module | `app/api/endpoints/fullfillment.py` (three `l`s) |
| Model | `app/dto/fullfillement.py` (three `l`s) |
| Route prefix | `/fullfillment` is *not* used; the router paths are `/fulfillment`, `/delivery`, `/pickup` |
| Legacy fields | `ord_pay_meth`, `ord_f_type` in `CreateOrderRequest` |

**Fix:** rename in a dedicated PR with import updates and a redirect note if clients depend on paths.

---

### P3-5 — No idempotency or concurrency control

**Severity:** 🔵 Low · **Status:** Open

- `POST /api/orders` has no idempotency key; double-submit creates duplicate orders.
- `adjust_stock` uses read-modify-write.
- No optimistic locking (`updated_at`/version) on any table.
- No unique constraints on `(cart.ord_id, cart.prod_id)`, `(bom.prod_id, bom.inv_id)`, or `gcash_payments.reference_no`.

**Fix:** add an `Idempotency-Key` header table, atomic SQL updates, and the missing unique constraints.

---

### P3-6 — Missing indexes and restrictive delete behavior

**Severity:** 🔵 Low · **Status:** Open

- No indexes on `orders.order_status`, `orders.ord_time`, `cart.ord_id`, `bom.inv_id`, `delivery.rider_id`. (`orders.cust_id` is going away, so do not index it.)
- All FKs except `gcash_payments` are `NO ACTION`, so deletes fail once children exist.

**Fix:** add indexes (see [DATABASE.md §6](DATABASE.md#6-proposed-reconciliation-ddl)); decide per-FK whether to cascade, restrict, or soft-delete.

---

### P3-7 — No rate limiting, versioning, or caching

**Severity:** 🔵 Low · **Status:** Open

- No API version prefix (`/api/v1`).
- No rate limits on public endpoints.
- No cache for product listings/availability.
- No CORS origin for production.

**Fix:** version before launch; add gateway rate limits; cache catalog reads; add the production origin.

---

## Summary by severity

| Severity | Open | Items |
|---|---:|---|
| 🔴 P0 | 2 | P0-4, P0-6 |
| 🟠 P1 | 9 | P1-1 … P1-6, P1-8 … P1-11 |
| 🟡 P2 | 7 | P2-3 … P2-9 |
| 🔵 P3 | 6 | P3-1 … P3-3, P3-5 … P3-7 |
| **Total open** | **24** | |
| ✅ Resolved | 7 | P0-1, P0-2, P0-3, P0-5, P1-7, P2-1, P3-4 |
| 🪦 Obsolete | 2 | P1-3, P2-2 |

---

## What is *not* broken

- The layer separation (`endpoint → service → repository`) is consistently followed.
- The SQL schema is readable and versioned in numbered files.
- Pydantic validation is present on every write path.
- `.env` is gitignored and not committed.
- `python -m compileall` passes for all 46 Python files.
- The Supabase client is a clean singleton; repositories are stateless.
- Most CRUD endpoints follow a predictable, documented shape.
- Dependency wiring is now centralized in `app/api/deps.py` (see Resolved P3-4).

---

## Suggested fix order

1. **P0-6** — finish the kiosk cleanup; it is the only thing blocking startup.
2. **P1-1, P1-2, P1-4, P1-11** — endpoint auth, guest access model, RLS, order lookup.
3. **P0-4, P1-6** — transactional order + idempotent stock.
4. **P1-5, P1-8 → P1-10** — staff invite, product create, cart delete, rider location.
5. **P2** — contract fixes.
6. **P3** — quality and tests.

The checkbox version is in **[FIX_PLAN.md](FIX_PLAN.md)**.

---

**Related docs:** [FIX_PLAN.md](FIX_PLAN.md) · [AUTH.md](AUTH.md) · [DATABASE.md](DATABASE.md) · [API.md](API.md) · [CRITICAL_ISSUES.md](CRITICAL_ISSUES.md)

---

## 🪦 Obsolete

Issues that no longer apply because the feature they described was removed in the kiosk pivot. IDs stay reserved so the numbering remains stable.

### P1-3 — Customer and order authorization was missing or wrong

**Severity:** 🟠 High · **Status:** Obsolete (kiosk pivot)

**Was:** `/api/customers` allowed public account creation with an arbitrary `cust_id`, and read/update/delete only checked for *any* valid JWT — not ownership. Order mutations used `verify_ownership`, which expected an unrelated `order_id`, and admins were blocked by the strict `sub == cust_id` comparison.

**Why obsolete:** `app/api/endpoints/customer.py`, the `Customer*` DTOs, `CustomerRepository`, and the `customers` table were deleted. There is no customer profile to authorize and no customer JWT.

**What remains open:** guest order access control is now tracked as [P1-11](#p1-11--guest-order-lookup-has-no-secret-and-no-rate-limit); the unusable `verify_ownership` dependency and the legacy `/orders/customer/{customer_id}` route are part of [P0-6](#p0-6--customer-removal-is-incomplete).

---

### P2-2 — Customer lookup methods returned `None`

**Severity:** 🟡 Medium · **Status:** Obsolete (kiosk pivot)

**Was:** `CustomerRepository.get_by_email` and `get_by_phone` ran a select but forgot to `return`, so every caller got `None` and duplicate-account checks were unreliable.

**Why obsolete:** `app/repository/customer_repo.py` was deleted with the customer feature. There is no customer lookup left.

**What remains open:** the stale `CustomerRepository` import in `repository/__init__.py` is part of [P0-6](#p0-6--customer-removal-is-incomplete).

---

## ✅ Resolved

Fixed items, newest first. Each entry records what was wrong, what changed, and the evidence that it is closed. Keep them here rather than deleting them — they double as a regression checklist.

### P0-5 — `app/dto/report.py` imports the nonexistent top-level `dto` package

**Severity:** 🔴 Critical · **Resolved:** December 2026

**File:** `app/dto/report.py:5`

**Was:**
```python
from dto.enums import OrderStatus   # ❌ there is no top-level `dto` package
```

Every other module imports from `app.dto.…`. This one file used a bare `dto.…` absolute import, which only resolves if `app/` itself is on `sys.path`. The app is launched from the repository root, so `dto` was not importable.

**Historical import chain (when it was the first failure):**

```text
app.main
└── app.api.endpoints.admin
    └── app.api.auth
        └── app.api.deps
            └── app.service.report_service
                └── app.dto.report:5   →  ModuleNotFoundError: No module named 'dto'
```

**Fix applied:** the file now uses the same absolute import style as the rest of the package:

```python
from app.dto.enums import OrderStatus
```

**Verification:** `app/dto/report.py:5` reads `from app.dto.enums import OrderStatus`. The next startup failure is the stale `customer_repo` import tracked as [P0-6](#p0-6--customer-removal-is-incomplete).

**Note:** `report.py` only needs `OrderStatus` to type `orders_by_status`, and `app/service/report_service.py:2` re-imports it from `app.dto.report`. Cleaner is to import it from `app.dto.enums` in `report_service.py` and keep `report.py` free of enum imports.

**Acceptance:** `python -c "import app.main"` exits 0 (or advances past this module to the next error). ✅ Advances to P0-6.

---

### P0-3 — `orders.total_amount` was missing from the schema — ✅ Resolved

**Severity:** 🔴 Critical · **Resolved:** December 2026

**Was:** `app/db/07_orders.sql` defined `orders` without `total_amount` while the DTO, repository, report service, and order service all used it. Every order read/write and the weekly report failed.

**Fix applied:** the column now exists in the DDL (`app/db/07_orders.sql:18`):

```sql
total_amount DECIMAL(10,2) NOT NULL CHECK (total_amount >= 0),
```

**Verification:** `select total_amount from orders limit 1;` is valid against the declared schema; `Order`, `OrderCreate`, `orders_repo`, and `report_service` all reference an existing column.

**Caveat:** this fixes the *schema source*. A Supabase project created before the change still needs the migration:

```sql
alter table orders
    add column if not exists total_amount numeric(10,2) not null default 0
    check (total_amount >= 0);
```

The client-controlled-total problem is separate and still open as **P1-2**.

---

### P2-1 — Order status enum drift — ✅ Resolved

**Severity:** 🟡 Medium · **Resolved:** December 2026

**Was:** The active order model had seven statuses (`Pending`, `Confirmed`, `Baking`, `Out for Delivery`, `For Pickup`, `Completed`, `Cancelled`) while the DB enum had five. A client could pass model validation and then get a Postgres enum error.

**Fix applied:** the active model in `app/dto/enums.py:11–16` now mirrors the DB enum exactly:

```python
class OrderStatus(str, Enum):
    pending = "Pending"
    preparing = "Preparing"
    out_for_delivery = "Out for Delivery"
    completed = "Completed"
    cancelled = "Cancelled"
```

`app/dto/order.py:13` uses `OrderStatus = OrderStatus.pending`, and `transition()` (`app/dto/enums.py:32–48`) was corrected to raise when `target not in allowed[self]`.

**Verification:** the five `OrderStatus` values match `app/db/07_orders.sql:3–9` one-for-one.

**Residual (not worth a separate ID):** `app/dto/enums.py:4–7` still contains an unused `order_status_transitions = Literal[...]` with the old seven values. It is dead code; delete it to avoid future confusion.

---

### P0-2 — `dependencies=Depends(...)` was not iterable — ✅ Resolved

**Severity:** 🔴 Critical · **Resolved:** December 2026

**Was:** `app/api/endpoints/orders.py` passed a single `Depends(...)` where FastAPI expects a sequence, raising `TypeError: 'Depends' object is not iterable` at import time.

**Fix applied:** all four sites now pass a list (`app/api/endpoints/orders.py:45, 75, 100, 130, 141, 153`):

```python
@router.get(..., dependencies=[Depends(verify_ownership)])
```

**Verification:** the modules import without the `TypeError`; a static scan finds no remaining `dependencies=Depends(` (only `dependencies=[Depends(`).

**Still open:** the *semantics* of `verify_ownership` are obsolete with guest ordering; the legacy order route and dependency are part of **P0-6**, and guest lookup is **P1-11**.

---

### P0-1 — Auth imports pointed at the wrong module — ✅ Resolved

**Severity:** 🔴 Critical · **Resolved:** December 2026

**Was:** Three endpoint modules imported `require_admin` / `get_current_user` from `app.api.deps`, but those functions live in `app.api.auth`, so `import app.main` failed immediately.

**Fix applied:** imports corrected in all three files:

| File | Now |
|---|---|
| `app/api/endpoints/admin.py:4` | `from app.api.auth import require_admin` |
| `app/api/endpoints/customer.py:8` | `from app.api.auth import require_admin, get_current_user` *(file since deleted)* |
| `app/api/endpoints/auth.py:7` | `from app.api.auth import get_current_user` |

The reverse edge (`app/api/auth.py:11` importing repositories from `app.api.deps`) still exists, which is why re-exporting auth functions from `deps.py` would create a cycle. The direct-import approach used here is correct.

**Verification:** the startup failure moved past these modules; the next error is now **P0-6** (the deleted `customer_repo` import).

---

### P1-7 — Delivery/pickup creation could not succeed — ✅ Resolved

**Severity:** 🟠 High · **Resolved:** December 2026

**Was:** `DeliveryCreate` and `PickUpCreate` omitted `fulfillment_id`, but `delivery.fulfillment_id` and `pickup.fulfillment_id` are `not null`, so `POST /api/delivery` and `POST /api/pickup` always failed.

**Fix applied:** both create models now require the key (`app/dto/fullfillement.py:43` and `:62`):

```python
class DeliveryCreate(DeliveryBase):
    fulfillment_id: int   # PK and FK

class PickUpCreate(PickUpBase):
    fulfillment_id: int
```

The file moved from `app/model/fullfillement.py` to `app/dto/fullfillement.py` during the DTO consolidation.

**Verification:** the insert payload now contains every `not null` column of `delivery` / `pickup`.

**Still open:** `OrderService.create_order` only inserts the root `fulfillment` row, so the *subtype* rows are never created automatically. That gap is covered by **P0-4** (single transactional RPC).

---

### P3-4 — Duplicated dependency wiring — ✅ Resolved

**Severity:** 🔵 Low · **Resolved:** December 2026

**Was:** `get_supabase()` was redefined in `customer.py`, `products.py`, `cart.py`, `inventory.py`, `bom.py`, `fullfillment.py`, `riders.py`, `report.py`, and `deps.py` — nine copies, so changing the client meant nine edits.

**Fix applied:** every endpoint now imports its dependencies from `app/api/deps.py`:

```python
from app.api.deps import get_cart_repository
from app.api.deps import (get_inventory_repository, get_supply_chain_service)
from app.api.deps import get_order_service, get_order_repository
# …etc.
```

`get_supabase` is defined only once, at `app/api/deps.py:15`.

**Verification:** a scan of `app/` finds `def get_supabase` exactly once.

**Residual (not worth a separate ID):** `app/api/deps.py:8` still uses `from app.repository import *`. Replace it with explicit imports; star imports hide missing names and made the P0-6 failure chain harder to read.
