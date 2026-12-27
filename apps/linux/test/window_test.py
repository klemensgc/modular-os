#!/usr/bin/python3
"""Program okna na niewidocznym ekranie: python3 apps/linux/test/window_test.py

Potrzebuje Linuksa z GTK 3, WebKit2GTK 4.1, Xvfb, metacity, xdotool, wmctrl, xprop, xrandr i dbus-run-session; bez nich testy są
pominięte. Drugi menedżer okien: MO_TEST_MANAGER='mutter --x11'. Ekran, magistrala i usługa są własne, więc nic nie widać i nic nie trafia do prawdziwego konta.
"""
import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PROGRAM = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'modularos-window')
TOOLS = ('Xvfb', 'metacity', 'xdotool', 'xprop', 'dbus-run-session', 'wmctrl', 'xrandr')
PAGE = """<!doctype html><title>modularOS</title><body style="background:#000;color:#eee">
<a id=a href="https://example.com/x" style="position:fixed;left:0;top:0;width:200px;height:200px">link</a>
<input type=file style="position:fixed;left:220px;top:0;width:200px;height:200px">
<button onclick="location.assign('/window/folder')" style="position:fixed;left:440px;top:0;width:200px;height:200px">Choose folder…</button><script>
document.querySelector('input').onchange = (e) => {
  const file = e.target.files[0];
  e.target.value = '';
  fetch('/api/window/file?who=ann&name=' + encodeURIComponent(file.name), {method: 'POST', body: file});
};
window.__moFolder = (id) => fetch('/folder/' + id);
const call = (p, b) => fetch(p, b && {method: 'POST', body: JSON.stringify(b), headers: {'X-MC-Dock': '1', 'Content-Type': 'application/json'}}).then((r) => r.json());
const poll = async () => {
  try {
    const r = await call('/api/window?page=1');
    if (r.in !== 'window' && sessionStorage.was) { delete sessionStorage.was; location.assign('/window/enter'); return; }
    if (r.in) sessionStorage.was = 1;
  } catch {}
  setTimeout(poll, 300);
};
(async () => {
  const code = location.hash.slice(1);
  history.replaceState(null, '', location.pathname);
  if (code) await call('/api/window/enter', {code});
  poll();
})();
</script>"""


class Service:
    """Usługa z kontraktu okna: jednorazowe kody i ciasteczka w pamięci, praca z laptopów do ustawienia."""
    def __init__(self, port=0):
        self.codes, self.cookies, self.works, self.asked, self.every = {}, {}, [], [], []
        self.people, self.files, self.folders, self.folder = None, [], [], {'ok': True, 'existed': False, 'project': {'id': 'p_0123abcd'}}
        outer = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'

            def log_message(self, *_):
                pass

            def send(self, status, body, kind='application/json', **headers):
                data = body if isinstance(body, bytes) else json.dumps(body).encode()
                self.send_response(status)
                for k, v in {'Content-Type': kind, 'Content-Length': str(len(data)), **headers}.items():
                    self.send_header(k.replace('_', '-'), v)
                self.end_headers()
                self.wfile.write(data)

            def inside(self):
                return outer.cookies.get((re.search(r'mo_window=([^;]+)', self.headers.get('Cookie') or '') or [0, ''])[1])

            def do_GET(self):
                outer.asked.append('GET ' + self.path)
                path = self.path.split('?')[0]
                if path == '/window':
                    page = os.environ.get('MO_TEST_PAGE')
                    return self.send(200, open(page, 'rb').read() if page else PAGE.encode(), 'text/html; charset=utf-8')
                if path == '/api/window':
                    kind = self.inside()
                    return self.send(200, {'ok': True, 'in': kind, **({**outer.state, 'in': kind, 'works': outer.works, 'people': outer.people} if kind else {})})
                self.send(404, {'ok': False})

            def do_POST(self):
                outer.asked.append('POST ' + self.path)
                raw = self.rfile.read(int(self.headers['Content-Length']))
                if self.path.startswith('/api/window/file?') or self.path == '/api/projects/add':
                    if self.inside() != 'window' or self.headers.get('Origin') != outer.url:
                        return self.send(403, {'ok': False})
                    if self.path == '/api/projects/add':
                        outer.folders.append(json.loads(raw)['cwd'])
                        return self.send(200 if outer.folder['ok'] else 400, outer.folder)
                    outer.files.append((self.path, raw))
                    return self.send(200, {'ok': True})
                body = json.loads(raw)
                if self.path == '/api/window/code':
                    if self.headers.get('Origin') or self.headers.get('Sec-Fetch-Site') or self.headers.get('X-MC-Dock') != '1':
                        return self.send(403, {'ok': False})
                    code = secrets.token_urlsafe(24)
                    outer.codes[code] = body['for']
                    outer.every.append(code)
                    return self.send(200, {'ok': True, 'code': code, 'ms': 30000})
                if self.path == '/api/window/enter':
                    kind = outer.codes.pop(body.get('code'), None)
                    if self.headers.get('Origin') != outer.url or not kind:
                        return self.send(403, {'ok': False, 'error': 'bad-code'})
                    token = secrets.token_urlsafe(24)
                    outer.cookies[token] = kind
                    return self.send(200, {'ok': True, 'in': kind}, Set_Cookie=f'mo_window={token}; HttpOnly; SameSite=Strict; Path=/')
                self.send(404, {'ok': False})

        example = os.environ.get('MO_TEST_STATE')
        self.state = json.load(open(example))['window'] if example else {}
        self.server = ThreadingHTTPServer(('127.0.0.1', port), Handler)
        self.port = self.server.server_port
        self.url = f'http://127.0.0.1:{self.port}'
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def stop(self):
        self.server.shutdown()
        self.server.server_close()


def until(what, seconds=20):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = what()
        if value:
            return value
        time.sleep(0.1)
    raise AssertionError('nie doczekano się')


def x(*args):
    return subprocess.run(args, capture_output=True, text=True).stdout


def managed(what='_NET_CLIENT_LIST'):
    """Okna programów, bez ramek menedżera okien (mutter daje im ten sam tytuł); `_STACKING` od spodu do wierzchu."""
    return [str(int(w, 16)) for w in re.findall(r'0x[0-9a-f]+', x('xprop', '-root', what))]


def shown(name='modularOS'):
    """Widoczne okna z tytułem dokładnie takim."""
    return [w for w in x('xdotool', 'search', '--onlyvisible', '--name', f'^{name}$').split() if w in managed()]


def state(window):
    return x('xprop', '-id', window, '_NET_WM_STATE')


def focused():
    return x('xdotool', 'getactivewindow').strip()


class WindowTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='mo-okno-test-')
        self.service = Service()
        self.children, self.log = [], os.path.join(self.dir, 'log')
        os.mkdir(os.path.join(self.dir, 'bin'))
        for name in ('systemctl', 'xdg-open'):  # zapisują, o co je proszono, i nic nie robią
            self.stub(name, f'echo "$@" >> "{self.dir}/{name}"')
        self.env = {**os.environ, 'HOME': self.dir, 'PATH': f"{self.dir}/bin:{os.environ['PATH']}", 'MC_DOCK_PORT': str(self.service.port),
                    'XDG_DATA_DIRS': '/usr/local/share:/usr/share', 'NO_AT_BRIDGE': '1', 'GDK_BACKEND': 'x11'}

    def tearDown(self):
        for child in reversed(self.children):
            child.terminate()
            child.wait(10)
        self.service.stop()
        shutil.rmtree(self.dir, ignore_errors=True)

    def stub(self, name, body):
        path = os.path.join(self.dir, 'bin', name)
        with open(path, 'w', encoding='utf8') as f:
            f.write('#!/bin/sh\n' + body + '\n')
        os.chmod(path, 0o755)

    def run_program(self, *args, **env):
        child = subprocess.Popen(['/usr/bin/python3', PROGRAM, *args], env={**self.env, **env}, stdout=open(self.log, 'ab'), stderr=subprocess.STDOUT)
        self.children.append(child)
        return child

    def other(self, title, *geometry):
        """Cudze okno na tym samym ekranie."""
        code = ("import gi, sys; gi.require_version('Gtk', '3.0'); from gi.repository import Gtk\n"
                "w = Gtk.Window(title=sys.argv[1]); w.add(Gtk.Entry()); w.move(*map(int, sys.argv[2:4])); w.resize(500, 400); w.show_all(); Gtk.main()")
        child = subprocess.Popen(['/usr/bin/python3', '-c', code, title, *map(str, geometry or (0, 0))], env=self.env)
        self.children.append(child)
        until(lambda: shown(title))
        return shown(title)[0]

    def fullscreen(self, window, on=True):
        x('wmctrl', '-i', '-r', hex(int(window)), '-b', f"{'add' if on else 'remove'},fullscreen")
        until(lambda: ('FULLSCREEN' in state(window)) == on)

    def work(self, n, laptop='MacBook Pro', state='starting'):
        self.service.works = [*self.service.works, {'id': f'work-{n}', 'from': laptop, 'state': state, 'title': 'A title'}]

    def inside(self):
        """Strona weszła i czyta stan."""
        until(lambda: 'window' in self.service.cookies.values() and 'GET /api/window?page=1' in self.service.asked)

    def wait_look(self):
        """Program popatrzył na pracę jeszcze dwa razy (drugi raz na pewno po zmianie)."""
        for _ in range(2):
            self.service.asked.clear()
            until(lambda: 'GET /api/window?monitor=1' in self.service.asked, 25)

    def quiet(self):
        """Kod nie stoi w liście procesów ani w tym, co program wypisał."""
        self.assertTrue(self.service.every)
        everything = open(self.log, encoding='utf8').read() + x('ps', 'axww', '-o', 'args')
        for code in self.service.every:
            self.assertNotIn(code, everything)

    def test_window_and_second_start(self):
        self.run_program()
        window = until(shown)[0]
        self.inside()
        self.assertIn('ai.modularos.window', x('xprop', '-id', window, 'WM_CLASS'))
        self.assertRegex(x('xdotool', 'getwindowgeometry', window), r'760x860')
        self.assertIn('420 by 480', x('xprop', '-id', window, 'WM_NORMAL_HINTS'))
        self.assertEqual(open(f'{self.dir}/systemctl', encoding='utf8').read(),
                         '--user import-environment DISPLAY\n--user unset-environment WAYLAND_DISPLAY XAUTHORITY XDG_SESSION_TYPE\n')
        until(lambda: focused() == window)
        # F11 w obie strony
        x('xdotool', 'key', '--window', window, 'F11')
        x('xdotool', 'key', 'F11')
        until(lambda: 'FULLSCREEN' in state(window))
        x('xdotool', 'key', 'F11')
        until(lambda: 'FULLSCREEN' not in state(window))
        # zamknięcie chowa, drugi start budzi pierwszy i sam się kończy
        self.close()
        self.assertIsNone(self.children[0].poll())
        second = self.run_program()
        self.assertEqual(second.wait(10), 0)
        until(shown)
        # --hidden przy działającym niczego nie pokazuje
        self.close()
        self.assertEqual(self.run_program('--hidden').wait(10), 0)
        time.sleep(1)
        self.assertFalse(shown())
        self.quiet()

    def close(self):
        x('wmctrl', '-i', '-c', hex(int(shown()[0])))
        until(lambda: not shown())

    def test_new_code_after_the_service_restarts(self):
        self.run_program()
        until(shown)
        self.inside()
        before = len(self.service.every)
        self.service.cookies.clear()
        self.service.asked.clear()
        until(lambda: len(self.service.every) > before and 'window' in self.service.cookies.values())
        until(lambda: any(a.startswith('GET /window?') for a in self.service.asked))
        # usługa milknie i wraca na tym samym porcie z pustą pamięcią
        port = self.service.port
        self.service.stop()
        time.sleep(3)
        self.service = Service(port)
        until(lambda: 'window' in self.service.cookies.values(), 40)
        self.quiet()

    def test_no_service_at_first(self):
        port = self.service.port
        self.service.stop()
        self.run_program()
        until(shown)
        time.sleep(3)
        self.service = Service(port)
        self.inside()

    def test_new_work(self):
        note = f'{self.dir}/notes'
        monitor = subprocess.Popen(['dbus-monitor', '--session', "interface='org.freedesktop.Notifications'", "interface='org.gtk.Notifications'"],
                                   stdout=open(note, 'wb'), stderr=subprocess.DEVNULL)
        self.children.append(monitor)
        typing = self.other('Writing')
        x('xdotool', 'windowactivate', typing)
        until(lambda: focused() == typing)
        self.work(0)  # jest już przed startem: nie jest nowa
        self.run_program('--hidden')
        self.wait_look()
        self.assertFalse(shown())

        self.work(1, state='done')  # skończona, zanim ktoś ją zobaczył
        self.wait_look()
        self.assertFalse(shown())

        self.work(2)
        until(shown, 25)
        time.sleep(1)
        self.assertEqual(focused(), typing, 'okno nie zabiera klawiatury')
        self.work(3)  # widoczne okno: nic
        self.wait_look()
        self.close()

        # pełny ekran w oknie, które nie jest aktywne
        film = self.other('Film')
        self.fullscreen(film)
        x('xdotool', 'windowactivate', typing)
        until(lambda: focused() == typing)
        self.work(4)
        self.wait_look()
        self.assertFalse(shown())
        self.fullscreen(film, False)

        # pełny ekran na drugim monitorze (tylko na ekranie z MO_TEST_DISPLAY, bo Xvfb ma jeden)
        second = re.search(r'^ 1: .*\+(\d+)\+0 ', x('xrandr', '--listmonitors'), re.M)
        if second:
            x('wmctrl', '-i', '-r', hex(int(film)), '-e', f'0,{int(second[1]) + 100},100,-1,-1')
            time.sleep(0.5)
            self.fullscreen(film)
            self.assertIn(f'Position: {second[1]},0', x('xdotool', 'getwindowgeometry', film))
            x('xdotool', 'windowactivate', typing)
            self.work(5)
            self.wait_look()
            self.assertFalse(shown())
            self.fullscreen(film, False)
        self.assertNotIn('New work from', open(note, encoding='utf8', errors='replace').read())

        self.work(6)
        until(shown, 25)
        self.quiet()

    def test_new_work_does_not_cover_where_someone_types(self):
        typing = self.other('Writing')
        x('xdotool', 'windowsize', typing, '1200', '900')  # nie ma obok niego miejsca na drugie okno
        x('xdotool', 'windowactivate', typing)
        until(lambda: focused() == typing)
        self.run_program('--hidden')
        self.wait_look()
        self.work(1)
        window = until(shown, 25)[0]
        time.sleep(1)
        order = managed('_NET_CLIENT_LIST_STACKING')
        self.assertLess(order.index(window), order.index(typing))
        self.assertEqual(focused(), typing)
        # przychodzi się do niego jak do każdego okna: wychodzi na wierzch i potem układa się zwyczajnie
        x('gdbus', 'call', '--session', '--dest', 'ai.modularos.window', '--object-path', '/ai/modularos/window',
          '--method', 'org.freedesktop.Application.ActivateAction', 'show', '[]', '{}')
        until(lambda: focused() == window and managed('_NET_CLIENT_LIST_STACKING')[-1] == window)
        until(lambda: 'BELOW' not in state(window))

    def notes(self):
        """Wszystko, co przeszło przez powiadomienia na własnej magistrali."""
        if not hasattr(self, 'heard'):
            self.heard = f'{self.dir}/notes'
            self.children.append(subprocess.Popen(['dbus-monitor', '--session', "interface='org.freedesktop.Notifications'", "interface='org.gtk.Notifications'"],
                                                  stdout=open(self.heard, 'wb'), stderr=subprocess.DEVNULL))
        return open(self.heard, encoding='utf8', errors='replace').read()

    def need(self, *needs):
        """Czeka na człowieka: (osoba, rodzaj, numer)."""
        people = {}
        for name, kind, n in needs:
            people.setdefault(name, []).append({'id': f'need-{n}', 'kind': kind, 'text': 'SECRET WORDS', 'at': '2026-12-25T13:11:00.000Z'})
        self.service.people = {'network': 'ok', 'tailscale': False, 'list': [
            {'who': name.lower(), 'name': name, 'device': 'Mac', 'online': True, 'mine': False, 'computer': False, 'met': True, 'needs': n, 'last': None} for name, n in people.items()]}

    def test_people_are_told_about_without_their_words(self):
        self.notes()
        self.need(('Tom', 'question', 0))  # czeka już przed startem: nie jest nowe
        self.run_program('--hidden')
        self.wait_look()
        self.assertNotIn('New question', self.notes())

        film = self.other('Film')
        self.fullscreen(film)
        self.need(('Tom', 'question', 0), ('Ann', 'question', 1))
        self.wait_look()
        self.assertNotIn('New question', self.notes(), 'nic nad pełnym ekranem')
        self.fullscreen(film, False)
        until(lambda: 'New question from Ann' in self.notes(), 25)

        self.need(('Ann', 'question', 1), ('Martin', 'file', 2))
        until(lambda: 'New file from Martin' in self.notes(), 25)
        self.need(('studio-box', 'computer', 3))
        until(lambda: 'studio-box wants to write to you' in self.notes(), 25)
        self.need(('Ann', 'question', 4), ('Ann', 'question', 5), ('Martin', 'file', 2))
        until(lambda: '2 things need you' in self.notes(), 25)
        self.assertFalse(shown(), 'okno otwiera dopiero kliknięcie')
        before = self.notes().count('AddNotification') + self.notes().count('member=Notify')
        self.wait_look()  # to samo dalej czeka: bez powtórki
        self.assertEqual(self.notes().count('AddNotification') + self.notes().count('member=Notify'), before)
        self.assertNotIn('SECRET', self.notes() + open(self.log, encoding='utf8').read())
        x('gdbus', 'call', '--session', '--dest', 'ai.modularos.window', '--object-path', '/ai/modularos/window',
          '--method', 'org.freedesktop.Application.ActivateAction', 'show', '[]', '{}')
        window = until(shown)[0]
        until(lambda: focused() == window)
        self.need(('Ann', 'question', 6))  # człowiek pracuje w oknie i widzi je tam
        self.wait_look()
        self.assertNotIn('New question from Ann', self.notes()[self.notes().rfind('2 things need you'):])

    def click(self, window, left):
        """Klik na stronie; wraca okno wyboru, które się po nim otworzyło."""
        x('xdotool', 'windowactivate', '--sync', window, 'mousemove', '--window', window, str(left), '100', 'click', '1')
        return until(lambda: focused() not in ('', window) and focused())

    def choose(self, path):
        x('xdotool', 'type', '/')  # otwiera pole ze ścieżką
        time.sleep(1)
        x('xdotool', 'type', '--delay', '15', path[1:])
        time.sleep(0.5)
        x('xdotool', 'key', 'Return')

    def close_under(self, window):
        x('wmctrl', '-i', '-c', hex(int(window)))
        time.sleep(1)
        self.assertIn(window, shown())
        x('xdotool', 'key', 'Escape')
        until(lambda: focused() == window)

    def test_file_arrives_byte_for_byte(self):
        content = bytes(range(256)) * 9000 + secrets.token_bytes(99)  # ponad 2 MB
        path = f'{self.dir}/price list.bin'
        with open(path, 'wb') as f:
            f.write(content)
        self.run_program()
        window = until(shown)[0]
        self.inside()
        time.sleep(1)
        dialog = self.click(window, 320)
        x('xdotool', 'key', 'Escape')  # rezygnacja
        until(lambda: dialog not in shown('.*'))
        self.click(window, 320)
        self.choose(path)
        until(lambda: self.service.files)
        self.assertEqual(self.service.files, [('/api/window/file?who=ann&name=price%20list.bin', content)])
        # zamknięcie w trakcie wyboru nic nie robi, a strona działa dalej
        self.click(window, 320)
        self.close_under(window)
        self.click(window, 320)
        self.choose(path)
        until(lambda: len(self.service.files) == 2)

    def test_folder(self):
        folder = f'{self.dir}/launch week'
        os.mkdir(folder)
        self.run_program()
        window = until(shown)[0]
        self.inside()
        time.sleep(1)
        dialog = self.click(window, 540)
        x('xdotool', 'key', 'Escape')
        until(lambda: dialog not in shown('.*'))
        self.assertEqual(self.service.folders, [])
        self.click(window, 540)
        self.choose(folder)
        until(lambda: self.service.folders == [folder])
        until(lambda: 'GET /folder/p_0123abcd' in self.service.asked)
        # usługa ruszyła od nowa: program sam wchodzi drugi raz
        self.service.cookies.clear()
        self.service.folder = {'ok': False, 'error': 'bad-path', 'reason': 'sensitive'}
        time.sleep(2)
        dialog = self.click(window, 540)
        self.choose(folder)
        until(lambda: len(self.service.folders) == 2)
        until(lambda: focused() not in ('', window, dialog))  # „Couldn't add that folder.”
        x('xdotool', 'key', 'Return')
        self.assertEqual(sum(a.startswith('GET /folder/') for a in self.service.asked), 1)
        until(lambda: focused() == window)
        self.click(window, 540)
        self.close_under(window)
        self.assertEqual(len(self.service.folders), 2)
        log = open(self.log, encoding='utf8').read()
        self.assertNotIn('launch week', log + ' '.join(self.service.asked))

    def test_wayland_says_nothing_so_a_notification(self):
        note = f'{self.dir}/notes'
        self.children.append(subprocess.Popen(['dbus-monitor', '--session'], stdout=open(note, 'wb'), stderr=subprocess.DEVNULL))
        self.run_program('--hidden', WAYLAND_DISPLAY='wayland-none')
        self.wait_look()
        self.work(1, 'Air Ani')
        until(lambda: 'New work from Air Ani' in open(note, encoding='utf8', errors='replace').read(), 25)
        self.assertFalse(shown())
        # klik w powiadomienie to ta sama czynność
        x('gdbus', 'call', '--session', '--dest', 'ai.modularos.window', '--object-path', '/ai/modularos/window',
          '--method', 'org.freedesktop.Application.ActivateAction', 'show', '[]', '{}')
        until(shown)

    def test_link_goes_to_the_browser(self):
        self.run_program()
        window = until(shown)[0]
        self.inside()
        time.sleep(1)
        opened = f'{self.dir}/opened'
        apps = f'{self.dir}/.local/share/applications'
        os.makedirs(apps)
        self.stub('browser', f'echo "$@" >> "{opened}"')
        with open(f'{apps}/test-browser.desktop', 'w', encoding='utf8') as f:
            f.write(f'[Desktop Entry]\nType=Application\nName=T\nExec={self.dir}/bin/browser %u\nMimeType=x-scheme-handler/https;\n')
        with open(f'{apps}/mimeapps.list', 'w', encoding='utf8') as f:
            f.write('[Default Applications]\nx-scheme-handler/https=test-browser.desktop\n')
        x('xdotool', 'mousemove', '--window', window, '60', '60', 'click', '1')
        until(lambda: os.path.exists(opened))
        self.assertIn('https://example.com/x', open(opened, encoding='utf8').read())
        self.assertFalse(any('example' in a for a in self.service.asked))

    def test_browser_without_webkit(self):
        empty = f'{self.dir}/no-gi/gi'
        os.makedirs(empty)
        with open(f'{empty}/__init__.py', 'w', encoding='utf8') as f:
            f.write("raise ImportError('nie ma GTK')")
        env = {'PYTHONPATH': os.path.dirname(empty)}
        self.assertEqual(self.run_program('--hidden', **env).wait(10), 0)
        self.assertFalse(os.path.exists(f'{self.dir}/xdg-open'))
        self.stub('xdg-open', f'echo "$1" > "{self.dir}/arg"; curl -sS -o /dev/null -w "%{{redirect_url}}" "$1" > "{self.dir}/where"')
        self.assertEqual(self.run_program(**env).wait(15), 0)
        self.assertRegex(open(f'{self.dir}/arg', encoding='utf8').read(), r'^http://127\.0\.0\.1:\d+/$')
        until(lambda: os.path.getsize(f'{self.dir}/where'))
        self.assertEqual(list(self.service.codes.items()), [(self.service.every[0], 'browser')])
        self.assertIn(self.service.every[0], open(f'{self.dir}/where', encoding='utf8').read())
        self.quiet()


def main():
    missing = [t for t in TOOLS if not shutil.which(t)]
    if sys.platform != 'linux' or missing:
        print('SKIP: program okna sprawdza się na Linuksie; brakuje: ' + (', '.join(missing) or 'Linuksa'))
        return 0
    if os.environ.get('MO_TEST_INSIDE'):
        return 0 if unittest.main(exit=False, verbosity=2, warnings='ignore').result.wasSuccessful() else 1
    read, write = os.pipe()
    given = os.environ.get('MO_TEST_DISPLAY')  # własny niewidoczny ekran, na przykład Xorg z dwoma wyjściami `dummy`
    screen = given or subprocess.Popen(['Xvfb', '-displayfd', str(write), '-nolisten', 'tcp', '-screen', '0', '1280x1000x24'],
                                       pass_fds=[write], stderr=subprocess.DEVNULL)
    env = {k: v for k, v in os.environ.items() if k not in ('WAYLAND_DISPLAY', 'XAUTHORITY', 'XDG_SESSION_TYPE')}
    env.update(DISPLAY=given or ':' + os.read(read, 8).decode().strip(), MO_TEST_INSIDE='1', GSETTINGS_BACKEND='memory')
    manager = subprocess.Popen(os.environ.get('MO_TEST_MANAGER', 'metacity').split(), env=env, stderr=subprocess.DEVNULL)
    try:
        until(lambda: '#' in subprocess.run(['xprop', '-root', '_NET_SUPPORTING_WM_CHECK'], env=env, capture_output=True, text=True).stdout)
        return subprocess.run(['dbus-run-session', '--', sys.executable, __file__, *sys.argv[1:]], env=env).returncode
    finally:
        manager.send_signal(signal.SIGTERM)
        if not given:
            screen.terminate()


if __name__ == '__main__':
    sys.exit(main())
