package firetv

import "testing"

func TestValidateHTTPS(t *testing.T) {
	for _, tc := range []struct {
		token, expected string
		valid           bool
	}{
		{"right", "input keyevent 22", true},
		{"launch:netflix", "am start -n com.netflix.ninja/.MainActivity", true},
		{"launch:netflix", "am start -n com.netflix.ninja/.Other", false},
		{"right", "input keyevent 21", false},
		{"right:1", "input keyevent 22", false},
		{"right:2", "input keyevent 22", false},
		{"power:on", "input keyevent 224", false},
		{"launch:silk", "am start -n com.amazon.cloud9/.browsing.BrowserActivity", false},
		{"app", "", false},
		{"right\x00", "input keyevent 22", false},
		{"right", "input keyevent 22; echo bad", false},
	} {
		if ValidateHTTPS(tc.token, tc.expected) != tc.valid {
			t.Errorf("unexpected validation for %q with %q", tc.token, tc.expected)
		}
	}
}
