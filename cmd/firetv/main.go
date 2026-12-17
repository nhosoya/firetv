package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	"github.com/nhosoya/firetv/internal/adbexec"
	"github.com/nhosoya/firetv/internal/firetv"
)

const usage = `Usage: firetv [options] COMMAND [ARG] [options]
  sequence STEP... [--interval seconds] [--dry-run]
    Example: sequence power:on tv channel:5 volume:3 --dry-run
    Steps: COMMAND[:ARG] | KEY:COUNT | wait:SECONDS
    Conditions: wait-app:ALIAS | wait-text:TEXT | wait-focus:TEXT | wait-focus-id:ID
    Use assert- instead of wait- for a single check. A mismatch stops the sequence.
  power [on|off|toggle] | volume [INDEX] | volume_up | volume_down | mute
  connect | status | apps | ui | screenshot | inspect
  app | media | focus | broadcast | overview | observe
    observe: use UI data first, capture a temporary PNG when needed
  home | back | up | down | left | right | select | play | pause
  play_pause | stop | rewind | fast_forward | previous | next | skip_backward | skip_forward
  tv | terrestrial | bs | cs | satellite_4k | quick_settings | skip_30 | chapter_prev | chapter_next | guide | epg | channel 1..12 | channel_up | channel_down
  input | hdmi 1..4 | menu | info | data | captions | audio_track | blue | red | green | yellow
  launch youtube|netflix|primevideo|tver|unext|disneyplus|myviera|hulu|abema|silk|nordvpn|recordings|live
  search QUERY | resolve youtube:VIDEO_ID|netflix:TITLE_ID|netflix:watch:VIDEO_ID
  playback youtube:TITLE (read-only playback estimate)
  open youtube:VIDEO_ID|netflix:TITLE_ID|netflix:watch:VIDEO_ID (may start playback)
  --target IPv4:port (FIRETV_TARGET)    --json (default)
  --timings (ADB and total elapsed milliseconds)
  --after none|app|media|focus|broadcast|overview|observe|status|ui|screenshot|inspect (default status, power changes: none)
  --wait seconds (default 0.8)         --timeout seconds (default 15)
`

func main() { os.Exit(run(os.Args[1:], os.Stdout, os.Stderr)) }

func run(args []string, stdout, stderr io.Writer) int {
	started := time.Now()
	fs := flag.NewFlagSet("firetv", flag.ContinueOnError)
	fs.SetOutput(stderr)
	fs.Usage = func() { fmt.Fprint(stderr, usage) }
	target := fs.String("target", os.Getenv("FIRETV_TARGET"), "")
	after := fs.String("after", "status", "")
	wait := fs.Float64("wait", 0.8, "")
	timeout := fs.Float64("timeout", 15, "")
	fs.Bool("json", false, "")
	timings := fs.Bool("timings", false, "")
	dry := fs.Bool("dry-run", false, "")
	interval := fs.Float64("interval", 0.2, "")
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
			name := strings.TrimLeft(args[0], "-")
			if strings.HasPrefix(name, "dry-run=") {
				fs.Usage()
				return 2
			}
			if !strings.Contains(name, "=") && name != "json" && name != "timings" && name != "dry-run" && len(args) > 1 {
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
	if len(positional) == 0 || !firetv.Level(*after) {
		fs.Usage()
		return 2
	}
	cmd := positional[0]
	explicit := map[string]bool{}
	fs.Visit(func(f *flag.Flag) { explicit[f.Name] = true })
	if cmd != "sequence" && (len(positional) > 2 || !firetv.Known(cmd) || explicit["dry-run"] || explicit["interval"]) {
		fs.Usage()
		return 2
	}
	if cmd == "power" && len(positional) == 2 && !explicit["after"] {
		*after = "none"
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
	var plan *firetv.Sequence
	duration := func(seconds float64) time.Duration { return time.Duration(seconds * float64(time.Second)) }
	if !(*interval >= 0 && *interval <= 30 && *wait >= 0 && *wait <= 30 && *timeout > 0 && *timeout <= 120) {
		err = errors.New("invalid time limit")
	} else if cmd == "sequence" {
		plan, err = firetv.Plan(positional[1:], *after, duration(*interval), duration(*wait), duration(*timeout))
	}
	if err == nil {
		switch {
		case *dry:
			plan.Describe(out)
		case *target == "":
			err = errors.New("Set FIRETV_TARGET or --target to the TV IPv4:port")
		default:
			var client *firetv.Client
			run, runErr := adbexec.New(*target, adb, duration(*timeout))
			err = runErr
			if err == nil {
				client = firetv.NewWithRunner(*target, run)
			}
			if err == nil && *timings {
				client.Measure(out)
			}
			if err == nil && plan != nil {
				err = plan.Execute(client, out)
			} else if err == nil {
				err = client.Execute(cmd, positional[1:], *after, duration(*wait), out)
			}
		}
	}
	if *timings {
		out["elapsed_ms"] = time.Since(started).Milliseconds()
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
