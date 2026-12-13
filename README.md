# Polyglot Persistence Capstone — E-commerce

## Project report

This project uses PostgreSQL as the authoritative e-commerce database and
Neo4j as a rebuildable graph projection for product discovery and co-purchase
recommendations. PostgreSQL owns customer, catalog, inventory, order, payment,
and review data. Neo4j stores customers, categories, products, and orders, with
relationships for category hierarchy, catalog membership, purchases, and
order contents.

```mermaid
flowchart LR
    App[Checkout application] --> PG[(PostgreSQL source of truth)]
    PG --> Sync[Compose sync job]
    Sync -->|CSV snapshot + LOAD CSV| N[(Neo4j graph projection)]
    N --> Rec[Co-purchase recommendations]
```

### PostgreSQL ER diagram

The diagram shows the core relational tables and their foreign-key
relationships. `PK` marks a primary key, `FK` a foreign key, and `UK` a
unique key. `addr_type` is a composite value in `customer`; `audit_log` stores
generic trigger audit records and therefore has no foreign-key relationship
to a specific business table.

```mermaid
erDiagram
    CATEGORY {
        int category_id PK
        text name UK
        int parent_id FK
    }
    CUSTOMER {
        int customer_id PK
        text email UK
        text full_name
        addr_type address
        text phone
    }
    PRODUCT {
        int product_id PK
        text sku UK
        text name
        numeric price
        int category_id FK
        text_array tags
        jsonb specs
    }
    INVENTORY {
        int product_id PK, FK
        int qty
    }
    SHOP_ORDER {
        int order_id PK
        int customer_id FK
        text status
        numeric total
    }
    ORDER_ITEM {
        int order_id PK, FK
        int product_id PK, FK
        int qty
        numeric unit_price
    }
    PAYMENT {
        int payment_id PK
        int order_id FK
        numeric amount
        text method
        text status
    }
    CARD_PAYMENT {
        int payment_id PK, FK
        char card_last4
        date expiry
    }
    WALLET_PAYMENT {
        int payment_id PK, FK
        text provider
        text wallet_txn_ref UK
    }
    REVIEW {
        int review_id PK
        int customer_id FK
        int product_id FK
        int rating
    }
    AUDIT_LOG {
        bigint audit_id PK
        text table_name
        text op
        int row_pk
        jsonb payload
    }

    CATEGORY o|--o{ CATEGORY : parent_of
    CATEGORY ||--o{ PRODUCT : categorizes
    CUSTOMER ||--o{ SHOP_ORDER : places
    SHOP_ORDER ||--o{ ORDER_ITEM : contains
    PRODUCT ||--o{ ORDER_ITEM : appears_in
    PRODUCT ||--o| INVENTORY : has_stock
    SHOP_ORDER ||--o{ PAYMENT : paid_by
    PAYMENT ||--o| CARD_PAYMENT : card_details
    PAYMENT ||--o| WALLET_PAYMENT : wallet_details
    CUSTOMER ||--o{ REVIEW : writes
    PRODUCT ||--o{ REVIEW : receives
```

### PostgreSQL design and correctness

- `addr_type` is a composite customer address; products use a text array for
  tags and JSONB for specifications. Categories, order lines, payment details,
  and reviews are relational tables.
- Checkout runs in `sp_place_order`. It checks the customer context, locks
  inventory rows in product-ID order, decrements stock, and creates the order
  and its lines in one transaction. Failures roll back the transaction.
- An order-item trigger recalculates totals for both affected orders when an
  item is inserted, updated, moved, or deleted, and records the change in
  `audit_log`.
- Payment method details use ordinary foreign-key-backed subtype tables.
  PostgreSQL table inheritance does not enforce primary-key uniqueness across
  child tables.
- `app_read`, `app_write`, and `admin` are non-login capability roles.
  Row-level security filters orders and order items by `app.customer_id`.
  The Compose bootstrap account is privileged; the SQL checks use `SET ROLE`
  to exercise application permissions. The customer setting is trusted
  application context, not an authentication mechanism.

The seed adds reference customers, products, inventory, orders, payments, and
reviews. The volume script adds 10,000 customers, 2,000 products, 300,000
orders with three lines each, and up to 40,000 reviews. The generated totals
are recomputed after the bulk load.

### Neo4j graph and data flow

The graph uses stable PostgreSQL IDs:

```text
(Customer)-[:PLACED]->(Order)-[:CONTAINS {qty, unit_price_cents}]->(Product)
(Product)-[:IN_CATEGORY]->(Category)-[:CHILD_OF]->(Category)
```

The `neo4j-sync` Compose service runs `neo4j/export_to_neo4j.py` and then
imports the resulting CSV files from `neo4j/import/`. The `LOAD CSV` Cypher
import creates uniqueness constraints and uses `MERGE`, so rerunning a sync
updates the projection instead of duplicating nodes or relationships. The
co-purchase query ranks other products found in the same placed, paid, or
shipped orders. The query file also includes customer order history, best
sellers, category sales, and category browsing.

The repository includes a generated CSV snapshot for the current seed and
volume dataset: 10,003 customers, 5 categories, 2,005 products, 300,003 orders,
and 900,005 order lines. These are import inputs, not a second source of truth.
The sync job refreshes them on stack startup; rerun it after changing
PostgreSQL so the graph uses the current database data. In the customer
order-history query, results are
ordered by descending order ID, not by the `created_at` timestamp.

The access pattern that justifies Neo4j is relationship-first: co-purchase
recommendations ask which products share orders with a target product, and
category browsing asks for a category plus all of its descendants. In
PostgreSQL those questions need recursive CTEs and repeated self-joins across
`order_item`, `shop_order`, `product`, and `category`; the SQL grows with every
hop. Neo4j stores `CONTAINS`, `PLACED`, `IN_CATEGORY`, and `CHILD_OF` as
first-class relationships, so the same questions are short variable-length
pattern matches. Keeping this slice in PostgreSQL would lose that direct
traversal and force join/recursion logic into the application, while PostgreSQL
remains the right engine for checkout, stock, payments, and constraints.

Neo4j is a derived snapshot, not a transactional replica. The sync job runs
when the Compose stack starts, but it does not continuously mirror later
PostgreSQL changes; rerun it with `docker compose run --rm neo4j-sync` after
changing source data. The exporter reads each table separately, so run it
while writes are quiet if the graph must reflect one consistent point in time.
Checkout and stock correctness remain the responsibility of PostgreSQL.

### Tuning study

The repository includes three `EXPLAIN (ANALYZE, BUFFERS)` queries and
`06_tuning_indexes.sql`, which adds a customer/date B-tree and GIN indexes for
the product tags and JSONB specifications. The following plans were captured
from a clean PostgreSQL volume containing 300,003 orders, 900,005 order items,
and 2,005 products. The full outputs are saved in `tuning/before.txt` and
`tuning/after.txt`.

| Query | Before | After | Observed plan change |
|---|---:|---:|---|
| Customer's recent orders | 12.635 ms | 0.121 ms | Parallel sequential scan to B-tree index scan |
| Rare array tag | 0.469 ms | 0.041 ms | Sequential scan to GIN bitmap scan |
| Rare JSONB attribute | 0.572 ms | 0.051 ms | Sequential scan to GIN bitmap scan |

These are single-run observations, not hardware-independent guarantees. The
unindexed order query scanned all 300,003 orders but took 12.635 ms on this
host, rather than the hundreds of milliseconds suggested as a target in the
assignment. The plan does show a clear scan change and a much lower measured
time after indexing. The GIN queries use a smaller product table, so their
results are useful as index demonstrations but should not be read as a
large-catalog benchmark. Indexes consume storage and add write/update cost,
particularly the GIN indexes, in exchange for faster selective reads.

### Optional bonus: Citus distribution

Citus is an extension that distributes PostgreSQL tables across worker
servers. This bonus compares the same order-line aggregation on the existing
single-node PostgreSQL database and on a Citus copy distributed by `order_id`.
The query sums each order's line totals and returns the 20 largest orders.
With one worker on the same machine, this is a demonstration of distributed
query planning, not a scale-out performance claim; Citus can be slower because
of coordination and network overhead.

The benchmark does not change the main `shop` schema. It exports the existing
`order_item` rows and loads a separate `benchmark_order_item` table on the
Citus coordinator. That copy retains the primary key `(order_id, product_id)`
and the positive-value checks, with `order_id` as its distribution key. It
does not copy the foreign keys or the total/audit trigger. Foreign keys on
Citus tables require compatible distribution keys or replicated reference
tables; the order-total/audit trigger would also need special handling on
distributed shards. The comparison is read-only and measures only this
aggregation, leaving the production schema unchanged.

Run the optional benchmark with Docker Compose; its profile starts one Citus
coordinator and one worker and leaves the regular PostgreSQL service intact:

```text
docker compose --profile citus run --rm citus-benchmark
```

The script loads a matching snapshot, checks row counts, runs two warm-ups and
seven alternating measured runs per database, then reports median times.
Detailed `EXPLAIN (ANALYZE, BUFFERS)` plans and the run results are written to
`tuning/citus/single_node_plan.json`, `tuning/citus/citus_plan.json`, and
`tuning/citus/results.json`. The Citus service is local to this Docker
environment; timing differences depend on its CPU, memory, storage, and cache.
In the recorded run, both databases held 900,005 order items, and the top-20
results matched. With PostgreSQL 16.16 and Citus 12.1-1, the median was
460.837 ms on single-node PostgreSQL and 149.381 ms on Citus (about 3.08x
faster in this run). The Citus plan used 32 shard tasks on a single worker.
These warm-cache, same-host results show this query benefited from the
distributed plan here; they do not prove that adding workers or using
separate hardware will produce the same speed-up.

Stop just the optional Citus services when finished:

```text
docker compose --profile citus stop citus-coordinator citus-worker
```

## Rebuild and run

From the repository root, start the services. The sync job waits for both
databases to become healthy, then exports and imports the current snapshot:

```text
docker compose up -d --build
docker compose logs -f neo4j-sync
```

PostgreSQL is available on port `5432`; Neo4j Browser is on `http://localhost:7474`
and Bolt is on port `7687`. The local Neo4j login is `neo4j` /
`neo4j-password`.

To rerun the snapshot sync after changing PostgreSQL data:

```text
docker compose run --rm neo4j-sync
```

Run the five graph queries:

```text
docker compose exec -T neo4j cypher-shell -u neo4j -p neo4j-password -f /var/lib/neo4j/import/queries.cypher
```

Run the PostgreSQL trigger and role/RLS checks (they roll back test data):

```text
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/trigger_test.sql
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/rls_test.sql
```

Checkout demo as the application role:

```text
docker compose exec -it postgres psql -U app -d shop
```

Then in `psql`:

```sql
BEGIN;
SET ROLE app_write;
SET app.customer_id = '1';
CALL sp_place_order(1, '[{"product_id":1,"qty":1}]', NULL);
COMMIT;
```

For a concurrent stock check, use two sessions to order quantity 30 of
reference product 1, which starts with 50 units. Leave the first transaction
uncommitted, start the second checkout, then commit the first; the second
checkout should wait for the row lock and fail for insufficient stock.

Capture tuning plans before and after the indexes, from the repository root:

```text
docker compose down -v
docker compose up -d --wait postgres
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/test_queries.sql > tuning/before.txt
docker compose cp 06_tuning_indexes.sql postgres:/tmp/06_tuning_indexes.sql
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U app -d shop -f /tmp/06_tuning_indexes.sql
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/test_queries.sql > tuning/after.txt
```

Reset both databases and rerun their initialization scripts with:

```text
docker compose down -v
docker compose up -d
```

The reset removes persistent PostgreSQL and Neo4j data. The sync job
automatically rebuilds the Neo4j projection after startup.
