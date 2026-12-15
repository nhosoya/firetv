package firetv

import (
	"bytes"
	"errors"
	"maps"
	"strings"
)

// Prefer the display summary. Some Android builds only expose focus in the full dump.
const appQuery = "dumpsys window displays | grep 'mCurrentFocus=Window' || { " + foreground + "; true; }"

func (c *Client) readUI() (Result, error) {
	raw, err := c.run("exec-out", "uiautomator", "dump", "/dev/tty")
	if err != nil {
		return nil, err
	}
	return parseUI(raw)
}

func (c *Client) state(raw string, withMedia bool) (Result, error) {
	state, err := status(raw)
	if err != nil {
		// Missing focus alone is not proof of standby.
		state = Result{}
		if powerErr := c.readControl("power", state); powerErr != nil {
			return nil, errors.Join(err, powerErr)
		}
		if state["power"] != "asleep" {
			return state, err
		}
		state = standby()
	}
	if !withMedia {
		delete(state, "media")
		delete(state, "resumed")
	}
	return state, nil
}

func (c *Client) selective(level string, out Result) error {
	switch level {
	case "app":
		raw, err := c.run("shell", appQuery)
		if err != nil {
			return err
		}
		state, err := c.state(string(raw), false)
		maps.Copy(out, state)
		return err
	case "media":
		raw, err := c.run("shell", "dumpsys media_session")
		if err != nil {
			return err
		}
		out["media"] = media(string(raw), "")
		return nil
	default:
		ui, err := c.readUI()
		if err != nil {
			return err
		}
		out["ui_package"] = ui["package"]
		out[level] = ui[level]
		if level == "broadcast" && len(ui[level].(Result)) == 0 {
			out[level] = nil
		}
		return nil
	}
}

func standby() Result {
	return Result{"power": "asleep", "package": nil, "activity": nil, "source": nil, "resumed": nil, "media": []Result{}}
}

// Separate system fields from untrusted media metadata before parsing.
const overviewQuery = "dumpsys power | grep mWakefulness=; " + musicDump + "; echo __FIRETV_STATUS__; " + dumpsys

func (c *Client) overview(out Result) error {
	raw, err := c.run("shell", overviewQuery)
	if err != nil {
		return err
	}
	controls, activities, ok := bytes.Cut(raw, []byte("__FIRETV_STATUS__"))
	if !ok {
		return errors.New("incomplete overview")
	}
	powerErr := parsePower(controls, out)
	volumeErr := parseMusic(controls, out)
	if volumeErr != nil {
		// Standard Android may omit the Fire OS streamVolume field.
		volumeErr = c.readControl("volume", out)
	}
	state, stateErr := status(string(activities))
	if out["power"] == "asleep" {
		state, stateErr = standby(), nil
	}
	maps.Copy(out, state)
	out["app"] = nil
	if pkg, ok := out["package"].(string); ok {
		for alias, component := range aliases() {
			if strings.HasPrefix(component, pkg+"/") {
				out["app"] = alias
				break
			}
		}
	}
	return errors.Join(stateErr, powerErr, volumeErr)
}
