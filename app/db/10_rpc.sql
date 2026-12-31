CREATE EXTENSION IF NOT EXISTS pgcrypto WITH schema extensions;
CREATE SCHEMA IF NOT EXISTS util;

-- ? shouldnt CREATE PROCEEDURE MORE APT HERE?
CREATE OR REPLACE FUNCTION public.create_order_transaction(
    payment_method          payment_method_enum,
    ord_f_type              fulfillment_type_enum,             
    cart                    cart_item[],
    reference_no            VARCHAR(13) = NULL, 
    payment_method          payment_method_enum
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE 
SECURITY DEFINER    
SET search_path = public               
AS $$
    DECLARE
        t_ord_id            uuid;
        t_fulfillment_id    INT;
        t_total_amount      decimal (10, 2); 
        ord_code            VARCHAR(6);
        t_hex               TEXT;
        v_status            boolean; 
        v_line              cart_item;
BEGIN
    -- TODO add a step for online payment
    -- fullfillement 
    INSERT INTO public.fulfillment(fulfillment_type)
    VALUES (ord_f_type)
    RETURNING fulfillment_id INTO t_fulfillment_id;
    
    -- retrieve total amount 
    SELECT public.compute_cart_amount(cart) INTO t_total_amount;

    -- order
    -- generate UUID first 
    t_ord_id := gen_random_uuid();

    -- Derive ord_code (user order look up)
    SELECT util.to_hex_utf8(CAST(t_ord_id AS TEXT)) INTO t_hex;
    SELECT util.slice_text(t_hex) into ord_code;

    INSERT INTO public.orders(
        ord_id, ord_code, fulfillment_id, 
        payment_method, total_amount
    )
    VALUES (
        t_ord_id, ord_code, t_fulfillment_id, 
        payment_method, t_total_amount
    );

    -- insert instance to gcash table 
    IF payment_method = 'GCash' THEN 
        IF reference_no = NULL 
            INSERT INTO public.gcash_payments(ord_id, amount)
            VALUES (t_ord_id, t_total_amount)
        ELSE 
            INSERT INTO public.gcash_payments(ord_id, reference_no, amount, paid_at)
            VALUES (t_ord_id, reference_no, t_total_amount, NOW())
        END IF;
    END IF;

    -- POPULATE CART
    FOR v_line IN SELECT prod_id, cart_quan FROM unnest(cart)
    LOOP
        INSERT INTO public.cart(ord_id, prod_id, cart_quan)
        VALUES (t_ord_id, (v_line).prod_id, (v_line).cart_quan) ;
    END LOOP; 

    -- payment method 
    RETURN jsonb_build_object(
        'status', 'Success',
        'order_id', t_ord_id,
        'ord_code', ord_code
    );
EXCEPTION
    WHEN unique_violation THEN
        RETURN jsonb_build_object('status', 'Fail', 'reason', 'duplicate');
    WHEN foreign_key_violation OR not_null_violation THEN
        RETURN jsonb_build_object('status', 'Fail', 'reason', 'invalid_reference_or_null');
    WHEN check_violation THEN
        RETURN jsonb_build_object('status', 'Fail', 'reason', 'check_failed');
    WHEN OTHERS THEN
        RETURN jsonb_build_object('status', 'Fail', 'reason', SQLERRM, 'code', SQLSTATE);
END;
$$;



-- ! FUNCTION: hashing - hex = truncating uuid to shorter order_code
-- slices a text (uuid) 
-- for now it gets the first n char
CREATE OR REPLACE FUNCTION util.slice_text(
    p_text text, 
    p_max_len int DEFAULT 6,
    p_start int DEFAULT 0
)
RETURNS text 
LANGUAGE sql
IMMUTABLE 
STRICT
SET search_path = pg_catalog, pg_temp
AS $$ 
    SELECT CASE 
        WHEN p_max_len IS NULL OR p_max_len < 0 THEN NULL;
        ELSE  SUBSTRING(p_text FROM GREATEST(p_start, 1) FOR p_max_len);
    END ;
$$;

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

    FOR v_line IN 
        SELECT prod_id, cart_quan 
        FROM unnest(p_cart)

    LOOP
        SELECT prod_price
        INTO v_prod_price
        FROM public.products
        WHERE prod_id = v_line.prod_id;
        
        IF FOUND THEN
            v_total_amount := v_total_amount + (
                COALESCE(v_line.cart_quan, 0) *
                COALESCE(v_prod_price, 0)
                );
        END IF;
    END LOOP;

    RETURN v_total_amount;
END;
$$;