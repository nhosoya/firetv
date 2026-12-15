package firetv

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"
)

func parseCondition(cmd, arg string) (step, error) {
	_, kind, _ := strings.Cut(cmd, "-")
	if strings.TrimSpace(arg) == "" || !utf8.ValidString(arg) || utf8.RuneCountInString(arg) > 300 {
		return step{}, errors.New("condition requires 1..300 characters")
	}
	if kind == "app" && aliases()[arg] == "" {
		return step{}, errors.New("unknown app alias")
	}
	return step{cmd: cmd, arg: arg, condition: kind}, nil
}

// One deadline covers all observations, including time spent inside adb.
func (c *Client) checkCondition(op step, timeout time.Duration, out Result) error {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	out["matched"] = false
	out["attempts"] = 0
	for attempt := 1; ctx.Err() == nil; attempt++ {
		out["attempts"] = attempt
		matched, err := c.probe(ctx, op, out)
		if ctx.Err() != nil {
			break
		}
		if err != nil {
			out["reason"] = "observation_error"
			return err
		}
		if matched {
			out["matched"] = true
			return nil
		}
		if strings.HasPrefix(op.cmd, "assert-") {
			out["reason"] = "mismatch"
			return fmt.Errorf("%s: condition not met", op.cmd)
		}
		select {
		case <-ctx.Done():
		case <-time.After(200 * time.Millisecond):
		}
	}
	out["reason"] = "timeout"
	return fmt.Errorf("timeout: %s", op.cmd)
}

func (c *Client) probe(ctx context.Context, op step, out Result) (bool, error) {
	if op.condition == "app" {
		raw, err := c.runContext(ctx, "shell", appQuery)
		if err != nil {
			return false, err
		}
		state, err := status(string(raw))
		// The foreground may briefly disappear while switching apps.
		out["package"], out["activity"], out["source"] = state["package"], state["activity"], state["source"]
		if err != nil {
			return false, nil
		}
		pkg, _, _ := strings.Cut(aliases()[op.arg], "/")
		return state["package"] == pkg, nil
	}
	raw, err := c.runContext(ctx, "exec-out", "uiautomator", "dump", "/dev/tty")
	if err != nil {
		return false, err
	}
	matched := false
	focuses := 0
	ui, err := scanUI(raw, func(id, label string, focused bool) {
		if focused {
			focuses++
		}
		switch op.condition {
		case "text":
			matched = matched || label == op.arg
		case "focus":
			matched = matched || (focused && label == op.arg)
		case "focus-id":
			matched = matched || (focused && id == op.arg)
		}
	})
	if err != nil {
		return false, err
	}
	out["ui_package"], out["focus"], out["count"] = ui["package"], ui["focus"], ui["count"]
	if op.condition != "text" && focuses != 1 {
		return false, nil
	}
	return matched, nil
}
