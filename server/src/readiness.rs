//! Whether this release can do its job. `/health` says only that the process
//! answers, which a release that broke publishing does too.

/// A `manifest gen` that could not run before this server started, over by the
/// time `manifest.json` is written again.
pub struct FailedPublish {
    manifest_modified: Option<std::time::SystemTime>,
}

impl FailedPublish {
    pub fn before_start(store: &crate::store::ManifestStore) -> FailedPublish {
        FailedPublish {
            manifest_modified: store.modified(),
        }
    }

    fn persists(&self, store: &crate::store::ManifestStore) -> bool {
        self.manifest_modified == store.modified()
    }
}

/// An empty catalogue is ready, since that is what a new server publishes.
pub async fn check(state: &crate::routes::AppState) -> anyhow::Result<()> {
    if let Some(failed) = &state.failed_publish {
        anyhow::ensure!(
            !failed.persists(&state.store),
            "`manifest gen` failed at start; the previous manifest is being served"
        );
    }
    crate::store::read_manifest(&state.store.manifest_path())?;
    crate::db::check(&state.db).await
}
