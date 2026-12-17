package main

import (
	"bytes"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	wp "github.com/SherClockHolmes/webpush-go"
	"io"
	"net/http"
	"testing"
)

type mock struct{ t *testing.T }

func (m mock) Do(r *http.Request) (*http.Response, error) {
	data, _ := io.ReadAll(r.Body)
	if bytes.Contains(data, []byte("sample alert")) || len(data) < 100 || r.Header.Get("Content-Encoding") != "aes128gcm" || r.Header.Get("Authorization") == "" {
		m.t.Fatal("missing encryption or VAPID")
	}
	return &http.Response{StatusCode: 201, Body: http.NoBody}, nil
}
func TestWebAlert(t *testing.T) {
	var q request
	q.Private, q.Public, _ = wp.GenerateVAPIDKeys()
	q.Body = "sample alert"
	key, _ := ecdh.P256().GenerateKey(rand.Reader)
	q.Subscription.Keys.P256dh = base64.RawURLEncoding.EncodeToString(key.PublicKey().Bytes())
	q.Subscription.Keys.Auth = base64.RawURLEncoding.EncodeToString(make([]byte, 16))
	q.Subscription.Endpoint = "https://web.push.apple.com.evil.invalid/invalidreceipt"
	if send(q, mock{t}) != 400 {
		t.Fatal("unexpected destination")
	}
	q.Subscription.Endpoint = "https://web.push.apple.com/valid-test-receipt"
	if send(q, mock{t}) != 201 {
		t.Fatal("submission failed")
	}
}
