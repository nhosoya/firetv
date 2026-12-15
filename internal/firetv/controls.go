package firetv

import (
	"errors"
	"regexp"
	"strconv"
	"strings"
)

const volumeCommand = "cmd media_session volume --stream 3"

var (
	wakefulness  = regexp.MustCompile(`(?m)^[ \t]*mWakefulness=(Awake|Asleep|Dreaming|Dozing)\s*$`)
	volumeReport = regexp.MustCompile(`volume is (\d+) in range \[(\d+)\.\.(\d+)\]`)
)

func volumeAction(arg string) (string, error) {
	// Only canonical decimal indices. Android checks the actual stream range before setting.
	n, err := strconv.ParseUint(arg, 10, 31)
	if err != nil || strconv.FormatUint(n, 10) != arg {
		return "", errors.New("expected a non-negative volume index")
	}
	return volumeCommand + " --set " + arg + " --get", nil
}

// Some Fire OS builds exit successfully without printing --get results.
// Read only the music stream, never retry the volume change.
const musicDump = "dumpsys audio | sed -n '/^- STREAM_MUSIC:/,/^-/p'"

var musicField = regexp.MustCompile(`(?m)^[ \t]*(Min|Max|streamVolume|Muted):[ \t]*([0-9]+|true|false)[ \t]*\r?$`)

func (c *Client) readVolume(reply []byte, out Result) error {
	if strings.TrimSpace(string(reply)) == "" {
		data, err := c.run("shell", musicDump)
		if err != nil {
			return err
		}
		return parseMusic(data, out)
	}
	m := volumeReport.FindStringSubmatch(string(reply))
	if m == nil {
		return errors.New("volume unknown")
	}
	return volumeValues(m[1:], out)
}

func parseMusic(data []byte, out Result) error {
	fields := map[string]string{}
	for _, m := range musicField.FindAllStringSubmatch(string(data), -1) {
		fields[m[1]] = m[2]
	}
	err := volumeValues([]string{fields["streamVolume"], fields["Min"], fields["Max"]}, out)
	if err == nil && (fields["Muted"] == "true" || fields["Muted"] == "false") {
		out["volume"].(Result)["muted"] = fields["Muted"] == "true"
	}
	return err
}

func volumeValues(fields []string, out Result) error {
	var values [3]int
	for i, v := range fields {
		n, err := strconv.ParseUint(v, 10, 31)
		if err != nil {
			return errors.New("invalid volume report")
		}
		values[i] = int(n)
	}
	current, low, high := values[0], values[1], values[2]
	if low > high || current > high || current < low && current != 0 {
		return errors.New("invalid volume range")
	}
	out["volume"] = Result{"stream": 3, "current": current, "min": low, "max": high}
	return nil
}

func (c *Client) readControl(cmd string, out Result) error {
	if cmd == "volume" {
		reply, err := c.run("shell", volumeCommand+" --get")
		if err != nil {
			return err
		}
		return c.readVolume(reply, out)
	}
	reply, err := c.run("shell", "dumpsys power")
	if err != nil {
		return err
	}
	return parsePower(reply, out)
}

func parsePower(reply []byte, out Result) error {
	m := wakefulness.FindSubmatch(reply)
	if m == nil {
		return errors.New("power state unknown")
	}
	out["power"] = strings.ToLower(string(m[1]))
	return nil
}
