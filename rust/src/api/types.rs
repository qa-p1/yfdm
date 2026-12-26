//! Data shared with the Flutter side.

#[derive(Debug, Clone, PartialEq)]
pub enum PartKind {
    /// One URL, fetched with several connections.
    Http,
    /// An HLS playlist URL.
    Hls,
    /// A list of fragment URLs, concatenated in order.
    Segments,
}

#[derive(Debug, Clone)]
pub struct PartSpec {
    pub kind: PartKind,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub size_hint: Option<u64>,
    pub ext: String,
    pub init_url: Option<String>,
    pub segment_urls: Vec<String>,
    /// Nice to have (subtitles, a cover): the job goes on without it.
    pub optional: bool,
    /// Keep recording a live stream until it ends or `job_finish`.
    pub live: bool,
}

#[derive(Debug, Clone)]
pub struct JobSpec {
    pub id: String,
    pub dir: String,
    pub stem: String,
    pub ext: String,
    pub parts: Vec<PartSpec>,
    /// Join the parts (video + audio) into one file.
    pub mux: bool,
    /// Leave the parts in the job's work folder (`part0`, `part1`...) and
    /// report that folder as the path, for the app to finish the file itself.
    pub keep_parts: bool,
    /// Connections per file.
    pub connections: u32,
    /// Bytes per second for this job alone; 0 for no limit.
    pub speed_limit: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum JobState {
    Queued,
    Running,
    Paused,
    Merging,
    Done,
    Failed,
    Cancelled,
}

#[derive(Debug, Clone)]
pub struct JobEvent {
    pub id: String,
    pub state: JobState,
    pub done: u64,
    pub total: u64,
    pub speed: u64,
    pub path: Option<String>,
    pub error: Option<String>,
    pub error_kind: Option<String>,
    pub note: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum LinkKind {
    File,
    Stream,
    Page,
}

#[derive(Debug, Clone)]
pub struct FoundMedia {
    pub url: String,
    /// "video", "audio" or "stream"
    pub kind: String,
    pub mime: Option<String>,
}

#[derive(Debug, Clone)]
pub struct FoundFile {
    pub url: String,
    pub name: String,
    pub ext: String,
}

#[derive(Debug, Clone)]
pub struct LinkProbe {
    pub final_url: String,
    pub kind: LinkKind,
    pub status: u16,
    pub mime: Option<String>,
    pub size: Option<u64>,
    pub file_name: Option<String>,
    pub title: Option<String>,
    pub description: Option<String>,
    pub site_name: Option<String>,
    pub thumbnail: Option<String>,
    pub media: Vec<FoundMedia>,
    pub images: Vec<String>,
    pub files: Vec<FoundFile>,
}

#[derive(Debug, Clone)]
pub struct StreamVariant {
    pub url: String,
    pub bandwidth: u64,
    pub width: Option<u64>,
    pub height: Option<u64>,
    pub codecs: Option<String>,
    pub audio_url: Option<String>,
}

/// Checksums of a file, in lowercase hex.
#[derive(Debug, Clone)]
pub struct FileSums {
    pub md5: String,
    pub sha1: String,
    pub sha256: String,
}
