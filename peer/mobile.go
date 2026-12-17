//go:build palmios

package main

/*
#include <stdlib.h>
*/
import "C"
import (
	"encoding/json"
	"github.com/pion/ice/v4"
	rtc "github.com/pion/webrtc/v4"
	"net"
	"sync"
	"time"
)

// Serialized by the iOS transport queue. Never use the CLI process exit path.
var mobile struct {
	sync.Mutex
	pc       *rtc.PeerConnection
	listener net.Listener
	ready    chan struct{}
}

func closeMobile() {
	if mobile.listener != nil {
		mobile.listener.Close()
		mobile.listener = nil
	}
	if mobile.pc != nil {
		mobile.pc.Close()
		mobile.pc = nil
	}
}

//export PalmStop
func PalmStop() {
	mobile.Lock()
	defer mobile.Unlock()
	closeMobile()
}

//export PalmOffer
func PalmOffer(host *C.char) *C.char {
	mobile.Lock()
	defer mobile.Unlock()
	closeMobile()
	ip, err := net.ResolveIPAddr("ip4", C.GoString(host))
	if err != nil {
		return nil
	}
	var se rtc.SettingEngine
	se.SetNetworkTypes([]rtc.NetworkType{rtc.NetworkTypeUDP4})
	se.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	se.SetSTUNGatherTimeout(1800 * time.Millisecond)
	se.SetICETimeouts(6*time.Second, 12*time.Second, 2*time.Second)
	se.DetachDataChannels()
	se.EnableDataChannelBlockWrite(true)
	pc, err := rtc.NewAPI(rtc.WithSettingEngine(se)).NewPeerConnection(rtc.Configuration{
		ICEServers: []rtc.ICEServer{{URLs: []string{"stun:" + ip.String() + ":18996"}}},
	})
	if err != nil {
		return nil
	}
	mobile.pc = pc
	hello, err := pc.CreateDataChannel("ready", nil)
	if err != nil {
		closeMobile()
		return nil
	}
	ready := make(chan struct{}, 1)
	mobile.ready = ready
	hello.OnOpen(func() {
		if _, err := hello.Detach(); err == nil {
			ready <- struct{}{}
		}
	})
	offer, err := pc.CreateOffer(nil)
	complete := rtc.GatheringCompletePromise(pc)
	if err != nil || pc.SetLocalDescription(offer) != nil {
		closeMobile()
		return nil
	}
	select {
	case <-complete:
	case <-time.After(4 * time.Second):
		closeMobile()
		return nil
	}
	data, err := json.Marshal(pc.LocalDescription())
	if err != nil {
		closeMobile()
		return nil
	}
	return C.CString(string(data))
}

//export PalmAnswer
func PalmAnswer(raw *C.char) C.int {
	mobile.Lock()
	defer mobile.Unlock()
	pc := mobile.pc
	var answer rtc.SessionDescription
	if pc == nil || json.Unmarshal([]byte(C.GoString(raw)), &answer) != nil || pc.SetRemoteDescription(answer) != nil {
		closeMobile()
		return 0
	}
	select {
	case <-mobile.ready:
	case <-time.After(7 * time.Second):
		closeMobile()
		return 0
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		closeMobile()
		return 0
	}
	mobile.listener = l
	pc.OnConnectionStateChange(func(s rtc.PeerConnectionState) {
		if s == rtc.PeerConnectionStateFailed || s == rtc.PeerConnectionStateClosed {
			l.Close()
		}
	})
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			dc, err := pc.CreateDataChannel("tls", nil)
			if err != nil {
				c.Close()
				continue
			}
			attach(dc, c, 0)
		}
	}()
	return C.int(l.Addr().(*net.TCPAddr).Port)
}
