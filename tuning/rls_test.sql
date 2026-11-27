-- As the superuser (RLS bypassed for superuser / table owner)
SELECT 'app (superuser, RLS bypassed)' AS who, count(*) FROM shop_order;

-- As app_read, GUC set to a real customer → should see only their orders
SET ROLE app_read;
SET app.customer_id = '1';
SELECT 'app_read, customer 1' AS who, count(*) FROM shop_order;

-- As app_read, GUC set to a customer with no orders → 0
SET app.customer_id = '999999';
SELECT 'app_read, customer 999999' AS who, count(*) FROM shop_order;

-- As app_read, GUC unset → fail-closed, returns 0 rows
SELECT set_config('app.customer_id', NULL, false);
SELECT 'app_read, GUC unset' AS who, count(*) FROM shop_order;

RESET ROLE;