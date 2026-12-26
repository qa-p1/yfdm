//! Tiny HTTP server for tests: byte ranges, failures, delays, routes.
#![cfg(test)]

use bytes::Bytes;
use http_body_util::{combinators::BoxBody, BodyExt, Full, StreamBody};
use hyper::body::Frame;
use hyper::{body::Incoming, Request, Response};
use hyper_util::rt::TokioIo;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::Arc;
use futures::StreamExt;

#[derive(Clone, Default)]
pub struct Behavior {
    pub no_ranges: bool,
    pub delay_ms: u64,
    /// Fail (500) every n-th request after the first.
    pub fail_every: usize,
    pub status: Option<u16>,
    /// Send bodies in 64 KB pieces with this many ms between them.
    pub drip_ms: u64,
    /// This request (counted from 1) gets its answer at 80 KB a second.
    pub slow_request: Option<usize>,
    /// Refuse (503) more answers than this at the same time; 0 for no limit.
    pub most_at_once: usize,
    /// Break the connection after this many bytes of an answer.
    pub cut_after: Option<usize>,
}

type Body = BoxBody<Bytes, std::io::Error>;

#[derive(Default)]
struct Counts {
    hits: AtomicUsize,
    sent: AtomicU64,
    open: AtomicUsize,
}

struct Open(Arc<Counts>);

impl Drop for Open {
    fn drop(&mut self) {
        self.0.open.fetch_sub(1, Ordering::SeqCst);
    }
}

fn empty() -> Body {
    BodyExt::boxed(Full::new(Bytes::new()).map_err(|e| match e {}))
}

fn body_of(b: Bytes, wait_ms: u64, piece: usize, cut_after: Option<usize>, open: Open) -> Body {
    let mut pieces: Vec<std::io::Result<Bytes>> = Vec::new();
    let end = cut_after.unwrap_or(usize::MAX).min(b.len());
    for at in (0..end).step_by(piece) {
        pieces.push(Ok(b.slice(at..(at + piece).min(end))));
    }
    if end < b.len() {
        pieces.push(Err(std::io::ErrorKind::ConnectionReset.into()));
    }
    let open = Arc::new(open);
    let s = futures::stream::iter(pieces).then(move |p| {
        let open = open.clone();
        async move {
            if wait_ms > 0 {
                tokio::time::sleep(std::time::Duration::from_millis(wait_ms)).await;
            }
            open.0.sent.fetch_add(p.as_ref().map_or(0, |b| b.len() as u64), Ordering::SeqCst);
            p.map(Frame::data)
        }
    });
    BodyExt::boxed(StreamBody::new(s))
}

pub struct Server {
    pub addr: std::net::SocketAddr,
    counts: Arc<Counts>,
}

impl Server {
    pub fn url(&self, path: &str) -> String {
        format!("http://{}{}", self.addr, path)
    }
    pub fn requests(&self) -> usize {
        self.counts.hits.load(Ordering::SeqCst)
    }
    /// Bytes handed out in answers.
    pub fn sent(&self) -> u64 {
        self.counts.sent.load(Ordering::SeqCst)
    }
}

pub async fn serve(body: Vec<u8>, b: Behavior) -> Server {
    let mut routes = HashMap::new();
    routes.insert(String::from("*"), (body, String::from("application/octet-stream")));
    serve_routes(routes, b).await
}

pub async fn serve_routes(routes: HashMap<String, (Vec<u8>, String)>, b: Behavior) -> Server {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let counts = Arc::new(Counts::default());
    let routes = Arc::new(routes);
    let c2 = counts.clone();
    tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else { break };
            let routes = routes.clone();
            let counts = c2.clone();
            let b = b.clone();
            tokio::spawn(async move {
                let svc = hyper::service::service_fn(move |req: Request<Incoming>| {
                    let routes = routes.clone();
                    let counts = counts.clone();
                    let b = b.clone();
                    async move { Ok::<_, std::convert::Infallible>(handle(req, &routes, &counts, &b).await) }
                });
                let _ = hyper::server::conn::http1::Builder::new()
                    .serve_connection(TokioIo::new(stream), svc)
                    .await;
            });
        }
    });
    Server { addr, counts }
}

async fn handle(
    req: Request<Incoming>,
    routes: &HashMap<String, (Vec<u8>, String)>,
    counts: &Arc<Counts>,
    b: &Behavior,
) -> Response<Body> {
    let n = counts.hits.fetch_add(1, Ordering::SeqCst) + 1;
    if b.delay_ms > 0 {
        tokio::time::sleep(std::time::Duration::from_millis(b.delay_ms)).await;
    }
    if let Some(s) = b.status {
        return Response::builder().status(s).body(empty()).unwrap();
    }
    if b.fail_every > 0 && n > 1 && n % b.fail_every == 0 {
        return Response::builder().status(500).body(empty()).unwrap();
    }
    let path = req.uri().path().to_string();
    let Some((body, ctype)) = routes.get(&path).or_else(|| routes.get("*")) else {
        return Response::builder().status(404).body(empty()).unwrap();
    };
    let now_open = counts.open.fetch_add(1, Ordering::SeqCst) + 1;
    let open = Open(counts.clone());
    if b.most_at_once > 0 && now_open > b.most_at_once {
        return Response::builder().status(503).body(empty()).unwrap();
    }
    let (wait, piece) = if b.slow_request == Some(n) { (200, 16 << 10) } else { (b.drip_ms, 64 << 10) };
    let range = req.headers().get("range").and_then(|v| v.to_str().ok()).map(str::to_string);
    if let (Some(r), false) = (range, b.no_ranges) {
        let spec = r.trim_start_matches("bytes=");
        let (a, z) = spec.split_once('-').unwrap();
        let start: usize = a.parse().unwrap();
        let end: usize = if z.is_empty() { body.len().saturating_sub(1) } else { z.parse::<usize>().unwrap().min(body.len().saturating_sub(1)) };
        if start > end {
            let whole = format!("bytes */{}", body.len());
            return Response::builder().status(416).header("content-range", whole).body(empty()).unwrap();
        }
        return Response::builder()
            .status(206)
            .header("content-length", end + 1 - start)
            .header("content-type", ctype.as_str())
            .header("content-range", format!("bytes {}-{}/{}", start, end, body.len()))
            .header("accept-ranges", "bytes")
            .body(body_of(Bytes::copy_from_slice(&body[start..=end]), wait, piece, b.cut_after, open))
            .unwrap();
    }
    Response::builder()
        .status(200)
        .header("content-length", body.len())
        .header("content-type", ctype.as_str())
        .body(body_of(Bytes::copy_from_slice(body), wait, piece, b.cut_after, open))
        .unwrap()
}
