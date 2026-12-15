package adbexec

import (
	"testing"
	"time"
)

func TestRejectInvalidTarget(t *testing.T) {
	for _, s := range []string{"", "8.8.8.8:5555", "127.0.0.1:1", "10.0.0.1:0", "172.32.0.1:5", "localhost:5555", "10.0.0.1:65536"} {
		if _, err := New(s, "fake", time.Second); err == nil {
			t.Fatal(s)
		}
	}
}
