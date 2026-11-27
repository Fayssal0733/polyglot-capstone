-- The connection uses the bootstrap role, but queries below run as app_read.
SET ROLE app_read;
SET app.customer_id = '1';
SELECT 'app_read, customer 1' AS who, count(*) AS visible_orders,
       COALESCE(bool_and(customer_id = 1), true) AS only_own_orders
  FROM shop_order;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM shop_order WHERE customer_id <> 1) THEN
    RAISE EXCEPTION 'RLS exposed another customer''s order';
  END IF;
END $$;

SET app.customer_id = '999999';
SELECT 'app_read, unknown customer' AS who, count(*) AS visible_orders
  FROM shop_order;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM shop_order) THEN
    RAISE EXCEPTION 'RLS exposed orders for an unknown customer';
  END IF;
END $$;

RESET app.customer_id;
SELECT 'app_read, customer unset' AS who, count(*) AS visible_orders
  FROM shop_order;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM shop_order) THEN
    RAISE EXCEPTION 'RLS did not fail closed when customer context was unset';
  END IF;
END $$;

RESET ROLE;

-- Exercise checkout through the application role. The transaction is rolled
-- back so the test does not alter the reference inventory or order history.
BEGIN;
SET ROLE app_write;
SET app.customer_id = '1';
DO $$
DECLARE
  v_before int;
  v_after int;
  v_order_id int;
  v_total numeric;
  v_order_count bigint;
BEGIN
  SELECT qty INTO v_before FROM inventory WHERE product_id = 1;
  SELECT count(*) INTO v_order_count FROM shop_order WHERE customer_id = 1;

  CALL sp_place_order(1, '[{"product_id":1,"qty":1}]'::jsonb, v_order_id);

  SELECT qty INTO v_after FROM inventory WHERE product_id = 1;
  SELECT total INTO v_total FROM shop_order WHERE order_id = v_order_id;
  IF v_after <> v_before - 1 OR v_total <> 89.99 THEN
    RAISE EXCEPTION 'checkout result incorrect: stock %, total %', v_after, v_total;
  END IF;

  BEGIN
    CALL sp_place_order(1, '[{"product_id":1,"qty":999999}]'::jsonb, v_order_id);
    RAISE EXCEPTION 'insufficient stock checkout unexpectedly succeeded';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  IF (SELECT qty FROM inventory WHERE product_id = 1) <> v_after THEN
    RAISE EXCEPTION 'failed checkout changed inventory';
  END IF;
  IF (SELECT count(*) FROM shop_order WHERE customer_id = 1) <> v_order_count + 1 THEN
    RAISE EXCEPTION 'failed checkout left an order behind';
  END IF;
END $$;
RESET ROLE;
ROLLBACK;