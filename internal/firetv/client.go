package firetv

import (
	"bytes"
	"errors"
	"fmt"
	"maps"
	"net/url"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

type Result map[string]any

var keys = map[string]int{
	"volume_up": 24, "volume_down": 25, "mute": 164,
	"home": 3, "back": 4, "up": 19, "down": 20, "left": 21, "right": 22, "select": 23,
	"tv": 170, "guide": 172, "channel_up": 166, "channel_down": 167,
	"terrestrial": 236, "satellite_4k": 237, "quick_settings": 176, "bs": 238, "cs": 239, "input": 178, "data": 230,
	"menu": 82, "info": 165, "captions": 175, "audio_track": 222,
	"blue": 186, "red": 183, "green": 184, "yellow": 185,
	"play": 126, "pause": 127, "play_pause": 85, "stop": 86, "rewind": 89, "fast_forward": 90,
	"previous": 88, "next": 87, "skip_backward": 273, "skip_forward": 272,
}

var apps = map[string]string{
	"youtube":    youtubePackage + "/dev.cobalt.app.MainActivity",
	"netflix":    "com.netflix.ninja/.MainActivity",
	"primevideo": "com.amazon.firebat/com.amazon.pyrocore.IgnitionActivity",
	"unext":      "jp.unext.fire.player/jp.co.unext.app.MainActivity",
	"disneyplus": "com.disney.disneyplus/com.bamtechmedia.dominguez.main.MainActivity",
	"tver":       "jp.co.tver.tvapp/.tver.ui.splash.TVerSplashActivity",
	"hulu":       "jp.happyon.android/.HomeActivity",
	"abema":      "tv.abema/.components.activity.LauncherActivity",
	"silk":       "com.amazon.cloud9/.browsing.BrowserActivity",
	"nordvpn":    "com.nordvpn.android/.tv.MainActivity",
}

func aliases() map[string]string {
	out := maps.Clone(apps)
	maps.Copy(out, panasonicApps)
	return out
}

func Known(cmd string) bool {
	if cmd != "none" && Level(cmd) {
		return true
	}
	if _, ok := recordingCommands[cmd]; ok {
		return true
	}
	_, ok := keys[cmd]
	switch cmd {
	case "power", "volume", "connect", "apps", "launch", "search", "channel", "hdmi", "open", "resolve", "playback", "epg":
		return true
	}
	return ok
}

func Level(s string) bool {
	switch s {
	case "none", "app", "media", "focus", "broadcast", "overview", "observe", "status", "ui", "screenshot", "inspect":
		return true
	}
	return false
}

func action(cmd, arg string) (string, error) {
	if code, ok := keys[cmd]; ok {
		return fmt.Sprintf("input keyevent %d", code), nil
	}
	if command, ok := recordingCommands[cmd]; ok {
		return command, nil
	}
	switch cmd {
	case "epg":
		return "am start -a android.intent.action.VIEW -d livetv://showEpg -p com.amazon.tv.livetv", nil
	case "power":
		if code, ok := map[string]int{"on": 224, "off": 223, "toggle": 26}[arg]; ok {
			return fmt.Sprintf("input keyevent %d", code), nil
		}
	case "volume":
		return volumeAction(arg)
	case "channel", "hdmi":
		codes := map[string]int{"1": 8, "2": 9, "3": 10, "4": 11, "5": 12, "6": 13, "7": 14, "8": 15, "9": 16, "10": 7, "11": 227, "12": 228}
		if cmd == "hdmi" {
			codes = map[string]int{"1": 243, "2": 244, "3": 245, "4": 246}
		}
		if code, ok := codes[arg]; ok {
			return fmt.Sprintf("input keyevent %d", code), nil
		}
	case "launch":
		if app, ok := aliases()[arg]; ok {
			return "am start -n " + app, nil
		}
	case "search":
		if strings.TrimSpace(arg) != "" && utf8.RuneCountInString(arg) <= 160 {
			q := strings.ReplaceAll(url.QueryEscape(arg), "+", "%20")
			return "am start -a android.intent.action.VIEW -d 'youtube://search?q=" + q + "' -p com.amazon.firetv.youtube", nil
		}
	}
	return "", errors.New("invalid argument")
}

const foreground = "dumpsys window | grep mCurrentFocus; dumpsys activity activities | grep mResumedActivity"
const dumpsys = foreground + "; dumpsys media_session"

func (c *Client) screenshot() (Result, error) { return c.capture(false) }

func (c *Client) capture(requireContent bool) (Result, error) {
	data, err := c.run("exec-out", "screencap", "-p")
	if err != nil {
		return nil, err
	}
	if len(data) == 0 {
		return nil, errors.New("zero_bytes")
	}
	if !bytes.HasPrefix(data, []byte("\x89PNG\r\n\x1a\n")) || !bytes.HasSuffix(data, []byte("IEND\xaeB\x60\x82")) {
		return nil, errors.New("invalid_png")
	}
	if requireContent {
		if err := checkScreenPNG(data); err != nil {
			return nil, err
		}
	}
	f, err := os.CreateTemp("", "viera-*.png")
	if err != nil {
		return nil, err
	}
	_, err = f.Write(data)
	if err = errors.Join(err, f.Close()); err != nil {
		os.Remove(f.Name())
		return nil, err
	}
	return Result{"path": f.Name(), "bytes": len(data)}, nil
}

func (c *Client) observe(level string, out Result) error {
	switch level {
	case "app", "media", "focus", "broadcast":
		return c.selective(level, out)
	case "observe":
		return c.observeScreen(out)
	case "overview":
		return c.overview(out)
	}
	if level == "ui" || level == "inspect" {
		ui, err := c.readUI()
		if err != nil {
			out["ui"], out["ui_error"] = nil, err.Error()
		} else {
			out["ui"] = ui
		}
	}
	if level == "screenshot" || level == "inspect" {
		img, err := c.screenshot()
		if err != nil {
			out["image"], out["image_error"] = nil, err.Error()
		} else {
			out["image"] = img
		}
	}
	err := c.readStatus(out)
	if ui, ok := out["ui"].(Result); ok && ui["package"] != out["package"] {
		out["warning"] = "foreground mismatch; refresh before action"
	}
	missingUI, missingImage := out["ui"] == nil, out["image"] == nil
	if err != nil ||
		(level == "ui" && missingUI) ||
		(level == "screenshot" && missingImage) ||
		(level == "inspect" && missingImage && missingUI) {
		return errors.New("observation incomplete")
	}
	return nil
}

var rejected = regexp.MustCompile(`Error:|Exception|unable to resolve|Error type`)

func (c *Client) Execute(cmd string, args []string, after string, wait time.Duration, out Result) error {
	if !Known(cmd) || !Level(after) || wait < 0 || wait > 30*time.Second {
		return errors.New("invalid options")
	}
	op, err := prepare(cmd, args)
	if err != nil {
		return err
	}
	if err = c.start(out); err != nil {
		return err
	}
	if err = c.perform(op, out); err != nil || op.request == "" {
		return err
	}
	if after == "none" {
		return nil
	}
	time.Sleep(wait)
	err = c.observe(after, out)
	if (cmd == "launch" || cmd == "open") && after != "focus" && after != "broadcast" && after != "media" {
		alias, _, _ := strings.Cut(op.arg, ":")
		pkg, _, _ := strings.Cut(aliases()[alias], "/")
		out["foreground_matches"] = out["package"] == pkg
	}
	return err
}

type step struct {
	cmd, arg, request, condition string
	intent                       string
	delay                        time.Duration
}

func prepare(cmd string, args []string) (step, error) {
	if cmd == "open" || cmd == "resolve" {
		return prepareLink(cmd, args)
	}
	if cmd == "playback" {
		if len(args) != 1 {
			return step{}, errors.New("expected youtube:TITLE")
		}
		title, ok := strings.CutPrefix(args[0], "youtube:")
		if !ok || strings.TrimSpace(title) == "" || !utf8.ValidString(title) || utf8.RuneCountInString(title) > 300 || strings.ContainsAny(title, "\r\n\x00") {
			return step{}, errors.New("expected youtube:TITLE (1..300 characters)")
		}
		return step{cmd: cmd, arg: args[0]}, nil
	}
	if !Known(cmd) {
		return step{}, errors.New("unknown command")
	}
	control := cmd == "power" || cmd == "volume"
	query := control && len(args) == 0
	needsArg := (control && !query) || cmd == "hdmi" || cmd == "channel" || cmd == "launch" || cmd == "search"
	var arg string
	if needsArg && len(args) == 1 {
		arg = args[0]
	} else if needsArg || len(args) != 0 {
		return step{}, errors.New("unexpected or missing argument")
	}

	var request string
	if !query && cmd != "connect" && cmd != "apps" && !Level(cmd) {
		var err error
		request, err = action(cmd, arg)
		if err != nil {
			return step{}, err
		}
	}

	return step{cmd: cmd, arg: arg, request: request}, nil
}

func (c *Client) start(out Result) error {
	out["target"], out["connected"] = c.target, false
	if err := c.connect(); err != nil {
		return err
	}
	out["connected"] = true

	return nil
}

func (c *Client) perform(op step, out Result) error {
	cmd := op.cmd
	if cmd == "open" || cmd == "resolve" {
		if err := c.resolveLink(op, out); err != nil || cmd == "resolve" {
			return err
		}
	}
	if (cmd == "volume" || cmd == "power") && op.request == "" {
		return c.readControl(cmd, out)
	}
	switch cmd {
	case "playback":
		return c.readPlayback(strings.TrimSpace(strings.TrimPrefix(op.arg, "youtube:")), out)
	case "connect":
		return nil
	case "apps":
		data, err := c.run("shell", "pm list packages")
		if err != nil {
			return err
		}
		names := []string{}
		for _, line := range strings.Split(string(data), "\n") {
			if name, ok := strings.CutPrefix(line, "package:"); ok {
				names = append(names, strings.TrimSuffix(name, "\r"))
			}
		}
		sort.Strings(names)
		out["apps"], out["aliases"] = names, aliases()
		return nil
	}
	if Level(cmd) {
		return c.observe(cmd, out)
	}
	out["delivery"] = "unknown"
	reply, err := c.run("shell", op.request)
	if err != nil {
		return err
	}
	if rejected.Match(reply) {
		out["delivery"] = "rejected"
		return errors.New(prefix(string(reply), 400))
	}
	if cmd == "volume" {
		if err := c.readVolume(reply, out); err != nil {
			return err
		}
		if strconv.Itoa(out["volume"].(Result)["current"].(int)) != op.arg {
			return errors.New("volume does not match requested index")
		}
	}
	out["delivery"] = "sent"
	return nil
}
