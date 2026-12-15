package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"math"
	"os"
	"strings"
	"time"

	"github.com/nhosoya/firetv-cli/internal/firetv"
)

const usage = `Usage: firetv [options] COMMAND [ARG] [options]
  power [on|off|toggle] | volume [INDEX] | volume_up | volume_down | mute
  connect | status | apps | ui | screenshot | inspect
  home | back | up | down | left | right | select | play | pause
  play_pause | stop | rewind | fast_forward | previous | next | skip_backward | skip_forward
  tv | terrestrial | bs | cs | guide | channel 1..12 | channel_up | channel_down
  input | hdmi 1..4 | menu | info | data | captions | audio_track | blue | red | green | yellow
  launch youtube|netflix|recordings|live | search QUERY
  --target IPv4:port (FIRETV_TARGET)    --json (default)
  --after none|status|ui|screenshot|inspect (default status, power changes: none)
  --wait seconds (default 0.8)         --timeout seconds (default 15)
`

func main() { os.Exit(run(os.Args[1:], os.Stdout, os.Stderr)) }

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("firetv", flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.Usage = func() { fmt.Fprint(stderr, usage) }
	target := fs.String("target", os.Getenv("FIRETV_TARGET"), "")
	after := fs.String("after", "status", "")
	wait := fs.Float64("wait", 0.8, "")
	timeout := fs.Float64("timeout", 15, "")
	fs.Bool("json", false, "")
	// Parse each group of flags so callers can place them on either side of COMMAND.
	var positional []string
	for len(args) > 0 {
		if args[0] == "--" {
			positional = append(positional, args[1:]...)
			break
		}
		if args[0] == "--help" || args[0] == "-h" {
			fmt.Fprint(stdout, usage)
			return 0
		}
		if strings.HasPrefix(args[0], "-") && args[0] != "-" {
			n := 1
			if !strings.Contains(args[0], "=") && strings.TrimLeft(args[0], "-") != "json" && len(args) > 1 {
				n++
			}
			if err := fs.Parse(args[:n]); err != nil {
				return 2
			}
			args = args[n:]
		} else {
			positional = append(positional, args[0])
			args = args[1:]
		}
	}
	if len(positional) == 0 || len(positional) > 2 || !firetv.Known(positional[0]) || !firetv.Level(*after) {
		fs.Usage()
		return 2
	}
	cmd := positional[0]
	if cmd == "power" && len(positional) == 2 {
		// A sleep request may immediately disconnect adb.
		explicit := false
		fs.Visit(func(f *flag.Flag) {
			if f.Name == "after" {
				explicit = true
			}
		})
		if !explicit {
			*after = "none"
		}
	}
	out := firetv.Result{"ok": false, "command": cmd}
	adb := os.Getenv("FIRETV_ADB")
	if adb == "" {
		adb = "adb"
		if _, err := os.Stat("/opt/homebrew/bin/adb"); err == nil {
			adb = "/opt/homebrew/bin/adb"
		}
	}
	var err error
	switch {
	case math.IsNaN(*wait) || math.IsNaN(*timeout) || *wait < 0 || *wait > 30 || *timeout <= 0 || *timeout > 120:
		err = errors.New("invalid time limit")
	case *target == "":
		err = errors.New("Set FIRETV_TARGET or --target to the TV IPv4:port")
	default:
		var client *firetv.Client
		client, err = firetv.New(*target, adb, time.Duration(*timeout*float64(time.Second)))
		if err == nil {
			err = client.Execute(cmd, positional[1:], *after, time.Duration(*wait*float64(time.Second)), out)
		}
	}
	code := 0
	if err != nil {
		out["error"] = err.Error()
		code = 1
	} else {
		out["ok"] = true
	}
	enc := json.NewEncoder(stdout)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(out); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return code
}
