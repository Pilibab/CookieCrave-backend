# Configuration & Operations

**Everything needed to install, configure, run, and troubleshoot the backend.**

---

## 1. Runtime requirements

| Requirement | Version | Notes |
|---|---|---|
| Python | 3.11+ | `.venv` in the repo was built with 3.11.3 |
| pip | current | |
| Supabase project | — | URL, anon key, service-role key, DB URIs |
| OS | Windows / macOS / Linux | Scripts use `pathlib`; commands below show PowerShell |

Optional: Docker (not currently used), `psql` for manual SQL, Supabase CLI (recommended for migrations).

---

## 2. Environment loading

`app/config.py` resolves `.env` relative to the **backend root**:

```python
ROOT_DIR = Path(__file__).resolve().parent.parent   # app/ → backend/
ENV_PATH = ROOT_DIR / ".env"

if not ENV_PATH.exists():
    raise FileNotFoundError(f".env file not found at expected path: {ENV_PATH}")
```

Consequences:

- Importing `app.config` (and therefore `app.main`, any script, and any repository) **fails immediately** if `.env` is absent.
- There is no environment-variable-only mode; a `.env` file is mandatory.
- `.env` is gitignored. Never commit it.

---

## 3. Environment variable contract

`AppConfig` requires **all six** variables. There are no defaults.

```python
class AppConfig(BaseSettings):
    SUPABASE_KEY: SecretStr       = Field(alias="SUPABASE_KEY")
    SUPABASE_URL: SecretStr       = Field(alias="SUPABASE_URL")
    DATABASE_URL: SecretStr       = Field(alias="DATABASE_URL")
    SUPABASE_KEY_ADMIN: SecretStr = Field(alias="SUPABASE_KEY_ADMIN")
    DIRECT_URL: SecretStr         = Field(alias="DIRECT_URL")
    SUPABASE_JWT_SECRET: SecretStr= Field(alias="SUPABASE_JWT_SECRET")

    model_config = SettingsConfigDict(
        env_file=ENV_PATH,
        extra="ignore",
        env_ignore_empty=True,
    )
```

| Variable | Required | Consumed by | Purpose |
|---|---|---|---|
| `SUPABASE_URL` | ✅ | `app/db/supabase_client.py` | Project URL |
| `SUPABASE_KEY` | ✅ | anon `supabase` client | Public/anon key |
| `SUPABASE_KEY_ADMIN` | ✅ | `supabase_admin` client | Service-role key |
| `DATABASE_URL` | ✅ | config only | Pooled connection string |
| `DIRECT_URL` | ✅ | `scripts/init_db.py`, `add_sample_data.py` | Direct connection for DDL/seeding |
| `SUPABASE_JWT_SECRET` | ✅ | config only | Legacy JWT secret; **not read anywhere** |

### ⚠️ `.env.example` is stale

The checked-in example uses different names:

| `.env.example` | `config.py` expects | Action |
|---|---|---|
| `SUPABASE_ANON_KEY` | `SUPABASE_KEY` | Rename |
| `SUPABASE_SERVICE_ROLE_KEY` | `SUPABASE_KEY_ADMIN` | Rename |
| `SUPABASE_JWT_SECRET` | `SUPABASE_JWT_SECRET` | ✅ matches |
| `NEXT_PUBLIC_SUPABASE_URL` | `SUPABASE_URL` | Add server-side name |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | `SUPABASE_KEY` | Add server-side name |
| `DATABASE_URL` / `DIRECT_URL` | same | ✅ matches |

A real `.env` in the repo also contains `SUPABASE_ADMIN_KEY`, which nothing reads. Remove it or wire it deliberately.

### Minimal working `.env`

```dotenv
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_KEY=<anon-key>
SUPABASE_KEY_ADMIN=<service-role-key>
SUPABASE_JWT_SECRET=<jwt-secret>
DATABASE_URL=postgresql://postgres.<ref>:<password>@<host>:6543/postgres?pgbouncer=true
DIRECT_URL=postgresql://postgres.<ref>:<password>@<host>:5432/postgres
```

> `DATABASE_URL` and `DIRECT_URL` are not used for runtime queries (PostgREST is), but they are still required to boot. `DIRECT_URL` is used by the init scripts.

---

## 4. Supabase clients

**File:** `app/db/supabase_client.py`

```python
supabase       = create_client(SUPABASE_URL, SUPABASE_KEY)        # anon, RLS-bound
supabase_admin = create_client(SUPABASE_URL, SUPABASE_KEY_ADMIN)  # service role, bypasses RLS
```

| Client | Used by | Security |
|---|---|---|
| `supabase` | All repositories created through `deps.py` and endpoint factories | Subject to RLS |
| `supabase_admin` | Staff invite (`/admin/invite-staff`); intended for guest order creation if it must bypass RLS | **Bypasses RLS**; server-only |

**Rules**

- Never expose `SUPABASE_KEY_ADMIN` to the frontend or logs.
- Prefer the anon client unless an operation genuinely needs elevated privileges.
- `require_admin` currently uses the **anon** client to read `staff`; with RLS enabled it will fail. Either switch it to the admin client or add a staff self-read policy.
- Guests never authenticate, so they never receive a Supabase client of their own; guest writes go through the backend.

---

## 5. CORS

**File:** `app/main.py`

```python
origins = [
    "http://localhost:3000",
    "http://127.0.0.1:3000",
    # TODO: add production domain
]

app.add_middleware(
    CORSMiddleware,
    allow_origins=origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
```

| Setting | Value | Notes |
|---|---|---|
| Allowed origins | localhost:3000 only | Add the deployed frontend URL |
| Credentials | `true` | Required for cookie auth |
| Methods | all | |
| Headers | all | |

If the frontend runs on another port (3001, 5173), requests fail CORS until added. Do **not** use `allow_origins=["*"]` with `allow_credentials=True`; browsers reject it.

---

## 6. Install & run

### Windows PowerShell

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
Copy-Item .env.example .env
# edit .env
python -m compileall -q app
uvicorn app.main:app --reload --port 8000
```

### macOS / Linux

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
# edit .env
python -m compileall -q app
uvicorn app.main:app --reload --port 8000
```

### Verify

| Check | Command | Expected |
|---|---|---|
| Syntax | `python -m compileall -q app` | exit 0 |
| Imports | `python -c "import app.main"` | currently ❌ on the deleted `customer_repo` import; see [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) |
| Server | `uvicorn app.main:app --reload` | `Uvicorn running on http://127.0.0.1:8000` |
| Docs | `GET /docs` | Swagger UI |
| Root | `GET /` | welcome JSON |

---

## 7. Database scripts

### `scripts/init_db.py`

```powershell
python -m scripts.init_db
```

- Reads `DIRECT_URL`.
- Executes `app/db/*.sql` in lexical order.
- Commits once at the end; rolls back on error.
- **Not idempotent.** Use only on a fresh database.
- `03_inventory.sql` drops `unit_type` with `CASCADE`, which is destructive on re-run.

### `scripts/add_sample_data.py`

```powershell
python -m scripts.add_sample_data
```

- Reads `DIRECT_URL`.
- Executes `scripts/sample_data.sql`.
- **Currently broken:** the SQL still targets the removed customer schema — it inserts into the deleted `customers` table and supplies `orders.cust_id` — and it also uses the old `ord_pay_meth` / `ord_f_type` columns plus a nonexistent `invoices` table. Rewrite it for the kiosk schema ([P2-4](KNOWN_ISSUES.md#p2-4--sample-data-targets-an-old-schema)).

### Recommended

Adopt Supabase migrations:

```bash
supabase migration new init_schema
supabase db push
```

or a tool like Alembic/dbmate. Keep `app/db/*.sql` as reference until migrated.

---

## 8. Dependencies

`requirements.txt` is a `pip freeze` dump (~119 packages) including Jupyter, IPython, nbconvert, pyiceberg, pipreqs, matplotlib-inline, etc. None of those are imported by the app.

### Actual direct dependencies

| Package | Used by |
|---|---|
| `fastapi` | app, routing, DI |
| `uvicorn` | server |
| `pydantic` | models |
| `pydantic-settings` | config |
| `email-validator` | `EmailStr` |
| `supabase` | PostgREST client |
| `postgrest` | response types (`APIResponse`, `CountMethod`) |
| `PyJWT` | token decode |
| `cryptography` | ES256 verification |
| `nameparser` | commented-out `/auth/me` name splitting; likely removable |
| `psycopg2` | init/seed scripts |
| `python-dotenv` | `.env` parsing (via pydantic-settings) |
| `typing_extensions` | `TypedDict` compatibility |
| `httpx` | transitive for Supabase; also useful for tests |

### Suggested minimal `requirements.txt`

```text
fastapi==0.135.1
uvicorn[standard]==0.41.0
pydantic[email]==2.12.5
pydantic-settings==2.13.1
supabase==2.28.0
PyJWT==2.11.0
cryptography==46.0.5
nameparser==1.1.3
psycopg2-binary==2.9.12
python-dotenv==1.2.2
typing_extensions==4.15.0
```

> On Windows, prefer `psycopg2-binary` over `psycopg2` to avoid compiler requirements.

### Dev dependencies (proposed)

```text
pytest
pytest-cov
ruff
mypy
```

---

## 9. Ports & URLs

| Service | URL |
|---|---|
| FastAPI | `http://localhost:8000` |
| Swagger | `http://localhost:8000/docs` |
| ReDoc | `http://localhost:8000/redoc` |
| OpenAPI JSON | `http://localhost:8000/openapi.json` |
| Frontend (CORS) | `http://localhost:3000` |
| Supabase API | `https://<ref>.supabase.co` |
| Supabase DB (pooler) | port `6543` |
| Supabase DB (direct) | port `5432` |

---

## 10. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `FileNotFoundError: .env file not found at expected path` | `.env` missing | Copy `.env.example` → `.env` at backend root |
| `ValidationError` for `SUPABASE_KEY` / `SUPABASE_KEY_ADMIN` | Example uses `SUPABASE_ANON_KEY` / `SUPABASE_SERVICE_ROLE_KEY` | Rename to the config names |
| `ModuleNotFoundError: No module named 'app.repository.customer_repo'` | `repository/__init__.py` still imports the deleted customer repository | [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) |
| `ImportError: cannot import name 'router' from 'app.api.endpoints.auth'` | Only if the commented `/auth` import/registration in `main.py` is re-enabled; the module defines no `router` | Restore a minimal staff-only router or keep it disabled |
| `relation "STAFF" does not exist` | Uppercase quoted identifiers | Use lowercase `staff` |
| `new row violates check constraint "chk_current_stock"` | Over-deduction | Add sufficiency check; don't allow negative |
| `permission denied for table …` | RLS enabled without policy | Add policy or use service client |
| `JWTError` / `Invalid token` | Wrong Supabase project or expired token | Check `SUPABASE_URL`, refresh token |
| CORS error | Frontend origin not in `origins` | Add it in `main.py` |
| `psycopg2` install fails on Windows | Needs build tools | Use `psycopg2-binary` |
| `Address already in use` | Port 8000 occupied | `uvicorn ... --port 8001` |

---

## 11. Production checklist

- [ ] Fix the remaining startup blocker (the `CustomerRepository` import); `import app.main` succeeds and no customer import remains.
- [ ] Replace `.env.example` with the real variable names.
- [ ] Add the production frontend origin to CORS.
- [ ] Enable RLS on all 11 tables (no `customers`) and test with the anon key.
- [ ] Confirm guest order creation works without a token and cannot write arbitrary tables directly.
- [ ] Move secrets to the hosting provider's secret manager; never ship `.env`.
- [ ] Add `GET /health` (config + DB ping) and structured logs.
- [ ] Use a process manager (systemd, Render, Fly, Railway, ECS) with multiple workers.
- [ ] Put the API behind HTTPS; secure cookies (`HttpOnly`, `Secure`, `SameSite`).
- [ ] Pin dependencies and run `pip-audit`.
- [ ] Add migrations (Supabase CLI) and a backup/restore procedure.
- [ ] Set up error tracking (Sentry) and uptime monitoring.
- [ ] Document rate limits and add them at the gateway.
- [ ] Version the API (`/api/v1`).

---

## 12. Security notes

- `.env` is gitignored and untracked — good.
- Only staff/admin have accounts; there is no customer credential store to breach.
- The service-role key is loaded into every process that imports `supabase_client`; ensure logs and error responses never serialize config.
- `OrderService` returns raw exception strings to clients; this can reveal table/column names.
- CORS is not an authorization mechanism. Fix endpoint guards.
- `GET /reports/weekly` exposes revenue publicly.
- See [AUTH.md](AUTH.md) for the full security model.

---

**Related docs:** [README.md](README.md) · [ARCHITECTURE.md](ARCHITECTURE.md) · [AUTH.md](AUTH.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md)
