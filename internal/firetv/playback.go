package firetv

import (
	"errors"
	"regexp"
	"strings"
)

const youtubePackage = "com.amazon.firetv.youtube"

// Keep untrusted media descriptions last. Never pass the title to the device.
// Only request the current player section, excluding the audio event log.
const playbackQuery = "pm list packages -U " + youtubePackage +
	"; echo __AUDIO__; dumpsys audio | sed -n '/PlaybackActivityMonitor dump time:/,/ducked players piids:/p'" +
	"; echo __APP__; " + foreground + "; echo __MEDIA__; dumpsys media_session"

var (
	youtubeUID  = regexp.MustCompile(`(?m)^package:` + regexp.QuoteMeta(youtubePackage) + `[ \t]+uid:([1-9][0-9]*)[ \t\r]*$`)
	audioPlayer = regexp.MustCompile(`^AudioPlaybackConfiguration piid:[0-9]+ .*?u/pid:([0-9]+)/[0-9]+ state:(\S+)`)
)

// A missing or incomplete section is different from zero started players.
func startedPlayers(packages, audio string) (int, bool) {
	ids := youtubeUID.FindAllStringSubmatch(packages, 2)
	if len(ids) != 1 {
		return 0, false
	}
	count := 0
	inPlayers := false
	for line := range strings.SplitSeq(audio, "\n") {
		line = strings.TrimSpace(line)
		if !inPlayers {
			inPlayers = line == "players:"
			continue
		}
		switch line {
		case "":
			continue
		case "ducked players piids:":
			return count, true
		}
		m := audioPlayer.FindStringSubmatch(line)
		if m == nil {
			return 0, false
		}
		if m[1] == ids[0][1] && m[2] == "started" {
			count++
		}
	}
	return 0, false
}

func (c *Client) readPlayback(title string, out Result) error {
	out["playback"] = "unknown"
	raw, err := c.run("shell", playbackQuery)
	if err != nil {
		// adb may include the tail of the dump in its error message.
		if strings.HasPrefix(err.Error(), "timeout:") {
			return errors.New("timeout: playback observation")
		}
		return errors.New("playback observation failed")
	}
	packages, rest, okAudio := strings.Cut(string(raw), "__AUDIO__")
	audio, rest, okApp := strings.Cut(rest, "__APP__")
	app, sessions, okMedia := strings.Cut(rest, "__MEDIA__")
	if !okAudio || !okApp || !okMedia {
		return errors.New("incomplete playback observation")
	}
	state, _ := status(app)
	out["package"], out["resumed"] = state["package"], state["resumed"]
	out["foreground_matches"], out["audio_started"] = nil, nil
	if state != nil {
		out["foreground_matches"] = state["package"] == youtubePackage
	}
	started, known := startedPlayers(packages, audio)
	if known {
		out["audio_started"] = started
	}

	// Never combine a title from one session with another session's speed.
	items := media(sessions, youtubePackage)
	out["active_sessions"] = len(items)
	out["title_matches"], out["state"], out["speed"], out["position_ms"] = nil, nil, nil, nil
	if len(items) != 1 {
		return nil
	}
	item := items[0]
	out["state"], out["speed"], out["position_ms"] = item["state"], item["speed"], item["position_ms"]
	if desc, ok := item["description"].(string); ok && strings.TrimSpace(desc) != "" {
		// MediaDescription may append subtitle and description after the title.
		name, _, _ := strings.Cut(desc, ", ")
		out["title_matches"] = strings.Contains(name, title) || strings.HasPrefix(desc, title)
	}
	speed, _ := item["speed"].(float64)
	if out["foreground_matches"] == true && (state["resumed"] == nil || state["resumed"] == youtubePackage) &&
		out["title_matches"] == true && item["state"] == "playing" && speed > 0 && known && started > 0 {
		out["playback"] = "likely_playing"
	}
	return nil
}
