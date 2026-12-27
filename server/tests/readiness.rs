//! `/ready` decides whether a deployed release stays or is rolled back.

mod common;

#[tokio::test]
async fn a_server_that_published_and_reaches_its_database_is_ready() {
    let server = common::Server::start().await;
    assert_eq!(server.status("/ready", None).await, 200);
}

#[tokio::test]
async fn a_new_server_with_nothing_published_is_ready() {
    let connection = pacenotes_server::db::open(":memory:").await.unwrap();
    let server = common::Server::start_on(tempfile::tempdir().unwrap(), connection, false).await;
    assert_eq!(server.status("/ready", None).await, 200);
}

#[tokio::test]
async fn a_failed_publish_at_start_is_not_ready_until_one_succeeds() {
    let data = tempfile::tempdir().unwrap();
    common::regenerate(data.path());
    let connection = pacenotes_server::db::open(":memory:").await.unwrap();
    let server = common::Server::start_on(data, connection, true).await;
    assert_eq!(server.status("/ready", None).await, 503);
    assert_eq!(
        server.status("/packages", None).await,
        200,
        "the previous manifest is still served"
    );

    let manifest = server
        .data
        .path()
        .join(pacenotes_server::store::MANIFEST_FILE);
    common::regenerate(server.data.path());
    let a_minute_later = std::time::SystemTime::now() + std::time::Duration::from_secs(60);
    std::fs::File::options()
        .write(true)
        .open(&manifest)
        .unwrap()
        .set_modified(a_minute_later)
        .unwrap();
    assert_eq!(server.status("/ready", None).await, 200);
}

#[tokio::test]
async fn an_unreadable_manifest_is_not_ready() {
    let server = common::Server::start().await;
    common::write(
        &server
            .data
            .path()
            .join(pacenotes_server::store::MANIFEST_FILE),
        b"{ not json",
    );
    assert_eq!(server.status("/ready", None).await, 503);
    assert_eq!(server.status("/health", None).await, 200);
}

#[tokio::test]
async fn a_database_outage_is_not_ready() {
    let server = common::Server::start().await;
    server
        .connection
        .execute_batch("DROP TABLE grants; DROP TABLE tokens;")
        .await
        .unwrap();
    assert_eq!(server.status("/ready", None).await, 503);
}
