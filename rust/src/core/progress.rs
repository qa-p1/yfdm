//! Byte counters shared between download workers and the reporter.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio_util::sync::CancellationToken;

#[derive(Clone, Default)]
pub struct Counter {
    pub done: Arc<AtomicU64>,
    pub total: Arc<AtomicU64>,
}

impl Counter {
    pub fn add(&self, n: u64) {
        self.done.fetch_add(n, Ordering::Relaxed);
    }
    pub fn sub(&self, n: u64) {
        self.done.fetch_sub(n, Ordering::Relaxed);
    }
    pub fn set_done(&self, n: u64) {
        self.done.store(n, Ordering::Relaxed);
    }
    pub fn set_total(&self, n: u64) {
        self.total.store(n, Ordering::Relaxed);
    }
    pub fn done(&self) -> u64 {
        self.done.load(Ordering::Relaxed)
    }
    pub fn total(&self) -> u64 {
        self.total.load(Ordering::Relaxed)
    }
}

/// A shared speed limit. Every reader reserves time for the bytes it read, so
/// any number of connections together stay at the rate.
#[derive(Default)]
pub struct Limiter {
    rate: AtomicU64,
    next: Mutex<Option<Instant>>,
}

impl Limiter {
    /// Bytes per second; 0 means no limit.
    pub fn set(&self, rate: u64) {
        self.rate.store(rate, Ordering::Relaxed);
        *self.next.lock().unwrap() = None;
    }

    pub async fn take(&self, bytes: usize) {
        let rate = self.rate.load(Ordering::Relaxed);
        if rate == 0 {
            return;
        }
        let wait = {
            let mut next = self.next.lock().unwrap();
            let now = Instant::now();
            let from = next.filter(|n| *n > now).unwrap_or(now);
            let until = from + Duration::from_secs_f64(bytes as f64 / rate as f64);
            *next = Some(until);
            until - now
        };
        // At most two seconds, so a raised limit is felt soon.
        tokio::time::sleep(wait.min(Duration::from_secs(2))).await;
    }
}

#[derive(Clone)]
pub struct Ctl {
    pub cancel: CancellationToken,
    pub counter: Counter,
    /// The whole app's limit and this job's own.
    pub limits: Vec<Arc<Limiter>>,
    pub connections: usize,
    /// Ends a live recording and keeps what is there.
    pub finish: CancellationToken,
}

impl Ctl {
    pub fn new() -> Self {
        Self {
            cancel: CancellationToken::new(),
            counter: Counter::default(),
            limits: Vec::new(),
            connections: 6,
            finish: CancellationToken::new(),
        }
    }

    pub async fn throttle(&self, bytes: usize) {
        for l in &self.limits {
            l.take(bytes).await;
        }
    }
}

impl Default for Ctl {
    fn default() -> Self {
        Self::new()
    }
}
