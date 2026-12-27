//! What `deploy/README.md` tells the operator to back up is enough to serve again.

mod common;

#[tokio::test]
async fn a_restore_into_an_empty_data_root_serves_the_catalogue_and_accepts_the_old_key() {
    let original = common::Server::start().await;
    let key = original.mint(&["alpha"]).await;
    let backup = original.data.path().join("auth-backup.db");
    pacenotes_server::auth_backup::back_up(&original.connection, &backup)
        .await
        .unwrap();

    let restored_data = tempfile::tempdir().unwrap();
    copy_tree(original.data.path(), restored_data.path());
    std::fs::remove_file(
        restored_data
            .path()
            .join(pacenotes_server::store::MANIFEST_FILE),
    )
    .unwrap();
    std::fs::rename(
        restored_data.path().join("auth-backup.db"),
        restored_data.path().join("auth.db"),
    )
    .unwrap();
    common::regenerate(restored_data.path());
    let connection =
        pacenotes_server::db::open(&restored_data.path().join("auth.db").display().to_string())
            .await
            .unwrap();
    let restored = common::Server::start_on(
        restored_data,
        connection,
        pacenotes_server::reports::Limits::default(),
        Vec::new(),
    )
    .await;

    assert_eq!(
        restored.listed(Some(&key)).await,
        original.listed(Some(&key)).await
    );
    assert_eq!(
        restored.download_statuses(Some(&key)).await,
        [200, 200, 404]
    );
    assert_eq!(restored.status("/whoami", Some(&key)).await, 200);
}

fn copy_tree(from: &std::path::Path, to: &std::path::Path) {
    for entry in std::fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let target = to.join(entry.file_name());
        if entry.path().is_dir() {
            std::fs::create_dir_all(&target).unwrap();
            copy_tree(&entry.path(), &target);
        } else {
            std::fs::copy(entry.path(), &target).unwrap();
        }
    }
}
