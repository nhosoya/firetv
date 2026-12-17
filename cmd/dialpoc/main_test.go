package main

import (
	"bufio"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net/http"
	"slices"
	"strings"
	"testing"
)

type mock func(*http.Request) (*http.Response, error)

func (m mock) RoundTrip(r *http.Request) (*http.Response, error) { return m(r) }

func TestSession(t *testing.T) {
	t.Setenv("DIAL_PIN_DIALOG", "")
	for _, tc := range []struct {
		name, mode, input string
		want              bool
		path              []string
	}{
		{"probe", "probe", "", true, []string{service, api + "/status"}},
		{"start", "start", "", true, []string{service}},
		{"bad input", "keys", "12x4\nright\n", false, []string{api + "/pin/display"}},
		{"rejected", "keys", "1111\nright\n", false, []string{api + "/pin/display", api + "/pin/verify"}},
		{"bad status", "keys", "0123\nright\n", false, []string{api + "/pin/display", api + "/pin/verify", api + "/status"}},
		{"unknown key", "keys", "0123\npower\n", false, []string{api + "/pin/display", api + "/pin/verify", api + "/status"}},
		{"keys", "keys", "0123\nright\nleft\nquit\n", true, []string{api + "/pin/display", api + "/pin/verify", api + "/status", api + "?action=dpad_right", api + "?action=dpad_left"}},
		{"failure", "keys", "0123\nright\nleft\n", false, []string{api + "/pin/display", api + "/pin/verify", api + "/status", api + "?action=dpad_right"}},
		{"redirect", "pair", "0123\n", false, []string{api + "/pin/display"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			d, err := newDevice("10.0.0.1")
			if err != nil {
				t.Fatal(err)
			}
			var got []string
			d.client.Transport = mock(func(r *http.Request) (*http.Response, error) {
				got = append(got, r.URL.RequestURI())
				body := "{}"
				n := 200
				h := http.Header{}
				wantToken := ""
				method := "POST"
				switch r.URL.Path {
				case service:
					if r.Header.Get("X-Api-Key") != "" || r.URL.Scheme != "http" {
						t.Fatal("unexpected DIAL headers or scheme")
					}
					if tc.mode == "probe" {
						method = "GET"
					}
					body = `<service xmlns="urn:dial-multiscreen-org:schemas:dial"><name>FireTVRemote</name><state>stopped</state></service>`
				case api + "/pin/display":
					if tc.name == "redirect" {
						n = 307
						h.Set("Location", "https://example.invalid/")
					}
				case api + "/pin/verify":
					data, _ := io.ReadAll(r.Body)
					if tc.name == "rejected" {
						body = `{"description":""}`
					} else {
						if string(data) != `{"pin":"0123"}` {
							t.Fatal("invalid PIN encoding")
						}
						body = `{"description":"test-token"}`
					}
				case api + "/status":
					method = "GET"
					if tc.mode == "probe" {
						n = 403
					} else {
						wantToken = "test-token"
						body = `{"osVersion":"test"}`
						if tc.name == "bad status" {
							n = 403
						}
					}
				case api:
					wantToken = "test-token"
					if tc.name == "failure" {
						n = 500
					}
				}
				if r.URL.Path != service && (r.URL.Scheme != "https" || r.Header.Get("X-Api-Key") == "") {
					t.Fatal("unexpected API transport")
				}
				if r.Method != method || r.Header.Get("X-Client-Token") != wantToken {
					t.Fatal("wrong method or token")
				}
				return &http.Response{StatusCode: n, Header: h, Body: io.NopCloser(strings.NewReader(body))}, nil
			})
			if d.run(tc.mode, bufio.NewScanner(strings.NewReader(tc.input))) != tc.want || !slices.Equal(got, tc.path) {
				t.Fatalf("unexpected sequence %v", got)
			}
		})
	}
}

func TestTargetAndPinning(t *testing.T) {
	for _, host := range []string{"", "localhost", "127.0.0.1", "192.0.2.3", "10.0.0.1:8080"} {
		if _, err := newDevice(host); err == nil {
			t.Fatal("accepted invalid target")
		}
	}
	verify := pinFirst()
	a := tls.ConnectionState{PeerCertificates: []*x509.Certificate{{Raw: []byte("first")}}}
	b := tls.ConnectionState{PeerCertificates: []*x509.Certificate{{Raw: []byte("other")}}}
	if verify(tls.ConnectionState{}) == nil || verify(a) != nil || verify(a) != nil || verify(b) == nil {
		t.Fatal("certificate pinning")
	}
}
