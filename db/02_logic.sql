-- ============ function 1: derived value ============
CREATE OR REPLACE FUNCTION fn_order_total(p_order_id int)
RETURNS numeric LANGUAGE sql STABLE AS $$
  SELECT COALESCE(SUM(qty * unit_price), 0)
    FROM public.order_item WHERE order_id = p_order_id;
$$;

-- ============ function 2: stock helper ============
CREATE OR REPLACE FUNCTION fn_available_stock(p_product_id int)
RETURNS int LANGUAGE plpgsql STABLE AS $$
DECLARE v int;
BEGIN
  SELECT qty INTO v FROM public.inventory WHERE product_id = p_product_id;
  RETURN COALESCE(v, 0);
END $$;

-- ============ trigger: keeps total in sync + audits ============
CREATE OR REPLACE FUNCTION trg_fn_order_item_sync()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_order_ids int[];
  v_audit_order_id int;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_order_ids := ARRAY[NEW.order_id];
    v_audit_order_id := NEW.order_id;
  ELSIF TG_OP = 'DELETE' THEN
    v_order_ids := ARRAY[OLD.order_id];
    v_audit_order_id := OLD.order_id;
  ELSE
    v_order_ids := ARRAY[OLD.order_id, NEW.order_id];
    v_audit_order_id := NEW.order_id;
  END IF;

  UPDATE public.shop_order o
     SET total = public.fn_order_total(o.order_id), updated_at = pg_catalog.now()
   WHERE o.order_id = ANY(v_order_ids);

  INSERT INTO public.audit_log (table_name, op, row_pk, payload)
  VALUES (
    'order_item',
    TG_OP,
    v_audit_order_id,
    CASE WHEN TG_OP = 'DELETE' THEN pg_catalog.to_jsonb(OLD)
         ELSE pg_catalog.to_jsonb(NEW) END
  );

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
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
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_item record;
  v_stock int;
  v_session_customer int;
BEGIN
  v_session_customer := NULLIF(pg_catalog.current_setting('app.customer_id', true), '')::int;
  IF v_session_customer IS NULL OR v_session_customer <> p_customer_id THEN
    RAISE EXCEPTION 'customer_id must match app.customer_id'
      USING ERRCODE = 'insufficient_privilege';
  END IF;

  IF p_items IS NULL OR pg_catalog.jsonb_typeof(p_items) <> 'array' THEN
    RAISE EXCEPTION 'items must be a non-empty JSON array'
      USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF pg_catalog.jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'items must be a non-empty JSON array'
      USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF EXISTS (
    SELECT 1
      FROM pg_catalog.jsonb_array_elements(p_items) AS elements(item)
     WHERE pg_catalog.jsonb_typeof(item) <> 'object'
        OR COALESCE(item->>'product_id', '') !~ '^[1-9][0-9]*$'
        OR COALESCE(item->>'qty', '') !~ '^[1-9][0-9]*$'
  ) THEN
    RAISE EXCEPTION 'each item requires positive integer product_id and qty'
      USING ERRCODE = 'invalid_parameter_value';
  END IF;

  INSERT INTO public.shop_order (customer_id, status)
  VALUES (p_customer_id, 'pending')
  RETURNING order_id INTO p_order_id;

  FOR v_item IN
    SELECT (item->>'product_id')::int AS product_id,
           SUM((item->>'qty')::int)::int AS qty
      FROM pg_catalog.jsonb_array_elements(p_items) AS elements(item)
     GROUP BY 1
     ORDER BY 1
  LOOP
    SELECT qty INTO v_stock FROM public.inventory
     WHERE product_id = v_item.product_id
       FOR UPDATE;

    IF v_stock IS NULL THEN
      RAISE EXCEPTION 'product % not found', v_item.product_id;
    END IF;
    IF v_stock < v_item.qty THEN
      RAISE EXCEPTION 'insufficient stock for product % (want %, have %)',
        v_item.product_id, v_item.qty, v_stock USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.inventory
       SET qty = qty - v_item.qty, updated_at = pg_catalog.now()
     WHERE product_id = v_item.product_id;

    INSERT INTO public.order_item (order_id, product_id, qty, unit_price)
    SELECT p_order_id, v_item.product_id, v_item.qty, p.price
      FROM public.product p WHERE p.product_id = v_item.product_id;
  END LOOP;

  UPDATE public.shop_order
     SET status = 'placed', updated_at = pg_catalog.now()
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