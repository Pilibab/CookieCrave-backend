# Authentication & Authorization

**Staff/admin only. Supabase Auth issues the identity; FastAPI verifies it. Guests order without an account.**

This document covers the current auth implementation, the exact checks performed, and the gaps that make most of the API open. It reflects the kiosk pivot: the `customers` table, customer DTOs, customer repository, and `/api/customers` routes are gone.

> **Startup blocker:** `app/repository/__init__.py:4` still imports the deleted `customer_repo`, so `import app.api.auth` fails before any check runs. `main.py` no longer imports the commented-out `/auth` module. See [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

## 1. Trust model

```mermaid
flowchart LR
    K["Kiosk / guest<br/>(no account)"] -->|"public catalog + order"| API["FastAPI"]
    S["Staff browser"] -->|"email/password or OAuth"| SA["Supabase Auth"]
    SA -->|"access token (JWT)"| S
    S -->|"Authorization: Bearer<br/>or sb-access-token cookie"| API
    API -->|"JWKS"| SA
    API -->|"anon / service role"| PG[("PostgreSQL")]
```

- **Supabase Auth is the identity provider for staff.** The backend never creates passwords or issues tokens.
- **The JWT is the source of staff identity.** `sub` is the staff user UUID; `email` is the login email; `app_metadata.provider` is the OAuth provider.
- **The only domain identity table is `staff`** (`admin`, `manager`, `baker`). There is no customer identity mapping.
- **Two Supabase clients exist:** anon (RLS-bound) and service role (bypasses RLS) for staff invites and other privileged writes. See [CONFIGURATION.md](CONFIGURATION.md).

### Guest identity is per order, not per account

A guest never signs in. Whatever identifies them belongs to the order:

- `delivery.contact_name` / `contact_number` / address, or
- `pickup` schedule details, and
- the order itself (`ord_id`) used for status lookup.

There is no persistent guest profile to authorize against. Any "who owns this order" rule must therefore be based on an order-level secret/code or verified contact details — not `auth.uid() = cust_id`, because `cust_id` is being removed.

---

## 2. Token acquisition (frontend)

The staff dashboard uses the Supabase JS client to sign in. The resulting access token is sent to the backend in one of two ways:

| Transport | Header/Cookie | Used by |
|---|---|---|
| Bearer header | `Authorization: Bearer <jwt>` | API calls from callback/auth flows |
| Cookie | `sb-access-token=<jwt>` | Dashboard/browser calls |

The backend reads **both**. The cookie name `sb-access-token` is a custom name; Supabase SSR normally uses `sb-<project-ref>-auth-token` (often chunked). The frontend's manual `document.cookie` write is what makes this work today. See [§9 Cookie & session hygiene](#9-cookie--session-hygiene).

Guests send neither header nor cookie. Public routes must work with no token at all.

---

## 3. `get_current_user`

**File:** `app/api/auth.py`

```python
security = HTTPBearer(auto_error=False)

jwks_client = PyJWKClient(
    f"{configs.SUPABASE_URL.get_secret_value()}/auth/v1/.well-known/jwks.json"
)

def get_current_user(
    request: Request,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security),
) -> dict[str, Any]:
    token = credentials.credentials if credentials else None
    if not token:
        token = request.cookies.get("sb-access-token")
    if not token:
        raise HTTPException(401, "Not authenticated: …")

    signing_key = jwks_client.get_signing_key_from_jwt(token)
    payload = jwt.decode(
        token,
        signing_key.key,
        algorithms=["HS256", "ES256"],
        options={"verify_aud": False},
    )
    return payload
```

### Behavior

| Step | Detail |
|---|---|
| 1 | `HTTPBearer(auto_error=False)` means a missing header is not an automatic 403; the cookie fallback runs |
| 2 | Reads `Authorization: Bearer` first |
| 3 | Falls back to the `sb-access-token` cookie |
| 4 | Fetches the signing key from Supabase JWKS (cached by `PyJWKClient`) |
| 5 | Verifies signature; accepts `HS256` and `ES256`; **does not verify audience** |
| 6 | Returns the full payload |

### Errors

| Condition | Response |
|---|---|
| No header and no cookie | `401 Not authenticated: Missing both authorization token bearer header and matching cookie session state.` |
| Expired token | `401 Token expired.` |
| Invalid signature/format | `401 Invalid token: …` |

### Notes & risks

- `verify_aud=False` disables audience validation. Supabase access tokens use `aud = "authenticated"`; validating it would reject tokens minted for other audiences.
- Accepting both `HS256` and `ES256` is suspicious. Supabase projects using the legacy JWT secret sign with HS256, but the JWKS endpoint exposes asymmetric keys. `PyJWKClient.get_signing_key_from_jwt` selects a key by `kid`; legacy HS256 tokens may not resolve. `SUPABASE_JWT_SECRET` is required by config but never used.
- JWKS is fetched lazily on first request; an unreachable Supabase Auth makes every authenticated request fail.
- No token revocation check beyond expiry. Supabase refresh/logout invalidation is not consulted.
- This dependency is **staff-facing only**. Do not attach it to guest order routes.

---

## 4. `require_admin`

**File:** `app/api/auth.py`

```python
def require_admin(
    current_user: dict = Depends(get_current_user),
    staff_repo: StaffRepository = Depends(get_staff_repository),
) -> dict:
    user_email = current_user.get("email")
    if not user_email:
        raise HTTPException(401, "Invalid session: …")

    staff_member = staff_repo.get_by_email(user_email)
    if not staff_member:
        raise HTTPException(403, "Access Denied: This account is not registered as a member of staff.")
    if getattr(staff_member, "role", None) != "admin":
        raise HTTPException(403, "Access Denied: Administrative privileges required.")
    return current_user
```

### Checks

1. Valid JWT (`get_current_user`).
2. JWT must contain `email`.
3. `staff.staff_email` must equal that email.
4. `staff.role` must be exactly `"admin"`.

### Issues

| Issue | Impact |
|---|---|
| Uses `get_staff_repository` → **anon** client | If RLS is enabled on `staff` without a read policy, every admin check returns 403 |
| Only `role == "admin"` | `manager` and `baker` cannot use admin routes; the invite endpoint creates `manager` |
| Email-based lookup | If a staff member changes their Auth email, the `staff` row must be updated |
| `getattr(..., None)` masks model/dict mismatches | If the repo returns a dict, role check silently fails → 403 |
| No `staff_id` ↔ `sub` verification | A staff row with someone else's email grants access to that email's account |

### Who uses it today

Six routes declare `require_admin`:

- `GET /api/orders`
- `GET /api/orders/admin/details`
- `POST /api/products`
- `PUT /api/products/{product_id}`
- `DELETE /api/products/{product_id}`
- `POST /api/admin/invite-staff`

Four order routes declare the legacy `verify_ownership` dependency; all other routes are public. Counts: **10 guarded, 47 public, 57 remaining routes** — but the app does not boot, so 0 are reachable today.

---

## 5. `verify_ownership` (obsolete)

**File:** `app/api/auth.py`

```python
def verify_ownership(
    order_id: int,
    current_user: dict = Depends(get_current_user),
    order_repo: OrderRepository = Depends(get_order_repository),
) -> Order:
    order = order_repo.get_by_id(order_id)
    if not order:
        raise HTTPException(404, "Order not found")
    if str(order.cust_id) != str(current_user.get("sub")):
        raise HTTPException(403, "Forbidden: Not your order")
    return order
```

### Why it no longer fits

- **It compares a staff JWT `sub` to `orders.cust_id`.** Guest orders have no Supabase user, so no legitimate caller can pass.
- **Admins are blocked.** There is no admin bypass, so an admin updating any order fails the comparison.
- **The dependency list syntax is fixed** (`dependencies=[Depends(verify_ownership)]`), but the route set still includes `GET /orders/customer/{customer_id}`, which has no `order_id` parameter. FastAPI would treat `order_id` as a required query parameter.
- **`GET /orders/{id}` is public**, so ownership is not actually enforced where it matters.

### What replaces it

With customer accounts gone, there is no `sub` to compare. Options, in order of preference:

1. **Admin-only writes.** Put `require_admin` on `PUT /api/orders/{id}`, `DELETE /api/orders/{id}`, and the bill route. Guests never mutate orders after creation.
2. **Order lookup by opaque code.** For guest status checks, add a non-sequential `order_code` (or signed token) returned at creation and required for `GET /api/orders/{id}`. Do not rely on sequential `ord_id`.
3. **Contact verification.** For pickup/delivery changes, require the contact number on the order in addition to the order code.

Delete `verify_ownership` and the stacked `GET /orders/customer/{customer_id}` route as part of [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete). (`get_orders_by_customer` is already gone.)

---

## 6. `/auth` routes

**File:** `app/api/endpoints/auth.py`

The file is **entirely commented out** — there is no `router` object at all. `app/main.py` no longer imports or registers it, so it cannot block startup; re-enabling that import without restoring a router would raise `ImportError: cannot import name 'router'`.

```python
# The entire module is comments today:
# router = APIRouter(prefix="/auth", tags=["auth"])
# @router.get("/me", ...)
# def sync_user_profile(...):
#     ...
```

Current facts:

- **Zero routes** are exported, and zero routes are registered.
- The module does not import `CustomerRepository` at module level; the old customer logic survives only inside commented-out blocks (`CustomerRepository(...)` calls at lines 50 and 106).
- Everything else — `APIRouter`, `get_current_user`, `supabase_admin`, `HumanName`, `HTTPException` — is commented out too.
- There is **no** `/auth/me`, `/auth/login`, `/auth/logout`, or `/auth/refresh` route today.
- The frontend should derive staff identity from the Supabase session and `staff` role lookups, or wait for a rebuilt `/auth/me`.

When rebuilt, `/auth/me` should return only staff shape:

```json
{
  "user": {
    "id": "uuid",
    "email": "baker@example.com",
    "role": "admin",
    "staff_id": "uuid"
  }
}
```

No customer branch, no profile insert, no name parsing.

### Defect history

The old handler imported `get_current_user` from `app.api.deps` instead of `app.api.auth`, and lazily provisioned customer rows. Both bugs are gone only because the whole module is commented out. The import is now commented out in `main.py`, so the module no longer blocks startup; rebuilding `/auth` remains a Phase 2 auth task.

---

## 7. Guest order access model

Guest ordering creates rows without a JWT. The backend must not trust a client-supplied identity, and there is no `cust_id` to trust anyway.

| Operation | Proposed access |
|---|---|
| `GET /products`, `GET /products/{id}` | Public |
| `POST /orders` | Public; backend ignores any client identity and computes money |
| `POST /delivery`, `POST /pickup` | Public; contact details are the guest's own data |
| `GET /orders/{id}` | Requires an order code/token, not just `ord_id` |
| `PUT/DELETE /orders/{id}`, bill | Admin only |
| `GET /orders` (list), admin dashboard | Admin only |
| `/cart`, `/inventory`, `/bom`, `/fulfillment`, `/delivery` admin operations, `/riders`, `/reports` | Staff/admin only |

Notes:

- `POST /orders` no longer requires `cust_id`, but it still accepts `total_amount` in `CreateOrderRequest`; the money half is a kiosk-legacy defect ([P1-2](KNOWN_ISSUES.md#p1-2--the-client-controls-the-order-total)).
- `GET /orders/{id}` is currently public and accepts sequential integer IDs, so anyone can enumerate orders. Treat this as an open issue even after the customer cleanup.
- Guest cart rows currently use a `cust_id`-based primary key in code (`CartRepository(pk_field="cust_id")`) while the SQL `cart` table has no such column. The target is an order-scoped cart keyed by `cart_id` or `(ord_id, prod_id)`.

---

## 8. Database RLS

The SQL files do **not** enable Row Level Security. If RLS is off, the anon key can read/write all tables, and the endpoint guards are the only protection. If RLS is on without policies, the anon client (used by `require_admin`) cannot read `staff`, breaking admin checks.

### Recommended policy model (11 tables, no customers)

```sql
-- Enable RLS everywhere
alter table staff          enable row level security;
alter table orders         enable row level security;
alter table cart           enable row level security;
alter table gcash_payments enable row level security;
alter table products       enable row level security;
alter table inventory      enable row level security;
alter table bom            enable row level security;
alter table rider          enable row level security;
alter table fulfillment    enable row level security;
alter table delivery       enable row level security;
alter table pick_up        enable row level security;

-- Public catalog
create policy "products are public"
    on products for select using (true);

-- A staff member can read their own row (needed by require_admin with the anon client)
create policy "staff read self"
    on staff for select using (auth.uid() = staff_id);

-- Staff-only tables and writes
create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
    select exists (select 1 from staff s where s.staff_id = auth.uid());
$$;

create policy "staff manage inventory" on inventory
    for all using (public.is_staff());
-- repeat for bom, rider, fulfillment, delivery, pick_up, staff,
-- and all writes to products, orders, cart, gcash_payments
```

Guest inserts (orders, delivery, pickup, cart) go through the FastAPI backend using the service-role client, which bypasses RLS. Do **not** add anon insert policies for guest data unless the kiosk talks to PostgREST directly.

> The service-role key bypasses RLS. Keep it server-side only. The anon key is safe to expose only if every table has correct policies.

### Policy/testing checklist

- [ ] RLS enabled on all 11 tables.
- [ ] `customers` no longer exists and has no policies.
- [ ] Anon key cannot `select * from orders`, `cart`, or `gcash_payments`.
- [ ] A staff JWT can manage catalog/inventory/fulfillment.
- [ ] A staff JWT can read its own `staff` row.
- [ ] `require_admin` works with RLS enabled (staff read policy or service client).
- [ ] Guest order creation still works through the backend service client.

---

## 9. Cookie & session hygiene

Current frontend behavior (from the full-stack review):

- Access token written to `document.cookie` as `sb-access-token`, `max-age=3600`.
- **No `HttpOnly`** → readable by JavaScript, so any XSS steals the token.
- **No `Secure`** → sent over HTTP in development and potentially production.
- No `SameSite` policy specified.
- `authApi.logout()` calls `POST /api/auth/logout`, which **does not exist** on the backend.

### Recommended

- Use `@supabase/ssr` cookie handling (`sb-<ref>-auth-token`), or have the backend set an `HttpOnly; Secure; SameSite=Lax` cookie after a token exchange.
- Implement `POST /api/auth/logout` that clears the cookie and calls Supabase sign-out, or remove the frontend call.
- Keep access tokens short-lived and rely on refresh tokens.
- Never log tokens. (The current backend does **not** print tokens; earlier review findings have been removed.)

Guest sessions need no cookie at all. If you introduce an order-access cookie or token, scope it to one order and keep it short-lived.

---

## 10. Authorization gaps

| Resource | Read | Write | Correct? |
|---|---|---|---|
| Products | Public | Admin | ✅ intended |
| Orders — list/admin view | Admin | Admin | ✅ intended |
| Orders — create | Public (guest) | Public (guest) | ⚠️ intended, but body still trusts `total_amount` |
| Orders — get by id | Public | — | ❌ sequential-ID enumeration; no order code |
| Orders — update/delete/bill | Legacy `verify_ownership` (unusable) | Legacy `verify_ownership` | ❌ needs admin-only |
| Orders — by customer | Legacy `verify_ownership` | — | ❌ obsolete with customer accounts |
| Cart | Public | Public | ❌ |
| Inventory | Public | Public | ❌ |
| BOM | Public | Public | ❌ |
| Fulfillment/Delivery/Pickup | Public | Public | ❌ |
| Riders | Public | Public | ❌ |
| Reports | Public | — | ❌ financial data |
| Staff invites | — | Admin (route currently fails on `"STAFF"` casing) | ⚠️ |
| ~~Customers~~ | — | — | **Removed** |

### Attack scenarios enabled today

1. **Enumerate every order** with `GET /api/orders/1`, `/2`, `/3` — no auth and no ownership check.
2. **Place an order with a ₱0.01 `total_amount`** because `POST /api/orders` trusts the request body.
3. **Wipe inventory** by calling `PATCH /api/inventory/{id}/adjust-stock?amount=-999999`.
4. **Alter recipes and stock** because inventory/BOM writes need no auth.
5. **Delete riders/fulfillments** and disrupt operations.
6. **Read weekly revenue** from `/api/reports/weekly`.

---

## 11. Target auth architecture

```mermaid
flowchart TD
    R["Router"] --> G{"Guard"}
    G -->|"public catalog"| PUB["products reads"]
    G -->|"guest order"| GUEST["create + lookup<br/>order code/token"]
    G -->|"staff"| ST["require_staff"]
    G -->|"admin"| AD["require_admin"]
    ST --> SVC["services"]
    AD --> SVC
    GUEST --> SVC
    SVC --> REPO["repositories<br/>service client where needed"]
```

### Implementation order

1. **Finish the kiosk cleanup.** Remove `CustomerRepository` from `app/repository/__init__.py`, replace `deps.py`'s star import with explicit imports, and drop `cust_id` from the SQL schema and admin join. (`customer_service.py`, the customer router import, and the `/auth` registration are already gone.)
2. **Keep auth in one module.** `get_current_user` and `require_admin` in `app/api/auth.py`; import them from there everywhere. Do not resurrect `verify_ownership`.
3. **Add router-level guards:**
   ```python
   router = APIRouter(
       prefix="/inventory",
       tags=["inventory"],
       dependencies=[Depends(require_admin)],
   )
   ```
4. **Keep guest routes explicitly public.** `GET /products`, `POST /orders`, delivery/pickup creation, and order lookup by code.
5. **Derive money server-side.** Remove the client-supplied `total_amount` from the guest request contract (`cust_id` is already gone); compute totals from cart + product prices.
6. **Add `require_staff`** that accepts `admin`, `manager`, `baker` where appropriate, and keep `require_admin` for destructive operations.
7. **Use the service client for staff lookups**, or add an RLS policy allowing authenticated users to read their own staff row.
8. **Enable RLS** and test with the anon key.
9. **Implement logout** and secure cookie handling.

---

## 12. Auth checklist

- [ ] `import app.main` succeeds (customer imports removed).
- [ ] `/auth` either exports a real staff-only router or is removed from `main.py`; no commented customer handler remains.
- [ ] Guest `POST /api/orders` works without any token.
- [ ] Guest `GET /api/orders/{id}` requires an order code/token, not a raw sequential ID.
- [ ] Anon request to `/api/orders` (list) returns 401.
- [ ] Anon request to `/api/inventory` returns 401.
- [ ] Anon request to `/api/reports/weekly` returns 401.
- [ ] Admin JWT can manage all orders.
- [ ] `manager` can access the routes it should.
- [ ] No route calls `verify_ownership` or `get_orders_by_customer`.
- [ ] Service-role key never appears in client bundles or logs.
- [ ] RLS blocks direct anon PostgREST access.
- [ ] `customers` table and all customer policies are gone.

---

**Related docs:** [API.md](API.md) · [DATABASE.md](DATABASE.md#8-security-posture-database) · [CONFIGURATION.md](CONFIGURATION.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md)
