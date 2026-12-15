package firetv

import (
	"testing"
	"time"
)

// A focused surface can also represent a menu, error, or loading screen.
func TestAnonymousFocusStopsBeforeSelect(t *testing.T) {
	const xml = `<hierarchy><node package="com.netflix.ninja" class="android.view.View" focused="true"/></hierarchy>`
	plan, err := Plan([]string{"assert-focus:Demo", "select"}, "none", 0, 0, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	c := observer(t, "get-state", "device", uiProbe, xml)
	out := Result{}
	if err := plan.Execute(c, out); err == nil {
		t.Fatal("anonymous focus accepted")
	}
	steps := out["steps"].([]Result)
	if len(steps) != 1 || steps[0]["matched"] != false {
		t.Fatal(out)
	}
}

// A player container may be neither focused nor labelled. It is a structural
// observation only, and cannot establish playback or the selected profile.
func TestScanUnlabelledPlayer(t *testing.T) {
	const xml = `<hierarchy><node package="com.netflix.ninja" focused="true">
		<node resource-id="com.netflix.ninja:id/playerContainer"/>
		<node resource-id="com.netflix.ninja:id/hidden" visible-to-user="false"/>
	</node></hierarchy>`
	var ids []string
	ui, err := scanUI([]byte(xml), func(id, label string, focused bool) {
		if id != "" {
			ids = append(ids, id)
		}
	})
	if err != nil || len(ids) != 1 || ids[0] != "playerContainer" || len(ui["labels"].([]Result)) != 0 {
		t.Fatal(ids, ui, err)
	}
}

func TestForegroundPlaybackEvidence(t *testing.T) {
	const raw = `mCurrentFocus=Window{a u0 com.amazon.firetv.youtube/.MainActivity}
package=other
 active=true
 state=PlaybackState {state=3, position=1000, speed=1.0}
package=com.amazon.firetv.youtube
 active=true
 state=PlaybackState {state=3, position=0, speed=0.0}`
	out, err := status(raw)
	if err != nil {
		t.Fatal(err)
	}
	// Preserve the contradictory fields for consumers of the raw session.
	items := out["media"].([]Result)
	if len(items) != 1 || items[0]["state"] != "playing" || items[0]["position_ms"] != int64(0) || items[0]["speed"] != float64(0) {
		t.Fatal(items)
	}
}
