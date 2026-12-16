package main

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"io"
	"log"
	"net"
	"net/http"
	"sync"
	"time"
)

// watchOS may ignore the system proxy setting. Carry one client-side TLS
// connection over a few ordinary HTTPS requests. Tickets expire after 20s,
// are single-use, and never replace the device credential.
type pending struct {
	c     net.Conn
	timer *time.Timer
}
type relay struct {
	mu     sync.Mutex
	active map[string]pending
}

func (g *gateway) release(c net.Conn) {
	c.Close()
	<-g.slots
}
func (g *gateway) keep(c net.Conn) string {
	var nonce [24]byte
	rand.Read(nonce[:])
	id := hex.EncodeToString(nonce[:])
	g.relay.mu.Lock()
	defer g.relay.mu.Unlock()
	if g.relay.active == nil {
		g.relay.active = make(map[string]pending)
	}
	timer := time.AfterFunc(20*time.Second, func() {
		if old := g.take(id); old != nil {
			g.release(old)
		}
	})
	g.relay.active[id] = pending{c, timer}
	return id
}
func (g *gateway) take(id string) net.Conn {
	g.relay.mu.Lock()
	defer g.relay.mu.Unlock()
	p, ok := g.relay.active[id]
	if !ok {
		return nil
	}
	delete(g.relay.active, id)
	p.timer.Stop()
	return p.c
}

func (g *gateway) post(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	key, ok := g.credential(r.Header.Get("Authorization"))
	if !ok {
		http.Error(w, "denied", 403)
		return
	}
	var maxBytes int64 = 128 << 10
	if r.URL.Path == "/v1/send" {
		maxBytes = 32 << 20
	}
	b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBytes))
	if err != nil {
		http.Error(w, "invalid size", 413)
		return
	}
	var c net.Conn
	switch r.URL.Path {
	case "/v1/open":
		host := r.Header.Get("X-Watch-Target")
		if !allowed(host+":443") || len(b) == 0 {
			http.Error(w, "invalid destination", 403)
			return
		}
		select {
		case g.slots <- struct{}{}:
		default:
			http.Error(w, "busy", 503)
			return
		}
		// The parser never performs socket I/O. Only allow the requested OpenAI SNI.
		if helloFor(nil, bytes.NewReader(b), host) == nil || !g.admitted(r.Context(), key, host) {
			<-g.slots
			http.Error(w, "denied", 403)
			return
		}
		c, err = net.DialTimeout("tcp", localReDNS, 4*time.Second)
		if err != nil {
			<-g.slots
			http.Error(w, "unavailable", 502)
			return
		}
		log.Printf("relay %s", host)
	case "/v1/step", "/v1/send":
		c = g.take(r.Header.Get("X-Watch-Ticket"))
		if c == nil {
			http.Error(w, "expired", 410)
			return
		}
	default:
		http.NotFound(w, r)
		return
	}
	retained := false
	defer func() {
		if !retained {
			g.release(c)
		}
	}()
	c.SetDeadline(time.Now().Add(20 * time.Second))
	if len(b) > 0 {
		if _, err = c.Write(b); err != nil {
			http.Error(w, "upstream write", 502)
			return
		}
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	if r.URL.Path == "/v1/send" {
		c.SetDeadline(time.Now().Add(time.Hour))
		ctrl := http.NewResponseController(w)
		_ = ctrl.SetWriteDeadline(time.Now().Add(time.Hour))
		w.WriteHeader(http.StatusOK)
		if ctrl.Flush() != nil {
			return
		}
		done := make(chan struct{})
		defer close(done)
		go func() {
			select {
			case <-r.Context().Done():
				c.Close()
			case <-done:
			}
		}()
		buf := make([]byte, 32<<10)
		for {
			n, e := c.Read(buf)
			if n > 0 {
				if _, err = w.Write(buf[:n]); err != nil || ctrl.Flush() != nil {
					return
				}
			}
			if e != nil {
				return
			}
		}
	}
	// Return TLS handshake records as they arrive. The client can request
	// another flight with an empty step if a record was split by the network.
	var flight bytes.Buffer
	buf := make([]byte, 16<<10)
	for flight.Len() < 128<<10 {
		n, e := c.Read(buf)
		if n > 0 {
			flight.Write(buf[:n])
			c.SetReadDeadline(time.Now().Add(30 * time.Millisecond))
		}
		if e != nil {
			if flight.Len() == 0 {
				http.Error(w, "handshake", 502)
				return
			}
			break
		}
	}
	w.Header().Set("X-Watch-Ticket", g.keep(c))
	retained = true
	_, _ = w.Write(flight.Bytes())
}
