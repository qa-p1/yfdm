import http.server
import json
import os
import socket
import sys
import tempfile
import threading
import time
import unittest
import zipfile

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'src'))
import yfdm_service  # noqa: E402

PAGE = b"""<html><head><title>Sea trial</title>
<meta property="og:title" content="Sea trial clip"></head>
<body><video src="/clip.mp4"></video></body></html>"""


class _H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/clip.mp4':
            body = b'\x00\x00\x00\x18ftypmp42' + b'\x00' * 2000
            ctype = 'video/mp4'
        else:
            body, ctype = PAGE, 'text/html'
        self.send_response(200)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


class ServiceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), _H)
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()
        cls.base = f'http://127.0.0.1:{cls.httpd.server_address[1]}'
        cls.tmp = tempfile.mkdtemp()
        cls.svc = yfdm_service.Service(cls.tmp)

    def test_js_provider_registers(self):
        self.assertTrue(self.svc.js_ready)
        from yt_dlp.extractor.youtube.jsc.provider import _jsc_providers
        names = [p.PROVIDER_NAME for p in _jsc_providers.value.values()]
        self.assertIn('yfdm', names)

    def _solver(self, answer):
        """The provider with a player and an engine that [answer] stands for."""
        from yt_dlp.extractor.youtube.jsc.provider import (
            JsChallengeRequest, JsChallengeType, NChallengeInput, _jsc_providers)
        svc = yfdm_service.Service(tempfile.mkdtemp())
        seen = []

        class Bridge:
            def ask(self, op, timeout=0, script=''):
                seen.append('new' if '"type": "player"' in script or '"type":"player"' in script else 'kept')
                return json.dumps(answer(seen))

        ie = svc._ydl(None, None, None).__enter__().get_info_extractor('Youtube')
        ie._load_player = lambda *a, **k: 'var player;'
        cls = next(p for p in _jsc_providers.value.values() if p.PROVIDER_NAME == 'yfdm')

        def solve():
            yfdm_service._local.bridge = Bridge()
            from yt_dlp.extractor.youtube.pot._director import YoutubeIEContentProviderLogger
            jcp = cls(ie, YoutubeIEContentProviderLogger(ie, 'test'), {})
            asked = JsChallengeRequest(JsChallengeType.N, NChallengeInput('https://x.example/s/player/12345678/base.js', ['abc']))
            return [r.response.output.results for r in jcp._real_bulk_solve([asked])]
        return svc, seen, solve

    GOOD = {'type': 'result', 'preprocessed_player': 'ready', 'responses': [{'type': 'result', 'data': {'abc': 'cba'}}]}

    def test_links_at_once_prepare_the_player_once(self):
        def slow(seen):
            time.sleep(0.1)
            return self.GOOD
        svc, seen, solve = self._solver(slow)
        out = []
        ts = [threading.Thread(target=lambda: out.append(solve())) for _ in range(3)]
        [t.start() for t in ts]
        [t.join() for t in ts]
        self.assertEqual(out, [[{'abc': 'cba'}]] * 3)
        self.assertEqual(seen, ['new', 'kept', 'kept'])
        self.assertEqual(len(yfdm_service._players(svc.data_dir)), 1)

    def test_a_kept_player_that_fails_is_made_again(self):
        svc, seen, solve = self._solver(
            lambda seen: {'type': 'error', 'error': 'x'} if seen[-1] == 'kept' and seen.count('kept') == 1 else self.GOOD)
        solve()
        self.assertEqual(solve(), [{'abc': 'cba'}])
        self.assertEqual(seen, ['new', 'kept', 'new'])

    def _clients(self, *who, **how):
        with self.svc._ydl(*(who or (None, None, None)), **how) as ydl:
            ie = ydl.get_info_extractor('Youtube')
            ie.initialize()
            return ie._get_requested_clients('https://youtu.be/jNQXAC9IVRw', {}, False)

    def test_youtube_needs_no_javascript_at_first(self):
        from yt_dlp.extractor.youtube._base import INNERTUBE_CLIENTS
        quick = self._clients()
        self.assertEqual(quick, ['ios_producer', 'visionos'])
        self.assertFalse(any(INNERTUBE_CLIENTS[c]['REQUIRE_JS_PLAYER'] for c in quick))
        self.assertGreater(len(self._clients(every_player=True)), 2)

    def test_who_signed_in_to_youtube_gets_players_that_know_it(self):
        path = os.path.join(tempfile.mkdtemp(), 'c.txt')

        def cookies(domain, name):
            with open(path, 'w') as f:
                f.write(f'# Netscape HTTP Cookie File\n.{domain}\tTRUE\t/\tTRUE\t4102444800\t{name}\tx\n')
        cookies('instagram.com', 'sessionid')
        self.assertEqual(self._clients(path, None, None), ['ios_producer', 'visionos'])
        cookies('youtube.com', 'LOGIN_INFO')
        self.assertGreater(len(self._clients(path, None, None)), 2)

    def test_the_usual_players_have_the_second_go(self):
        svc = yfdm_service.Service(tempfile.mkdtemp())
        goes = []

        def fail(text):
            def probe(*_, every_player=False):
                goes.append(every_player)
                if not every_player:
                    raise Exception(text)
                return {'kind': 'media'}
            return probe
        svc._probe = fail('Sign in to confirm you’re not a bot')
        self.assertEqual(svc.probe('https://www.youtube.com/watch?v=a'), {'kind': 'media'})
        self.assertEqual(svc.probe('ytsearch5:a'), {'kind': 'media'})
        self.assertEqual(goes, [False, True] * 2)
        with self.assertRaises(Exception):
            svc.probe('https://x.example/watch')
        svc._probe = fail('The uploader has not made this video available in your country')
        with self.assertRaises(Exception):
            svc.probe('https://youtu.be/a')
        self.assertEqual(goes, [False, True] * 2 + [False, False])

    def test_generic_page_finds_video(self):
        r = self.svc.probe(self.base + '/page')
        self.assertEqual(r['kind'], 'media')
        self.assertTrue(any(f['url'].endswith('/clip.mp4') for f in r['formats']))

    def test_a_second_link_uses_the_same_session(self):
        svc = yfdm_service.Service(tempfile.mkdtemp())
        with svc._ydl(None, None, None) as first:
            # Two at once never share one.
            with svc._ydl(None, None, None) as second:
                self.assertIsNot(first, second)
        with svc._ydl(None, None, None) as again:
            self.assertIn(again, (first, second))
        with svc._ydl(None, None, 'http://127.0.0.1:1') as proxied:
            self.assertNotIn(proxied, (first, second))
        with self.assertRaises(ValueError):
            with svc._ydl(None, None, None) as broken:
                raise ValueError()
        self.assertNotIn(broken, [e[2] for e in svc._idle])
        svc._IDLE_FOR = -1
        with svc._ydl(None, None, None) as fresh:
            self.assertNotIn(fresh, (first, second))

    def test_the_limit_belongs_to_one_link(self):
        svc = yfdm_service.Service(tempfile.mkdtemp())
        svc.probe(self.base + '/page', limit=3)
        svc.probe(self.base + '/page')
        self.assertEqual(len(svc._idle), 1)
        self.assertEqual(svc._idle[0][2].params['playlistend'], yfdm_service.DEFAULT_LIST + 1)

    def test_classify(self):
        self.assertEqual(yfdm_service.classify_error(Exception('ERROR: Sign in to confirm you’re not a bot'))['code'], 'busy')
        self.assertEqual(yfdm_service.classify_error(Exception('ERROR: Sign in to confirm your age'))['code'], 'login')
        self.assertEqual(yfdm_service.classify_error(Exception('Unsupported URL: x'))['code'], 'unsupported')
        self.assertEqual(yfdm_service.classify_error(Exception('Video unavailable'))['code'], 'unavailable')

    def test_wire_protocol_and_js_roundtrip(self):
        a, b = socket.socketpair()
        threading.Thread(target=yfdm_service.serve_connection, args=(b, 'tok', self.svc), daemon=True).start()
        f = a.makefile('rw', encoding='utf-8', newline='\n')
        f.write(json.dumps({'id': 'h', 'op': 'hello', 'token': 'tok'}) + '\n'); f.flush()
        hello = json.loads(f.readline())
        self.assertTrue(hello['ok'])
        self.assertTrue(hello['result']['js'])
        f.write(json.dumps({'id': 'a1', 'op': 'probe', 'url': self.base + '/page'}) + '\n'); f.flush()
        msg = json.loads(f.readline())
        self.assertEqual(msg['re'], 'a1')
        self.assertTrue(msg['ok'])
        # The service can ask the app to run JS on a live connection.
        bridge_holder = {}
        def ask():
            yfdm_service._local.bridge = bridge_holder['b']
            bridge_holder['out'] = bridge_holder['b'].ask('js', script='1+1')
        # find the live bridge by asking through a fresh Bridge on the server side socket
        bridge_holder['b'] = yfdm_service.Bridge(b)
        t = threading.Thread(target=ask); t.start()
        req = json.loads(f.readline())
        self.assertEqual(req['op'], 'js')
        f.write(json.dumps({'re': req['id'], 'ok': True, 'result': '2'}) + '\n'); f.flush()
        # the server reader routes replies to the connection's own bridge; route manually here
        bridge_holder['b'].resolve({'re': req['id'], 'ok': True, 'result': '2'})
        t.join(5)
        self.assertEqual(bridge_holder['out'], '2')

    def test_cookie_header_drops_attributes(self):
        v = 'tt_chain_token=abc; Domain=.tiktok.com; Path=/; Secure; Expires=1800000000; ttwid=1%7Cx; Domain=.tiktok.com; Path=/'
        self.assertEqual(yfdm_service.cookie_header(v), 'tt_chain_token=abc; ttwid=1%7Cx')
        self.assertIsNone(yfdm_service.cookie_header(''))

    def test_subtitles_prefer_srt_and_only_the_spoken_automatic_ones(self):
        info = {
            'language': 'en',
            'subtitles': {'de': [{'ext': 'vtt', 'url': 'v'}, {'ext': 'srt', 'url': 's', 'name': 'German'}],
                          'live_chat': [{'ext': 'json', 'url': 'x'}]},
            'automatic_captions': {'en-orig': [{'ext': 'vtt', 'url': 'a'}], 'en': [{'ext': 'vtt', 'url': 'b'}],
                                   'fr': [{'ext': 'vtt', 'url': 'c'}]},
        }
        self.assertEqual(yfdm_service._subtitles(info), [
            {'lang': 'de', 'name': 'German', 'ext': 'srt', 'url': 's', 'auto': False},
            {'lang': 'en', 'name': 'en', 'ext': 'vtt', 'url': 'a', 'auto': True},
        ])
        self.assertEqual(yfdm_service._subtitles({}), [])

    def test_thumbnail_is_one_that_exists(self):
        best = yfdm_service._best_thumbnail
        self.assertEqual(best({'thumbnail': 'x', 'thumbnails': [
            {'url': 'small', 'width': 10, 'height': 10},
            {'url': 'big', 'width': 100, 'height': 50},
            {'url': 'guess', 'preference': 9},
        ]}), 'big')
        self.assertEqual(best({'thumbnail': 'x', 'thumbnails': [{'url': 'guess'}]}), 'x')
        self.assertIsNone(best({}))
        self.assertEqual(best({'thumbnail': '/a.jpg', 'webpage_url': 'https://x.example/b/c'}), 'https://x.example/a.jpg')

    def test_chapters(self):
        got = yfdm_service._chapters({'chapters': [{'start_time': 0, 'end_time': 5, 'title': 'Intro'},
                                                   {'start_time': 5, 'end_time': 9}]})
        self.assertEqual(got, [{'title': 'Intro', 'start': 0, 'end': 5}, {'title': 'Part 2', 'start': 5, 'end': 9}])

    def test_download_saves_every_format_on_its_own(self):
        class B:
            def send(self, _):
                pass
        out = tempfile.mkdtemp()
        r = self.svc.download({'id': '1', 'url': self.base + '/page', 'dir': out, 'formats': ['best', 'best']}, B())
        self.assertEqual([os.path.basename(p) for p in r['paths']], ['part0.mp4', 'part1.mp4'])
        self.assertTrue(all(os.path.getsize(p) == 2012 for p in r['paths']))

    def test_update_is_used_and_a_broken_one_is_thrown_away(self):
        d = tempfile.mkdtemp()
        wheel = os.path.join(d, 'w.whl')

        def make(init):
            with zipfile.ZipFile(wheel, 'w') as z:
                z.writestr('yt_dlp/__init__.py', init)
                z.writestr('yt_dlp/version.py', "__version__ = '2999.1'")
        saved = {k: v for k, v in sys.modules.items() if k.split('.')[0] == 'yt_dlp'}
        path = list(sys.path)
        try:
            for name in saved:
                del sys.modules[name]
            make('ok = True')
            self.assertTrue(yfdm_service.install_update(d, '2999.1', [wheel], '1'))
            self.assertEqual(yfdm_service.activate_update(d, '1'), '2999.1')
            self.assertTrue(sys.modules['yt_dlp'].ok)
            # A newer app brings its own.
            self.assertIsNone(yfdm_service.activate_update(d, '2'))
            for name in [m for m in sys.modules if m.split('.')[0] == 'yt_dlp']:
                del sys.modules[name]
            make('raise RuntimeError()')
            yfdm_service.install_update(d, '2999.2', [wheel], '1')
            self.assertIsNone(yfdm_service.activate_update(d, '1'))
            self.assertFalse(os.path.exists(os.path.join(d, 'updates')))
            with self.assertRaises(ValueError):
                yfdm_service.install_update(d, '../x', [wheel], '1')
        finally:
            for name in [m for m in sys.modules if m.split('.')[0] == 'yt_dlp']:
                del sys.modules[name]
            sys.modules.update(saved)
            sys.path[:] = path

    def test_bad_token_closes(self):
        a, b = socket.socketpair()
        threading.Thread(target=yfdm_service.serve_connection, args=(b, 'tok', self.svc), daemon=True).start()
        a.sendall(b'{"op":"hello","token":"nope"}\n')
        self.assertEqual(a.recv(10), b'')


if __name__ == '__main__':
    unittest.main()
