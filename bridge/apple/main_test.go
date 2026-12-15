//go:build cgo

package main

import (
	"context"
	"testing"
	"time"
)

// This exercises the same mailbox used by the Swift adapter, without ADB.
func TestStopPendingRequest(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	j := &job{ctx: ctx, cancel: cancel}
	done := make(chan error, 1)
	go func() { _, err := j.run(context.Background(), "get-state"); done <- err }()
	deadline := time.After(2 * time.Second)
	for {
		j.mu.Lock()
		pending := j.current != nil
		j.mu.Unlock()
		if pending {
			break
		}
		select {
		case <-deadline:
			t.Fatal("no pending request")
		case <-time.After(time.Millisecond):
		}
	}
	cancel()
	select {
	case err := <-done:
		if err != context.Canceled {
			t.Fatal(err)
		}
	case <-deadline:
		t.Fatal("blocked after cancel")
	}
	if _, err := j.run(context.Background(), "get-state"); err != context.Canceled {
		t.Fatal(err)
	}
}
