package firetv

import (
	"bytes"
	"image"
	"image/color"
	"image/png"
	"os"
	"testing"
	"time"
)

const screenStatus = "shell " + dumpsys
const screenCapture = "exec-out screencap -p"
const appWindow = "mCurrentFocus=Window{x u0 example/.Main}"
const anonymous = `<hierarchy><node package="example" focused="true" bounds="[0,0][1920,1080]"/></hierarchy>`

func TestObserveStructured(t *testing.T) {
	for _, tc := range []struct {
		name, node string
		focus      bool
	}{
		{"label", `text="Demo" focused="true"`, true},
		{"description", `content-desc="Demo" focused="true"`, true},
		{"recordings", `resource-id="tv_content_title" text="Demo" bounds="[0,0][20,20]"`, false},
		{"broadcast", `resource-id="programs_title" text="Demo"`, false},
		{"player", `resource-id="content_title" text="Demo"`, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			// No screencap or duplicate status call should be made.
			c := observer(t, "get-state", "device", screenStatus, appWindow, uiProbe, `<hierarchy><node package="example" `+tc.node+`/></hierarchy>`)
			p, err := Plan([]string{"observe"}, "status", 0, 0, time.Second)
			if err != nil {
				t.Fatal(err)
			}
			out := Result{}
			if err = p.Execute(c, out); err != nil {
				t.Fatal(err)
			}
			obs := out["steps"].([]Result)[0]["observation"].(Result)
			if out["final_step"] != 1 || obs["method"] != "ui" || obs["ui"] == nil || obs["image"] != nil || obs["text_available"] != true || obs["focus_available"] != tc.focus {
				t.Fatal(out)
			}
		})
	}
}

func TestObserveScreenshot(t *testing.T) {
	t.Setenv("TMPDIR", t.TempDir())
	var data bytes.Buffer
	img := image.NewRGBA(image.Rect(0, 0, 2, 2))
	img.Set(1, 1, color.White)
	if err := png.Encode(&data, img); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		xml         string
		text, focus bool
	}{
		{anonymous, false, false},
		{"", false, false},
		{`<hierarchy><node text="Menu"/></hierarchy>`, true, false},
		{`<hierarchy><node resource-id="container" focused="true"/></hierarchy>`, false, true},
	} {
		c := observer(t, "get-state", "device", "shell input keyevent 3", "", screenStatus, appWindow, uiProbe, tc.xml, screenCapture, data.String())
		out := Result{}
		if err := c.Execute("home", nil, "observe", 0, out); err != nil {
			t.Fatal(err)
		}
		obs := out["observation"].(Result)
		if obs["method"] != "screenshot" || obs["text_available"] != tc.text || obs["focus_available"] != tc.focus || out["delivery"] != "sent" || !covers("observe", "screenshot", out) {
			t.Fatal(out)
		}
		if tc.xml == "" && obs["ui_error"] != "no_ui" {
			t.Fatal(obs)
		}
		file := obs["image"].(Result)["path"].(string)
		if got, err := os.ReadFile(file); err != nil || !bytes.Equal(got, data.Bytes()) {
			t.Fatal(err)
		}
	}
}

func TestObservePartialAndMissing(t *testing.T) {
	for _, xml := range []string{"", anonymous, `<hierarchy><node text="Menu"/></hierarchy>`} {
		c := observer(t, screenStatus, appWindow, uiProbe, xml, screenCapture, "")
		out := Result{}
		err := c.observe("observe", out)
		obs := out["observation"].(Result)
		if obs["image_error"] != "zero_bytes" {
			t.Fatal(out)
		}
		if obs["text_available"] == true {
			if err != nil || obs["method"] != "ui" {
				t.Fatal(out, err)
			}
		} else if err == nil || obs["method"] != "unavailable" {
			t.Fatal(out, err)
		}
	}
}

func TestObserveStandbyAndMismatch(t *testing.T) {
	c := observer(t, screenStatus, "mCurrentFocus=null", "shell dumpsys power", "mWakefulness=Asleep")
	out := Result{}
	if err := c.observe("observe", out); err != nil || out["observation"].(Result)["method"] != "standby" {
		t.Fatal(out, err)
	}
	c = observer(t, screenStatus, testActivity, uiProbe, testUI)
	out = Result{}
	if err := c.observe("observe", out); err == nil || out["warning"] == nil || out["app"] != "live" {
		t.Fatal(out, err)
	}
}

func TestObserveUniform(t *testing.T) {
	t.Setenv("TMPDIR", t.TempDir())
	img := image.NewGray(image.Rect(0, 0, 4, 3))
	for i := range img.Pix {
		img.Pix[i] = 17
	}
	var data bytes.Buffer
	if err := png.Encode(&data, img); err != nil {
		t.Fatal(err)
	}
	for _, xml := range []string{anonymous, `<hierarchy><node focused="true" resource-id="container"/></hierarchy>`, `<hierarchy><node text="Menu"/></hierarchy>`} {
		c := observer(t, screenStatus, appWindow, uiProbe, xml, screenCapture, data.String())
		out := Result{}
		err := c.observe("observe", out)
		obs := out["observation"].(Result)
		if obs["image_error"] != "uniform_image" || obs["image"] != nil {
			t.Fatal(out)
		}
		if obs["text_available"] == true {
			if err != nil || obs["method"] != "ui" {
				t.Fatal(out, err)
			}
		} else if err == nil || obs["method"] != "unavailable" {
			t.Fatal(out, err)
		}
	}
	if files, err := os.ReadDir(os.Getenv("TMPDIR")); err != nil || len(files) != 0 {
		t.Fatal(files, err)
	}
}
