# Fix Plan

**A phased, checkbox-driven path from "does not boot" to "deployable kiosk backend."**

Work top to bottom. Each phase has a clear exit criterion; do not start the next phase until the current one is verified. Issue IDs reference [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

> **Kiosk context:** customer accounts are removed. Guests order without a login; only staff/admin authenticate. Anything still referencing a `customers` table, `Customer*` model, `CustomerRepository`, `/api/customers`, or `verify_ownership` is cleanup debt, not a feature to restore.

---

## Phase 0 — Finish the kiosk pivot and boot (½–1 day)

**Exit criterion:** `python -c "import app.main"` exits 0, `uvicorn app.main:app` starts, `/docs` renders, and no `customer` / `cust_id` reference remains in executable code.

### 0.1 P0-6 — Remove the dead customer imports and router

- [ ] `app/repository/__init__.py:4` — delete `from .customer_repo import CustomerRepository`.
- [ ] `app/repository/__init__.py:21` — remove `"CustomerRepository"` from `__all__`.
- [ ] `app/main.py:7` — delete `from app.api.endpoints.customer import router as customer_router`.
- [ ] `app/main.py:38` — delete `app.include_router(customer_router, prefix="/api")`.
- [x] `app/api/deps.py` — `get_customer_repository` factory already removed.
- [ ] `app/api/deps.py:8` — replace `from app.repository import *` with explicit imports.
- [x] `app/service/customer_service.py` — already deleted.
- [ ] `app/api/endpoints/auth.py` — the module is entirely commented out and defines no `router`. Either restore a minimal `router = APIRouter(prefix="/auth")` (with a staff-only `/auth/me`) or delete the `main.py:14` import and `main.py:49` `include_router`. Remove the commented customer handlers either way.

**Verify**

```powershell
.\.venv\Scripts\python.exe -c "import app.main; print('app imports'); print(len(app.main.app.routes), 'routes')"
```

Expected: app imports; 57 registered route objects before removing the obsolete per-customer order route, 56 after.

### 0.2 P0-6 — Remove `cust_id` from the order contract and query

- [ ] `app/dto/order.py:10,31` — remove `cust_id` from `OrderBase` and `OrderUpdate`.
- [ ] `app/schema/orders.py` — remove `cust_id` from `CreateOrderRequest`, delete `RawCustomer` and `CustomerTarget`, and drop the `customers` key from `RawOrder`.
- [ ] `app/repository/orders_repo.py:41–42` — replace `customers!inner (...)` with guest fulfillment fields (or remove the join).
- [ ] `app/service/order_service.py` — stop passing `cust_id` into `OrderCreate`; `_format_orders_dto` must stop reading `row.get("customers")`.
- [ ] `app/db/07_orders.sql:13,24–26` — drop `cust_id` and `fk_customer_id`.
- [ ] `scripts/sample_data.sql:1–2,42–43` — remove the `customers` insert and `orders.cust_id` (see 1.6).
- [ ] Do **not** add `gen_random_uuid()` as a fallback. `staff.staff_id` mirrors Supabase Auth `auth.users.id`; guests have no id at all.

**Account for the guest's data instead:**

- [ ] Delivery details go on `delivery`: `contact_name`, `contact_number`, `address`, `floor_unit_num`, `note`.
- [ ] Pickup details go on `pick_up`; add/confirm contact fields if the kiosk needs them.
- [ ] Order status lookup uses an order code/token, not an identity ([P1-11](KNOWN_ISSUES.md#p1-11--guest-order-lookup-has-no-secret-and-no-rate-limit)).

### 0.3 P0-6 — Remove the obsolete ownership guard and route

- [ ] `app/api/auth.py` — delete `verify_ownership`; do not replace it with a `cust_id` comparison.
- [ ] `app/api/endpoints/orders.py` — delete `GET /orders/customer/{customer_id}` and its `get_orders_by_customer` repository call.
- [ ] `app/repository/orders_repo.py` — delete `get_orders_by_customer`.
- [ ] `app/api/endpoints/orders.py` — remove `Depends(verify_ownership)` from `PUT`, `DELETE`, and `/bill`; make those admin-only in Phase 2.
- [ ] Keep `GET /orders/{order_id}` public for now, but treat it as an open issue until it requires an order code.

### 0.4 No-op items already closed

- [x] P0-1 — auth imports corrected (`admin.py` / `auth.py` now import from `app.api.auth`).
- [x] P0-2 — `dependencies=[Depends(...)]` now uses lists.
- [x] P0-3 — `orders.total_amount` exists in `07_orders.sql:18`.
- [x] P0-5 — `app/dto/report.py:5` now imports `from app.dto.enums import OrderStatus`.

**Exit checklist**

- [ ] `python -m compileall -q app scripts`
- [ ] `import app.main` succeeds.
- [ ] `uvicorn app.main:app --reload --port 8000` starts.
- [ ] `GET /` → 200, `GET /docs` → 200, `GET /openapi.json` → 200.
- [ ] `rg -n "Customer|customer|cust_id" app scripts` matches only comments/history you intend to keep.
- [ ] A fresh `07_orders.sql` creates without a `customers` dependency.

---

## Phase 1 — Schema & model alignment (1–2 days)

**Exit criterion:** every model validates against a row returned by the database; a create/read/update/delete cycle works for every resource; guest contact data has a home.

### 1.1 Order statuses

- [x] Keep the five DB values (`Pending`, `Preparing`, `Out for Delivery`, `Completed`, `Cancelled`) and the `OrderStatus` enum in `app/dto/enums.py`.
- [ ] Delete the dead `order_status_transitions` `Literal` (still lists `Confirmed`, `Baking`, `For Pickup`; nothing imports it).
- [ ] Document the transition rules (see [DATA_FLOWS.md §7](DATA_FLOWS.md#7-order-status-lifecycle)).
- [ ] Keep `PaymentMethod = Literal["Cash", "GCash"]`.

### 1.2 Primary keys and identity

- [ ] `products.prod_id` → `generated always as identity` (or sequence default).
- [ ] Keep `staff.staff_id` client/Auth-supplied (no default) so it mirrors `auth.users.id`.
- [ ] `cart`: add `cart_id bigserial primary key` **or** `primary key (ord_id, prod_id)`.
- [ ] Add `check (cart_quan > 0)`.
- [ ] Add unique `(bom.prod_id, bom.inv_id)` if one ingredient should appear once per product.
- [ ] Add unique `gcash_payments.reference_no` if references must be globally unique.
- [ ] Do not reintroduce a customer identity table.

### 1.3 Column/model mismatches

- [ ] `Rider*` `rider_id` `str` → `int` (or change the DB column to `text`; pick one).
- [ ] `GCashPaymentCreate.amount` → `ge=0`, preferably `Decimal`.
- [ ] `CartBase.cart_quan` → `gt=0`.
- [ ] `DeliveryCreate` / `PickUpCreate` keep `fulfillment_id: int` (already added).
- [ ] `CreateOrderRequest` rename `ord_pay_meth` → `payment_method`, `ord_f_type` → `fulfillment_type`.
- [ ] `CreateOrderRequest` drops `cust_id` and `total_amount` (Phase 2 / P1-2).
- [ ] `ProductCreate` add `prod_id` **or** rely on identity (preferred).
- [ ] Confirm guest contact fields exist on `delivery` / `pick_up`.

### 1.4 Indexes and delete behavior

- [ ] `idx_orders_status`, `idx_orders_time`, `idx_cart_ord_id`, `idx_bom_inv_id`, `idx_delivery_rider_id`.
- [ ] Do **not** create `idx_orders_cust_id`; the column is being removed.
- [ ] Decide `ON DELETE` for each FK:
  - `cart → orders`: `CASCADE`
  - `gcash_payments → orders`: already `CASCADE`
  - `delivery/pick_up → fulfillment`: `CASCADE`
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
- [ ] `POST /api/orders` returns 201 with no `cust_id`.
- [ ] A guest order carries contact details on `delivery` or `pick_up`.

### 1.6 Rewrite the seed file

- [ ] `scripts/sample_data.sql`:
  - remove the `customers` insert entirely
  - do not supply `cust_id`
  - insert `fulfillment` rows and reference `fulfillment_id`
  - use `payment_method` (not `ord_pay_meth`) and `fulfillment_id` (not `ord_f_type`)
  - remove `invoices`
  - create `delivery`/`pick_up` rows with contact details
  - create `gcash_payments` for GCash orders
- [ ] Make it idempotent (`on conflict do nothing`) or clearly destructive.

---

## Phase 2 — Security & authorization (2–3 days)

**Exit criterion:** every staff route returns 401 without a token, guests can order and look up only their own order, and RLS blocks direct anon access.

### 2.1 Consolidate auth dependencies

- [ ] Keep `get_current_user` and `require_admin` in **one** module (`app/api/auth.py`).
- [ ] Add `require_staff` for `admin`/`manager`/`baker` where appropriate.
- [ ] Make `require_admin` use the service-role client **or** add a staff self-read policy.
- [ ] Expose a staff-only `/auth/me` returning `{id, email, role, staff_id}`, or remove the router entirely.
- [ ] Never resurrect `verify_ownership`.

### 2.2 Router-level guards

Add `dependencies=[Depends(...)]` to every staff router:

| Router | Guard |
|---|---|
| `products` | Public for `GET`; `require_admin` for `POST/PUT/DELETE` (per-route) |
| `orders` | `require_admin` for list, admin details, update, delete, bill; guest create/lookup explicitly public |
| `cart` | `require_staff` (guest carts are written by `POST /orders`) |
| `inventory` | `require_staff` |
| `bom` | `require_staff` |
| `fulfillment` / `delivery` / `pickup` | `require_staff` for admin operations; guest creation goes through the order flow |
| `riders` | `require_staff` |
| `reports` | `require_admin` |
| `admin` | `require_admin` |
| `auth` | `get_current_user` if `/auth/me` is restored |

- [ ] Add a test that hits every route without a token and expects 401 (except the guest allowlist).

### 2.3 Guest order access

- [ ] `POST /api/orders` stays public and ignores any client-supplied identity.
- [ ] `GET /api/orders` and `/api/orders/admin/details` → `require_admin`.
- [ ] `PUT/DELETE /api/orders/{id}` and `/bill` → `require_admin`; guests never mutate an order after creation.
- [ ] `GET /api/orders/{id}` → require an order code/token (and optionally the contact number).
- [ ] Delete `GET /api/orders/customer/{id}`; there is no customer scope.
- [ ] Add a dedicated `PATCH /api/orders/{id}/status` with an allowed-transition table.

### 2.4 Server-side money

- [ ] Remove `total_amount` from `CreateOrderRequest`.
- [ ] Fetch products for `prod_ids`; compute line totals and grand total server-side.
- [ ] Reject unavailable products with `409`.
- [ ] Never trust `reference_no` amount; set `gcash_payments.amount` from the computed total.
- [ ] `OrderService.create_order` takes the `CreateOrderRequest` object (not a dict); keep that signature.

### 2.5 Admin invite

- [ ] Use lowercase `staff` and column names in the PostgREST insert.
- [ ] Assign the intended role (not always `manager`).
- [ ] If the staff insert fails, delete the invited Auth user (compensating action).
- [ ] Test invite → login → `/auth/me` → authorized route.
- [ ] Confirm the endpoint is reachable after the Phase 0 import cleanup.

### 2.6 RLS

- [ ] Enable RLS on all **11** tables (no `customers`).
- [ ] Add policies per [AUTH.md §8](AUTH.md#8-database-rls).
- [ ] Test with the anon key from `psql`/PostgREST:
  - [ ] `select * from orders` → denied/empty
  - [ ] `select * from products` → allowed
  - [ ] `select * from staff` → self row only
- [ ] Confirm `require_admin` still works.
- [ ] Do not write any `auth.uid() = cust_id` policy.

### 2.7 Cookie/logout

- [ ] Implement `POST /api/auth/logout` (clear cookie + Supabase sign-out) or remove the frontend call.
- [ ] Use `HttpOnly; Secure; SameSite=Lax` cookies via `@supabase/ssr`.
- [ ] Never log tokens or full JWT payloads.

**Exit checklist**

- [ ] Anonymous matrix test passes.
- [ ] Guests can create an order without a token.
- [ ] A guessed sequential order id without the code is rejected.
- [ ] Price-tampering test fails safely.
- [ ] RLS test passes.
- [ ] Admin invite works end to end.

---

## Phase 3 — Correctness & data integrity (3–5 days)

**Exit criterion:** order creation, stock deduction, delivery/pickup, and reports behave correctly under failure and retry.

### 3.1 Transactional order creation

- [ ] Write `create_order_tx(...)` as a Postgres function/RPC.
- [ ] Validate fulfillment type, payment method, product ids, and guest contact details.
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
- [ ] Submit `total_amount` in the body → ignored or rejected.
- [ ] Submit `cust_id` in the body → ignored or rejected.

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

- [ ] Keep `fulfillment_id` on `DeliveryCreate`/`PickUpCreate`.
- [ ] Require it in the request or create the subtype inside `create_order_tx`.
- [ ] Validate that the fulfillment type matches the subtype.
- [ ] Validate guest contact fields (name, number, address/schedule).
- [ ] Test create → read → update → delete.

### 3.4 Cart fixes

- [ ] Fix `check_item_in_cart` columns (`ord_id`, `prod_id`).
- [ ] Fix the delete endpoint casing.
- [ ] Bulk-insert cart lines.
- [ ] Enforce `(ord_id, prod_id)` uniqueness or upsert quantities.
- [ ] Add `cart_quan > 0`.

### 3.5 Rider location

- [ ] Either implement `update_location` + add `current_location` to `rider`, or delete the route.
- [ ] Align `rider_id` type.

### 3.6 Customer leftovers

- [x] ~~Add `return` to `CustomerRepository.get_by_email` / `get_by_phone`~~ — **obsolete**: the repository, DTOs, endpoint, and table were deleted. Tracked under [🪦 P2-2](KNOWN_ISSUES.md#-obsolete).
- [x] Delete `app/service/customer_service.py` — already deleted.
- [ ] Confirm no customer module, table, route, or DTO remains.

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
- [x] Delete `customer_service.py` (already deleted; do not rename/revive it).
- [ ] Standardize CookieCrave vs CookieKrave.
- [ ] Remove commented-out code (including the dead `/auth` handler) and stale comments.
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
| 1 | P0-6 import cleanup (`repository/__init__.py`, `main.py`, `deps.py` star import, `auth.py`; `customer_service.py` already deleted) — app boots | — |
| 2 | P0-6 data cleanup (`cust_id` out of DTOs/schema, `customers!inner` join, `07_orders.sql`, seed) | 1 |
| 3 | Delete `verify_ownership` + legacy `/orders/customer/{id}`; admin-only mutations | 2 |
| 4 | P1-1 router guards + staff-only `/auth` | 1 |
| 5 | P1-11 guest order code/token lookup | 3 |
| 6 | P1-2 server-side totals; remove client `total_amount` | 2 |
| 7 | P0-4 transactional order RPC (`create_order_tx`) | 2, 6 |
| 8 | P1-6 idempotent inventory + ledger | 7 |
| 9 | P1-5 admin invite + P1-4 RLS | 4 |
| 10 | P1-8/9/10 resource fixes (product create, cart delete, rider location) | 2 |
| 11 | Reports, errors, health | 7 |
| 12 | Tests + CI | all |
| 13 | Docs, naming, cleanup | all |

> PRs 1–2 are the kiosk pivot completion. Do not mix them with the transaction RPC.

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
- [ ] No `Customer*` DTO, `CustomerRepository`, `/api/customers` route, or `cust_id` column exists.
- [ ] Every non-public route returns 401 without a token.
- [ ] A guest can place an order with no account and no token.
- [ ] A guest can retrieve only their own order (code/token + optional contact check).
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
- **Dropping `cust_id` loses historical order ownership.** Backfill guest contact details into `delivery` / `pick_up` before dropping if old orders must remain traceable.
- **Auth changes can lock out admins.** Test with a real Supabase staff user before deploying.
- **RLS can break the backend** if `require_admin` still uses the anon client. Switch clients first.
- **Renaming routes breaks the frontend.** Add aliases or coordinate a release.
- **Do not combine the transaction RPC with unrelated refactors.** Keep PRs small and reversible.

---

**Related docs:** [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [TESTING.md](TESTING.md) · [AUTH.md](AUTH.md) · [DATABASE.md](DATABASE.md)
