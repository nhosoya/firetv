// Package adbexec runs the CLI transport using Android platform-tools.
package adbexec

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

func New(target, adb string, timeout time.Duration) (func(context.Context, ...string) ([]byte, error), error) {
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
	return run, nil
}

func tail(s string, n int) string {
	r := []rune(s)
	return string(r[max(0, len(r)-n):])
}
