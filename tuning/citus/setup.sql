CREATE EXTENSION IF NOT EXISTS citus;

SELECT citus_set_coordinator_host('citus-coordinator', 5432);
SELECT citus_add_node('citus-worker', 5432)
 WHERE NOT EXISTS (
   SELECT 1 FROM pg_dist_node
    WHERE nodename = 'citus-worker' AND isactive
 );

DROP TABLE IF EXISTS public.benchmark_order_item;

CREATE TABLE public.benchmark_order_item (
  order_id   int NOT NULL,
  product_id int NOT NULL,
  qty        int NOT NULL CHECK (qty > 0),
  unit_price numeric(12,2) NOT NULL CHECK (unit_price > 0),
  PRIMARY KEY (order_id, product_id)
);

SELECT create_distributed_table(
  'public.benchmark_order_item',
  'order_id',
  colocate_with => 'none'
);
