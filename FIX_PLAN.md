# Fix Plan

**A phased, checkbox-driven path from "does not boot" to "deployable."**

Work top to bottom. Each phase has a clear exit criterion; do not start the next phase until the current one is verified. Issue IDs reference [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

---

## Phase 0 — Make it boot (½ day)

**Exit criterion:** `python -c "import app.main"` exits 0, `uvicorn app.main:app` starts, and `/docs` renders.

### P0-1 — Fix auth imports

- [ ] `app/api/endpoints/admin.py:4` → `from app.api.auth import require_admin`
- [ ] `app/api/endpoints/customer.py:10` → `from app.api.auth import require_admin, get_current_user`
- [ ] `app/api/endpoints/auth.py:7` → `from app.api.auth import get_current_user`
- [ ] Confirm there is no circular import (`app.api.auth` imports `app.api.deps`; `deps` must not import `app.api.auth` at module top level)

**Verify**

```powershell
.\.venv\Scripts\python.exe -c "import app.api.endpoints.admin, app.api.endpoints.customer, app.api.endpoints.auth; print('imports ok')"
```

### P0-2 — Fix dependency list syntax

- [ ] `app/api/endpoints/orders.py:69` → `dependencies=[Depends(verify_ownership)]`
- [ ] line 94 → same
- [ ] line 124 → same
- [ ] line 135 → same

**Better (recommended in Phase 2):** remove these router-level dependencies entirely and inject `current_user` into each handler. `verify_ownership` needs `order_id`, which `GET /orders/customer/{customer_id}` does not have.

**Verify**

```powershell
.\.venv\Scripts\python.exe -c "import app.main; print('app imports'); print(len(app.main.app.routes), 'routes')"
```

### P0-3 — Resolve the `total_amount` schema drift

- [ ] Decide the source of truth:
  - **Option A (fastest):** add the column.
    ```sql
    alter table orders
        add column if not exists total_amount numeric(10,2) not null default 0
        check (total_amount >= 0);
    ```
  - **Option B (cleanest):** remove `total_amount` from `Order`, `OrderCreate`, `OrderUpdate`, `OrderRepository.get_orders_with_details`, `ReportService`, and compute every total from `cart × products`.
- [ ] If Option A: backfill existing rows from cart totals.
- [ ] If Option A: make order creation compute the value server-side (Phase 3).

**Verify**

```sql
select ord_id, total_amount from orders order by ord_id desc limit 5;
```

```powershell
curl http://localhost:8000/api/orders
```

### P0-4 — Confirm the app starts cleanly

- [ ] `python -m compileall -q app scripts`
- [ ] `uvicorn app.main:app --reload --port 8000`
- [ ] `GET /` → 200
- [ ] `GET /docs` → 200
- [ ] `GET /openapi.json` → 200
- [ ] No traceback in the console

**Exit checklist**

- [ ] All Phase 0 boxes checked.
- [ ] A short screen recording or terminal log of `/docs` loading is attached to the PR.

---

## Phase 1 — Schema & model alignment (1–2 days)

**Exit criterion:** every model validates against a row returned by the database; a create/read/update/delete cycle works for every resource.

### 1.1 Decide the canonical order statuses

- [ ] Pick **five** DB values (`Pending`, `Preparing`, `Out for Delivery`, `Completed`, `Cancelled`) and update `app/model/order.py`.
  **or** migrate the enum to include `Confirmed`, `Baking`, `For Pickup`.
- [ ] Update `app/model/report.py` and any frontend status maps.
- [ ] Document the transition rules (see [DATA_FLOWS.md §7](DATA_FLOWS.md#7-order-status-lifecycle)).

### 1.2 Fix primary keys and identity

- [ ] `products.prod_id` → `generated always as identity` (or sequence default).
- [ ] Decide whether `customers.cust_id` / `staff.staff_id` are client-supplied (Auth UUID) or generated. They should be the Auth UUID, so keep no default and require them.
- [ ] `cart`: add `cart_id bigserial primary key` **or** `primary key (ord_id, prod_id)`.
- [ ] Add `check (cart_quan > 0)`.
- [ ] Add unique `(bom.prod_id, bom.inv_id)` if one ingredient should appear once per product.
- [ ] Add unique `gcash_payments.reference_no` if references must be globally unique.

### 1.3 Fix column/model mismatches

- [ ] `Customer*` name `max_length` 85 → 50.
- [ ] `Rider*` `rider_id` `str` → `int` (or change the DB column to `text`; pick one).
- [ ] `GCashPaymentCreate.amount` → `ge=0`, preferably `Decimal`.
- [ ] `CartBase.cart_quan` → `gt=0`.
- [ ] `OrderUpdate` remove `cust_id` (identity should not be mutable).
- [ ] `DeliveryCreate` / `PickUpCreate` add `fulfillment_id: int`.
- [ ] `CreateOrderRequest` rename `ord_pay_meth` → `payment_method`, `ord_f_type` → `fulfillment_type`.
- [ ] `ProductCreate` add `prod_id` **or** rely on identity (preferred).

### 1.4 Add indexes and delete behavior

- [ ] `idx_orders_cust_id`, `idx_orders_status`, `idx_orders_time`, `idx_cart_ord_id`, `idx_bom_inv_id`, `idx_delivery_rider_id`.
- [ ] Decide `ON DELETE` for each FK:
  - `cart → orders`: `CASCADE`
  - `gcash_payments → orders`: already `CASCADE`
  - `delivery/pick_up → fulfillment`: `CASCADE`
  - `orders → customers`: `RESTRICT` (keep history) or soft-delete
  - `cart/bom → products`: `RESTRICT`
  - `delivery → rider`: `SET NULL` (make `rider_id` nullable) or `RESTRICT`

### 1.5 Migrate safely

- [ ] Create `app/db/10_reconcile.sql` (or a Supabase migration) with all of the above.
- [ ] Back up the database before applying.
- [ ] Run on a staging project first.
- [ ] Verify with `\d+ orders`, `\d+ cart`, `\d+ products`.

**Exit checklist**

- [ ] `python -m scripts.init_db` works on a fresh DB.
- [ ] `python -m scripts.add_sample_data` works after rewriting the seed (see 1.6).
- [ ] `GET /api/orders` returns 200.
- [ ] `POST /api/products` returns 201.
- [ ] `POST /api/orders` returns 201.

### 1.6 Rewrite the seed file

- [ ] `scripts/sample_data.sql`:
  - supply `cust_id` UUIDs
  - insert `fulfillment` rows and reference `fulfillment_id`
  - use `payment_method` (not `ord_pay_meth`)
  - remove `invoices`
  - create `delivery`/`pick_up` rows with `fulfillment_id`
  - create `gcash_payments` for GCash orders
- [ ] Make it idempotent (`on conflict do nothing`) or clearly destructive.

---

## Phase 2 — Security & authorization (2–3 days)

**Exit criterion:** every non-public route returns 401 without a token, customer A cannot touch customer B's data, and RLS blocks direct anon access.

### 2.1 Consolidate auth dependencies

- [ ] Keep `get_current_user`, `require_admin`, `verify_ownership` in **one** module (`app/api/auth.py`).
- [ ] Add `require_staff` for `admin`/`manager`/`baker` where appropriate.
- [ ] Make `require_admin` use the service-role client **or** add a staff read policy.
- [ ] Return the actual staff role from `/auth/me` (not hard-coded `admin`).

### 2.2 Router-level guards

Add `dependencies=[Depends(...)]` to every router:

| Router | Guard |
|---|---|
| `products` | Public for `GET`; `require_admin` for `POST/PUT/DELETE` (per-route) |
| `orders` | `get_current_user`; admin bypass for admin routes |
| `customers` | `get_current_user`; admin for list/delete |
| `cart` | `get_current_user` |
| `inventory` | `require_staff` |
| `bom` | `require_staff` |
| `fulfillment` / `delivery` / `pickup` | `require_staff` (customer reads via order endpoints) |
| `riders` | `require_staff` |
| `reports` | `require_admin` |
| `admin` | `require_admin` |
| `auth/me` | `get_current_user` (already) |

- [ ] Add a test that hits every route without a token and expects 401 (except the allowlist).

### 2.3 Fix customer/order ownership

- [ ] `POST /api/customers` → `require_admin` or remove (customers are created by `/auth/me`).
- [ ] `GET/PUT/DELETE /api/customers/{id}` → require `id == sub` or admin.
- [ ] Prefer `GET/PUT /api/customers/me` and drop the path id.
- [ ] `GET /api/orders` → admin only, or scope to `sub`.
- [ ] `GET /api/orders/{id}` → owner or admin.
- [ ] Replace `GET /api/orders/customer/{id}` with `GET /api/orders/mine`.
- [ ] `PUT/DELETE /api/orders/{id}` → owner or admin; restrict fields (no `cust_id`, no `total_amount`).
- [ ] Add a dedicated `PATCH /api/orders/{id}/status` with an allowed-transition table.

### 2.4 Server-side identity & money

- [ ] Remove `cust_id` and `total_amount` from `CreateOrderRequest`.
- [ ] Derive `cust_id` from `current_user["sub"]`.
- [ ] Fetch products for `prod_ids`; compute line totals and grand total server-side.
- [ ] Reject unavailable products with `409`.
- [ ] Never trust `reference_no` amount; set `gcash_payments.amount` from the computed total.

### 2.5 Admin invite

- [ ] Fix imports.
- [ ] Use lowercase `staff` and column names.
- [ ] Assign the intended role (not always `manager`).
- [ ] If the staff insert fails, delete the invited Auth user (compensating action).
- [ ] Test invite → login → `/auth/me` → authorized route.

### 2.6 RLS

- [ ] Enable RLS on all 12 tables.
- [ ] Add policies per [AUTH.md §7](AUTH.md#7-database-rls).
- [ ] Test with the anon key from `psql`/PostgREST:
  - [ ] `select * from customers` → denied/empty
  - [ ] `select * from orders` → denied/empty
  - [ ] `select * from products` → allowed
- [ ] Test a customer JWT can read only its own rows.
- [ ] Confirm `require_admin` still works.

### 2.7 Cookie/logout

- [ ] Implement `POST /api/auth/logout` (clear cookie + Supabase sign-out) or remove the frontend call.
- [ ] Use `HttpOnly; Secure; SameSite=Lax` cookies via `@supabase/ssr`.
- [ ] Never log tokens or full JWT payloads.

**Exit checklist**

- [ ] Anonymous matrix test passes.
- [ ] Ownership tests pass.
- [ ] Price-tampering test fails safely.
- [ ] RLS test passes.
- [ ] Admin invite works end to end.

---

## Phase 3 — Correctness & data integrity (3–5 days)

**Exit criterion:** order creation, stock deduction, delivery/pickup, and reports behave correctly under failure and retry.

### 3.1 Transactional order creation

- [ ] Write `create_order_tx(...)` as a Postgres function/RPC.
- [ ] Validate customer, fulfillment type, payment method, product ids.
- [ ] Lock/read prices; compute total.
- [ ] Check availability (BOM × quantity ≤ stock).
- [ ] Insert `fulfillment`, `orders`, `cart`, optional `gcash_payments`, optional `delivery`/`pick_up`.
- [ ] Raise on any failure → full rollback.
- [ ] Add an idempotency key (header + table) to prevent double-submit duplicates.
- [ ] Replace `OrderService.create_order` with an RPC call.
- [ ] Map domain errors to 400/409, not 500.

**Verify**

- [ ] Force a GCash insert failure → no rows remain.
- [ ] Submit twice with the same idempotency key → one order.
- [ ] Submit `total_amount` in the body → ignored.

### 3.2 Idempotent inventory deduction

- [ ] Add `inventory_deducted_at timestamptz` to `orders` (or a unique ledger row).
- [ ] Deduct on `Pending → Preparing`, once.
- [ ] Use `select … for update` and `where inv_stock >= needed`.
- [ ] Insert `inventory_ledger(order_id, inv_id, quantity, reason, created_at)`.
- [ ] Return `409` with the shortfall list when insufficient.
- [ ] Remove or gate the manual `POST /inventory/deduct-by-order` route.
- [ ] Update the frontend to stop calling deduction twice.

**Verify**

- [ ] Deduct twice → stock changes once.
- [ ] Over-deduct → 409, stock unchanged.
- [ ] Concurrent orders → no lost updates.

### 3.3 Delivery/pickup details

- [ ] Add `fulfillment_id` to `DeliveryCreate`/`PickUpCreate`.
- [ ] Require it in the request or create the subtype inside `create_order_tx`.
- [ ] Validate that the fulfillment type matches the subtype.
- [ ] Test create → read → update → delete.

### 3.4 Cart fixes

- [ ] Fix `check_item_in_cart` columns.
- [ ] Fix the delete endpoint casing.
- [ ] Bulk-insert cart lines.
- [ ] Enforce `(ord_id, prod_id)` uniqueness or upsert quantities.
- [ ] Add `cart_quan > 0`.

### 3.5 Rider location

- [ ] Either implement `update_location` + add `current_location` to `rider`, or delete the route.
- [ ] Align `rider_id` type.

### 3.6 Customer repository

- [ ] Add `return` to `get_by_email` and `get_by_phone`.
- [ ] Add tests.

### 3.7 Reports

- [ ] Use a half-open `timestamptz` range (`>= Monday 00:00`, `< next Monday 00:00`).
- [ ] Aggregate in SQL.
- [ ] Decide whether revenue is by creation or completion time; document it.
- [ ] Restrict to admin.

### 3.8 Error handling

- [ ] Add a global exception handler mapping Postgres codes:
  - `23505` unique → 409
  - `23503` FK → 409
  - `23514` check → 400/409
  - `22P02` invalid input → 400
- [ ] Stop returning raw exception strings.
- [ ] Add `GET /health` (config + DB ping).

**Exit checklist**

- [ ] All order/inventory/delivery/pickup tests pass.
- [ ] No orphan rows in failure simulations.
- [ ] Reports match manual SQL.

---

## Phase 4 — Quality, performance & operations (ongoing)

### 4.1 Tests & CI

- [ ] Add `pytest`, `pytest-cov`, `httpx`.
- [ ] Write the tests in [TESTING.md](TESTING.md).
- [ ] Add `.github/workflows/backend.yml`:
  - `python -m compileall`
  - `pytest`
  - `ruff` / `mypy` (optional)
- [ ] Require CI on PRs.

### 4.2 Dependencies

- [ ] Replace `requirements.txt` with the minimal list.
- [ ] Add `requirements-dev.txt`.
- [ ] Run `pip-audit`.
- [ ] Pin versions.

### 4.3 Performance

- [ ] Paginate all list endpoints.
- [ ] Batch product/inventory lookups (`in_()`).
- [ ] Cache catalog reads.
- [ ] Add indexes (Phase 1).
- [ ] Measure `/api/products` and `/api/orders/admin/details` with 1k rows.

### 4.4 Observability

- [ ] Structured JSON logs with request ID.
- [ ] Error tracking (Sentry).
- [ ] `/health` and `/ready` endpoints.
- [ ] Uptime monitor.

### 4.5 Naming & cleanup

- [ ] Rename `fullfillment.py` / `fullfillement.py` → `fulfillment.py` (with import updates).
- [ ] Rename `customer_service.SupplyChainService` → `CustomerService` or delete it.
- [ ] Standardize CookieCrave vs CookieKrave.
- [ ] Remove commented-out code and stale comments.
- [ ] Update all docs after renames.

### 4.6 Deployment

- [ ] Production CORS origin.
- [ ] HTTPS + secure cookies.
- [ ] Secret manager.
- [ ] Migrations pipeline.
- [ ] Backups and restore drill.
- [ ] API version prefix `/api/v1`.
- [ ] Rate limiting at the gateway.

---

## Suggested PR sequence

| PR | Scope | Depends on |
|---|---|---|
| 1 | P0-1 + P0-2 (imports + dependency lists) | — |
| 2 | P0-3 + Phase 1 migration (`10_reconcile.sql`) | 1 |
| 3 | Phase 1 model/seed fixes | 2 |
| 4 | P1-1 + P2 auth router guards + ownership | 1 |
| 5 | P1-2 server-side identity/total | 4 |
| 6 | P0-4 transactional order RPC | 2, 5 |
| 7 | P1-6 idempotent inventory + ledger | 6 |
| 8 | P1-7/8/9/10 resource fixes | 2 |
| 9 | P1-5 admin invite + RLS | 4 |
| 10 | Reports, errors, health | 6 |
| 11 | Tests + CI | all |
| 12 | Docs, naming, cleanup | all |

---

## Verification commands

```powershell
# Syntax
.\.venv\Scripts\python.exe -m compileall -q app scripts

# Import / route count
.\.venv\Scripts\python.exe -c "import app.main; print(len(app.main.app.routes), 'routes')"

# Boot
.\.venv\Scripts\uvicorn.exe app.main:app --port 8000

# Smoke (new terminal)
curl http://localhost:8000/
curl http://localhost:8000/health
curl http://localhost:8000/openapi.json

# Tests (after adding them)
.\.venv\Scripts\python.exe -m pytest -q

# Dependency audit
.\.venv\Scripts\python.exe -m pip_audit
```

---

## Definition of done

The backend is "portfolio ready" when:

- [ ] `import app.main` and `uvicorn` succeed with no warnings.
- [ ] `/docs` lists all intended routes with accurate schemas.
- [ ] Every non-public route returns 401 without a token.
- [ ] Customer A cannot read/update/delete customer B or their orders.
- [ ] Order totals are computed server-side and cannot be tampered with.
- [ ] Order creation is atomic (failure leaves no rows).
- [ ] Inventory deduction is idempotent and cannot go negative.
- [ ] Delivery and pickup details can be created for an order.
- [ ] `GET /reports/weekly` returns correct totals for a full week.
- [ ] RLS blocks direct anon access.
- [ ] CI runs compile + tests on every PR.
- [ ] `README.md` quickstart works from a clean clone.
- [ ] Known Issues has no open P0/P1 items.

---

## Risk notes

- **Database changes are the riskiest step.** Back up, stage first, and keep a rollback SQL file.
- **Auth changes can lock out admins.** Test with a real Supabase user before deploying.
- **RLS can break the backend** if `require_admin` still uses the anon client. Switch clients first.
- **Renaming routes breaks the frontend.** Add aliases or coordinate a release.
- **Do not combine the transaction RPC with unrelated refactors.** Keep PRs small and reversible.

---

**Related docs:** [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [TESTING.md](TESTING.md) · [AUTH.md](AUTH.md) · [DATABASE.md](DATABASE.md)
