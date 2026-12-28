/// Deletes the days `overlap_warnings` no longer reads and says how many: the
/// endpoint takes no key, so nothing else bounds what it leaves on the disk. A
/// file it cannot delete waits for the next run.
pub fn delete_old_reports(reports_dir: &std::path::Path, now: i64) -> usize {
    let Ok(entries) = std::fs::read_dir(reports_dir) else {
        return 0;
    };
    let oldest_read = super::oldest_file_read(now);
    entries
        .flatten()
        .filter(|entry| {
            let name = entry.file_name().to_string_lossy().into_owned();
            super::is_report_file(&name) && name < oldest_read
        })
        .filter(|entry| std::fs::remove_file(entry.path()).is_ok())
        .count()
}

#[cfg(test)]
mod tests {
    const OCTOBER_25: i64 = 1_792_886_400;

    #[test]
    fn only_report_files_older_than_the_summary_are_deleted() {
        let tmp = tempfile::tempdir().unwrap();
        let (old, kept) = (
            ["conflicts-2025-12-31.jsonl", "conflicts-2026-09-24.jsonl"],
            [
                "conflicts-2026-09-25.jsonl",
                "conflicts-2026-10-25.jsonl",
                "conflicts-2026-01-01.jsonl.bak",
                "conflicts-2025-notes.jsonl",
                "a-note.txt",
            ],
        );
        for name in old.iter().chain(&kept) {
            std::fs::write(tmp.path().join(name), "{}\n").unwrap();
        }

        assert_eq!(super::delete_old_reports(tmp.path(), OCTOBER_25), old.len());
        for name in old {
            assert!(!tmp.path().join(name).exists(), "{name}");
        }
        for name in kept {
            assert!(tmp.path().join(name).exists(), "{name}");
        }
    }

    #[test]
    fn no_reports_directory_means_nothing_to_delete() {
        let tmp = tempfile::tempdir().unwrap();
        let absent = tmp.path().join("absent");
        assert_eq!(super::delete_old_reports(&absent, OCTOBER_25), 0);
    }
}
