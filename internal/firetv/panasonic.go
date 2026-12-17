package firetv

import (
	"regexp"
	"sort"
	"strconv"
	"strings"
)

var recordingCommands = map[string]string{
	"skip_30":      "input keyevent KEYCODE_MEDIA_PEEK_CHAPTER",
	"chapter_prev": "input keyevent KEYCODE_MEDIA_PREV_CHAPTER",
	"chapter_next": "input keyevent KEYCODE_MEDIA_NEXT_CHAPTER",
}

var panasonicApps = map[string]string{
	"myviera":    "com.panasonic.dtv.market.myviera/.MainActivity",
	"recordings": "com.panasonic.dtv.recordinglist/.RecordingListActivity",
	"live":       "com.panasonic.dtv.livetv/.MainActivity",
}

var topPattern = regexp.MustCompile(`^\[-?\d+,(-?\d+)\]`)

type vieraUI struct {
	rows   map[int]Result
	values map[string]string
}

func (v vieraUI) add(id, label, bounds string, selected bool) {
	v.values[id] = label
	switch id {
	case "tv_content_channel_name", "tv_content_title", "tv_content_date", "tv_content_num":
		m := topPattern.FindStringSubmatch(bounds)
		if m == nil {
			return
		}
		top, err := strconv.Atoi(m[1])
		if err != nil {
			return
		}
		if v.rows[top] == nil {
			v.rows[top] = Result{}
		}
		v.rows[top][strings.TrimPrefix(id, "tv_content_")] = label
		if id == "tv_content_title" {
			v.rows[top]["selected"] = selected
		}
	}
}

func (v vieraUI) fill(ui Result) {
	tops := []int{}
	for top, row := range v.rows {
		if row["title"] != nil {
			tops = append(tops, top)
		}
	}
	sort.Ints(tops)
	rows := []Result{}
	for _, top := range tops {
		rows = append(rows, v.rows[top])
	}
	ui["recordings"] = rows
	broadcast := Result{}
	for key, id := range map[string]string{
		"station": "channels_display_name", "channel": "channels_display_number", "band": "channels_type",
		"number": "assigned_remote_control_key_number", "title": "programs_title", "upcoming": "programs_title_watch_next_programs",
		"start": "programs_start_time_utc_millis", "end": "programs_end_time_utc_millis",
	} {
		if val := v.values[id]; val != "" {
			broadcast[key] = val
		}
	}
	ui["broadcast"] = broadcast
	player := Result{}
	for _, id := range []string{"content_title", "time_text", "duration_time_text"} {
		if val := v.values[id]; val != "" {
			player[id] = val
		}
	}
	ui["player"] = player
}

func structuredUI(ui Result) bool {
	return len(ui["recordings"].([]Result)) > 0 || len(ui["broadcast"].(Result)) > 0 || len(ui["player"].(Result)) > 0
}
