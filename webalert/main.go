// PalmDesk sends directly to Apple's Web Push endpoint. Local stdin/stdout only.
package main

import (
	"crypto/ecdh"
	"encoding/base64"
	"encoding/json"
	"fmt"
	wp "github.com/SherClockHolmes/webpush-go"
	"net/http"
	"os"
	"regexp"
	"time"
)

type request struct {
	Subscription                        wp.Subscription
	Public, Private, Title, Body, Route string
}

var apple = regexp.MustCompile(`^https://web\.push\.apple\.com/[A-Za-z0-9_./=~+%-]{12,}$`)

func send(q request, client wp.HTTPClient) int {
	sub := q.Subscription
	if len(sub.Endpoint) > 2048 || !apple.MatchString(sub.Endpoint) {
		return 400
	}
	auth, err := base64.RawURLEncoding.DecodeString(sub.Keys.Auth)
	if err != nil || len(auth) != 16 {
		return 400
	}
	key, err := base64.RawURLEncoding.DecodeString(sub.Keys.P256dh)
	if err != nil {
		return 400
	}
	if _, err = ecdh.P256().NewPublicKey(key); err != nil {
		return 400
	}
	raw, _ := json.Marshal(map[string]string{"title": q.Title, "body": q.Body, "route": q.Route})
	r, err := wp.SendNotification(raw, &sub, &wp.Options{HTTPClient: client, Subscriber: "https://gpxn888.github.io/mac/", TTL: 120, Urgency: wp.UrgencyHigh, VAPIDPublicKey: q.Public, VAPIDPrivateKey: q.Private})
	if err != nil {
		return 503
	}
	defer r.Body.Close()
	return r.StatusCode
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "init" {
		secret, pub, err := wp.GenerateVAPIDKeys()
		if err != nil {
			os.Exit(1)
		}
		json.NewEncoder(os.Stdout).Encode(map[string]string{"private": secret, "public": pub})
		return
	}
	var q request
	if json.NewDecoder(os.Stdin).Decode(&q) != nil {
		os.Exit(1)
	}
	client := &http.Client{Timeout: 9 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	fmt.Println(send(q, client))
}
