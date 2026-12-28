//! Many auth-database connections open and close at once, as they do across the test suite.

/// libsql 0.6 closed each handle twice, and the second close could hit another connection.
#[test]
fn closing_a_connection_leaves_the_others_usable() {
    let workers: Vec<_> = (0..16)
        .map(|_| {
            std::thread::spawn(|| {
                let runtime = tokio::runtime::Builder::new_current_thread()
                    .build()
                    .unwrap();
                for _ in 0..400 {
                    runtime.block_on(async {
                        let connection = pacenotes_server::db::open(":memory:").await.unwrap();
                        pacenotes_server::db::check(&connection).await.unwrap();
                    });
                }
            })
        })
        .collect();
    for worker in workers {
        worker.join().unwrap();
    }
}
