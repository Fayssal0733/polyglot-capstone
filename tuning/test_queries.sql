-- Q1: one customer's recent orders  (will be a Seq Scan on 300k rows → hundreds of ms)
EXPLAIN (ANALYZE, BUFFERS)
SELECT order_id, status, total, created_at
  FROM shop_order
 WHERE customer_id = 42
 ORDER BY created_at DESC
 LIMIT 20;

-- Q2: products by tag  (Seq Scan on 2k — fast even before, but plan changes to GIN)
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, name, price
  FROM product
 WHERE tags && ARRAY['sale']
 LIMIT 50;

-- Q3: products by spec  (Seq Scan on 2k)
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, name, price
  FROM product
 WHERE specs @> '{"color":"red"}'
 LIMIT 50;