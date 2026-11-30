#!/usr/bin/env python3
"""Export PostgreSQL tables as Neo4j LOAD CSV files."""

from pathlib import Path
import os
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent.parent
IMPORT_DIR = ROOT / "neo4j" / "import"
PG_HOST = os.environ.get("PGHOST")
EXPORTS = {
    "customers.csv": """
        SELECT customer_id, email, full_name
          FROM customer
         ORDER BY customer_id
    """,
    "categories.csv": """
        SELECT category_id, name, COALESCE(parent_id::text, '') AS parent_id
          FROM category
         ORDER BY category_id
    """,
    "products.csv": """
        SELECT product_id, sku, name,
               round(price * 100)::bigint AS price_cents, category_id,
               CASE WHEN is_active THEN 'true' ELSE 'false' END AS is_active
          FROM product
         ORDER BY product_id
    """,
    "orders.csv": """
        SELECT order_id, customer_id, status
          FROM shop_order
         ORDER BY order_id
    """,
    "order_items.csv": """
        SELECT order_id, product_id, qty,
               round(unit_price * 100)::bigint AS unit_price_cents
          FROM order_item
         ORDER BY order_id, product_id
    """,
}


def main():
    IMPORT_DIR.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="neo4j-export-", dir=IMPORT_DIR) as temp:
        temp_dir = Path(temp)
        for filename, query in EXPORTS.items():
            command = (
                "COPY (" + query + ") TO STDOUT WITH CSV HEADER"
            )
            if PG_HOST:
                psql = [
                    "psql",
                    "-h",
                    PG_HOST,
                    "-p",
                    os.environ.get("PGPORT", "5432"),
                    "-U",
                    os.environ.get("PGUSER", "app"),
                    "-d",
                    os.environ.get("PGDATABASE", "shop"),
                ]
            else:
                psql = [
                    "docker",
                    "compose",
                    "exec",
                    "-T",
                    "postgres",
                    "psql",
                    "-U",
                    "app",
                    "-d",
                    "shop",
                ]
            with (temp_dir / filename).open("wb") as output:
                subprocess.run(
                    psql + ["-q", "-v", "ON_ERROR_STOP=1", "-c", command],
                    cwd=ROOT,
                    stdout=output,
                    check=True,
                )

        for filename in EXPORTS:
            (temp_dir / filename).replace(IMPORT_DIR / filename)

    print("Exported PostgreSQL customers, catalog, orders, and order items.")


if __name__ == "__main__":
    main()
