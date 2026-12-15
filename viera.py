"""One invocation, one target, at most one remote action."""
import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
import urllib.parse
import xml.etree.ElementTree as ET

KEYS = dict(home=3, back=4, up=19, down=20, left=21, right=22, select=23,
            play=126, pause=127, tv=170, guide=172, channel_up=166, channel_down=167)
APPS = dict(youtube="com.amazon.firetv.youtube/dev.cobalt.app.MainActivity",
            netflix="com.netflix.ninja/.MainActivity",
            recordings="com.panasonic.dtv.recordinglist/.RecordingListActivity",
            live="com.panasonic.dtv.livetv/.MainActivity")


class Failure(Exception):
    pass


def parse_ui(raw):
    start, end = raw.find(b"<hierarchy"), raw.find(b"</hierarchy>")
    if start < 0 or end < start:
        raise Failure("no_ui")
    root = ET.fromstring(raw[start:end+12])
    nodes = list(root.iter("node"))
    if not nodes:
        raise Failure("empty_ui")
    out = dict(package=nodes[0].get("package"), count=len(nodes), focus=None,
               labels=[], recordings=[])
    rows, values = {}, {}
    for n in nodes:
        if n.get("password") == "true":
            continue
        name = n.get("resource-id", "").split("/")[-1]
        label = n.get("text") or n.get("content-desc") or ""
        bounds = n.get("bounds", "")
        selected = n.get("selected") == "true"
        detail = dict(id=name, text=label[:300], bounds=bounds, selected=selected)
        if n.get("focused") == "true":
            out["focus"] = detail
        if label:
            values[name] = label
            if len(out["labels"]) < 80:
                out["labels"].append(detail)
            if name in ("tv_content_channel_name","tv_content_title","tv_content_date","tv_content_num"):
                top = re.match(r"\[-?\d+,(-?\d+)\]", bounds)
                if top:
                    row = rows.setdefault(int(top[1]), {})
                    row[name[11:]] = label
                    if name == "tv_content_title":
                        row["selected"] = selected
    out["recordings"] = [r for _, r in sorted(rows.items()) if r.get("title")]
    fields = dict(station="channels_display_name", channel="channels_display_number",
                  band="channels_type", number="assigned_remote_control_key_number",
                  title="programs_title", upcoming="programs_title_watch_next_programs",
                  start="programs_start_time_utc_millis", end="programs_end_time_utc_millis")
    out["broadcast"] = {k: values[v] for k,v in fields.items() if v in values}
    out["player"] = {k: values[k] for k in ("content_title","time_text","duration_time_text") if k in values}
    return out


def media(raw, package):
    result = []
    for block in re.split(r"(?m)^\s*package=", raw)[1:]:
        if block.splitlines()[0].strip() != package or not re.search(r"(?m)^\s*active=true\s*$", block):
            continue
        state = re.search(r"PlaybackState .*?state=(\d+).*?position=(-?\d+).*?speed=([-.\d]+)", block)
        desc = re.search(r"metadata: .*?description=(.*)", block)
        item = dict(state="unknown")
        if state:
            item.update(state={"2":"paused","3":"playing","1":"stopped","6":"buffering"}.get(state[1],"unknown"),
                        code=int(state[1]), position_ms=int(state[2]), speed=float(state[3]))
        if desc and not desc[1].startswith("null"):
            item["description"] = desc[1][:300]
        result.append(item)
    return result


class TV:
    def __init__(self, target, timeout):
        host, port = target.split(":")
        addr = ipaddress.IPv4Address(host)
        if not any(addr in ipaddress.ip_network(x) for x in ("192.168.0.0/16","10.0.0.0/8","172.16.0.0/12")) or not 1 <= int(port) <= 65535:
            raise Failure("expected private IPv4:port")
        self.target = f"{addr}:{int(port)}"
        self.timeout = timeout
        self.adb = os.getenv("FIRETV_ADB","/opt/homebrew/bin/adb")

    def run(self, *args):
        cmd = [self.adb] + ([] if args[0]=="connect" else ["-s", self.target])
        try:
            p = subprocess.run(cmd + list(args), capture_output=True, timeout=self.timeout)
        except subprocess.TimeoutExpired:
            raise Failure("timeout: " + args[0])
        if p.returncode:
            raise Failure((p.stderr or p.stdout).decode(errors="replace")[-400:].strip() or "adb failed")
        return p.stdout

    def connect(self):
        try:
            if self.run("get-state").strip() == b"device":
                return
        except Failure as e:
            if "unauthorized" in str(e):
                raise
        self.run("connect", self.target)
        if self.run("get-state").strip() != b"device":
            raise Failure("not connected")

    def shell(self, cmd):
        return self.run("shell",cmd).decode(errors="replace")

    def status(self):
        raw = self.shell("dumpsys window | grep mCurrentFocus; dumpsys activity activities | grep mResumedActivity; dumpsys media_session")
        w = re.search(r"mCurrentFocus=.*? u\d+ ([^/\s]+)/([^}\s]+)",raw)
        a = re.search(r"mResumedActivity:.*? u\d+ ([^/\s]+)/([^}\s]+)",raw)
        active = w or a
        if not active:
            raise Failure("foreground unknown")
        return dict(package=active[1], activity=active[2], source="window" if w else "activity",
                    resumed=a[1] if a else None, media=media(raw, active[1]))

    def screenshot(self):
        data = self.run("exec-out","screencap","-p")
        if not data:
            raise Failure("zero_bytes")
        if not data.startswith(b"\x89PNG\r\n\x1a\n") or not data.endswith(b"IEND\xaeB\x60\x82"):
            raise Failure("invalid_png")
        with tempfile.NamedTemporaryFile(prefix="viera-",suffix=".png",delete=False) as f:
            f.write(data)
        return dict(path=f.name, bytes=len(data))

    def observe(self, level):
        result = {}
        if level in ("ui","inspect"):
            try:
                result["ui"] = parse_ui(self.run("exec-out","uiautomator","dump","/dev/tty"))
            except (Failure, ET.ParseError) as e:
                result.update(ui=None,ui_error=str(e))
        if level in ("screenshot","inspect"):
            try:
                result["image"] = self.screenshot()
            except Failure as e:
                result.update(image=None,image_error=str(e))
        try:
            result.update(self.status())
        except Failure as e:
            result["status_error"] = str(e)
        if result.get("ui") and result["ui"]["package"] != result.get("package"):
            result["warning"] = "foreground mismatch; refresh before action"
        return result


def action(cmd, arg):
    if cmd in KEYS:
        return "input keyevent " + str(KEYS[cmd])
    if cmd == "launch" and arg in APPS:
        return "am start -n " + APPS[arg]
    if cmd == "channel" and arg in list("123456789"):
        return "input keyevent " + str(7+int(arg))
    if cmd == "search" and arg and arg.strip() and len(arg) <= 160:
        return "am start -a android.intent.action.VIEW -d 'youtube://search?q=" + urllib.parse.quote(arg,safe="") + "' -p com.amazon.firetv.youtube"
    raise Failure("invalid argument")


def execute(options, out):
    tv = TV(options.target, options.timeout)
    cmd = options.command
    out.update(target=tv.target, connected=False)
    tv.connect()
    out["connected"] = True
    if cmd == "connect":
        return
    if cmd == "apps":
        out.update(apps=sorted(x[8:] for x in tv.shell("pm list packages").splitlines() if x.startswith("package:")),aliases=APPS)
        return
    if cmd in ("status","ui","screenshot","inspect"):
        level = cmd
    else:
        request = action(cmd,options.arg)
        out["delivery"] = "unknown"
        reply = tv.shell(request)
        if re.search(r"Error:|Exception|unable to resolve|Error type", reply):
            out["delivery"] = "rejected"
            raise Failure(reply[:400])
        out["delivery"] = "sent"
        level = options.after
        if level == "none":
            return
        time.sleep(options.wait)
    out.update(tv.observe(level))
    if cmd=="launch":
        out["foreground_matches"] = out.get("package") == APPS[options.arg].split("/")[0]
    if "status_error" in out or (level=="screenshot" and not out.get("image")) or (level=="ui" and not out.get("ui")) or (level=="inspect" and not (out.get("ui") or out.get("image"))):
        raise Failure("observation incomplete")


def main():
    parser = argparse.ArgumentParser(description="Panasonic Fire TV • JSON")
    parser.add_argument("command",choices=[*KEYS,"connect","status","apps","ui","screenshot","inspect","launch","search","channel"])
    parser.add_argument("arg",nargs="?")
    parser.add_argument("--target",default=os.getenv("FIRETV_TARGET"))
    parser.add_argument("--after",choices=["none","status","ui","screenshot","inspect"],default="status")
    parser.add_argument("--wait",type=float,default=0.8)
    parser.add_argument("--timeout",type=float,default=15)
    parser.add_argument("--json",action="store_true",help="JSON is the default")
    o = parser.parse_args()
    out = dict(ok=False,command=o.command)
    try:
        if not 0 <= o.wait <= 30 or not 0 < o.timeout <= 120:
            raise Failure("invalid time limit")
        if (o.arg is not None) != (o.command in ("launch","channel","search")):
            raise Failure("unexpected or missing argument")
        if not o.target:
            raise Failure("Set FIRETV_TARGET or --target to the TV IPv4:port")
        execute(o,out)
        out["ok"] = True
    except (Failure,OSError,ValueError) as e:
        out["error"] = str(e)
    print(json.dumps(out,ensure_ascii=False))
    return 0 if out["ok"] else 1
