//go:build palmios

package main

import (
	"io"
	"net"
	"testing"
	"time"
)

func TestIdleUSBDisconnectAndReattach(t *testing.T) {
	p := &usbPipe{pending: make(chan waitingClient), done: make(chan struct{})}
	defer close(p.done)
	for i := 0; i < 20; i++ {
		stale, old := net.Pipe()
		ended := make(chan struct{})
		go func() { p.join(stale); close(ended) }()
		old.Close()
		select {
		case <-ended:
		case <-time.After(time.Second):
			t.Fatal("idle usbmux connection still waiting")
		}
		wire, mac := net.Pipe()
		phone, client := net.Pipe()
		go p.join(wire)
		go p.offer(waitingClient{phone, time.Now().Add(time.Second)})
		mac.SetDeadline(time.Now().Add(time.Second))
		client.SetDeadline(time.Now().Add(time.Second))
		var preface [6]byte
		if _, err := io.ReadFull(mac, preface[:]); err != nil || string(preface[:]) != "PDUSB1" {
			t.Fatal(err)
		}
		for _, ends := range [][2]net.Conn{{mac, client}, {client, mac}} {
			if _, err := ends[0].Write([]byte("check!")); err != nil {
				t.Fatal(err)
			}
			if _, err := io.ReadFull(ends[1], preface[:]); err != nil || string(preface[:]) != "check!" {
				t.Fatal(err)
			}
		}
		mac.Close()
		client.Close()
	}
}
