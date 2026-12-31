CREATE TABLE gcash_payments (
    ord_id      UUID PRIMARY KEY REFERENCES orders(ord_id) ON DELETE CASCADE,
    reference_no  VARCHAR(13) NOT NULL,
        -- the amounty payed 
    amount        NUMERIC(10,2) NOT NULL,
    paid_at       TIMESTAMPTZ 
);
