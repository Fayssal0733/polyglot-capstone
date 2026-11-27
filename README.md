# Polyglot Persistence Capstone — E-commerce

PostgreSQL object-relational core + MongoDB product catalog + EXPLAIN tuning study.

## Run from scratch

    docker compose down -v
    docker compose up -d
    # wait ~60 s for seed + volume load
    docker compose logs -f postgres    # until "database system is ready"

## Verify

    # table counts
    docker compose exec postgres psql -U app -d shop -c "
      SELECT 'orders' t, count(*) FROM shop_order
      UNION ALL SELECT 'items', count(*) FROM order_item
      UNION ALL SELECT 'products', count(*) FROM product;"

    # focused PostgreSQL checks; both scripts roll back their test data
    docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/trigger_test.sql
    docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/rls_test.sql

    # checkout demo as the application role (requires trusted customer context)
    docker compose exec -it postgres psql -U app -d shop
    #   BEGIN;
    #   SET ROLE app_write;
    #   SET app.customer_id = '1';
    #   CALL sp_place_order(1, '[{"product_id":1,"qty":1}]', NULL);
    #   COMMIT;

    # In two terminals, use qty 30 for product 1, whose reference stock is 50.
    # Run the first checkout without committing; the second waits on the stock
    # row lock. Commit the first: the second then fails for insufficient stock.

    # RLS demo (the bootstrap app role is a superuser; SET ROLE is essential)
    docker compose exec postgres psql -U app -d shop -c "
      SET ROLE app_read; SET app.customer_id='42';
      SELECT count(*) FROM shop_order;"

## PostgreSQL design notes

- PostgreSQL is authoritative for customers, catalog, stock, orders, payments,
  and reviews. Checkout locks inventory rows in product-ID order with
  `SELECT ... FOR UPDATE`, preventing lost stock updates and overselling at the
  default `READ COMMITTED` isolation level. Any failure rolls back the order
  and all stock changes.
- The address composite type (`addr_type`) keeps each customer's address
  together, and `product.tags` is a homogeneous text array for simple labels.
  Categories, order lines, payment details, and reviews remain normalized
  relational tables.
- Order totals are maintained by a trigger and recalculated for both the old
  and new order when an item moves. Trigger changes are also written to
  `audit_log`.
- Payment method details use normalized subtype tables keyed to `payment`.
  PostgreSQL table inheritance does not enforce primary-key uniqueness across
  child tables, so ordinary foreign-key-backed tables preserve referential
  integrity better for this domain.
- `app_read`, `app_write`, and `admin` are non-login capability roles.
  `app_write` can execute checkout but cannot directly update inventory or
  order totals. The security scripts switch to these roles with `SET ROLE`;
  the Compose bootstrap login (`app`) is a superuser and would bypass RLS if
  used directly. The trusted application layer must set `app.customer_id`;
  this session setting is context for RLS, not an authentication mechanism.

## PostgreSQL tuning results

Measured on the generated dataset (300,003 orders, 900,005 order items, and
2,005 products) with `EXPLAIN (ANALYZE, BUFFERS)`. The unindexed plans used
sequential scans; after indexing, PostgreSQL selected the customer/date B-tree
and both GIN indexes.

| Query | Before | After | Plan change |
|---|---:|---:|---|
| Customer's recent orders | 8.361 ms | 0.122 ms | Parallel sequential scan → B-tree index scan |
| Products with the rare array tag | 0.331 ms | 0.063 ms | Sequential scan → GIN bitmap scan |
| Products with the rare JSONB attribute | 0.379 ms | 0.070 ms | Sequential scan → GIN bitmap scan |

These are observed timings from one Docker run, not a hardware-independent
guarantee. The indexes add storage and increase insert/update cost, especially
the GIN indexes, in exchange for faster selective reads.

## Component B (MongoDB)

    ./nosql/export_to_mongo.sh
    docker compose exec -T mongo mongosh \
      "mongodb://root:root@localhost:27017/shop?authSource=admin" \
      --quiet nosql/queries.js

## Component C (tuning)

    # 1. capture baseline (before)
    docker compose exec postgres psql -U app -d shop -f /tuning/test_queries.sql > tuning/before.txt
    # 2. apply indexes
    docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop < 06_tuning_indexes.sql
    # 3. capture after
    docker compose exec postgres psql -U app -d shop -f /tuning/test_queries.sql > tuning/after.txt

## Clean rebuild test (this is what the grader runs)

    docker compose down -v && docker compose up -d