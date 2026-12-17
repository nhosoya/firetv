package firetv

import (
	"testing"
	"time"
)

func TestAppAliases(t *testing.T) {
	for alias, component := range map[string]string{
		"primevideo": "com.amazon.firebat/com.amazon.pyrocore.IgnitionActivity",
		"unext":      "jp.unext.fire.player/jp.co.unext.app.MainActivity",
		"disneyplus": "com.disney.disneyplus/com.bamtechmedia.dominguez.main.MainActivity",
		"myviera":    "com.panasonic.dtv.market.myviera/.MainActivity",
		"tver":       "jp.co.tver.tvapp/.tver.ui.splash.TVerSplashActivity",
		"hulu":       "jp.happyon.android/.HomeActivity",
		"abema":      "tv.abema/.components.activity.LauncherActivity",
		"silk":       "com.amazon.cloud9/.browsing.BrowserActivity",
		"nordvpn":    "com.nordvpn.android/.tv.MainActivity",
	} {
		p, err := Plan([]string{"launch:" + alias, "wait-app:" + alias, "assert-app:" + alias}, "none", 0, 0, time.Second)
		if err != nil || p.steps[0].request != "am start -n "+component {
			t.Fatal(alias, err)
		}
	}
}

func TestLinkValidation(t *testing.T) {
	for _, arg := range []string{"", "youtube:abc", "youtube:abcdefghij;", "youtube:abcDEF_1-23&", "netflix:", "netflix:0", "netflix:watch:", "netflix:watch:1;id", "netflix:1;id", "netflix:42\n", "silk:123", "https://example.com"} {
		for _, cmd := range []string{"open", "resolve"} {
			if _, err := Plan([]string{"home", cmd + ":" + arg}, "none", 0, 0, time.Second); err == nil {
				t.Fatal(cmd, arg)
			}
		}
	}
}

func TestLinkResolution(t *testing.T) {
	for _, tc := range []struct{ arg, pkg, uri string }{
		{"youtube:abcDEF_1-23", "com.amazon.firetv.youtube", "https://www.youtube.com/watch?v=abcDEF_1-23"},
		{"netflix:watch:12345678", "com.netflix.ninja", "https://www.netflix.com/watch/12345678"},
		{"netflix:12345678", "com.netflix.ninja", "https://www.netflix.com/title/12345678"},
	} {
		intent := "-a android.intent.action.VIEW -d '" + tc.uri + "' -p " + tc.pkg
		query := "shell cmd package resolve-activity --brief " + intent
		component := tc.pkg + "/.Main"
		reply := "priority=0\r\n" + component + "\r\n"
		c := observer(t, "get-state", "device", query, reply)
		out := Result{}
		if err := c.Execute("resolve", []string{tc.arg}, "status", 0, out); err != nil || out["component"] != component || out["resolved"] != true || out["delivery"] != nil {
			t.Fatal(out, err)
		}
		c = observer(t, "get-state", "device", query, reply, "shell am start "+intent, "Starting", "shell "+appQuery, "mCurrentFocus=Window{x u0 "+component+"}")
		out = Result{}
		if err := c.Execute("open", []string{tc.arg}, "app", 0, out); err != nil || out["delivery"] != "sent" || out["foreground_matches"] != true {
			t.Fatal(out, err)
		}
		for _, bad := range []string{"No activity found", "", "browser/.Main", "Error: failed\n" + component} {
			c = observer(t, "get-state", "device", query, bad)
			p, err := Plan([]string{"open:" + tc.arg, "right"}, "none", 0, 0, time.Second)
			if err != nil {
				t.Fatal(err)
			}
			out = Result{}
			if err = p.Execute(c, out); err == nil {
				t.Fatal(bad)
			}
			steps := out["steps"].([]Result)
			if len(steps) != 1 || steps[0]["delivery"] != nil || steps[0]["resolved"] != false {
				t.Fatal(out)
			}
		}
	}
}
