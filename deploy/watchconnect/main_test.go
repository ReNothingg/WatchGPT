package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestRestrictions(t *testing.T) {
	digest := sha256.Sum256([]byte("correct"))
	g := gateway{digest: digest[:]}
	for _, tc := range []struct {
		host, key string
		want      int
	}{
		{"auth.openai.com:443", "", 407}, {"chatgpt.com:443", "wrong", 407}, {"api.openai.com:443", "wrong", 407},
		{"chatgpt.com:80", "correct", 403}, {"chatgpt.com.invalid:443", "correct", 403}, {"127.0.0.1:443", "correct", 403}, {"dns.redns.bid:443", "correct", 403},
	} {
		r := httptest.NewRequest("CONNECT", tc.host, nil)
		r.TLS = &tls.ConnectionState{}
		r.SetBasicAuth("watch", tc.key)
		r.Header.Set("Proxy-Authorization", r.Header.Get("Authorization"))
		w := httptest.NewRecorder()
		g.ServeHTTP(w, r)
		if w.Code != tc.want {
			t.Fatal(tc, w.Code)
		}
	}
}

func TestClientHello(t *testing.T) {
	for _, name := range []string{"chatgpt.com", "dns.redns.bid", "127.0.0.1"} {
		a, b := net.Pipe()
		b.SetDeadline(time.Now().Add(time.Second))
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		go tls.Client(a, &tls.Config{ServerName: name}).HandshakeContext(ctx)
		first := helloFor(b, b, "chatgpt.com")
		if (len(first) > 0) != (name == "chatgpt.com") {
			t.Errorf("SNI %q", name)
		}
		cancel()
		a.Close()
		b.Close()
	}
}

type transportFunc func(*http.Request) (*http.Response, error)

func (f transportFunc) RoundTrip(req *http.Request) (*http.Response, error) { return f(req) }

func TestReDNSAdmission(t *testing.T) {
	for _, tc := range []struct {
		name   string
		status int
		rcode  byte
		allow  bool
	}{
		{"allowed", 200, 0, true},
		{"revoked", 404, 0, false},
		{"refused", 200, 5, false},
		{"failure", 503, 0, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			g := gateway{host: "dns.example.com"}
			g.doh = &http.Client{Transport: transportFunc(func(r *http.Request) (*http.Response, error) {
				if r.URL.String() != "https://dns.example.com/dns-query/device" || r.Method != "POST" {
					t.Fatal("unexpected request")
				}
				q, err := io.ReadAll(r.Body)
				if err != nil || !bytes.Equal(q[12:], []byte("\x04auth\x06openai\x03com\x00\x00\x01\x00\x01")) {
					t.Fatal("unexpected question")
				}
				q[2], q[3], q[7] = 0x81, 0x80|tc.rcode, 1
				answer := append(q, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192, 0, 2, 1)
				return &http.Response{StatusCode: tc.status, Header: http.Header{"Content-Type": []string{"application/dns-message"}}, Body: io.NopCloser(bytes.NewReader(answer))}, nil
			})}
			if g.admitted(context.Background(), "device", "auth.openai.com") != tc.allow {
				t.Fatal("unexpected admission")
			}
		})
	}
}

func TestTicketSingleUse(t *testing.T) {
	g := gateway{slots: make(chan struct{}, 1)}
	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	id := g.keep(a)
	if len(id) != 48 || g.take("invalid") != nil || g.take(id) != a || g.take(id) != nil {
		t.Fatal("ticket must be unique and single use")
	}
}

func TestRelayRejectsInvalidRequests(t *testing.T) {
	digest := sha256.Sum256([]byte("correct"))
	g := gateway{digest: digest[:], slots: make(chan struct{}, 1)}
	for _, tc := range []struct {
		path, host, key string
		status          int
	}{
		{"/v1/open", "auth.openai.com", "invalid", 403},
		{"/v1/open", "other.example", "correct", 403},
		{"/v1/open", "api.openai.com", "correct", 403},
		{"/v1/send", "chatgpt.com", "correct", 410},
		{"/v1/step", "chatgpt.com", "correct", 410},
	} {
		r := httptest.NewRequest(http.MethodPost, "https://dns.example.com"+tc.path, bytes.NewReader([]byte("invalid hello")))
		r.Header.Set("X-Watch-Target", tc.host)
		r.SetBasicAuth("watch", tc.key)
		w := httptest.NewRecorder()
		g.ServeHTTP(w, r)
		if w.Code != tc.status || len(g.slots) != 0 {
			t.Fatal(tc, w.Code)
		}
	}
}
