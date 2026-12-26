//! The engine's surface for the Flutter app.

use super::types::*;
use crate::core::{self, job::Engine};
use crate::frb_generated::StreamSink;
use anyhow::{anyhow, Result};
use std::path::PathBuf;
use std::sync::{Arc, OnceLock};

static ENGINE: OnceLock<Arc<Engine>> = OnceLock::new();

fn engine() -> Result<&'static Arc<Engine>> {
    ENGINE.get().ok_or_else(|| anyhow!("engine not started"))
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

/// Start the engine; `data_dir` holds partial downloads and their state.
pub fn engine_init(data_dir: String) -> Result<()> {
    if ENGINE.get().is_none() {
        let e = Engine::new(PathBuf::from(data_dir))?;
        let _ = ENGINE.set(e);
    }
    Ok(())
}

/// Progress and state changes for every job.
pub fn engine_events(sink: StreamSink<JobEvent>) -> Result<()> {
    engine()?.set_sink(Arc::new(move |e| {
        let _ = sink.add(e);
    }));
    Ok(())
}

/// Start (or resume) a job. Resuming uses the same spec and id.
pub fn job_start(spec: JobSpec) -> Result<()> {
    engine()?.start(spec);
    Ok(())
}

/// Settings for the whole app: total speed in bytes per second (0 for no
/// limit) and an optional proxy.
pub fn engine_configure(speed_limit: u64, proxy: Option<String>) -> Result<()> {
    engine()?.configure(speed_limit, proxy.as_deref())
}

/// Change one job's own speed limit, also while it runs.
pub fn job_set_limit(id: String, speed_limit: u64) -> Result<()> {
    engine()?.set_job_limit(&id, speed_limit);
    Ok(())
}

/// Stop recording a live stream and keep what there is.
pub fn job_finish(id: String) -> Result<()> {
    engine()?.finish(&id);
    Ok(())
}

pub fn job_pause(id: String) -> Result<()> {
    engine()?.pause(&id);
    Ok(())
}

pub fn job_cancel(id: String) -> Result<()> {
    engine()?.cancel(&id);
    Ok(())
}

async fn on_engine<T: Send + 'static>(f: impl std::future::Future<Output = Result<T>> + Send + 'static) -> Result<T> {
    engine()?.runtime().spawn(f).await?
}

/// Look at a link without help: file, stream, or page (with what it contains).
pub async fn link_probe(url: String) -> Result<LinkProbe> {
    on_engine(async move {
        let p = core::scan::probe(&url).await?;
        Ok(LinkProbe {
            final_url: p.final_url,
            kind: match p.kind {
                core::scan::LinkKind::File => LinkKind::File,
                core::scan::LinkKind::Stream => LinkKind::Stream,
                core::scan::LinkKind::Page => LinkKind::Page,
            },
            status: p.status,
            mime: p.mime,
            size: p.size,
            file_name: p.file_name,
            title: p.title,
            description: p.description,
            site_name: p.site_name,
            thumbnail: p.thumbnail,
            media: p
                .media
                .into_iter()
                .map(|m| FoundMedia {
                    url: m.url,
                    kind: match m.kind {
                        core::scan::MediaKind::Video => "video",
                        core::scan::MediaKind::Audio => "audio",
                        core::scan::MediaKind::Stream => "stream",
                    }
                    .into(),
                    mime: m.mime,
                })
                .collect(),
            images: p.images,
            files: p.files.into_iter().map(|f| FoundFile { url: f.url, name: f.name, ext: f.ext }).collect(),
        })
    })
    .await
}

/// Qualities offered by an HLS playlist (empty for a single-quality stream).
pub async fn stream_variants(url: String, headers: Vec<(String, String)>) -> Result<Vec<StreamVariant>> {
    on_engine(async move {
        Ok(core::segments::variants(&url, &headers)
            .await?
            .into_iter()
            .map(|v| StreamVariant { url: v.url, bandwidth: v.bandwidth, width: v.width, height: v.height, codecs: v.codecs, audio_url: v.audio_url })
            .collect())
    })
    .await
}

/// Run a script in the embedded JavaScript engine; returns what it printed.
pub async fn js_eval(script: String) -> Result<String> {
    let rt = engine()?.runtime();
    rt.spawn_blocking(move || core::js::eval(&script)).await?
}

/// Save a page as one HTML file with its styles and images inside. Returns the
/// path and how many pieces were left out (too big or unreachable).
pub async fn save_page(url: String, dir: String, stem: String) -> Result<(String, u32)> {
    on_engine(async move {
        let (html, missed) = core::page::bundle(&url).await?;
        std::fs::create_dir_all(&dir)?;
        let path = core::names::unique_path(std::path::Path::new(&dir), &core::names::sanitize_stem(&stem), "html");
        std::fs::write(&path, html)?;
        Ok((path.display().to_string(), missed))
    })
    .await
}

/// A small file or API answer, through the same proxy as everything else.
pub async fn http_get(url: String, max: u32) -> Result<Vec<u8>> {
    on_engine(async move {
        let mut resp = core::net::page_client().get(&url).send().await?;
        if !resp.status().is_success() {
            return Err(anyhow!(core::net::status_error(resp.status().as_u16())));
        }
        let mut out = Vec::new();
        while let Some(b) = resp.chunk().await? {
            out.extend_from_slice(&b);
            if out.len() > max as usize {
                return Err(anyhow!("answer too big"));
            }
        }
        Ok(out)
    })
    .await
}

/// MD5, SHA-1 and SHA-256 of a file.
pub async fn file_sums(path: String) -> Result<FileSums> {
    let s = engine()?.runtime().spawn_blocking(move || core::files::checksums(std::path::Path::new(&path))).await??;
    Ok(FileSums { md5: s.md5, sha1: s.sha1, sha256: s.sha256 })
}

/// Unpack a zip into a new folder next to it. Returns the folder and its files.
pub async fn unzip(path: String) -> Result<(String, Vec<String>)> {
    let (dir, files) = engine()?.runtime().spawn_blocking(move || core::files::unzip(std::path::Path::new(&path))).await??;
    Ok((dir.display().to_string(), files.iter().map(|f| f.display().to_string()).collect()))
}

/// Bytes free where `path` is, or null when the system won't say.
#[flutter_rust_bridge::frb(sync)]
pub fn free_space(path: String) -> Option<u64> {
    fs4::available_space(path).ok()
}

/// A free path in `dir` for this name: adds " (2)" and so on when taken.
#[flutter_rust_bridge::frb(sync)]
pub fn free_path(dir: String, stem: String, ext: String) -> String {
    core::names::unique_path(std::path::Path::new(&dir), &core::names::sanitize_stem(&stem), &ext).display().to_string()
}

#[flutter_rust_bridge::frb(sync)]
pub fn safe_file_stem(name: String) -> String {
    core::names::sanitize_stem(&name)
}
