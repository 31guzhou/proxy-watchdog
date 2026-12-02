#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""proxy-watchdog / macOS 版 —— 两机场测速、选边、切节点、系统代理接管、异常兜底.

Windows 版 watchdog.ps1 的 Python 移植: 保留测量与选边策略(Update-Relay 等),
外壳层(注册表/Job/user32/WMI)换成 networksetup + signals + start_new_session.

用法:
  python3 watchdog.py                    前台运行, 按 Q / Ctrl-C 退出
  python3 watchdog.py --no-sysproxy      干跑: 只测速选边, 不接管系统代理
  python3 watchdog.py --run-seconds 120  跑指定秒数后自动退出
  python3 watchdog.py --repair-network   还原系统代理 + 停残留进程
  python3 watchdog.py --stop             停止本目录的看门狗并还原代理
  python3 watchdog.py --traffic          打印本机记账(经中转的流量)
  python3 watchdog.py --guard --parent-pid <PID> --root <DIR>   内部: 守护进程
"""

import argparse
import atexit
import concurrent.futures
import http.client
import json
import os
import select
import shutil
import signal
import socket
import socketserver
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

try:                      # macOS 上一定有; 缺了也只是禁用"单实例锁/Q 键"
    import fcntl
except ImportError:       # pragma: no cover
    fcntl = None
try:
    import termios
except ImportError:       # pragma: no cover
    termios = None

VERSION = '0.1-mac'
SCRIPT = os.path.abspath(__file__)

# ---------------------------------------------------------------- 基础工具
LOG_COLORS = {'INFO': '', 'EVT': '\033[33m', 'WARN': '\033[93m', 'ERROR': '\033[91m',
              'START': '\033[92m', 'STOP': '\033[92m', 'STAT': ''}
COLOR_ON = sys.stdout.isatty()


def _ts():
    return time.strftime('%H:%M:%S')


def write_log(msg, level='INFO'):
    line = '[%s] [%-5s] %s' % (_ts(), level, msg)
    if COLOR_ON and level in LOG_COLORS and LOG_COLORS[level]:
        print(LOG_COLORS[level] + line + '\033[0m', flush=True)
    else:
        print(line, flush=True)
    if LOG_FILE:
        try:
            with open(LOG_FILE, 'a', encoding='utf-8') as f:
                f.write(line + '\n')
        except OSError:
            pass


def write_status(msg):
    line = '[%s] %s' % (_ts(), msg)
    print(line, flush=True)
    if LOG_FILE:
        try:
            with open(LOG_FILE, 'a', encoding='utf-8') as f:
                f.write(line + '\n')
        except OSError:
            pass


def fmt_kbs(k):
    return '--' if k < 0 else '%d' % round(k)


def fmt_ms(m):
    return '--' if m < 0 else '%dms' % round(m)


def fmt_bytes(b):
    b = float(b)
    if b < 1024:
        return '%dB' % round(b)
    if b < 1048576:
        return '%.1fKB' % (b / 1024)
    if b < 1073741824:
        return '%.1fMB' % (b / 1048576)
    return '%.2fGB' % (b / 1073741824)


def run_cmd(cmd, timeout=6):
    """返回 (rc, stdout, stderr); 永不抛异常."""
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, text=True)
        return p.returncode, p.stdout, p.stderr
    except Exception as e:  # noqa: BLE001 - 全部吞掉, 调用方只看结果
        return 1, '', str(e)


def atomic_write(path, text):
    tmp = path + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        f.write(text)
    os.replace(tmp, path)


def deep_merge(base, over):
    """config.local.json 覆盖 config.json：只覆盖写了的键，嵌套字典递归合并."""
    if not isinstance(base, dict) or not isinstance(over, dict):
        return over
    out = dict(base)
    for k, v in over.items():
        out[k] = deep_merge(base.get(k), v) if isinstance(v, dict) and isinstance(base.get(k), dict) else v
    return out


def load_json(path, default=None):
    try:
        with open(path, 'r', encoding='utf-8') as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


# ---------------------------------------------------------------- 全局状态
ROOT = os.path.dirname(SCRIPT)
CFG = {}
LOG_FILE = ''
G = {
    'stop': False,
    'sides': {},          # key -> Side
    'relay_backend': None,
    'cur_fail': 0,
    'cand': None,
    'cand_cycles': 0,
    'swap_order': False,
    'thr_clash': -1.0,
    'thr_sakura': -1.0,
    'last_thr_time': 0.0,
    'last_thr_try': 0.0,
    'test_url_idx': 0,
    'last_url_rotate': 0.0,
    'health_at': 0.0,
    'last_health_try': 0.0,
    'health_clash': -1,
    'health_sakura': -1,
    'last_upfails': 0,
    'geo_state': {},
    'geo_node_seen': {},
    'last_geo': 0.0,
    'geo_block_logged': False,
    'last_group_refresh': 0.0,
    'last_log_rotate': 0.0,
    'last_guard_check': 0.0,
    'guard_respawns': 0,
    'relay': None,
    'socks': None,
    'guardian_pid': 0,
    'takeover': True,
}
QKEY = {'fd': None, 'old': None}


class Side:
    def __init__(self, key, obj):
        self.key = key
        self.name = str(obj.get('name') or key)
        self.app_bundle = str(obj.get('app_bundle') or '')
        self.app_exe = str(obj.get('app_exe') or '')
        self.core_exe = str(obj.get('core_exe') or '')
        self.proxy_port = int(obj.get('proxy_port') or 0)
        self.api_base = str(obj.get('api_base') or '')
        self.api_port = int(obj.get('api_port') or 0)
        self.api_unix = str(obj.get('api_unix') or '')
        self.secret = str(obj.get('secret') or '')
        self.auth = ''
        self.api_ok = False
        self.api_fails = 0
        self.switch_api_fails = 0
        self.dead_cycles = 0
        self.ctl_restarts = 0
        self.launched_by_us = False
        self.last_launch = 0.0
        self.slow = 0
        self.last_switch = 0.0
        self.main_group = None
        self.kbs = -1.0
        self.probe_ms = -1.0
        self.ready = False
        self.blacklist = {}
        self.thr_history = []
        self.node_fail_streak = 0
        self.rapid_crashes = 0
        self.last_auth_try = 0.0
        # 启动失败退避: 起不来(如 App 路径错/端口被占)时不要每轮重试
        self.launch_fails = 0
        self.next_launch = 0.0


def expand_path(p):
    if not p or not isinstance(p, str):
        return p
    return os.path.expanduser(os.path.expandvars(p))


def cfg_get(obj, key, default=None):
    if isinstance(obj, dict):
        v = obj.get(key, default)
        return default if v is None else v
    return default


# ---------------------------------------------------------------- 系统代理(networksetup)
HAVE_NETWORKSETUP = bool(shutil.which('networksetup'))


def list_services():
    rc, out, _ = run_cmd(['networksetup', '-listallnetworkservices'])
    if rc != 0:
        return []
    services = []
    for line in out.splitlines()[1:]:
        name = line.strip()
        if not name or name.startswith('*'):
            continue
        services.append(name)
    return services


def target_services():
    """按 config.sysproxy.services 挑网络服务.

    "auto"(默认) = 所有启用项; 也可以写 "Wi-Fi" 或 ["Wi-Fi", "Thunderbolt Bridge"].
    配置里写了但不存在/已禁用的服务会被忽略(只提示一次).
    """
    enabled = list_services()
    want = CFG.get('sysproxy_services') or 'auto'
    if isinstance(want, str):
        want = [x.strip() for x in want.split(',') if x.strip()]
    names = [str(x) for x in (want or []) if str(x).strip() and str(x).strip() != 'auto']
    if not names:
        return enabled
    missing = [s for s in names if s not in enabled]
    if missing and not G.get('svc_warned'):
        G['svc_warned'] = True
        write_log('config.json 的 sysproxy.services 里这些服务不存在或已禁用，已忽略: %s'
                  % ', '.join(missing), 'WARN')
    picked = [s for s in names if s in enabled]
    return picked or enabled


def _parse_proxy(out):
    d = {'enabled': False, 'server': '', 'port': 0}
    for line in out.splitlines():
        if ':' not in line:
            continue
        k, v = line.split(':', 1)
        k, v = k.strip(), v.strip()
        if k == 'Enabled':
            d['enabled'] = v.lower().startswith('y')
        elif k == 'Server':
            d['server'] = v
        elif k == 'Port':
            try:
                d['port'] = int(v)
            except ValueError:
                d['port'] = 0
    return d


def get_proxy(svc, kind):
    flag = {'web': '-getwebproxy', 'secure': '-getsecurewebproxy',
            'socks': '-getsocksfirewallproxy'}[kind]
    rc, out, _ = run_cmd(['networksetup', flag, svc])
    return _parse_proxy(out) if rc == 0 else {'enabled': False, 'server': '', 'port': 0}


def get_bypass(svc):
    rc, out, _ = run_cmd(['networksetup', '-getproxybypassdomains', svc])
    if rc != 0:
        return []
    out = out.strip()
    if not out or 'There aren' in out:
        return []
    return [x.strip() for x in out.splitlines() if x.strip()]


def get_pac(svc):
    """PAC(/AutoConfigURL): {'enabled': bool, 'url': str}."""
    rc, out, _ = run_cmd(['networksetup', '-getautoproxyurl', svc])
    d = {'enabled': False, 'url': ''}
    if rc != 0:
        return d
    for line in out.splitlines():
        if ':' not in line:
            continue
        k, v = line.split(':', 1)
        k, v = k.strip(), v.strip()
        if k == 'Enabled':
            d['enabled'] = v.lower().startswith('y')
        elif k == 'URL':
            d['url'] = v
    return d


def read_all(services):
    """{svc: {web, secure, socks, bypass, pac}}"""
    snap = {}
    for svc in services:
        snap[svc] = {'web': get_proxy(svc, 'web'),
                     'secure': get_proxy(svc, 'secure'),
                     'socks': get_proxy(svc, 'socks'),
                     'bypass': get_bypass(svc),
                     'pac': get_pac(svc)}
    return snap


def _set_proxy(svc, kind, host, port):
    flag = {'web': '-setwebproxy', 'secure': '-setsecurewebproxy',
            'socks': '-setsocksfirewallproxy'}[kind]
    run_cmd(['networksetup', flag, svc, host, str(port)])


def _set_state(svc, kind, on):
    flag = {'web': '-setwebproxystate', 'secure': '-setsecurewebproxystate',
            'socks': '-setsocksfirewallproxystate'}[kind]
    run_cmd(['networksetup', flag, svc, 'on' if on else 'off'])


def _set_bypass(svc, domains):
    run_cmd(['networksetup', '-setproxybypassdomains', svc] + (list(domains) or ['']))


def _set_pac_url(svc, url):
    run_cmd(['networksetup', '-setautoproxyurl', svc, url])


def _set_pac_state(svc, on):
    run_cmd(['networksetup', '-setautoproxystate', svc, 'on' if on else 'off'])


def proxy_takeover(relay_port, socks_port, bypass):
    services = target_services()
    for svc in services:
        _set_proxy(svc, 'web', '127.0.0.1', relay_port)
        _set_proxy(svc, 'secure', '127.0.0.1', relay_port)
        _set_proxy(svc, 'socks', '127.0.0.1', socks_port)
        # -setwebproxy/-setsecurewebproxy/-setsocksfirewallproxy 本身就会打开开关
        # PAC 优先级高于固定代理, 不关掉的话部分程序会绕过我们的中转口
        _set_pac_state(svc, False)
        if bypass:
            _set_bypass(svc, bypass)
    return services


def proxy_restore(backup):
    """按备份逐服务还原; 备份里没有的服务一律关掉."""
    if not backup:
        return '无备份可还原'
    services = set(target_services()) | set(backup.keys())
    for svc in sorted(services):
        rec = backup.get(svc)
        if not rec:
            for kind in ('web', 'secure', 'socks'):
                _set_state(svc, kind, False)
            continue
        for kind in ('web', 'secure', 'socks'):
            orig = rec.get(kind) or {}
            if orig.get('enabled'):
                _set_proxy(svc, kind, orig.get('server') or '127.0.0.1',
                           int(orig.get('port') or 0))
                _set_state(svc, kind, True)
            else:
                # 原本下面没填地址: 我们接管时写进去的 127.0.0.1:17890 要主动清掉,
                # 否则会残留成 "Enabled: No + Server: 127.0.0.1 Port: 17890".
                # 注意 -setwebproxy <svc> "" 0 会顺手打开开关, 所以下面紧跟一次 off.
                if not orig.get('server') and not int(orig.get('port') or 0):
                    _set_proxy(svc, kind, '', 0)
                _set_state(svc, kind, False)
        # bypass 只在备份里真有内容时才写回; 空列表写进去会变成"一个空条目",
        # 而 networksetup 没有任何办法把这个空条目再清掉(实测).
        if rec.get('bypass'):
            _set_bypass(svc, rec.get('bypass'))
        # PAC 也按备份还原(老备份里没有 pac 字段就跳过)
        pac = rec.get('pac')
        if pac:
            if pac.get('url'):
                _set_pac_url(svc, pac['url'])
            _set_pac_state(svc, bool(pac.get('enabled')))
    return '已按备份还原 %d 个网络服务' % len(backup)


def proxy_current_ok(relay_port, socks_port):
    """当前系统代理是否指向中转口(忽略 bypass); PAC 必须关闭, 它优先级更高会绕过中转."""
    for svc in target_services():
        if get_pac(svc)['enabled']:
            return False
        for kind, port in (('web', relay_port), ('secure', relay_port), ('socks', socks_port)):
            cur = get_proxy(svc, kind)
            if not cur['enabled'] or cur['server'] != '127.0.0.1' or cur['port'] != port:
                return False
    return True


def proxy_repair_dead():
    """启动兜底: 系统代理指向本机但端口不监听(上次崩溃残留) -> 关掉, 保证能上网."""
    fixed = 0
    for svc in target_services():
        for kind in ('web', 'secure', 'socks'):
            cur = get_proxy(svc, kind)
            if not cur['enabled']:
                continue
            if cur['server'] in ('127.0.0.1', 'localhost', '::1') and not tcp_open(cur['port']):
                _set_state(svc, kind, False)
                fixed += 1
    return '关闭 %d 项指向死端口的代理设置' % fixed


# ---------------------------------------------------------------- 中转层
def _pump(src, dst, upload, relay):
    try:
        while True:
            data = src.recv(65536)
            if not data:
                break
            dst.sendall(data)
            relay.add_traffic(upload, len(data))
    except OSError:
        pass
    finally:
        try:
            dst.shutdown(socket.SHUT_WR)   # 半关闭: 让对端把剩余数据传完
        except OSError:
            pass


class Relay:
    """HTTP 中转: 浏览器连 17890, 字节原样转发给后端代理口."""

    def __init__(self, port, backend, class_ports):
        self.port = port
        self._backend = backend
        self._class_ports = class_ports
        self._lock = threading.Lock()
        self._live = 0
        self._upfails = 0
        self._stats = {'cUp': 0, 'cDown': 0, 'sUp': 0, 'sDown': 0}
        self._server = None
        self._thread = None

    def backend(self):
        with self._lock:
            return self._backend

    def set_backend(self, port):
        with self._lock:
            self._backend = port

    def live(self):
        return self._live

    def upstream_fails(self):
        return self._upfails

    def add_live(self, delta):
        with self._lock:
            self._live = max(0, self._live + delta)

    def add_traffic(self, upload, n):
        port = self.backend()
        cls = 'clash' if port == self._class_ports.get('clash') else (
            'sakura' if port == self._class_ports.get('sakura') else None)
        if not cls:
            return
        key = ('cUp' if upload else 'cDown') if cls == 'clash' else ('sUp' if upload else 'sDown')
        with self._lock:
            self._stats[key] += n

    def stats(self):
        with self._lock:
            return dict(self._stats)

    def start(self):
        relay = self

        class Handler(socketserver.BaseRequestHandler):
            def handle(self):
                try:
                    up = socket.create_connection(('127.0.0.1', relay.backend()), timeout=5)
                except OSError:
                    with relay._lock:
                        relay._upfails += 1
                    return
                relay.add_live(1)
                try:
                    t1 = threading.Thread(target=_pump, args=(self.request, up, True, relay), daemon=True)
                    t2 = threading.Thread(target=_pump, args=(up, self.request, False, relay), daemon=True)
                    t1.start()
                    t2.start()
                    t1.join()
                    t2.join()
                finally:
                    relay.add_live(-1)
                    for s in (self.request, up):
                        try:
                            s.close()
                        except OSError:
                            pass

        class Server(socketserver.ThreadingTCPServer):
            daemon_threads = True
            allow_reuse_address = True

        self._server = Server(('127.0.0.1', self.port), Handler)
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def stop(self):
        if self._server:
            self._server.shutdown()
            self._server.server_close()


class SocksRelay:
    """SOCKS5 中转: 客户端连 17891, 内部用 HTTP CONNECT 转给后端代理."""

    def __init__(self, port, backend, class_ports, sink=None):
        self.port = port
        self._backend = backend
        self._class_ports = class_ports
        self._sink = sink        # 记账仍归到 HTTP 中转的计数器
        self._lock = threading.Lock()
        self._server = None
        self._thread = None

    def add_traffic(self, upload, n):
        if self._sink is not None:
            self._sink.add_traffic(upload, n)

    def backend(self):
        with self._lock:
            return self._backend

    def set_backend(self, port):
        with self._lock:
            self._backend = port

    def start(self):
        relay = self

        class Handler(socketserver.BaseRequestHandler):
            def handle(self):
                try:
                    self._handle()
                except OSError:
                    pass

            def _handle(self):
                s = self.request
                hdr = self._readn(s, 2)
                if hdr[0] != 5:
                    return
                self._readn(s, hdr[1])
                s.sendall(b'\x05\x00')
                req = self._readn(s, 4)
                if req[0] != 5 or req[1] != 1:
                    s.sendall(b'\x05\x07\x00\x01' + b'\x00' * 6)
                    return
                atype = req[3]
                if atype == 1:
                    host = '.'.join(str(b) for b in self._readn(s, 4))
                elif atype == 3:
                    n = self._readn(s, 1)[0]
                    host = self._readn(s, n).decode('ascii', 'replace')
                elif atype == 4:
                    raw = self._readn(s, 16)
                    host = str(socket.inet_ntop(socket.AF_INET6, raw))
                else:
                    return
                port = int.from_bytes(self._readn(s, 2), 'big')
                up = socket.create_connection(('127.0.0.1', relay.backend()), timeout=6)
                creq = ('CONNECT %s:%d HTTP/1.1\r\nHost: %s:%d\r\nProxy-Connection: keep-alive\r\n\r\n'
                        % (host, port, host, port)).encode('ascii', 'replace')
                up.sendall(creq)
                buf = b''
                while b'\r\n\r\n' not in buf:
                    chunk = up.recv(1024)
                    if not chunk:
                        up.close()
                        return
                    buf += chunk
                    if len(buf) > 8192:
                        break
                if not (buf.startswith(b'HTTP/1.1 200') or buf.startswith(b'HTTP/1.0 200')):
                    up.close()
                    return
                s.sendall(b'\x05\x00\x00\x01' + b'\x00' * 6)
                t1 = threading.Thread(target=_pump, args=(s, up, True, relay), daemon=True)
                t2 = threading.Thread(target=_pump, args=(up, s, False, relay), daemon=True)
                t1.start()
                t2.start()
                t1.join()
                t2.join()
                try:
                    up.close()
                except OSError:
                    pass

            @staticmethod
            def _readn(s, n):
                buf = b''
                while len(buf) < n:
                    chunk = s.recv(n - len(buf))
                    if not chunk:
                        raise OSError('closed')
                    buf += chunk
                return buf

        class Server(socketserver.ThreadingTCPServer):
            daemon_threads = True
            allow_reuse_address = True

        self._server = Server(('127.0.0.1', self.port), Handler)
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def stop(self):
        if self._server:
            self._server.shutdown()
            self._server.server_close()


def tcp_open(port, host='127.0.0.1', timeout=0.4):
    if not port:
        return False
    try:
        with socket.create_connection((host, int(port)), timeout=timeout):
            return True
    except OSError:
        return False


# ---------------------------------------------------------------- 测速 / 探测(走代理口)
def _opener(port, timeout_s):
    proxy = 'http://127.0.0.1:%d' % int(port)
    return urllib.request.build_opener(
        urllib.request.ProxyHandler({'http': proxy, 'https': proxy}))


def probe(port, url, timeout_ms):
    """轻量延迟探测: 返回毫秒, 失败 -1."""
    t0 = time.monotonic()
    try:
        opener = _opener(port, timeout_ms / 1000.0)
        req = urllib.request.Request(url, headers={'User-Agent': 'ProxyWatchdog/3'})
        with opener.open(req, timeout=timeout_ms / 1000.0) as resp:
            if resp.status >= 400:
                return -1.0
            resp.read(2048)
        return (time.monotonic() - t0) * 1000.0
    except urllib.error.HTTPError:
        return -1.0
    except Exception:  # noqa: BLE001
        return -1.0


def speed(port, url, max_bytes, timeout_ms):
    """吞吐测量(KB/s): 跳过前 25% 避开 TCP 慢启动, 失败 -1."""
    try:
        opener = _opener(port, timeout_ms / 1000.0)
        req = urllib.request.Request(url, headers={'User-Agent': 'ProxyWatchdog/3'})
        with opener.open(req, timeout=timeout_ms / 1000.0) as resp:
            if resp.status >= 400:
                return -1.0
            t_start = time.monotonic()
            mark_bytes = max_bytes // 4
            mark_time = None
            mark_total = 0
            total = 0
            while total < max_bytes:
                chunk = resp.read(16384)
                if not chunk:
                    break
                total += len(chunk)
                if mark_time is None and total >= mark_bytes:
                    mark_time = time.monotonic()
                    mark_total = total
            elapsed_total = time.monotonic() - t_start
        if total < 8192:
            return -1.0
        if mark_time is not None and total > mark_total:
            secs = time.monotonic() - mark_time
            nbytes = total - mark_total
        else:
            secs, nbytes = elapsed_total, total
        if secs <= 0:
            secs = 0.001
        return (nbytes / 1024.0) / secs
    except Exception:  # noqa: BLE001
        return -1.0


def real_health_one(port, url, timeout_ms):
    """真实站点能否打开: HTTP < 500 算通(4xx 说明链路通, 5xx 是半死的典型)."""
    try:
        opener = _opener(port, timeout_ms / 1000.0)
        req = urllib.request.Request(url, headers={'User-Agent': 'ProxyWatchdog/3'})
        with opener.open(req, timeout=timeout_ms / 1000.0) as resp:
            st = resp.status
            try:
                resp.read(1024)
            except OSError:
                pass
            return st < 500
    except urllib.error.HTTPError as e:
        return e.code < 500
    except Exception:  # noqa: BLE001
        return False


def fetch_text(port, url, timeout_ms, max_chars=2000):
    try:
        opener = _opener(port, timeout_ms / 1000.0)
        req = urllib.request.Request(url, headers={'User-Agent': 'ProxyWatchdog/3'})
        with opener.open(req, timeout=timeout_ms / 1000.0) as resp:
            if resp.status >= 400:
                return None
            return resp.read(max_chars).decode('utf-8', 'replace')
    except Exception:  # noqa: BLE001
        return None


# ---------------------------------------------------------------- Clash / mihomo API
class UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, path, timeout=4.0):
        super().__init__('localhost', timeout=timeout)
        self._unix_path = path

    def connect(self):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(self.timeout)
        s.connect(self._unix_path)
        self.sock = s


def api_call(side, method, path, body=None, timeout=4.0):
    """返回 (code, text); 失败 code=0. mac 上 Clash 控制口可能是 unix socket."""
    try:
        if side.api_unix and os.path.exists(side.api_unix):
            conn = UnixHTTPConnection(side.api_unix, timeout)
        else:
            if not side.api_port:
                return 0, 'no api port'
            conn = http.client.HTTPConnection('127.0.0.1', side.api_port, timeout=timeout)
        headers = {}
        if side.auth:
            headers['Authorization'] = 'Bearer ' + side.auth
        data = None
        if body is not None:
            headers['Content-Type'] = 'application/json'
            data = body.encode('utf-8')
        conn.request(method, path, body=data, headers=headers)
        resp = conn.getresponse()
        text = resp.read(262144).decode('utf-8', 'replace')
        code = resp.status
        conn.close()
        return code, text
    except Exception as e:  # noqa: BLE001
        return 0, str(e)


def api_json(side, path):
    code, text = api_call(side, 'GET', path)
    if code != 200:
        return None
    try:
        return json.loads(text)
    except ValueError:
        return None


def update_clash_auth(side):
    cands = []
    if side.secret:
        cands.append(side.secret)
    for secret in cands + ['']:
        side.auth = secret
        code, _ = api_call(side, 'GET', '/version', timeout=3.0)
        if code == 200:
            side.api_ok = True
            write_log('Clash 控制 API 就绪 (%s)' % (side.api_unix or ('127.0.0.1:%d' % side.api_port)), 'EVT')
            return True
    side.auth = ''
    side.api_ok = False
    return False


def api_ping(side):
    code, _ = api_call(side, 'GET', '/version', timeout=3.0)
    return code == 200


# ---------------------------------------------------------------- 进程管理(pgrep/ps)
def find_pid(exe_path):
    if not exe_path:
        return 0
    rc, out, _ = run_cmd(['pgrep', '-f', exe_path])
    for tok in out.split():
        try:
            pid = int(tok)
        except ValueError:
            continue
        rc2, cmd, _ = run_cmd(['ps', '-p', str(pid), '-o', 'command='])
        if rc2 == 0 and exe_path in cmd:
            return pid
    return 0


def proc_info(pid):
    """(存活, 命令, 启动时刻); 僵尸算死."""
    if not pid or pid <= 0:
        return False, '', ''
    rc, stat, _ = run_cmd(['ps', '-p', str(pid), '-o', 'stat='])
    if rc != 0 or not stat.strip():
        return False, '', ''
    if stat.strip().startswith('Z'):
        return False, '', ''
    rc, cmd, _ = run_cmd(['ps', '-p', str(pid), '-o', 'command='])
    rc2, lstart, _ = run_cmd(['ps', '-p', str(pid), '-o', 'lstart='])
    return True, (cmd.strip() if rc == 0 else ''), (lstart.strip() if rc2 == 0 else '')


def kill_pid(pid, grace=2.0):
    if not proc_info(pid)[0]:
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        return
    deadline = time.time() + grace
    while time.time() < deadline:
        if not proc_info(pid)[0]:
            return
        time.sleep(0.15)
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass


def stop_side(side):
    # 先礼后兵: 让 App 自己退出(保存状态), 再对残留进程 TERM->KILL
    app_name = os.path.basename(side.app_bundle or '').replace('.app', '')
    if app_name and find_pid(side.app_exe):
        run_cmd(['osascript', '-e', 'quit app "%s"' % app_name], timeout=10)
        deadline = time.time() + 4
        while time.time() < deadline and find_pid(side.app_exe):
            time.sleep(0.2)
    for exe in (side.app_exe, side.core_exe):
        pid = find_pid(exe)
        if pid:
            kill_pid(pid, 3.0)
    if find_pid(side.app_exe) or find_pid(side.core_exe):
        time.sleep(0.4)


def side_proc(side):
    """GUI 模式: 优先 App 进程, 再退回内核进程."""
    return find_pid(side.app_exe) or find_pid(side.core_exe)


def save_pids(path):
    lines = []
    for key in ('clash', 'sakura'):
        side = G['sides'][key]
        for exe in (side.app_exe, side.core_exe):
            pid = find_pid(exe)
            if pid:
                lines.append('%d\t%s\t%s' % (pid, exe, proc_info(pid)[2]))
    try:
        atomic_write(path, '\n'.join(lines) + ('\n' if lines else ''))
    except OSError:
        pass


# ---------------------------------------------------------------- 单侧状态 / 启动
def side_ready(side):
    return tcp_open(side.proxy_port)


def _launch_backoff(side):
    """启动失败后退避: 30s → 60 → 120 → 240 → 300, 连续 5 次失败就暂停到下次启动."""
    n = side.launch_fails
    if n >= 5:
        return 86400
    return min(300, 30 * (2 ** max(0, n - 1)))


def start_side(side):
    side.ready = False
    if not side.app_bundle:
        write_log('%s 缺少 app_bundle，无法启动' % side.name, 'ERROR')
        side.launch_fails += 1
        side.next_launch = time.time() + _launch_backoff(side)
        return False
    # -g: 不抢焦点; 不弹窗口之外 mac 上的 GUI 本来就不会多开控制台
    rc, _, err = run_cmd(['open', '-g', '-a', side.app_bundle], timeout=15)
    if rc != 0:
        side.launch_fails += 1
        side.next_launch = time.time() + _launch_backoff(side)
        write_log('启动 %s 失败(第 %d 次, %s 秒后再试): %s'
                  % (side.name, side.launch_fails,
                     int(side.next_launch - time.time()), err.strip()), 'ERROR')
        return False
    side.last_launch = time.time()
    side.launched_by_us = True
    write_log('正在启动 %s (GUI 模式) ...' % side.name, 'EVT')
    ok = wait_side_ports(side)
    if ok:
        side.launch_fails = 0
        side.next_launch = 0.0
    else:
        side.launch_fails += 1
        side.next_launch = time.time() + _launch_backoff(side)
        if side.launch_fails >= 5:
            write_log('%s 连续 %d 次启动失败，暂停自动重启直到下次启动'
                      % (side.name, side.launch_fails), 'ERROR')
        else:
            write_log('%s 启动未就绪(第 %d 次)，%d 秒后再试'
                      % (side.name, side.launch_fails,
                         int(side.next_launch - time.time())), 'WARN')
    return ok


def wait_side_ports(side):
    deadline = time.time() + 60
    while time.time() < deadline:
        if G['stop']:
            return False          # Ctrl-C / Q: 启动等待期间也要能立刻退出
        if tcp_open(side.proxy_port):
            break
        time.sleep(0.3)
    if not tcp_open(side.proxy_port):
        write_log('%s 60 秒内代理端口 %d 未就绪' % (side.name, side.proxy_port), 'ERROR')
        return False
    side.ready = True
    if side.key == 'clash':
        update_clash_auth(side)
    else:
        side.api_ok = bool(side.api_port) and api_ping(side)
    save_pids(os.path.join(ROOT, 'state', 'pids.tsv'))
    write_log('%s 就绪 (代理口 %d)' % (side.name, side.proxy_port), 'EVT')
    return True


def ensure_side(side):
    pid = side_proc(side)
    port_ok = side_ready(side)
    if pid and port_ok:
        side.ready = True
        side.api_ok = update_clash_auth(side) if side.key == 'clash' else (bool(side.api_port) and api_ping(side))
        if not side.api_ok:
            write_log('%s 控制 API 不可用(节点切换暂不可用)，继续使用该侧' % side.name, 'WARN')
        write_log('采用已在运行的 %s (PID %d)' % (side.name, pid), 'INFO')
        save_pids(os.path.join(ROOT, 'state', 'pids.tsv'))
        return True
    if pid:
        write_log('%s 状态异常(代理口=%s)，重启' % (side.name, port_ok), 'WARN')
        stop_side(side)
    return start_side(side)


# ---------------------------------------------------------------- 测量
def measure_probe():
    a = G['sides']['clash'].proxy_port
    b = G['sides']['sakura'].proxy_port
    url = CFG['probe_url']
    timeout = CFG['probe_timeout']
    swap = G['swap_order']
    G['swap_order'] = not swap
    seq = [('sakura', b), ('clash', a)] if swap else [('clash', a), ('sakura', b)]
    res = {}
    for key, port in seq:
        res[key] = probe(port, url, timeout) if port else -1.0
    return res


def measure_throughput():
    a = G['sides']['clash'].proxy_port
    b = G['sides']['sakura'].proxy_port
    url = test_url()
    swap = G['swap_order']
    seq = [('sakura', b), ('clash', a)] if swap else [('clash', a), ('sakura', b)]
    res = {}
    for key, port in seq:
        res[key] = speed(port, url, CFG['max_bytes'], CFG['speed_timeout']) if port else -1.0
    now = time.time()
    G['last_thr_try'] = now
    G['last_thr_time'] = now
    return res


def test_url():
    urls = CFG['test_urls'] or ['https://proof.ovh.net/files/10Mb.dat']
    return urls[G['test_url_idx'] % len(urls)]


def measure_health_side(key):
    side = G['sides'][key]
    if not side.proxy_port or not side_ready(side):
        return -1
    ok = 0
    for url in CFG['health_urls']:
        if real_health_one(side.proxy_port, url, CFG['health_timeout']):
            ok += 1
    return ok


def set_health(key, ok):
    if ok < 0:
        return
    G['health_' + key] = ok
    G['health_at'] = time.time()


def health_of(key):
    if not CFG['health_enabled']:
        return -1
    return G['health_' + key]


def health_fresh():
    if not CFG['health_enabled'] or CFG['health_total'] < 1 or not G['health_at']:
        return False
    return (time.time() - G['health_at']) < (CFG['health_every'] * 3 + 15)


def side_sick(key):
    if not health_fresh():
        return False
    h = health_of(key)
    return 0 <= h < CFG['health_min_ok']


# ---------------------------------------------------------------- 选边(移植 Update-Relay)
def update_relay(clash_kbs, sak_kbs, clash_probe=-1.0, sak_probe=-1.0):
    cur = G['relay_backend']
    if not cur:
        return False
    sides = G['sides']
    cur_k = clash_kbs if cur == 'clash' else sak_kbs
    oth_k = sak_kbs if cur == 'clash' else clash_kbs
    cur_probe = clash_probe if cur == 'clash' else sak_probe
    oth_probe = sak_probe if cur == 'clash' else clash_probe
    oth_key = 'sakura' if cur == 'clash' else 'clash'
    prefer = CFG['prefer_side']
    prefer_k = clash_kbs if prefer == 'clash' else sak_kbs
    prefer_probe = clash_probe if prefer == 'clash' else sak_probe
    margin = CFG['relay_margin']
    stick = CFG['stickiness']
    ret_ratio = CFG['return_ratio']
    min_k = CFG['min_kbs']

    h_cur = health_of(cur)
    h_oth = health_of(oth_key)
    h_fresh = health_fresh()
    cur_sick = h_fresh and h_cur >= 0 and h_cur < CFG['health_min_ok']
    oth_sick = h_fresh and h_oth >= 0 and h_oth < CFG['health_min_ok']
    oth_well = h_fresh and h_oth >= CFG['health_min_ok']
    prefer_sick = side_sick(prefer) if prefer else False

    cur_ok = cur_k >= min_k
    oth_ok = oth_k >= min_k
    prefer_ok = prefer_k >= min_k
    cur_usable = cur_ok or (cur_probe >= 0 and cur_k < 0)
    oth_usable = oth_ok or (oth_probe >= 0 and oth_k < 0)
    prefer_usable = prefer_ok or (prefer_probe >= 0 and prefer_k < 0)
    if cur_sick:
        cur_usable = False
    if oth_sick:
        oth_usable = False
    if prefer_sick:
        prefer_usable = False
    G['cur_fail'] = 0 if cur_usable else G['cur_fail'] + 1

    switch_to = None
    reason = ''
    cur_domestic = is_domestic(cur)
    oth_domestic = is_domestic(oth_key)
    geo_block = CFG['geo_avoid'] and oth_domestic and not cur_domestic

    if cur_sick and oth_well:
        switch_to = oth_key
        reason = '当前侧真实连通性差(%d/%d 站点可用)' % (h_cur, CFG['health_total'])
    elif oth_usable and G['cur_fail'] >= CFG['fail_cycles']:
        switch_to = oth_key
        reason = '当前侧连续%d次不可用' % G['cur_fail']
    elif geo_block and cur_usable:
        G['cand'] = None
        G['cand_cycles'] = 0
        if not G['geo_block_logged']:
            G['geo_block_logged'] = True
            write_log('国别守护: 拒绝切到 %s (出口 %s 被判定为国内), 保持 %s'
                      % (oth_key, G['geo_state'].get(oth_key, {}).get('ip', '?'), cur), 'WARN')
    elif cur == prefer:
        if oth_ok and cur_ok and not oth_sick and oth_k >= (cur_k * margin * stick):
            if G['cand'] == oth_key:
                G['cand_cycles'] += 1
            else:
                G['cand'], G['cand_cycles'] = oth_key, 1
            if G['cand_cycles'] >= CFG['relay_confirm_cycles']:
                switch_to = oth_key
                reason = '另一侧明显更快(需超过%.2f倍)' % (margin * stick)
        else:
            G['cand'], G['cand_cycles'] = None, 0
    else:
        if CFG['geo_avoid'] and cur_domestic and not oth_domestic and prefer_usable:
            switch_to = prefer
            reason = '当前侧出口判定为国内, 切回境外出口'
        elif prefer and prefer_usable and not cur_usable:
            switch_to = prefer
            reason = '当前侧不可用, 回切偏好侧'
        elif prefer and prefer_ok and cur_ok and not prefer_sick and prefer_k >= (cur_k * ret_ratio):
            if G['cand'] == prefer:
                G['cand_cycles'] += 1
            else:
                G['cand'], G['cand_cycles'] = prefer, 1
            if G['cand_cycles'] >= CFG['relay_confirm_cycles']:
                switch_to = prefer
                reason = '偏好侧已恢复且速度接近, 切回'
        else:
            G['cand'], G['cand_cycles'] = None, 0

    if switch_to:
        new_port = sides[switch_to].proxy_port
        G['relay'].set_backend(new_port)
        G['socks'].set_backend(new_port)
        write_log('中转切换: %s -> %s (%s; Clash=%sKB/s, Sakura=%sKB/s)'
                  % (cur, switch_to, reason, fmt_kbs(clash_kbs), fmt_kbs(sak_kbs)), 'EVT')
        if is_domestic(switch_to):
            write_log('注意: 已切到 %s, 其出口 IP 被判定为国内(部分站点会提示国内站点)' % switch_to, 'WARN')
        G['relay_backend'] = switch_to
        G['cur_fail'] = 0
        G['cand'], G['cand_cycles'] = None, 0
        sides[switch_to].slow = 0
        return True
    return False


# ---------------------------------------------------------------- 节点切换
def get_leaf_nodes(proxies):
    exclude = {'Selector', 'URLTest', 'Fallback', 'LoadBalance', 'Direct', 'Reject', 'Pass',
               'Compatible', 'Block', 'DNS', 'Log', 'Drop', 'Relay', 'RejectDrop', 'DNSPod', 'Tor'}
    out = []
    for name, meta in (proxies.get('proxies') or {}).items():
        if not isinstance(meta, dict):
            continue
        if meta.get('type') in exclude or name in ('GLOBAL', 'DIRECT', 'REJECT'):
            continue
        out.append(name)
    return out


def resolve_main_group(side, proxies):
    mode = ''
    cfg = api_json(side, '/configs')
    if cfg:
        mode = str(cfg.get('mode') or '')
    px = (proxies.get('proxies') or {})
    g = px.get('GLOBAL')
    g_type = str(g.get('type') or '') if isinstance(g, dict) else ''
    g_now = str(g.get('now') or '') if isinstance(g, dict) else ''
    sels = [n for n, m in px.items() if isinstance(m, dict) and m.get('type') == 'Selector' and n != 'GLOBAL']
    if mode == 'global':
        if g and g_type == 'Selector':
            return 'GLOBAL'
        if g_now and g_now in sels:
            return g_now
        return sels[0] if sels else ('GLOBAL' if g else None)
    if not sels:
        return 'GLOBAL' if g else None
    rules = api_json(side, '/rules')
    if rules:
        cnt = {}
        for rule in (rules.get('rules') or []):
            target = str((rule or {}).get('proxy') or '')
            if target and target in sels:
                cnt[target] = cnt.get(target, 0) + 1
        if cnt:
            return sorted(cnt.items(), key=lambda kv: kv[1], reverse=True)[0][0]
    return sels[0]


def delay_batch(side, names):
    """并发测节点延迟: {name: ms}; 失败 -1."""
    url = CFG['delay_url']
    timeout = CFG['delay_timeout']

    def one(name):
        path = '/proxies/%s/delay?timeout=%d&url=%s' % (
            urllib.parse.quote(name, safe=''), timeout, urllib.parse.quote(url, safe=''))
        data = api_json(side, path)
        try:
            return name, int(data['delay'])
        except (TypeError, KeyError, ValueError):
            return name, -1

    res = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=CFG['delay_workers']) as ex:
        for name, delay in ex.map(one, names):
            res[name] = delay
    return res


def try_node_switch(key):
    side = G['sides'][key]
    now = time.time()
    if not side.api_ok:
        return
    if now - side.last_switch < CFG['node_min_interval']:
        return
    proxies = api_json(side, '/proxies')
    if proxies is None:
        side.switch_api_fails += 1
        write_log('%s 获取节点列表失败' % side.name, 'WARN')
        if (side.switch_api_fails >= 3 and side.ctl_restarts < CFG['max_side_restarts']
                and now - side.last_launch >= CFG['side_restart_cooldown']):
            side.ctl_restarts += 1
            write_log('%s 控制 API 连续失败，重启该侧(第 %d 次)' % (side.name, side.ctl_restarts), 'WARN')
            stop_side(side)
            start_side(side)
        return
    side.switch_api_fails = 0

    if not side.main_group:
        side.main_group = resolve_main_group(side, proxies)
    group = side.main_group
    if not group:
        write_log('%s 找不到可切换的节点组' % side.name, 'WARN')
        return
    gp = (proxies.get('proxies') or {}).get(group)
    if not isinstance(gp, dict):
        side.main_group = None
        return
    current = str(gp.get('now') or '')

    leaves = get_leaf_nodes(proxies)
    g_all = gp.get('all') if isinstance(gp.get('all'), list) else []
    pool = [n for n in leaves if n in g_all] if g_all else leaves
    for name in list(side.blacklist):
        if side.blacklist[name] < now:
            del side.blacklist[name]
    cands = [n for n in pool if n not in side.blacklist]
    if not cands:
        side.blacklist.clear()
        cands = pool
    if not cands:
        cands = leaves
    if not cands:
        return

    write_log('%s 正在测速 %d 个候选节点 ...' % (side.name, len(cands)), 'INFO')
    delays = delay_batch(side, cands)
    ok = sorted([(n, d) for n, d in delays.items() if d >= 0], key=lambda kv: kv[1])
    if not ok:
        side.node_fail_streak += 1
        write_log('%s 所有候选节点测速失败(连续 %d 次)' % (side.name, side.node_fail_streak), 'ERROR')
        return
    side.node_fail_streak = 0
    best_name, best_delay = ok[0]
    target = best_name
    if target == current:
        if side.slow >= 2 * CFG['node_fail_cycles'] and len(ok) > 1:
            side.blacklist[current] = now + CFG['node_cooldown']
            others = [n for n, _ in ok if n != current]
            if not others:
                side.slow = 0
                return
            target = others[0]
        else:
            side.slow = 0
            write_log('%s 当前节点「%s」已是测速最优，继续观察' % (side.name, current), 'INFO')
            return
    body = json.dumps({'name': target}, ensure_ascii=False)
    code, text = api_call(side, 'PUT', '/proxies/%s' % urllib.parse.quote(group, safe=''), body)
    if code in (200, 204):
        old_delay = delays.get(current)
        old_txt = '%dms' % old_delay if old_delay is not None and old_delay >= 0 else '未知'
        side.last_switch = now
        if current:
            side.blacklist[current] = now + CFG['node_cooldown']
        side.slow = 0
        write_log('节点切换 [%s] 组「%s」: %s -> %s (新延迟 %dms, 旧 %s)'
                  % (side.name, group, current, target, best_delay, old_txt), 'EVT')
    else:
        write_log('%s 切换节点失败: HTTP %s %s' % (side.name, code, text[:200]), 'ERROR')


def get_active_node_info(key):
    side = G['sides'][key]
    if not side.api_ok:
        return 'API不可用'
    proxies = api_json(side, '/proxies')
    if proxies is None:
        return 'API无响应'
    if not side.main_group:
        side.main_group = resolve_main_group(side, proxies)
    group = side.main_group
    if not group:
        return '?'
    gp = (proxies.get('proxies') or {}).get(group)
    if isinstance(gp, dict) and gp.get('now'):
        return '[%s] %s' % (group, gp['now'])
    return group


# ---------------------------------------------------------------- 出口国别
def is_domestic(key):
    if not CFG['geo_enabled']:
        return False
    return bool((G['geo_state'].get(key) or {}).get('domestic'))


def exit_geo_text(key):
    st = G['geo_state'].get(key)
    if not st or not st.get('ip'):
        return '出口 未知'
    return '出口 %s %s%s' % (st['ip'], st['cc'], '(国内)' if st.get('domestic') else '')


def update_exit_geo():
    if not CFG['geo_enabled']:
        return
    now = time.time()
    node_changed = False
    for key in ('clash', 'sakura'):
        info = get_active_node_info(key)
        if info:
            prev = G['geo_node_seen'].get(key)
            if prev and prev != info:
                node_changed = True
            G['geo_node_seen'][key] = info
    if now - G['last_geo'] < CFG['geo_every'] and not node_changed:
        return
    G['last_geo'] = now
    for key in ('clash', 'sakura'):
        side = G['sides'][key]
        if not side.proxy_port:
            continue
        text = fetch_text(side.proxy_port, CFG['geo_api'], 8000, 4096)
        if not text:
            continue
        try:
            data = json.loads(text)
        except ValueError:
            continue
        ip = str(data.get('query') or data.get('ip') or '')
        cc = str(data.get('countryCode') or data.get('country') or '')
        if len(cc) > 2:
            cc = ''
        cc = cc.upper()
        country = str(data.get('countryName') or data.get('country') or '')
        if not ip or not cc:
            continue
        rec = {'ip': ip, 'cc': cc, 'country': country,
               'domestic': cc in CFG['geo_domestic_cc']}
        name = str(G['geo_node_seen'].get(key) or '')
        for bad in CFG['geo_bad_nodes']:
            if bad and name and bad in name:
                rec['domestic'] = True
                break
        old = G['geo_state'].get(key) or {}
        changed = (old.get('ip') != ip or old.get('cc') != cc
                   or bool(old.get('domestic')) != rec['domestic'])
        G['geo_state'][key] = rec
        if changed:
            tag = ' [判定为国内出口, 国内站点/国内 IP 库会认成中国]' if rec['domestic'] else ''
            write_log('出口 %s: %s / %s %s%s' % (key, ip, cc, country, tag), 'EVT')


# ---------------------------------------------------------------- 健康 / 重启
def update_health(key):
    side = G['sides'][key]
    now = time.time()
    pid = side_proc(side)
    if not pid:
        side.dead_cycles += 1
        if now < side.next_launch:
            return                # 启动失败退避中，别每轮都去重试/刷日志
        since = now - side.last_launch
        if since >= 5:
            if since < 25:
                side.rapid_crashes += 1
            else:
                side.rapid_crashes = 0
            if side.rapid_crashes <= 5:
                write_log('%s 进程已消失，立即重启(第 %d 次)' % (side.name, side.dead_cycles), 'WARN')
                start_side(side)
            elif side.rapid_crashes == 6:
                write_log('%s 短时间内连续崩溃，暂停自动重启直到下次启动' % side.name, 'ERROR')
        return
    side.rapid_crashes = 0
    if tcp_open(side.proxy_port):
        side.dead_cycles = 0
    else:
        side.dead_cycles += 1
        if (side.dead_cycles >= 3 and side.ctl_restarts < CFG['max_side_restarts']
                and now - side.last_launch >= CFG['side_restart_cooldown']):
            write_log('%s 代理端口 %d 无响应，重启该侧' % (side.name, side.proxy_port), 'WARN')
            stop_side(side)
            start_side(side)
            return
    if not side.api_ok and side.proxy_port:
        side.api_fails += 1
        # 认证失败时限流重试(60s), 避免每轮刷日志
        if side.api_fails >= 3 and now - side.last_auth_try >= 60:
            side.last_auth_try = now
            if side.key == 'clash':
                update_clash_auth(side)
            else:
                side.api_ok = bool(side.api_port) and api_ping(side)
            if not side.api_ok:
                write_log('%s 控制 API 不可用，节点切换暂不可用' % side.name, 'WARN')
    else:
        side.api_fails = 0


# ---------------------------------------------------------------- 自适应阈值
def adaptive_min_k(side):
    if len(side.thr_history) < 3:
        return CFG['min_kbs']
    ordered = sorted(side.thr_history)
    med = ordered[len(ordered) // 2]
    return max(med * 0.3, CFG['min_kbs'])


def add_thr_history(side, value):
    if value < 0:
        return
    side.thr_history.append(value)
    if len(side.thr_history) > 10:
        side.thr_history = side.thr_history[-10:]


# ---------------------------------------------------------------- 流量记账
def traffic_session():
    if not G['relay']:
        return {'cUp': 0, 'cDown': 0, 'sUp': 0, 'sDown': 0}
    return G['relay'].stats()


def read_traffic_store(path):
    store = load_json(path, {}) or {}
    today = time.strftime('%Y-%m-%d')
    day = store.get('day') or {}
    total = store.get('total') or {}
    if day.get('date') != today:
        day = {'date': today, 'clash_up': 0, 'clash_down': 0, 'sakura_up': 0, 'sakura_down': 0}
    return {'since': store.get('since') or today,
            'day': day,
            'total': {'clash_up': int(total.get('clash_up') or 0),
                      'clash_down': int(total.get('clash_down') or 0),
                      'sakura_up': int(total.get('sakura_up') or 0),
                      'sakura_down': int(total.get('sakura_down') or 0)},
            'last': {'cUp': 0, 'cDown': 0, 'sUp': 0, 'sDown': 0}}


def save_traffic_store(path, store):
    cur = traffic_session()
    today = time.strftime('%Y-%m-%d')
    if store['day'].get('date') != today:
        store['day'] = {'date': today, 'clash_up': 0, 'clash_down': 0,
                        'sakura_up': 0, 'sakura_down': 0}
        store['last'] = {'cUp': 0, 'cDown': 0, 'sUp': 0, 'sDown': 0}
    mapping = {'cUp': 'clash_up', 'cDown': 'clash_down', 'sUp': 'sakura_up', 'sDown': 'sakura_down'}
    for k, dk in mapping.items():
        delta = int(cur[k]) - int(store['last'].get(k, 0))
        if delta < 0:
            delta = 0
        if delta > 0:
            store['day'][dk] = int(store['day'].get(dk, 0)) + delta
            store['total'][dk] = int(store['total'].get(dk, 0)) + delta
    store['last'] = dict(cur)
    obj = {'updated': time.strftime('%Y-%m-%d %H:%M:%S'),
           'since': store['since'],
           'note': 'local traffic through the watchdog relay (bytes). NOT account quota.',
           'day': store['day'],
           'total': store['total']}
    try:
        atomic_write(path, json.dumps(obj, ensure_ascii=False, indent=2))
    except OSError:
        pass


def traffic_brief(store):
    day = store['day']
    c = int(day.get('clash_up', 0)) + int(day.get('clash_down', 0))
    s = int(day.get('sakura_up', 0)) + int(day.get('sakura_down', 0))
    return '今日 C %s / S %s' % (fmt_bytes(c), fmt_bytes(s))


# ---------------------------------------------------------------- 所有权标记 / 状态
def write_marker(marker_path, backup):
    obj = {'pid': os.getpid(), 'time': time.strftime('%Y-%m-%d %H:%M:%S'),
           'relay': CFG['relay_port'], 'backup': backup}
    atomic_write(marker_path, json.dumps(obj, ensure_ascii=False))


def read_marker(marker_path):
    return load_json(marker_path)


def remove_state_files(paths):
    for p in paths:
        try:
            if os.path.exists(p):
                os.remove(p)
        except OSError:
            pass


# ---------------------------------------------------------------- 端口预检
def clear_stale_relay_port(port, root, pids_file):
    if not tcp_open(port):
        return True
    write_log('中转口 %d 已被占用，检查是否上次残留...' % port, 'WARN')
    killed = 0
    rc, out, _ = run_cmd(['lsof', '-nP', '-iTCP:%d' % port, '-sTCP:LISTEN', '-t'])
    for tok in out.split():
        try:
            pid = int(tok)
        except ValueError:
            continue
        alive, cmd, _ = proc_info(pid)
        if alive and root in cmd:
            write_log('清理上次残留进程 (PID %d)' % pid, 'WARN')
            kill_pid(pid, 3.0)
            killed += 1
    if os.path.exists(pids_file):
        try:
            with open(pids_file, 'r', encoding='utf-8') as f:
                for line in f:
                    parts = line.strip().split('\t')
                    if len(parts) >= 2 and parts[0].isdigit():
                        pid = int(parts[0])
                        if proc_info(pid)[0]:
                            alive, cmd, _ = proc_info(pid)
                            if root in cmd or 'watchdog.py' in cmd:
                                kill_pid(pid, 3.0)
                                killed += 1
        except OSError:
            pass
    for _ in range(24):
        if not tcp_open(port):
            break
        time.sleep(0.25)
    if not tcp_open(port):
        if killed:
            write_log('中转口 %d 已释放(清理 %d 个残留进程)' % (port, killed), 'EVT')
        return True
    write_log('中转口 %d 仍被占用，无法启动' % port, 'ERROR')
    return False


# ---------------------------------------------------------------- 主循环辅助
def config_reload_if_changed(path):
    global CFG
    try:
        mtime = os.path.getmtime(path)
    except OSError:
        return
    if mtime == CFG.get('_mtime'):
        return
    if CFG.get('_mtime') is None:
        CFG['_mtime'] = mtime
        return
    try:
        with open(path, 'r', encoding='utf-8') as f:
            raw = json.load(f)
    except (OSError, ValueError) as e:
        write_log('配置热加载失败(继续用旧配置): %s' % e, 'WARN')
        return
    old = CFG
    new = build_cfg(raw, CFG['root'])
    for k in ('run_seconds', 'start_time', 'no_sysproxy', 'takeover'):
        new[k] = old.get(k)
    new['_mtime'] = mtime
    CFG = new
    write_log('配置已热加载(端口/客户端路径类改动需重启生效)', 'EVT')


def refresh_main_groups():
    for key in ('clash', 'sakura'):
        side = G['sides'][key]
        if not side.api_ok:
            continue
        proxies = api_json(side, '/proxies')
        if proxies is None:
            continue
        old = side.main_group
        new = resolve_main_group(side, proxies)
        side.main_group = new
        if new != old:
            write_log('[%s] 主节点组重新解析: %s -> %s'
                      % (side.name, old or '(空)', new or '(空)'), 'EVT')


def rotate_logs(log_dir, log_file):
    try:
        if log_file and os.path.getsize(log_file) > 5 * 1024 * 1024:
            os.replace(log_file, log_file + '.1')
    except OSError:
        pass
    try:
        cutoff = time.time() - 7 * 86400
        for name in os.listdir(log_dir):
            p = os.path.join(log_dir, name)
            if (name.startswith('watchdog_') or name.startswith('core_')) and name.endswith('.log'):
                if os.path.getmtime(p) < cutoff:
                    os.remove(p)
    except OSError:
        pass


def wait_slice(ms):
    """等待期间响应: STOP 文件 / RunSeconds / Q 键 / 信号."""
    remain = max(0, ms) / 1000.0
    while remain > 0:
        if G['stop']:
            return
        step = min(0.25, remain)
        time.sleep(step)
        remain -= step
        if G['stop']:
            return
        if os.path.exists(CFG['stop_file']):
            write_log('检测到 STOP 标志文件，准备退出...', 'STOP')
            G['stop'] = True
            return
        if CFG['run_seconds'] > 0 and time.time() - CFG['start_time'] >= CFG['run_seconds']:
            G['stop'] = True
            return
        if QKEY['fd'] is not None:
            try:
                r, _, _ = select.select([sys.stdin], [], [], 0)
                if r:
                    ch = sys.stdin.read(1)
                    if ch and ch.lower() == 'q':
                        write_log('收到 Q 键，准备退出...', 'STOP')
                        G['stop'] = True
                        return
            except (OSError, ValueError):
                QKEY['fd'] = None


def setup_q_key():
    if termios is None or not sys.stdin.isatty():
        return
    try:
        fd = sys.stdin.fileno()
        old = termios.tcgetattr(fd)
        new = termios.tcgetattr(fd)
        new[3] &= ~(termios.ICANON | termios.ECHO)
        termios.tcsetattr(fd, termios.TCSADRAIN, new)
        QKEY['fd'], QKEY['old'] = fd, old
    except (OSError, ValueError):
        QKEY['fd'] = None


def restore_q_key():
    if QKEY['fd'] is not None and QKEY['old'] is not None and termios is not None:
        try:
            termios.tcsetattr(QKEY['fd'], termios.TCSADRAIN, QKEY['old'])
        except (OSError, ValueError):
            pass


# ---------------------------------------------------------------- 守护进程(proxy-guard)
def guardian_alive(guard_pid_file):
    try:
        with open(guard_pid_file, 'r', encoding='utf-8') as f:
            pid = int(f.read().strip())
    except (OSError, ValueError):
        return False
    alive, cmd, _ = proc_info(pid)
    return alive and 'watchdog.py' in cmd


def start_guardian():
    guard_pid_file = CFG['guard_pid_file']
    stop_guardian()
    env = dict(os.environ, PYTHONUNBUFFERED='1')
    try:
        p = subprocess.Popen(
            [sys.executable, SCRIPT, '--guard', '--parent-pid', str(os.getpid()), '--root', ROOT],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            start_new_session=True, cwd=ROOT, env=env)
    except OSError as e:
        write_log('异常退出守护启动失败: %s(被强杀后需手动运行 恢复网络.command)' % e, 'WARN')
        return False
    try:
        atomic_write(guard_pid_file, str(p.pid))
    except OSError:
        pass
    write_log('异常退出守护已就绪 (guard.pid=%d)：即使本进程被强杀，也会自动还原系统代理' % p.pid, 'EVT')
    G['guardian_pid'] = p.pid
    return True


def stop_guardian():
    path = CFG['guard_pid_file']
    try:
        with open(path, 'r', encoding='utf-8') as f:
            pid = int(f.read().strip())
    except (OSError, ValueError):
        return
    alive, cmd, _ = proc_info(pid)
    if alive and 'watchdog.py' in cmd and '--guard' in cmd:
        kill_pid(pid, 2.0)
    try:
        os.remove(path)
    except OSError:
        pass


def run_guard(parent_pid, root, log_dir):
    """守护模式: 每 1s 看父进程; 父进程消失且标记仍在 -> 还原系统代理."""
    marker = os.path.join(root, 'state', 'proxy.owned')
    backup = os.path.join(root, 'state', 'sysproxy.backup.json')
    lock_path = os.path.join(root, 'state', 'watchdog.lock')

    def glog(msg):
        line = '[%s] %s' % (_ts(), msg)
        try:
            with open(os.path.join(log_dir, 'guard_%s.log' % time.strftime('%Y%m%d')), 'a',
                      encoding='utf-8') as f:
                f.write(line + '\n')
        except OSError:
            pass

    glog('守护启动: 盯住 watchdog PID=%d' % parent_pid)
    if fcntl is None:
        glog('缺少 fcntl，守护只做标记检查')
    while True:
        time.sleep(1.0)
        if not os.path.exists(marker):
            glog('看门狗已正常退出(所有权标记已清除)，守护结束')
            return 0
        alive, _, _ = proc_info(parent_pid)
        if alive:
            continue
        glog('看门狗 PID=%d 异常消失，检查网络是否需要修复...' % parent_pid)
        time.sleep(1.5)
        if not os.path.exists(marker):
            glog('标记已清除(正常退出)，守护结束')
            return 0
        # 若有新实例已接管, 不要动它的代理设置
        if fcntl is None:
            return 0
        try:
            fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o600)
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                fcntl.flock(fd, fcntl.LOCK_UN)
            except OSError:
                glog('检测到新的看门狗实例已在运行, 跳过修复')
                os.close(fd)
                return 0
            os.close(fd)
        except OSError:
            pass
        data = read_marker(marker) or {}
        glog('开始修复: 还原系统代理')
        try:
            proxy_restore(data.get('backup') or load_json(backup, {}))
            glog('修复完成: %s' % proxy_repair_dead())
        except Exception as e:  # noqa: BLE001
            glog('修复失败: %s' % e)
        try:
            os.remove(marker)
        except OSError:
            pass
        return 0


# ---------------------------------------------------------------- 配置
def build_cfg(raw, root):
    raw = raw or {}
    speed = raw.get('speed') or {}
    switch = raw.get('switch') or {}
    prefer = raw.get('prefer') or {}
    health = raw.get('health') or {}
    geo = raw.get('geo') or {}
    sysproxy = raw.get('sysproxy') or {}
    health_urls = [str(u) for u in (health.get('urls') or ['http://www.gstatic.com/generate_204'])]
    health_ratio = float(health.get('min_ok_ratio') or 0.6)
    health_total = max(1, len(health_urls))
    health_min_ok = max(1, int(-(-health_total * health_ratio // 1)))
    state = os.path.join(root, 'state')
    logs = os.path.join(root, 'logs')
    os.makedirs(state, exist_ok=True)
    os.makedirs(logs, exist_ok=True)
    cfg = {
        'root': root,
        'interval': int(raw.get('interval_seconds') or 10),
        'relay_port': int(raw.get('relay_port') or 17890),
        'socks_port': int(raw.get('socks_port') or 17891),
        'probe_url': str(speed.get('probe_url') or 'http://www.gstatic.com/generate_204'),
        'probe_timeout': int(speed.get('probe_timeout_ms') or 4000),
        'test_urls': [str(u) for u in (speed.get('urls') or [])],
        'max_bytes': int(speed.get('max_bytes') or 200000),
        'speed_timeout': int(speed.get('timeout_ms') or 7000),
        'min_kbs': float(speed.get('min_kbs') or 20),
        'thr_every': int(speed.get('throughput_every_seconds') or 120),
        'thr_min_gap': int(speed.get('throughput_min_gap_seconds') or 60),
        'fail_cycles': int(switch.get('fail_cycles_to_switch_relay') or 2),
        'relay_margin': float(switch.get('relay_margin') or 1.5),
        'relay_confirm_cycles': int(switch.get('relay_confirm_cycles') or 2),
        'node_fail_cycles': int(switch.get('node_fail_cycles') or 3),
        'node_cooldown': int(switch.get('node_cooldown_seconds') or 300),
        'node_min_interval': int(switch.get('node_min_interval_seconds') or 30),
        'delay_timeout': int(switch.get('delay_timeout_ms') or 2500),
        'delay_workers': int(switch.get('delay_workers') or 16),
        'delay_url': str(switch.get('delay_url') or 'http://www.gstatic.com/generate_204'),
        'side_restart_cooldown': int(switch.get('side_restart_cooldown_seconds') or 60),
        'max_side_restarts': int(switch.get('max_side_restarts') or 3),
        'prefer_side': str(prefer.get('side') or ''),
        'stickiness': float(prefer.get('stickiness') or 1.25),
        'return_ratio': float(prefer.get('return_ratio') or 0.8),
        'health_enabled': bool(health.get('enabled', True)),
        'health_every': int(health.get('every_seconds') or 30),
        'health_min_gap': int(health.get('min_gap_seconds') or 12),
        'health_timeout': int(health.get('timeout_ms') or 3500),
        'health_urls': health_urls,
        'health_total': health_total,
        'health_min_ok': health_min_ok,
        'geo_enabled': bool(geo.get('enabled', False)),
        'geo_every': int(geo.get('check_every_seconds') or 600),
        'geo_api': str(geo.get('api') or 'http://ip-api.com/json/?lang=zh-CN'),
        'geo_domestic_cc': [str(c).upper() for c in (geo.get('domestic_countries') or ['CN'])],
        'geo_avoid': bool(geo.get('avoid_domestic_exit', False)),
        'geo_bad_nodes': [str(n) for n in (geo.get('domestic_nodes') or [])],
        'geo_show': bool(geo.get('show_in_status', True)),
        'sysproxy_services': sysproxy.get('services') or 'auto',
        'sysproxy_bypass': [str(d) for d in (sysproxy.get('bypass') or '').split(',') if d.strip()],
        'state_dir': state,
        'log_dir': logs,
        'log_file': os.path.join(logs, 'watchdog_%s.log' % time.strftime('%Y%m%d')),
        'stop_file': os.path.join(state, 'STOP'),
        'marker_file': os.path.join(state, 'proxy.owned'),
        'backup_file': os.path.join(state, 'sysproxy.backup.json'),
        'pid_file': os.path.join(state, 'pids.tsv'),
        'guard_pid_file': os.path.join(state, 'guard.pid'),
        'lock_file': os.path.join(state, 'watchdog.lock'),
        'traffic_file': os.path.join(state, 'traffic.json'),
        'run_seconds': 0,
        'start_time': time.time(),
        'no_sysproxy': False,
        '_mtime': os.path.getmtime(os.path.join(root, 'config.json')) if os.path.exists(
            os.path.join(root, 'config.json')) else None,
    }
    cfg['sides_cfg'] = {'clash': raw.get('clash') or {}, 'sakura': raw.get('sakura') or {}}
    return cfg


# ---------------------------------------------------------------- 主流程
def run_watchdog(args):
    global CFG, LOG_FILE
    raw = load_json(os.path.join(ROOT, 'config.json'), {})
    if not raw:
        print('找不到 %s/config.json' % ROOT, file=sys.stderr)
        return 1
    local = load_json(os.path.join(ROOT, 'config.local.json'), {})
    if local:
        raw = deep_merge(raw, local)
    CFG = build_cfg(raw, ROOT)
    CFG['run_seconds'] = args.run_seconds
    CFG['no_sysproxy'] = args.no_sysproxy
    CFG['takeover'] = not args.no_sysproxy
    LOG_FILE = CFG['log_file']

    # 单实例: flock 随进程死亡自动释放, 天然实现 AbandonedMutex 语义
    lock_fd = os.open(CFG['lock_file'], os.O_RDWR | os.O_CREAT, 0o600)
    if fcntl is not None:
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            write_log('检测到另一个看门狗实例正在运行，本实例退出。', 'WARN')
            return 0

    write_log('================ 代理看门狗 %s (macOS) 启动 ================' % VERSION, 'START')
    rotate_logs(CFG['log_dir'], CFG['log_file'])
    for key, obj in CFG['sides_cfg'].items():
        for f in ('app_bundle', 'app_exe', 'core_exe', 'api_unix', 'config_dir', 'verge_yaml',
                  'clash_yaml'):
            if f in obj:
                obj[f] = expand_path(obj[f])
    G['sides'] = {'clash': Side('clash', CFG['sides_cfg']['clash']),
                  'sakura': Side('sakura', CFG['sides_cfg']['sakura'])}
    G['relay'] = Relay(CFG['relay_port'],
                       G['sides'][CFG['prefer_side'] or 'clash'].proxy_port,
                       {k: G['sides'][k].proxy_port for k in ('clash', 'sakura')})
    G['socks'] = SocksRelay(CFG['socks_port'],
                            G['sides'][CFG['prefer_side'] or 'clash'].proxy_port,
                            {k: G['sides'][k].proxy_port for k in ('clash', 'sakura')},
                            sink=G['relay'])

    signal.signal(signal.SIGINT, lambda *_: G.__setitem__('stop', True))
    signal.signal(signal.SIGTERM, lambda *_: G.__setitem__('stop', True))
    try:
        signal.signal(signal.SIGHUP, lambda *_: G.__setitem__('stop', True))
    except (AttributeError, ValueError):
        pass
    atexit.register(restore_q_key)
    setup_q_key()

    traffic = read_traffic_store(CFG['traffic_file'])
    exit_code = 0
    try:
        if os.path.exists(CFG['stop_file']):
            os.remove(CFG['stop_file'])

        # 1) 自愈: 上次是否异常退出?
        marker = read_marker(CFG['marker_file'])
        if marker:
            write_log('检测到上次异常退出标记 (PID=%s, 时间=%s)，先修复网络...'
                      % (marker.get('pid'), marker.get('time')), 'WARN')
            backup = marker.get('backup') or {}
            if backup:
                atomic_write(CFG['backup_file'], json.dumps(backup, ensure_ascii=False))
            if HAVE_NETWORKSETUP:
                write_log('自愈结果: %s' % proxy_restore(backup), 'WARN')
            remove_state_files([CFG['marker_file'], CFG['backup_file'], CFG['pid_file']])

        # 1.8) 启动兜底: 系统代理指向死端口先关掉
        if HAVE_NETWORKSETUP and CFG['takeover']:
            write_log('启动网络兜底: %s' % proxy_repair_dead(), 'INFO')

        # 2) 备份系统代理
        if CFG['takeover'] and HAVE_NETWORKSETUP and not os.path.exists(CFG['backup_file']):
            backup = read_all(target_services())
            atomic_write(CFG['backup_file'], json.dumps(backup, ensure_ascii=False))
            write_log('已备份当前系统代理(%d 个网络服务)' % len(backup), 'INFO')

        # 4) 中转口预检
        if not clear_stale_relay_port(CFG['relay_port'], ROOT, CFG['pid_file']):
            raise RuntimeError('中转口 %d 已被其他程序占用，请修改 config.json 的 relay_port'
                               % CFG['relay_port'])

        # 5) 启动/采用两侧
        ok_clash = ensure_side(G['sides']['clash'])
        ok_sakura = ensure_side(G['sides']['sakura'])
        if not ok_clash and not ok_sakura:
            raise RuntimeError('两个代理都未能就绪（本次未接管系统代理）')
        if not ok_clash:
            write_log('Clash Verge 不可用，本轮只用 SakuraCat', 'WARN')
        if not ok_sakura:
            write_log('SakuraCat 不可用，本轮只用 Clash Verge', 'WARN')

        # 6) 首轮吞吐
        thr = measure_throughput()
        if max(thr['clash'], thr['sakura']) < CFG['min_kbs'] and len(CFG['test_urls']) > 1:
            G['test_url_idx'] = (G['test_url_idx'] + 1) % len(CFG['test_urls'])
            write_log('吞吐测量失败，换测速源: %s' % test_url(), 'WARN')
            thr = measure_throughput()
        G['thr_clash'], G['thr_sakura'] = thr['clash'], thr['sakura']
        if max(thr['clash'], thr['sakura']) < CFG['min_kbs']:
            raise RuntimeError('两个代理首轮测速均不达标(Clash=%sKB/s, Sakura=%sKB/s)，退出且不接管系统代理'
                               % (fmt_kbs(thr['clash']), fmt_kbs(thr['sakura'])))
        prefer = CFG['prefer_side']
        if prefer:
            pk = thr[prefer]
            ok = thr['sakura' if prefer == 'clash' else 'clash']
            if pk >= CFG['min_kbs'] and (ok < CFG['min_kbs']
                                         or ok < pk * CFG['relay_margin'] * CFG['stickiness']):
                G['relay_backend'] = prefer
            elif ok >= CFG['min_kbs']:
                G['relay_backend'] = 'sakura' if prefer == 'clash' else 'clash'
            else:
                G['relay_backend'] = prefer
        else:
            G['relay_backend'] = 'clash' if thr['clash'] >= thr['sakura'] else 'sakura'
        write_log('首轮吞吐: Clash=%sKB/s, Sakura=%sKB/s -> 走 %s'
                  % (fmt_kbs(thr['clash']), fmt_kbs(thr['sakura']), G['relay_backend']), 'EVT')

        # 6.5) 首轮真实连通性否决
        if CFG['health_enabled']:
            hc = measure_health_side('clash')
            hs = measure_health_side('sakura')
            set_health('clash', hc)
            set_health('sakura', hs)
            write_log('真实连通性: Clash=%d/%d, Sakura=%d/%d 站点可用'
                      % (hc, CFG['health_total'], hs, CFG['health_total']), 'EVT')
            chosen = G['relay_backend']
            other = 'sakura' if chosen == 'clash' else 'clash'
            hmap = {'clash': hc, 'sakura': hs}
            if 0 <= hmap[chosen] < CFG['health_min_ok'] and hmap[other] >= CFG['health_min_ok']:
                write_log('首轮连通性否决: %s 只有 %d/%d 站点可用, 改用 %s'
                          % (chosen, hmap[chosen], CFG['health_total'], other), 'EVT')
                G['relay_backend'] = other

        # 7) 启动中转 + 自检
        backend_port = G['sides'][G['relay_backend']].proxy_port
        G['relay'].set_backend(backend_port)
        G['relay'].start()
        rt = -1.0
        for attempt in range(3):
            for _ in range(2):
                rt = probe(CFG['relay_port'], CFG['probe_url'], CFG['probe_timeout'])
                if rt >= 0:
                    break
                time.sleep(0.7)
            if rt >= 0:
                break
            if attempt < 2:
                time.sleep(1)
        if rt < 0:
            direct = probe(backend_port, CFG['probe_url'], CFG['probe_timeout'])
            if direct >= 0:
                raise RuntimeError('中转自检失败（后端代理直连正常，说明是中转层异常）')
            small = speed(CFG['relay_port'], test_url(), 32768, CFG['speed_timeout'])
            if small < 0:
                write_log('中转自检未通过(探测与小额下载均失败)：可能是当前节点/网络问题，继续运行并持续观察', 'WARN')
            else:
                write_log('中转自检: 探测失败但小额下载正常(%sKB/s)，按可用处理' % fmt_kbs(small), 'WARN')
        write_log('中转 127.0.0.1:%d 已启动并自检通过 (%s) -> %s'
                  % (CFG['relay_port'], fmt_ms(rt), G['relay_backend']), 'EVT')

        # 7.5 SOCKS5
        if tcp_open(CFG['socks_port']):
            write_log('SOCKS5 端口 %d 已被占用，跳过 SOCKS5' % CFG['socks_port'], 'WARN')
        else:
            try:
                G['socks'].set_backend(backend_port)
                G['socks'].start()
                write_log('SOCKS5 中转 127.0.0.1:%d 已启动 -> %s'
                          % (CFG['socks_port'], G['relay_backend']), 'EVT')
            except OSError as e:
                write_log('SOCKS5 中转启动失败(不影响 HTTP 中转): %s' % e, 'WARN')

        # 8) 接管系统代理 + 标记 + 守护
        save_pids(CFG['pid_file'])
        if CFG['takeover'] and HAVE_NETWORKSETUP:
            proxy_takeover(CFG['relay_port'], CFG['socks_port'], CFG['sysproxy_bypass'])
            write_log('系统代理已接管 -> 127.0.0.1:%d (已写所有权标记)' % CFG['relay_port'], 'EVT')
        elif CFG['takeover'] and not HAVE_NETWORKSETUP:
            write_log('未找到 networksetup(非 macOS?)，跳过系统代理接管', 'WARN')
        backup = load_json(CFG['backup_file'], {}) or {}
        if CFG['takeover']:
            write_marker(CFG['marker_file'], backup)
            start_guardian()
        try:
            pids = []
            pid = os.getpid()
            for _ in range(5):
                alive, cmd, lstart = proc_info(pid)
                if not alive:
                    break
                # 父链里每一环都按真实命令取名字(之前全写成 watchdog.py, PID 1 显示成 watchdog.py(1))
                label = os.path.basename(cmd.split()[0]) if cmd.split() else '?'
                pids.append('%s(%d)' % (label, pid))
                rc, out, _ = run_cmd(['ps', '-p', str(pid), '-o', 'ppid='])
                try:
                    pid = int(out.strip())
                except ValueError:
                    break
            if pids:
                write_log('进程父链: ' + ' <- '.join(pids), 'INFO')
            write_log('就绪。按 Q / Ctrl+C / 关闭窗口 = 全部退出；关机/注销会自动还原网络', 'START')
        except Exception:  # noqa: BLE001
            pass

        # 9) 主循环
        refresh_main_groups()
        G['last_group_refresh'] = time.time()
        G['last_log_rotate'] = time.time()
        G['last_guard_check'] = time.time()
        G['thr_clash'], G['thr_sakura'] = thr['clash'], thr['sakura']
        store = traffic
        last_traffic_save = 0.0
        while not G['stop'] and not os.path.exists(CFG['stop_file']):
            cycle_start = time.time()
            if CFG['run_seconds'] > 0 and cycle_start - CFG['start_time'] >= CFG['run_seconds']:
                G['stop'] = True
                break
            try:
                config_reload_if_changed(os.path.join(ROOT, 'config.json'))
                if time.time() - G['last_group_refresh'] >= 300:
                    refresh_main_groups()
                    G['last_group_refresh'] = time.time()
                if time.time() - G['last_log_rotate'] >= 600:
                    rotate_logs(CFG['log_dir'], CFG['log_file'])
                    G['last_log_rotate'] = time.time()
                if time.time() - G['last_guard_check'] >= 60:
                    G['last_guard_check'] = time.time()
                    if CFG['takeover'] and not guardian_alive(CFG['guard_pid_file']):
                        G['guard_respawns'] += 1
                        write_log('异常退出守护已消失，重新拉起(第 %d 次)' % G['guard_respawns'], 'WARN')
                        start_guardian()

                update_health('clash')
                update_health('sakura')
                update_exit_geo()

                pr = measure_probe()
                G['sides']['clash'].probe_ms = pr['clash']
                G['sides']['sakura'].probe_ms = pr['sakura']

                now = time.time()
                cur_key = G['relay_backend']
                cur_probe = pr[cur_key]
                oth_probe = pr['sakura' if cur_key == 'clash' else 'clash']
                cur_thr = G['thr_clash'] if cur_key == 'clash' else G['thr_sakura']
                cur_thr_fresh_good = (now - G['last_thr_time'] < 150) and cur_thr >= CFG['min_kbs']

                up_fails_total = G['relay'].upstream_fails()
                up_delta = up_fails_total - G['last_upfails']
                if up_delta < 0:
                    up_delta = 0
                if up_delta > 0:
                    G['last_upfails'] = up_fails_total
                if CFG['health_enabled']:
                    need = (not G['health_at']) or (now - G['health_at'] >= CFG['health_every'])
                    need = need or up_delta >= 2 or cur_probe < 0
                    if need and now - G['last_health_try'] >= CFG['health_min_gap']:
                        G['last_health_try'] = now
                        h_now = measure_health_side(cur_key)
                        set_health(cur_key, h_now)
                        if up_delta > 0:
                            write_log('浏览器侧中转失败 %d 次(累计 %d)' % (up_delta, up_fails_total), 'WARN')
                        if 0 <= h_now < CFG['health_min_ok']:
                            other = 'sakura' if cur_key == 'clash' else 'clash'
                            h_oth = measure_health_side(other)
                            set_health(other, h_oth)
                            write_log('真实连通性: 当前侧 %s 只有 %d/%d 站点可用 (另一侧 %d/%d)'
                                      % (cur_key, h_now, CFG['health_total'], h_oth,
                                         CFG['health_total']), 'WARN')
                due = now - G['last_thr_time'] >= CFG['thr_every']
                urgent = (cur_probe < 0 and not cur_thr_fresh_good and oth_probe >= 0
                          and now - G['last_thr_try'] >= CFG['thr_min_gap'])
                if due or urgent:
                    thr2 = measure_throughput()
                    if (max(thr2['clash'], thr2['sakura']) < CFG['min_kbs']
                            and len(CFG['test_urls']) > 1
                            and now - G['last_url_rotate'] >= 30):
                        G['test_url_idx'] = (G['test_url_idx'] + 1) % len(CFG['test_urls'])
                        G['last_url_rotate'] = time.time()
                        write_log('吞吐测量失败，轮换测速源: %s' % test_url(), 'WARN')
                    G['thr_clash'], G['thr_sakura'] = thr2['clash'], thr2['sakura']
                    add_thr_history(G['sides']['clash'], thr2['clash'])
                    add_thr_history(G['sides']['sakura'], thr2['sakura'])
                    write_log('吞吐测量: Clash=%sKB/s, Sakura=%sKB/s'
                              % (fmt_kbs(thr2['clash']), fmt_kbs(thr2['sakura'])), 'INFO')

                update_relay(G['thr_clash'], G['thr_sakura'], pr['clash'], pr['sakura'])

                active = G['relay_backend']
                active_probe = pr[active]
                active_thr = G['thr_clash'] if active == 'clash' else G['thr_sakura']
                thr_fresh = now - G['last_thr_time'] < 150
                side = G['sides'][active]
                eff_min = adaptive_min_k(side)
                sick = side_sick(active)
                if thr_fresh and active_thr >= eff_min and not sick:
                    side.slow = 0
                elif sick or active_probe < 0 or (thr_fresh and active_thr < eff_min):
                    side.slow += 1
                else:
                    side.slow = 0
                if side.slow >= CFG['node_fail_cycles']:
                    try_node_switch(active)

                if CFG['takeover'] and HAVE_NETWORKSETUP:
                    if not proxy_current_ok(CFG['relay_port'], CFG['socks_port']):
                        if not G['stop']:
                            proxy_takeover(CFG['relay_port'], CFG['socks_port'], CFG['sysproxy_bypass'])
                            write_log('检测到系统代理被改动，已纠正回中转口', 'WARN')

                node_info = get_active_node_info(active)
                act_name = side.name + (' ★首选' if CFG['prefer_side'] == active else '')
                pref_name = {'clash': '奶云/Clash', 'sakura': 'SakuraCat'}.get(CFG['prefer_side'], '无')
                geo_text = exit_geo_text(active) if CFG['geo_show'] else ''
                health_text = ('连通 C=%d/%d S=%d/%d'
                               % (G['health_clash'], CFG['health_total'],
                                  G['health_sakura'], CFG['health_total'])) if CFG['health_enabled'] else ''
                parts = ['探测 Clash=%s/Sakura=%s' % (fmt_ms(pr['clash']), fmt_ms(pr['sakura'])),
                         '吞吐 Clash=%s/Sakura=%sKB/s' % (fmt_kbs(G['thr_clash']), fmt_kbs(G['thr_sakura'])),
                         '用 %s:%d' % (act_name, side.proxy_port),
                         '中转:%d/%d' % (CFG['relay_port'], CFG['socks_port']),
                         '节点 %s' % node_info,
                         '连接 %d' % G['relay'].live(),
                         '首选 %s' % pref_name]
                if geo_text:
                    parts.append(geo_text)
                if health_text:
                    parts.append(health_text)
                write_status(' | '.join(parts) + ' | ' + traffic_brief(store))

                if time.time() - last_traffic_save >= 60:
                    save_traffic_store(CFG['traffic_file'], store)
                    last_traffic_save = time.time()
            except Exception as e:  # noqa: BLE001
                write_log('循环异常: %s' % e, 'ERROR')

            elapsed = (time.time() - cycle_start) * 1000
            wait_slice(CFG['interval'] * 1000 - elapsed)

    except Exception as e:  # noqa: BLE001
        write_log('致命错误: %s' % e, 'ERROR')
        exit_code = 1
    finally:
        try:
            save_traffic_store(CFG['traffic_file'], traffic)
            day = traffic['day']
            c_all = int(day.get('clash_up', 0)) + int(day.get('clash_down', 0))
            s_all = int(day.get('sakura_up', 0)) + int(day.get('sakura_down', 0))
            if c_all + s_all > 0:
                write_log('流量: 今日经中转 Clash %s | Sakura %s | 合计 %s（本机记账, 非账号总额）'
                          % (fmt_bytes(c_all), fmt_bytes(s_all), fmt_bytes(c_all + s_all)), 'STAT')
        except Exception:  # noqa: BLE001
            pass
        try:
            if CFG.get('takeover') and HAVE_NETWORKSETUP:
                backup = load_json(CFG['backup_file'], {}) or {}
                write_log('退出清理: %s' % proxy_restore(backup), 'STOP')
        except Exception as e:  # noqa: BLE001
            write_log('清理异常: %s' % e, 'ERROR')
        try:
            remove_state_files([CFG['pid_file'], CFG['backup_file'], CFG['marker_file'], CFG['stop_file']])
        except Exception:  # noqa: BLE001
            pass
        try:
            stop_guardian()
        except Exception:  # noqa: BLE001
            pass
        try:
            if G['relay']:
                G['relay'].stop()
            if G['socks']:
                G['socks'].stop()
        except Exception:  # noqa: BLE001
            pass
        try:
            if fcntl is not None:
                fcntl.flock(lock_fd, fcntl.LOCK_UN)
            os.close(lock_fd)
        except OSError:
            pass
        write_log('================ 看门狗已退出 ================', 'STOP')
    return exit_code


# ---------------------------------------------------------------- 子命令
def cmd_repair(root):
    global CFG
    cfg = build_cfg(load_json(os.path.join(root, 'config.json'), {}), root)
    CFG = cfg
    backup = load_json(cfg['backup_file'], {}) or {}
    if not backup:
        marker = read_marker(cfg['marker_file']) or {}
        backup = marker.get('backup') or {}
    if HAVE_NETWORKSETUP:
        print(proxy_restore(backup))
        print(proxy_repair_dead())
    else:
        print('未找到 networksetup，跳过(非 macOS?)')
    for f in (cfg['marker_file'], cfg['backup_file'], cfg['pid_file'], cfg['stop_file']):
        try:
            if os.path.exists(f):
                os.remove(f)
        except OSError:
            pass
    return 0


def instance_running(lock_file):
    """另一个看门狗是否持有 flock; None=无法判断(缺 fcntl)."""
    if fcntl is None:
        return None
    try:
        fd = os.open(lock_file, os.O_RDWR | os.O_CREAT, 0o600)
    except OSError:
        return None
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.flock(fd, fcntl.LOCK_UN)
            return False
        except OSError:
            return True
    finally:
        os.close(fd)


def cmd_stop(root):
    global CFG
    cfg = build_cfg(load_json(os.path.join(root, 'config.json'), {}), root)
    CFG = cfg
    running = instance_running(cfg['lock_file'])
    running = True if running is None else running
    if running:
        print('检测到看门狗在运行，写入 STOP 标志并等待退出...')
        atomic_write(cfg['stop_file'], 'stop')
        deadline = time.time() + 30
        while time.time() < deadline:
            if not instance_running(cfg['lock_file']):
                running = False
                break
            time.sleep(0.5)
    if running:
        print('30 秒未退出，按 pids.tsv 强杀...')
        try:
            with open(cfg['pid_file'], 'r', encoding='utf-8') as f:
                for line in f:
                    parts = line.strip().split('\t')
                    if parts and parts[0].isdigit():
                        alive, cmd, _ = proc_info(int(parts[0]))
                        if alive and ('watchdog.py' in cmd or root in cmd):
                            kill_pid(int(parts[0]), 2.0)
        except OSError:
            pass
    if HAVE_NETWORKSETUP:
        backup = load_json(cfg['backup_file'], {}) or {}
        if backup:
            print(proxy_restore(backup))
            print(proxy_repair_dead())
        elif os.path.exists(cfg['marker_file']):
            print('看门狗未正常收尾，按所有权标记兜底还原...')
            print(proxy_repair_dead())
        else:
            print('看门狗已自行还原系统代理，无需再还原')
            print(proxy_repair_dead())
    for f in (cfg['marker_file'], cfg['backup_file'], cfg['pid_file'], cfg['stop_file']):
        try:
            if os.path.exists(f):
                os.remove(f)
        except OSError:
            pass
    print('已停止，系统代理已还原。')
    return 0


def cmd_traffic(root):
    cfg = build_cfg(load_json(os.path.join(root, 'config.json'), {}), root)
    data = load_json(cfg['traffic_file'], {}) or {}
    if not data:
        print('还没有本机记账数据(看门狗至少运行过一次才有)')
        return 0
    day = data.get('day') or {}
    total = data.get('total') or {}
    print('更新: %s (自 %s)' % (data.get('updated', '?'), data.get('since', '?')))
    print('今日  Clash ↑%s ↓%s | Sakura ↑%s ↓%s'
          % (fmt_bytes(day.get('clash_up', 0)), fmt_bytes(day.get('clash_down', 0)),
             fmt_bytes(day.get('sakura_up', 0)), fmt_bytes(day.get('sakura_down', 0))))
    print('累计  Clash ↑%s ↓%s | Sakura ↑%s ↓%s'
          % (fmt_bytes(total.get('clash_up', 0)), fmt_bytes(total.get('clash_down', 0)),
             fmt_bytes(total.get('sakura_up', 0)), fmt_bytes(total.get('sakura_down', 0))))
    print('注: 本机经中转的字节数, 不是机场账号总额。')
    return 0


def main(argv=None):
    argv = argv if argv is not None else sys.argv[1:]
    ap = argparse.ArgumentParser(add_help=True, description='proxy-watchdog (macOS)')
    ap.add_argument('--no-sysproxy', action='store_true', help='干跑: 不接管系统代理')
    ap.add_argument('--run-seconds', type=int, default=0, help='跑指定秒数后自动退出')
    ap.add_argument('--repair-network', action='store_true')
    ap.add_argument('--stop', action='store_true')
    ap.add_argument('--traffic', action='store_true')
    ap.add_argument('--guard', action='store_true', help=argparse.SUPPRESS)
    ap.add_argument('--parent-pid', type=int, default=0, help=argparse.SUPPRESS)
    ap.add_argument('--root', default='', help=argparse.SUPPRESS)
    args = ap.parse_args(argv)
    root = os.path.abspath(args.root or os.path.dirname(SCRIPT))
    if args.guard:
        if not args.parent_pid:
            return 2
        return run_guard(args.parent_pid, root, os.path.join(root, 'logs'))
    if args.repair_network:
        return cmd_repair(root)
    if args.stop:
        return cmd_stop(root)
    if args.traffic:
        return cmd_traffic(root)
    return run_watchdog(args)


if __name__ == '__main__':
    sys.exit(main())