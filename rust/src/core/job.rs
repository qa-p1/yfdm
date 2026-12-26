//! Download jobs: run the parts, report progress, join and place the file.

use super::names::{sanitize_stem, unique_path};
use super::net::NetError;
use super::progress::{Ctl, Limiter};
use super::{http_dl, mp4mux, segments};
use crate::api::types::{JobEvent, JobSpec, JobState, PartKind, PartSpec};
use anyhow::{anyhow, Result};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio_util::sync::CancellationToken;

pub type Sink = Arc<dyn Fn(JobEvent) + Send + Sync>;

const STOP_NONE: u8 = 0;
const STOP_PAUSE: u8 = 1;
const STOP_CANCEL: u8 = 2;

struct Handle {
    cancel: CancellationToken,
    stop: Arc<AtomicU8>,
    finish: CancellationToken,
    limit: Arc<Limiter>,
}

pub struct Engine {
    data_dir: PathBuf,
    rt: tokio::runtime::Runtime,
    jobs: Mutex<HashMap<String, Handle>>,
    sink: Mutex<Option<Sink>>,
    limit: Arc<Limiter>,
}

impl Engine {
    pub fn new(data_dir: PathBuf) -> Result<Arc<Self>> {
        std::fs::create_dir_all(data_dir.join("jobs"))?;
        let cores = std::thread::available_parallelism().map_or(4, |n| n.get());
        let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(cores.clamp(4, 8)).enable_all().thread_name("yfdm").build()?;
        Ok(Arc::new(Self { data_dir, rt, jobs: Mutex::default(), sink: Mutex::default(), limit: Arc::default() }))
    }

    pub fn runtime(&self) -> &tokio::runtime::Runtime {
        &self.rt
    }

    pub fn set_sink(&self, sink: Sink) {
        *self.sink.lock().unwrap() = Some(sink);
    }

    fn emit(&self, e: JobEvent) {
        if let Some(s) = self.sink.lock().unwrap().clone() {
            s(e);
        }
    }

    fn work_dir(&self, id: &str) -> PathBuf {
        let safe: String = id.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_').collect();
        self.data_dir.join("jobs").join(safe)
    }

    pub fn configure(&self, speed_limit: u64, proxy: Option<&str>) -> Result<()> {
        self.limit.set(speed_limit);
        super::net::set_proxy(proxy.filter(|p| !p.is_empty()))?;
        Ok(())
    }

    pub fn set_job_limit(&self, id: &str, speed_limit: u64) {
        if let Some(h) = self.jobs.lock().unwrap().get(id) {
            h.limit.set(speed_limit);
        }
    }

    pub fn finish(&self, id: &str) {
        if let Some(h) = self.jobs.lock().unwrap().get(id) {
            h.finish.cancel();
        }
    }

    /// Runs at once: the app decides how many jobs run and in which order.
    pub fn start(self: &Arc<Self>, spec: JobSpec) {
        let mut jobs = self.jobs.lock().unwrap();
        if jobs.contains_key(&spec.id) {
            return;
        }
        let cancel = CancellationToken::new();
        let stop = Arc::new(AtomicU8::new(STOP_NONE));
        let finish = CancellationToken::new();
        let limit = Arc::new(Limiter::default());
        limit.set(spec.speed_limit);
        jobs.insert(spec.id.clone(), Handle { cancel: cancel.clone(), stop: stop.clone(), finish: finish.clone(), limit: limit.clone() });
        drop(jobs);
        let me = self.clone();
        self.emit(event(&spec.id, JobState::Queued, 0, 0, 0));
        self.rt.spawn(async move {
            let id = spec.id.clone();
            let outcome = me.run(&spec, &cancel, &finish, &limit).await;
            me.jobs.lock().unwrap().remove(&id);
            match outcome {
                Ok((path, note)) => {
                    let size = if spec.keep_parts {
                        folder_size(&path)
                    } else {
                        let _ = std::fs::remove_dir_all(me.work_dir(&id));
                        std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0)
                    };
                    let mut e = event(&id, JobState::Done, size, size, 0);
                    e.path = Some(path.display().to_string());
                    e.note = note;
                    me.emit(e);
                }
                Err(err) => match stop.load(Ordering::SeqCst) {
                    STOP_PAUSE => me.emit(event(&id, JobState::Paused, 0, 0, 0)),
                    STOP_CANCEL => {
                        let _ = std::fs::remove_dir_all(me.work_dir(&id));
                        me.emit(event(&id, JobState::Cancelled, 0, 0, 0));
                    }
                    _ => {
                        let mut e = event(&id, JobState::Failed, 0, 0, 0);
                        e.error_kind = Some(error_kind(&err).to_string());
                        e.error = Some(format!("{err:#}"));
                        me.emit(e);
                    }
                },
            }
        });
    }

    pub fn pause(&self, id: &str) {
        self.stop_job(id, STOP_PAUSE);
    }

    pub fn cancel(&self, id: &str) {
        if !self.stop_job(id, STOP_CANCEL) {
            // Not running (paused or failed): just clear its leftovers.
            let _ = std::fs::remove_dir_all(self.work_dir(id));
        }
    }

    fn stop_job(&self, id: &str, how: u8) -> bool {
        if let Some(h) = self.jobs.lock().unwrap().get(id) {
            h.stop.store(how, Ordering::SeqCst);
            h.cancel.cancel();
            true
        } else {
            false
        }
    }

    async fn run(
        self: &Arc<Self>,
        spec: &JobSpec,
        cancel: &CancellationToken,
        finish: &CancellationToken,
        limit: &Arc<Limiter>,
    ) -> Result<(PathBuf, Option<String>)> {
        let work = self.work_dir(&spec.id);
        std::fs::create_dir_all(&work)?;
        let ctls: Vec<Ctl> = spec
            .parts
            .iter()
            .map(|_| Ctl {
                cancel: cancel.child_token(),
                counter: Default::default(),
                limits: vec![self.limit.clone(), limit.clone()],
                connections: (spec.connections as usize).clamp(1, super::net::MAX_CONNECTIONS),
                finish: finish.clone(),
            })
            .collect();

        let reporter = {
            let me = self.clone();
            let id = spec.id.clone();
            let ctls = ctls.clone();
            let stop = cancel.child_token();
            let handle = tokio::spawn({
                let stop = stop.clone();
                async move {
                    let mut last = sum(&ctls).0;
                    let mut speed = 0f64;
                    let tick = 0.4f64;
                    loop {
                        tokio::select! {
                            _ = stop.cancelled() => break,
                            _ = tokio::time::sleep(Duration::from_millis(400)) => {}
                        }
                        let (done, total) = sum(&ctls);
                        let inst = done.saturating_sub(last) as f64 / tick;
                        speed = if speed == 0.0 { inst } else { speed * 0.7 + inst * 0.3 };
                        last = done;
                        me.emit(event(&id, JobState::Running, done, total, speed as u64));
                    }
                }
            });
            (handle, stop)
        };

        let mut futs = Vec::new();
        for (i, (part, ctl)) in spec.parts.iter().zip(ctls.iter()).enumerate() {
            let dest = work.join(format!("part{i}"));
            futs.push(run_part(part.clone(), dest, ctl.clone()));
        }
        let results = futures::future::join_all(futs).await;
        reporter.1.cancel();
        let _ = reporter.0.await;
        let mut stopped = None;
        for r in results {
            if let Err(e) = r {
                // A real failure wins over the "stopped" echo from sibling parts.
                if matches!(e.downcast_ref::<NetError>(), Some(NetError::Stopped)) {
                    stopped.get_or_insert(e);
                } else {
                    for c in &ctls {
                        c.cancel.cancel();
                    }
                    return Err(e);
                }
            }
        }
        if let Some(e) = stopped {
            return Err(e);
        }
        if cancel.is_cancelled() {
            return Err(anyhow!(NetError::Stopped));
        }

        if spec.keep_parts {
            return Ok((work, None));
        }
        let (done, total) = sum(&ctls);
        self.emit(event(&spec.id, JobState::Merging, done, total, 0));
        let spec2 = spec.clone();
        let work2 = work.clone();
        tokio::task::spawn_blocking(move || finalize(&spec2, &work2)).await?
    }
}

fn sum(ctls: &[Ctl]) -> (u64, u64) {
    ctls.iter().fold((0, 0), |(d, t), c| (d + c.counter.done(), t + c.counter.total()))
}

fn event(id: &str, state: JobState, done: u64, total: u64, speed: u64) -> JobEvent {
    JobEvent { id: id.to_string(), state, done, total, speed, path: None, error: None, error_kind: None, note: None }
}

pub fn error_kind(e: &anyhow::Error) -> &'static str {
    if let Some(n) = e.downcast_ref::<NetError>() {
        return match n {
            NetError::Expired(_) => "expired",
            NetError::Status(_) => "http",
            NetError::Stopped => "stopped",
            NetError::Changed => "network",
        };
    }
    if e.downcast_ref::<mp4mux::NotFragmented>().is_some() {
        return "merge";
    }
    if let Some(io) = e.downcast_ref::<std::io::Error>() {
        let s = io.to_string().to_ascii_lowercase();
        if s.contains("no space") || io.raw_os_error() == Some(28) {
            return "disk";
        }
        if io.kind() == std::io::ErrorKind::PermissionDenied {
            return "permission";
        }
        return "disk";
    }
    let s = format!("{e:#}").to_ascii_lowercase();
    if s.contains("expired") {
        return "expired";
    }
    if s.contains("drm") || s.contains("protected") {
        return "protected";
    }
    "network"
}

fn folder_size(dir: &Path) -> u64 {
    let Ok(list) = std::fs::read_dir(dir) else { return 0 };
    list.flatten().filter(|e| e.path().extension().is_none()).filter_map(|e| e.metadata().ok()).map(|m| m.len()).sum()
}

/// Fetch one part, unless an earlier run already finished it.
async fn run_part(part: PartSpec, dest: PathBuf, ctl: Ctl) -> Result<()> {
    let ok = dest.with_extension("ok");
    let len = || std::fs::metadata(&dest).map(|m| m.len()).ok();
    if let Some(n) = len().filter(|n| std::fs::read_to_string(&ok).is_ok_and(|s| s == n.to_string())) {
        ctl.counter.set_total(n);
        ctl.counter.set_done(n);
        return Ok(());
    }
    match fetch_part(&part, &dest, &ctl).await {
        Ok(()) => {
            std::fs::write(&ok, len().unwrap_or(0).to_string())?;
            Ok(())
        }
        Err(e) if part.optional && !matches!(e.downcast_ref::<NetError>(), Some(NetError::Stopped)) => {
            let _ = std::fs::remove_file(&dest);
            Ok(())
        }
        Err(e) => Err(e),
    }
}

async fn fetch_part(part: &PartSpec, dest: &Path, ctl: &Ctl) -> Result<()> {
    match part.kind {
        PartKind::Http => http_dl::download(&part.url, &part.headers, dest, part.size_hint, ctl).await,
        // Records while the stream is live, downloads normally when it is not.
        PartKind::Hls => segments::record(&part.url, &part.headers, dest, ctl).await,
        PartKind::Segments => {
            let plan = segments::plan_from_urls(part.init_url.clone(), part.segment_urls.clone());
            segments::download(&plan, &part.headers, dest, ctl).await
        }
    }
}

fn move_file(src: &Path, dst: &Path) -> Result<()> {
    if std::fs::rename(src, dst).is_ok() {
        return Ok(());
    }
    // Different volumes (app storage -> Downloads): copy under a temporary name, then swap.
    let tmp = PathBuf::from(format!("{}.part", dst.display()));
    std::fs::copy(src, &tmp)?;
    std::fs::rename(&tmp, dst)?;
    let _ = std::fs::remove_file(src);
    Ok(())
}

const MP4ISH: &[&str] = &["mp4", "m4a", "m4v", "mov"];

fn finalize(spec: &JobSpec, work: &Path) -> Result<(PathBuf, Option<String>)> {
    let dir = PathBuf::from(&spec.dir);
    std::fs::create_dir_all(&dir)?;
    let stem = sanitize_stem(&spec.stem);
    let parts: Vec<PathBuf> = (0..spec.parts.len()).map(|i| work.join(format!("part{i}"))).collect();
    if parts.len() >= 2 && spec.mux {
        let merged = work.join("merged");
        let refs: Vec<&Path> = parts.iter().map(|p| p.as_path()).collect();
        match mp4mux::merge(&refs, &merged) {
            Ok(()) => {
                let out = unique_path(&dir, &stem, &spec.ext);
                move_file(&merged, &out)?;
                return Ok((out, None));
            }
            Err(e) if e.downcast_ref::<mp4mux::NotFragmented>().is_some() => {
                // Can't join these without re-encoding tools: keep both, side by side.
                let out = unique_path(&dir, &stem, &spec.parts[0].ext);
                move_file(&parts[0], &out)?;
                for (i, p) in parts.iter().enumerate().skip(1) {
                    let extra = unique_path(&dir, &format!("{} (audio{})", stem, if i > 1 { format!(" {i}") } else { String::new() }), &spec.parts[i].ext);
                    move_file(p, &extra)?;
                }
                return Ok((out, Some("separate-audio".into())));
            }
            Err(e) => return Err(e),
        }
    }
    let mut src = parts[0].clone();
    if MP4ISH.contains(&spec.ext.as_str()) && mp4mux::is_fragmented(&src) {
        let clean = work.join("clean");
        if mp4mux::merge(&[src.as_path()], &clean).is_ok() {
            src = clean;
        }
    }
    let out = unique_path(&dir, &stem, &spec.ext);
    move_file(&src, &out)?;
    Ok((out, None))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::testserver::{serve_routes, Behavior};
    use std::sync::mpsc;

    #[test]
    fn downloads_and_merges_a_two_part_job() {
        let engine = Engine::new(tempfile::tempdir().unwrap().into_path()).unwrap();
        let out_dir = tempfile::tempdir().unwrap();
        let v = crate::core::mp4mux::tests::synth(1, 90000, 4, 10, 3000, 1);
        let a = crate::core::mp4mux::tests::synth(1, 48000, 4, 10, 1024, 0xa0);
        let (srv, tx_rx) = engine.runtime().block_on(async {
            let mut r = HashMap::new();
            r.insert("/v".to_string(), (v, "video/mp4".to_string()));
            r.insert("/a".to_string(), (a, "audio/mp4".to_string()));
            (serve_routes(r, Behavior::default()).await, mpsc::channel::<JobEvent>())
        });
        let (tx, rx) = tx_rx;
        let tx = Mutex::new(tx);
        engine.set_sink(Arc::new(move |e| {
            let _ = tx.lock().unwrap().send(e);
        }));
        let part = |u: &str, ext: &str| PartSpec {
            kind: PartKind::Http,
            url: srv.url(u),
            headers: vec![],
            size_hint: None,
            ext: ext.into(),
            init_url: None,
            segment_urls: vec![],
            optional: false,
            live: false,
        };
        engine.start(JobSpec {
            id: "j1".into(),
            dir: out_dir.path().display().to_string(),
            stem: "Harbour: at dawn?".into(),
            ext: "mp4".into(),
            parts: vec![part("/v", "mp4"), part("/a", "m4a")],
            mux: true,
            keep_parts: false,
            connections: 6,
            speed_limit: 0,
        });
        let mut last = None;
        while let Ok(e) = rx.recv_timeout(Duration::from_secs(20)) {
            let terminal = matches!(e.state, JobState::Done | JobState::Failed | JobState::Cancelled);
            last = Some(e);
            if terminal {
                break;
            }
        }
        let last = last.unwrap();
        assert_eq!(last.state, JobState::Done, "{:?}", last.error);
        let path = PathBuf::from(last.path.unwrap());
        assert_eq!(path.file_name().unwrap().to_str().unwrap(), "Harbour- at dawn.mp4");
        assert!(mp4mux::is_fragmented(&path));
        assert!(!engine.work_dir("j1").exists());
    }

    #[test]
    fn keeps_parts_skips_what_is_optional_and_does_not_fetch_twice() {
        let engine = Engine::new(tempfile::tempdir().unwrap().into_path()).unwrap();
        let srv = engine.runtime().block_on(async {
            let mut r = HashMap::new();
            r.insert("/v".to_string(), (vec![1u8; 5000], "video/mp4".to_string()));
            serve_routes(r, Behavior::default()).await
        });
        let (tx, rx) = mpsc::channel::<JobEvent>();
        let tx = Mutex::new(tx);
        engine.set_sink(Arc::new(move |e| {
            let _ = tx.lock().unwrap().send(e);
        }));
        let part = |u: &str, optional: bool| PartSpec {
            kind: PartKind::Http,
            url: srv.url(u),
            headers: vec![],
            size_hint: None,
            ext: "x".into(),
            init_url: None,
            segment_urls: vec![],
            optional,
            live: false,
        };
        let spec = JobSpec {
            id: "k1".into(),
            dir: String::new(),
            stem: String::new(),
            ext: String::new(),
            parts: vec![part("/v", false), part("/missing", true)],
            mux: false,
            keep_parts: true,
            connections: 2,
            speed_limit: 0,
        };
        let run = || {
            engine.start(spec.clone());
            loop {
                let e = rx.recv_timeout(Duration::from_secs(20)).unwrap();
                if matches!(e.state, JobState::Done | JobState::Failed) {
                    return e;
                }
            }
        };
        let e = run();
        assert_eq!(e.state, JobState::Done, "{:?}", e.error);
        assert_eq!(e.total, 5000);
        let dir = PathBuf::from(e.path.unwrap());
        assert_eq!(std::fs::read(dir.join("part0")).unwrap().len(), 5000);
        assert!(!dir.join("part1").exists());
        let before = srv.requests();
        assert_eq!(run().state, JobState::Done);
        assert_eq!(srv.requests(), before + 1, "only the missing optional part is asked for again");
        engine.cancel("k1");
        assert!(!dir.exists());
    }
}
