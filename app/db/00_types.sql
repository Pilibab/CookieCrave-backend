-- Centralized type definitions.
-- Idempotence rule: create a type only when no type with that name already
-- exists in the public schema. If a type with the same name exists, it is
-- left untouched (field names / enum values are NOT checked or migrated).

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_type t
        JOIN pg_namespace n ON n.oid = t.typnamespace
        WHERE n.nspname = 'public'
            AND t.typname = 'unit_type'
    ) THEN
        CREATE TYPE public.unit_type AS ENUM ('pcs', 'ml', 'g', 'kg');
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_type t
        JOIN pg_namespace n ON n.oid = t.typnamespace
        WHERE n.nspname = 'public'
            AND t.typname = 'fulfillment_type_enum'
    ) THEN
        CREATE TYPE public.fulfillment_type_enum AS ENUM ('Delivery', 'Pick_Up');
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_type t
        JOIN pg_namespace n ON n.oid = t.typnamespace
        WHERE n.nspname = 'public'
            AND t.typname = 'payment_method_enum'
    ) THEN
        CREATE TYPE public.payment_method_enum AS ENUM ('Cash', 'GCash');
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_type t
        JOIN pg_namespace n ON n.oid = t.typnamespace
        WHERE n.nspname = 'public'
            AND t.typname = 'order_status_enum'
    ) THEN
        CREATE TYPE public.order_status_enum AS ENUM (
            'Pending',
            'Preparing',
            'Out for Delivery',
            'Completed',
            'Cancelled'
        );
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_type t
        JOIN pg_namespace n ON n.oid = t.typnamespace
        WHERE n.nspname = 'public'
            AND t.typname = 'cart_item'
    ) THEN
        CREATE TYPE public.cart_item AS (prod_id int, cart_quan int);
    END IF;
END;
$$;
