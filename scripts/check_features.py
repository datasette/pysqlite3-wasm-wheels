"""Executed by test.mjs inside Pyodide after inserting a row into t."""

from pathlib import Path

manifest = Path(pysqlite3.__file__).with_name("build_flags.json")
flags = json.loads(manifest.read_text()) if manifest.exists() else None


def check_features(enabled):
    # PRAGMA compile_options can advertise syntax that Lemon never generated.
    def scalar(sql):
        return db.execute(sql).fetchone()[0]

    if "SQLITE_ENABLE_DBSTAT_VTAB" in enabled:
        assert scalar("select count(*) from dbstat where name='t'") > 0
    if "SQLITE_ENABLE_OFFSET_SQL_FUNC" in enabled:
        assert scalar("select sqlite_offset(body) from t") > 0
    if "SQLITE_ENABLE_BYTECODE_VTAB" in enabled:
        assert scalar("select count(*) from bytecode('select * from t')") > 0
        assert scalar("select name from tables_used('select * from t')") == "t"
    if "SQLITE_ENABLE_EXPLAIN_COMMENTS" in enabled:
        assert any(row[-1] for row in db.execute("explain select body from t"))
    if "SQLITE_ENABLE_STMTVTAB" in enabled:
        assert scalar("select count(*) from sqlite_stmt") > 0
    if "SQLITE_ENABLE_UNKNOWN_SQL_FUNCTION" in enabled:
        assert db.execute("explain select unavailable(body) from t").fetchone()
    if "SQLITE_ENABLE_GEOPOLY" in enabled:
        assert scalar("select abs(geopoly_area('[[0,0],[1,0],[0,1],[0,0]]'))") == 0.5
    if "SQLITE_ENABLE_PERCENTILE" in enabled:
        assert scalar("select median(id) from t") == 1
    if "SQLITE_ENABLE_ORDERED_SET_AGGREGATES" in enabled:
        sql = "select percentile_cont(0.5) within group (order by id) from t"
        if "SQLITE_ENABLE_PERCENTILE" in enabled:
            assert scalar(sql) == 1
        else:
            # 3.47 to 3.50 have the syntax but no built-in ordered-set aggregate.
            try:
                db.execute(sql)
            except pysqlite3.OperationalError as exc:
                if "not an ordered-set aggregate" not in str(exc):
                    raise
    if "SQLITE_ENABLE_UPDATE_DELETE_LIMIT" in enabled:
        db.execute("update t set body='hello' order by id limit 1")
        db.execute("delete from t order by id limit 0")


check_features(flags or [])
