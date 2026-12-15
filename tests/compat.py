"""Compare both CLIs against an isolated fake adb. Run from the repository root."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

FAKE = """#!/bin/sh
printf '%s\\n' "$@" >> "$TRACE"
test "$1" = -s && test "$2" = "$FIRETV_TARGET" || exit 9
shift 2
case "$1 $2" in
  'get-state ') echo device ;;
  'exec-out uiautomator') echo '<hierarchy><node package="player" focused="true" text="番組" resource-id="programs_title"/></hierarchy>' ;;
  'exec-out screencap') exit 0 ;;
  'shell pm list packages') printf 'package:z\\npackage:b\\n' ;;
  'shell dumpsys '*) echo 'mCurrentFocus=Window{x u0 player/.Main}
mResumedActivity: ActivityRecord{x u0 player/.Main t3}
package=player
 active=true
 state=PlaybackState {state=3, position=4, speed=1.0}
 metadata: size=1, description=架空の動画' ;;
  'shell input '*|'shell am '*) exit 0 ;;
  *) exit 8 ;;
esac
"""

cases = [[name] for name in (
    "connect status apps ui screenshot inspect home back up down left right "
    "select play pause tv guide channel_up channel_down"
).split()]
cases += [["channel", str(i)] for i in range(1, 10)]
cases += [["launch", app] for app in ("youtube", "netflix", "live", "recordings")]
cases += [["search", "あ'; &/+?"], ["home", "--after", "none"],
          ["--after", "inspect", "home"], ["home", "--after", "ui"],
          ["home", "--after", "screenshot"]]

with tempfile.TemporaryDirectory() as tmp:
    adb = Path(tmp, "adb")
    adb.write_text(FAKE)
    adb.chmod(0o700)
    trace = Path(tmp, "trace")
    env = dict(os.environ, FIRETV_ADB=str(adb), FIRETV_TARGET="10.0.0.1:5555",
               TRACE=str(trace))
    for args in cases:
        results = []
        for binary in ("./firetv", "./bin/firetv"):
            trace.write_text("")
            proc = subprocess.run([binary, *args, "--json", "--wait", "0"],
                                  capture_output=True, env=env, timeout=10)
            expected = 1 if "screenshot" in args else 0
            if proc.returncode != expected or proc.stderr:
                raise AssertionError((binary, args, proc))
            results.append((json.loads(proc.stdout), trace.read_text()))
        if results[0] != results[1]:
            raise AssertionError((args, results))
    print(f"{len(cases)} compatibility cases passed")
