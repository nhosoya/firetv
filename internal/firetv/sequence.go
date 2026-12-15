package firetv

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"
)

const maxSteps = 256

type Sequence struct {
	steps                   []step
	after                   string
	interval, wait, timeout time.Duration
}

func Plan(tokens []string, after string, interval, wait, timeout time.Duration) (*Sequence, error) {
	if len(tokens) == 0 {
		return nil, errors.New("sequence requires at least one step")
	}
	if !Level(after) || interval < 0 || interval > 30*time.Second || wait < 0 || wait > 30*time.Second || timeout <= 0 || timeout > 120*time.Second {
		return nil, errors.New("invalid sequence options")
	}
	p := &Sequence{after: after, interval: interval, wait: wait, timeout: timeout}
	for i, token := range tokens {
		op, n, err := parseStep(token)
		if err != nil {
			return nil, fmt.Errorf("step %d: %w", i+1, err)
		}
		if n > maxSteps-len(p.steps) {
			return nil, fmt.Errorf("sequence exceeds %d steps", maxSteps)
		}
		for range n {
			p.steps = append(p.steps, op)
		}
	}
	return p, nil
}

func parseStep(token string) (step, int, error) {
	cmd, arg, hasArg := strings.Cut(token, ":")
	switch cmd {
	case "connect":
		return step{}, 0, errors.New("sequence connects automatically")
	case "wait":
		seconds, err := strconv.ParseFloat(arg, 64)
		if err != nil || !(seconds >= 0 && seconds <= 30) {
			return step{}, 0, errors.New("wait requires 0..30 seconds")
		}
		return step{cmd: cmd, arg: arg, delay: time.Duration(seconds * float64(time.Second))}, 1, nil
	case "wait-app":
		if _, ok := aliases()[arg]; !ok {
			return step{}, 0, errors.New("unknown app alias")
		}
		return step{cmd: cmd, arg: arg}, 1, nil
	}
	n := 1
	var args []string
	if _, key := keys[cmd]; key && hasArg {
		count, err := strconv.ParseUint(arg, 10, 16)
		if err != nil || count == 0 {
			return step{}, 0, errors.New("expected positive key repeat count")
		}
		n = int(count)
	} else if hasArg {
		args = []string{arg}
	}
	op, err := prepare(cmd, args)
	return op, n, err
}

func (p *Sequence) Describe(out Result) {
	steps := make([]Result, len(p.steps))
	for i, op := range p.steps {
		steps[i] = op.describe(i)
	}
	out["dry_run"], out["steps"], out["after"] = true, steps, p.after
	out["interval_ms"], out["wait_ms"], out["timeout_ms"] = p.interval.Milliseconds(), p.wait.Milliseconds(), p.timeout.Milliseconds()
}

func (op step) describe(i int) Result {
	r := Result{"index": i + 1, "command": op.cmd}
	if op.arg != "" {
		r["arg"] = op.arg
	}
	return r
}

func (p *Sequence) Execute(c *Client, out Result) error {
	start := time.Now()
	defer func() { out["duration_ms"] = time.Since(start).Milliseconds() }()
	results := []Result{}
	out["steps"], out["after"] = results, p.after
	if err := c.start(out); err != nil {
		return err
	}
	for i, op := range p.steps {
		if i > 0 && op.request != "" && p.steps[i-1].request != "" {
			time.Sleep(p.interval)
		}
		r := op.describe(i)
		began := time.Now()
		var err error
		switch op.cmd {
		case "wait":
			time.Sleep(op.delay)
		case "wait-app":
			err = c.waitApp(op.arg, p.timeout, r)
		default:
			err = c.perform(op, r)
		}
		r["duration_ms"], r["ok"] = time.Since(began).Milliseconds(), err == nil
		results = append(results, r)
		out["steps"] = results
		if err != nil {
			r["error"] = err.Error()
			return fmt.Errorf("step %d: %w", i+1, err)
		}
	}
	if p.after == "none" {
		return nil
	}
	last := p.steps[len(p.steps)-1]
	if covers(last.cmd, p.after, results[len(results)-1]) {
		out["final_step"] = len(results)
		return nil
	}
	if last.request != "" {
		time.Sleep(p.wait)
	}
	final := Result{}
	out["final"] = final
	began := time.Now()
	err := c.observe(p.after, final)
	final["duration_ms"], final["ok"] = time.Since(began).Milliseconds(), err == nil
	if err != nil {
		final["error"] = err.Error()
	}
	return err
}

func covers(last, after string, result Result) bool {
	if !Level(last) {
		return false
	}
	if last == after {
		return true
	}
	switch last {
	case "status", "ui", "screenshot", "inspect", "overview":
		if after == "app" || after == "status" {
			return true
		}
	}
	if (last == "ui" || last == "inspect") && result["ui"] != nil && (after == "broadcast" || after == "focus") {
		return true
	}
	if last != "inspect" {
		return false
	}
	return (after == "ui" && result["ui"] != nil) || (after == "screenshot" && result["image"] != nil)
}

func (c *Client) waitApp(alias string, timeout time.Duration, out Result) error {
	pkg, _, _ := strings.Cut(aliases()[alias], "/")
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	for ctx.Err() == nil {
		// During transitions neither grep may match. Only a transport error should stop polling.
		raw, err := c.runContext(ctx, "shell", appQuery)
		if ctx.Err() != nil {
			break
		}
		if err != nil {
			return err
		}
		if state, err := status(string(raw)); err == nil {
			out["package"] = state["package"]
			if state["package"] == pkg {
				return nil
			}
		}
		select {
		case <-ctx.Done():
		case <-time.After(200 * time.Millisecond):
		}
	}
	return fmt.Errorf("timeout waiting for %s", alias)
}
