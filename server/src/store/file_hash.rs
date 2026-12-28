/// Lowercase hex sha256 of a file's contents, streamed rather than read whole.
pub fn sha256_file(path: &std::path::Path) -> anyhow::Result<String> {
    let mut file =
        std::fs::File::open(path).map_err(|e| anyhow::anyhow!("open {}: {e}", path.display()))?;
    let mut hashing = HashingWriter(<sha2::Sha256 as sha2::Digest>::new());
    std::io::copy(&mut file, &mut hashing)
        .map_err(|e| anyhow::anyhow!("hash {}: {e}", path.display()))?;
    Ok(hex(&sha2::Digest::finalize(hashing.0)))
}

/// Lowercase hex sha256 of bytes already in memory.
pub fn sha256_bytes(bytes: &[u8]) -> String {
    hex(&<sha2::Sha256 as sha2::Digest>::digest(bytes))
}

fn hex(digest: &[u8]) -> String {
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// Lets `std::io::copy` feed the hash, which has no `std::io::Write` of its own.
struct HashingWriter(sha2::Sha256);

impl std::io::Write for HashingWriter {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        sha2::Digest::update(&mut self.0, bytes);
        Ok(bytes.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_file_read_in_several_pieces_hashes_like_its_bytes_in_memory() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("Kamil.zip");
        let zip: Vec<u8> = (0..1_000_003u32).map(|index| (index % 251) as u8).collect();
        std::fs::write(&path, &zip).unwrap();
        assert_eq!(
            super::sha256_file(&path).unwrap(),
            super::sha256_bytes(&zip)
        );
    }
}
