//! Saves a page as one file: styles and images are fetched and written into the
//! HTML itself, scripts are dropped, links point back to the site.

use super::net::{page_client, status_error};
use anyhow::{bail, Result};
use base64::Engine as _;
use futures::{stream, StreamExt};
use regex::{Captures, Regex};
use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;
use url::Url;

/// One picture or stylesheet at most.
const PIECE: usize = 8 << 20;
/// Everything together at most.
const WHOLE: usize = 60 << 20;

macro_rules! re {
    ($name:ident, $re:literal) => {
        static $name: LazyLock<Regex> = LazyLock::new(|| Regex::new($re).expect("regex"));
    };
}
re!(SCRIPT, r"(?is)<script\b.*?</script\s*>|<noscript\b[^>]*>|</noscript\s*>");
re!(STYLE_LINK, r"(?is)<link\b[^>]*>");
re!(IMG, r"(?is)<(?:img|source|image|input|video)\b[^>]*>");
re!(ANCHOR, r#"(?is)(<(?:a|area|form)\b[^>]*?\s(?:href|action)\s*=\s*)("[^"]*"|'[^']*')"#);
re!(CSS_URL, r#"(?i)url\(\s*(?:"([^"]*)"|'([^']*)'|([^)"'\s]+))\s*\)"#);
re!(HEAD, r"(?i)<head\b[^>]*>");
re!(CHARSET, r"(?is)<meta\b[^>]*charset[^>]*>");
re!(SRCSET, r#"(?is)\s(?:data-)?srcset\s*=\s*(?:"[^"]*"|'[^']*')"#);
re!(LAZY, r#"(?is)\sloading\s*=\s*(?:"[^"]*"|'[^']*'|lazy)"#);

fn attr(tag: &str, name: &str) -> Option<String> {
    let re = Regex::new(&format!(r#"(?is)\s{name}\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#)).ok()?;
    let c = re.captures(tag)?;
    let v = c.get(1).or(c.get(2)).or(c.get(3))?.as_str();
    Some(v.replace("&amp;", "&").trim().to_string())
}

fn set_attr(tag: &str, name: &str, value: &str) -> String {
    let re = Regex::new(&format!(r#"(?is)\s{name}\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>"']+)"#)).expect("regex");
    let tag = re.replace_all(tag, "");
    let end = tag.trim_end_matches('>').trim_end_matches('/').len();
    format!("{} {name}=\"{value}\"{}", &tag[..end].trim_end(), &tag[end..])
}

/// Where a picture really is: pages that load late keep it in a data attribute.
fn picture(tag: &str) -> Option<String> {
    let real = |s: String| (!s.is_empty() && !s.starts_with("data:") && !s.starts_with("blob:")).then_some(s);
    let largest = |set: String| set.split(", ").filter_map(|p| p.split_whitespace().next()).last().map(str::to_string);
    if tag[1..].to_ascii_lowercase().starts_with("video") {
        return attr(tag, "poster").and_then(real);
    }
    attr(tag, "data-src")
        .and_then(real)
        .or_else(|| attr(tag, "data-original").and_then(real))
        .or_else(|| attr(tag, "src").and_then(real))
        .or_else(|| attr(tag, "srcset").and_then(largest).and_then(real))
}

struct Piece {
    mime: String,
    body: Vec<u8>,
}

async fn get(url: &str, referer: &str) -> Result<Piece> {
    let resp = page_client().get(url).header("Referer", referer).send().await?;
    if !resp.status().is_success() {
        bail!(status_error(resp.status().as_u16()));
    }
    let mime = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .map(|v| v.split(';').next().unwrap_or("").trim().to_string())
        .unwrap_or_default();
    let mut body = Vec::new();
    let mut s = resp.bytes_stream();
    while let Some(b) = s.next().await {
        body.extend_from_slice(&b?);
        if body.len() > PIECE {
            bail!("too big");
        }
    }
    Ok(Piece { mime, body })
}

/// Fetch every address once, several at a time, and count what is missing.
async fn get_all(urls: HashSet<String>, referer: &str, left: &mut usize, missed: &mut u32) -> HashMap<String, Piece> {
    let mut out = HashMap::new();
    let mut s = stream::iter(urls.into_iter().map(|u| async move {
        let r = get(&u, referer).await;
        (u, r)
    }))
    .buffer_unordered(8);
    while let Some((u, r)) = s.next().await {
        match r {
            Ok(p) if p.body.len() <= *left => {
                *left -= p.body.len();
                out.insert(u, p);
            }
            _ => *missed += 1,
        }
    }
    out
}

fn data_uri(p: &Piece) -> String {
    let mime = if p.mime.is_empty() { "application/octet-stream" } else { &p.mime };
    format!("data:{mime};base64,{}", base64::engine::general_purpose::STANDARD.encode(&p.body))
}

fn css_urls(css: &str, base: &Url) -> Vec<String> {
    CSS_URL
        .captures_iter(css)
        .filter_map(|c| c.get(1).or(c.get(2)).or(c.get(3)).map(|m| m.as_str().to_string()))
        .filter(|u| !u.is_empty() && !u.starts_with("data:") && !u.starts_with('#'))
        .filter_map(|u| base.join(&u).ok())
        .map(String::from)
        .collect()
}

fn css_with(css: &str, base: &Url, pieces: &HashMap<String, Piece>) -> String {
    CSS_URL
        .replace_all(css, |c: &Captures| {
            let u = c.get(1).or(c.get(2)).or(c.get(3)).map(|m| m.as_str()).unwrap_or("");
            match base.join(u).ok().map(String::from) {
                Some(full) if !u.starts_with("data:") && !u.starts_with('#') => match pieces.get(&full) {
                    Some(p) => format!("url(\"{}\")", data_uri(p)),
                    None => format!("url(\"{full}\")"),
                },
                _ => c[0].to_string(),
            }
        })
        .into_owned()
}

pub async fn bundle(url: &str) -> Result<(String, u32)> {
    let resp = page_client().get(url).send().await?;
    if !resp.status().is_success() {
        bail!(status_error(resp.status().as_u16()));
    }
    let base = resp.url().clone();
    let html = resp.text().await?;
    let html = SCRIPT.replace_all(&html, "").into_owned();
    let mut left = WHOLE;
    let mut missed = 0;

    let sheet = |tag: &str| {
        let rel = attr(tag, "rel").unwrap_or_default().to_ascii_lowercase();
        (rel.split_whitespace().any(|r| r == "stylesheet")).then(|| attr(tag, "href")).flatten().and_then(|h| base.join(&h).ok())
    };
    let sheets: HashSet<String> = STYLE_LINK.find_iter(&html).filter_map(|m| sheet(m.as_str())).map(String::from).collect();
    let sheets = get_all(sheets, base.as_str(), &mut left, &mut missed).await;

    let mut wanted: HashSet<String> = IMG.find_iter(&html).filter_map(|m| picture(m.as_str())).filter_map(|u| base.join(&u).ok()).map(String::from).collect();
    for (u, p) in &sheets {
        if let Ok(b) = Url::parse(u) {
            wanted.extend(css_urls(&String::from_utf8_lossy(&p.body), &b));
        }
    }
    let pieces = get_all(wanted, base.as_str(), &mut left, &mut missed).await;

    let html = STYLE_LINK.replace_all(&html, |c: &Captures| {
        let tag = &c[0];
        match sheet(tag) {
            Some(u) => match sheets.get(u.as_str()) {
                Some(p) => {
                    let css = css_with(&String::from_utf8_lossy(&p.body), &u, &pieces).replace("</style", "<\\/style");
                    let media = attr(tag, "media").map(|m| format!(" media=\"{}\"", m.replace('"', ""))).unwrap_or_default();
                    format!("<style{media}>{css}</style>")
                }
                None => set_attr(tag, "href", u.as_str()),
            },
            // Preloads and icons only make sense on the live page.
            None => String::new(),
        }
    });
    let html = IMG.replace_all(&html, |c: &Captures| {
        let tag = SRCSET.replace_all(&c[0], "").into_owned();
        let tag = LAZY.replace_all(&tag, "").into_owned();
        let Some(full) = picture(&c[0]).and_then(|u| base.join(&u).ok()) else { return tag };
        let name = if tag[1..].to_ascii_lowercase().starts_with("video") { "poster" } else { "src" };
        match pieces.get(full.as_str()) {
            Some(p) => set_attr(&tag, name, &data_uri(p)),
            None => set_attr(&tag, name, full.as_str()),
        }
    });
    let html = ANCHOR.replace_all(&html, |c: &Captures| {
        let quoted = &c[2];
        let raw = quoted[1..quoted.len() - 1].replace("&amp;", "&");
        if raw.starts_with('#') || raw.to_ascii_lowercase().starts_with("javascript:") {
            return c[0].to_string();
        }
        match base.join(&raw) {
            Ok(u) => format!("{}\"{}\"", &c[1], u.as_str().replace('&', "&amp;").replace('"', "%22")),
            Err(_) => c[0].to_string(),
        }
    });
    // Written as UTF-8 whatever the site used.
    let html = CHARSET.replace_all(&html, "");
    let head = format!("<meta charset=\"utf-8\"><!-- Saved from {} -->", base.as_str().replace("--", "%2D%2D"));
    let html = match HEAD.find(&html) {
        Some(m) => format!("{}{head}{}", &html[..m.end()], &html[m.end()..]),
        None => format!("{head}{html}"),
    };
    Ok((html, missed))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::testserver::{serve_routes, Behavior};

    #[tokio::test(flavor = "multi_thread")]
    async fn puts_styles_and_images_inside() {
        let page = r##"<html><head><meta charset="iso-8859-1"><link rel="stylesheet" href="/a/s.css"><link rel="preload" href="/x.js">
<script>track()</script></head><body><noscript><img src="/n.png"></noscript><img class="hero" src="/p.png" srcset="/big.png 2x" loading="lazy"/>
<img src="data:image/gif;base64,AA" data-src="late.png"><img src=/gone.png><a href="/next?a=1&amp;b=2">n</a><a href="#top">t</a></body></html>"##;
        let mut r = HashMap::new();
        r.insert("/d/page".to_string(), (page.as_bytes().to_vec(), "text/html".to_string()));
        r.insert("/a/s.css".into(), (b"body{background:url(bg.png)}".to_vec(), "text/css".into()));
        r.insert("/a/bg.png".into(), (b"BG".to_vec(), "image/png".into()));
        for p in ["/p.png", "/d/late.png", "/n.png"] {
            r.insert(p.into(), (b"PNG".to_vec(), "image/png".into()));
        }
        let srv = serve_routes(r, Behavior::default()).await;
        let (html, missed) = bundle(&srv.url("/d/page")).await.unwrap();
        assert_eq!(missed, 1, "gone.png");
        assert!(html.contains("<style>body{background:url(\"data:image/png;base64,Qkc=\")}</style>"), "{html}");
        assert!(html.contains("<img class=\"hero\" src=\"data:image/png;base64,UE5H\"/>"), "{html}");
        assert_eq!(html.matches("base64,UE5H").count(), 3);
        assert!(html.contains(&format!("src=\"{}\"", srv.url("/gone.png"))));
        assert!(html.contains(&format!("href=\"{}\"", srv.url("/next?a=1&amp;b=2"))));
        assert!(html.contains("href=\"#top\""));
        assert!(!html.contains("track()") && !html.contains("srcset") && !html.contains("x.js") && !html.contains("iso-8859"));
        assert!(html.contains("<meta charset=\"utf-8\"><!-- Saved from http://"));
    }
}
