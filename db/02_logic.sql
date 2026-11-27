-- ============ function 1: derived value ============
CREATE OR REPLACE FUNCTION fn_order_total(p_order_id int)
RETURNS numeric LANGUAGE sql STABLE AS $$
  SELECT COALESCE(SUM(qty * unit_price), 0)
    FROM order_item WHERE order_id = p_order_id;
$$;

-- ============ function 2: stock helper ============
CREATE OR REPLACE FUNCTION fn_available_stock(p_product_id int)
RETURNS int LANGUAGE plpgsql STABLE AS $$
DECLARE v int;
BEGIN
  SELECT qty INTO v FROM inventory WHERE product_id = p_product_id;
  RETURN COALESCE(v, 0);
END $$;

-- ============ trigger: keeps total in sync + audits ============
CREATE OR REPLACE FUNCTION trg_fn_order_item_sync()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_order_id int := COALESCE(NEW.order_id, OLD.order_id);
BEGIN
  UPDATE shop_order
     SET total = fn_order_total(v_order_id), updated_at = now()
   WHERE order_id = v_order_id;
  INSERT INTO audit_log (table_name, op, row_pk, payload)
  VALUES ('order_item', TG_OP, v_order_id, to_jsonb(COALESCE(NEW, OLD)));
  RETURN COALESCE(NEW, OLD);
END $$;

CREATE TRIGGER trg_order_item_after
AFTER INSERT OR UPDATE OR DELETE ON order_item
FOR EACH ROW EXECUTE FUNCTION trg_fn_order_item_sync();

-- ============ the critical operation: checkout ============
CREATE OR REPLACE PROCEDURE sp_place_order(
  p_customer_id int,
  p_items       jsonb,           -- '[{"product_id":1,"qty":2}, ...]'
  INOUT p_order_id int DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE v_item record; v_stock int;
BEGIN
  INSERT INTO shop_order (customer_id, status) VALUES (p_customer_id, 'pending')
  RETURNING order_id INTO p_order_id;

  FOR v_item IN
    SELECT (i->>'product_id')::int AS product_id, (i->>'qty')::int AS qty
      FROM jsonb_array_elements(p_items) AS i
     ORDER BY 1                       -- deterministic lock order → no deadlocks
  LOOP
    SELECT qty INTO v_stock FROM inventory
     WHERE product_id = v_item.product_id
       FOR UPDATE;                    -- the lock that stops lost updates

    IF v_stock IS NULL THEN
      RAISE EXCEPTION 'product % not found', v_item.product_id;
    END IF;
    IF v_stock < v_item.qty THEN
      RAISE EXCEPTION 'insufficient stock for product % (want %, have %)',
        v_item.product_id, v_item.qty, v_stock USING ERRCODE = 'check_violation';
    END IF;

    UPDATE inventory SET qty = qty - v_item.qty, updated_at = now()
     WHERE product_id = v_item.product_id;

    INSERT INTO order_item (order_id, product_id, qty, unit_price)
    SELECT p_order_id, v_item.product_id, v_item.qty, p.price
      FROM product p WHERE p.product_id = v_item.product_id;
  END LOOP;

  UPDATE shop_order SET status = 'placed', updated_at = now()
   WHERE order_id = p_order_id;
END $$;

-- ============ view + materialized view ============
CREATE VIEW v_order_summary AS
SELECT o.order_id, o.customer_id, c.full_name, o.status, o.total,
       count(oi.product_id) AS line_items, o.created_at
  FROM shop_order o
  JOIN customer c USING (customer_id)
  LEFT JOIN order_item oi USING (order_id)
 GROUP BY o.order_id, c.full_name;

CREATE MATERIALIZED VIEW mv_product_sales AS
SELECT p.product_id, p.name, p.category_id,
       COALESCE(s.units, 0)   AS units_sold,
       COALESCE(s.revenue, 0) AS revenue
  FROM product p
  LEFT JOIN (
    SELECT oi.product_id, SUM(oi.qty) AS units,
           SUM(oi.qty * oi.unit_price) AS revenue
      FROM order_item oi
      JOIN shop_order o USING (order_id)
     WHERE o.status IN ('placed','paid','shipped')
     GROUP BY oi.product_id
  ) s ON s.product_id = p.product_id;

CREATE UNIQUE INDEX mv_product_sales_pk ON mv_product_sales(product_id);