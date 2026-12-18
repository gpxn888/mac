//go:build palmios

package main

import "C"
import (
	"context"
	"io"
	"net"
	"sync"
	"time"
)

// Only forwards ciphertext. URLSession still authenticates the paired Mac
// and terminates TLS, using the same loopback endpoint as USB and WebRTC.
type forwarder struct {
	net.Listener
	ctx    context.Context
	cancel context.CancelFunc
}

func newForwarder(target string) (*forwarder, error) {
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	f := &forwarder{l, ctx, cancel}
	go func() {
		slots := make(chan struct{}, 10)
		for {
			local, err := l.Accept()
			if err != nil {
				return
			}
			select {
			case slots <- struct{}{}:
				go func() {
					defer func() { <-slots }()
					f.pipe(local, target)
				}()
			default:
				local.Close()
			}
		}
	}()
	return f, nil
}
func (f *forwarder) stop() { f.cancel(); f.Close() }
func (f *forwarder) pipe(local net.Conn, target string) {
	defer local.Close()
	d := net.Dialer{Timeout: 12 * time.Second}
	remote, err := d.DialContext(f.ctx, "tcp", target)
	if err != nil {
		return
	}
	defer remote.Close()
	done := make(chan struct{}, 2)
	go func() { io.Copy(remote, local); done <- struct{}{} }()
	go func() { io.Copy(local, remote); done <- struct{}{} }()
	select {
	case <-f.ctx.Done():
	case <-done:
	}
}

var relayMu sync.Mutex
var relayForwarder *forwarder

//export PalmRelayStart
func PalmRelayStart(host *C.char) C.int {
	relayMu.Lock()
	defer relayMu.Unlock()
	f, err := newForwarder(net.JoinHostPort(C.GoString(host), "18996"))
	if err != nil {
		return 0
	}
	if relayForwarder != nil {
		relayForwarder.stop()
	}
	relayForwarder = f
	return C.int(f.Addr().(*net.TCPAddr).Port)
}

//export PalmRelayStop
func PalmRelayStop(port C.int) {
	relayMu.Lock()
	defer relayMu.Unlock()
	if relayForwarder != nil && relayForwarder.Addr().(*net.TCPAddr).Port == int(port) {
		relayForwarder.stop()
		relayForwarder = nil
	}
}
