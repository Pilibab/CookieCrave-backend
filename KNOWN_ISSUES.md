# Known Issues

**Backend audit — December 2026.**

This is the current, backend-focused defect register. It supersedes the backend portions of [`CRITICAL_ISSUES.md`](CRITICAL_ISSUES.md) (which remains useful for the frontend review). Every item includes evidence and a concrete fix.

**Verification performed while writing these docs:**

```text
python -m compileall -q app scripts   → COMPILE OK
python -c "import app.main"           → ImportError: cannot import name 'require_admin' from 'app.api.deps'
FastAPI dependencies=Depends(...)     → TypeError: 'Depends' object is not iterable
.env key names                        → SUPABASE_KEY / SUPABASE_KEY_ADMIN present
.env.example key names                → SUPABASE_ANON_KEY / SUPABASE_SERVICE_ROLE_KEY (mismatch)
Static route count                    → 63 routes; 10 declare a guard; 4 malformed; 0 reachable
```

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

### P0-1 — Auth imports point at the wrong module

**Severity:** 🔴 Critical · **Status:** Open

Three modules import auth dependencies from `app.api.deps`, but those functions live in `app.api.auth`.

| File | Line | Bad import | Correct source |
|---|---|---|---|
| `app/api/endpoints/admin.py` | 4 | `from app.api.deps import require_admin` | `app.api.auth` |
| `app/api/endpoints/customer.py` | 10 | `from app.api.deps import require_admin, get_current_user` | `app.api.auth` |
| `app/api/endpoints/auth.py` | 7 | `from app.api.deps import get_current_user` | `app.api.auth` |

**Impact:** `import app.main` fails on the first bad import (`admin.py`), so **the API cannot start**, `/docs` is unreachable, and no route works.

**Fix:** change the three imports to `from app.api.auth import …`, or re-export the functions from `deps.py`:

```python
# app/api/deps.py (re-export pattern)
from app.api.auth import get_current_user, require_admin, verify_ownership
```

Prefer the first option to avoid a circular import (`auth.py` already imports from `deps.py`).

**Acceptance:** `python -c "import app.main"` exits 0.

---

### P0-2 — `dependencies=Depends(...)` is not iterable

**Severity:** 🔴 Critical · **Status:** Open (masked by P0-1)

**File:** `app/api/endpoints/orders.py` lines **69, 94, 124, 135**

```python
@router.get(..., dependencies=Depends(verify_ownership))   # ❌
```

FastAPI expects a **sequence** of dependencies:

```python
@router.get(..., dependencies=[Depends(verify_ownership)]) # ✅
```

**Verified:**

```text
TypeError: 'Depends' object is not iterable
  at fastapi/routing.py add_api_route → current_dependencies.extend(dependencies)
```

**Impact:** after P0-1 is fixed, importing `orders.py` still crashes the app. Four routes are affected.

**Fix:** wrap each in a list. Better: remove the router-level dependency and inject `current_user` + ownership per handler, because `verify_ownership` needs `order_id` and one of these routes has no `order_id` (see P1-3).

**Acceptance:** `import app.main` succeeds and the four routes appear in `/openapi.json`.

---

### P0-3 — `orders.total_amount` is missing from the schema

**Severity:** 🔴 Critical · **Status:** Open

| Layer | Evidence |
|---|---|
| SQL | `app/db/07_orders.sql` lines 11–30 define no `total_amount` |
| Model | `app/model/order.py:8` requires `total_amount` |
| Repo | `app/repository/orders_repo.py:39` selects `total_amount` |
| Report | `app/service/report_service.py:22` sums `total_amount` |
| Order service | `app/service/order_service.py:96` inserts `total_amount` |

**Impact**
- `POST /api/orders` fails at the order insert (after creating a fulfillment row).
- `GET /api/orders` and `/api/orders/{id}` fail when validating `Order`.
- `GET /api/orders/admin/details` fails at the PostgREST select.
- `GET /api/reports/weekly` fails.
- `verify_ownership` may fail before checking ownership.

**Fix (choose one):**

```sql
-- Preferred: store the server-computed total
alter table orders
    add column if not exists total_amount numeric(10,2) not null default 0
    check (total_amount >= 0);
```

or remove `total_amount` from the model/repo/report and always compute bills from `cart × products`.

**Acceptance:** `select total_amount from orders limit 1;` succeeds, and `GET /api/orders` returns 200.

---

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

**Fix:** one Postgres RPC that inserts fulfillment → order → cart → payment in a single transaction, validates stock/prices, and raises on failure. See [SERVICES.md §1.6](SERVICES.md#16-recommended-target) and [DATA_FLOWS.md §3](DATA_FLOWS.md#3-order-placement-current).

**Acceptance:** simulate a GCash insert failure and verify no fulfillment/order/cart rows remain.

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
| Orders (most) | `app/api/endpoints/orders.py:15` | Anyone can create/list/get orders |

**Impact:** full data exposure and tampering. Only 10 of 63 routes declare a guard (4 more are malformed), and three guarded routers currently fail to import.

**Fix:** router-level dependencies:

```python
router = APIRouter(
    prefix="/inventory",
    tags=["inventory"],
    dependencies=[Depends(require_admin)],
)
```

Use `get_current_user` for customer-scoped routers and `require_admin` for operational ones. Keep only `GET /`, `GET /products*`, and token validation public.

**Acceptance:** an anonymous request to every non-public route returns 401.

---

### P1-2 — The client controls identity and money

**Severity:** 🟠 High · **Status:** Open

**Evidence**
- `app/schema/orders.py:62` — `cust_id: UUID` in the request body.
- `app/schema/orders.py:63` — `total_amount: Decimal` in the request body.
- `app/service/order_service.py:95–97` — both are passed straight into `OrderCreate`.
- `app/api/endpoints/orders.py:20–37` — no auth dependency.

**Impact:** anyone can place an order as another customer and set the total to ₱0.01. GCash amount copies the same value.

**Fix**
1. Derive `cust_id` from `current_user["sub"]`.
2. Compute `total_amount` from `cart` lines × current product prices inside the transaction.
3. Ignore/reject any client-supplied total.
4. Validate `prod_ids` exist and are available.

**Acceptance:** posting a body with `cust_id` of another user either fails or is ignored; posting `total_amount: 0.01` still charges the correct total.

---

### P1-3 — Customer and order authorization is missing or wrong

**Severity:** 🟠 High · **Status:** Open

**Customer routes** (`app/api/endpoints/customer.py`)

| Route | Guard | Problem |
|---|---|---|
| `POST /customers` | none | Public account creation with arbitrary `cust_id` |
| `GET /customers/{id}` | `get_current_user` | Any user can read any customer |
| `PUT /customers/{id}` | `get_current_user` | Any user can update any customer |
| `DELETE /customers/{id}` | `get_current_user` | Any user can delete any customer |

**Order routes** (`app/api/endpoints/orders.py`)

- `GET /orders/customer/{customer_id}` uses `verify_ownership`, which expects `order_id`. Even with the list syntax fixed, it would require an unrelated `?order_id=` query parameter and then return all orders for the path customer.
- `PUT`/`DELETE`/bill are intended to be owner-only but use the broken dependency syntax.
- Admins are blocked by the strict `sub == cust_id` comparison.

**Fix**
- Add `require_admin` to customer list/delete; scope customer read/update to `sub` (or add `/customers/me`).
- Replace `verify_ownership` with an explicit handler check or a dependency that takes `customer_id` and compares it to `sub`.
- Add an admin bypass for order management.
- Remove `cust_id` from update payloads.

**Acceptance:** customer A receives 403 for customer B's profile and orders; admin receives 200.

---

### P1-4 — RLS is not enabled

**Severity:** 🟠 High · **Status:** Open

None of `app/db/*.sql` contains `alter table … enable row level security`. With RLS off, the anon key can read/write every table directly through PostgREST, bypassing FastAPI entirely.

**Impact:** endpoint auth alone is insufficient; anyone with the public anon key (shipped to browsers) can query Supabase directly.

**Fix:** enable RLS and add policies. See [AUTH.md §7](AUTH.md#7-database-rls) for a full policy sketch.

**Acceptance:** using only the anon key, `select * from customers` returns zero rows / permission denied.

---

### P1-5 — Staff invite is broken and escalates incorrectly

**Severity:** 🟠 High · **Status:** Open

**File:** `app/api/endpoints/admin.py:10–30`

1. Imports `require_admin` from the wrong module → startup blocker (P0-1).
2. Inserts into `"STAFF"` with `"STAFF_ID"`, `"STAFF_NAME"`, `"STAFF_EMAIL"`, `"ROLE"` (lines 21–26). Postgres folds unquoted names to lowercase; the quoted uppercase table does not exist.
3. Assigns `role = "manager"`, but `require_admin` only accepts `"admin"` (`app/api/auth.py:91`), so invitees cannot use admin routes.
4. If the staff insert fails, the Supabase Auth user remains without a staff row.

**Fix:** use lowercase `staff`/column names, choose the intended role, add `require_staff` for manager/baker routes, and delete the Auth user if the DB insert fails.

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

### P1-7 — Delivery/pickup creation cannot succeed

**Severity:** 🟠 High · **Status:** Open

**Files**
- `app/model/fullfillement.py:37–39` (`DeliveryCreate` lacks `fulfillment_id`)
- `app/model/fullfillement.py:56–58` (`PickUpCreate` lacks `fulfillment_id`)
- `app/db/06_payments_and_fulfillment.sql:8` (`fulfillment_id int not null`)
- `app/db/06_payments_and_fulfillment.sql:20` (`fulfillment_id int not null`)

**Impact:** `POST /api/delivery` and `POST /api/pickup` always fail with a not-null violation. Order creation only inserts the root `fulfillment` row, so delivery/pickup details are never recorded.

**Fix:** add `fulfillment_id` to both create models and require it in the request, or create the subtype inside the order RPC.

**Acceptance:** create an order, then create its delivery/pickup details successfully.

---

### P1-8 — Product creation cannot succeed

**Severity:** 🟠 High · **Status:** Open

- `app/db/02_products.sql:2` — `prod_id int primary key` with no `serial`/identity/default.
- `app/model/products.py:30–35` — `ProductCreate` has no `prod_id`.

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

## 🟡 P2 — Correctness & contracts

### P2-1 — Order status enum drift

**Severity:** 🟡 Medium · **Status:** Open

| Source | Values |
|---|---|
| DB (`07_orders.sql:3–9`) | `Pending`, `Preparing`, `Out for Delivery`, `Completed`, `Cancelled` |
| `app/model/order.py:10,31–34` | adds `Confirmed`, `Baking`, `For Pickup` |

**Impact:** a client can pass model validation and then receive a Postgres enum error (500). The frontend and docs disagree about valid states.

**Fix:** choose one set. Prefer keeping the five DB values and updating the model; if `Baking`/`For Pickup` are required, add them to the enum via migration.

**Acceptance:** OpenAPI enum and DB enum are identical.

---

### P2-2 — Customer lookup methods return `None`

**Severity:** 🟡 Medium · **Status:** Open

**File:** `app/repository/customer_repo.py:11–20`

```python
def get_by_email(self, cust_email: str):
    self.table.select("*").eq("cust_email", cust_email).execute()   # no return

def get_by_phone(self, phone_number: str):
    self.table.select("*").eq("cust_cont_no", phone_number).execute() # no return
```

**Impact:** any future caller always gets `None`, causing duplicate accounts or false "not found" results.

**Fix:** return the first validated row or `None`.

**Acceptance:** unit test with a mocked client returns a `Customer`.

---

### P2-3 — Weekly report cuts off Sunday and depends on missing column

**Severity:** 🟡 Medium · **Status:** Open

**File:** `app/service/report_service.py:16–22`; `app/repository/orders_repo.py:20–30`

```python
week_end = week_start + timedelta(days=6)
orders = self.order_repo.get_orders_between(week_start, week_end)
...
total_revenue=sum(Decimal(o.total_amount) for o in completed)
```

- `lte("ord_time", "2026-12-07")` means `<= 2026-12-07 00:00:00`, excluding Sunday daytime.
- Revenue uses the missing `total_amount`.
- Revenue is keyed to order creation, not completion.

**Fix:** use a half-open `timestamptz` range (`>= Monday 00:00`, `< next Monday 00:00`) and aggregate in SQL on completion time.

**Acceptance:** an order at Sunday 18:00 is included; totals match a manual query.

---

### P2-4 — Sample data targets an old schema

**Severity:** 🟡 Medium · **Status:** Open

**File:** `scripts/sample_data.sql`

| Line | Problem |
|---|---|
| 2–5 | Inserts customers without `cust_id` (PK, no default) |
| 43–46 | Inserts `orders (cust_id, ord_pay_meth, ord_f_type)`; current columns are `payment_method`, `fulfillment_id` |
| 68–73 | Inserts into `invoices`, which does not exist |
| 9–11 | Supplies product ids explicitly (works only because ids are not generated) |

**Impact:** `python -m scripts.add_sample_data` fails on a fresh database.

**Fix:** rewrite against `07_orders.sql`/`09_gcash_payments.sql`, supply UUIDs, create fulfillment rows, and remove invoices. Or replace with a Supabase seed file.

**Acceptance:** seed runs cleanly on a freshly initialized DB.

---

### P2-5 — No pagination and heavy N+1 queries

**Severity:** 🟡 Medium · **Status:** Open

| Location | Issue |
|---|---|
| `app/api/endpoints/orders.py:40–42` | Returns every order |
| `app/api/endpoints/customers.py:48–55` | Returns every customer |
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

**Evidence:** `app/model/products.py:14` (`prod_price: float`), `app/model/order.py:8` (`total_amount: float`), `app/model/gcash.py:8` (`amount: float`), `app/service/order_service.py:72–79` (float arithmetic).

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

**Impact:** every change is verified manually; regressions like P0-2 recur.

**Fix:** add pytest + httpx tests and a CI workflow. See [TESTING.md](TESTING.md).

---

### P3-2 — No structured logging, health check, or error envelope

**Severity:** 🔵 Low · **Status:** Open

- Only `print()` in `app/api/endpoints/auth.py:87`.
- No request ID, no log levels, no JSON logs.
- No `GET /health`.
- Errors are ad-hoc `HTTPException` strings; DB errors leak through `OrderService`.

**Fix:** add `structlog`/`logging`, a request-ID middleware, `/health` (config + DB ping), and a global exception handler mapping Postgres error codes to 4xx.

---

### P3-3 — Naming inconsistencies

**Severity:** 🔵 Low · **Status:** Open

| Item | Detail |
|---|---|
| Brand | `main.py:17` says **CookieKrave**; project is **CookieCrave** |
| Module | `app/api/endpoints/fullfillment.py` (three `l`s) |
| Model | `app/model/fullfillement.py` (three `l`s) |
| Service | `app/service/customer_service.py` defines `SupplyChainService` |
| Route prefix | `/fullfillment` is *not* used; the router paths are `/fulfillment`, `/delivery`, `/pickup` |
| Legacy fields | `ord_pay_meth`, `ord_f_type` in `CreateOrderRequest` |

**Fix:** rename in a dedicated PR with import updates and a redirect note if clients depend on paths.

---

### P3-4 — Duplicated dependency wiring

**Severity:** 🔵 Low · **Status:** Open

`get_supabase()` is redefined in `customer.py:12`, `products.py:16`, `cart.py:11`, `inventory.py:20`, `bom.py:10`, `fullfillment.py:19`, `riders.py:11`, and `report.py:14`, plus `deps.py:18`.

**Impact:** changing the client (e.g., to a per-request authenticated client) requires edits in nine places.

**Fix:** import `get_supabase` and factories from `app/api/deps.py` only.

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

- No indexes on `orders.cust_id`, `orders.order_status`, `orders.ord_time`, `cart.ord_id`, `bom.inv_id`, `delivery.rider_id`.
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

| Severity | Count | Items |
|---|---:|---|
| 🔴 P0 | 4 | P0-1 … P0-4 |
| 🟠 P1 | 10 | P1-1 … P1-10 |
| 🟡 P2 | 9 | P2-1 … P2-9 |
| 🔵 P3 | 7 | P3-1 … P3-7 |
| **Total** | **30** | |

---

## What is *not* broken

- The layer separation (`endpoint → service → repository`) is consistently followed.
- The SQL schema is readable and versioned in numbered files.
- Pydantic validation is present on every write path.
- `.env` is gitignored and not committed.
- `python -m compileall` passes for all 46 Python files.
- The Supabase client is a clean singleton; repositories are stateless.
- Most CRUD endpoints follow a predictable, documented shape.

---

## Suggested fix order

1. **P0-1 → P0-2** (make it import/boot).
2. **P0-3** (add `total_amount`, or remove it everywhere).
3. **P1-1 → P1-5** (auth, identity, RLS, admin).
4. **P0-4, P1-6** (transactional order + idempotent stock).
5. **P1-7 → P1-10** (delivery/pickup, product create, cart delete, rider location).
6. **P2** contract fixes.
7. **P3** quality and tests.

The checkbox version is in **[FIX_PLAN.md](FIX_PLAN.md)**.

---

**Related docs:** [FIX_PLAN.md](FIX_PLAN.md) · [AUTH.md](AUTH.md) · [DATABASE.md](DATABASE.md) · [API.md](API.md) · [CRITICAL_ISSUES.md](CRITICAL_ISSUES.md)
