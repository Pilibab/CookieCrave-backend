# Testing

**Current state: zero automated tests.** This document defines the first suite, the fixtures it needs, and the CI that should run it.

> **Kiosk model:** guests order without an account or token. Staff/admin authenticate with Supabase JWTs. There is no `customers` table, no `Customer*` DTO, and no customer fixture. Guest identity is per order (`delivery` / `pick_up` contact details, plus a future order code).

---

## 1. Baseline (verified December 2026)

| Check | Command | Result |
|---|---|---|
| Syntax | `python -m compileall -q app scripts` | ✅ Pass (46 files) |
| Import | `python -c "import app.main"` | ❌ `ModuleNotFoundError: app.repository.customer_repo` (`repository/__init__.py:4`) |
| Boot | `uvicorn app.main:app` | ❌ Blocked by import |
| Tests | `pytest` | ⚠️ No tests, no pytest config |
| CI | `.github/workflows` | ❌ Absent |

The first test must be an import smoke test; it will stay red until [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) is finished. After that import is removed, `app/main.py:7` still imports the deleted customer router. The old report-DTO import error (P0-5) is fixed.

---

## 2. Test strategy

```mermaid
flowchart TD
    A["Unit tests<br/>services + models<br/>fake repositories"] --> B["Repository tests<br/>real test Supabase<br/>transaction rollback"]
    B --> C["API tests<br/>TestClient + auth overrides"]
    C --> D["Contract tests<br/>OpenAPI ↔ DB ↔ frontend"]
    D --> E["Smoke tests<br/>staging deployment"]
```

| Layer | Speed | What it catches |
|---|---|---|
| Unit | ms | Business rules, math, validation |
| Repository | 100s of ms | SQL/column drift, constraints |
| API | 100s of ms | Routing, auth, status codes, serialization |
| Contract | ms | Enum/field drift |
| Smoke | seconds | Deployment/config issues |

Aim for a **test pyramid**: many unit tests, fewer integration tests, a thin smoke layer.

---

## 3. Prerequisites

### 3.1 Make config test-friendly

`app/config.py` raises if `.env` is missing at import. In CI, either:

**Option A (no code change):** create a `.env` file before importing:

```powershell
@"
SUPABASE_URL=https://test.supabase.co
SUPABASE_KEY=test-anon
SUPABASE_KEY_ADMIN=test-service
SUPABASE_JWT_SECRET=test-secret
DATABASE_URL=postgresql://test
DIRECT_URL=postgresql://test
"@ | Set-Content .env
```

**Option B (recommended):** allow environment-only configuration:

```python
if not ENV_PATH.exists() and not os.getenv("SUPABASE_URL"):
    raise FileNotFoundError(...)
```

### 3.2 Install dev dependencies

```powershell
pip install pytest pytest-cov httpx ruff
```

Add `requirements-dev.txt`:

```text
pytest==8.*
pytest-cov==5.*
httpx==0.28.1
ruff==0.*
```

### 3.3 Test database

Use a **separate Supabase project** or a local Postgres with the schema applied. Never point tests at production.

For integration tests, wrap each test in a transaction and roll back, or truncate the affected tables in a fixture.

---

## 4. Test layout

```text
tests/
├── conftest.py                 # env, app, client, staff/admin overrides, fakes
├── test_smoke.py               # import + root + openapi
├── test_auth.py                # JWT, admin/staff guards, guard matrix
├── test_guests.py              # guest order create/lookup/contact rules
├── test_products.py
├── test_orders.py
├── test_cart.py
├── test_inventory.py
├── test_bom.py
├── test_fulfillment.py
├── test_riders.py
├── test_reports.py
├── test_contracts.py           # OpenAPI ↔ DB ↔ models
├── unit/
│   ├── test_order_service.py
│   ├── test_supply_chain_service.py
│   └── test_report_service.py
└── integration/
    ├── test_repositories.py
    └── test_order_transaction.py
```

There is deliberately **no `test_customers.py`**. Customer accounts were removed.

---

## 5. `conftest.py` sketch

```python
import os
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient

# Set env BEFORE importing the app (config validates at import time).
os.environ.setdefault("SUPABASE_URL", "https://test.supabase.co")
os.environ.setdefault("SUPABASE_KEY", "test-anon")
os.environ.setdefault("SUPABASE_KEY_ADMIN", "test-service")
os.environ.setdefault("SUPABASE_JWT_SECRET", "test-secret")
os.environ.setdefault("DATABASE_URL", "postgresql://test")
os.environ.setdefault("DIRECT_URL", "postgresql://test")

from app.main import app                       # noqa: E402
from app.api.auth import get_current_user, require_admin  # noqa: E402

STAFF = {
    "sub": str(uuid4()),
    "email": "baker@example.com",
    "role": "authenticated",
    "app_metadata": {"provider": "email"},
}
ADMIN = {**STAFF, "sub": str(uuid4()), "email": "admin@example.com"}


@pytest.fixture
def client():
    return TestClient(app)


@pytest.fixture
def as_staff():
    app.dependency_overrides[get_current_user] = lambda: STAFF
    yield STAFF
    app.dependency_overrides.clear()


@pytest.fixture
def as_admin():
    app.dependency_overrides[get_current_user] = lambda: ADMIN
    # `require_admin` also looks up the staff row; override it for pure route tests.
    app.dependency_overrides[require_admin] = lambda: ADMIN
    yield ADMIN
    app.dependency_overrides.clear()
```

Guest tests use the plain `client` fixture with **no** override: that is the point.

> Auth overrides test authorization **logic**, not JWT verification. Add one real-token test against Supabase for the full path.

---

## 6. Test matrix

### 6.1 Smoke

| Test | Request | Expected |
|---|---|---|
| App imports | `import app.main` | no exception (after P0-6) |
| Root | `GET /` | 200, welcome message |
| OpenAPI | `GET /openapi.json` | 200, 57 paths (56 after the legacy `/orders/customer/{id}` route is deleted) |
| Docs | `GET /docs` | 200 |
| Health (after adding) | `GET /health` | 200, `{status: "ok"}` |

### 6.2 Auth guard matrix

For **every** route in `app.main.app.routes`:

| Case | Expected |
|---|---|
| No token, guest allowlist (`GET /`, catalog reads, `POST /orders`, delivery/pickup creation) | 200/201 |
| No token, any staff route | 401 |
| Valid staff token (`manager`/`baker`), staff route | 200 |
| Valid staff token, admin-only route | 403 |
| Valid admin token, any resource | 200 |
| Expired token | 401 |
| Malformed token | 401 |
| Missing `email` | 401 |

Allowlist (adjust as routes change):

```python
PUBLIC = {
    ("GET", "/"),
    ("GET", "/api/products"),
    ("GET", "/api/products/{product_id}"),
    ("POST", "/api/orders"),
    ("POST", "/api/delivery"),
    ("POST", "/api/pickup"),
    # order lookup by code, once added:
    # ("GET", "/api/orders/{order_code}"),
}
```

### 6.3 Guest ordering

| Test | Expected |
|---|---|
| `POST /orders` with no token | 201 |
| `POST /orders` with a valid guest contact payload | delivery/pickup row created |
| `POST /orders` with `cust_id` in the body | ignored/rejected (after P0-6) |
| `POST /orders` with `total_amount: 0.01` | server total wins |
| `POST /orders` with an unavailable product | 409 |
| `POST /orders` GCash without reference | 400, no rows |
| `POST /orders` GCash insert failure | 400, **no rows** (transaction) |
| `POST /orders` twice with the same idempotency key | one order |
| `GET /orders/{id}` with a guessed sequential id | 404/403 (after P1-11) |
| `GET /orders/lookup?code=…` with matching contact | 200, only that order |
| `GET /orders/{id}` without the code | 404/403 |

### 6.4 Products

| Test | Expected |
|---|---|
| `GET /products` public | 200 |
| `GET /products?available_only=true` | only makeable products |
| `GET /products?search=choc` | prefix matches |
| `POST /products` as staff | 403 (admin only) |
| `POST /products` as admin | 201 with generated `prod_id` |
| `PUT /products/{id}` partial | 200, untouched fields preserved |
| `DELETE /products/{id}` with cart/BOM refs | 409 |

### 6.5 Orders (staff/admin)

| Test | Expected |
|---|---|
| `GET /orders` no token | 401 |
| `GET /orders` as staff | 403 (admin only) |
| `GET /orders` as admin | 200 |
| `GET /orders/admin/details` as admin | 200, guest contact block (no `customer` block) |
| `PUT /orders/{id}` as staff | 403 |
| `PUT /orders/{id}` as admin | 200 |
| `GET /orders/{id}/bill` as admin | correct line math |
| `PATCH /orders/{id}/status` invalid transition | 409 |
| `DELETE /orders/{id}` with cart | cascades or 409 (documented) |

### 6.6 Cart

| Test | Expected |
|---|---|
| `POST /cart` as staff | 201 |
| `POST /cart` quantity 0/negative | 422 |
| Duplicate `(ord_id, prod_id)` | upsert or 409 |
| `POST /cart/order/{id}/bulk` | all rows created in one call |
| `DELETE /cart/order/{id}/product/{id}` | 200, row gone |
| Delete missing line | 404 |
| `POST /cart` with no token | 401 |

### 6.7 Inventory

| Test | Expected |
|---|---|
| `POST /inventory` as staff | 201 |
| `PATCH /inventory/{id}/adjust-stock?amount=5` | stock +5 |
| `PATCH ...?amount=-999` | 409, stock unchanged |
| `POST /inventory/deduct-by-order/{id}` | deducts BOM × quantity |
| Same call twice | deducts once (idempotent) |
| Concurrent deductions | no lost update |
| No token | 401 |

### 6.8 BOM

| Test | Expected |
|---|---|
| `POST /bom` with ingredients | 201, rows |
| Empty ingredients | 400 |
| `GET /bom/product/{id}` | recipe |
| Duplicate `(prod_id, inv_id)` | 409 |
| No token | 401 |

### 6.9 Fulfillment / delivery / pickup

| Test | Expected |
|---|---|
| Create fulfillment `Delivery` as staff | 201 |
| Create fulfillment `deliver` | 422 |
| Create delivery with `fulfillment_id` | 201 |
| Delivery type mismatch | 400 |
| Create pickup | 201 |
| Guest delivery with contact name/number | 201, persisted |
| `GET /delivery/rider/{id}` as staff | assigned deliveries |
| Delete fulfillment with order | 409 |

### 6.10 Riders

| Test | Expected |
|---|---|
| Create rider with numeric id as staff | 201 |
| Create rider with non-numeric id | 422 |
| `PUT` partial update | 200 |
| `PATCH /riders/{id}/location` | 200, persisted (or 404 if removed) |
| No token | 401 |

### 6.11 Reports

| Test | Expected |
|---|---|
| Default week | Monday–Sunday |
| `week_start=2026-12-01` | exact week |
| Order Sunday 18:00 | included |
| Revenue only `Completed` | correct sum |
| Staff token | 403 |
| No token | 401 |
| Invalid date | 422 |

### 6.12 Contract tests

| Test | Method |
|---|---|
| OpenAPI order status enum == DB enum | parse `information_schema`/`pg_enum` vs `Order.model_json_schema()` |
| Every model field exists in its table | compare `model_fields` to `information_schema.columns` |
| No `cust_id` remains in order schemas or SQL | scan `app/` + `app/db/` |
| Every route has an auth dependency or is allowlisted | iterate `app.routes` and inspect `dependant.dependencies` |
| Frontend types match API | generate an OpenAPI client or compare shared fixtures |

These tests would have caught P0-3, P0-5, P0-6, P2-1, and P1-1 automatically.

---

## 7. Unit test examples

### `OrderService.get_final_bill`

```python
from app.service.order_service import OrderService
from app.dto.order import Order
from app.dto.products import Product
from app.dto.cart import Cart

class FakeOrderRepo:
    def get_by_id(self, order_id):
        return Order(
            ord_id=1,
            cust_id="00000000-0000-0000-0000-000000000001",  # remove with P0-6
            total_amount=0, payment_method="Cash", order_status="Pending",
            ord_time="2026-12-03T10:00:00",
        )

class FakeCartRepo:
    def get_items_by_order(self, order_id):
        return [Cart(ord_id=1, prod_id=101, cart_quan=2)]

class FakeProdRepo:
    def get_by_id(self, prod_id):
        return Product(
            prod_id=101, prod_name="Choco Chip",
            prod_desc="Soft cookie", prod_price=45.0,
            prod_available=True, prod_sl="2026-12-31",
        )

def test_bill_math():
    service = OrderService(FakeOrderRepo(), FakeProdRepo(), FakeCartRepo(), None, None)
    bill = service.get_final_bill(1)
    assert bill.total == 90.0
    assert bill.items[0].subtotal == 90.0
```

> `cust_id` is required by the current `Order` model; drop it from this fixture once P0-6 removes the field.

### `SupplyChainService.update_availability`

```python
def test_short_when_ingredient_below_requirement():
    service = SupplyChainService(FakeBomRepo([...]), FakeInventoryRepo({...}), None)
    assert service.update_availability(101) is True
```

### Money property test

```python
from decimal import Decimal
from hypothesis import given, strategies as st

@given(st.lists(st.decimals(min_value="0.01", max_value="9999.99"), min_size=1, max_size=50))
def test_total_is_exact(prices):
    assert sum(prices, Decimal("0.00")) == sum(prices, Decimal("0.00"))
```

> Add `hypothesis` only if you want property-based tests; not required for the first suite.

---

## 8. CI workflow

**File:** `.github/workflows/backend.yml`

```yaml
name: backend

on:
  push:
    branches: [main]
  pull_request:

jobs:
  test:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: CookieCrave-backend

    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-python@v5
        with:
          python-version: "3.11"
          cache: pip

      - name: Install
        run: |
          python -m pip install --upgrade pip
          pip install -r requirements.txt
          pip install pytest pytest-cov httpx

      - name: Compile
        run: python -m compileall -q app scripts

      - name: Import smoke
        env:
          SUPABASE_URL: https://test.supabase.co
          SUPABASE_KEY: test-anon
          SUPABASE_KEY_ADMIN: test-service
          SUPABASE_JWT_SECRET: test-secret
          DATABASE_URL: postgresql://test
          DIRECT_URL: postgresql://test
        run: python -c "import app.main; print('app imports')"

      - name: Tests
        run: pytest -q --cov=app --cov-report=term-missing
```

> The import step is expected to fail until P0-6 lands. That red check is the point: it prevents another stale customer import from shipping.

> If `app/config.py` still requires a `.env` file, add a step that writes one before the import test. Prefer fixing config to accept env-only (see §3.1).

For integration tests that need a real Supabase project, add a separate job with repository secrets and `pytest -m integration`.

---

## 9. Manual smoke checklist

Until automation exists, run this after every change:

```powershell
# 1. Boot
uvicorn app.main:app --reload --port 8000

# 2. Guest (no token)
curl http://localhost:8000/
curl http://localhost:8000/api/products
# POST a guest order once the kiosk cleanup lands:
# curl -X POST http://localhost:8000/api/orders -H "Content-Type: application/json" -d '{...}'

# 3. Staff auth
#    (obtain a staff token from Supabase; /auth/me is currently absent)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8000/api/orders/admin/details

# 4. Guard checks (expect 401)
curl http://localhost:8000/api/orders
curl http://localhost:8000/api/inventory
curl http://localhost:8000/api/reports/weekly

# 5. CRUD
curl -X POST http://localhost:8000/api/products -H "Authorization: Bearer $ADMIN" ...
curl http://localhost:8000/api/orders/1
curl http://localhost:8000/api/orders/1/bill

# 6. Failure paths
curl -X POST http://localhost:8000/api/orders -d '{...missing reference...}'
```

Checklist:

- [ ] `/docs` loads and all routes are listed.
- [ ] Public catalog and guest order creation work without a token.
- [ ] Every staff/admin route returns 401 without a token.
- [ ] No customer endpoint or `cust_id` requirement exists.
- [ ] Create guest order → read order → bill → deduct stock → report.
- [ ] GCash failure leaves no orphan rows.
- [ ] No secrets in logs or error responses.

---

## 10. First 10 tests (in order)

1. `test_app_imports` — `import app.main`.
2. `test_root` — `GET /` returns 200.
3. `test_openapi` — `/openapi.json` includes 57 paths (56 after the legacy route is removed).
4. `test_guard_matrix` — every non-guest route returns 401 without a token.
5. `test_guest_order_create` — `POST /api/orders` works with no token.
6. `test_guest_order_has_no_cust_id` — request/schema and SQL have no `cust_id`.
7. `test_admin_route_requires_admin` — staff token gets 403, admin gets 200.
8. `test_order_total_is_server_side` — client total ignored.
9. `test_order_creation_rolls_back` — failed GCash leaves no rows.
10. `test_inventory_deduction_idempotent` — second call is a no-op.

These ten cover the most expensive defects in [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

---

## 11. Coverage goals

| Area | Target |
|---|---|
| Route guard matrix | 100% of routes |
| Services | ≥ 80% line coverage |
| Repositories | ≥ 70% (integration) |
| Models | 100% field/constraint tests for money and enums |
| Overall | ≥ 70% initially, ≥ 85% before launch |

Coverage is a floor, not a goal. The guard matrix and contract tests matter more than a high percentage.

---

## 12. What *not* to test

- Supabase SDK internals.
- Pydantic's own validation behavior (test your constraints, not the library).
- Exact error message strings unless clients depend on them.
- Third-party GCash integration until it exists.
- Removed customer endpoints or customer profile provisioning.

---

**Related docs:** [FIX_PLAN.md](FIX_PLAN.md) · [API.md](API.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [CONFIGURATION.md](CONFIGURATION.md)
