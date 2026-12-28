//! Columns of a credential row, decoded fail-closed: SQLite lets any type into
//! any column, and a default would turn a damaged `revoked` into a live key.
//! Raw values are read because libsql 0.6's typed `row.get` panics on a mismatch.

pub fn integer(row: &libsql::Row, index: i32, column: &str) -> anyhow::Result<i64> {
    match value(row, index, column)? {
        libsql::Value::Integer(integer) => Ok(integer),
        other => anyhow::bail!("credential {column}: expected an integer, found {other:?}"),
    }
}

pub fn optional_integer(
    row: &libsql::Row,
    index: i32,
    column: &str,
) -> anyhow::Result<Option<i64>> {
    match value(row, index, column)? {
        libsql::Value::Null => Ok(None),
        _ => integer(row, index, column).map(Some),
    }
}

pub fn text(row: &libsql::Row, index: i32, column: &str) -> anyhow::Result<String> {
    match value(row, index, column)? {
        libsql::Value::Text(text) => Ok(text),
        other => anyhow::bail!("credential {column}: expected text, found {other:?}"),
    }
}

pub fn optional_text(
    row: &libsql::Row,
    index: i32,
    column: &str,
) -> anyhow::Result<Option<String>> {
    match value(row, index, column)? {
        libsql::Value::Null => Ok(None),
        _ => text(row, index, column).map(Some),
    }
}

fn value(row: &libsql::Row, index: i32, column: &str) -> anyhow::Result<libsql::Value> {
    row.get_value(index)
        .map_err(|e| anyhow::anyhow!("reading credential {column}: {e}"))
}
