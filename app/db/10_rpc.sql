CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA IF NOT EXISTS util;
CREATE IF NOT EXISTS TYPE cart_item AS (prod_id int, cart_quan int);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_type t
        JOIN pg_namespace n ON n.oid = t.typnamespace
        WHERE n.nspname = 'public'          
            AND t.typname = 'cart_item' 		
    ) THEN
        CREATE TYPE public.cart_item AS (prod_id int, cart_quan int)
    END IF;
END
$$;





-- ? shouldnt CREATE PROCEEDURE MORE APT HERE?
CREATE OR REPLACE FUNCTION public.create_order_transaction(
    total_amount float, 
    payment_method payment_method_enum,
    ord_f_type fulfillment_type_enum,             
    cart cart_item[],
    reference_no VARCHAR(50)
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE 
SECURITY DEFINER    
SET search_path = public               
AS $$
    t_ord_id uuid;
    t_fulfillment_id INT;
    t_total_amount decimal (10, 2); 
    ord_code VARCHAR(6);

    t_hex TEXT 
    'status' boolean; 
-- ? should this be BEGIN TRANSACTION?
BEGIN
    -- fullfillement 
    INSERT INTO fulfillment(ord_f_type)
    VALUES (fulfillment_type)

    -- retrieve total amount 
    SELECT public.compute_cart_amount INTO t_total_amount

    -- order
    INSERT INTO orders(t_fulfillment_id, payment_method, t_total_amount)
    VALUES (fulfillment_id, payment_method, total_amount)
    RETURNING fulfillment_id INTO t_ord_id

    -- Derive ord_code (user order look up)
    SELECT util.to_hex_utf8(CAST(t_ord_id AS TEXT))
    SELECT util.slice_text(t_hex) into ord_code

    -- Insert derived code 
    INSERT INTO ORDERS
    
    -- POPULATE CART
    FOR IN ARRAY SELECT prod_id AS prod_id, cart_quan AS prod_quan FROM unnest(cart)
    LOOP
        INSERT INTO cart(t_ord_id, prod_id, prod_quanprod_quan)
        VALUES (ord_id, prod_id, cart_quan)
    END LOOP; 

    -- payment method 
    RETURN ( 
        'ord_id': t_ord_idt_ord_id,
        'ord_code': ,
        'status':  
    )
END;
$$;



-- ! FUNCTION: hashing - hex = truncating uuid to shorter order_code
-- slices a text (uuid) 
-- for now it gets the first n char
CREATE OR REPLACE FUNCTION util.slice_text(
    p_text text 
    p_max_len int DEFAULT 6
    p_start int DEFAULT 0 
)
RETURNS text 
LANGUAGE sql
IMMUTABLE 
STRICT
SET search_path = pg_catalog, pg_temp
AS $$ 
    BEGIN
        IF p_max_len IS NULL OR p_max_len < 0 THEN
            RETURN NULL;
        END IF;

        RETURN SUBSTRING(p_text FROM GREATEST(p_start, 1) FOR p_max_len);
    END;
$$

-- Convert text (UTF-8) to lowercase hex string
CREATE OR REPLACE FUNCTION util.to_hex_utf8(
    p_text text
)
RETURNS text
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = pg_catalog, pg_temp
AS $$
    SELECT encode(convert_to(p_text, 'UTF8'), 'hex');
$$;

-- SHA-256 hex digest (optionally truncated to p_hex_len characters)
CREATE OR REPLACE FUNCTION util.sha256_hex(
    p_text text,
    p_hex_len int DEFAULT 64
    )
RETURNS text
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT left(
        encode(digest(convert_to(p_text, 'UTF8'), 'sha256'), 'hex'),
        GREATEST(COALESCE(p_hex_len, 64), 1)
    );
$$;

-- HMAC-SHA256 hex digest (for keyed verification / signatures)
CREATE OR REPLACE FUNCTION util.hmac_sha256_hex(
    p_text text,
    p_secret text
)
RETURNS text
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = pg_catalog, public, pg_temp
AS $$
    SELECT encode(
        hmac(convert_to(p_text, 'UTF8'), convert_to(p_secret, 'UTF8'), 'sha256'),
        'hex'
    );
$$;



-- ! functions that totals the amount in a car
CREATE OR REPLACE FUNCTION public.compute_cart_amount(p_cart cart_item[])
RETURNS DECIMAL(10,2)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE

    v_total_amount DECIMAL(10,2) := 0;
    v_prod_price DECIMAL(10,2);
    v_line cart_item;

BEGIN
    IF p_cart IS NULL THEN
        RETURN 0;
    END IF;

    FOR cart_line IN 
        ARRAY SELECT prod_id AS prod_id, cart_quan AS prod_quan 
        FROM unnest(p_cart)

    LOOP
        SELECT prod_price
        INTO v_prod_price
        FROM public.products
        WHERE prod_id = v_line.prod_id;

        v_total_amount := v_total_amount + (
            COALESCE(v_line.prod_quan, 0) *
            COALESCE(v_prod_price, 0)
            );
    END LOOP;

    RETURN v_total_amount;
END;
$$;