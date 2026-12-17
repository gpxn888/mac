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
	pending         chan net.Conn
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
		go func() {
			select {
			case p.pending <- c:
				return
			case <-p.done:
			case <-time.After(7 * time.Second):
			}
			c.Close()
		}()
	}
}
func (p *usbPipe) join(wire net.Conn) {
	defer wire.Close()
	select {
	case <-p.done:
		return
	case <-time.After(15 * time.Second):
		return
	case local := <-p.pending:
		defer local.Close()
		wire.SetWriteDeadline(time.Now().Add(2 * time.Second))
		if _, err := wire.Write([]byte("PDUSB1")); err != nil {
			return
		}
		wire.SetWriteDeadline(time.Time{})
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
	cable = &usbPipe{incoming, local, make(chan net.Conn), make(chan struct{})}
	go cable.serve()
	return C.int(local.Addr().(*net.TCPAddr).Port)
}

//export PalmCableStop
func PalmCableStop() {
	cableMu.Lock()
	defer cableMu.Unlock()
	stopCable()
}
