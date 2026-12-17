package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Exercise the original CLI contract through the argument parser and a fake adb.
func TestCLIContract(t *testing.T) {
	const fake = `#!/bin/sh
printf '%s\n' "$@" >> "$TRACE"
test "$1" = -s && test "$2" = "$FIRETV_TARGET" || exit 9
shift 2
case "$1 $2" in
  'get-state ') echo device ;;
  'exec-out uiautomator') echo '<hierarchy><node package="player" focused="true" text="番組" resource-id="programs_title"/></hierarchy>' ;;
  'exec-out screencap') exit 0 ;;
  'shell pm list packages') printf 'package:z\npackage:b\n' ;;
  'shell dumpsys '*) echo 'mCurrentFocus=Window{x u0 player/.Main}
mResumedActivity: ActivityRecord{x u0 player/.Main t3}
package=player
 active=true
 state=PlaybackState {state=3, position=4, speed=1.0}
 metadata: size=1, description=架空の動画' ;;
  'shell input '*|'shell am '*) exit 0 ;;
  *) exit 8 ;;
esac
`
	d := t.TempDir()
	adb, trace := filepath.Join(d, "adb"), filepath.Join(d, "trace")
	if err := os.WriteFile(adb, []byte(fake), 0700); err != nil {
		t.Fatal(err)
	}
	const target = "10.0.0.1:5555"
	t.Setenv("FIRETV_ADB", adb)
	t.Setenv("FIRETV_TARGET", target)
	t.Setenv("TRACE", trace)
	const status = "shell\ndumpsys window | grep mCurrentFocus; dumpsys activity activities | grep mResumedActivity; dumpsys media_session"
	const ui = "exec-out\nuiautomator\ndump\n/dev/tty"
	const image = "exec-out\nscreencap\n-p"
	const home = "shell\ninput keyevent 3"
	check := func(args []string, cmd, action, observation string, fail bool) {
		t.Run(strings.Join(args, " "), func(t *testing.T) {
			if err := os.WriteFile(trace, nil, 0600); err != nil {
				t.Fatal(err)
			}
			var stdout, stderr bytes.Buffer
			code := run(append(args, "--json", "--wait", "0"), &stdout, &stderr)
			wantCode := 0
			if fail {
				wantCode = 1
			}
			var result map[string]any
			if code != wantCode || stderr.Len() != 0 || json.Unmarshal(stdout.Bytes(), &result) != nil ||
				result["ok"] != !fail || result["command"] != cmd || result["connected"] != true || result["target"] != target {
				t.Fatal(code, stdout.String(), stderr.String())
			}
			want := ""
			call := func(s string) { want += "-s\n" + target + "\n" + s + "\n" }
			call("get-state")
			if action != "" {
				call(action)
				if cmd != "apps" && result["delivery"] != "sent" {
					t.Fatal(result)
				}
			}
			if observation == "ui" || observation == "inspect" {
				call(ui)
				if result["ui"].(map[string]any)["broadcast"].(map[string]any)["title"] != "番組" {
					t.Fatal(result)
				}
			}
			if observation == "screenshot" || observation == "inspect" {
				call(image)
				if result["image_error"] != "zero_bytes" {
					t.Fatal(result)
				}
			}
			if observation != "" {
				call(status)
				if result["package"] != "player" || result["media"].([]any)[0].(map[string]any)["state"] != "playing" {
					t.Fatal(result)
				}
			}
			got, err := os.ReadFile(trace)
			if err != nil || string(got) != want {
				t.Fatalf("trace %q, want %q (%v)", got, want, err)
			}
		})
	}
	check([]string{"connect"}, "connect", "", "", false)
	check([]string{"apps"}, "apps", "shell\npm list packages", "", false)
	for _, cmd := range []string{"status", "ui", "screenshot", "inspect"} {
		check([]string{cmd}, cmd, "", cmd, cmd == "screenshot")
	}
	for cmd, key := range map[string]int{"home": 3, "back": 4, "up": 19, "down": 20, "left": 21, "right": 22, "select": 23, "play": 126, "pause": 127, "tv": 170, "guide": 172, "satellite_4k": 237, "quick_settings": 176, "channel_up": 166, "channel_down": 167} {
		check([]string{cmd}, cmd, fmt.Sprintf("shell\ninput keyevent %d", key), "status", false)
	}
	check([]string{"chapter_prev"}, "chapter_prev", "shell\ninput keyevent KEYCODE_MEDIA_PREV_CHAPTER", "status", false)
	check([]string{"chapter_next"}, "chapter_next", "shell\ninput keyevent KEYCODE_MEDIA_NEXT_CHAPTER", "status", false)
	check([]string{"skip_30"}, "skip_30", "shell\ninput keyevent KEYCODE_MEDIA_PEEK_CHAPTER", "status", false)
	check([]string{"epg"}, "epg", "shell\nam start -a android.intent.action.VIEW -d livetv://showEpg -p com.amazon.tv.livetv", "status", false)
	for n := 1; n <= 9; n++ {
		check([]string{"channel", fmt.Sprint(n)}, "channel", fmt.Sprintf("shell\ninput keyevent %d", n+7), "status", false)
	}
	for alias, component := range map[string]string{"youtube": "com.amazon.firetv.youtube/dev.cobalt.app.MainActivity", "netflix": "com.netflix.ninja/.MainActivity", "live": "com.panasonic.dtv.livetv/.MainActivity", "recordings": "com.panasonic.dtv.recordinglist/.RecordingListActivity"} {
		check([]string{"launch", alias}, "launch", "shell\nam start -n "+component, "status", false)
	}
	check([]string{"search", "あ'; &/+?"}, "search", "shell\nam start -a android.intent.action.VIEW -d 'youtube://search?q=%E3%81%82%27%3B%20%26%2F%2B%3F' -p com.amazon.firetv.youtube", "status", false)
	check([]string{"home", "--after", "none"}, "home", home, "", false)
	check([]string{"--after", "inspect", "home"}, "home", home, "inspect", false)
	check([]string{"home", "--after", "ui"}, "home", home, "ui", false)
	check([]string{"home", "--after", "screenshot"}, "home", home, "screenshot", true)
}
