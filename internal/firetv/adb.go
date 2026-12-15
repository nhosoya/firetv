package firetv

import (
	"context"
	"errors"

	"strings"
	"time"
)

type Client struct {
	target     string
	runContext func(context.Context, ...string) ([]byte, error)
}

func (c *Client) run(args ...string) ([]byte, error) {
	return c.runContext(context.Background(), args...)
}

// NewWithRunner uses an injected ADB transport. One client executes one job at a time.
func NewWithRunner(target string, run func(context.Context, ...string) ([]byte, error)) *Client {
	return &Client{target: target, runContext: run}
}

func (c *Client) connect() error {
	state, err := c.run("get-state")
	if err == nil && strings.TrimSpace(string(state)) == "device" {
		return nil
	}
	if strings.Contains(string(state), "unauthorized") {
		return errors.New("unauthorized")
	}
	if err != nil && (strings.Contains(err.Error(), "unauthorized") || strings.HasPrefix(err.Error(), "timeout:")) {
		return err
	}
	if _, err = c.run("connect", c.target); err != nil {
		return err
	}
	state, err = c.run("get-state")
	if err != nil {
		return err
	}
	if strings.TrimSpace(string(state)) != "device" {
		return errors.New("not connected")
	}
	return nil
}

// Measure records operation names only. Arguments may contain personal data.
func (c *Client) Measure(out Result) {
	run := c.runContext
	var calls []Result
	c.runContext = func(ctx context.Context, args ...string) ([]byte, error) {
		start := time.Now()
		data, err := run(ctx, args...)
		name := args[0]
		if name == "exec-out" {
			name = args[1]
		}
		if name == "shell" {
			switch args[1] {
			case appQuery:
				name = "app"
			case overviewQuery:
				name = "overview"
			case dumpsys:
				name = "status"
			case "dumpsys media_session":
				name = "media"
			case "dumpsys power":
				name = "power"
			case musicDump:
				name = "audio"
			default:
				name = strings.Fields(args[1])[0]
			}
		}
		calls = append(calls, Result{"operation": name, "duration_ms": time.Since(start).Milliseconds(), "ok": err == nil})
		out["adb_calls"] = calls
		return data, err
	}
}
