//go:build palmios

package main

import (
	"crypto/tls"
	"crypto/x509"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestRelayTLS(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("paired"))
	}))
	defer server.Close()
	f, err := newForwarder(server.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer f.stop()
	roots := x509.NewCertPool()
	client := func() *http.Client {
		return &http.Client{Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: roots}}, Timeout: 3 * time.Second}
	}
	url := "https://" + f.Addr().String()
	if _, err = client().Get(url); err == nil {
		t.Fatal("untrusted certificate accepted")
	}
	roots = x509.NewCertPool()
	roots.AddCert(server.Certificate())
	c := client()
	for i := 0; i < 2; i++ {
		r, err := c.Get(url)
		if err != nil {
			t.Fatal(err)
		}
		body, err := io.ReadAll(r.Body)
		r.Body.Close()
		if err != nil || string(body) != "paired" {
			t.Fatal(err, string(body))
		}
	}
	f.stop()
	if _, err = client().Get(url); err == nil {
		t.Fatal("listener still alive")
	}
}
