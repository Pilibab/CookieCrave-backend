
CREATE TYPE payment_method_enum AS ENUM ('Cash', 'GCash');
CREATE TYPE order_status_enum AS ENUM (
    'Pending', 
    'Preparing', 
    'Out for Delivery', 
    'Completed', 
    'Cancelled'
);

CREATE TABLE orders (
    ord_id UUID PRIMARY KEY,
    -- ? sould this be not null i mean we are creating things and we have to create an instance first before derivingh this 
    ord_code VARCHAR(6) NOT NULL,              -- customer side look up 
    fulfillment_id INT NOT NULL,
    ord_time TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    ord_fulfillment_time TIMESTAMP,
    
    total_amount DECIMAL(10,2) NOT NULL CHECK (total_amount >= 0),
    -- Using the unified ENUM columns cleanly with defaults
    payment_method payment_method_enum NOT NULL DEFAULT 'Cash',
    order_status order_status_enum NOT NULL DEFAULT 'Pending',

    CONSTRAINT fk_fulfillment_id
        FOREIGN KEY (fulfillment_id) 
        REFERENCES fulfillment(fulfillment_id)
); 