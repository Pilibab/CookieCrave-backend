# Testing

**Current state: zero automated tests.** This document defines the first suite, the fixtures it needs, and the CI that should run it.

---

## 1. Baseline (verified December 2026)

| Check | Command | Result |
|---|---|---|
| Syntax | `python -m compileall -q app scripts` | ✅ Pass |
| Import | `python -c "import app.main"` | ❌ `ImportError: require_admin` |
| Boot | `uvicorn app.main:app` | ❌ Blocked by import |
| Tests | `pytest` | ⚠️ No tests, no pytest config |
| CI | `.github/workflows` | ❌ Absent |

The first test must be an import smoke test; it will stay red until [P0-1](FIX_PLAN.md#p0-1--fix-auth-imports) and [P0-2](FIX_PLAN.md#p0-2--fix-dependency-list-syntax) are fixed.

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
├── conftest.py                 # env, app, client, auth overrides, fakes
├── test_smoke.py               # import + root + openapi
├── test_auth.py                # JWT, admin, ownership, guard matrix
├── test_customers.py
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
from app.api.auth import get_current_user      # noqa: E402

CUSTOMER_A = {
    "sub": str(uuid4()),
    "email": "alice@example.com",
    "role": "authenticated",
    "user_metadata": {"full_name": "Alice Guo"},
    "app_metadata": {"provider": "google"},
}
CUSTOMER_B = {**CUSTOMER_A, "sub": str(uuid4()), "email": "bob@example.com"}
ADMIN = {**CUSTOMER_A, "sub": str(uuid4()), "email": "admin@example.com"}


@pytest.fixture
def client():
    return TestClient(app)


@pytest.fixture
def as_customer_a():
    app.dependency_overrides[get_current_user] = lambda: CUSTOMER_A
    yield CUSTOMER_A
    app.dependency_overrides.clear()


@pytest.fixture
def as_customer_b():
    app.dependency_overrides[get_current_user] = lambda: CUSTOMER_B
    yield CUSTOMER_B
    app.dependency_overrides.clear()


@pytest.fixture
def as_admin():
    app.dependency_overrides[get_current_user] = lambda: ADMIN
    yield ADMIN
    app.dependency_overrides.clear()
```

> Auth overrides test authorization **logic**, not JWT verification. Add one real-token test against Supabase for the full path.

---

## 6. Test matrix

### 6.1 Smoke

| Test | Request | Expected |
|---|---|---|
| App imports | `import app.main` | no exception |
| Root | `GET /` | 200, welcome message |
| OpenAPI | `GET /openapi.json` | 200, 63 paths |
| Docs | `GET /docs` | 200 |
| Health (after adding) | `GET /health` | 200, `{status: "ok"}` |

### 6.2 Auth guard matrix

For **every** route in `app.main.app.routes`:

| Case | Expected |
|---|---|
| No token, public allowlist (`GET /`, `GET /products*`) | 200 |
| No token, any other route | 401 |
| Valid customer token, own resource | 200 |
| Valid customer token, another customer's resource | 403 |
| Valid admin token, any resource | 200 |
| Expired token | 401 |
| Malformed token | 401 |
| Missing `sub` | 401 |

Allowlist (adjust as routes change):

```python
PUBLIC = {("GET", "/"), ("GET", "/api/products"), ("GET", "/api/products/{product_id}")}
```

### 6.3 Customers

| Test | Expected |
|---|---|
| `POST /customers` as admin with valid body | 201 |
| Duplicate email | 400/409 |
| Duplicate phone | 400/409 |
| `GET /customers` as customer | 403 |
| `GET /customers/{id}` as owner | 200 |
| `GET /customers/{id}` as another customer | 403 |
| `PUT /customers/{id}` as another customer | 403 |
| `DELETE /customers/{id}` as admin | 200 |

### 6.4 Products

| Test | Expected |
|---|---|
| `GET /products` public | 200 |
| `GET /products?available_only=true` | only makeable products |
| `GET /products?search=choc` | prefix matches |
| `POST /products` as customer | 403 |
| `POST /products` as admin | 201 with generated `prod_id` |
| `PUT /products/{id}` partial | 200, untouched fields preserved |
| `DELETE /products/{id}` with cart/BOM refs | 409 |

### 6.5 Orders

| Test | Expected |
|---|---|
| `POST /orders` no auth | 401 |
| `POST /orders` with `cust_id` of another user | ignored/403 |
| `POST /orders` with `total_amount: 0.01` | server total wins |
| `POST /orders` with unavailable product | 409 |
| `POST /orders` GCash without reference | 400, no rows |
| `POST /orders` GCash insert failure | 400, **no rows** (transaction) |
| `POST /orders` duplicate idempotency key | one order |
| `GET /orders` as customer | only own orders |
| `GET /orders/{id}` as owner | 200 |
| `GET /orders/{id}` as another customer | 403 |
| `GET /orders/{id}/bill` | correct line math |
| `PATCH /orders/{id}/status` invalid transition | 409 |
| `DELETE /orders/{id}` with cart | cascades or 409 (documented) |

### 6.6 Cart

| Test | Expected |
|---|---|
| `POST /cart` valid | 201 |
| `POST /cart` quantity 0/negative | 422 |
| Duplicate `(ord_id, prod_id)` | upsert or 409 |
| `POST /cart/order/{id}/bulk` | all rows created in one call |
| `DELETE /cart/order/{id}/product/{id}` | 200, row gone |
| Delete missing line | 404 |

### 6.7 Inventory

| Test | Expected |
|---|---|
| `POST /inventory` as staff | 201 |
| `PATCH /inventory/{id}/adjust-stock?amount=5` | stock +5 |
| `PATCH ...?amount=-999` | 409, stock unchanged |
| `POST /inventory/deduct-by-order/{id}` | deducts BOM × quantity |
| Same call twice | deducts once (idempotent) |
| Concurrent deductions | no lost update |

### 6.8 BOM

| Test | Expected |
|---|---|
| `POST /bom` with ingredients | 201, rows |
| Empty ingredients | 400 |
| `GET /bom/product/{id}` | recipe |
| Duplicate `(prod_id, inv_id)` | 409 |

### 6.9 Fulfillment / delivery / pickup

| Test | Expected |
|---|---|
| Create fulfillment `Delivery` | 201 |
| Create fulfillment `deliver` | 422 |
| Create delivery with `fulfillment_id` | 201 |
| Delivery type mismatch | 400 |
| Create pickup | 201 |
| `GET /delivery/rider/{id}` | assigned deliveries |
| Delete fulfillment with order | 409 |

### 6.10 Riders

| Test | Expected |
|---|---|
| Create rider with numeric id | 201 |
| Create rider with non-numeric id | 422 |
| `PUT` partial update | 200 |
| `PATCH /riders/{id}/location` | 200, persisted (or 404 if removed) |

### 6.11 Reports

| Test | Expected |
|---|---|
| Default week | Monday–Sunday |
| `week_start=2026-12-01` | exact week |
| Order Sunday 18:00 | included |
| Revenue only `Completed` | correct sum |
| Customer token | 403 |
| Invalid date | 422 |

### 6.12 Contract tests

| Test | Method |
|---|---|
| OpenAPI order status enum == DB enum | parse `information_schema`/`pg_enum` vs `Order.model_json_schema()` |
| Every model field exists in its table | compare `model_fields` to `information_schema.columns` |
| Every route has an auth dependency or is allowlisted | iterate `app.routes` and inspect `dependant.dependencies` |
| Frontend types match API | generate an OpenAPI client or compare shared fixtures |

These tests would have caught P0-3, P2-1, and P1-1 automatically.

---

## 7. Unit test examples

### `OrderService.get_final_bill`

```python
from decimal import Decimal
from app.service.order_service import OrderService
from app.model.order import Order
from app.model.products import Product
from app.model.cart import Cart

class FakeOrderRepo:
    def get_by_id(self, order_id):
        return Order(
            ord_id=1, cust_id="00000000-0000-0000-0000-000000000001",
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

> If `app/config.py` still requires a `.env` file, add a step that writes one before the import test. Prefer fixing config to accept env-only (see §3.1).

For integration tests that need a real Supabase project, add a separate job with repository secrets and `pytest -m integration`.

---

## 9. Manual smoke checklist

Until automation exists, run this after every change:

```powershell
# 1. Boot
uvicorn app.main:app --reload --port 8000

# 2. Public
curl http://localhost:8000/
curl http://localhost:8000/api/products

# 3. Auth
#    (obtain a token from the frontend or Supabase dashboard)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8000/api/auth/me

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
- [ ] Public catalog works without a token.
- [ ] Everything else returns 401 without a token.
- [ ] `/auth/me` returns the correct role.
- [ ] Create order → read order → bill → deduct stock → report.
- [ ] GCash failure leaves no orphan rows.
- [ ] No secrets in logs or error responses.

---

## 10. First 10 tests (in order)

1. `test_app_imports` — `import app.main`.
2. `test_root` — `GET /` returns 200.
3. `test_openapi` — `/openapi.json` includes all 63 routes.
4. `test_guard_matrix` — every non-public route returns 401 without a token.
5. `test_auth_me_customer` — returns `role: "customer"`.
6. `test_auth_me_admin` — returns `role: "admin"`.
7. `test_order_total_is_server_side` — client total ignored.
8. `test_order_creation_rolls_back` — failed GCash leaves no rows.
9. `test_inventory_deduction_idempotent` — second call is a no-op.
10. `test_contract_order_status_enum` — OpenAPI == DB enum.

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

---

**Related docs:** [FIX_PLAN.md](FIX_PLAN.md) · [API.md](API.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [CONFIGURATION.md](CONFIGURATION.md)
