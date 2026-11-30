#!/bin/sh
set -eu

python3 /workspace/neo4j/export_to_neo4j.py
cypher-shell \
  -a bolt://neo4j:7687 \
  -u "$NEO4J_USER" \
  -p "$NEO4J_PASSWORD" \
  -f /workspace/neo4j/import/import.cypher
