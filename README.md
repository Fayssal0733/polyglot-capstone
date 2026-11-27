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

    # checkout demo (concurrency — see db/02_logic.sql)
    docker compose exec -it postgres psql -U app -d shop
    #   BEGIN;
    #   CALL sp_place_order(1, '[{"product_id":1,"qty":1}]', NULL);
    # (in a second terminal, the same call blocks; COMMIT here → second raises)

    # RLS demo
    docker compose exec postgres psql -U app -d shop -c "
      SET ROLE app_read; SET app.customer_id='42';
      SELECT count(*) FROM shop_order;"

## Component B (MongoDB)

    ./nosql/export_to_mongo.sh
    docker compose exec -T mongo mongosh \
      "mongodb://root:root@localhost:27017/shop?authSource=admin" \
      --quiet nosql/queries.js

## Component C (tuning)

    # 1. capture baseline (before)
    docker compose exec postgres psql -U app -d shop -f /tuning/test_queries.sql > tuning/before.txt
    # 2. apply indexes
    docker compose exec -T postgres psql -U app -d shop < db/06_tuning_indexes.sql
    # 3. capture after
    docker compose exec postgres psql -U app -d shop -f /tuning/test_queries.sql > tuning/after.txt

## Clean rebuild test (this is what the grader runs)

    docker compose down -v && docker compose up -d