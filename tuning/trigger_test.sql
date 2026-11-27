-- cleanup any leaked 9999 rows (auto-commits, runs even if a prior run aborted)
DELETE FROM audit_log   WHERE row_pk = 9999;
DELETE FROM order_item  WHERE order_id = 9999 OR product_id = 9999;
DELETE FROM shop_order  WHERE order_id = 9999;
DELETE FROM inventory   WHERE product_id = 9999;
DELETE FROM product     WHERE product_id = 9999;
DELETE FROM customer    WHERE customer_id = 9999;
DELETE FROM category    WHERE category_id = 9999;

-- the actual test (rolls back, so it leaves nothing behind)
BEGIN;
  INSERT INTO category (category_id, name) VALUES (9999, 'TestCat');
  INSERT INTO customer (customer_id, email, full_name) VALUES (9999, 't@t.t', 'Test User');
  INSERT INTO product (product_id, sku, name, price, category_id) VALUES (9999, 'SKU-T','T', 25.00, 9999);
  INSERT INTO inventory VALUES (9999, 100);
  INSERT INTO shop_order (order_id, customer_id) VALUES (9999, 9999);
  INSERT INTO order_item (order_id, product_id, qty, unit_price) VALUES (9999, 9999, 3, 25.00);
  SELECT 'order.total =' AS check, total FROM shop_order WHERE order_id = 9999;
  SELECT 'audit rows ='  AS check, count(*) FROM audit_log WHERE row_pk = 9999 AND table_name = 'order_item';
ROLLBACK;