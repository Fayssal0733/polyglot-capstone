BEGIN;

DO $$
DECLARE
  v_category_id int;
  v_customer_id int;
  v_product_id int;
  v_first_order_id int;
  v_second_order_id int;
  v_first_total numeric;
  v_second_total numeric;
  v_audit_count bigint;
BEGIN
  INSERT INTO category (name) VALUES ('trigger-test-category')
  RETURNING category_id INTO v_category_id;
  INSERT INTO customer (email, full_name)
  VALUES ('trigger-test@shop.test', 'Trigger Test')
  RETURNING customer_id INTO v_customer_id;
  INSERT INTO product (sku, name, price, category_id)
  VALUES ('SKU-TRIGGER-TEST', 'Trigger Test Product', 25.00, v_category_id)
  RETURNING product_id INTO v_product_id;
  INSERT INTO shop_order (customer_id) VALUES (v_customer_id)
  RETURNING order_id INTO v_first_order_id;
  INSERT INTO shop_order (customer_id) VALUES (v_customer_id)
  RETURNING order_id INTO v_second_order_id;

  INSERT INTO order_item (order_id, product_id, qty, unit_price)
  VALUES (v_first_order_id, v_product_id, 3, 25.00);
  UPDATE order_item
     SET order_id = v_second_order_id, qty = 4
   WHERE order_id = v_first_order_id AND product_id = v_product_id;

  SELECT total INTO v_first_total
    FROM shop_order WHERE order_id = v_first_order_id;
  SELECT total INTO v_second_total
    FROM shop_order WHERE order_id = v_second_order_id;
  IF v_first_total <> 0 OR v_second_total <> 100 THEN
    RAISE EXCEPTION 'move/update totals incorrect: old %, new %',
      v_first_total, v_second_total;
  END IF;

  DELETE FROM order_item
   WHERE order_id = v_second_order_id AND product_id = v_product_id;
  SELECT total INTO v_second_total
    FROM shop_order WHERE order_id = v_second_order_id;
  IF v_second_total <> 0 THEN
    RAISE EXCEPTION 'delete did not clear order total: %', v_second_total;
  END IF;

  SELECT count(*) INTO v_audit_count
    FROM audit_log
   WHERE table_name = 'order_item'
     AND row_pk IN (v_first_order_id, v_second_order_id);
  IF v_audit_count <> 3 THEN
    RAISE EXCEPTION 'expected 3 audit entries, got %', v_audit_count;
  END IF;
END $$;

ROLLBACK;
