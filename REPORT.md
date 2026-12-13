# Polyglot Persistence Capstone

## E-commerce order and recommendation system

**Course:** Advanced Databases (UEF11)  
**Institution:** Université Constantine 2  
**Academic year:** 2026/2027  
**Project domain:** E-commerce  
**Database engines:** PostgreSQL and Neo4j

> This report describes the design and the current repository. The performance
> figures below come from a fresh PostgreSQL volume initialized with the
> repository scripts. The full before-and-after plan output is included in
> `tuning/before.txt` and `tuning/after.txt`.

## Contents

1. [Summary](#1-summary)
2. [Domain and system design](#2-domain-and-system-design)
3. [PostgreSQL data model](#3-postgresql-data-model)
4. [Object-relational design choices](#4-object-relational-design-choices)
5. [Business logic and safe checkout](#5-business-logic-and-safe-checkout)
6. [Security model](#6-security-model)
7. [Neo4j recommendation graph](#7-neo4j-recommendation-graph)
8. [Performance study](#8-performance-study)
9. [Rebuild, checks, and demonstration](#9-rebuild-checks-and-demonstration)
10. [Limits and next improvements](#10-limits-and-next-improvements)
11. [Requirements checklist](#11-requirements-checklist)

## 1. Summary

This project models a small online shop. Customers browse products, place
orders, pay, and leave reviews. The system uses two database engines because
the main workloads are different.

PostgreSQL is the source of truth. It stores customers, products, stock,
orders, payments, and reviews. It also checks important rules. In particular,
checkout validates the request, locks the required stock rows, reduces stock,
and creates an order in one database transaction.

Neo4j is a rebuildable graph projection of selected PostgreSQL data. It links
customers to orders, orders to products, and products to categories. This
graph makes the “bought together” access pattern direct: start from one
product, find orders containing it, then find other products in those orders.
The graph is not used to accept orders or control stock.

The database contains a hand-written reference dataset and scripts that
generate about 300,000 orders and 900,000 order lines. A tuning script adds a
B-tree index for customer order history and GIN indexes for product tags and
JSONB specifications. The README and this report summarize the measured
before-and-after times, and the raw plan outputs are included in the repository.

The design keeps the parts that need transactional consistency in
PostgreSQL. Neo4j can be reloaded from PostgreSQL when the source data changes.
This is a simple choice for a teaching project, but it means the graph may be
behind the live database until the next export and import.

## 2. Domain and system design

### 2.1 Domain and workload

An online shop has two kinds of work. The first is transactional: check stock,
create an order, keep its lines and total consistent, and make sure two
customers cannot buy the same final item. The second is exploratory: find
products that customers often buy together, browse a category tree, and
summarize sales.

PostgreSQL handles the transactional work. It has foreign keys and
constraints for the data, and a procedure for checkout. Neo4j handles the
product relationship questions. The system is small enough to run in Docker
and uses generated data so the tuning study does not depend on an external
dataset.

### 2.2 Component diagram

```mermaid
flowchart LR
    Buyer[Shop user] --> Checkout[Checkout operation]
    Checkout --> PG[(PostgreSQL)]
    PG --> Sync[Compose sync job]
    Sync -->|CSV export and LOAD CSV| Graph[(Neo4j)]
    Graph --> Recs[Co-purchase suggestions]
    Graph --> Browse[Category and sales queries]
```

PostgreSQL is authoritative for customer, product, inventory, order, payment,
and review records. The Compose sync job runs the exporter and copies
customer, category, product, order, and order-line fields into CSV files. The
Neo4j import uses the PostgreSQL IDs, so each graph node can be traced back to
its source row.

### 2.3 Data flow and consistency

Checkout writes only to PostgreSQL. The Compose sync job exports and imports a
snapshot after the database services become healthy. This keeps the checkout
transaction small and avoids trying to commit one order across two database
engines.

The two engines do not share a transaction. If a new order is committed in
PostgreSQL, the graph will not show it until the projection is refreshed by
rerunning the sync job.
Also, the current exporter runs a separate query for each CSV file. For a
strictly consistent graph snapshot, writes should be paused while all files
are exported, or the exporter should be changed to use a shared database
snapshot. The README documents this limitation.

## 3. PostgreSQL data model

The schema is in `db/01_schema.sql`. It has eleven tables, with a clear role
for each:

| Table | Purpose and main integrity rules |
|---|---|
| `category` | Product category tree. `parent_id` points to another category; names are unique. |
| `customer` | Customer identity and address. Email is unique and checked; phone has a format check. |
| `product` | Product details and category. SKU is unique; price must be positive; tags and specifications hold flexible attributes. |
| `inventory` | One stock row per product. The product ID is both a primary key and a foreign key; quantity cannot be negative. |
| `shop_order` | Order header, customer, status, timestamps, and derived total. Status is restricted to known values. |
| `order_item` | Products and quantities within an order. The order/product pair is the primary key; quantity and unit price must be positive. |
| `payment` | Payment amount, method, status, and order reference. Amount must be positive and method/status values are checked. |
| `card_payment` | Card-specific details for a payment. Its payment ID is also a foreign key. |
| `wallet_payment` | Wallet provider and transaction reference. The reference is unique. |
| `review` | Customer rating and text for a product. Rating is from 1 to 5; a customer can review a product once. |
| `audit_log` | Records changes to order items, including operation, row data, and time. |

Primary keys identify rows. Foreign keys stop orders, lines, payments, reviews,
and inventory from pointing at missing parent records. `CHECK` constraints
enforce valid status, positive prices and quantities, non-negative stock, and
valid ratings. Unique constraints protect emails, SKUs, payment references,
and the customer/product review pair.

### 3.1 ER diagram

The diagram shows the PostgreSQL tables and their foreign-key relationships.
`PK` means primary key, `FK` means foreign key, and `UK` means unique key.
`customer.address` uses the `addr_type` composite. `audit_log` is intentionally
not connected: it stores generic table and row information rather than a
foreign key to one particular business table.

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

The design separates repeating groups into their own tables. An order can
have many order lines, and a customer can have many orders. A product belongs
to one category, while a category may have a parent category. Payment
information is split between a common payment row and method-specific detail
tables. These choices keep the main business facts in separate relations and
support the assignment’s normalized relational model.

`shop_order.total` is a stored summary derived from its order lines. It is
maintained by a trigger rather than calculated on every order read. This is a
deliberate trade-off: reads are simpler, but every line change must keep the
summary accurate. The trigger recalculates the total after line inserts,
updates, moves, and deletes. The bulk data loader disables that trigger during
the large import and recomputes totals once afterward.

## 4. Object-relational design choices

### 4.1 Composite address

The `addr_type` composite groups street, city, postal code, and country into
one customer address value. It is used in the customer table and in both the
reference and generated data. This shows a PostgreSQL composite type where
those fields are normally read and written as one address.

### 4.2 Array and JSONB attributes

`product.tags` is a PostgreSQL text array. A product can have several labels,
such as `sale`, `audio`, or `new`, without a separate row for every simple
tag. `product.specs` is JSONB for attributes whose names and shapes differ
between product types, such as color, storage size, or page count.

These are not used in place of relational keys. Product category, inventory,
order lines, payments, and reviews remain relational because they have
important links, rules, and queries. The array and JSONB fields are used only
for product attributes that benefit from flexible storage.

### 4.3 Payment inheritance decision

The project does not use PostgreSQL table inheritance for payment methods.
PostgreSQL inheritance does not enforce primary-key uniqueness across a
parent and its child tables. Instead, each card or wallet detail row uses
`payment_id` as both its primary key and a foreign key to `payment`. This
makes the relationship explicit and prevents an orphaned detail row.

This design does not by itself enforce that a `card_payment` row belongs only
to a payment whose method is `card`; that extra cross-table rule would need
additional database logic if the system grew. The current schema demonstrates
the safer key and foreign-key structure without adding that extra rule.

## 5. Business logic and safe checkout

The business logic is in `db/02_logic.sql`.

### 5.1 Functions, trigger, and procedure

The project defines `fn_order_total`, which calculates an order total from
its lines, and `fn_available_stock`, which returns the available quantity for
a product. The order-item trigger function recalculates affected order totals
and writes an audit record. It handles inserts, deletes, ordinary updates,
and moving a line from one order to another.

`sp_place_order` is the checkout operation. It checks that the session’s
`app.customer_id` matches the requested customer, and checks that the item
input is a non-empty JSON array of positive product IDs and quantities. It
combines repeated product IDs, then handles products in ascending ID order.
For each product, it locks the inventory row, checks stock, reduces stock,
and adds an order line at the current product price. If all items are
available, it marks the new order as placed.

### 5.2 Concurrency problem and protection

Without a lock, two checkouts can both read the same stock value before
either writes its change. For example, if only 30 units remain and two
customers each request 20, both could read 30 and both might continue. That
would allow the system to sell more items than it has. This is an overselling
race, caused by concurrent read and update operations.

The procedure uses `SELECT ... FOR UPDATE` on each inventory row. The first
transaction to lock a product can check and reduce its stock. A second
transaction that needs the same product waits. After the first transaction
commits, the second checks the new quantity and fails if there is not enough
stock. The table also has `CHECK (qty >= 0)` as a final database guard.

Products are processed in ascending ID order. If two checkouts contain
multiple products, using the same lock order reduces the chance of a
deadlock. Under PostgreSQL’s default `READ COMMITTED` isolation level, these
row locks prevent the overselling race for this operation. Any error aborts
the checkout transaction, so the partial order and stock changes are rolled
back together.

The repository includes a single-session test of successful checkout and
failure rollback, and README instructions for a two-session concurrency
demonstration. A repeatable automated concurrency test would make the
protection easier to verify.

### 5.3 View and materialized view

The regular view, `v_order_summary`, joins each order to its customer and
order lines. It provides the order ID, customer name, status, total, creation
time, and number of line items in one query. Because it is a view, PostgreSQL
reads the current underlying tables whenever the view is queried; it does not
store a separate copy of the results.

The materialized view, `mv_product_sales`, summarizes units sold and sales
revenue for each product, using only orders with the status `placed`, `paid`,
or `shipped`. It is stored as a result set, so reading the summary avoids
repeating the aggregation over all order lines each time. A unique index on
`product_id` identifies each product row in the materialized view.

Unlike the regular view, the materialized view is not updated automatically
when orders change. The reference seed and volume script refresh it after
loading data. After later order changes, it can be stale until
`REFRESH MATERIALIZED VIEW mv_product_sales` is run. This is a deliberate
trade-off: summary reads are faster, but refresh work and freshness must be
managed.

## 6. Security model

The security setup is in `db/03_security.sql`. It creates three non-login
roles:

| Role | Intended use | Main permissions |
|---|---|---|
| `app_read` | Read application data | SELECT access, filtered by row-level security on orders and order items. |
| `app_write` | Application operations | Inherits `app_read`; can execute checkout and has limited insert permissions for selected business tables. |
| `admin` | Administrative tasks | Full table permissions and policies that allow access to all order and order-item rows. |

The checkout procedure is `SECURITY DEFINER`, so the application role can
request checkout without direct permission to update inventory or insert
order lines. The procedure and trigger use a restricted search path and
qualified table names. Public execution is revoked for the procedure, and
the trigger function is not available for direct execution.

Row-level security is enabled for `shop_order` and `order_item`. The
`app_read` and `app_write` policies show only rows whose customer matches
`app.customer_id`. If the setting is missing, the comparison does not match
and the user sees no rows. The admin policies allow the `admin` role to
manage these tables.

The Docker bootstrap database user is privileged, so the SQL test scripts use
`SET ROLE` to exercise the application roles. The customer ID setting is
trusted application context, not proof of identity. A real application must
set it only after authenticating the customer. The current project focuses
on database role and RLS behavior rather than implementing a login service.

`tuning/rls_test.sql` checks a known customer, an unknown customer, an unset
customer context, a successful checkout, and a failed checkout that should
not leave stock changes or an extra order behind. `tuning/trigger_test.sql`
checks trigger behavior for an insert, a move/update, and a delete.

## 7. Neo4j recommendation graph

### 7.1 Graph model

Neo4j holds a graph projection of the same shop domain:

```text
(Customer)-[:PLACED]->(Order)-[:CONTAINS {qty, unit_price_cents}]->(Product)
(Product)-[:IN_CATEGORY]->(Category)-[:CHILD_OF]->(Category)
```

Customer, order, product, and category nodes use their PostgreSQL IDs as
stable unique IDs. Order lines become `CONTAINS` relationships with quantity
and unit price in cents. The product price is also stored in cents to avoid
floating-point rounding for money. Category hierarchy is represented with
`CHILD_OF` links.

### 7.2 Why use a graph for this slice?

The chosen graph workload is product co-purchase recommendations. The query
starts from a product, follows relationships to orders that contain it, then
follows those orders to other products. It counts how often each other
product appears and ranks the results. Category browsing also follows the
category hierarchy.

Neo4j fits this access pattern because the relationships are part of the
stored model. A recommendation query can express the path directly, and
relationships can be followed from one node to the next. In a relational
database, the same result is possible, but it requires joining order lines
back to themselves through matching orders, then grouping and ranking. At
larger scale, this kind of relationship traversal is a natural graph
workload.

The graph does not replace the transactional database. PostgreSQL remains
better suited to enforcing foreign keys, updating stock, and committing an
order atomically. Keeping the recommendation graph in PostgreSQL would avoid
copying data and synchronization, but the graph traversal would be expressed
as repeated joins and would not benefit from Neo4j’s native relationship
model. The cost of the graph choice is that the projection can be stale and
must be reloaded after source changes.

### 7.3 Export, import, and queries

The `neo4j-sync` Compose service runs `neo4j/export_to_neo4j.py` and imports
the CSV files from PostgreSQL. The Cypher script creates uniqueness
constraints and uses `MERGE` for nodes and relationships. This means rerunning
the sync updates existing graph records instead of adding duplicate nodes and
edges. Import batches are limited to 10,000 rows.

The repository contains an exported CSV snapshot for the current seed and
volume dataset: 10,003 customers, 5 categories, 2,005 products, 300,003
orders, and 900,005 order lines. These files are import inputs, not a
separate source of truth. The sync job refreshes them after stack startup; run
`docker compose run --rm neo4j-sync` after later PostgreSQL changes. The
customer order-history query sorts by
descending order ID; it does not sort by `created_at`, so it should not be
treated as a strict chronological history.

The query file contains five useful examples:

1. Recommend other products commonly found in orders with a selected product.
2. Show a customer’s orders, ordered by order ID, and their line items.
3. Rank best-selling products by total units.
4. Sum units and revenue for each category.
5. Browse products in a category and its descendants.

Together, these queries cover recommendation, order lookup, sales
aggregation, and category traversal. The graph data is exported from the
same PostgreSQL domain; no separate invented dataset is used.

## 8. Performance study

### 8.1 Data volume

The reference seed makes the data easy to understand. The volume script then
adds approximately 10,000 customers, 2,000 products, 300,000 orders, three
order lines per generated order, and up to 40,000 reviews. This gives
PostgreSQL enough order rows for a customer-history query to benefit from an
index.

The generated order-item rows are loaded in bulk with the total-maintenance
trigger disabled, then the order totals are recalculated once. The script
refreshes the product sales materialized view and runs `ANALYZE` so the
planner can use current table statistics.

### 8.2 Queries and indexes

The study in `tuning/test_queries.sql` measures three reads:

| Query | Data access | Index added |
|---|---|---|
| Recent orders for customer 42 | Filter by customer and sort newest first | B-tree on `(customer_id, created_at DESC)` |
| Products with the rare `rare` tag | Array containment search | GIN on `product.tags` |
| Products with JSONB attribute `rare: true` | JSONB containment search | GIN on `product.specs` using `jsonb_path_ops` |

The tests use `EXPLAIN (ANALYZE, BUFFERS)`. This reports the plan actually
chosen by PostgreSQL, measured execution time, and buffer activity. The
index script runs `ANALYZE` after creating the indexes.

### 8.3 Recorded results

The following values are recorded in the project README from one Docker run:

| Query | Before | After | Recorded plan change | Approximate speed-up |
|---|---:|---:|---|---:|
| Customer’s recent orders | 12.635 ms | 0.121 ms | Parallel sequential scan to B-tree index scan | 104.4× |
| Rare array tag | 0.469 ms | 0.041 ms | Sequential scan to GIN bitmap scan | 11.4× |
| Rare JSONB attribute | 0.572 ms | 0.051 ms | Sequential scan to GIN bitmap scan | 11.2× |

These times are observations from one run, not guarantees. They can change
with hardware, cache state, database statistics, and the exact generated
data. The clean baseline contained 300,003 orders, 900,005 order items, and
2,005 products. The order query scanned the full order table before indexing,
but its 12.635 ms execution time on this host was below the assignment's
suggested hundreds-of-milliseconds example. The plan change and after-time
are clear, but the result should be described as a measurable improvement,
not as a slow baseline.

The two GIN searches use a product table of about 2,000 rows. Their plans
changed from sequential scans to GIN bitmap scans and their measured
execution times fell in this run. This demonstrates that PostgreSQL selected
the GIN indexes for these selective searches, but it is not a large-catalog
benchmark. The raw plans are saved in `tuning/before.txt` and
`tuning/after.txt`, allowing a reviewer to check the plan nodes, buffers, and
execution times.

### 8.4 Index trade-off

Indexes use disk space. They also need to be updated when rows are inserted,
changed, or deleted. GIN indexes can add more write work than a simple
B-tree, especially when an indexed array or JSONB value changes. The project
accepts that added cost because the measured queries are selective reads.
The B-tree is targeted at a common order-history pattern, while the GIN
indexes support searches inside flexible product attributes.

### 8.5 Optional bonus: Citus distribution

Citus is a PostgreSQL extension for distributing tables across worker nodes.
The optional benchmark compares one aggregate query on the regular PostgreSQL
database with the same query on a Citus-distributed copy of the order lines.
It groups order lines by `order_id`, calculates each order's value from
`qty * unit_price`, and returns the 20 highest totals. The chosen distribution
key matches that grouping and keeps each order's lines together on one shard.

The benchmark uses a separate `benchmark_order_item` table on the Citus
coordinator. It retains the source table's `(order_id, product_id)` primary
key and positive-value checks. It intentionally does not copy the foreign
keys to orders and products, nor the trigger that updates order totals and
writes audit rows. Foreign keys on Citus tables require compatible distribution
keys or replicated reference tables; the total/audit trigger would need
special handling on distributed shards. The bonus therefore keeps a narrow,
read-only copy for this aggregate comparison and leaves the production
PostgreSQL schema as the source of truth for transactional behavior.

Run the experiment with:

```text
docker compose --profile citus run --rm citus-benchmark
```

The script copies the current order-line data, checks row counts, warms each
database twice, and alternates seven measured runs. It reports medians and
saves both `EXPLAIN (ANALYZE, BUFFERS)` plans and run details under
`tuning/citus/`. Because the coordinator and only worker share the same local
machine, this evaluates Citus overhead and plan behavior, not horizontal
scaling across independent hardware. Interpret the actual results for that
setup; do not assume distribution improves the measured latency.

In the recorded run, the source and Citus copy both contained 900,005 order
lines, and their top-20 results matched. With PostgreSQL 16.16 and Citus
12.1-1, median times were 460.837 ms for single-node PostgreSQL and 149.381 ms
for Citus, about 3.08x faster in this run. The Citus plan executed 32 shard
tasks on the one worker. These are warm-cache results from a single host; they
demonstrate this query's behavior in this setup, not a general scale-out
guarantee. The JSON files preserve the actual plans, seven measured timings
per database, and PostgreSQL/Citus versions.

## 9. Rebuild, checks, and demonstration

From the repository root, initialize the services:

```text
docker compose down -v
docker compose up -d --build
```

The first PostgreSQL startup runs the schema, logic, security, seed, and
volume SQL files from `db/`. The `neo4j-sync` service waits for PostgreSQL and
Neo4j health checks, then builds the graph projection. Follow its progress
with:

```text
docker compose logs -f neo4j-sync
```

To rerun the snapshot import after changing PostgreSQL data:

```text
docker compose run --rm neo4j-sync
```

Run the graph queries with:

```text
docker compose exec -T neo4j cypher-shell -u neo4j -p neo4j-password -f /var/lib/neo4j/import/queries.cypher
```

The Neo4j Browser is available at `http://localhost:7474`; its Bolt service
uses port `7687`. PostgreSQL uses port `5432`. The Compose file contains the
local development credentials, which should not be reused for a public
deployment.

Run the focused PostgreSQL checks:

```text
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/trigger_test.sql
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop -f /tuning/rls_test.sql
```

For a checkout demonstration, open a PostgreSQL session and run:

```sql
BEGIN;
SET ROLE app_write;
SET app.customer_id = '1';
CALL sp_place_order(1, '[{"product_id":1,"qty":1}]', NULL);
COMMIT;
```

For the concurrency demonstration, use two sessions to order 30 units of
reference product 1, which starts with 50. Leave the first checkout
uncommitted and begin the second. The second should wait for the stock lock.
After the first commits, the second should report insufficient stock. This
demonstrates that the database checks the current stock after waiting, rather
than accepting both checkouts based on an old value.

Capture the tuning plans by running the before commands before creating
indexes, and the after commands afterward:

```text
docker compose exec -T postgres psql -U app -d shop -f /tuning/test_queries.sql > tuning/before.txt
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U app -d shop < 06_tuning_indexes.sql
docker compose exec -T postgres psql -U app -d shop -f /tuning/test_queries.sql > tuning/after.txt
```

The index creation command should only be run after saving the baseline
plans. A clean rebuild removes the database volumes, so both databases start
empty and PostgreSQL runs its initialization scripts again. The Compose sync
job then rebuilds the Neo4j projection automatically.

## 10. Limits and next improvements

This project is a teaching system, not a production store. It has no user
interface, authentication service, payment gateway, or stock reservation
timeout. The session setting used by RLS is trusted context; it is not safe
to let an untrusted client choose another customer ID. A production
application would authenticate the customer and set the context in a
controlled database session.

The graph is a snapshot rather than a live synchronized store. A scheduled
incremental exporter or event-based update could reduce delay, but it would
also need a clear retry and failure strategy. For the current project, a
manual bulk refresh is easier to explain and rebuild.

The performance report should be strengthened by saving the raw plans,
including the plan output and execution environment. The two GIN searches use
a small product table compared with the order workload. A larger product
catalog or repeated controlled runs would make those results more useful.
The report should also state the machine and Docker resource limits used for
the final measurements.

The existing tests cover order-line total changes, RLS visibility, checkout
success, and rollback after insufficient stock. A scripted two-session test
would make the concurrency result repeatable. A full clean rebuild should
also be run before hand-in, followed by the checkout and recommendation demo.

## 11. Requirements checklist

| Requirement | Status in current repository |
|---|---|
| PostgreSQL schema with at least six tables, keys, and constraints | Present: eleven tables with primary keys, foreign keys, checks, and unique constraints. |
| Composite type and array/collection | Present: `addr_type` and `product.tags`. |
| Inheritance or reason for excluding it | Present: payment inheritance is rejected in favor of foreign-key-backed detail tables; document the uniqueness reason. |
| Two functions, trigger, and procedure | Present in `db/02_logic.sql`. |
| Transaction-safe operation and named anomaly | Locking implementation is present. The README/report should keep the explicit overselling explanation and `READ COMMITTED` statement prominent. |
| View and materialized view | Present: `v_order_summary` and `mv_product_sales`. |
| Roles, privileges, and row-level security | Present in `db/03_security.sql`; focused role/RLS tests are included. |
| Suitable native NoSQL model and five queries | Present: Neo4j graph import and five Cypher queries. |
| NoSQL justification | Partly present; this report explains the access pattern and trade-off. |
| Realistic PostgreSQL volume | Present: hundreds of thousands of generated orders and about 900,000 lines. |
| Three measured queries and appropriate indexes | Three queries, one B-tree and two GIN indexes were measured on a fresh dataset. Raw before/after plans are saved in `tuning/before.txt` and `tuning/after.txt`. |
| Index trade-off | Present: storage and write/update costs are discussed. |
| Code, seed scripts, and exact README commands | Present. A full clean rebuild should be demonstrated before submission. |
| Written report | This document is the written report; render it using the course’s required format and confirm its final page count. |
| Slide deck | Not included in the repository. |
| Live demo and individual defense preparation | The README describes the demo steps; actual rehearsal and member preparation happen outside the repository. |
| Optional Citus distribution bonus | Implemented as an opt-in benchmark using a separate distributed `order_item` copy; results and plans are recorded in `tuning/citus/`. |
