-- 10,000 customers
INSERT INTO customer (email, full_name, address, phone)
SELECT 'user'||g||'@shop.test', 'Customer '||g,
       ROW('1 St','City'||(g%100),'1000'||(g%10),'DZ')::addr_type,
       '+2135'||lpad(g::text,7,'0')
FROM generate_series(1,10000) g
ON CONFLICT (email) DO NOTHING;

-- 2,000 products
INSERT INTO product (sku, name, price, category_id, tags, specs)
SELECT 'SKU-'||lpad(g::text,6,'0'), 'Product '||g,
       round((random()*490+10)::numeric,2),
       (random()*4+1)::int,
       ARRAY[CASE WHEN g % 100 = 0 THEN 'rare'
                  ELSE (ARRAY['new','sale','featured','clearance'])[1+(random()*3)::int]
             END,
             'cat'||(g%10)],
       jsonb_build_object(
         'color',(ARRAY['red','green','blue','black'])[1+(random()*3)::int],
         'weight_g',(random()*2000)::int,
         'rare', g % 100 = 0)
FROM generate_series(1,2000) g
ON CONFLICT (sku) DO NOTHING;

INSERT INTO inventory (product_id, qty)
SELECT product_id, (random()*500)::int FROM product
ON CONFLICT (product_id) DO NOTHING;

-- 300,000 orders and ~900,000 order_items. Capture only the new orders so the
-- generated lines cannot collide with the hand-written reference orders.
ALTER TABLE order_item DISABLE TRIGGER trg_order_item_after;

WITH inserted_orders AS (
  INSERT INTO shop_order (customer_id, status, created_at)
  SELECT (random()*9999+1)::int, 'placed',
         timestamptz '2024-01-01' + (random()*600)*interval '1 day'
    FROM generate_series(1,300000)
  RETURNING order_id
)
INSERT INTO order_item (order_id, product_id, qty, unit_price)
SELECT o.order_id,
       ((o.order_id + i * 500) % 2000) + 1,
       1 + (i % 3),
       p.price
  FROM inserted_orders o
  CROSS JOIN generate_series(0, 2) AS offsets(i)
  JOIN product p ON p.product_id = ((o.order_id + i * 500) % 2000) + 1;

ALTER TABLE order_item ENABLE TRIGGER trg_order_item_after;

-- one bulk recompute (also makes the "write cost of derived values" point)
UPDATE shop_order o SET total = s.t
  FROM (SELECT order_id, SUM(qty*unit_price) t
          FROM order_item GROUP BY order_id) s
 WHERE s.order_id = o.order_id;

-- 40,000 reviews
INSERT INTO review (customer_id, product_id, rating, body)
SELECT (random()*9999+1)::int, (random()*1999+1)::int,
       1 + (random()*4)::int, 'review text '||g
  FROM generate_series(1,40000) g
ON CONFLICT DO NOTHING;

REFRESH MATERIALIZED VIEW mv_product_sales;
ANALYZE;