package firetv

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net/netip"
	"os/exec"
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

func New(target, adb string, timeout time.Duration) (*Client, error) {
	addr, err := netip.ParseAddrPort(target)
	if err != nil || !addr.Addr().Is4() || !addr.Addr().IsPrivate() || addr.Port() == 0 {
		return nil, errors.New("expected private IPv4:port")
	}
	if timeout <= 0 || timeout > 120*time.Second {
		return nil, errors.New("invalid time limit")
	}
	target = addr.String()
	run := func(parent context.Context, args ...string) ([]byte, error) {
		op := args[0]
		if op != "connect" {
			args = append([]string{"-s", target}, args...)
		}
		ctx, cancel := context.WithTimeout(parent, timeout)
		defer cancel()
		cmd := exec.CommandContext(ctx, adb, args...)
		cmd.WaitDelay = time.Second
		var stderr bytes.Buffer
		cmd.Stderr = &stderr
		data, err := cmd.Output()
		if ctx.Err() != nil {
			return nil, fmt.Errorf("timeout: %s", op)
		}
		if err != nil {
			var exit *exec.ExitError
			if !errors.As(err, &exit) {
				return nil, err
			}
			msg := strings.TrimSpace(stderr.String())
			if msg == "" {
				msg = strings.TrimSpace(string(data))
			}
			if msg == "" {
				msg = "adb failed"
			}
			return nil, errors.New(tail(msg, 400))
		}
		return data, nil
	}
	return &Client{target: target, runContext: run}, nil
}

func tail(s string, n int) string {
	r := []rune(s)
	return string(r[max(0, len(r)-n):])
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
