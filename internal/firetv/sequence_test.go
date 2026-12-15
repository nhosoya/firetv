package firetv

import (
	"context"
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestInvalidPlan(t *testing.T) {
	for _, bad := range []string{"", "connect", "shell:ls", "sequence", "select:0", "right:-1", "right:256", "left:2:3", "wait:NaN", "wait:31", "wait:-1", "wait-app:no", "launch:bad", "channel:13", "volume:4;id", "power:2", "hdmi:0", "status:3", "search:"} {
		if _, err := Plan([]string{"home", bad}, "status", 0, 0, time.Second); err == nil {
			t.Fatal(bad)
		}
	}
}

func TestSequence(t *testing.T) {
	const focus = "mCurrentFocus=Window{x u0 player/.Main}"
	for _, tc := range []struct {
		tokens, after string
		calls         []string
		fail          bool
	}{
		{"power:on tv channel:5 volume:3", "status", []string{"input keyevent 224", "input keyevent 170", "input keyevent 12", "cmd media_session volume --stream 3 --set 3 --get", dumpsys}, false},
		{"right:3 wait:0 status", "status", []string{"input keyevent 22", "input keyevent 22", "input keyevent 22", dumpsys}, false},
		{"home ui back", "none", []string{"input keyevent 3", "uiautomator dump /dev/tty", dumpsys, "input keyevent 4"}, false},
		{"home select right", "inspect", []string{"input keyevent 3", "input keyevent 23"}, true},
		{"volume power", "none", []string{"cmd media_session volume --stream 3 --get", "dumpsys power"}, false},
	} {
		t.Run(tc.tokens, func(t *testing.T) {
			p, err := Plan(strings.Fields(tc.tokens), tc.after, 0, 0, time.Second)
			if err != nil {
				t.Fatal(err)
			}
			var calls []string
			c := Client{runContext: func(_ context.Context, args ...string) ([]byte, error) {
				if len(calls) == 0 {
					if args[0] != "get-state" {
						t.Fatal(args)
					}
					calls = append(calls, args[0])
					return []byte("device"), nil
				}
				call := strings.Join(args[1:], " ")
				calls = append(calls, call)
				switch call {
				case "input keyevent 23":
					return nil, errors.New("timeout: shell")
				case dumpsys:
					return []byte(focus), nil
				case "dumpsys power":
					return []byte("mWakefulness=Awake"), nil
				case "uiautomator dump /dev/tty":
					return []byte(`<hierarchy><node package="player"/></hierarchy>`), nil
				}
				if strings.HasPrefix(call, volumeCommand) {
					return []byte("volume is 3 in range [0..100]"), nil
				}
				return nil, nil
			}}
			out := Result{}
			err = p.Execute(&c, out)
			if (err != nil) != tc.fail || !reflect.DeepEqual(calls[1:], tc.calls) {
				t.Fatal(err, calls, out)
			}
			steps := out["steps"].([]Result)
			for i, r := range steps {
				if r["index"] != i+1 || r["duration_ms"] == nil || r["ok"] == nil {
					t.Fatal(r)
				}
			}
			if tc.fail && (len(steps) != 2 || steps[1]["delivery"] != "unknown" || steps[1]["error"] == nil || out["final"] != nil) {
				t.Fatal(out)
			}
			if tc.after == "status" && out["final_step"] != len(steps) && out["final"] == nil {
				t.Fatal(out)
			}
		})
	}
}

func TestWaitApp(t *testing.T) {
	for _, match := range []bool{true, false} {
		timeout := time.Second
		if !match {
			timeout = 20 * time.Millisecond
		}
		p, err := Plan([]string{"wait-app:youtube", "right"}, "none", 0, 0, timeout)
		if err != nil {
			t.Fatal(err)
		}
		calls, polls := 0, 0
		c := Client{
			runContext: func(ctx context.Context, args ...string) ([]byte, error) {
				if len(args) < 2 || !strings.HasPrefix(args[1], "dumpsys") {
					calls++
					return []byte("device"), nil
				}
				polls++
				if strings.Contains(args[1], "media_session") {
					t.Fatal(args)
				}
				if !match {
					<-ctx.Done()
					return nil, ctx.Err()
				}
				if polls == 1 {
					return []byte("mCurrentFocus=null"), nil
				}
				return []byte("mCurrentFocus=Window{x u0 com.amazon.firetv.youtube/.Main}"), nil
			}}
		out := Result{}
		err = p.Execute(&c, out)
		if match && (err != nil || calls != 2 || polls != 2) || !match && (err == nil || calls != 1) {
			t.Fatal(err, out, calls, polls)
		}
	}
}
