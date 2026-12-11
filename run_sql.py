"""Run the named SQL blocks in sql/ against MySQL and save each result to results/.

Every block in sql/02_checks.sql, sql/03_before_after.sql and sql/04_deep_dives.sql
starts with a line "-- @name <block>". This script splits the files on those lines,
runs each block in order, prints the result and writes it to results/<block>.csv.
Blocks that return no rows (CREATE TABLE ...) are run and skipped in the output.

Usage (from the repository root, after sql/01_create_and_load.sql):
    python run_sql.py                 # every block
    python run_sql.py kitbury_trend   # one or more blocks by name

Connection settings come from environment variables, with local defaults:
    MYSQL_HOST (127.0.0.1)  MYSQL_PORT (3306)  MYSQL_USER (root)  MYSQL_PASSWORD ('')
"""
import os
import re
import sys
from pathlib import Path

import pandas as pd
import pymysql

ROOT = Path(__file__).resolve().parent
SQL_FILES = ["02_checks.sql", "03_before_after.sql", "04_deep_dives.sql"]


def connect():
    return pymysql.connect(
        host=os.environ.get("MYSQL_HOST", "127.0.0.1"),
        port=int(os.environ.get("MYSQL_PORT", "3306")),
        user=os.environ.get("MYSQL_USER", "root"),
        password=os.environ.get("MYSQL_PASSWORD", ""),
        database="range_review",
        charset="utf8mb4",
    )


def load_blocks(files=SQL_FILES):
    """Return [(name, sql)] in file order. Text before the first @name is skipped."""
    blocks = []
    for f in files:
        text = (ROOT / "sql" / f).read_text(encoding="utf-8")
        parts = re.split(r"^-- @name\s+(\w+)\s*$", text, flags=re.M)
        for name, body in zip(parts[1::2], parts[2::2]):
            # keep the statements; drop comment lines and end-of-line comments
            # (no string literal in these files contains "--")
            lines = [re.sub(r"\s+--\s.*$", "", l) for l in body.splitlines()
                     if not l.strip().startswith("--")]
            blocks.append((name, "\n".join(lines).strip()))
    return blocks


def statements(sql):
    """Split a block on semicolons that end a line (no semicolons inside strings here)."""
    return [s.strip() for s in re.split(r";\s*$", sql, flags=re.M) if s.strip()]


def run_block(conn, sql):
    """Run every statement in a block; return the last result set as a DataFrame (or None)."""
    df = None
    with conn.cursor() as cur:
        for stmt in statements(sql):
            cur.execute(stmt)
            if cur.description:
                cols = [d[0] for d in cur.description]
                df = pd.DataFrame(cur.fetchall(), columns=cols)
    conn.commit()
    return df


def run_all(names=None, save=True, echo=True):
    out = {}
    (ROOT / "results").mkdir(exist_ok=True)
    conn = connect()
    try:
        for name, sql in load_blocks():
            if names and name not in names:
                continue
            df = run_block(conn, sql)
            if df is None:
                if echo:
                    print(f"-- {name}: done (no result set)\n")
                continue
            # MySQL DECIMAL arrives as Python Decimal: keep exact values, store as float
            for c in df.columns:
                if df[c].map(lambda v: type(v).__name__).eq("Decimal").any():
                    df[c] = df[c].astype(float)
            out[name] = df
            if save:
                df.to_csv(ROOT / "results" / f"{name}.csv", index=False)
            if echo:
                print(f"-- {name} ({len(df)} rows)")
                with pd.option_context("display.width", 200, "display.max_columns", 30,
                                       "display.max_rows", 60):
                    print(df.to_string(index=False, max_rows=60))
                print()
    finally:
        conn.close()
    return out


if __name__ == "__main__":
    run_all(names=set(sys.argv[1:]) or None)
