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

func readVolume(reply []byte, out Result) error {
	m := volumeReport.FindSubmatch(reply)
	if m == nil {
		return errors.New("volume unknown")
	}
	var values [3]int
	for i, v := range m[1:] {
		n, err := strconv.ParseUint(string(v), 10, 31)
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
		return readVolume(reply, out)
	}
	reply, err := c.run("shell", "dumpsys power")
	if err != nil {
		return err
	}
	m := wakefulness.FindSubmatch(reply)
	if m == nil {
		return errors.New("power state unknown")
	}
	out["power"] = strings.ToLower(string(m[1]))
	return nil
}
