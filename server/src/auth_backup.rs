//! A copy of the auth database that is safe to take while the server runs.

/// Writes the whole database to `destination`, replacing an earlier backup
/// only once the new one is complete, and returns how many credentials it holds.
///
/// Copying `auth.db` itself would miss what WAL mode still keeps in `auth.db-wal`.
pub async fn back_up(
    connection: &libsql::Connection,
    destination: &std::path::Path,
) -> anyhow::Result<usize> {
    let mut temp = destination.as_os_str().to_owned();
    temp.push(".tmp");
    let temp = std::path::PathBuf::from(temp);
    // SQLite refuses to vacuum into a file with content, such as one an interrupted backup left.
    match std::fs::remove_file(&temp) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
            anyhow::bail!("removing {}: {e}", temp.display())
        }
        _ => {}
    }

    connection
        .execute(
            "VACUUM INTO ?1",
            libsql::params![temp.display().to_string()],
        )
        .await
        .map_err(|e| anyhow::anyhow!("writing {}: {e}", temp.display()))?;
    std::fs::rename(&temp, destination)
        .map_err(|e| anyhow::anyhow!("replacing {}: {e}", destination.display()))?;
    Ok(crate::admin::list(connection).await?.len())
}

#[cfg(test)]
mod tests {
    #[tokio::test]
    async fn each_backup_replaces_the_last_and_includes_what_is_only_in_the_wal() {
        let dir = tempfile::tempdir().unwrap();
        let live = dir.path().join("auth.db");
        let backup = dir.path().join("auth-backup.db");
        let connection = crate::db::open(&live.display().to_string()).await.unwrap();

        for expected in 1..=2 {
            crate::admin::mint(&connection, None, &["beta".into()], None)
                .await
                .unwrap();
            assert!(dir.path().join("auth.db-wal").exists());
            assert_eq!(
                super::back_up(&connection, &backup).await.unwrap(),
                expected
            );

            let restored = crate::db::open(&backup.display().to_string())
                .await
                .unwrap();
            let credentials = crate::admin::list(&restored).await.unwrap();
            assert_eq!(credentials.len(), expected);
            assert_eq!(credentials[0].grants, vec!["beta"]);
        }
    }

    #[tokio::test]
    async fn an_unwritable_destination_is_an_error() {
        let dir = tempfile::tempdir().unwrap();
        let connection = crate::db::open(":memory:").await.unwrap();
        let missing_folder = dir.path().join("absent/auth-backup.db");
        assert!(super::back_up(&connection, &missing_folder).await.is_err());
    }
}
