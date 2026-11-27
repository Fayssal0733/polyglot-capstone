CREATE ROLE app_read  NOLOGIN;
CREATE ROLE app_write NOLOGIN;
CREATE ROLE admin     NOLOGIN;
GRANT app_read TO app_write;

GRANT USAGE ON SCHEMA public TO app_read, app_write, admin;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO app_read;
GRANT INSERT ON
  payment, card_payment, wallet_payment, review
  TO app_write;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO app_write;
GRANT EXECUTE ON PROCEDURE sp_place_order(int, jsonb, int) TO app_write;
GRANT ALL ON ALL TABLES IN SCHEMA public TO admin;
REVOKE ALL ON FUNCTION trg_fn_order_item_sync() FROM PUBLIC;
REVOKE ALL ON PROCEDURE sp_place_order(int, jsonb, int) FROM PUBLIC;

-- ============ row-level security ============
ALTER TABLE shop_order ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY customer_sees_own_orders ON shop_order
  FOR SELECT TO app_read, app_write
  USING (customer_id = NULLIF(current_setting('app.customer_id', true), '')::int);

CREATE POLICY customer_sees_own_items ON order_item
  FOR SELECT TO app_read, app_write
  USING (EXISTS (
    SELECT 1 FROM shop_order o
     WHERE o.order_id = order_item.order_id
       AND o.customer_id = NULLIF(current_setting('app.customer_id', true), '')::int));

CREATE POLICY admin_all_orders ON shop_order
  FOR ALL TO admin USING (true) WITH CHECK (true);

CREATE POLICY admin_all_order_items ON order_item
  FOR ALL TO admin USING (true) WITH CHECK (true);