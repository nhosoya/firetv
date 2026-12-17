package firetv

import (
	"strings"
	"testing"
	"time"
)

const samplePlayback = `package:com.amazon.firetv.youtube uid:123
__AUDIO__
PlaybackActivityMonitor dump time: now
  players:
  AudioPlaybackConfiguration piid:1 type:AudioTrack u/pid:1234/5 state:started
  AudioPlaybackConfiguration piid:2 type:AudioTrack u/pid:123/6 state:started

  ducked players piids:
  AudioPlaybackConfiguration piid:3 type:AudioTrack u/pid:123/7 state:started
__APP__
mCurrentFocus=Window{x u0 com.amazon.firetv.youtube/.Main}
__MEDIA__
package=other
 active=true
 state=PlaybackState {state=3, position=123, speed=1.0}
package=com.amazon.firetv.youtube
 active=true
 state=PlaybackState {state=3, position=0, speed=1.0}
 metadata: size=1, description=架空の動画 完全版, 配信者, null
`

func TestPlaybackEstimate(t *testing.T) {
	for _, tc := range []struct {
		name, from, to string
		audio, title   any
	}{
		{"positive", "", "", 1, true},
		{"zero speed", "position=0, speed=1", "position=0, speed=0", 1, true},
		{"paused", "state=3, position=0", "state=2, position=0", 1, true},
		{"other audio and history", "123/6 state:started", "123/6 state:paused", 0, true},
		{"unknown uid", "uid:123", "uid:?", nil, true},
		{"incomplete audio", "ducked players piids:", "", nil, true},
		{"bad player", "piid:2", "piid:?", nil, true},
		{"different title", "架空の動画 完全版", "別作品, 架空の動画", 1, false},
		{"no metadata", "description=", "missing=", 1, nil},
		{"background", "youtube/.Main", "other/.Main", 1, true},
		{"unknown foreground", "mCurrentFocus", "missing", 1, true},
		{"transition", "__MEDIA__", "mResumedActivity: ActivityRecord{x u0 other/.Main}\n__MEDIA__", 1, true},
		{"no session", "package=com.amazon.firetv.youtube", "package=other", 1, nil},
		{"multiple sessions", "package=other", "package=com.amazon.firetv.youtube", 1, nil},
	} {
		t.Run(tc.name, func(t *testing.T) {
			raw := strings.Replace(samplePlayback, tc.from, tc.to, 1)
			c := observer(t, "get-state", "device", "shell "+playbackQuery, raw)
			out := Result{}
			err := c.Execute("playback", []string{"youtube:架空の動画"}, "status", 0, out)
			want := "unknown"
			if tc.name == "positive" {
				want = "likely_playing"
			}
			if err != nil || out["playback"] != want || out["audio_started"] != tc.audio || out["title_matches"] != tc.title {
				t.Fatal(out, err)
			}
			if tc.name == "zero speed" && (out["state"] != "playing" || out["speed"] != float64(0) || out["position_ms"] != int64(0)) {
				t.Fatal(out)
			}
		})
	}
}

func TestPlaybackValidation(t *testing.T) {
	for _, arg := range []string{"netflix:Demo", "youtube: ", "youtube:a\nb", "youtube:" + strings.Repeat("あ", 301), "youtube:\xff"} {
		if _, err := Plan([]string{"home", "playback:" + arg}, "none", 0, 0, time.Second); err == nil {
			t.Fatal(arg)
		}
	}
	c := observer(t)
	if err := c.Execute("playback", nil, "none", 0, Result{}); err == nil {
		t.Fatal("missing title")
	}
}
