CREATE CONSTRAINT customer_id IF NOT EXISTS
FOR (n:Customer) REQUIRE n.id IS UNIQUE;
CREATE CONSTRAINT category_id IF NOT EXISTS
FOR (n:Category) REQUIRE n.id IS UNIQUE;
CREATE CONSTRAINT product_id IF NOT EXISTS
FOR (n:Product) REQUIRE n.id IS UNIQUE;
CREATE CONSTRAINT order_id IF NOT EXISTS
FOR (n:Order) REQUIRE n.id IS UNIQUE;

LOAD CSV WITH HEADERS FROM 'file:///customers.csv' AS row
CALL {
  WITH row
  MERGE (c:Customer {id: toInteger(row.customer_id)})
  SET c.email = row.email, c.name = row.full_name
} IN TRANSACTIONS OF 10000 ROWS;

LOAD CSV WITH HEADERS FROM 'file:///categories.csv' AS row
CALL {
  WITH row
  MERGE (c:Category {id: toInteger(row.category_id)})
  SET c.name = row.name
  FOREACH (_ IN CASE
    WHEN row.parent_id IS NULL OR row.parent_id = '' THEN []
    ELSE [1]
  END |
    MERGE (parent:Category {id: toInteger(row.parent_id)})
    MERGE (c)-[:CHILD_OF]->(parent)
  )
} IN TRANSACTIONS OF 10000 ROWS;

LOAD CSV WITH HEADERS FROM 'file:///products.csv' AS row
CALL {
  WITH row
  MERGE (p:Product {id: toInteger(row.product_id)})
  SET p.sku = row.sku, p.name = row.name,
      p.price_cents = toInteger(row.price_cents),
      p.is_active = toBoolean(row.is_active)
  WITH p, row
  MATCH (c:Category {id: toInteger(row.category_id)})
  MERGE (p)-[:IN_CATEGORY]->(c)
} IN TRANSACTIONS OF 10000 ROWS;

LOAD CSV WITH HEADERS FROM 'file:///orders.csv' AS row
CALL {
  WITH row
  MERGE (o:Order {id: toInteger(row.order_id)})
  SET o.status = row.status
  WITH o, row
  MATCH (c:Customer {id: toInteger(row.customer_id)})
  MERGE (c)-[:PLACED]->(o)
} IN TRANSACTIONS OF 10000 ROWS;

LOAD CSV WITH HEADERS FROM 'file:///order_items.csv' AS row
CALL {
  WITH row
  MATCH (o:Order {id: toInteger(row.order_id)})
  MATCH (p:Product {id: toInteger(row.product_id)})
  MERGE (o)-[item:CONTAINS]->(p)
  SET item.qty = toInteger(row.qty),
      item.unit_price_cents = toInteger(row.unit_price_cents)
} IN TRANSACTIONS OF 10000 ROWS;
