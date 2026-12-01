#!/usr/bin/env python3
"""Proxy Watchdog · iPad 控制器（Python 3，只用标准库）

与 android/watchdog.sh 同一套判据：
  每轮批量测一遍候选组延迟 → 候选快 1.5 倍以上才花流量测吞吐（每个 200 KB）
  → 吞吐差 2 倍、连续 3 轮确认、冷却 10 分钟才切；当前节点连续超时 2 轮直接切。

它只驱动客户端已暴露的 Clash API（GET /proxies、GET /group/:name/delay、
PUT /proxies/:group），不持有 VPN、不改系统代理、不写路由、不注册常驻。

用法（iPad：a-Shell / iSH；桌面：python3 直接跑）：
  python3 watchdog.py                 主循环（Ctrl+C 退出）
  python3 watchdog.py --once          只跑一轮
  python3 watchdog.py --dry-run       只算不切
  python3 watchdog.py --self-test     只验判定逻辑（7 条断言，不联网）
  python3 watchdog.py --config 路径   换配置文件
"""

import argparse
import json
import os
import sys
import time
from urllib import error, parse, request

HERE = os.path.dirname(os.path.abspath(__file__))


# ----------------------------------------------------------------- 配置
def load_cfg(path):
    # utf-8-sig：Windows 记事本存的 JSON 常带 BOM
    with open(path, "r", encoding="utf-8-sig") as f:
        return json.load(f)


def find_secret(cfg):
    s = os.environ.get("WATCHDOG_SECRET") or cfg.get("secret") or ""
    if s:
        return s.strip()
    for p in (os.path.join(HERE, ".secret"), os.path.expanduser("~/.proxy-watchdog/secret")):
        try:
            with open(p, "r", encoding="utf-8") as f:
                v = f.read().strip()
            if v:
                return v
        except OSError:
            pass
    return ""


# ----------------------------------------------------------------- HTTP
class ApiError(Exception):
    pass


def api(base, secret, method, path, body=None, timeout=6):
    url = base.rstrip("/") + path
    data = json.dumps(body).encode() if body is not None else None
    req = request.Request(url, data=data, method=method)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    if secret:
        req.add_header("Authorization", "Bearer " + secret)
    opener = request.build_opener(request.ProxyHandler({}))   # 不走环境代理
    try:
        with opener.open(req, timeout=timeout) as r:
            raw = r.read()
    except error.HTTPError as e:
        if e.code == 401:
            raise ApiError("控制口返回 401：secret 不对（config.json 的 secret 或 .secret）")
        raise ApiError("HTTP %s %s" % (e.code, path))
    except error.URLError as e:
        raise ApiError("连不上控制口 %s（%s）" % (base, e.reason))
    if not raw:
        return None
    return json.loads(raw.decode("utf-8"))


# ----------------------------------------------------------------- 判定
def faster(best, cur, margin):
    """候选是否快到值得切：best >= cur * margin。"""
    return best >= cur * margin


def decide(cur_k, best_k, conf, cool, dead, margin, confirm, min_kbs):
    """与 android/watchdog.sh 的 decide() 完全一致。"""
    if dead:
        return "force"
    if cur_k <= 0:
        return "force"
    if cool > 0:
        return "keep"
    if cur_k < min_kbs and faster(best_k, cur_k, margin):
        return "switch"
    if not faster(best_k, cur_k, margin):
        return "keep"
    return "switch" if conf + 1 >= confirm else "wait"


def self_test(margin, confirm, min_kbs):
    cases = [
        ("差不到 2 倍不切", "keep", decide(2000, 3500, 2, 0, 0, margin, confirm, min_kbs)),
        ("差 2 倍但只确认 1 轮", "wait", decide(2000, 5000, 0, 0, 0, margin, confirm, min_kbs)),
        ("差 2 倍且确认满 3 轮", "switch", decide(2000, 5000, 2, 0, 0, margin, confirm, min_kbs)),
        ("冷却期内不切", "keep", decide(2000, 5000, 2, 300, 0, margin, confirm, min_kbs)),
        ("当前吞吐为 0 强制切", "force", decide(0, 5000, 0, 0, 0, margin, confirm, min_kbs)),
        ("当前节点连续超时", "force", decide(2000, 5000, 0, 0, 1, margin, confirm, min_kbs)),
        ("低于绝对下限立即切", "switch", decide(30, 300, 0, 0, 0, margin, confirm, min_kbs)),
    ]
    bad = 0
    for name, want, got in cases:
        if want == got:
            print("ok   %s" % name)
        else:
            print("FAIL %s（期望 %s，得到 %s）" % (name, want, got))
            bad += 1
    if bad == 0:
        print("self-test: 7/7 通过")
        return 0
    print("self-test: %d 项失败" % bad)
    return 1


# ----------------------------------------------------------------- 状态
def st_path(cfg_path):
    return os.path.join(os.path.dirname(os.path.abspath(cfg_path)), ".state")


def st_load(path):
    st = {"last_set": "", "last_switch": 0, "confirm": 0, "fails": 0, "override_at": 0}
    try:
        with open(path, "r", encoding="utf-8") as f:
            st.update(json.load(f))
    except (OSError, ValueError):
        pass
    return st


def st_save(path, st):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(st, f)
    os.replace(tmp, path)


# ----------------------------------------------------------------- 主流程
class Ctl:
    def __init__(self, cfg, dry):
        self.cfg = cfg
        self.dry = dry
        self.base = cfg.get("api", "http://127.0.0.1:9090")
        self.secret = find_secret(cfg)
        self.group = cfg.get("group", "奶云 MilkCloud")
        self.cands = cfg.get("candidates_group", "自动选择")
        self.mixed = int(cfg.get("mixed_port", 7890))
        self.margin = float(cfg.get("margin", 2.0))
        self.confirm = int(cfg.get("confirm_cycles", 3))
        self.min_kbs = int(cfg.get("min_kbs", 50))
        self.gate = float(cfg.get("latency_gate_ratio", 1.5))
        self.pause = int(cfg.get("manual_pause_seconds", 1800))
        self.purl = cfg.get("probe_url", "")
        self.purl2 = cfg.get("probe_url_alt", "")
        self.pbytes = int(cfg.get("probe_bytes", 200000))
        self.pmax = float(cfg.get("probe_max_seconds", 8))
        self.lat = cfg.get("latency_url", "http://www.gstatic.com/generate_204")
        self.sweep = int(cfg.get("sweep_timeout_ms", 2500))
        self.interval = int(cfg.get("interval_seconds", 60))
        self.min_gap = int(cfg.get("min_interval_seconds", 30))
        self.cooldown = int(cfg.get("cooldown_seconds", 600))
        self.dead_cycles = int(cfg.get("dead_cycles_to_switch", 2))

    def log(self, msg):
        print("[%s] %s" % (time.strftime("%H:%M:%S"), msg), flush=True)

    # -- 客户端 API ------------------------------------------------
    def group_state(self):
        d = api(self.base, self.secret, "GET", "/proxies/" + parse.quote(self.group, safe=""))
        if not isinstance(d, dict):
            raise ApiError("读不到组 %s 的状态" % self.group)
        return d

    def switcher(self, node):
        if self.dry:
            self.log("dry-run: 本应切到 %s" % node)
            return
        api(self.base, self.secret, "PUT", "/proxies/" + parse.quote(self.group, safe=""),
            {"name": node})

    def delays(self):
        q = parse.urlencode({"url": self.lat, "timeout": str(self.sweep)})
        d = api(self.base, self.secret, "GET",
                "/group/%s/delay?%s" % (parse.quote(self.cands, safe=""), q),
                timeout=self.sweep / 1000.0 + 5)
        if not isinstance(d, dict) or not d:
            return {}
        return {k: v for k, v in d.items() if isinstance(v, int)}

    def probe(self, node):
        """把流量切到 node 上拉 200 KB，返回 KB/s；0 表示探不出来。"""
        self.switcher(node)
        time.sleep(0.3)
        proxy = "http://127.0.0.1:%d" % self.mixed
        for url in (self.purl, self.purl2):
            if not url:
                continue
            opener = request.build_opener(
                request.ProxyHandler({"http": proxy, "https": proxy}))
            req = request.Request(url, headers={"Range": "bytes=0-%d" % (self.pbytes - 1)})
            t0 = time.monotonic()
            try:
                with opener.open(req, timeout=self.pmax) as r:
                    size = len(r.read(self.pbytes * 3))
            except (error.URLError, OSError):
                continue
            t = time.monotonic() - t0
            if t <= 0 or size <= 0 or size > self.pbytes * 3:
                continue
            kbs = int(size / t / 1024)
            if kbs > 0:
                return kbs
        return 0

    # -- 一轮 ------------------------------------------------------
    def round(self, st):
        now = time.time()
        try:
            g = self.group_state()
        except ApiError as e:
            self.log(str(e))
            return 1

        cur = g.get("now") or ""
        typ = g.get("type") or ""
        if not cur:
            self.log("读不到 %s 的当前选择——客户端没开、外部控制没开，或端口/密钥不对" % self.group)
            return 1

        # 手动改选节点：让位，别和手指打架
        if st["last_set"] and cur != st["last_set"] and typ not in (
                "Selector", "URLTest", "Fallback", "LoadBalance", "Relay"):
            if st["override_at"] == 0:
                st["override_at"] = now
                st["confirm"] = 0
                self.log("手动选了 %s —— 控制器让位 %ss" % (cur, self.pause))
            left = self.pause - (now - st["override_at"])
            if left > 0:
                self.log("让位中（剩 %ds）当前 %s" % (int(left), cur))
                return 0

        try:
            dm = self.delays()
        except ApiError as e:
            self.log(str(e))
            return 1
        if not dm:
            self.log("候选组「%s」测不出任何节点——检查 config.json 的 candidates_group，"
                     "或客户端还没连上" % self.cands)
            return 1

        alive = {k: v for k, v in dm.items() if v >= 0}
        if not alive:
            self.log("候选节点全部测不出延迟（客户端没连上？）")
            return 1
        best = min(alive, key=lambda k: alive[k])
        best_d = alive[best]
        cur_d = dm.get(cur)
        dead = cur_d is None or cur_d < 0

        # 当前选的是分组（还在跑客户端自己的 url-test）→ 直接接管
        if typ in ("URLTest", "Fallback", "LoadBalance", "Relay"):
            self.log("当前是分组 %s（%s），接管为延迟最优的 %s（%dms）" % (cur, typ, best, best_d))
            self.switcher(best)
            if not self.dry:
                st.update(last_set=best, last_switch=now, confirm=0, fails=0)
            return 0

        if dead:
            st["fails"] += 1
            if st["fails"] >= self.dead_cycles and (now - st["last_switch"]) >= self.min_gap:
                self.log("当前 %s 连续 %d 轮超时，切到 %s（%dms）" % (cur, st["fails"], best, best_d))
                self.switcher(best)
                if not self.dry:
                    st.update(last_set=best, last_switch=now, confirm=0, fails=0)
            else:
                self.log("当前 %s 超时（%d/%d）" % (cur, st["fails"], self.dead_cycles))
            return 0
        st["fails"] = 0

        if cur == best:
            self.log("当前 %s %dms（本组最快，保）" % (cur, cur_d))
            st["confirm"] = 0
            return 0

        if not faster(best_d, cur_d, self.gate):
            self.log("当前 %s %dms ｜ 最快 %s %dms ｜ 保（差距不到 %.1f 倍，不测吞吐）"
                     % (cur, cur_d, best, best_d, self.gate))
            st["confirm"] = 0
            return 0

        if self.dry:
            self.log("dry-run: 当前 %s %dms ｜ 候选 %s %dms ｜ 本应测吞吐（差 %.2f 倍）"
                     % (cur, cur_d, best, best_d, cur_d / best_d))
            return 0

        cur_k = self.probe(cur)
        best_k = self.probe(best)
        self.switcher(cur)                       # 测完先回到原节点
        cool = max(0, self.cooldown - int(now - st["last_switch"]))

        action = decide(cur_k, best_k, st["confirm"], cool, dead,
                        self.margin, self.confirm, self.min_kbs)
        ratio = ("%.2f" % (best_k / cur_k)) if cur_k > 0 else "inf"

        if action == "switch":
            if (time.time() - st["last_switch"]) < self.min_gap:
                self.log("当前 %s %dms/%dKB/s ｜ 候选 %s %dms/%dKB/s ｜ 保（距上次切换不到 %ss）"
                         % (cur, cur_d, cur_k, best, best_d, best_k, self.min_gap))
            else:
                self.switcher(best)
                self.log("切换 → %s %dms/%dKB/s（原 %s %dms/%dKB/s，%s 倍）"
                         % (best, best_d, best_k, cur, cur_d, cur_k, ratio))
                st.update(last_set=best, last_switch=time.time(), confirm=0)
        elif action == "wait":
            st["confirm"] += 1
            self.log("当前 %s %dKB/s ｜ 候选 %s %dKB/s（%s 倍）｜ 待确认 %d/%d"
                     % (cur, cur_k, best, best_k, ratio, st["confirm"], self.confirm))
        elif action == "force":
            self.switcher(best)
            self.log("切换 → %s（当前 %s 失效或慢到 %dKB/s）" % (best, cur, cur_k))
            st.update(last_set=best, last_switch=time.time(), confirm=0)
        else:
            st["confirm"] = 0
            self.log("当前 %s %dms/%dKB/s ｜ 候选 %s %dms/%dKB/s ｜ 保（%s 倍 < %.1f）"
                     % (cur, cur_d, cur_k, best, best_d, best_k, ratio, self.margin))
        return 0


# ----------------------------------------------------------------- 入口
def main(argv):
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--config", default=os.environ.get("WATCHDOG_CONFIG",
                                                       os.path.join(HERE, "config.json")))
    ap.add_argument("-h", "--help", action="store_true")
    a = ap.parse_args(argv)

    if a.help:
        print(__doc__)
        return 0

    try:
        cfg = load_cfg(a.config)
    except OSError:
        print("读不到配置：%s" % a.config)
        return 1

    if a.self_test:
        return self_test(float(cfg.get("margin", 2.0)), int(cfg.get("confirm_cycles", 3)),
                         int(cfg.get("min_kbs", 50)))

    ctl = Ctl(cfg, a.dry_run)
    sp = st_path(a.config)
    st = st_load(sp)
    ctl.log("看门狗·iPad 控制器：组=%s 候选=%s 间隔=%ss 倍数=%.1f 确认=%d轮 冷却=%ss"
            % (ctl.group, ctl.cands, ctl.interval, ctl.margin, ctl.confirm, ctl.cooldown))
    ctl.log("客户端 API=%s 混合口=%d ｜ 不持有 VPN，只翻选择器" % (ctl.base, ctl.mixed))

    if a.once:
        rc = ctl.round(st)
        if not a.dry_run:
            st_save(sp, st)
        return rc

    try:
        while True:
            rc = ctl.round(st)
            if not a.dry_run:
                st_save(sp, st)
            time.sleep(ctl.interval)
    except KeyboardInterrupt:
        ctl.log("退出（Ctrl+C）")
        return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))