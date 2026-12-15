package firetv

import (
	"context"
	"fmt"
	"strings"
	"testing"
)

func TestRemoteKeys(t *testing.T) {
	for input, code := range map[string]int{
		"volume_up": 24, "volume_down": 25, "mute": 164, "power on": 224, "power off": 223, "power toggle": 26,
		"terrestrial": 236, "bs": 238, "cs": 239, "channel 10": 7, "channel 11": 227, "channel 12": 228,
		"input": 178, "hdmi 1": 243, "hdmi 2": 244, "hdmi 3": 245, "hdmi 4": 246,
		"menu": 82, "info": 165, "data": 230, "captions": 175, "audio_track": 222,
		"blue": 186, "red": 183, "green": 184, "yellow": 185,
		"play_pause": 85, "stop": 86, "rewind": 89, "fast_forward": 90, "previous": 88, "next": 87,
		"skip_backward": 273, "skip_forward": 272,
	} {
		t.Run(input, func(t *testing.T) {
			args := strings.Fields(input)
			calls := 0
			c := Client{runContext: func(_ context.Context, argv ...string) ([]byte, error) {
				calls++
				if calls == 1 && strings.Join(argv, " ") == "get-state" {
					return []byte("device"), nil
				}
				if strings.Join(argv, " ") != fmt.Sprintf("shell input keyevent %d", code) {
					t.Fatal(argv)
				}
				return nil, nil
			}}
			out := Result{}
			if err := c.Execute(args[0], args[1:], "none", 0, out); err != nil || calls != 2 || out["delivery"] != "sent" {
				t.Fatal(err, calls, out)
			}
		})
	}
}

func TestControlReports(t *testing.T) {
	const report = "[V] volume is 4 in range [0..100]\n"
	for _, tc := range []struct {
		input, request, reply, delivery string
		ok                              bool
	}{
		{"power", "dumpsys power", "  mWakefulness=Awake\n", "", true},
		{"power", "dumpsys power", "mWakefulnessChanging=false", "", false},
		{"volume", "cmd media_session volume --stream 3 --get", report, "", true},
		{"volume", "cmd media_session volume --stream 3 --get", "volume is 5 in range [0..4]", "", false},
		{"volume 4", "cmd media_session volume --stream 3 --set 4 --get", report, "sent", true},
		{"volume 200", "cmd media_session volume --stream 3 --set 200 --get", "Error: invalid volume index", "rejected", false},
		{"volume 4", "cmd media_session volume --stream 3 --set 4 --get", "unrecognized", "unknown", false},
	} {
		args := strings.Fields(tc.input)
		calls := 0
		c := Client{runContext: func(_ context.Context, argv ...string) ([]byte, error) {
			calls++
			if calls == 1 && argv[0] == "get-state" {
				return []byte("device"), nil
			}
			if calls != 2 || len(argv) != 2 || argv[0] != "shell" || argv[1] != tc.request {
				t.Fatal(argv)
			}
			return []byte(tc.reply), nil
		}}
		out := Result{}
		err := c.Execute(args[0], args[1:], "none", 0, out)
		delivery, _ := out["delivery"].(string)
		if (err == nil) != tc.ok || calls != 2 || delivery != tc.delivery {
			t.Fatal(tc, err, out)
		}
		if tc.ok && args[0] == "power" && out["power"] != "awake" {
			t.Fatal(out)
		}
		if tc.ok && args[0] == "volume" && out["volume"].(Result)["current"] != 4 {
			t.Fatal(out)
		}
	}
}

func TestSilentVolume(t *testing.T) {
	for _, arg := range []string{"", "1", "2"} {
		calls := 0
		c := Client{runContext: func(_ context.Context, args ...string) ([]byte, error) {
			calls++
			switch calls {
			case 1:
				return []byte("device"), nil
			case 2:
				want := volumeCommand
				if arg != "" {
					want += " --set " + arg
				}
				if args[1] != want+" --get" {
					t.Fatal(args)
				}
				return nil, nil
			case 3:
				if args[1] != musicDump {
					t.Fatal(args)
				}
				return []byte("- STREAM_MUSIC:\n  Min: 0\n  Max: 10\n  Muted: false\n  streamVolume:1\n  Current: 2 (speaker): 9\n- STREAM_ALARM:\n"), nil
			default:
				t.Fatal("unexpected replay")
				return nil, nil
			}
		}}
		out := Result{}
		err := c.Execute("volume", strings.Fields(arg), "none", 0, out)
		if (err != nil) != (arg == "2") || calls != 3 || out["volume"].(Result)["current"] != 1 || out["volume"].(Result)["muted"] != false {
			t.Fatal(err, out)
		}
	}
}
