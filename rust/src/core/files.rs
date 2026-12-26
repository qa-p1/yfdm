//! Work on finished files: checksums and unpacking.

use anyhow::{bail, Context, Result};
use sha2::Digest;
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};

pub struct Sums {
    pub md5: String,
    pub sha1: String,
    pub sha256: String,
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// The three checksums sites publish, from reading the file once.
pub fn checksums(path: &Path) -> Result<Sums> {
    let mut f = File::open(path)?;
    let (mut a, mut b, mut c) = (md5::Md5::new(), sha1::Sha1::new(), sha2::Sha256::new());
    let mut buf = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        let d = &buf[..n];
        std::thread::scope(|s| {
            // Each is slower than the disk, so side by side takes a third.
            s.spawn(|| a.update(d));
            s.spawn(|| b.update(d));
            c.update(d);
        });
    }
    Ok(Sums { md5: hex(&a.finalize()), sha1: hex(&b.finalize()), sha256: hex(&c.finalize()) })
}

/// Unpack a zip into a new folder next to it, named after it. Returns the
/// folder and the files. Nothing is left behind when it can't be done.
pub fn unzip(path: &Path) -> Result<(PathBuf, Vec<PathBuf>)> {
    let mut zip = zip::ZipArchive::new(std::io::BufReader::new(File::open(path)?))?;
    let parent = path.parent().context("no folder")?;
    let mut size = 0u64;
    for i in 0..zip.len() {
        size = size.saturating_add(zip.by_index_raw(i)?.size());
    }
    if fs4::available_space(parent).is_ok_and(|free| free < size.saturating_add(50 << 20)) {
        bail!("no space: {size} bytes needed");
    }
    let stem = super::names::sanitize_stem(&path.file_stem().unwrap_or_default().to_string_lossy());
    let dir = super::names::unique_path(parent, &stem, "");
    std::fs::create_dir_all(&dir)?;
    unpack(&mut zip, &dir, size).inspect_err(|_| {
        let _ = std::fs::remove_dir_all(&dir);
    })
    .map(|files| (dir.clone(), files))
}

fn unpack<R: Read + std::io::Seek>(zip: &mut zip::ZipArchive<R>, dir: &Path, size: u64) -> Result<Vec<PathBuf>> {
    let mut files = Vec::new();
    let mut left = size;
    for i in 0..zip.len() {
        let mut e = zip.by_index(i)?;
        // Names such as "../../x" would write outside the folder.
        let Some(name) = e.enclosed_name() else { bail!("the archive has unsafe names in it") };
        if e.is_symlink() {
            continue;
        }
        let to = dir.join(name);
        if e.is_dir() {
            std::fs::create_dir_all(&to)?;
            continue;
        }
        if let Some(p) = to.parent() {
            std::fs::create_dir_all(p)?;
        }
        let mut out = File::create(&to)?;
        // No more than it said it holds, or a small file could fill the disk.
        let n = std::io::copy(&mut (&mut e).take(left + 1), &mut out)?;
        if n > left {
            bail!("the archive is bigger than it says");
        }
        left -= n;
        files.push(to);
    }
    Ok(files)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::SimpleFileOptions;

    #[test]
    fn known_checksums() {
        let d = tempfile::tempdir().unwrap();
        let f = d.path().join("a");
        std::fs::write(&f, "abc").unwrap();
        let s = checksums(&f).unwrap();
        assert_eq!(s.md5, "900150983cd24fb0d6963f7d28e17f72");
        assert_eq!(s.sha1, "a9993e364706816aba3e25717850c26c9cd0d89d");
        assert_eq!(s.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        assert!(checksums(&d.path().join("none")).is_err());
    }

    fn make(path: &Path, entries: &[(&str, &str)]) {
        let mut z = zip::ZipWriter::new(File::create(path).unwrap());
        for (n, body) in entries {
            z.start_file(*n, SimpleFileOptions::default()).unwrap();
            z.write_all(body.as_bytes()).unwrap();
        }
        z.finish().unwrap();
    }

    #[test]
    fn unpacks_next_to_the_archive() {
        let d = tempfile::tempdir().unwrap();
        let z = d.path().join("trip.zip");
        make(&z, &[("a.txt", "one"), ("in/b.txt", "two")]);
        let (dir, files) = unzip(&z).unwrap();
        assert_eq!(dir, d.path().join("trip"));
        assert_eq!(files.len(), 2);
        assert_eq!(std::fs::read_to_string(dir.join("in/b.txt")).unwrap(), "two");
        assert_eq!(unzip(&z).unwrap().0, d.path().join("trip (2)"), "never into a folder that is there");
    }

    #[test]
    fn refuses_what_would_land_elsewhere() {
        let d = tempfile::tempdir().unwrap();
        let z = d.path().join("bad.zip");
        make(&z, &[("ok.txt", "x"), ("../../evil.txt", "x")]);
        assert!(unzip(&z).is_err());
        assert!(!d.path().join("bad").exists());
        std::fs::write(&z, "not a zip").unwrap();
        assert!(unzip(&z).is_err());
    }
}
