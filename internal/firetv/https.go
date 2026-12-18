package firetv

import "time"

// ValidateHTTPS checks one canonical remote action without connecting to ADB.
// The Apple adapter must independently match the exact key or app component.
// Never accept repeats, arbitrary shell input, or ADB-only actions.
func ValidateHTTPS(token, expected string) bool {
	switch token {
	case "up", "down", "left", "right", "select", "back", "home", "menu",
		"volume_up", "volume_down", "mute", "play_pause", "rewind", "fast_forward",
		"launch:primevideo", "launch:netflix", "launch:tver", "launch:unext",
		"launch:hulu", "launch:abema", "launch:disneyplus", "launch:youtube":
		plan, err := Plan([]string{token}, "none", 0, 0, time.Second)
		return err == nil && len(plan.steps) == 1 && expected != "" && plan.steps[0].request == expected
	}
	return false
}
