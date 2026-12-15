package firetv

import (
	"fmt"
	"strings"
	"testing"
)

func TestRemoteKeys(t *testing.T) {
	for input, code := range map[string]int{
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
			c := Client{run: func(argv ...string) ([]byte, error) {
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
