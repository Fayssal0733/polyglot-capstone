CREATE INDEX idx_order_customer_date ON shop_order (customer_id, created_at DESC);
CREATE INDEX idx_product_tags_gin    ON product USING gin (tags);
CREATE INDEX idx_product_specs_gin   ON product USING gin (specs jsonb_path_ops);
ANALYZE;