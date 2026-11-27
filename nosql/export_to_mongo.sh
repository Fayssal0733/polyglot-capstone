#!/usr/bin/env bash
set -euo pipefail

OUT="$(dirname "$0")/products.jsonl"

docker compose exec -T postgres psql -U app -d shop -t -A -c "
SELECT json_build_object(
  '_id',           p.product_id,
  'pg_product_id', p.product_id,
  'sku',           p.sku,
  'name',          p.name,
  'price',         p.price,
  'category', json_build_object(
      'id',   c.category_id,
      'name', c.name,
      'path', ARRAY(SELECT name FROM category WHERE category_id IN (c.category_id, c.parent_id))
  ),
  'tags',       p.tags,
  'attributes', p.specs,
  'rating_avg', COALESCE(r.avg, 0),
  'rating_count', COALESCE(r.n, 0),
  'reviews_recent', COALESCE(r.recent, '[]'::json)
)
FROM product p
JOIN category c ON c.category_id = p.category_id
LEFT JOIN LATERAL (
  SELECT round(avg(rating)::numeric,2) AS avg,
         count(*) AS n,
         (SELECT json_agg(x) FROM (
            SELECT customer_id, rating, body, created_at AS at
              FROM review WHERE product_id = p.product_id
             ORDER BY created_at DESC LIMIT 3) x) AS recent
    FROM review WHERE product_id = p.product_id
) r ON true
WHERE p.is_active;
" > "$OUT"

docker compose exec -T mongo mongosh "mongodb://root:root@localhost:27017/shop?authSource=admin" \
  --quiet --eval "db.products.deleteMany({})"

docker compose cp "$OUT" mongo:/tmp/products.jsonl
docker compose exec -T mongo mongoimport \
  -u root -p root --authenticationDatabase admin \
  -d shop -c products --file /tmp/products.jsonl

docker compose exec -T mongo mongosh \
  "mongodb://root:root@localhost:27017/shop?authSource=admin" --quiet --eval '
    db.products.createIndex({ tags: 1 });
    db.products.createIndex({ "category.path": 1, price: 1 });
    db.products.createIndex({ rating_avg: -1 });
    print("products: " + db.products.countDocuments());
'