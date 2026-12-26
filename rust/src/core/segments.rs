//! Streams delivered in pieces: HLS playlists (with AES-128) and DASH
//! fragment lists. Pieces are fetched several at a time and written in order.

use super::net::{dl_client, MAX_CONNECTIONS, page_client, retry_after, status_error, with_headers, NetError};
use super::progress::Ctl;
use aes::cipher::{block_padding::Pkcs7, BlockModeDecrypt, KeyIvInit};
use anyhow::{anyhow, bail, Context, Result};
use futures::{stream, FutureExt, StreamExt};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use url::Url;

type Aes128CbcDec = cbc::Decryptor<aes::Aes128>;

#[derive(Debug, Clone, PartialEq)]
pub struct Key {
    pub url: String,
    pub iv: Option<[u8; 16]>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Segment {
    pub url: String,
    /// (length, offset) byte range within `url`.
    pub range: Option<(u64, u64)>,
    pub key: Option<Key>,
    pub seq: u64,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Plan {
    pub init: Option<Segment>,
    pub segments: Vec<Segment>,
    pub live: bool,
    /// Seconds a piece lasts at most: how often a live playlist grows.
    pub target: u64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Variant {
    pub url: String,
    pub bandwidth: u64,
    pub width: Option<u64>,
    pub height: Option<u64>,
    pub codecs: Option<String>,
    pub audio_url: Option<String>,
}

pub enum Playlist {
    Master(Vec<Variant>),
    Media(Plan),
}

fn join(base: &Url, s: &str) -> Result<String> {
    Ok(base.join(s).with_context(|| format!("bad url {s}"))?.to_string())
}

fn parse_iv(s: &str) -> Option<[u8; 16]> {
    let hex = s.trim_start_matches("0x").trim_start_matches("0X");
    if hex.len() != 32 {
        return None;
    }
    let mut out = [0u8; 16];
    for i in 0..16 {
        out[i] = u8::from_str_radix(&hex[i * 2..i * 2 + 2], 16).ok()?;
    }
    Some(out)
}

pub fn parse_playlist(text: &str, base_url: &str) -> Result<Playlist> {
    let base = Url::parse(base_url)?;
    // m3u8-rs rejects METHOD=NONE without an IV (the spec says the opposite).
    let text: String = text
        .lines()
        .map(|l| {
            let t = l.trim();
            if t.starts_with("#EXT-X-KEY:") && t.contains("METHOD=NONE") && !t.contains("IV=") {
                format!("{t},IV=0x00000000000000000000000000000000")
            } else {
                l.to_string()
            }
        })
        .collect::<Vec<_>>()
        .join("\n");
    match m3u8_rs::parse_playlist_res(text.as_bytes()) {
        Ok(m3u8_rs::Playlist::MasterPlaylist(m)) => {
            let mut audio: HashMap<String, String> = HashMap::new();
            for alt in &m.alternatives {
                if alt.media_type == m3u8_rs::AlternativeMediaType::Audio {
                    if let Some(uri) = &alt.uri {
                        let entry = audio.entry(alt.group_id.clone()).or_default();
                        if entry.is_empty() || alt.default {
                            *entry = join(&base, uri)?;
                        }
                    }
                }
            }
            let mut vs = Vec::new();
            for v in m.variants.iter().filter(|v| !v.is_i_frame) {
                vs.push(Variant {
                    url: join(&base, &v.uri)?,
                    bandwidth: v.bandwidth,
                    width: v.resolution.map(|r| r.width),
                    height: v.resolution.map(|r| r.height),
                    codecs: v.codecs.clone(),
                    audio_url: v.audio.as_ref().and_then(|g| audio.get(g).cloned()),
                });
            }
            vs.sort_by(|a, b| b.bandwidth.cmp(&a.bandwidth));
            Ok(Playlist::Master(vs))
        }
        Ok(m3u8_rs::Playlist::MediaPlaylist(m)) => {
            let mut plan = Plan { live: !m.end_list, target: m.target_duration, ..Default::default() };
            let mut key: Option<Key> = None;
            let mut map: Option<Segment> = None;
            let mut last_end: HashMap<String, u64> = HashMap::new();
            for (i, s) in m.segments.iter().enumerate() {
                let seq = m.media_sequence + i as u64;
                if let Some(k) = &s.key {
                    key = match k.method {
                        m3u8_rs::KeyMethod::None => None,
                        m3u8_rs::KeyMethod::AES128 => Some(Key {
                            url: join(&base, k.uri.as_deref().ok_or_else(|| anyhow!("key without uri"))?)?,
                            iv: k.iv.as_deref().and_then(parse_iv),
                        }),
                        _ => bail!("this stream is protected (DRM)"),
                    };
                }
                if let Some(mp) = &s.map {
                    let url = join(&base, &mp.uri)?;
                    let range = mp.byte_range.as_ref().map(|r| (r.length, r.offset.unwrap_or(0)));
                    map = Some(Segment { url, range, key: None, seq: 0 });
                }
                if plan.init.is_none() {
                    plan.init = map.clone();
                }
                let url = join(&base, &s.uri)?;
                let range = s.byte_range.as_ref().map(|r| {
                    let off = r.offset.unwrap_or_else(|| *last_end.get(&url).unwrap_or(&0));
                    (r.length, off)
                });
                if let Some((len, off)) = range {
                    last_end.insert(url.clone(), off + len);
                }
                plan.segments.push(Segment { url, range, key: key.clone(), seq });
            }
            Ok(Playlist::Media(plan))
        }
        Err(e) => bail!("not a playlist: {e}"),
    }
}

pub async fn fetch_text(url: &str, headers: &[(String, String)]) -> Result<String> {
    let resp = with_headers(page_client().get(url), headers).send().await?;
    let status = resp.status().as_u16();
    if !(200..300).contains(&status) {
        bail!(status_error(status));
    }
    Ok(resp.text().await?)
}

/// Resolve a playlist URL to a media plan, choosing the best variant of a master.
pub async fn load_plan(url: &str, headers: &[(String, String)]) -> Result<Plan> {
    Ok(resolve_plan(url, headers).await?.1)
}

/// The media playlist's own address, and what is in it.
async fn resolve_plan(url: &str, headers: &[(String, String)]) -> Result<(String, Plan)> {
    let text = fetch_text(url, headers).await?;
    match parse_playlist(&text, url)? {
        Playlist::Media(p) => Ok((url.to_string(), p)),
        Playlist::Master(vs) => {
            let best = vs.first().ok_or_else(|| anyhow!("empty playlist"))?;
            let text = fetch_text(&best.url, headers).await?;
            match parse_playlist(&text, &best.url)? {
                Playlist::Media(p) => Ok((best.url.clone(), p)),
                Playlist::Master(_) => bail!("nested master playlist"),
            }
        }
    }
}

pub async fn variants(url: &str, headers: &[(String, String)]) -> Result<Vec<Variant>> {
    let text = fetch_text(url, headers).await?;
    Ok(match parse_playlist(&text, url)? {
        Playlist::Master(vs) => vs,
        Playlist::Media(_) => Vec::new(),
    })
}

#[derive(Serialize, Deserialize, Debug, Default)]
struct State {
    next: usize,
    bytes: u64,
    /// Live only: the number of the next piece wanted.
    #[serde(default)]
    seq: Option<u64>,
}

fn state_path(dest: &Path) -> PathBuf {
    PathBuf::from(format!("{}.state", dest.display()))
}

/// Bytes shown as progress that are taken back when they turn out useless.
struct Shown<'a> {
    ctl: &'a Ctl,
    bytes: u64,
}

impl Drop for Shown<'_> {
    fn drop(&mut self) {
        self.ctl.counter.sub(self.bytes);
    }
}

/// `count` shows the bytes as progress while they arrive.
async fn get_bytes(seg: &Segment, headers: &[(String, String)], ctl: &Ctl, count: bool) -> Result<Vec<u8>> {
    let mut attempt = 0u32;
    loop {
        attempt += 1;
        let mut rb = with_headers(dl_client().get(&seg.url), headers).header("Accept-Encoding", "identity");
        if let Some((len, off)) = seg.range {
            rb = rb.header("Range", format!("bytes={}-{}", off, off + len - 1));
        }
        let mut out = Vec::new();
        let mut shown = Shown { ctl, bytes: 0 };
        let mut wait = Duration::ZERO;
        let res: Result<()> = async {
            let mut resp = tokio::select! {
                _ = ctl.cancel.cancelled() => bail!(NetError::Stopped),
                r = rb.send() => r?,
            };
            let status = resp.status().as_u16();
            if !(200..300).contains(&status) {
                wait = retry_after(&resp).unwrap_or_default();
                bail!(status_error(status));
            }
            out.reserve(resp.content_length().unwrap_or(0).min(64 << 20) as usize);
            loop {
                let next = tokio::select! {
                    _ = ctl.cancel.cancelled() => bail!(NetError::Stopped),
                    next = resp.chunk() => next?,
                };
                let Some(b) = next else { return Ok(()) };
                out.extend_from_slice(&b);
                if count {
                    ctl.counter.add(b.len() as u64);
                    shown.bytes += b.len() as u64;
                }
                ctl.throttle(b.len()).await;
            }
        }
        .await;
        let Err(e) = res else {
            shown.bytes = 0;
            return Ok(out);
        };
        drop(shown);
        let fatal = matches!(e.downcast_ref::<NetError>(), Some(NetError::Stopped) | Some(NetError::Expired(_)) | Some(NetError::Status(404)));
        if fatal || attempt >= 6 {
            return Err(e);
        }
        tokio::select! {
            _ = ctl.cancel.cancelled() => bail!(NetError::Stopped),
            _ = tokio::time::sleep(wait.max(Duration::from_millis(300 * 2u64.pow(attempt.min(5) - 1)))) => {}
        }
    }
}

fn decrypt(mut data: Vec<u8>, key: &[u8], iv: [u8; 16]) -> Result<Vec<u8>> {
    let k: [u8; 16] = key.try_into().map_err(|_| anyhow!("bad key length"))?;
    let len = Aes128CbcDec::new(&k.into(), &iv.into())
        .decrypt_padded::<Pkcs7>(&mut data)
        .map_err(|_| anyhow!("could not decrypt segment"))?
        .len();
    data.truncate(len);
    Ok(data)
}

fn seq_iv(seq: u64) -> [u8; 16] {
    let mut iv = [0u8; 16];
    iv[8..].copy_from_slice(&seq.to_be_bytes());
    iv
}

type Keys = Arc<Mutex<HashMap<String, Vec<u8>>>>;

/// One piece, decrypted when the playlist says it is encrypted.
async fn fetch_piece(seg: &Segment, headers: &[(String, String)], keys: &Keys, ctl: &Ctl, count: bool) -> Result<Vec<u8>> {
    let data = get_bytes(seg, headers, ctl, count).await?;
    let Some(k) = &seg.key else { return Ok(data) };
    let cached = keys.lock().unwrap().get(&k.url).cloned();
    let key = match cached {
        Some(key) => key,
        None => {
            let key = get_bytes(&Segment { url: k.url.clone(), range: None, key: None, seq: 0 }, headers, ctl, false).await?;
            keys.lock().unwrap().insert(k.url.clone(), key.clone());
            key
        }
    };
    let iv = k.iv.unwrap_or_else(|| seq_iv(seg.seq));
    tokio::task::block_in_place(|| decrypt(data, &key, iv))
}

/// How long pieces of this stream usually take: (how many, seconds in all).
type Usual = Arc<Mutex<(u32, f64)>>;

/// One piece; when it takes far longer than the others did, it is asked for
/// again on another connection, and the first answer counts.
async fn fetch_soon(seg: &Segment, headers: &[(String, String)], keys: &Keys, ctl: &Ctl, count: bool, usual: &Usual) -> Result<Vec<u8>> {
    let began = std::time::Instant::now();
    let one = std::pin::pin!(fetch_piece(seg, headers, keys, ctl, count));
    let late = async {
        loop {
            let (n, all) = *usual.lock().unwrap();
            if n >= 3 && began.elapsed().as_secs_f64() > (4.0 * all / n as f64).max(2.0) {
                break;
            }
            tokio::time::sleep(Duration::from_millis(250)).await;
        }
        // The first one shows its bytes already.
        fetch_piece(seg, headers, keys, ctl, false).await
    };
    let r = match futures::future::select(one, std::pin::pin!(late)).await {
        futures::future::Either::Left((r, _)) => r,
        futures::future::Either::Right((Ok(b), _)) => {
            if count {
                ctl.counter.add(b.len() as u64);
            }
            Ok(b)
        }
        futures::future::Either::Right((Err(_), one)) => one.await,
    };
    if r.is_ok() {
        let mut u = usual.lock().unwrap();
        *u = (u.0 + 1, u.1 + began.elapsed().as_secs_f64());
    }
    r
}

/// The pieces in order, several on their way at a time. One that takes long
/// does not stop the next ones from starting; those wait in memory.
fn pieces(segs: Vec<Segment>, headers: &[(String, String)], ctl: &Ctl, count: bool) -> impl futures::Stream<Item = Result<Vec<u8>>> {
    let n = ctl.connections.clamp(1, MAX_CONNECTIONS);
    let places = Arc::new(tokio::sync::Semaphore::new(n));
    let keys: Keys = Arc::default();
    let usual: Usual = Arc::default();
    let headers: Arc<[(String, String)]> = headers.into();
    // Dropping the stream stops what is still under way.
    let gone = ctl.cancel.child_token();
    let ctl = Ctl { cancel: gone.clone(), ..ctl.clone() };
    let guard = gone.drop_guard();
    stream::iter(segs)
        .map(move |seg| {
            let _ = &guard;
            let (places, keys, headers, ctl, usual) = (places.clone(), keys.clone(), headers.clone(), ctl.clone(), usual.clone());
            let task = tokio::spawn(async move {
                let _place = places.acquire_owned().await?;
                fetch_soon(&seg, &headers, &keys, &ctl, count, &usual).await
            });
            async move { task.await? }
        })
        .buffered(n * 2)
}

/// Record a live stream until it ends or `ctl.finish` asks to stop. Starts with
/// everything the playlist still holds. A pause leaves a gap when it is longer
/// than what the playlist keeps.
pub async fn record(url: &str, headers: &[(String, String)], dest: &Path, ctl: &Ctl) -> Result<()> {
    let (media_url, mut plan) = resolve_plan(url, headers).await?;
    if !plan.live {
        return download(&plan, headers, dest, ctl).await;
    }
    let mut st: State = std::fs::read_to_string(state_path(dest))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .filter(|s: &State| s.seq.is_some() && dest.exists())
        .unwrap_or_default();
    let mut file = std::fs::OpenOptions::new().create(true).write(true).truncate(false).open(dest)?;
    file.set_len(st.bytes)?;
    std::io::Seek::seek(&mut file, std::io::SeekFrom::End(0))?;
    if st.bytes == 0 {
        if let Some(init) = &plan.init {
            let b = get_bytes(init, headers, ctl, false).await?;
            file.write_all(&b)?;
            st.bytes = b.len() as u64;
        }
    }
    ctl.counter.set_done(st.bytes);
    let mut misses = 0;
    loop {
        let from = st.seq.unwrap_or(0);
        let new: Vec<Segment> = plan.segments.iter().filter(|s| s.seq >= from).cloned().collect();
        let numbers: Vec<u64> = new.iter().map(|s| s.seq).collect();
        let mut fetched = std::pin::pin!(pieces(new, headers, ctl, false));
        for seq in numbers {
            let Some(got) = fetched.next().await else { break };
            match got {
                Ok(b) => {
                    file.write_all(&b)?;
                    st.bytes += b.len() as u64;
                    ctl.counter.set_done(st.bytes);
                }
                Err(e) if matches!(e.downcast_ref::<NetError>(), Some(NetError::Stopped)) => {
                    file.flush()?;
                    save(dest, &st);
                    return Err(e);
                }
                // One lost piece is a short gap, not the end of the recording.
                Err(e) if st.bytes == 0 => return Err(e),
                Err(_) => {}
            }
            st.seq = Some(seq + 1);
            save(dest, &st);
            if ctl.finish.is_cancelled() {
                break;
            }
        }
        if !plan.live || ctl.finish.is_cancelled() {
            break;
        }
        tokio::select! {
            _ = ctl.cancel.cancelled() => {
                file.flush()?;
                save(dest, &st);
                bail!(NetError::Stopped);
            }
            _ = ctl.finish.cancelled() => break,
            _ = tokio::time::sleep(Duration::from_millis((plan.target * 500).clamp(500, 6000))) => {}
        }
        match fetch_text(&media_url, headers).await.and_then(|t| parse_playlist(&t, &media_url)) {
            Ok(Playlist::Media(p)) => {
                plan = p;
                misses = 0;
            }
            Ok(Playlist::Master(_)) => break,
            // Many sites just take the playlist away when the stream is over.
            Err(_) => {
                misses += 1;
                plan.segments.clear();
                if misses >= 6 {
                    break;
                }
            }
        }
    }
    file.flush()?;
    ctl.counter.set_total(st.bytes);
    let _ = std::fs::remove_file(state_path(dest));
    Ok(())
}

/// Download every piece of `plan` into `dest`, in order. Resumable.
pub async fn download(plan: &Plan, headers: &[(String, String)], dest: &Path, ctl: &Ctl) -> Result<()> {
    let mut st: State = std::fs::read_to_string(state_path(dest))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default();
    let mut file = if st.next > 0 && dest.exists() {
        let f = std::fs::OpenOptions::new().write(true).open(dest)?;
        f.set_len(st.bytes)?;
        let mut f = f;
        use std::io::Seek;
        f.seek(std::io::SeekFrom::End(0))?;
        f
    } else {
        st = State::default();
        let mut f = std::fs::File::create(dest)?;
        if let Some(init) = &plan.init {
            let b = get_bytes(init, headers, ctl, false).await?;
            f.write_all(&b)?;
            st.bytes = b.len() as u64;
        }
        f
    };
    ctl.counter.set_done(st.bytes);

    let total_pieces = plan.segments.len();
    let todo = plan.segments[st.next.min(total_pieces)..].to_vec();
    let mut fetched = std::pin::pin!(pieces(todo, headers, ctl, true));

    let mut written_pieces = st.next;
    loop {
        let next = tokio::select! {
            _ = ctl.cancel.cancelled() => None,
            n = fetched.next() => Some(n),
        };
        match next {
            None => {
                // What is complete already need not be fetched again.
                while let Some(Some(Ok(bytes))) = fetched.next().now_or_never() {
                    tokio::task::block_in_place(|| file.write_all(&bytes))?;
                    st.next += 1;
                    st.bytes += bytes.len() as u64;
                }
                ctl.counter.set_done(st.bytes);
                save(dest, &st);
                bail!(NetError::Stopped);
            }
            Some(None) => break,
            Some(Some(Err(e))) => {
                save(dest, &st);
                return Err(e);
            }
            Some(Some(Ok(bytes))) => {
                tokio::task::block_in_place(|| file.write_all(&bytes))?;
                written_pieces += 1;
                st.next = written_pieces;
                st.bytes += bytes.len() as u64;
                // Estimate the total from the average piece so far.
                let avg = st.bytes / written_pieces.max(1) as u64;
                ctl.counter.set_total((avg * total_pieces as u64).max(ctl.counter.done()));
                if written_pieces % 8 == 0 {
                    save(dest, &st);
                }
            }
        }
    }
    ctl.counter.set_done(st.bytes);
    ctl.counter.set_total(st.bytes);
    let _ = std::fs::remove_file(state_path(dest));
    Ok(())
}

fn save(dest: &Path, st: &State) {
    if let Ok(s) = serde_json::to_string(st) {
        let _ = std::fs::write(state_path(dest), s);
    }
}

/// A plain list of URLs (DASH fragments) as a plan.
pub fn plan_from_urls(init: Option<String>, urls: Vec<String>) -> Plan {
    Plan {
        init: init.map(|url| Segment { url, range: None, key: None, seq: 0 }),
        segments: urls.into_iter().enumerate().map(|(i, url)| Segment { url, range: None, key: None, seq: i as u64 }).collect(),
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::testserver::{serve_routes, Behavior};
    use aes::cipher::BlockModeEncrypt;

    type Enc = cbc::Encryptor<aes::Aes128>;

    #[test]
    fn parses_master_with_audio_groups() {
        let m = "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",NAME=\"en\",DEFAULT=YES,URI=\"audio/en.m3u8\"\n\
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS=\"avc1.4d401e,mp4a.40.2\",AUDIO=\"a\"\nlow/index.m3u8\n\
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080\nhttps://cdn.example/high.m3u8\n";
        let Playlist::Master(vs) = parse_playlist(m, "https://x.example/v/master.m3u8").unwrap() else { panic!() };
        assert_eq!(vs.len(), 2);
        assert_eq!(vs[0].height, Some(1080));
        assert_eq!(vs[0].url, "https://cdn.example/high.m3u8");
        assert_eq!(vs[1].url, "https://x.example/v/low/index.m3u8");
        assert_eq!(vs[1].audio_url.as_deref(), Some("https://x.example/v/audio/en.m3u8"));
    }

    #[test]
    fn parses_media_with_keys_map_and_ranges() {
        let m = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:7\n#EXT-X-MAP:URI=\"init.mp4\"\n\
#EXT-X-KEY:METHOD=AES-128,URI=\"k.bin\",IV=0x000102030405060708090a0b0c0d0e0f\n#EXTINF:4,\n#EXT-X-BYTERANGE:100@0\nall.m4s\n\
#EXTINF:4,\n#EXT-X-BYTERANGE:50\nall.m4s\n#EXT-X-KEY:METHOD=NONE\n#EXTINF:4,\nc.m4s\n#EXT-X-ENDLIST\n";
        let Playlist::Media(p) = parse_playlist(m, "https://x.example/p/index.m3u8").unwrap() else { panic!() };
        assert!(!p.live);
        assert_eq!(p.init.as_ref().unwrap().url, "https://x.example/p/init.mp4");
        assert_eq!(p.segments.len(), 3);
        assert_eq!(p.segments[0].seq, 7);
        assert_eq!(p.segments[0].range, Some((100, 0)));
        assert_eq!(p.segments[1].range, Some((50, 100)));
        assert_eq!(p.segments[0].key.as_ref().unwrap().iv.unwrap()[15], 0x0f);
        assert!(p.segments[2].key.is_none());
    }

    #[test]
    fn refuses_drm() {
        let m = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://x\"\n#EXTINF:4,\na.ts\n#EXT-X-ENDLIST\n";
        assert!(parse_playlist(m, "https://x.example/i.m3u8").is_err());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn downloads_encrypted_stream_in_order() {
        let key = [7u8; 16];
        let mut routes = HashMap::new();
        let mut expect = b"INIT".to_vec();
        let mut list = String::from("#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:3\n#EXT-X-MAP:URI=\"/init.mp4\"\n#EXT-X-KEY:METHOD=AES-128,URI=\"/key\"\n");
        for i in 0..20u64 {
            let plain: Vec<u8> = (0..(1000 + i as usize * 37)).map(|j| ((i as usize + j) % 256) as u8).collect();
            expect.extend_from_slice(&plain);
            let enc = Enc::new(&key.into(), &seq_iv(3 + i).into()).encrypt_padded_vec::<Pkcs7>(&plain);
            routes.insert(format!("/s{i}.m4s"), (enc, "video/mp4".to_string()));
            list.push_str(&format!("#EXTINF:2,\n/s{i}.m4s\n"));
        }
        list.push_str("#EXT-X-ENDLIST\n");
        routes.insert("/key".into(), (key.to_vec(), "application/octet-stream".into()));
        routes.insert("/init.mp4".into(), (b"INIT".to_vec(), "video/mp4".into()));
        routes.insert("/v.m3u8".into(), (list.into_bytes(), "application/vnd.apple.mpegurl".into()));
        let srv = serve_routes(routes, Behavior { delay_ms: 3, ..Default::default() }).await;
        let plan = load_plan(&srv.url("/v.m3u8"), &[]).await.unwrap();
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("o.mp4");
        let ctl = Ctl::new();
        download(&plan, &[], &dest, &ctl).await.unwrap();
        assert_eq!(std::fs::read(&dest).unwrap(), expect);
        assert_eq!(ctl.counter.total(), expect.len() as u64);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn a_crawling_piece_is_asked_for_again() {
        let routes: HashMap<_, _> = (0..12u8).map(|i| (format!("/p{i}"), (vec![i; 800_000], "video/mp4".to_string()))).collect();
        // At 80 KB a second this one alone takes ten seconds.
        let srv = serve_routes(routes, Behavior { slow_request: Some(9), ..Default::default() }).await;
        let plan = plan_from_urls(None, (0..12).map(|i| srv.url(&format!("/p{i}"))).collect());
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("o");
        let ctl = Ctl { connections: 2, ..Ctl::new() };
        let t = std::time::Instant::now();
        download(&plan, &[], &dest, &ctl).await.unwrap();
        assert!(t.elapsed().as_secs_f64() < 5.0, "took {:?}", t.elapsed());
        let want: Vec<u8> = (0..12u8).flat_map(|i| vec![i; 800_000]).collect();
        assert!(std::fs::read(&dest).unwrap() == want);
        assert_eq!(ctl.counter.done(), want.len() as u64, "nothing is counted twice");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn records_live_until_told_to_finish() {
        let mut routes = HashMap::new();
        let mut list = String::from("#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:40\n");
        for i in 0..5u8 {
            routes.insert(format!("/l{i}.ts"), (vec![i; 1000], "video/mp2t".to_string()));
            list.push_str(&format!("#EXTINF:1,\n/l{i}.ts\n"));
        }
        routes.insert("/live.m3u8".into(), (list.into_bytes(), "application/vnd.apple.mpegurl".into()));
        let srv = serve_routes(routes, Behavior::default()).await;
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("live.ts");
        let ctl = Ctl::new();
        let finish = ctl.finish.clone();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(1400)).await;
            finish.cancel();
        });
        record(&srv.url("/live.m3u8"), &[], &dest, &ctl).await.unwrap();
        // Read several times over, but each piece is kept once and in order.
        let want: Vec<u8> = (0..5u8).flat_map(|i| vec![i; 1000]).collect();
        assert_eq!(std::fs::read(&dest).unwrap(), want);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn resumes_from_saved_piece() {
        let mut routes = HashMap::new();
        let mut urls = Vec::new();
        let mut expect = Vec::new();
        for i in 0..30u8 {
            let body = vec![i; 4096];
            expect.extend_from_slice(&body);
            routes.insert(format!("/f{i}"), (body, "video/mp4".to_string()));
        }
        let srv = serve_routes(routes, Behavior { delay_ms: 15, ..Default::default() }).await;
        for i in 0..30u8 {
            urls.push(srv.url(&format!("/f{i}")));
        }
        let plan = plan_from_urls(None, urls);
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("o.bin");
        let ctl = Ctl::new();
        let c2 = ctl.clone();
        tokio::spawn(async move {
            // Pieces still on their way count too, six at a time.
            while c2.counter.done() < 4096 * 16 {
                tokio::time::sleep(Duration::from_millis(2)).await;
            }
            c2.cancel.cancel();
        });
        assert!(download(&plan, &[], &dest, &ctl).await.is_err());
        let st: State = serde_json::from_str(&std::fs::read_to_string(state_path(&dest)).unwrap()).unwrap();
        assert!(st.next >= 8);
        download(&plan, &[], &dest, &Ctl::new()).await.unwrap();
        assert_eq!(std::fs::read(&dest).unwrap(), expect);
    }
}
