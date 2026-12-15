package firetv

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

const testActivity = "mCurrentFocus=Window{x u0 com.panasonic.dtv.livetv/.Main}"
const testAudio = "Min: 0\nMax: 10\nstreamVolume:1\nMuted: false\n"
const testUI = `<hierarchy><node package="example" focused="true" resource-id="programs_title" text="A"/></hierarchy>`

func observer(t *testing.T, replies ...string) *Client {
	t.Helper()
	return &Client{runContext: func(_ context.Context, args ...string) ([]byte, error) {
		if len(replies) < 2 || strings.Join(args, " ") != replies[0] {
			t.Fatalf("unexpected adb %q", args)
		}
		data := replies[1]
		replies = replies[2:]
		return []byte(data), nil
	}}
}

func TestStandby(t *testing.T) {
	for _, tc := range []struct{ cmd, query string }{{"app", appQuery}, {"status", dumpsys}} {
		for _, power := range []string{"Asleep", "Awake", "Invalid"} {
			c := observer(t, "shell "+tc.query, "mCurrentFocus=null", "shell dumpsys power", "mWakefulness="+power)
			out := Result{}
			err := c.observe(tc.cmd, out)
			if (err == nil) != (power == "Asleep") || err == nil && (out["power"] != "asleep" || out["package"] != nil) {
				t.Fatal(out, err)
			}
		}
	}
}

func TestOverview(t *testing.T) {
	for _, power := range []string{"Awake", "Asleep"} {
		c := observer(t, "shell "+overviewQuery, "mWakefulness="+power+"\n"+testAudio+"__FIRETV_STATUS__\n"+testActivity)
		out := Result{}
		if err := c.observe("overview", out); err != nil || out["volume"].(Result)["current"] != 1 || (out["app"] == "live") != (power == "Awake") {
			t.Fatal(err, out)
		}
	}
	c := observer(t, "shell "+overviewQuery, "mWakefulness=Awake\n__FIRETV_STATUS__\n"+testActivity,
		"shell "+volumeCommand+" --get", "volume is 3 in range [0..10]")
	out := Result{}
	if err := c.observe("overview", out); err != nil || out["volume"].(Result)["current"] != 3 {
		t.Fatal(err, out)
	}
}

func TestSelect(t *testing.T) {
	const sessions = "package=other\n active=false\npackage=player\n active=true\n metadata: description=Demo"
	const dump = "exec-out uiautomator dump /dev/tty"
	for _, tc := range []struct{ cmd, request, reply, contains, absent string }{
		{"app", "shell " + appQuery, testActivity, `"source":"window"`, "media"},
		{"media", "shell dumpsys media_session", sessions, `"description":"Demo"`, "other"},
		{"broadcast", dump, testUI, `"title":"A"`, "labels"},
		{"broadcast", dump, `<hierarchy><node/></hierarchy>`, `"broadcast":null`, "labels"},
		{"focus", dump, testUI, `"text":"A"`, "broadcast"},
	} {
		c := observer(t, "get-state", "device", tc.request, tc.reply)
		p, err := Plan([]string{tc.cmd}, tc.cmd, 0, 0, time.Second)
		if err != nil {
			t.Fatal(err)
		}
		out := Result{}
		c.Measure(out)
		if err = p.Execute(c, out); err != nil {
			t.Fatal(err)
		}
		b, _ := json.Marshal(out)
		if !strings.Contains(string(b), tc.contains) || strings.Contains(string(b), tc.absent) || out["final_step"] != 1 || len(out["adb_calls"].([]Result)) != 2 {
			t.Fatal(string(b))
		}
	}
}

func BenchmarkUI(b *testing.B) {
	data := []byte(testUI)
	for i := 0; i < b.N; i++ {
		if _, err := parseUI(data); err != nil {
			b.Fatal(err)
		}
	}
}
func BenchmarkStatus(b *testing.B) {
	for i := 0; i < b.N; i++ {
		if _, err := status(testActivity); err != nil {
			b.Fatal(err)
		}
	}
}

func TestObservationReuse(t *testing.T) {
	for _, tc := range []struct {
		last, after string
		want        bool
	}{
		{"app", "status", false}, {"media", "status", false}, {"overview", "app", true},
		{"status", "media", false}, {"ui", "focus", true}, {"inspect", "broadcast", true},
	} {
		if covers(tc.last, tc.after, Result{"ui": Result{}}) != tc.want {
			t.Fatal(tc)
		}
	}
}
