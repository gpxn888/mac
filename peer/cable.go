//go:build palmios

package main

import "C"
import (
	"io"
	"net"
	"sync"
	"time"
)

var cableMu sync.Mutex
var cable *usbPipe

type usbPipe struct {
	incoming, local net.Listener
	pending         chan waitingClient
	done            chan struct{}
}

func stopCable() {
	if cable != nil {
		close(cable.done)
		cable.local.Close()
		cable.incoming.Close()
		cable = nil
	}
}
func (p *usbPipe) serve() {
	go func() {
		for {
			c, err := p.incoming.Accept()
			if err != nil {
				return
			}
			go p.join(c)
		}
	}()
	for {
		c, err := p.local.Accept()
		if err != nil {
			return
		}
		go p.offer(waitingClient{c, time.Now().Add(9 * time.Second)})
	}
}

type waitingClient struct {
	conn  net.Conn
	until time.Time
}

func (p *usbPipe) offer(local waitingClient) {
	if time.Now().Before(local.until) {
		select {
		case p.pending <- local:
			return
		case <-p.done:
		case <-time.After(time.Until(local.until)):
		}
	}
	local.conn.Close()
}

func (p *usbPipe) join(wire net.Conn) {
	defer wire.Close()
	// Before PDUSB1 the Mac sends nothing. Observe EOF while waiting, so a
	// stale usbmux socket cannot take the next URLSession connection.
	probe := make(chan error, 1)
	go func() {
		var b [1]byte
		_, err := wire.Read(b[:])
		probe <- err
	}()
	select {
	case <-p.done:
		return
	case <-probe:
		return
	case <-time.After(15 * time.Second):
		return
	case pending := <-p.pending:
		wire.SetReadDeadline(time.Now())
		err, ok := (<-probe).(net.Error)
		if !ok || !err.Timeout() {
			go p.offer(pending)
			return
		}
		wire.SetReadDeadline(time.Time{})
		wire.SetWriteDeadline(time.Now().Add(2 * time.Second))
		if _, err := wire.Write([]byte("PDUSB1")); err != nil {
			// No TLS bytes have been consumed from local yet.
			go p.offer(pending)
			return
		}
		wire.SetWriteDeadline(time.Time{})
		local := pending.conn
		defer local.Close()
		ended := make(chan struct{}, 2)
		go func() { io.Copy(wire, local); ended <- struct{}{} }()
		go func() { io.Copy(local, wire); ended <- struct{}{} }()
		select {
		case <-p.done:
		case <-ended:
		}
	}
}

//export PalmCable
func PalmCable() C.int {
	cableMu.Lock()
	defer cableMu.Unlock()
	stopCable()
	incoming, err := net.Listen("tcp4", "127.0.0.1:48996")
	if err != nil {
		return 0
	}
	local, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		incoming.Close()
		return 0
	}
	cable = &usbPipe{incoming, local, make(chan waitingClient), make(chan struct{})}
	go cable.serve()
	return C.int(local.Addr().(*net.TCPAddr).Port)
}

//export PalmCableStop
func PalmCableStop() {
	cableMu.Lock()
	defer cableMu.Unlock()
	stopCable()
}
