//! Shared HTTP clients.

use reqwest::{Client, RequestBuilder};
use std::sync::{LazyLock, RwLock};
use std::time::Duration;

pub const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36";

/// Desktop systems also trust their own certificate store (company proxies);
/// phones use the bundled roots.
const NATIVE_ROOTS: bool = cfg!(any(target_os = "windows", target_os = "macos", target_os = "linux"));

struct Clients {
    page: Client,
    dl: Client,
}

static CLIENTS: LazyLock<RwLock<Clients>> = LazyLock::new(|| RwLock::new(build(None).expect("http client")));

fn build(proxy: Option<&str>) -> reqwest::Result<Clients> {
    let base = || -> reqwest::Result<reqwest::ClientBuilder> {
        let b = Client::builder()
            .user_agent(UA)
            .tls_built_in_native_certs(NATIVE_ROOTS)
            .connect_timeout(Duration::from_secs(15))
            .redirect(reqwest::redirect::Policy::limited(10));
        Ok(match proxy {
            Some(p) => b.proxy(reqwest::Proxy::all(p)?),
            None => b,
        })
    };
    Ok(Clients {
        page: base()?.timeout(Duration::from_secs(30)).build()?,
        dl: base()?.no_gzip().no_brotli().read_timeout(Duration::from_secs(40)).pool_max_idle_per_host(16).build()?,
    })
}

/// Send everything through `proxy` (`http://`, `https://` or `socks5://`), or
/// back to the system's own settings with `None`.
pub fn set_proxy(proxy: Option<&str>) -> reqwest::Result<()> {
    let c = build(proxy)?;
    *CLIENTS.write().unwrap() = c;
    Ok(())
}

/// For pages and small documents (decompresses, follows redirects).
pub fn page_client() -> Client {
    CLIENTS.read().unwrap().page.clone()
}

/// For media bytes: no transparent decompression, so byte ranges stay exact.
pub fn dl_client() -> Client {
    CLIENTS.read().unwrap().dl.clone()
}

pub fn with_headers(mut rb: RequestBuilder, headers: &[(String, String)]) -> RequestBuilder {
    for (k, v) in headers {
        // Encoding is ours to decide; a copied Accept-Encoding would break byte ranges.
        if k.eq_ignore_ascii_case("accept-encoding") || k.eq_ignore_ascii_case("range") {
            continue;
        }
        rb = rb.header(k.as_str(), v.as_str());
    }
    rb
}

#[derive(Debug, thiserror::Error)]
pub enum NetError {
    #[error("link expired (HTTP {0})")]
    Expired(u16),
    #[error("server said HTTP {0}")]
    Status(u16),
    #[error("stopped")]
    Stopped,
    /// The file behind the link is not the one this download began with.
    #[error("the file changed on the server")]
    Changed,
}

pub fn status_error(code: u16) -> NetError {
    match code {
        401 | 403 | 410 => NetError::Expired(code),
        c => NetError::Status(c),
    }
}
