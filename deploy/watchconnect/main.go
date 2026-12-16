// watchconnect is a TLS CONNECT frontend for a co-located ReDNS server.
// The only upstream socket is ReDNS on loopback. The client's inner TLS
// handshake is forwarded intact, so OpenAI credentials stay inside that TLS.
package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const localReDNS = "127.0.0.1:443"

type gateway struct {
	relay  relay
	digest []byte
	host   string
	slots  chan struct{}
	doh    *http.Client
}

func allowed(target string) bool {
	switch target {
	case "auth.openai.com:443", "chatgpt.com:443", "api.openai.com:443":
		return true
	}
	return false
}

func (g *gateway) credential(header string) (string, bool) {
	scheme, enc, ok := strings.Cut(header, " ")
	if !ok || !strings.EqualFold(scheme, "Basic") || len(enc) > 256 {
		return "", false
	}
	b, err := base64.StdEncoding.DecodeString(enc)
	if err != nil {
		return "", false
	}
	user, key, ok := strings.Cut(string(b), ":")
	sum := sha256.Sum256([]byte(key))
	if !ok || user != "watch" || subtle.ConstantTimeCompare(g.digest, sum[:]) != 1 {
		return "", false
	}
	return key, true
}

// An authenticated DNS A query makes ReDNS enforce key revocation on every
// tunnel, including when a previously issued proxy credential is still cached.
func (g *gateway) admitted(ctx context.Context, key, name string) bool {
	q := []byte{0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		q = append(q, byte(len(label)))
		q = append(q, label...)
	}
	q = append(q, 0, 0, 1, 0, 1)
	req, err := http.NewRequestWithContext(ctx, "POST", "https://"+g.host+"/dns-query/"+url.PathEscape(key), bytes.NewReader(q))
	if err != nil {
		return false
	}
	req.Header.Set("Content-Type", "application/dns-message")
	resp, err := g.doh.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 || resp.Header.Get("Content-Type") != "application/dns-message" {
		return false
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4096))
	return err == nil && len(b) >= len(q)+16 && b[2]&0x82 == 0x80 && b[3]&15 == 0 &&
		bytes.Equal(b[4:8], []byte{0, 1, 0, 1}) && bytes.Equal(b[12:len(q)], q[12:])
}

// Read the buffered ClientHello with Go's TLS parser and suppress its alert.
// No certificate is issued and no inner TLS connection is terminated here.
type helloReader struct {
	net.Conn
	r io.Reader
}

func (c helloReader) Read(b []byte) (int, error)  { return c.r.Read(b) }
func (c helloReader) Write(b []byte) (int, error) { return len(b), nil }

func helloFor(c net.Conn, r io.Reader, host string) []byte {
	var wire bytes.Buffer
	var matches bool
	capture := io.TeeReader(io.LimitReader(r, 65536), &wire)
	parser := tls.Server(helloReader{c, capture}, &tls.Config{
		GetConfigForClient: func(h *tls.ClientHelloInfo) (*tls.Config, error) {
			matches = h.ServerName == host
			return nil, errors.New("inspection complete")
		},
	})
	_ = parser.Handshake()
	if !matches {
		return nil
	}
	return wire.Bytes()
}

func (g *gateway) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method == "POST" && r.TLS != nil && r.ProtoMajor == 1 {
		g.post(w, r)
		return
	}
	if r.Method != "CONNECT" || r.ProtoMajor != 1 || r.TLS == nil || r.Host != r.RequestURI || !allowed(r.Host) || r.ContentLength != 0 || len(r.TransferEncoding) > 0 {
		http.Error(w, "forbidden", 403)
		return
	}
	key, ok := g.credential(r.Header.Get("Proxy-Authorization"))
	if !ok {
		w.Header().Set("Proxy-Authenticate", `Basic realm="WatchGPT"`)
		http.Error(w, "authentication required", 407)
		return
	}
	select {
	case g.slots <- struct{}{}:
		defer func() { <-g.slots }()
	default:
		http.Error(w, "busy", 503)
		return
	}
	host := strings.TrimSuffix(r.Host, ":443")
	if !g.admitted(r.Context(), key, host) {
		http.Error(w, "ReDNS refused", 403)
		return
	}
	up, err := net.DialTimeout("tcp", localReDNS, 4*time.Second)
	if err != nil {
		http.Error(w, "unavailable", 502)
		return
	}
	defer up.Close()
	client, rw, err := http.NewResponseController(w).Hijack()
	if err != nil {
		return
	}
	defer client.Close()
	client.SetDeadline(time.Now().Add(12 * time.Second))
	if _, err = io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n"); err != nil {
		return
	}
	first := helloFor(client, rw.Reader, host)
	if first == nil {
		return
	}
	end := time.Now().Add(time.Hour)
	client.SetDeadline(end)
	up.SetDeadline(end)
	if _, err = up.Write(first); err != nil {
		return
	}
	log.Printf("connected %s", host)
	go func() {
		_, _ = io.Copy(up, rw.Reader)
		_ = up.(*net.TCPConn).CloseWrite()
	}()
	_, _ = io.Copy(client, up)
}

func main() {
	dir := os.Getenv("CREDENTIALS_DIRECTORY")
	b, err := os.ReadFile(filepath.Join(dir, "watch.sha256"))
	if err != nil {
		log.Fatal(err)
	}
	digest, err := hex.DecodeString(strings.TrimSpace(string(b)))
	if err != nil || len(digest) != 32 {
		log.Fatal("invalid digest")
	}
	host := os.Getenv("REDNS_HOST")
	if host == "" {
		log.Fatal("missing host")
	}
	transport := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 4 * time.Second}).DialContext(ctx, "tcp", localReDNS)
	}}
	g := &gateway{relay{}, digest, host, make(chan struct{}, 24), &http.Client{Transport: transport, Timeout: 6 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
	proto := new(http.Protocols)
	proto.SetHTTP1(true)
	srv := &http.Server{Addr: ":8443", Handler: g, Protocols: proto,
		TLSConfig:      &tls.Config{MinVersion: tls.VersionTLS12},
		MaxHeaderBytes: 8192, ReadHeaderTimeout: 10 * time.Second, WriteTimeout: 12 * time.Second, IdleTimeout: 15 * time.Second}
	pem := filepath.Join(dir, "redns.pem")
	log.Fatal(srv.ListenAndServeTLS(pem, pem))
}
