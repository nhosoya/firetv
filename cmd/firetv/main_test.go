package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestErrors(t *testing.T) {
	t.Setenv("FIRETV_TARGET", "")
	t.Setenv("FIRETV_ADB", filepath.Join(t.TempDir(), "missing"))
	for _, tc := range []struct {
		args    string
		code    int
		message string
	}{
		{"status", 1, "Set FIRETV_TARGET"},
		{"--wait NaN home", 1, "invalid time limit"},
		{"home --timeout 121", 1, "invalid time limit"},
		{"home --target 127.0.0.1:1", 1, "expected private"},
		{"home --after invalid", 2, "Usage:"},
		{"shell", 2, "Usage:"},
		{"--help", 0, "Usage:"},
	} {
		var stdout, stderr bytes.Buffer
		code := run(strings.Fields(tc.args), &stdout, &stderr)
		if code != tc.code {
			t.Fatal(tc, code)
		}
		if code == 2 {
			if stdout.Len() != 0 || !strings.Contains(stderr.String(), tc.message) {
				t.Fatal(tc, stderr.String())
			}
		} else if stderr.Len() != 0 || !strings.Contains(stdout.String(), tc.message) || code == 1 && !json.Valid(stdout.Bytes()) {
			t.Fatal(tc, stdout.String())
		}
	}
}

func TestADBTimeout(t *testing.T) {
	d := t.TempDir()
	adb := filepath.Join(d, "adb")
	t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
	t.Setenv("FIRETV_ADB", adb)
	t.Setenv("TRACE", filepath.Join(d, "trace"))
	err := os.WriteFile(adb, []byte(`#!/bin/sh
echo "$3" >> "$TRACE"
if [ "$3" = get-state ]; then echo device; else exec sleep 5; fi
`), 0700)
	if err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	code := run([]string{"select", "--timeout=0.3"}, &stdout, &stderr)
	trace, err := os.ReadFile(os.Getenv("TRACE"))
	if err != nil || string(trace) != "get-state\nshell\n" || code != 1 || stderr.Len() != 0 || !strings.Contains(stdout.String(), `"delivery":"unknown"`) || !strings.Contains(stdout.String(), "timeout: shell") {
		t.Fatal(err, string(trace), code, stdout.String(), stderr.String())
	}
}

func TestPowerObservation(t *testing.T) {
	d := t.TempDir()
	adb := filepath.Join(d, "fake")
	t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
	t.Setenv("FIRETV_ADB", adb)
	err := os.WriteFile(adb, []byte(`#!/bin/sh
case "$3 $4" in
  'get-state ') echo device ;;
  'shell input keyevent 223') exit 0 ;;
  'shell dumpsys window '*) echo 'mCurrentFocus=Window{x u0 player/.Main}' ;;
  *) exit 9 ;;
esac
`), 0700)
	if err != nil {
		t.Fatal(err)
	}
	for _, explicit := range []bool{false, true} {
		args := []string{"power", "off", "--wait", "0"}
		if explicit {
			args = append(args, "--after", "status")
		}
		var stdout, stderr bytes.Buffer
		code := run(args, &stdout, &stderr)
		var out map[string]any
		if code != 0 || json.Unmarshal(stdout.Bytes(), &out) != nil || out["delivery"] != "sent" || (out["package"] == "player") != explicit {
			t.Fatal(code, stdout.String(), stderr.String())
		}
	}
}

func TestSequenceValidation(t *testing.T) {
	d := t.TempDir()
	adb := filepath.Join(d, "fake")
	t.Setenv("TRACE", filepath.Join(d, "trace"))
	t.Setenv("FIRETV_ADB", adb)
	if err := os.WriteFile(adb, []byte("#!/bin/sh\necho called >> \"$TRACE\"\nexit 1\n"), 0700); err != nil {
		t.Fatal(err)
	}
	t.Run("DryRunOrder", func(t *testing.T) {
		t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
		var stdout, stderr bytes.Buffer
		code := run([]string{"sequence", "home", "right:3", "select", "--dry-run"}, &stdout, &stderr)
		var out struct {
			DryRun bool                       `json:"dry_run"`
			Steps  []struct{ Command string } `json:"steps"`
		}
		if code != 0 || stderr.Len() != 0 || json.Unmarshal(stdout.Bytes(), &out) != nil || !out.DryRun {
			t.Fatal(code, stdout.String(), stderr.String())
		}
		var got []string
		for _, step := range out.Steps {
			got = append(got, step.Command)
		}
		if want := []string{"home", "right", "right", "right", "select"}; !slices.Equal(got, want) {
			t.Fatalf("commands = %v, want %v", got, want)
		}
	})
	for _, tc := range []struct {
		args        string
		code, steps int
	}{
		{"--dry-run sequence power:on tv channel:5 volume:3", 0, 4},
		{"sequence home wait:1 channel:13", 1, 0},
		{"sequence home --interval NaN", 1, 0},
		{"sequence", 1, 0},
		{"home --dry-run", 2, 0},
		{"sequence home --dry-run=false", 2, 0},
	} {
		t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
		if tc.code == 0 {
			t.Setenv("FIRETV_TARGET", "")
		}
		var stdout, stderr bytes.Buffer
		code := run(strings.Fields(tc.args), &stdout, &stderr)
		if code != tc.code {
			t.Fatal(tc, code, stdout.String(), stderr.String())
		}
		if code != 2 {
			var out map[string]any
			if json.Unmarshal(stdout.Bytes(), &out) != nil || stderr.Len() != 0 {
				t.Fatal(tc, stdout.String())
			}
			if code == 0 && (out["dry_run"] != true || len(out["steps"].([]any)) != tc.steps) {
				t.Fatal(out)
			}
		}
	}
	if _, err := os.Stat(os.Getenv("TRACE")); !os.IsNotExist(err) {
		t.Fatal("unexpected adb call")
	}
}

func TestTimings(t *testing.T) {
	adb := filepath.Join(t.TempDir(), "fake")
	t.Setenv("FIRETV_ADB", adb)
	t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
	if err := os.WriteFile(adb, []byte(`#!/bin/sh
case "$3 $4" in
 'get-state ') echo device ;;
 'shell input keyevent 3') exit 0 ;;
 'shell dumpsys window displays '*) echo 'mCurrentFocus=Window{x u0 example/.Main}' ;;
 *) exit 9 ;;
esac
`), 0700); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	code := run([]string{"--timings", "home", "--after", "app", "--wait", "0"}, &stdout, &stderr)
	var out map[string]any
	if code != 0 || json.Unmarshal(stdout.Bytes(), &out) != nil || out["elapsed_ms"] == nil || out["package"] != "example" || len(out["adb_calls"].([]any)) != 3 || strings.Contains(stdout.String(), "keyevent") {
		t.Fatal(code, stdout.String(), stderr.String())
	}
}

func TestConditionStopsBeforeKey(t *testing.T) {
	dir := t.TempDir()
	adb := filepath.Join(dir, "adb")
	t.Setenv("FIRETV_ADB", adb)
	t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
	t.Setenv("TRACE", filepath.Join(dir, "trace"))
	if err := os.WriteFile(adb, []byte(`#!/bin/sh
echo "$3" >> "$TRACE"
case "$3" in
get-state) echo device ;;
exec-out) echo '<hierarchy><node package="example" text="Other" focused="true"/></hierarchy>' ;;
*) exit 9 ;;
esac
`), 0700); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	code := run([]string{"sequence", "assert-focus:Kids", "select", "--after", "inspect"}, &stdout, &stderr)
	trace, err := os.ReadFile(os.Getenv("TRACE"))
	if err != nil || code != 1 || stderr.Len() != 0 || string(trace) != "get-state\nexec-out\n" || !json.Valid(stdout.Bytes()) || !strings.Contains(stdout.String(), `"reason":"mismatch"`) {
		t.Fatal(err, code, string(trace), stdout.String(), stderr.String())
	}
}

func TestPlaybackCLI(t *testing.T) {
	dir := t.TempDir()
	adb := filepath.Join(dir, "adb")
	t.Setenv("FIRETV_ADB", adb)
	t.Setenv("FIRETV_TARGET", "10.0.0.1:5555")
	t.Setenv("TRACE", filepath.Join(dir, "trace"))
	if err := os.WriteFile(adb, []byte(`#!/bin/sh
echo "$3" >> "$TRACE"
case "$4" in
  *Demo*) exit 8 ;;
  '') echo device ;;
  'pm list packages -U com.amazon.firetv.youtube;'*)
    echo 'package:com.amazon.firetv.youtube uid:456
__AUDIO__
  players:
  AudioPlaybackConfiguration piid:7 type:AudioTrack u/pid:456/9 state:started
  ducked players piids:
__APP__
mCurrentFocus=Window{x u0 com.amazon.firetv.youtube/.Main}
__MEDIA__
package=com.amazon.firetv.youtube
 active=true
 state=PlaybackState {state=3, position=647, speed=1.0}
 metadata: size=1, description=Demo, Private, null'
    exit "$FAIL" ;;
  *) exit 9 ;;
esac
`), 0700); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		title, fail, want string
		code              int
	}{
		{"Demo", "0", "likely_playing", 0},
		{"Demo; echo test", "0", "unknown", 0},
		{"Demo", "1", "unknown", 1},
	} {
		t.Setenv("FAIL", tc.fail)
		var stdout, stderr bytes.Buffer
		code := run([]string{"playback", "youtube:" + tc.title}, &stdout, &stderr)
		var out map[string]any
		if code != tc.code || stderr.Len() != 0 || json.Unmarshal(stdout.Bytes(), &out) != nil ||
			out["ok"] != (code == 0) || out["playback"] != tc.want || strings.Contains(stdout.String(), "Private") {
			t.Fatal(code, stdout.String(), stderr.String())
		}
		if code == 0 && (out["audio_started"] != float64(1) || out["speed"] != float64(1) || out["foreground_matches"] != true || out["title_matches"] != (tc.title == "Demo")) {
			t.Fatal(out)
		}
	}
	trace, err := os.ReadFile(os.Getenv("TRACE"))
	if err != nil || string(trace) != strings.Repeat("get-state\nshell\n", 3) {
		t.Fatal(string(trace), err)
	}
}
