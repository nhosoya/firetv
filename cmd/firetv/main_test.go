package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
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
