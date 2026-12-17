// Command dialpoc checks one Fire TV on a trusted LAN. No discovery, token files or retries.
package main

import (
	"bufio"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"runtime"
	"strings"
	"sync"
	"time"
)

const service = "/apps/FireTVRemote"
const api = "/v1/FireTV"

type device struct {
	dial, https string
	client      *http.Client
	token       string
}

// Accept the first certificate on the trusted LAN, then pin it for this process.
func pinFirst() func(tls.ConnectionState) error {
	var mu sync.Mutex
	var pin [32]byte
	var seen bool
	return func(s tls.ConnectionState) error {
		mu.Lock()
		defer mu.Unlock()
		if len(s.PeerCertificates) == 0 {
			return errors.New("missing certificate")
		}
		hash := sha256.Sum256(s.PeerCertificates[0].Raw)
		if seen && hash != pin {
			return errors.New("certificate changed")
		}
		pin, seen = hash, true
		return nil
	}
}

func newDevice(host string) (*device, error) {
	ip, err := netip.ParseAddr(host)
	if err != nil || !ip.Is4() || !ip.IsPrivate() {
		return nil, errors.New("TV_HOST must be one private IPv4 address")
	}
	tr := &http.Transport{TLSClientConfig: &tls.Config{
		MinVersion:         tls.VersionTLS12,
		InsecureSkipVerify: true, // The TV uses a self-signed cert. VerifyConnection pins it below.
		VerifyConnection:   pinFirst(),
	}}
	return &device{
		dial:  "http://" + host + ":8009" + service,
		https: "https://" + host + ":8080" + api,
		client: &http.Client{Transport: tr, Timeout: 5 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}, nil
}

func (d *device) call(label, method, url, body string) ([]byte, int) {
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	if err != nil {
		return nil, 0
	}
	if strings.HasPrefix(url, d.https) {
		req.Header.Set("X-Api-Key", "0987654321") // shared protocol identifier
		req.Header.Set("Content-Type", "application/json; charset=utf-8")
		if d.token != "" {
			req.Header.Set("X-Client-Token", d.token)
		}
	}
	start := time.Now()
	res, err := d.client.Do(req)
	if err != nil {
		reason := "connection failed"
		var ne net.Error
		if errors.Is(err, context.DeadlineExceeded) || errors.As(err, &ne) && ne.Timeout() {
			reason = "timeout"
		}
		fmt.Println(label, reason)
		return nil, 0
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 65537))
	fmt.Printf("%s HTTP %d %dms\n", label, res.StatusCode, time.Since(start).Milliseconds())
	if err != nil || len(data) > 65536 {
		return nil, 0
	}
	return data, res.StatusCode
}

func ok(n int) bool { return n >= 200 && n < 300 }

func (d *device) probe() bool {
	data, n := d.call("DIAL", "GET", d.dial, "")
	var svc struct {
		Name  string `xml:"name"`
		State string `xml:"state"`
	}
	found := ok(n) && xml.Unmarshal(data, &svc) == nil && svc.Name == "FireTVRemote"
	if found {
		fmt.Printf("FireTVRemote=%t running=%t\n", svc.Name == "FireTVRemote", svc.State == "running")
	}
	_, code := d.call("HTTPS", "GET", d.https+"/status", "")
	return found && (code == 401 || code == 403 || ok(code))
}

// For interactive use on macOS, keep the PIN out of the terminal and shell history.
func readPIN(in *bufio.Scanner) string {
	if runtime.GOOS == "darwin" && os.Getenv("DIAL_PIN_DIALOG") == "1" {
		ctx, cancel := context.WithTimeout(context.Background(), 100*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, "/usr/bin/osascript", "-e", "activate", "-e", `text returned of (display dialog "テレビの Tvia Go PoC に表示された4桁のPINを入力してください。" default answer "" buttons {"キャンセル","認証"} default button "認証" cancel button "キャンセル" with title "Tvia Go PoC" giving up after 90)`).Output()
		if err != nil {
			return ""
		}
		return strings.TrimSpace(string(out))
	}
	if !in.Scan() {
		return ""
	}
	return in.Text()
}

func (d *device) pair(in *bufio.Scanner) bool {
	_, n := d.call("display", "POST", d.https+"/pin/display", `{"friendlyName":"Tvia Go PoC"}`)
	if !ok(n) {
		return false
	}
	fmt.Println("PIN required")
	pin := readPIN(in)
	if len(pin) != 4 || strings.Trim(pin, "0123456789") != "" {
		return false
	}
	// The TV may close the idle connection while the user enters the PIN.
	d.client.CloseIdleConnections()
	b, n := d.call("verify", "POST", d.https+"/pin/verify", `{"pin":"`+pin+`"}`)
	var reply struct{ Description string }
	if !ok(n) || json.Unmarshal(b, &reply) != nil || strings.TrimSpace(reply.Description) == "" {
		return false
	}
	d.token = reply.Description
	b, n = d.call("authenticated status", "GET", d.https+"/status", "")
	var status map[string]any
	return ok(n) && json.Unmarshal(b, &status) == nil && len(status) > 0
}

func (d *device) run(mode string, in *bufio.Scanner) bool {
	switch mode {
	case "probe":
		return d.probe()
	case "start":
		_, n := d.call("start", "POST", d.dial, "")
		return ok(n)
	case "pair", "keys":
		if !d.pair(in) {
			return false
		}
		fmt.Println("authenticated")
		if mode == "pair" {
			return true
		}
		fmt.Println("ready: left, right or quit")
		for in.Scan() {
			k := in.Text()
			if k == "quit" {
				return true
			}
			if k != "left" && k != "right" {
				return false
			}
			_, n := d.call(k, "POST", d.https+"?action=dpad_"+k, "")
			if !ok(n) {
				return false
			}
		}
		return in.Err() == nil
	}
	return false
}

func main() {
	if len(os.Args) != 2 {
		fmt.Fprintln(os.Stderr, "usage: TV_HOST=<IPv4> dialpoc probe|start|pair|keys")
		os.Exit(2)
	}
	d, err := newDevice(os.Getenv("TV_HOST"))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	if !d.run(os.Args[1], bufio.NewScanner(os.Stdin)) {
		fmt.Fprintln(os.Stderr, "stopped; no automatic retry")
		os.Exit(1)
	}
}
