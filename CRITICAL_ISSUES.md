# Critical Issues

> **Historical review — August 2026.** This document captures the full-stack review that motivated the current cleanup. It predates the **kiosk pivot** (customer accounts removed, guest ordering, staff/admin auth only). Treat [KNOWN_ISSUES.md](KNOWN_ISSUES.md) as the current backend defect register; this file is kept for the frontend findings and for the history of what was fixed.
>
> Tags used below: **✅ fixed**, **🪦 obsolete**, **⚠️ still open** (with the current ID where one exists).

Wellness check of the CookieKrave project (Aug 2026). Overall verdict at the time: **4/10 — runs in dev, not shippable.**

Everything below is scoped to code outside Supabase data-access (those were excluded from the review).

> **Kiosk update:** the `customers` table, `app/api/endpoints/customer.py`, the `Customer*` DTOs, and `CustomerRepository` are deleted. There is no customer sign-in or customer identity. Guest contact details live on `delivery` / `pick_up`; only staff/admin authenticate. The backend is mid-migration: the stale `CustomerRepository` re-export in `repository/__init__.py` currently blocks startup, and `cust_id`/`customers` references remain in the order SQL and admin join ([P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete)).

---

## 🔴 Critical — fix first

### 1. Most endpoints are unauthenticated — ⚠️ still open (P1-1)

At review time, orders, products, inventory, cart, BOM, fulfillment, riders, and reports had **zero** auth dependencies; only `customers` and `admin` were guarded.

**Current state (December 2026):**

- Customer endpoints are gone.
- The app declares **57 routes**: **10 guarded** (`6 require_admin`, `4 legacy verify_ownership`), **47 public**.
- The app does not boot today because `repository/__init__.py` still imports the deleted customer repository.
- `GET /api/orders` is now `require_admin`; `GET /api/orders/{id}` is public and enumerable.

**Fix:** router-level `dependencies=[...]` for every staff router, with an explicit guest allowlist. See [P1-1](KNOWN_ISSUES.md#p1-1--most-endpoints-are-unauthenticated).

### 2. Server trusts the client on order creation — ⚠️ still open (P1-2 / P0-6)

`CreateOrderRequest` no longer carries `cust_id`, but it still accepts `total_amount` from the client, and `OrderService.create_order` stores it without recomputing.

Consequences:

- Any guest can set `total_amount` to ₱0.01.
- There is no customer identity left to spoof; the remaining risk is price tampering.
- Separately, order inserts still fail because the SQL `orders.cust_id` is `NOT NULL` and its FK points at the deleted `customers` table.

**Fix:** compute totals server-side; drop the `cust_id` column/FK from the schema. See [P1-2](KNOWN_ISSUES.md#p1-2--the-client-controls-the-order-total) and [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

### 3. Inventory is deducted twice and can go negative — ⚠️ still open (P1-6)

- The frontend called `inventoryApi.deductByOrder(orderId)` twice on a `Completed` transition.
- `backend/app/service/supply_chain_service.py` (`update_inventory`) is non-idempotent — every call deducts again.
- No check that stock is sufficient, no floor at zero.

**Fix:** make deduction idempotent (deduct once on a specific status transition, tracked server-side), check stock first, prevent negative stock. See [P1-6](KNOWN_ISSUES.md#p1-6--inventory-deduction-is-non-idempotent-and-unsafe).

### 4. JWT tokens printed to console on every request — ✅ fixed

The old `app/api/deps.py` printed the raw token and payload. Those prints are gone; a scan of `app/` finds no active `print()` calls. The remaining `print()` lines in `app/api/endpoints/auth.py` are inside commented-out code.

**Still relevant:** do not log tokens in the rebuilt staff `/auth` flow.

---

## 🟠 High

### 5. `next build` is broken right now — frontend, unchanged by the kiosk pivot

`tsc --noEmit` failed with 4 errors:

| File | Error |
|---|---|
| `frontend/src/app/reports/page.tsx:285` | `dropShadow` not valid in CSSProperties |
| `frontend/src/app/reports/page.tsx:439` | `marginHeight` not valid (meant `marginRight`) |
| `frontend/src/components/layout/AdminGuard.tsx:6` | `IS_MOCK` is not exported from `@/lib/api` |
| `frontend/src/components/layout/AdminGuard.tsx:9` | `isAdmin` does not exist on `AuthContextValue` |

The AdminGuard bugs are functional, not cosmetic: `isAdmin` is `undefined`, so the guard **redirects admins back to login**.

Also: `npm run lint` is broken — `next lint` was removed in Next.js 15.

**Fix:** typecheck/lint before every commit. Either fix AdminGuard (`IS_MOCK` doesn't exist in `frontend/src/lib/api.ts`; add `isAdmin` to `frontend/src/hooks/useAuth.tsx`'s context) or delete it.

### 6. Frontend/backend contract drift — partially obsolete

At review time the backend had renamed `ord_pay_meth` → `payment_method` and still returned `ord_id` / `cust_id`. The dashboard adapter still read `raw.ord_pay_meth`, so the Settlement column always showed "Cash". `validateBOM` read `(order as any).prod_ids`, which the backend never returns, so BOM validation always passed.

**Kiosk impact:** `cust_id` is now legacy and being removed; guest orders have no customer block. The admin dashboard join (`customers!inner`) still targets the deleted table, so the dashboard query is broken until [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) is finished; `_format_orders_dto` no longer reads a customer block.

**Fix:** one source of truth for the order shape (guest delivery/pickup fields included), remove `as any` casts, and typecheck so drift fails the build.

### 7. Order creation isn't transactional — ⚠️ still open (P0-4)

`OrderService.create_order` inserts `fulfillment → orders → cart → gcash_payments` with no transaction. If a later step fails, earlier rows remain. It also catches every exception and returns `{"status": "Failed", "error": str(e)}`.

**Fix:** one Postgres RPC that inserts everything and rolls back on failure. See [P0-4](KNOWN_ISSUES.md#p0-4--order-creation-is-not-transactional).

### 8. Client-side pagination + N+1 requests — ⚠️ still open (P2-5)

`dashboard.adapter.ts` `fetchPendingOrders` fetched all orders and sliced client-side. `fetchAndAdaptOrder` was dead code and fired ~3+ requests per order plus one per cart item.

**Fix:** `limit`/`offset` on `GET /api/orders`; hydrate fulfillment/cart server-side. Customer hydration is no longer applicable because customers are gone. See [P2-5](KNOWN_ISSUES.md#p2-5--no-pagination-and-heavy-n1-queries).

---

## 🟡 Medium

### 9. Two identical customer UIs — 🪦 obsolete (kiosk pivot)

`frontend/src/app/home-customer/` and `frontend/src/app/customer-ui/` duplicated the customer storefront, and the auth callback routed only to `/customer-ui`.

**Why obsolete:** there is no customer account or customer auth callback anymore. If the frontend still contains both directories, delete them as part of the kiosk UI cleanup; do not restore a customer profile area. This item is not tracked in [KNOWN_ISSUES.md](KNOWN_ISSUES.md) because it is frontend-only.

### 10. `requirements.txt` is a `pip freeze` dump — ⚠️ still open (P2-9)

Contains ipython, jupyter, nbconvert, pyiceberg, pipreqs, etc. (`backend/requirements.txt`).

**Fix:** list only the packages actually imported (fastapi, uvicorn, supabase, pydantic, pydantic-settings, PyJWT, nameparser, python-multipart, httpx...). See [P2-9](KNOWN_ISSUES.md#p2-9--requirementstxt-is-a-pip-freeze-dump).

### 11. No tests, no CI, no error boundaries — ⚠️ still open (P3-1)

Zero test files on either side, no CI pipeline, and `alert()` is used for error handling (`frontend/src/app/orders/page.tsx:81`).

**Fix (minimal):** smoke tests for guest order creation + inventory deduction, and a GitHub Actions workflow running `tsc --noEmit` + backend compile/tests. See [TESTING.md](TESTING.md).

### 12. Dead code and debug leftovers — partially open

- `backend/app/api/endpoints/auth.py` is entirely commented out (~150 lines). It defines no `router`; the old customer provisioning survives only in comments, and `main.py` no longer imports it.
- `backend/app/service/customer_service.py` has been deleted; no dead customer service remains.
- Commented-out blocks remain in `frontend/src/app/page.tsx`.
- Confused comments remain in `backend/app/config.py` and `backend/app/api/deps.py`.

**Fix:** delete, don't comment out. The auth/customer leftovers are part of [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

### 13. Auth cookie hygiene — ⚠️ still open (staff auth only)

The old callback wrote the access token to a plain `document.cookie` with `max-age=3600`, no `Secure`, no `HttpOnly`.

`authApi.logout()` (`frontend/src/lib/api.ts`) hits `/api/auth/logout`, which **does not exist** on the backend — the backend `/auth` router currently exposes **zero active routes**.

**Fix:** implement `POST /api/auth/logout` (or remove the call), and use `@supabase/ssr` cookie handling. This now applies to staff sessions only; guests need no cookie.

---

## ✅ Not broken (leave as is)

- `.env` is gitignored and untracked — secrets are not committed.
- `python -m compileall` succeeds for all **46** Python files under `app/` and `scripts/`.
- Layering is sound: repo → service → endpoint.
- DB schema is versioned in `backend/app/db/*.sql`.

> Compiling is not the same as importing: `import app.main` still fails on the stale customer repository import.

---

## Suggested 2-week plan (historical, now superseded)

| Week | Focus |
|---|---|
| 1 | #1 router auth, #2 server-side order totals, #4 remove token prints, #5 fix build (AdminGuard + tsc errors) |
| 2 | #3 idempotent stock deduction, #6 contract drift, #7 transactional order creation, then #9-#13 cleanup + a few smoke tests |

The current, kiosk-aware order is in [FIX_PLAN.md](FIX_PLAN.md): finish the customer cleanup first, then auth/guest access, then the transactional order flow.

---

**Related docs:** [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [FIX_PLAN.md](FIX_PLAN.md) · [AUTH.md](AUTH.md) · [API.md](API.md)
