#!/usr/bin/env python3
"""Compare one local PostgreSQL aggregate with its Citus-distributed copy."""

import json
import os
from pathlib import Path
import statistics
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent
QUERY = """
SELECT order_id, SUM(qty * unit_price) AS order_total
  FROM public.order_item
 GROUP BY order_id
  ORDER BY order_total DESC, order_id
 LIMIT 20
"""
CITUS_QUERY = QUERY.replace(
    "public.order_item", "public.benchmark_order_item"
)
WARMUP_RUNS = 2
MEASURED_RUNS = 7


def connection_args(prefix):
    return [
        "-h", os.environ[f"{prefix}_PGHOST"],
        "-p", os.environ[f"{prefix}_PGPORT"],
        "-U", os.environ[f"{prefix}_PGUSER"],
        "-d", os.environ[f"{prefix}_PGDATABASE"],
    ]


def psql(prefix, *args, sql=None, file=None):
    command = ["psql", "-X", "-v", "ON_ERROR_STOP=1", "-q"]
    command += connection_args(prefix)
    if file:
        command += ["-f", file]
    elif sql is not None:
        command += ["-c", sql]
    else:
        raise ValueError("Provide SQL or a SQL file")

    env = os.environ.copy()
    env["PGPASSWORD"] = os.environ[f"{prefix}_PGPASSWORD"]
    try:
        result = subprocess.run(
            command + list(args),
            check=True,
            capture_output=True,
            text=True,
            env=env,
        )
    except subprocess.CalledProcessError as error:
        details = (error.stderr or error.stdout or "").strip()
        raise RuntimeError(f"psql failed: {details}") from error
    return result.stdout.strip()


def count_rows(prefix, table):
    return int(psql(prefix, "-At", sql=f"SELECT count(*) FROM {table}"))


def explain(prefix, query):
    output = psql(
        prefix,
        "-At",
        sql=f"EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) {query}",
    )
    return json.loads(output)[0]


def execution_time(prefix, query):
    return explain(prefix, query)["Execution Time"]


def top_orders(prefix, query):
    output = psql(
        prefix,
        "-At",
        "-F",
        "\t",
        sql=query,
    )
    return output.splitlines()


def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="citus-benchmark-") as temp:
        csv_path = Path(temp) / "order_item.csv"
        export = (
            "\\copy (SELECT order_id, product_id, qty, unit_price "
            "FROM order_item ORDER BY order_id, product_id) "
            f"TO '{csv_path.as_posix()}' WITH (FORMAT csv, HEADER true)"
        )
        psql("SOURCE", sql=export)

        psql(
            "CITUS",
            file="/tuning/citus/setup.sql",
        )
        load = (
            "\\copy public.benchmark_order_item "
            "(order_id, product_id, qty, unit_price) "
            f"FROM '{csv_path.as_posix()}' WITH (FORMAT csv, HEADER true)"
        )
        psql("CITUS", sql=load)

        source_rows = count_rows("SOURCE", "public.order_item")
        citus_rows = count_rows("CITUS", "public.benchmark_order_item")
        if source_rows != citus_rows:
            raise RuntimeError(
                f"Row-count mismatch: PostgreSQL={source_rows}, Citus={citus_rows}"
            )

        psql("SOURCE", sql="ANALYZE public.order_item")
        psql("CITUS", sql="ANALYZE public.benchmark_order_item")

        single_top_orders = top_orders("SOURCE", QUERY)
        citus_top_orders = top_orders("CITUS", CITUS_QUERY)
        if single_top_orders != citus_top_orders:
            raise RuntimeError("The top-20 results differ between databases")

        for _ in range(WARMUP_RUNS):
            execution_time("SOURCE", QUERY)
            execution_time("CITUS", CITUS_QUERY)

        samples = {"single_node_ms": [], "citus_ms": []}
        for run in range(MEASURED_RUNS):
            order = (
                [("SOURCE", QUERY, "single_node_ms"),
                 ("CITUS", CITUS_QUERY, "citus_ms")]
                if run % 2 == 0 else
                [("CITUS", CITUS_QUERY, "citus_ms"),
                 ("SOURCE", QUERY, "single_node_ms")]
            )
            for prefix, query, key in order:
                samples[key].append(execution_time(prefix, query))

        single_plan = explain("SOURCE", QUERY)
        citus_plan = explain("CITUS", CITUS_QUERY)
        single_path = ROOT / "single_node_plan.json"
        citus_path = ROOT / "citus_plan.json"
        results_path = ROOT / "results.json"
        single_path.write_text(json.dumps(single_plan, indent=2) + "\n")
        citus_path.write_text(json.dumps(citus_plan, indent=2) + "\n")

        results = {
            "query": "Top 20 orders by SUM(qty * unit_price)",
            "order_item_rows": source_rows,
            "top_20_results_match": True,
            "postgres_version": psql("SOURCE", "-At", sql="SHOW server_version"),
            "citus_version": psql(
                "CITUS",
                "-At",
                sql="SELECT extversion FROM pg_extension WHERE extname = 'citus'",
            ),
            "warmup_runs_per_database": WARMUP_RUNS,
            "measured_runs_per_database": MEASURED_RUNS,
            "single_node": {
                "runs_ms": samples["single_node_ms"],
                "median_ms": statistics.median(samples["single_node_ms"]),
                "plan_file": single_path.name,
            },
            "citus": {
                "runs_ms": samples["citus_ms"],
                "median_ms": statistics.median(samples["citus_ms"]),
                "plan_file": citus_path.name,
            },
        }
        results_path.write_text(json.dumps(results, indent=2) + "\n")

        print(f"Compared {source_rows:,} order_item rows.")
        print(
            "Single-node PostgreSQL median: "
            f"{results['single_node']['median_ms']:.3f} ms"
        )
        print(
            "Citus (one coordinator, one worker) median: "
            f"{results['citus']['median_ms']:.3f} ms"
        )
        print(f"Results: {results_path}")
        print(f"Plans: {single_path}, {citus_path}")


if __name__ == "__main__":
    main()
