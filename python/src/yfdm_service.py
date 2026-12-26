"""Link extraction for yfdm, built on yt-dlp.

Wire protocol (one JSON object per line, UTF-8):

  app -> service   {"op": "hello", "token": "..."}            (first line)
  app -> service   {"id": "a1", "op": "probe", "url": "..."}
  service -> app   {"re": "a1", "ok": true, "result": {...}}
  service -> app   {"re": "a1", "ok": false, "error": {"code": "...", "message": "..."}}
  service -> app   {"re": "a1", "event": "progress", ...}       (downloads)
  service -> app   {"id": "s1", "op": "js", "script": "..."}    (needs a JS engine)
  app -> service   {"re": "s1", "ok": true, "result": "<stdout>"}
"""
from __future__ import annotations

import hmac
import itertools
import json
import os
import re
import shutil
import socket
import sys
import threading
import time
import urllib.parse
import zipfile
from concurrent.futures import Future
from contextlib import contextmanager

_local = threading.local()

# ---------------------------------------------------------------------------
# Connection handling
# ---------------------------------------------------------------------------


class Bridge:
    """One app connection: send lines, and ask the app for things."""

    _ids = itertools.count(1)

    def __init__(self, conn: socket.socket):
        self.conn = conn
        self._wlock = threading.Lock()
        self._pending: dict[str, Future] = {}
        self._plock = threading.Lock()

    def send(self, obj: dict) -> None:
        data = (json.dumps(obj, ensure_ascii=False, separators=(',', ':')) + '\n').encode('utf-8')
        with self._wlock:
            self.conn.sendall(data)

    def ask(self, op: str, timeout: float = 120, **payload):
        rid = f's{next(self._ids)}'
        fut: Future = Future()
        with self._plock:
            self._pending[rid] = fut
        try:
            self.send({'id': rid, 'op': op, **payload})
            msg = fut.result(timeout=timeout)
        finally:
            with self._plock:
                self._pending.pop(rid, None)
        if not msg.get('ok'):
            raise RuntimeError((msg.get('error') or {}).get('message') or f'{op} failed')
        return msg.get('result')

    def resolve(self, msg: dict) -> None:
        with self._plock:
            fut = self._pending.get(msg.get('re'))
        if fut and not fut.done():
            fut.set_result(msg)

    def fail_all(self) -> None:
        with self._plock:
            for fut in self._pending.values():
                if not fut.done():
                    fut.set_result({'ok': False, 'error': {'message': 'connection closed'}})


def current_bridge() -> Bridge | None:
    return getattr(_local, 'bridge', None)


def serve_connection(conn: socket.socket, token: str, service: 'Service') -> None:
    bridge = Bridge(conn)
    reader = conn.makefile('r', encoding='utf-8', newline='\n')
    try:
        first = reader.readline()
        try:
            hello = json.loads(first)
        except ValueError:
            return
        if hello.get('op') != 'hello' or not hmac.compare_digest(str(hello.get('token', '')), token):
            return
        bridge.send({'re': hello.get('id'), 'ok': True, 'result': service.info()})
        for line in reader:
            line = line.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if 're' in msg:
                bridge.resolve(msg)
            elif 'op' in msg:
                threading.Thread(target=_handle, args=(bridge, service, msg), daemon=True).start()
    except OSError:
        pass
    finally:
        bridge.fail_all()
        try:
            conn.close()
        except OSError:
            pass


def _handle(bridge: Bridge, service: 'Service', msg: dict) -> None:
    _local.bridge = bridge
    rid = msg.get('id')
    try:
        result = service.dispatch(msg, bridge)
        bridge.send({'re': rid, 'ok': True, 'result': result})
    except Exception as e:  # noqa: BLE001 - every failure goes back to the app
        bridge.send({'re': rid, 'ok': False, 'error': classify_error(e)})
    finally:
        _local.bridge = None


# ---------------------------------------------------------------------------
# Errors
# ---------------------------------------------------------------------------

_ERROR_RULES = [
    # Not about the video: YouTube takes this connection for a program for now.
    ('busy', ('not a bot', 'failed to extract any player response', 'your ip is likely being blocked')),
    ('protected', ('drm protected', 'drm-protected', 'is drm')),
    ('login', ('sign in', 'log in', 'login', 'logged-in', 'cookies', 'private', 'members-only',
               'age-restricted', 'confirm your age', 'inappropriate for some users', 'rate-limit')),
    ('geo', ('not available in your country', 'video available in your country', 'geo restrict',
             'geo-restrict', 'your location')),
    ('unavailable', ('video unavailable', 'has been removed', 'does not exist', 'no longer available',
                     'deleted', 'not found', 'http error 404', 'premieres in', 'this live event')),
    ('unsupported', ('unsupported url', 'no video formats found', 'no media found',
                     'unable to extract', 'no video could be found')),
    ('network', ('timed out', 'temporary failure', 'name or service not known', 'connection',
                 'network is unreachable', 'ssl', 'getaddrinfo')),
]


def classify_error(e: BaseException) -> dict:
    text = str(e)
    low = text.lower()
    for code, needles in _ERROR_RULES:
        if any(n in low for n in needles):
            return {'code': code, 'message': _clean(text)}
    return {'code': 'failed', 'message': _clean(text)}


def _clean(text: str) -> str:
    text = text.replace('ERROR: ', '').strip()
    # yt-dlp appends bug-report boilerplate; the app never shows it, but keep logs short.
    cut = text.find('; please report this issue')
    return text[:cut] if cut > 0 else text[:500]


# ---------------------------------------------------------------------------
# JS challenge provider (YouTube): solved by the app's embedded QuickJS
# ---------------------------------------------------------------------------

# YouTube often asks its usual players for a sign-in when none is needed. These
# mostly get an answer all the same, up to 4K and in the formats every device
# plays, and need no JavaScript, which takes a phone many seconds. The usual ones
# are for when these fail, and for people who did sign in.
QUICK_PLAYERS = ('ios_producer', 'visionos')

_YOUTUBE = re.compile(r'https?://(?:[\w-]+\.)?(?:youtube(?:-nocookie)?\.com|youtu\.be)/', re.I)


def _signed_in(cookies: str | None) -> bool:
    """Whether a cookie file holds a sign-in to YouTube."""
    try:
        with open(cookies or '', encoding='utf-8', errors='replace') as f:
            return any('youtube.com' in line and 'LOGIN_INFO' in line for line in f)
    except OSError:
        return False


_JCP_REGISTERED = False

# Where the solved form of YouTube's player is kept, inside yt-dlp's cache.
PLAYERS = 'yfdm-players'

# Links of a playlist all need the same player. One prepares it, the others wait
# and use what it made.
_SOLVING = threading.Lock()


def _players(data_dir: str) -> list[str]:
    """Prepared players, newest first."""
    try:
        root = os.path.join(data_dir, 'cache', PLAYERS)
        return sorted((e.path for e in os.scandir(root)), key=os.path.getmtime, reverse=True)
    except OSError:
        return []


def _drop(paths: list[str]) -> None:
    for path in paths:
        try:
            os.remove(path)
        except OSError:
            pass


def register_js_provider() -> bool:
    """Teach yt-dlp to run its JS challenge solver through the app."""
    global _JCP_REGISTERED
    if _JCP_REGISTERED:
        return True
    try:
        from yt_dlp.extractor.youtube.jsc._builtin.ejs import EJSBaseJCP
        from yt_dlp.extractor.youtube.jsc.provider import register_preference, register_provider
        from yt_dlp.utils._jsruntime import JsRuntimeInfo
    except Exception:  # yt-dlp layout changed; YouTube falls back to formats without JS
        return False

    class YfdmJCP(EJSBaseJCP):
        PROVIDER_NAME = 'yfdm'
        JS_RUNTIME_NAME = 'yfdm-quickjs'
        PROVIDER_VERSION = '1.0.0'
        BUG_REPORT_LOCATION = 'https://github.com/qa-p1/yfdm/issues'
        # Reading the player takes seconds, on a phone many. It stays the same
        # for days, so that is done once for all links.
        _CACHE_SECTION = PLAYERS
        _ENABLE_PREPROCESSED_PLAYER_CACHE = True

        def _real_bulk_solve(self, requests, /):
            root = self.ie.get_param('cachedir')
            kept = lambda: _players(os.path.dirname(root)) if root else []  # noqa: E731
            with _SOLVING:
                try:
                    solved = list(super()._real_bulk_solve(requests))
                    good = not any(r.error for r in solved)
                except Exception:
                    if not kept():
                        raise
                    good = False
                if not good and kept():
                    # Kept by another version of the solver, or half written.
                    _drop(kept())
                    solved = list(super()._real_bulk_solve(requests))
                _drop(kept()[4:])
            yield from solved

        @property
        def runtime_info(self):
            return JsRuntimeInfo('quickjs-ng', 'yfdm', '0.12.0', (0, 12, 0))

        def is_available(self, /) -> bool:
            return current_bridge() is not None and self._available

        def _run_js_runtime(self, stdin: str, /) -> str:
            bridge = current_bridge()
            if bridge is None:
                raise RuntimeError('no JS engine connected')
            return bridge.ask('js', timeout=90, script=stdin)

    register_provider(YfdmJCP)

    @register_preference(YfdmJCP)
    def _prefer(provider, requests) -> int:
        return 10_000

    _JCP_REGISTERED = True
    return True


# ---------------------------------------------------------------------------
# Newer yt-dlp without a new app
# ---------------------------------------------------------------------------


def _updates(data_dir: str) -> str:
    return os.path.join(data_dir, 'updates')


def install_update(data_dir: str, version: str, wheels: list[str], app: str = '') -> bool:
    """Unpack downloaded wheels; they are used from the next start on."""
    if not re.fullmatch(r'\d[0-9A-Za-z.]*', version):
        raise ValueError('bad version')
    root = _updates(data_dir)
    target = os.path.join(root, version)
    shutil.rmtree(target, ignore_errors=True)
    os.makedirs(target)
    for wheel in wheels:
        with zipfile.ZipFile(wheel) as z:
            z.extractall(target)
    with open(os.path.join(target, 'yt_dlp', 'version.py'), encoding='utf-8') as f:
        compile(f.read(), 'version.py', 'exec')
    tmp = os.path.join(root, 'current.tmp')
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump({'version': version, 'app': app}, f)
    os.replace(tmp, os.path.join(root, 'current.json'))
    return True


def activate_update(data_dir: str, app: str = '') -> str | None:
    """Put an installed yt-dlp ahead of the one in the app. A version that did
    not load, or was fetched for an older app, is thrown away."""
    root = _updates(data_dir)
    current, trying = os.path.join(root, 'current.json'), os.path.join(root, 'trying')
    try:
        with open(current, encoding='utf-8') as f:
            info = json.load(f)
        path = os.path.join(root, info['version'])
        if os.path.exists(trying) or info.get('app') != app or not os.path.isdir(path):
            raise ValueError('not usable')
    except (OSError, ValueError, KeyError):
        shutil.rmtree(root, ignore_errors=True)
        return None
    with open(trying, 'w'):
        pass
    sys.path.insert(0, path)
    try:
        import yt_dlp  # noqa: F401
    except Exception:  # noqa: BLE001 - whatever is wrong, the bundled one works
        sys.path.remove(path)
        for name in [m for m in sys.modules if m.split('.')[0] in ('yt_dlp', 'yt_dlp_ejs')]:
            del sys.modules[name]
        shutil.rmtree(root, ignore_errors=True)
        return None
    os.remove(trying)
    for name in os.listdir(root):
        old = os.path.join(root, name)
        if os.path.isdir(old) and name != info['version']:
            shutil.rmtree(old, ignore_errors=True)
    return info['version']


# ---------------------------------------------------------------------------
# Service
# ---------------------------------------------------------------------------

_FORMAT_KEYS = (
    'format_id', 'ext', 'protocol', 'url', 'manifest_url', 'vcodec', 'acodec', 'width', 'height',
    'fps', 'tbr', 'abr', 'vbr', 'asr', 'filesize', 'filesize_approx', 'container', 'format_note',
    'language', 'dynamic_range', 'audio_channels', 'fragment_base_url', 'quality', 'source_preference',
    'has_drm',
)


# Items read from a playlist unless the app asks for more.
DEFAULT_LIST = 500


class _QuietLogger:
    def debug(self, msg):
        pass

    info = warning = debug

    def error(self, msg):
        pass


class Service:
    def __init__(self, data_dir: str):
        self.data_dir = data_dir
        os.makedirs(os.path.join(data_dir, 'cache'), exist_ok=True)
        self._cancel: dict[str, threading.Event] = {}
        self._idle: list[tuple[tuple, float, object]] = []
        self._idle_lock = threading.Lock()
        self.js_ready = register_js_provider()

    def warm_up(self) -> None:
        """Do the slow first steps before anyone asks for a link."""
        try:
            with self._ydl(None, None, None):
                pass
        except Exception:  # noqa: BLE001 - the first real link will say what is wrong
            pass

    def info(self) -> dict:
        try:
            import yt_dlp
            version = yt_dlp.version.__version__
        except Exception:
            version = None
        return {'ytdlp': version, 'js': self.js_ready}

    def dispatch(self, msg: dict, bridge: Bridge):
        op = msg.get('op')
        if op == 'probe':
            return self.probe(str(msg['url']), cookies=msg.get('cookies'), browser=msg.get('browser'),
                              proxy=msg.get('proxy'), limit=msg.get('limit'))
        if op == 'download':
            return self.download(msg, bridge)
        if op == 'cancel':
            ev = self._cancel.get(str(msg.get('target')))
            if ev:
                ev.set()
            return True
        if op == 'install_update':
            return install_update(self.data_dir, str(msg['version']), [str(w) for w in msg['wheels']],
                                  str(msg.get('app') or ''))
        if op == 'ping':
            return 'pong'
        raise ValueError(f'unknown op {op!r}')

    # -- probing ------------------------------------------------------------

    def _ydl_params(self, cookies: str | None = None, browser: str | None = None,
                    proxy: str | None = None, every_player: bool = False, **extra) -> dict:
        params = {
            'quiet': True,
            'no_warnings': True,
            'noprogress': True,
            'logger': _QuietLogger(),
            'skip_download': True,
            'noplaylist': True,
            'extract_flat': 'in_playlist',
            'socket_timeout': 20,
            'retries': 2,
            'cachedir': os.path.join(self.data_dir, 'cache'),
            'check_formats': False,
            'extractor_args': {'youtube': {'player_client': [*QUICK_PLAYERS, *(
                ['default'] if every_player or browser or _signed_in(cookies) else [])]}},
        }
        if cookies and os.path.exists(cookies):
            params['cookiefile'] = cookies
        if browser:
            # Desktop only: borrow the sign-in from the user's own browser.
            params['cookiesfrombrowser'] = (browser,)
        if proxy:
            params['proxy'] = proxy
        params.update(extra)
        return params

    # A session keeps its connections and what it learnt about a site, so the
    # second link of a site is quicker. Old ones go: sign-ins change.
    _IDLE_FOR = 600
    _IDLE_MAX = 4

    @contextmanager
    def _ydl(self, cookies: str | None, browser: str | None, proxy: str | None, every_player: bool = False):
        from yt_dlp import YoutubeDL

        def stamp():
            try:
                return os.stat(cookies).st_mtime_ns if cookies else None
            except OSError:
                return None

        key = (cookies, stamp(), browser, proxy, every_player)
        now = time.monotonic()
        ydl, old = None, []
        with self._idle_lock:
            keep = []
            for entry in self._idle:
                if now - entry[1] > self._IDLE_FOR:
                    old.append(entry[2])
                elif ydl is None and entry[0] == key:
                    ydl, since = entry[2], entry[1]
                else:
                    keep.append(entry)
            self._idle = keep
        for o in old:
            _close(o)
        if ydl is None:
            ydl, since = YoutubeDL(self._ydl_params(cookies, browser, proxy, every_player)), now
        try:
            yield ydl
        except BaseException:
            _close(ydl)  # whatever went wrong must not stay around
            raise
        if cookies:
            # Closing is what writes the sign-in back to its file.
            _close(ydl)
            return
        with self._idle_lock:
            if len(self._idle) < self._IDLE_MAX:
                self._idle.append((key, since, ydl))
                return
        _close(ydl)

    def probe(self, url: str, cookies: str | None = None, browser: str | None = None,
              proxy: str | None = None, limit: int | None = None) -> dict:
        try:
            return self._probe(url, cookies, browser, proxy, limit)
        except Exception as e:  # noqa: BLE001 - the second go says what is wrong
            youtube = _YOUTUBE.match(url) or url.startswith('ytsearch')
            if not youtube or classify_error(e)['code'] in ('geo', 'network', 'protected'):
                raise
        return self._probe(url, cookies, browser, proxy, limit, every_player=True)

    def _probe(self, url, cookies, browser, proxy, limit, every_player=False) -> dict:
        # One more than asked for tells us whether the list goes on.
        limit = int(limit or DEFAULT_LIST)
        with self._ydl(cookies, browser, proxy, every_player) as ydl:
            ydl.params['playlistend'] = limit + 1
            info = ydl.extract_info(url, download=False)
            info = ydl.sanitize_info(info)
        out = normalize(info)
        if out['kind'] == 'playlist':
            out['more'] = len(out['entries']) > limit
            out['entries'] = out['entries'][:limit]
        return out

    # -- downloading (fallback for protocols the app engine does not speak) --

    def download(self, msg: dict, bridge: Bridge) -> dict:
        from yt_dlp import YoutubeDL

        rid = str(msg.get('id'))
        key = str(msg.get('job') or rid)
        cancel = threading.Event()
        self._cancel[key] = cancel

        def hook(d):
            if cancel.is_set():
                raise KeyboardInterrupt('cancelled')
            if d.get('status') == 'downloading':
                bridge.send({
                    're': rid, 'event': 'progress',
                    'done': d.get('downloaded_bytes') or 0,
                    'total': d.get('total_bytes') or d.get('total_bytes_estimate') or 0,
                    'speed': d.get('speed') or 0,
                })

        out_dir = str(msg['dir'])
        # The app joins and converts, so every format is saved on its own.
        formats = [str(f) for f in msg.get('formats') or ['best']]
        paths = []
        try:
            for i, fmt in enumerate(formats):
                params = self._ydl_params(
                    msg.get('cookies'),
                    msg.get('browser'),
                    msg.get('proxy'),
                    skip_download=False,
                    format=fmt,
                    outtmpl={'default': os.path.join(out_dir, f'part{i}.%(ext)s')},
                    progress_hooks=[hook],
                    concurrent_fragment_downloads=max(1, min(int(msg.get('connections') or 4), 16)),
                    ratelimit=msg.get('speed_limit') or None,
                    overwrites=False,
                    continuedl=True,
                    extract_flat=False,
                    fixup='never',
                )
                with YoutubeDL(params) as ydl:
                    info = ydl.sanitize_info(ydl.extract_info(str(msg['url']), download=True))
                    path = None
                    for item in info.get('requested_downloads') or []:
                        path = item.get('filepath') or path
                    paths.append(path or ydl.prepare_filename(info))
            return {'paths': paths}
        except KeyboardInterrupt:
            raise RuntimeError('cancelled')
        finally:
            self._cancel.pop(key, None)


def _close(ydl) -> None:
    try:
        ydl.close()
    except Exception:  # noqa: BLE001 - nothing depends on it any more
        pass


def _pick(d: dict, keys) -> dict:
    return {k: d[k] for k in keys if d.get(k) is not None}


def _headers(fmt: dict, info: dict) -> dict:
    headers = dict(info.get('http_headers') or {})
    headers.update(fmt.get('http_headers') or {})
    cookies = cookie_header(fmt.get('cookies') or info.get('cookies'))
    if cookies and 'Cookie' not in headers:
        headers['Cookie'] = cookies
    return headers


_COOKIE_ATTRS = {'domain', 'path', 'secure', 'expires', 'version', 'httponly', 'max-age', 'samesite'}


def cookie_header(value: str | None) -> str | None:
    """yt-dlp lists cookies with their attributes ("a=1; Domain=.x.com; Path=/");
    a request wants just the pairs ("a=1; b=2")."""
    if not value:
        return None
    pairs = []
    for part in value.split(';'):
        part = part.strip()
        if not part:
            continue
        name = part.split('=', 1)[0].strip()
        if name.lower() in _COOKIE_ATTRS:
            continue
        pairs.append(part)
    return '; '.join(pairs) or None


_SUB_EXTS = ('srt', 'vtt', 'ttml', 'ass')


def _subtitles(info: dict) -> list[dict]:
    """Real subtitles first, then automatic captions in the spoken language only:
    sites offer a machine translation into every other language as well."""
    out = []
    spoken = (info.get('language') or '').split('-')[0]

    def add(lang, tracks, auto):
        usable = [t for t in tracks or [] if t.get('url') and t.get('ext') in _SUB_EXTS
                  and not str(t.get('protocol') or '').startswith('m3u8')]
        if not usable:
            return
        best = min(usable, key=lambda t: _SUB_EXTS.index(t['ext']))
        out.append({'lang': lang, 'name': best.get('name') or lang, 'ext': best['ext'],
                    'url': best['url'], 'auto': auto})

    for lang, tracks in (info.get('subtitles') or {}).items():
        if lang != 'live_chat':
            add(lang, tracks, False)
    captions = info.get('automatic_captions') or {}
    original = [k for k in captions if k.endswith('-orig')]
    wanted = original or [k for k in captions if spoken and k.split('-')[0] == spoken][:1]
    if not wanted and len(captions) == 1:
        wanted = list(captions)
    for lang in wanted:
        add(lang.removesuffix('-orig'), captions[lang], True)
    return out


def _chapters(info: dict) -> list[dict]:
    out = []
    for c in info.get('chapters') or []:
        if c.get('start_time') is not None and c.get('end_time') is not None:
            out.append({'title': c.get('title') or f'Part {len(out) + 1}',
                        'start': c['start_time'], 'end': c['end_time']})
    return out


def _best_thumbnail(info: dict) -> str | None:
    # Without a size it is an address yt-dlp only guesses at: YouTube's
    # maxresdefault, for one, doesn't exist for every video.
    known = [t for t in (info.get('thumbnails') or []) if t.get('url') and t.get('width') and t.get('height')]
    if known:
        best = max(known, key=lambda t: (t.get('preference') or 0, t['width'] * t['height']))['url']
    else:
        best = info.get('thumbnail')
    # Some pages leave out the site: "/cover.jpg".
    return urllib.parse.urljoin(info.get('webpage_url') or info.get('url') or '', best) if best else None


def normalize(info: dict) -> dict:
    kind = info.get('_type') or 'video'
    base = {
        'title': info.get('title') or info.get('fulltitle') or info.get('id') or 'Untitled',
        'uploader': info.get('uploader') or info.get('channel') or info.get('creator'),
        'site': info.get('extractor_key') or info.get('ie_key') or info.get('extractor'),
        'webpage_url': info.get('webpage_url') or info.get('original_url') or info.get('url'),
        'thumbnail': _best_thumbnail(info),
        'duration': info.get('duration'),
        'is_live': bool(info.get('is_live')),
        'id': info.get('id'),
        'artist': info.get('artist') or info.get('creator'),
        'track': info.get('track'),
        'album': info.get('album'),
        'date': info.get('upload_date') or info.get('release_date'),
        'subtitles': _subtitles(info),
        'chapters': _chapters(info),
    }
    if kind in ('playlist', 'multi_video'):
        entries = []
        for e in info.get('entries') or []:
            if not e:
                continue
            entries.append({
                'title': e.get('title') or e.get('id') or 'Untitled',
                'url': e.get('webpage_url') or e.get('url') or e.get('original_url'),
                'thumbnail': _best_thumbnail(e),
                'duration': e.get('duration'),
                'uploader': e.get('uploader') or e.get('channel'),
            })
        base.update(kind='playlist', entries=[e for e in entries if e['url']])
        return base

    if kind == 'url' and info.get('url') and not info.get('formats'):
        base.update(kind='redirect', target=info['url'])
        return base

    formats = info.get('formats') or ([info] if info.get('url') else [])
    out = []
    for f in formats:
        if not f.get('url') or f.get('has_drm'):
            continue
        proto = f.get('protocol') or 'https'
        if proto.startswith('mhtml'):  # storyboards
            continue
        item = _pick(f, _FORMAT_KEYS)
        item['headers'] = _headers(f, info)
        frags = f.get('fragments')
        if frags and proto in ('http_dash_segments', 'http_dash_segments_generator'):
            item['fragments'] = [_pick(fr, ('url', 'path', 'duration')) for fr in frags]
        out.append(item)
    base.update(kind='media', formats=out)
    return base
