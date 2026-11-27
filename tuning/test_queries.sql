-- Q1: one customer's recent orders  (will be a Seq Scan on 300k rows → hundreds of ms)
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, status, total, created_at
  FROM shop_order
 WHERE customer_id = 42
 ORDER BY created_at DESC
 LIMIT 20;

-- Q2: sparse array-tag lookup (GIN index)
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, name, price
  FROM product
 WHERE tags @> ARRAY['rare'];

-- Q3: sparse JSONB-spec lookup (GIN index)
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, name, price
  FROM product
 WHERE specs @> '{"rare":true}';