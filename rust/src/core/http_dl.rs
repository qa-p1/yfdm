//! Multi-connection HTTP downloads with pause and resume.
//!
//! The file is shared out between several connections, each streaming its own
//! stretch and writing it in place. A connection that runs out of work takes
//! over part of the slowest one's, sized so that both should end together, so
//! no single slow connection holds up the end. What is still missing is kept
//! to the byte in a small state file next to the download, and a paused or
//! interrupted download continues exactly where it stopped.

use super::net::{dl_client, MAX_CONNECTIONS, retry_after, status_error, with_headers, NetError};
use super::progress::Ctl;
use anyhow::{anyhow, bail, Result};
use serde::{Deserialize, Serialize};
use std::fs::File;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio_util::sync::CancellationToken;

/// No connection starts with less than this: opening one costs more.
const MIN_SHARE: u64 = 512 << 10;
/// Bytes gathered before they go to the disk.
const WRITE_SIZE: usize = 256 << 10;
/// Tries in a row without getting anywhere.
const TRIES: u32 = 6;
/// Work that ends sooner than this is not worth handing over.
const WORTH_TAKING: f64 = 1.5;

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
struct State {
    total: u64,
    /// Stretches still missing, first byte to one past the last.
    left: Vec<(u64, u64)>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    etag: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    modified: Option<String>,
}

/// What yfdm 1.0 wrote: equal chunks, each done or not.
#[derive(Deserialize)]
struct OldState {
    total: u64,
    chunk: u64,
    done: Vec<bool>,
}

impl From<OldState> for State {
    fn from(o: OldState) -> Self {
        let left = o
            .done
            .iter()
            .enumerate()
            .filter(|(_, d)| !**d)
            .map(|(i, _)| (i as u64 * o.chunk, ((i as u64 + 1) * o.chunk).min(o.total)))
            .filter(|(a, b)| a < b)
            .collect();
        State { total: o.total, left, ..Default::default() }
    }
}

fn state_path(dest: &Path) -> PathBuf {
    PathBuf::from(format!("{}.state", dest.display()))
}

fn load_state(dest: &Path) -> Option<State> {
    let s = std::fs::read_to_string(state_path(dest)).ok()?;
    let st = serde_json::from_str::<State>(&s).ok().or_else(|| {
        let old: OldState = serde_json::from_str(&s).ok()?;
        (old.chunk > 0).then(|| old.into())
    })?;
    let meta = std::fs::metadata(dest).ok()?;
    let sane = st.left.iter().all(|(a, b)| a < b && *b <= st.total);
    (meta.len() == st.total && sane).then_some(st)
}

fn save_state(dest: &Path, st: &State) {
    let tmp = PathBuf::from(format!("{}.state.tmp", dest.display()));
    if let Ok(s) = serde_json::to_string(st) {
        if std::fs::write(&tmp, s).is_ok() {
            let _ = std::fs::rename(&tmp, state_path(dest));
        }
    }
}

/// "bytes 5-9/12345" as (5, 12345).
pub fn parse_content_range(v: &str) -> Option<(Option<u64>, Option<u64>)> {
    let v = v.trim().strip_prefix("bytes")?.trim();
    let (span, total) = v.split_once('/')?;
    let start = span.split('-').next().and_then(|s| s.trim().parse().ok());
    Some((start, total.trim().parse().ok()))
}

fn header(resp: &reqwest::Response, name: &str) -> Option<String> {
    resp.headers().get(name).and_then(|v| v.to_str().ok()).map(str::to_string)
}

/// YouTube slows down any request for more than about 10 MB.
fn most_per_request(url: &str) -> u64 {
    let host = url::Url::parse(url).ok().and_then(|u| u.host_str().map(str::to_string)).unwrap_or_default();
    if host.ends_with("googlevideo.com") {
        10 << 20
    } else {
        u64::MAX
    }
}

async fn ask(url: &str, headers: &[(String, String)], from: u64, to: Option<u64>) -> reqwest::Result<reqwest::Response> {
    let range = match to {
        Some(to) => format!("bytes={}-{}", from, to - 1),
        None => format!("bytes={from}-"),
    };
    with_headers(dl_client().get(url), headers).header("Range", range).header("Accept-Encoding", "identity").send().await
}

/// Download `url` into `dest`. Resumes from `dest`'s state file if present.
pub async fn download(url: &str, headers: &[(String, String)], dest: &Path, size_hint: Option<u64>, ctl: &Ctl) -> Result<()> {
    if let Some(st) = load_state(dest) {
        let r = parallel(url, headers, dest, st, None, ctl).await;
        let changed = matches!(&r, Err(e) if matches!(e.downcast_ref::<NetError>(), Some(NetError::Changed)));
        if !changed {
            return r;
        }
        // A different file now: its pieces can't be mixed with the old ones.
        let _ = std::fs::remove_file(state_path(dest));
        ctl.counter.set_done(0);
    }

    // The first request tells what the file is, and its answer is already the
    // first stretch of it.
    let most = most_per_request(url);
    let resp = tokio::select! {
        _ = ctl.cancel.cancelled() => bail!(NetError::Stopped),
        r = ask(url, headers, 0, (most != u64::MAX).then_some(most)) => r?,
    };
    let status = resp.status().as_u16();
    if !(200..300).contains(&status) {
        bail!(status_error(status));
    }
    let ranges = status == 206;
    let total = if ranges {
        header(&resp, "content-range").and_then(|v| parse_content_range(&v)).and_then(|r| r.1)
    } else {
        resp.content_length()
    };

    match total {
        Some(total) if ranges && total > 0 => {
            let n = (ctl.connections.clamp(1, MAX_CONNECTIONS) as u64).min(total.div_ceil(MIN_SHARE)).max(1);
            let share = total.div_ceil(n);
            let left = (0..n).map(|i| (i * share, ((i + 1) * share).min(total))).filter(|(a, b)| a < b).collect();
            let st = State { total, left, etag: header(&resp, "etag"), modified: header(&resp, "last-modified") };
            let f = File::create(dest)?;
            allow_gaps(&f);
            f.set_len(total)?;
            drop(f);
            save_state(dest, &st);
            parallel(url, headers, dest, st, Some(resp), ctl).await
        }
        _ => {
            if let Some(t) = total.or(size_hint) {
                ctl.counter.set_total(t);
            }
            single(resp, dest, total, ctl).await
        }
    }
}

/// A server that only sends whole files: one connection, from the start.
async fn single(mut resp: reqwest::Response, dest: &Path, total: Option<u64>, ctl: &Ctl) -> Result<()> {
    use std::io::Write;
    let mut f = std::io::BufWriter::with_capacity(WRITE_SIZE, File::create(dest)?);
    ctl.counter.set_done(0);
    let mut len = 0u64;
    loop {
        let next = tokio::select! {
            _ = ctl.cancel.cancelled() => bail!(NetError::Stopped),
            next = resp.chunk() => next?,
        };
        let Some(b) = next else { break };
        tokio::task::block_in_place(|| f.write_all(&b))?;
        len += b.len() as u64;
        ctl.counter.add(b.len() as u64);
        ctl.throttle(b.len()).await;
    }
    tokio::task::block_in_place(|| f.flush())?;
    if let Some(total) = total {
        if len < total {
            bail!("connection closed early ({len} of {total} bytes)");
        }
    }
    ctl.counter.set_total(len);
    Ok(())
}

/// One stretch of the file.
struct Piece {
    /// Everything before this is on the disk.
    written: u64,
    /// Everything before this has arrived.
    got: u64,
    end: u64,
    busy: bool,
    /// Bytes per second, measured over windows of about a second.
    rate: f64,
    window: (Instant, u64),
    /// Wakes the connection working on it: its end moved.
    kick: Arc<tokio::sync::Notify>,
}

impl Piece {
    fn new(from: u64, end: u64) -> Self {
        Self { written: from, got: from, end, busy: false, rate: 0.0, window: (Instant::now(), 0), kick: Arc::default() }
    }

    fn arrived(&mut self, n: u64) {
        self.got += n;
        self.window.1 += n;
        let t = self.window.0.elapsed().as_secs_f64();
        if t >= 1.0 {
            self.rate = self.window.1 as f64 / t;
            self.window = (Instant::now(), 0);
        }
    }

    /// A connection that went quiet counts as slow, whatever it did before.
    fn rate_now(&self) -> f64 {
        let t = self.window.0.elapsed().as_secs_f64();
        if t < 1.0 && self.rate > 0.0 {
            self.rate
        } else {
            self.window.1 as f64 / t.max(0.05)
        }
    }
}

struct Plan {
    pieces: Vec<Piece>,
    /// Connections still in the game.
    alive: usize,
    /// Connections that got data at least once.
    proven: usize,
}

enum Next {
    Work(usize),
    /// Everything is taken for now.
    Wait,
    Finished,
}

impl Plan {
    /// What to fetch next, for a connection that got `mine` bytes per second.
    fn next(&mut self, mine: f64) -> Next {
        if let Some(i) = self.pieces.iter().position(|p| !p.busy && p.got < p.end) {
            self.start(i);
            return Next::Work(i);
        }
        if self.pieces.iter().all(|p| p.got >= p.end) {
            return Next::Finished;
        }
        // Too little is known about one that only just began.
        let known = |p: &Piece| p.rate > 0.0 || p.window.0.elapsed().as_secs_f64() >= 1.0;
        let busy: Vec<(usize, u64, f64)> =
            self.pieces.iter().enumerate().filter(|(_, p)| p.got < p.end && known(p)).map(|(i, p)| (i, p.end - p.got, p.rate_now())).collect();
        if busy.is_empty() {
            return Next::Wait;
        }
        let mine = (busy.iter().map(|b| b.2).sum::<f64>() / busy.len() as f64).max(mine).max(1.0);
        let wait = |b: &(usize, u64, f64)| b.1 as f64 / b.2.max(1.0);
        let slowest = *busy.iter().max_by(|a, b| wait(a).total_cmp(&wait(b))).unwrap();
        if wait(&slowest) < WORTH_TAKING {
            return Next::Wait;
        }
        let keep = (slowest.1 as f64 * slowest.2 / (slowest.2 + mine)) as u64;
        let p = &mut self.pieces[slowest.0];
        let cut = p.got + keep.min(slowest.1);
        if cut >= p.end {
            return Next::Wait;
        }
        let end = std::mem::replace(&mut p.end, cut);
        p.kick.notify_one();
        self.pieces.push(Piece::new(cut, end));
        let i = self.pieces.len() - 1;
        self.start(i);
        Next::Work(i)
    }

    fn start(&mut self, i: usize) {
        let p = &mut self.pieces[i];
        p.busy = true;
        p.rate = 0.0;
        p.window = (Instant::now(), 0);
    }

    fn left(&self) -> Vec<(u64, u64)> {
        let mut l: Vec<_> = self.pieces.iter().filter(|p| p.written < p.end).map(|p| (p.written, p.end)).collect();
        l.sort_unstable();
        // Neighbours join up again, so the list stays short over many pauses.
        l.dedup_by(|b, a| {
            let touch = a.1 == b.0;
            if touch {
                a.1 = b.1;
            }
            touch
        });
        l
    }
}

struct Job {
    url: String,
    headers: Vec<(String, String)>,
    most: u64,
    file: File,
    total: u64,
    etag: Option<String>,
    modified: Option<String>,
    plan: Mutex<Plan>,
    /// A piece came back or everything ended: waiting connections look again.
    change: tokio::sync::Notify,
    failure: Mutex<Option<anyhow::Error>>,
    stop: CancellationToken,
    ctl: Ctl,
}

impl Job {
    fn state(&self) -> State {
        State { total: self.total, left: self.plan.lock().unwrap().left(), etag: self.etag.clone(), modified: self.modified.clone() }
    }

    fn fail(&self, e: anyhow::Error) {
        let stopped = matches!(e.downcast_ref::<NetError>(), Some(NetError::Stopped));
        if !stopped {
            self.failure.lock().unwrap().get_or_insert(e);
        }
        self.stop.cancel();
    }
}

/// Share what is left out over `n` connections.
fn share_out(left: &[(u64, u64)], n: usize) -> Vec<Piece> {
    let mut l = left.to_vec();
    while l.len() < n {
        let (i, &(a, b)) = l.iter().enumerate().max_by_key(|(_, (a, b))| b - a).unwrap();
        if b - a < 2 * MIN_SHARE {
            break;
        }
        let mid = a + (b - a) / 2;
        l[i] = (a, mid);
        l.push((mid, b));
    }
    l.sort_unstable();
    l.into_iter().map(|(a, b)| Piece::new(a, b)).collect()
}

async fn parallel(url: &str, headers: &[(String, String)], dest: &Path, st: State, first: Option<reqwest::Response>, ctl: &Ctl) -> Result<()> {
    ctl.counter.set_total(st.total);
    let missing: u64 = st.left.iter().map(|(a, b)| b - a).sum();
    ctl.counter.set_done(st.total - missing);
    if missing == 0 {
        let _ = std::fs::remove_file(state_path(dest));
        return Ok(());
    }

    let most = ctl.connections.clamp(1, MAX_CONNECTIONS);
    let pieces = share_out(&st.left, most);
    // More stretches than connections can be left over from an earlier run.
    let workers = most.min(missing.div_ceil(MIN_SHARE) as usize).max(1);
    let job = Arc::new(Job {
        url: url.to_string(),
        headers: headers.to_vec(),
        most: most_per_request(url),
        file: std::fs::OpenOptions::new().write(true).open(dest)?,
        total: st.total,
        etag: st.etag,
        modified: st.modified,
        plan: Mutex::new(Plan { pieces, alive: workers, proven: first.is_some() as usize }),
        change: tokio::sync::Notify::new(),
        failure: Mutex::default(),
        stop: ctl.cancel.child_token(),
        ctl: ctl.clone(),
    });

    let saver = {
        let (job, dest) = (job.clone(), dest.to_path_buf());
        tokio::spawn(async move {
            loop {
                tokio::select! {
                    _ = job.stop.cancelled() => break,
                    _ = tokio::time::sleep(Duration::from_secs(2)) => {
                        let st = job.state();
                        tokio::task::block_in_place(|| save_state(&dest, &st));
                    }
                }
            }
        })
    };

    let mut first = first;
    let tasks: Vec<_> = (0..workers).map(|_| tokio::spawn(work(job.clone(), first.take()))).collect();
    for t in tasks {
        if let Err(e) = t.await {
            job.fail(anyhow!("download task ended: {e}"));
        }
    }
    job.stop.cancel();
    let _ = saver.await;

    let st = job.state();
    if st.left.is_empty() {
        let _ = std::fs::remove_file(state_path(dest));
        return Ok(());
    }
    save_state(dest, &st);
    let failed = job.failure.lock().unwrap().take();
    Err(failed.unwrap_or_else(|| anyhow!(NetError::Stopped)))
}

/// One connection: takes stretches until nothing is left. The first one is
/// handed the answer to the very first request.
async fn work(job: Arc<Job>, mut first: Option<reqwest::Response>) {
    let mut proven = first.is_some();
    let mut mine = 0f64;
    loop {
        if job.stop.is_cancelled() {
            return;
        }
        let next = job.plan.lock().unwrap().next(mine);
        let i = match next {
            Next::Work(i) => i,
            Next::Finished => {
                job.change.notify_waiters();
                return;
            }
            Next::Wait => {
                tokio::select! {
                    _ = job.stop.cancelled() => return,
                    _ = job.change.notified() => {}
                    _ = tokio::time::sleep(Duration::from_millis(250)) => {}
                }
                continue;
            }
        };
        let (began, from) = (Instant::now(), job.plan.lock().unwrap().pieces[i].got);
        let r = fetch(&job, i, &mut first, &mut proven).await;
        let mut plan = job.plan.lock().unwrap();
        mine = (plan.pieces[i].got - from) as f64 / began.elapsed().as_secs_f64().max(0.001);
        plan.pieces[i].busy = false;
        if r.is_err() {
            // Only what reached the disk counts.
            let p = &mut plan.pieces[i];
            job.ctl.counter.sub(p.got - p.written);
            p.got = p.written;
        }
        match r {
            Ok(true) => {}
            // The server wants fewer connections than this.
            Ok(false) => {
                plan.alive -= 1;
                drop(plan);
                job.change.notify_waiters();
                return;
            }
            Err(e) => {
                drop(plan);
                job.fail(e);
                return;
            }
        }
        drop(plan);
        job.change.notify_waiters();
    }
}

/// Fetch one stretch to its end, wherever that has moved to meanwhile. False
/// when this connection should give up and leave the rest to the others.
async fn fetch(job: &Job, i: usize, first: &mut Option<reqwest::Response>, proven: &mut bool) -> Result<bool> {
    let mut tries = 0u32;
    let kick = job.plan.lock().unwrap().pieces[i].kick.clone();
    let mut buf = Vec::with_capacity(WRITE_SIZE + (64 << 10));
    loop {
        let (from, end) = {
            let p = &job.plan.lock().unwrap().pieces[i];
            (p.got, p.end)
        };
        if from >= end {
            return Ok(true);
        }
        let r = stream(job, i, (from, end), first.take(), &kick, &mut buf, proven).await;
        // What arrived is kept, also when the connection broke.
        flush(job, i, &mut buf)?;
        let e = match r {
            Ok(()) => {
                tries = 0;
                continue;
            }
            Err(e) => e,
        };
        let now = job.plan.lock().unwrap().pieces[i].got;
        tries = if now - from >= MIN_SHARE { 1 } else { tries + 1 };
        // Others get data and this one never did: too many at once.
        let spare = |after: u32| {
            let mut plan = job.plan.lock().unwrap();
            let yes = !*proven && plan.alive > 1 && plan.proven > 0 && tries >= after;
            if yes {
                plan.pieces[i].busy = false;
            }
            yes
        };
        let mut pause = Duration::from_millis(300 * (1 << (tries.min(5) - 1)));
        match e.downcast_ref::<Refused>() {
            Some(Refused { status, wait }) => {
                if spare(if matches!(status, 200 | 403 | 429 | 503) { 1 } else { 2 }) {
                    return Ok(false);
                }
                match status_error(*status) {
                    // No part of this file, or none that far in: it is another one now.
                    NetError::Status(200 | 416) => bail!(NetError::Changed),
                    e @ (NetError::Expired(_) | NetError::Status(404)) => bail!(e),
                    e if tries >= TRIES => bail!(e),
                    _ => {}
                }
                if let Some(w) = wait {
                    pause = pause.max(*w);
                }
            }
            None => {
                let fatal = e.downcast_ref::<NetError>().is_some() || e.downcast_ref::<std::io::Error>().is_some();
                if fatal || tries >= TRIES {
                    return Err(e);
                }
                if spare(2) {
                    return Ok(false);
                }
            }
        }
        tokio::select! {
            _ = job.stop.cancelled() => bail!(NetError::Stopped),
            _ = kick.notified() => {}
            _ = tokio::time::sleep(pause) => {}
        }
    }
}

/// An answer that isn't the bytes asked for.
#[derive(Debug, thiserror::Error)]
#[error("server said HTTP {status}")]
struct Refused {
    status: u16,
    wait: Option<Duration>,
}

/// One request and its answer.
async fn stream(
    job: &Job,
    i: usize,
    (from, end): (u64, u64),
    first: Option<reqwest::Response>,
    kick: &tokio::sync::Notify,
    buf: &mut Vec<u8>,
    proven: &mut bool,
) -> Result<()> {
    let to = end.min(from.saturating_add(job.most));
    let taken = || {
        let p = &job.plan.lock().unwrap().pieces[i];
        p.got >= p.end
    };
    let mut resp = match first {
        Some(r) => r,
        None => {
            let asked = ask(&job.url, &job.headers, from, Some(to));
            tokio::pin!(asked);
            loop {
                tokio::select! {
                    _ = job.stop.cancelled() => bail!(NetError::Stopped),
                    // Another connection took all of it while this one waited.
                    _ = kick.notified() => if taken() { return Ok(()) },
                    r = &mut asked => break r?,
                }
            }
        }
    };
    let status = resp.status().as_u16();
    if status != 206 {
        bail!(Refused { status, wait: retry_after(&resp) });
    }
    if let Some((start, total)) = header(&resp, "content-range").and_then(|v| parse_content_range(&v)) {
        let other = |a: &Option<String>, name| a.is_some() && header(&resp, name).is_some_and(|b| Some(b) != *a);
        // Mirrors may disagree on one of the marks, a new file changes both.
        if total.is_some_and(|t| t != job.total) || (other(&job.etag, "etag") && other(&job.modified, "last-modified")) {
            bail!(NetError::Changed);
        }
        if start.is_some_and(|s| s != from) {
            bail!("the server sent another part than asked for");
        }
    }
    let mut at = from;
    while at < to {
        let next = tokio::select! {
            biased;
            _ = job.stop.cancelled() => bail!(NetError::Stopped),
            _ = kick.notified() => {
                if taken() { return Ok(()); }
                continue;
            }
            next = resp.chunk() => next?,
        };
        let Some(b) = next else { bail!("connection closed early") };
        let take = {
            let mut plan = job.plan.lock().unwrap();
            if !*proven {
                *proven = true;
                plan.proven += 1;
            }
            let p = &mut plan.pieces[i];
            let take = (b.len() as u64).min(p.end.min(to) - p.got);
            p.arrived(take);
            take
        };
        at += take;
        buf.extend_from_slice(&b[..take as usize]);
        job.ctl.counter.add(take);
        if buf.len() >= WRITE_SIZE {
            flush(job, i, buf)?;
        }
        if take < b.len() as u64 {
            return Ok(());
        }
        tokio::select! {
            _ = job.stop.cancelled() => bail!(NetError::Stopped),
            _ = job.ctl.throttle(take as usize) => {}
        }
    }
    // Reading to the end of the answer lets the connection be used again.
    let _ = tokio::time::timeout(Duration::from_millis(50), resp.chunk()).await;
    Ok(())
}

fn flush(job: &Job, i: usize, buf: &mut Vec<u8>) -> Result<()> {
    if buf.is_empty() {
        return Ok(());
    }
    let at = job.plan.lock().unwrap().pieces[i].written;
    tokio::task::block_in_place(|| write_at(&job.file, buf, at))?;
    job.plan.lock().unwrap().pieces[i].written = at + buf.len() as u64;
    buf.clear();
    Ok(())
}

#[cfg(unix)]
fn write_at(f: &File, data: &[u8], at: u64) -> std::io::Result<()> {
    std::os::unix::fs::FileExt::write_all_at(f, data, at)
}

#[cfg(windows)]
fn write_at(f: &File, mut data: &[u8], mut at: u64) -> std::io::Result<()> {
    use std::os::windows::fs::FileExt;
    while !data.is_empty() {
        let n = f.seek_write(data, at)?;
        if n == 0 {
            return Err(std::io::ErrorKind::WriteZero.into());
        }
        data = &data[n..];
        at += n as u64;
    }
    Ok(())
}

/// Windows fills a file with zeros up to where something is written, which
/// takes minutes for a big one, unless the file may have gaps.
#[cfg(windows)]
fn allow_gaps(f: &File) {
    use std::os::windows::io::AsRawHandle;
    #[link(name = "kernel32")]
    extern "system" {
        fn DeviceIoControl(
            device: *mut std::ffi::c_void,
            code: u32,
            input: *const std::ffi::c_void,
            input_size: u32,
            output: *mut std::ffi::c_void,
            output_size: u32,
            returned: *mut u32,
            overlapped: *mut std::ffi::c_void,
        ) -> i32;
    }
    const FSCTL_SET_SPARSE: u32 = 0x000900C4;
    let mut n = 0u32;
    // A file system without gaps says no, and that is fine.
    // SAFETY: the handle is open for the whole call and no buffers are passed.
    unsafe {
        DeviceIoControl(f.as_raw_handle().cast(), FSCTL_SET_SPARSE, std::ptr::null(), 0, std::ptr::null_mut(), 0, &mut n, std::ptr::null_mut());
    }
}

#[cfg(not(windows))]
fn allow_gaps(_: &File) {}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::core::testserver::{serve, Behavior};
    const MB: usize = 1 << 20;

    #[test]
    fn content_range() {
        assert_eq!(parse_content_range("bytes 5-9/12345"), Some((Some(5), Some(12345))));
        assert_eq!(parse_content_range("bytes 0-0/*"), Some((Some(0), None)));
        assert_eq!(parse_content_range("bytes */77"), Some((None, Some(77))));
        assert_eq!(parse_content_range("pages 1-2/3"), None);
    }

    #[test]
    fn what_is_missing_is_shared_out_evenly_and_joined_again() {
        let p = share_out(&[(0, 8 * MB as u64), (20 * MB as u64, 21 * MB as u64)], 5);
        assert_eq!(p.iter().map(|p| p.end - p.got).sum::<u64>(), 9 * MB as u64);
        assert_eq!(p.len(), 5);
        let plan = Plan { pieces: p, alive: 1, proven: 0 };
        assert_eq!(plan.left(), vec![(0, 8 * MB as u64), (20 * MB as u64, 21 * MB as u64)]);
        assert_eq!(share_out(&[(0, 600_000)], 8).len(), 1, "small files are not cut up");
    }

    #[test]
    fn a_free_connection_takes_over_from_the_slowest() {
        let mut fast = Piece::new(0, 10_000_000);
        let mut slow = Piece::new(10_000_000, 20_000_000);
        for (p, rate) in [(&mut fast, 5_000_000.0), (&mut slow, 1_000_000.0)] {
            p.busy = true;
            p.rate = rate;
        }
        let mut plan = Plan { pieces: vec![fast, slow], alive: 3, proven: 2 };
        assert!(matches!(plan.next(0.0), Next::Work(2)));
        let (slow, new) = (&plan.pieces[1], &plan.pieces[2]);
        assert_eq!((slow.end, new.end), (new.got, 20_000_000));
        // A quarter of the work for one that is three times slower.
        assert_eq!(slow.end, 12_500_000);
        // Two seconds of work left at most: not worth another connection.
        plan.pieces.truncate(1);
        plan.pieces[0].got = 9_000_000;
        assert!(matches!(plan.next(0.0), Next::Wait));
        plan.pieces[0].got = plan.pieces[0].end;
        assert!(matches!(plan.next(0.0), Next::Finished));
    }

    #[test]
    fn reads_what_version_1_0_left_behind() {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("f");
        File::create(&dest).unwrap().set_len(10).unwrap();
        std::fs::write(state_path(&dest), r#"{"total":10,"chunk":4,"done":[true,false,false]}"#).unwrap();
        assert_eq!(load_state(&dest).unwrap().left, vec![(4, 8), (8, 10)]);
        std::fs::write(state_path(&dest), r#"{"total":10,"left":[[4,18]]}"#).unwrap();
        assert!(load_state(&dest).is_none(), "nonsense is not trusted");
    }

    fn data(n: usize) -> Vec<u8> {
        (0..n).map(|i| (i * 31 % 251) as u8).collect()
    }

    /// Downloads into a new folder and hands back the bytes.
    async fn get(url: &str, ctl: &Ctl) -> Result<Vec<u8>> {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("f.bin");
        download(url, &[], &dest, None, ctl).await?;
        assert!(!state_path(&dest).exists());
        Ok(std::fs::read(&dest).unwrap())
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn parallel_download_matches_source() {
        let body = data(9 * MB + 123);
        let srv = serve(body.clone(), Behavior::default()).await;
        let ctl = Ctl::new();
        assert!(get(&srv.url("/f"), &ctl).await.unwrap() == body);
        assert_eq!(ctl.counter.done(), body.len() as u64);
        assert!(srv.requests() >= 4, "used several connections");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn a_small_file_takes_one_request() {
        let body = data(300_000);
        let srv = serve(body.clone(), Behavior::default()).await;
        assert!(get(&srv.url("/f"), &Ctl::new()).await.unwrap() == body);
        assert_eq!(srv.requests(), 1);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn no_range_support_streams_once() {
        let body = data(300_000);
        let srv = serve(body.clone(), Behavior { no_ranges: true, ..Default::default() }).await;
        assert!(get(&srv.url("/f"), &Ctl::new()).await.unwrap() == body);
        assert_eq!(srv.requests(), 1);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn an_empty_file_is_a_file() {
        let srv = serve(vec![], Behavior { no_ranges: true, ..Default::default() }).await;
        assert!(get(&srv.url("/f"), &Ctl::new()).await.unwrap().is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn resumes_to_the_byte_after_pause() {
        let body = data(24 * MB);
        let srv = serve(body.clone(), Behavior { drip_ms: 4, ..Default::default() }).await;
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("f.bin");
        let ctl = Ctl::new();
        let c2 = ctl.clone();
        let pauser = tokio::spawn(async move {
            while c2.counter.done() < 10 * MB as u64 {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
            c2.cancel.cancel();
        });
        let r = download(&srv.url("/f"), &[], &dest, None, &ctl).await;
        pauser.await.unwrap();
        assert!(matches!(r.unwrap_err().downcast_ref::<NetError>(), Some(NetError::Stopped)));
        let missing: u64 = load_state(&dest).unwrap().left.iter().map(|(a, b)| b - a).sum();
        assert_eq!(missing, body.len() as u64 - ctl.counter.done(), "every byte that arrived is kept");
        let sent = srv.sent();
        let ctl2 = Ctl::new();
        download(&srv.url("/f"), &[], &dest, None, &ctl2).await.unwrap();
        assert!(std::fs::read(&dest).unwrap() == body);
        assert!(srv.sent() - sent <= missing + 4 * MB as u64, "only the rest is fetched");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn one_slow_connection_does_not_hold_up_the_end() {
        let body = data(8 * MB);
        // The second request crawls: alone it would need 25 seconds.
        let srv = serve(body.clone(), Behavior { slow_request: Some(2), ..Default::default() }).await;
        let t = Instant::now();
        assert!(get(&srv.url("/f"), &Ctl { connections: 4, ..Ctl::new() }).await.unwrap() == body);
        assert!(t.elapsed().as_secs_f64() < 6.0, "took {:?}", t.elapsed());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn a_server_with_few_places_still_gives_the_whole_file() {
        let body = data(12 * MB);
        let srv = serve(body.clone(), Behavior { most_at_once: 2, drip_ms: 2, ..Default::default() }).await;
        assert!(get(&srv.url("/f"), &Ctl { connections: 8, ..Ctl::new() }).await.unwrap() == body);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn broken_connections_keep_what_arrived() {
        let body = data(12 * MB);
        // Every answer breaks before a share is complete: starting a share
        // over would never get to its end.
        let srv = serve(body.clone(), Behavior { cut_after: Some(700_000), ..Default::default() }).await;
        let ctl = Ctl::new();
        assert!(get(&srv.url("/f"), &ctl).await.unwrap() == body);
        assert_eq!(ctl.counter.done(), body.len() as u64);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn starts_over_when_the_file_changed() {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("f.bin");
        let body = data(12 * MB);
        let srv = serve(body.clone(), Behavior::default()).await;
        // Longer before, shorter before.
        for old in [20 * MB, 8 * MB] {
            std::fs::write(&dest, vec![9u8; old]).unwrap();
            save_state(&dest, &State { total: old as u64, left: vec![(old as u64 - 5, old as u64)], ..Default::default() });
            let ctl = Ctl::new();
            download(&srv.url("/f"), &[], &dest, None, &ctl).await.unwrap();
            assert!(std::fs::read(&dest).unwrap() == body);
            assert_eq!(ctl.counter.done(), body.len() as u64);
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn keeps_to_the_speed_limit() {
        let srv = serve(data(6 * MB), Behavior::default()).await;
        let limit = Arc::new(crate::core::progress::Limiter::default());
        limit.set(4 * MB as u64);
        let ctl = Ctl { limits: vec![limit], ..Ctl::new() };
        let t = Instant::now();
        get(&srv.url("/f"), &ctl).await.unwrap();
        let s = t.elapsed().as_secs_f64();
        assert!((1.0..4.0).contains(&s), "6 MB at 4 MB/s took {s:.2} s");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn retries_a_flaky_server_and_reports_expired() {
        let body = data(12 * MB);
        let srv = serve(body.clone(), Behavior { fail_every: 3, ..Default::default() }).await;
        assert!(get(&srv.url("/f"), &Ctl::new()).await.unwrap() == body);

        let srv = serve(body, Behavior { status: Some(403), ..Default::default() }).await;
        let err = get(&srv.url("/f"), &Ctl::new()).await.unwrap_err();
        assert!(matches!(err.downcast_ref::<NetError>(), Some(NetError::Expired(403))));
    }
}
