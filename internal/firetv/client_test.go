package firetv

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestUI(t *testing.T) {
	ui, err := parseUI([]byte(`<hierarchy><node package="p">
 <node resource-id="p:id/tv_content_title" bounds="[5,100][20,150]" text="B"/>
 <node resource-id="p:id/tv_content_date" bounds="[2,50][5,100]" text="1/1"/>
 <node resource-id="p:id/tv_content_title" bounds="[5,50][20,100]" text="A" selected="true" focused="true"/>
 <node password="true" text="hidden"/>
 <node resource-id="epgjp_layer"/><node resource-id="programs_title" content-desc="Now"/>
 </node></hierarchy>UI hierarchy dumped`))
	if err != nil {
		t.Fatal(err)
	}
	data, _ := json.Marshal(ui)
	if strings.Contains(string(data), "hidden") || ui["focus"].(Result)["text"] != "A" ||
		!reflect.DeepEqual(ui["recordings"], []Result{{"title": "A", "date": "1/1", "selected": true}, {"title": "B", "selected": false}}) ||
		!reflect.DeepEqual(ui["broadcast"], Result{"title": "Now"}) {
		t.Fatal(ui)
	}
	for _, bad := range []string{"", "<hierarchy></hierarchy>", "<hierarchy><node></hierarchy>"} {
		if _, err := parseUI([]byte(bad)); err == nil {
			t.Fatal(bad)
		}
	}
}

func TestStatus(t *testing.T) {
	raw := "mResumedActivity: ActivityRecord{x u0 player/.Main t3}\npackage=overlay\n active=false\npackage=player\n active=true\n state=PlaybackState {state=2, position=4, speed=0.0}"
	state, err := status("mCurrentFocus=Window{x u0 overlay/.Dialog}\n" + raw)
	if err != nil || state["package"] != "overlay" || len(state["media"].([]Result)) != 0 {
		t.Fatal(state, err)
	}
	state, err = status(raw)
	if err != nil || state["source"] != "activity" || state["media"].([]Result)[0]["state"] != "paused" {
		t.Fatal(state, err)
	}
}

func TestScope(t *testing.T) {
	for _, s := range []string{"", "8.8.8.8:5555", "127.0.0.1:1", "10.0.0.1:0", "172.32.0.1:5", "localhost:5555", "10.0.0.1:65536"} {
		if _, err := New(s, "fake", time.Second); err == nil {
			t.Fatal(s)
		}
	}
	c := Client{runContext: func(context.Context, ...string) ([]byte, error) { t.Fatal("unexpected adb"); return nil, nil }}
	for _, args := range [][]string{{"volume", "-1"}, {"volume", "01"}, {"volume", "4;id"}, {"volume", "999999999999"}, {"power", ""}, {"power", "reboot"}, {"delete"}, {"record"}, {"settings"}, {"channel", "13"}, {"hdmi", "5"}, {"launch", "other"}, {"search", " "}, {"select", "extra"}, {"search"}} {
		if err := c.Execute(args[0], args[1:], "none", 0, Result{}); err == nil {
			t.Fatal(args)
		}
	}
	q, err := action("search", "あ'; foo")
	if err != nil || !strings.Contains(q, "%27%3B%20foo") {
		t.Fatal(q, err)
	}
}

func TestDelivery(t *testing.T) {
	for _, tc := range []struct {
		cmd      string
		replies  []string
		want     []string
		delivery any
		success  bool
	}{
		{"connect", []string{"!offline", "connected", "device"}, []string{"get-state", "connect target", "get-state"}, nil, true},
		{"select", []string{"!unauthorized"}, []string{"get-state"}, nil, false},
		{"select", []string{"device", "!timeout: shell"}, []string{"get-state", "shell input keyevent 23"}, "unknown", false},
		{"select", []string{"device", "Error: failed"}, []string{"get-state", "shell input keyevent 23"}, "rejected", false},
		{"inspect", []string{"device", "", "", "mCurrentFocus=Window{x u0 p/.Main}"}, []string{"get-state", "exec-out uiautomator dump /dev/tty", "exec-out screencap -p", "shell " + dumpsys}, nil, false},
	} {
		var calls []string
		c := Client{target: "target", runContext: func(_ context.Context, args ...string) ([]byte, error) {
			calls = append(calls, strings.Join(args, " "))
			if len(calls) > len(tc.replies) {
				t.Fatal(calls)
			}
			r := tc.replies[len(calls)-1]
			if strings.HasPrefix(r, "!") {
				return nil, errors.New(r[1:])
			}
			return []byte(r), nil
		}}
		out := Result{}
		err := c.Execute(tc.cmd, nil, "none", 0, out)
		if (err == nil) != tc.success || out["delivery"] != tc.delivery || !reflect.DeepEqual(calls, tc.want) {
			t.Fatal(out, calls, err)
		}
		if tc.cmd == "inspect" && (out["image_error"] != "zero_bytes" || out["ui_error"] != "no_ui" || out["package"] != "p") {
			t.Fatal(out)
		}
	}
}

func TestScreenshot(t *testing.T) {
	t.Setenv("TMPDIR", t.TempDir())
	data := []byte("\x89PNG\r\n\x1a\n")
	c := Client{runContext: func(context.Context, ...string) ([]byte, error) { return data, nil }}
	if _, err := c.screenshot(); err == nil {
		t.Fatal("truncated")
	}
	data = append(data, "IEND\xaeB\x60\x82"...)
	img, err := c.screenshot()
	if err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(img["path"].(string))
	if err != nil || info.Mode().Perm() != 0600 || info.Size() != int64(len(data)) {
		t.Fatal(info, err)
	}
}
