// 1. Products frequently bought with product 1 (co-purchase recommendations).
MATCH (target:Product {id: 1})<-[:CONTAINS]-(o:Order)-[:CONTAINS]->(p:Product)
WHERE p <> target AND p.is_active = true
  AND o.status IN ['placed', 'paid', 'shipped']
WITH p, count(DISTINCT o) AS co_purchase_orders
RETURN p.id AS product_id, p.name AS product,
       co_purchase_orders
ORDER BY co_purchase_orders DESC, product_id
LIMIT 10;

// 2. Order history for customer 1 (latest order IDs first).
MATCH (:Customer {id: 1})-[:PLACED]->(o:Order)
OPTIONAL MATCH (o)-[item:CONTAINS]->(p:Product)
RETURN o.id AS order_id, o.status AS status,
       collect({product: p.name, quantity: item.qty}) AS items
ORDER BY order_id DESC
LIMIT 20;

// 3. Best-selling products by units in placed, paid, or shipped orders.
MATCH (o:Order)-[item:CONTAINS]->(p:Product)
WHERE o.status IN ['placed', 'paid', 'shipped']
RETURN p.id AS product_id, p.name AS product, sum(item.qty) AS units_sold
ORDER BY units_sold DESC, product_id
LIMIT 10;

// 4. Revenue and units by category.
MATCH (o:Order)-[item:CONTAINS]->(p:Product)-[:IN_CATEGORY]->(c:Category)
WHERE o.status IN ['placed', 'paid', 'shipped']
RETURN c.name AS category, sum(item.qty) AS units_sold,
       toFloat(sum(item.qty * item.unit_price_cents)) / 100.0 AS revenue
ORDER BY revenue DESC;

// 5. Browse a category and its descendants.
MATCH (c:Category {name: 'Audio'})<-[:CHILD_OF*0..]-(descendant:Category)
MATCH (p:Product)-[:IN_CATEGORY]->(descendant)
WHERE p.is_active = true
RETURN DISTINCT descendant.name AS category, p.name AS product,
       toFloat(p.price_cents) / 100.0 AS price
ORDER BY category, price
LIMIT 25;
