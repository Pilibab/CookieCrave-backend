# Database

**PostgreSQL (Supabase) · 11 tables · 3 enums · SQL-first schema**

The authoritative DDL lives in [`app/db/`](app/db). The customer table was removed with the kiosk pivot; the DDL now starts at `01_staff.sql`. This document explains the schema, relationships, constraints, and — importantly — where the database disagrees with the Python code.

> The database is **not** managed by an ORM or migration tool. `scripts/init_db.py` executes the numbered `.sql` files in lexical order. Treat the SQL as the source of truth, then fix the models to match it (or migrate both together).

---

## 1. Entity-relationship diagram

```mermaid
erDiagram
    STAFF {
        uuid staff_id PK
        varchar staff_name
        varchar staff_email UK
        varchar role
    }

    PRODUCTS {
        int prod_id PK
        varchar prod_name
        varchar prod_desc
        numeric prod_price
        boolean prod_available
        date prod_sl
        varchar prod_image_url
    }

    INVENTORY {
        serial inv_id PK
        varchar inv_ing_name
        numeric inv_stock
        unit_type inv_uom
        numeric inv_rt
    }

    BOM {
        serial bom_id PK
        int prod_id FK
        int inv_id FK
        numeric bom_quan_req
    }

    RIDER {
        int rider_id PK
        varchar rider_name
        varchar rider_contact_num
    }

    FULFILLMENT {
        serial fulfillment_id PK
        varchar fulfillment_type
    }

    DELIVERY {
        int fulfillment_id PK,FK
        int rider_id FK
        varchar address
        varchar contact_name
        varchar contact_number
        varchar note
        varchar floor_unit_num
    }

    PICK_UP {
        int fulfillment_id PK,FK
        timestamp preferred_time
        varchar pick_up_location
    }

    ORDERS {
        serial ord_id PK
        uuid cust_id "legacy, pending removal"
        int fulfillment_id FK
        timestamp ord_time
        timestamp ord_fulfillment_time
        numeric total_amount
        payment_method_enum payment_method
        order_status_enum order_status
    }

    CART {
        int ord_id FK
        int prod_id FK
        int cart_quan
    }

    GCASH_PAYMENTS {
        int ord_id PK,FK
        varchar reference_no
        numeric amount
        timestamptz paid_at
    }

    FULFILLMENT ||--o{ ORDERS : fulfills
    FULFILLMENT ||--o| DELIVERY : "delivery details"
    FULFILLMENT ||--o| PICK_UP : "pickup details"
    RIDER ||--o{ DELIVERY : delivers
    ORDERS ||--o{ CART : contains
    PRODUCTS ||--o{ CART : "ordered as"
    PRODUCTS ||--o{ BOM : "recipe"
    INVENTORY ||--o{ BOM : "ingredient"
    ORDERS ||--o| GCASH_PAYMENTS : "paid via"
```

> `customers` has been deleted. `orders.cust_id` survives as a **legacy column and foreign key** pointing at the missing table; the ERD shows it only to document the debt. It must be dropped (or redefined) as part of [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).
>
> `cart` has **no primary key**. Its logical key is `(ord_id, prod_id)`, but the database does not enforce it. Duplicate lines are possible.
>
> `staff` is standalone and not linked to any customer identity; it mirrors Supabase Auth users.

---

## 2. Enums

| Enum | Values | Defined in | Used by |
|---|---|---|---|
| `unit_type` | `pcs`, `ml`, `g`, `kg` | `03_inventory.sql` | `inventory.inv_uom` |
| `payment_method_enum` | `Cash`, `GCash` | `07_orders.sql` | `orders.payment_method` |
| `order_status_enum` | `Pending`, `Preparing`, `Out for Delivery`, `Completed`, `Cancelled` | `07_orders.sql` | `orders.order_status` |
| *(Python only)* `UnitType` | same as `unit_type` | `app/dto/inventory.py` | Pydantic validation |
| *(Python only)* `OrderStatus` | same 5 values | `app/dto/enums.py` | Order DTOs, report aggregation |
| *(Python only, dead)* `order_status_transitions` | adds `Confirmed`, `Baking`, `For Pickup` (7 total) | `app/dto/enums.py` | **Unused** |

`OrderStatus` now matches the database's five values exactly and carries the linear transition helpers (`next`, `cancel`, `transition`). The separate `order_status_transitions` `Literal` still lists the three obsolete statuses, but nothing imports it.

---

## 3. Table reference

### 3.1 `staff`

```sql
create table staff (
    staff_id uuid primary key,
    staff_name varchar(64) not null,
    staff_email varchar(255) unique not null,
    role varchar(20) default 'admin' not null,
    constraint chk_staff_role check (role in ('admin', 'manager', 'baker'))
);
```

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| `staff_id` | `uuid` | no | — | Must match the Supabase Auth user id |
| `staff_name` | `varchar(64)` | no | — | |
| `staff_email` | `varchar(255)` | no | — | Unique; matched against JWT `email` |
| `role` | `varchar(20)` | no | `'admin'` | `admin` / `manager` / `baker` |

**Notes**
- `staff_id` has **no default**; inserts must supply the Auth user UUID. `StaffCreate` does not include it, so `BaseRepository.create` cannot insert a staff row from that model.
- Defaulting `role` to `admin` is risky. Prefer `baker` or require the column.
- `require_admin` only accepts `role == "admin"`, even though `manager` and `baker` exist. The invite endpoint assigns `manager`, so invited staff cannot use admin routes.

---

### 3.2 `customers` — removed (kiosk pivot)

`app/db/01_customers.sql` was **deleted**. The table no longer exists in the schema.

The old definition was:

```sql
create table customers (
    cust_id uuid primary key,
    cust_firstname varchar(50) not null,
    cust_lastname varchar(50) not null,
    cust_middlename varchar(50),
    cust_email varchar(255) unique not null,
    cust_social_provider varchar(50),
    cust_cont_no varchar(20),
    cust_cd timestamp default current_timestamp
);
```

Replacement model:

| Old customer concept | Kiosk replacement |
|---|---|
| `cust_id` (Auth `sub`) | No persistent guest id |
| `cust_firstname` / `cust_lastname` | `delivery.contact_name` or pickup contact |
| `cust_email` | Not collected |
| `cust_cont_no` | `delivery.contact_number` |
| Customer address | `delivery.address` / `delivery.floor_unit_num` |
| Customer sign-in | None; guest orders anonymously |
| Customer order history | Lookup by order code (not implemented yet) |

**Dangling reference:** `orders.cust_id` and its `fk_customer_id` constraint still point at this missing table. On a fresh database, `07_orders.sql` fails because `customers` does not exist; on an existing database, order inserts fail for the same reason. See [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete).

---

### 3.3 `products`

```sql
create table products (
    prod_id int primary key,
    prod_name varchar(64) not null,
    prod_desc varchar(255) not null,
    prod_price decimal(7,2) not null,
    prod_available boolean default true,
    prod_sl date not null,
    prod_image_url varchar(512) default 'https://…/default_no_img.png',
    constraint chk_prod_price check (prod_price >= 0)
);
```

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| `prod_id` | `int` | no | **none** | No `serial`/`identity`; inserts must supply an id |
| `prod_name` | `varchar(64)` | no | — | Pydantic requires 5–64 chars |
| `prod_desc` | `varchar(255)` | no | — | Pydantic requires 5–255 chars |
| `prod_price` | `numeric(7,2)` | no | — | Max `99999.99`; Pydantic `float` |
| `prod_available` | `boolean` | yes | `true` | Recomputed in the products endpoint from BOM stock |
| `prod_sl` | `date` | no | — | Shelf life |
| `prod_image_url` | `varchar(512)` | yes | Supabase storage URL | |

**Notes**
- `ProductCreate` omits `prod_id`, so `POST /api/products` will fail with a not-null violation on a stock schema. Either add `GENERATED ... AS IDENTITY`/`serial` or require `prod_id` in the create model.
- `prod_available` is **not persisted** by the endpoint's live availability check; the response is mutated in memory only.

---

### 3.4 `inventory`

```sql
create type unit_type as enum ('pcs', 'ml', 'g', 'kg');

create table inventory (
    inv_id serial primary key,
    inv_ing_name varchar(64) not null,
    inv_stock decimal(10,3) not null default 0.0,
    inv_uom unit_type not null,
    inv_rt decimal(10,2) not null default 0,
    constraint chk_current_stock check (inv_stock >= 0),
    constraint chk_reorder_trigger check (inv_rt >= 0)
);
```

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| `inv_id` | `serial` | no | auto | |
| `inv_ing_name` | `varchar(64)` | no | — | Ingredient name |
| `inv_stock` | `numeric(10,3)` | no | `0` | Must be ≥ 0 |
| `inv_uom` | `unit_type` | no | — | `pcs` / `ml` / `g` / `kg` |
| `inv_rt` | `numeric(10,2)` | no | `0` | Reorder threshold |

**Notes**
- The `CHECK (inv_stock >= 0)` is the last line of defense. `InventoryRepository.adjust_stock` does not pre-check, so an over-deduction fails at the database rather than returning a friendly 409.
- `03_inventory.sql` begins with `drop type if exists unit_type cascade;`. Re-running the init script can drop the `inv_uom` column/table dependencies and then fail on `create table inventory`.

---

### 3.5 `bom` (Bill of Materials)

```sql
create table bom (
    bom_id serial primary key,
    prod_id int not null,
    inv_id int not null,
    bom_quan_req decimal(12,3) not null,
    constraint fk_product foreign key (prod_id) references products(prod_id),
    constraint fk_component foreign key (inv_id) references inventory(inv_id),
    constraint chk_quantity_required check (bom_quan_req > 0)
);
```

| Column | Type | Null | Notes |
|---|---|---|---|
| `bom_id` | `serial` | no | |
| `prod_id` | `int` | no | FK → `products` |
| `inv_id` | `int` | no | FK → `inventory` |
| `bom_quan_req` | `numeric(12,3)` | no | Quantity of ingredient per **one** product unit |

**Notes**
- No unique constraint on `(prod_id, inv_id)`; duplicate ingredients per product are allowed.
- No index on `inv_id`; reverse lookups ("products using ingredient") scan.
- Quantities are per single product unit. Order deduction multiplies by `cart_quan` — see [SERVICES.md](SERVICES.md#2-supplychainservice).

---

### 3.6 `rider`

```sql
create table rider (
    rider_id int primary key,
    rider_name varchar(100) not null,
    rider_contact_num varchar(20) not null
);
```

| Column | Type | Null | Notes |
|---|---|---|---|
| `rider_id` | `int` | no | Supplied by the third-party delivery provider |
| `rider_name` | `varchar(100)` | no | |
| `rider_contact_num` | `varchar(20)` | no | |

**Notes**
- `app/dto/rider.py` types `rider_id` as `str`, while the DB and endpoints use `int`. Pydantic may coerce, but OpenAPI and clients disagree.
- The `PATCH /riders/{id}/location` route calls `RiderRepository.update_location`, which is commented out, and there is no `current_location` column.

---

### 3.7 `fulfillment`

```sql
create table fulfillment (
    fulfillment_id serial primary key,
    fulfillment_type varchar(50) not null,
    constraint chk_fulfillment_type check (fulfillment_type in ('Delivery', 'Pick_Up'))
);
```

| Column | Type | Null | Notes |
|---|---|---|---|
| `fulfillment_id` | `serial` | no | Referenced by `orders` |
| `fulfillment_type` | `varchar(50)` | no | `Delivery` or `Pick_Up` |

**Notes**
- This is a discriminator table. The subtype rows live in `delivery` / `pick_up`.
- `OrderService.create_order` creates **only** the root `fulfillment` row. It does not create `delivery` or `pick_up` details. A complete order flow must add those separately (currently no endpoint composes them).

---

### 3.8 `delivery`

```sql
create table delivery (
    fulfillment_id int not null,
    rider_id int not null,
    address varchar(255) not null,
    contact_name varchar(100),
    contact_number varchar(20),
    note varchar(500),
    floor_unit_num varchar(50),
    constraint delivery_pk primary key (fulfillment_id),
    constraint delivery_fulfillment_fk foreign key (fulfillment_id) references fulfillment(fulfillment_id),
    constraint delivery_rider_fk foreign key (rider_id) references rider(rider_id)
);
```

| Column | Type | Null | Notes |
|---|---|---|---|
| `fulfillment_id` | `int` | no | PK **and** FK → `fulfillment` |
| `rider_id` | `int` | no | FK → `rider` |
| `address` | `varchar(255)` | no | |
| `contact_name` | `varchar(100)` | yes | |
| `contact_number` | `varchar(20)` | yes | |
| `note` | `varchar(500)` | yes | |
| `floor_unit_num` | `varchar(50)` | yes | |

**Notes**
- A delivery cannot exist without a rider. There is no "unassigned" state.
- No index on `rider_id` beyond the FK (Postgres does not auto-index FKs).

---

### 3.9 `pick_up`

```sql
create table pick_up (
    fulfillment_id int not null,
    preferred_time timestamp,
    pick_up_location varchar(255),
    constraint pickup_pk primary key (fulfillment_id),
    constraint pickup_fulfillment_fk foreign key (fulfillment_id) references fulfillment(fulfillment_id)
);
```

| Column | Type | Null | Notes |
|---|---|---|---|
| `fulfillment_id` | `int` | no | PK **and** FK |
| `preferred_time` | `timestamp` | yes | No timezone |
| `pick_up_location` | `varchar(255)` | yes | |

---

### 3.10 `orders`

```sql
create type payment_method_enum as enum ('Cash', 'GCash');
create type order_status_enum as enum (
    'Pending', 'Preparing', 'Out for Delivery', 'Completed', 'Cancelled'
);

create table orders (
    ord_id serial primary key,
    cust_id uuid not null,              -- legacy, pending removal
    fulfillment_id int not null,
    ord_time timestamp default current_timestamp,
    ord_fulfillment_time timestamp,
    total_amount decimal(10,2) not null check (total_amount >= 0),
    payment_method payment_method_enum not null default 'Cash',
    order_status order_status_enum not null default 'Pending',
    constraint fk_customer_id foreign key (cust_id) references customers(cust_id),
    constraint fk_fulfillment_id foreign key (fulfillment_id) references fulfillment(fulfillment_id)
);
```

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| `ord_id` | `serial` | no | auto | |
| `cust_id` | `uuid` | no | — | **Legacy:** FK → deleted `customers` table |
| `fulfillment_id` | `int` | no | — | FK → `fulfillment` |
| `ord_time` | `timestamp` | yes | `now()` | |
| `ord_fulfillment_time` | `timestamp` | yes | — | Unused in code |
| `total_amount` | `numeric(10,2)` | no | — | Present; `CHECK >= 0` |
| `payment_method` | `payment_method_enum` | no | `Cash` | |
| `order_status` | `order_status_enum` | no | `Pending` | |

**Kiosk debt:** `cust_id` is `NOT NULL` and references the deleted `customers` table. On a fresh database, `07_orders.sql` cannot even create this table; on an existing database, `POST /orders` fails because the FK target is gone. The target schema drops both the column and `fk_customer_id`, and stores guest contact details on `delivery` / `pick_up`.

**Other notes**
- No `updated_at`, no status history/audit table.
- No index on `cust_id`, `fulfillment_id`, `order_status`, or `ord_time`.
- `ord_time` is `timestamp without time zone`; Supabase returns ISO strings and Pydantic parses them as naive datetimes.

---

### 3.11 `cart`

```sql
create table cart (
    ord_id int not null,
    prod_id int not null,
    cart_quan int default 1,
    constraint fk_order_id foreign key (ord_id) references orders(ord_id),
    constraint fk_product_id foreign key (prod_id) references products(prod_id)
);
```

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| `ord_id` | `int` | no | — | FK → `orders` |
| `prod_id` | `int` | no | — | FK → `products` |
| `cart_quan` | `int` | yes | `1` | No `CHECK > 0` |

**Notes**
- No primary key, no unique `(ord_id, prod_id)`, no `CHECK (cart_quan > 0)`.
- Deleting an order with cart rows fails unless the rows are deleted first; there is no `ON DELETE CASCADE`.
- `CartRepository` is constructed with `pk_field="cust_id"`, which does not exist on this table. Base `get_by_id` / `delete` are therefore broken; custom methods use `ord_id`.

---

### 3.12 `gcash_payments`

```sql
create table gcash_payments (
    ord_id int primary key references orders(ord_id) on delete cascade,
    reference_no varchar(50) not null,
    amount numeric(7,2) not null,
    paid_at timestamptz default now()
);
```

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| `ord_id` | `int` | no | — | PK and FK; one payment per order |
| `reference_no` | `varchar(50)` | no | — | Client-supplied |
| `amount` | `numeric(7,2)` | no | — | Max `99999.99`; equals order total |
| `paid_at` | `timestamptz` | yes | `now()` | |

**Notes**
- This is the only table with `ON DELETE CASCADE`.
- There is no unique constraint on `reference_no`, so the same GCash reference can be reused across orders.
- No verification against GCash; the reference number is trusted from the client.

---

## 4. Relationship summary

| Parent | Child | Cardinality | Delete behavior |
|---|---|---|---|
| `fulfillment` | `orders` | 1 → many | `NO ACTION` |
| `fulfillment` | `delivery` | 1 → 0..1 | `NO ACTION` |
| `fulfillment` | `pick_up` | 1 → 0..1 | `NO ACTION` |
| `rider` | `delivery` | 1 → many | `NO ACTION` |
| `orders` | `cart` | 1 → many | `NO ACTION` |
| `products` | `cart` | 1 → many | `NO ACTION` |
| `products` | `bom` | 1 → many | `NO ACTION` |
| `inventory` | `bom` | 1 → many | `NO ACTION` |
| `orders` | `gcash_payments` | 1 → 0..1 | `CASCADE` |
| ~~`customers`~~ | ~~`orders`~~ | — | **Broken/dangling FK** |

Because almost every FK is restrictive, `DELETE` endpoints for products, riders, and orders can fail with FK violations once dependent rows exist. The `customers → orders` relationship is no longer valid: the parent table is gone.

---

## 5. Schema ↔ code drift register

| # | Drift | DB says | Code expects | Impact |
|---|---|---|---|---|
| D1 | Order total | `total_amount` **is present** | `Order.total_amount`, repo select, report revenue | ✅ Resolved — column exists |
| D2 | Order status values | 5 enum values | `OrderStatus` matches 5; dead `order_status_transitions` Literal still lists 7 | No runtime effect while unused; delete the dead literal |
| D3 | Product id generation | `int` PK, no default | `ProductCreate` has no `prod_id` | `POST /products` fails |
| D4 | Customer id | Table deleted | `cust_id` still in orders/DTOs/repo | Kiosk cleanup pending [P0-6](KNOWN_ISSUES.md#p0-6--customer-removal-is-incomplete) |
| D5 | Staff id | `uuid` PK, no default | `StaffCreate` lacks `staff_id` | Generic create cannot insert staff |
| D6 | Rider id type | `int` | `RiderCreate.rider_id: str` | Contract mismatch |
| D7 | Cart key | no `cust_id` | `CartRepository(pk_field="cust_id")` | Base CRUD broken |
| D8 | Cart column names | `ord_id`, `prod_id` | `check_item_in_cart` queries `order_id`, `product_id` | Always raises / returns wrong result |
| D9 | Customer name widths | Table deleted | Customer models deleted | ✅ Resolved |
| D10 | Rider location | no `current_location` column | route + missing repo method | 500 / AttributeError |
| D11 | Admin invite | table `staff` lowercase | `"STAFF"` + uppercase columns | Relation not found |
| D12 | Sample data | new schema | old `customers`/`ord_pay_meth`/`ord_f_type`/`invoices` | Seed script fails |
| D13 | Fulfillment details | `delivery`/`pick_up` require rows | order service creates only `fulfillment` | Incomplete delivery/pickup data |
| D14 | Order customer FK | `customers` deleted | `orders.cust_id` FK + `NOT NULL` | `07_orders.sql` and order inserts fail |
| D15 | Guest identity | no customer identity | `OrderBase.cust_id` required; `CreateOrderRequest.cust_id` required | Guest order cannot be modeled cleanly |
| D16 | Admin order join | no `customers` table | `orders_repo` uses `customers!inner`; formatter reads a `customer` block | Admin dashboard query fails |

---

## 6. Proposed reconciliation DDL

> **Do not run blindly.** Review against your live Supabase schema, back up first, and apply in a migration file (e.g. `app/db/10_reconcile.sql`). These snippets align the database with the current Python code; the alternative is to change the Python code to match the database.

```sql
-- D1: already resolved — total_amount exists in 07_orders.sql

-- D2: delete the dead seven-value Literal from app/dto/enums.py; the enum
-- already matches the DB. No SQL change needed.

-- D3: auto-generate product ids
create sequence if not exists products_prod_id_seq;
alter table products alter column prod_id set default nextval('products_prod_id_seq');
alter sequence products_prod_id_seq owned by products.prod_id;
select setval('products_prod_id_seq', coalesce((select max(prod_id) from products), 0) + 1, false);

-- D4/D14/D15/D16: finish the kiosk pivot
alter table orders drop constraint if exists fk_customer_id;
alter table orders drop column if exists cust_id;
-- If data must be preserved, backfill guest contact details into delivery/pick_up first.
-- Do NOT add a gen_random_uuid() default: staff ids must mirror Supabase Auth user ids.
-- Then remove cust_id from OrderBase/OrderCreate/OrderUpdate/CreateOrderRequest
-- and replace the customers!inner join + customer DTO block with delivery/pickup fields.

-- D7/D8: give cart a real key
alter table cart add column if not exists cart_id bigserial primary key; -- or:
-- alter table cart add constraint cart_pk primary key (ord_id, prod_id);
alter table cart add constraint chk_cart_quan check (cart_quan > 0);

-- D6: rider id type is a design decision; keep int and fix the model.

-- D10: add rider location if the feature is real
alter table rider add column if not exists current_location varchar(255);

-- D13: create subtype rows as part of order creation (application or RPC change).

-- Helpful indexes (no cust_id index — the column is going away)
create index if not exists idx_orders_status on orders(order_status);
create index if not exists idx_orders_time on orders(ord_time desc);
create index if not exists idx_cart_ord_id on cart(ord_id);
create index if not exists idx_bom_inv_id on bom(inv_id);
create index if not exists idx_delivery_rider_id on delivery(rider_id);
```

---

## 7. Initialization

```powershell
python -m scripts.init_db
```

`scripts/init_db.py`:

1. Reads `DIRECT_URL` from config.
2. Lists `app/db/*.sql`, sorts lexically.
3. Connects with `psycopg2`, executes each file, commits once at the end.
4. Rolls back everything on error.

**Not idempotent.** `CREATE TABLE` / `CREATE TYPE` run unconditionally, and `03_inventory.sql` drops `unit_type` with `CASCADE`. Use it on a fresh database only.

**Recommended replacement:** adopt Supabase migrations (`supabase/migrations/*.sql`) or a migration tool (Alembic, dbmate, Flyway). Until then, keep a `10_reconcile.sql` and run it manually.

---

## 8. Security posture (database)

- The SQL files **do not enable RLS**. Tables created through raw SQL in Supabase start with RLS disabled unless you enable it.
- The backend uses two clients:
  - anon key → subject to RLS (if enabled)
  - service-role key → bypasses RLS (used by staff invites and, in the target design, guest order creation)
- With RLS disabled, the anon key can read/write every table. This compounds the missing endpoint auth.
- Recommended target:
  1. Enable RLS on all **11** tables.
  2. Allow public `SELECT` only on `products` (and storage images).
  3. Keep `orders`, `cart`, and `gcash_payments` inaccessible to anon PostgREST; guest writes go through the backend service client.
  4. Restrict `staff`, `inventory`, `bom`, `rider`, `fulfillment`, `delivery`, `pick_up` to staff roles, with a self-read policy on `staff` so `require_admin` works with the anon client.
  5. Keep service-role usage server-side only.
  6. Do not recreate `customers` or any customer-scoped policy.

There is no customer ownership model anymore: `auth.uid() = cust_id` policies are obsolete.

See [AUTH.md §8](AUTH.md#8-database-rls) for policy sketches.

---

**Related docs:** [MODELS.md](MODELS.md) · [REPOSITORIES.md](REPOSITORIES.md) · [SERVICES.md](SERVICES.md) · [KNOWN_ISSUES.md](KNOWN_ISSUES.md)
