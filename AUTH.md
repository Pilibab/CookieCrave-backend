# Authentication & Authorization

**Supabase Auth issues the identity. FastAPI verifies it. The database should enforce the rest.**

This document covers the current auth implementation, the exact checks performed, and the gaps that make most of the API open.

---

## 1. Trust model

```mermaid
flowchart LR
    U["Browser"] -->|"OAuth / email login"| SA["Supabase Auth"]
    SA -->|"access token (JWT)"| U
    U -->|"Authorization: Bearer<br/>or sb-access-token cookie"| API["FastAPI"]
    API -->|"JWKS"| SA
    API -->|"service role / anon"| PG[("PostgreSQL")]
```

- **Supabase Auth is the identity provider.** The backend never creates passwords or issues tokens.
- **The JWT is the source of identity.** `sub` is the user UUID; `email` is the login email; `app_metadata.provider` is the OAuth provider.
- **The backend maps identity to domain roles:**
  - `staff` table → employee (`admin`, `manager`, `baker`)
  - `customers` table → customer profile
- **Two Supabase clients exist:** anon (RLS-bound) and service role (bypasses RLS). See [CONFIGURATION.md](CONFIGURATION.md).

---

## 2. Token acquisition (frontend)

The frontend uses the Supabase JS client to sign in. The resulting access token is sent to the backend in one of two ways:

| Transport | Header/Cookie | Used by |
|---|---|---|
| Bearer header | `Authorization: Bearer <jwt>` | API calls from callback/auth flows |
| Cookie | `sb-access-token=<jwt>` | Dashboard/browser calls |

The backend reads **both**. The cookie name `sb-access-token` is a custom name; Supabase SSR normally uses `sb-<project-ref>-auth-token` (often chunked). The frontend's manual `document.cookie` write is what makes this work today. See [§8 Cookie & session hygiene](#8-cookie--session-hygiene).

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

- `GET /api/customers`
- `POST/PUT/DELETE /api/products`
- `GET /api/orders/admin/details`
- `POST /api/admin/invite-staff`

That is **6 of 63 routes**. Four more use `get_current_user`, four declare a malformed `verify_ownership`, and 49 are public. Everything not listed above is unguarded today.

---

## 5. `verify_ownership`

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

### Intended use

Protect order read/update/delete/bill so a customer can only touch their own order.

### Current state

- **It is not wired correctly.** `orders.py` uses `dependencies=Depends(verify_ownership)` instead of `dependencies=[Depends(verify_ownership)]`. FastAPI raises `TypeError: 'Depends' object is not iterable` at route registration.
- **Wrong parameter for one route.** `GET /orders/customer/{customer_id}` has no `order_id`; FastAPI would require `order_id` as a query parameter.
- **Admins are blocked.** An admin updating any order fails the `sub == cust_id` check. There is no admin bypass.
- **Depends on `Order.total_amount`.** `get_by_id` validates the full model; the missing DB column can make ownership checks fail before the comparison.

### Correct pattern

```python
# router-level for customer-scoped routes
router = APIRouter(
    prefix="/orders",
    tags=["orders"],
    dependencies=[Depends(get_current_user)],
)

# per-route ownership
@router.get("/{order_id}")
def get_order(
    order_id: int,
    current_user: dict = Depends(get_current_user),
    repo: OrderRepository = Depends(get_order_repository),
):
    order = repo.get_by_id(order_id)
    if not order:
        raise HTTPException(404, "Order not found")
    if str(order.cust_id) != str(current_user["sub"]) and not is_admin(current_user):
        raise HTTPException(403, "Forbidden: Not your order")
    return order
```

For list-by-customer, scope by `sub` instead of accepting an arbitrary `customer_id`:

```python
@router.get("/mine")
def get_my_orders(
    current_user: dict = Depends(get_current_user),
    repo: OrderRepository = Depends(get_order_repository),
):
    return repo.get_orders_by_customer(current_user["sub"])
```

---

## 6. `/auth/me` identity sync

**File:** `app/api/endpoints/auth.py`

```mermaid
sequenceDiagram
    autonumber
    participant FE as Frontend
    participant API as GET /api/auth/me
    participant JWT as get_current_user
    participant SA as supabase_admin
    participant DB as PostgreSQL

    FE->>API: Bearer token / cookie
    API->>JWT: verify
    JWT-->>API: {sub, email, user_metadata, app_metadata}
    API->>API: require sub + email
    API->>SA: select staff_id where staff_id = sub
    SA->>DB: SQL (service role)
    alt staff row exists
        API-->>FE: {user: {role: "admin"}}
    else customer
        API->>SA: select cust_id where cust_id = sub
        alt not registered
            API->>SA: insert customer from metadata
        end
        API-->>FE: {user: {role: "customer"}}
    end
```

### Details

- Uses the **service-role** client, so it bypasses RLS.
- Name parsing uses `nameparser.HumanName` and title-cases each part.
- `cust_middlename` is stored as `""` when absent.
- `cust_cont_no` falls back to `"Not Provided"`.
- Any staff row is reported as `role: "admin"`, regardless of the actual `role` column.
- The staff lookup is by `staff_id = sub`; `require_admin` looks up by **email**. These are different keys and can disagree.

### Errors

| Condition | Response |
|---|---|
| Missing `sub` | `401 Invalid token claims: missing 'sub' (user identifier).` |
| Missing `email` | `401 Invalid token claims: missing account 'email'.` |
| DB failure | `500 Identity synchronization engine failure. Please try again later.` |

### Defect

`from app.api.deps import get_current_user` is wrong; `get_current_user` lives in `app.api.auth`. This is one of the three import errors that prevent startup.

---

## 7. Database RLS

The SQL files do **not** enable Row Level Security. If RLS is off, the anon key can read/write all tables, and the endpoint guards are the only protection. If RLS is on without policies, the anon client (used by `require_admin`) cannot read `staff`, breaking admin checks.

### Recommended policy model

```sql
-- Enable RLS everywhere
alter table customers        enable row level security;
alter table orders           enable row level security;
alter table cart             enable row level security;
alter table gcash_payments   enable row level security;
alter table products         enable row level security;
alter table inventory        enable row level security;
alter table bom              enable row level security;
alter table rider            enable row level security;
alter table fulfillment      enable row level security;
alter table delivery         enable row level security;
alter table pick_up          enable row level security;
alter table staff            enable row level security;

-- Public catalog
create policy "products are public"
    on products for select using (true);

-- Customers can see/update only themselves
create policy "customers read self"
    on customers for select using (auth.uid() = cust_id);
create policy "customers update self"
    on customers for update using (auth.uid() = cust_id);

-- Customers own their orders
create policy "orders read own"
    on orders for select using (auth.uid() = cust_id);
create policy "orders insert own"
    on orders for insert with check (auth.uid() = cust_id);

-- Cart and payments inherit order ownership
create policy "cart read own"
    on cart for select using (
        exists (select 1 from orders o where o.ord_id = cart.ord_id and o.cust_id = auth.uid())
    );
create policy "gcash read own"
    on gcash_payments for select using (
        exists (select 1 from orders o where o.ord_id = gcash_payments.ord_id and o.cust_id = auth.uid())
    );

-- Staff-only tables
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
-- repeat for bom, rider, fulfillment, delivery, pick_up, staff, and full access to orders/customers
```

> The service-role key bypasses RLS. Keep it server-side only. The anon key is safe to expose only if every table has correct policies.

### Policy/testing checklist

- [ ] RLS enabled on all 12 tables.
- [ ] Anon key cannot `select * from customers` or `orders`.
- [ ] A customer JWT can select only its own `orders`, `cart`, `gcash_payments`.
- [ ] A staff JWT can manage catalog/inventory/fulfillment.
- [ ] `require_admin` works with RLS enabled (switch it to the service client or add a staff read policy).

---

## 8. Cookie & session hygiene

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

---

## 9. Authorization gaps

| Resource | Read | Write | Correct? |
|---|---|---|---|
| Products | Public | Admin | ✅ intended |
| Customers | Any JWT (by id), admin (list) | Any JWT (by id), public create | ❌ no ownership on read/update/delete; public create |
| Orders | Public (list/get), broken ownership on some | Public create, broken ownership on update/delete | ❌ |
| Cart | Public | Public | ❌ |
| Inventory | Public | Public | ❌ |
| BOM | Public | Public | ❌ |
| Fulfillment/Delivery/Pickup | Public | Public | ❌ |
| Riders | Public | Public | ❌ |
| Reports | Public | — | ❌ financial data |
| Staff invites | — | Admin (broken import) | ⚠️ |

### Attack scenarios enabled today

1. **Scrape all orders and customers** with `GET /api/orders` / `GET /api/customers` (list needs admin, but order list is open).
2. **Place an order as another customer** with any `cust_id` and a ₱0.01 `total_amount`.
3. **Wipe inventory** by calling `PATCH /api/inventory/{id}/adjust-stock?amount=-999999`.
4. **Change any product price** because product writes only need admin (okay) — but inventory/BOM writes need nothing, so an attacker can alter recipes and stock.
5. **Delete riders/fulfillments** and disrupt operations.
6. **Read weekly revenue** from `/api/reports/weekly`.

---

## 10. Target auth architecture

```mermaid
flowchart TD
    R["Router"] --> G{"Guard"}
    G -->|"public catalog"| PUB["GET /products"]
    G -->|"authenticated"| CU["get_current_user"]
    G -->|"staff"| ST["require_staff"]
    G -->|"admin"| AD["require_admin"]
    CU --> OWN["ownership service<br/>scope by sub"]
    ST --> SVC["services"]
    AD --> SVC
    OWN --> SVC
    SVC --> REPO["repositories<br/>service client where needed"]
```

### Implementation order

1. **Consolidate auth in one module.** Move `get_current_user`, `require_admin`, `verify_ownership` into `app/api/deps.py` (or import from `app.api.auth` everywhere) and fix the three bad imports.
2. **Fix the dependency list syntax** in `orders.py`.
3. **Add router-level guards:**
   ```python
   router = APIRouter(
       prefix="/inventory",
       tags=["inventory"],
       dependencies=[Depends(require_admin)],
   )
   ```
4. **Derive identity server-side** for orders and customers; never trust body `cust_id`.
5. **Add `require_staff`** that accepts `admin`, `manager`, `baker` where appropriate, and keep `require_admin` for destructive operations.
6. **Use the service client for staff lookups**, or add an RLS policy allowing authenticated users to read their own staff row.
7. **Enable RLS** and test with the anon key.
8. **Implement logout** and secure cookie handling.

---

## 11. Auth checklist

- [ ] `import app.main` succeeds.
- [ ] `GET /api/auth/me` returns `role` for a real Supabase user.
- [ ] Customer JWT cannot read another customer's profile.
- [ ] Customer JWT cannot read another customer's orders.
- [ ] Customer JWT cannot update/delete another customer's order.
- [ ] Admin JWT can manage all orders.
- [ ] Anon request to `/api/orders` returns 401.
- [ ] Anon request to `/api/inventory` returns 401.
- [ ] `manager` can access the routes it should.
- [ ] Service-role key never appears in client bundles or logs.
- [ ] RLS blocks direct anon PostgREST access.

---

**Related docs:** [API.md](API.md) · [DATABASE.md](DATABASE.md#8-security-posture-database) · [CONFIGURATION.md](CONFIGURATION.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md)
