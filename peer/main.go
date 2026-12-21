// A loopback-only TLS transport over WebRTC. Signalling travels on the
// already paired connection. No URL or destination is supplied by the peer.
package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"sync"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/transport/v5"
	"github.com/pion/transport/v5/stdnet"
	rtc "github.com/pion/webrtc/v4"
)

type settings struct {
	Stun    string
	Address string
	Port    int
	Offer   *rtc.SessionDescription
}
type mobileNet struct {
	*stdnet.Net
	ip net.IP
}

func (m mobileNet) Interfaces() ([]*transport.Interface, error) {
	i := transport.NewInterface(net.Interface{Name: "mobile", Index: 1, MTU: 1400, Flags: net.FlagUp})
	i.AddAddress(&net.IPNet{IP: m.ip, Mask: net.CIDRMask(32, 32)})
	return []*transport.Interface{i}, nil
}
func check(err error) {
	if err != nil {
		os.Exit(2)
	}
}
func copyBlocks(w io.Writer, r io.Reader) {
	buf := make([]byte, 16384)
	for {
		n, e := r.Read(buf)
		if n > 0 {
			if size, err := w.Write(buf[:n]); err != nil || size != n {
				return
			}
		}
		if e != nil {
			return
		}
	}
}
func attach(dc *rtc.DataChannel, tcp net.Conn, port int) {
	var once sync.Once
	closeBoth := func() {
		once.Do(func() {
			if tcp != nil {
				tcp.Close()
			}
			dc.Close()
		})
	}
	dc.OnOpen(func() {
		rw, err := dc.Detach()
		if err != nil {
			closeBoth()
			return
		}
		if tcp == nil {
			tcp, err = net.DialTimeout("tcp4", fmt.Sprintf("127.0.0.1:%d", port), 2*time.Second)
			if err != nil {
				closeBoth()
				return
			}
		}
		go func() { copyBlocks(tcp, rw); closeBoth() }()
		go func() { copyBlocks(rw, tcp); closeBoth() }()
	})
}

// Keep ICE deadlines and data-channel backpressure identical on all clients.
// Process lifecycle and interface selection stay with the caller.
func newPeer(address, stun net.IP) (*rtc.PeerConnection, error) {
	var se rtc.SettingEngine
	se.SetNetworkTypes([]rtc.NetworkType{rtc.NetworkTypeUDP4})
	se.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	se.SetSTUNGatherTimeout(1800 * time.Millisecond)
	se.SetICETimeouts(6*time.Second, 12*time.Second, 2*time.Second)
	se.DetachDataChannels()
	se.EnableDataChannelBlockWrite(true)
	if ip := address.To4(); ip != nil {
		se.SetNet(mobileNet{&stdnet.Net{}, ip})
	}
	cfg := rtc.Configuration{}
	if ip := stun.To4(); ip != nil {
		cfg.ICEServers = []rtc.ICEServer{{URLs: []string{"stun:" + ip.String() + ":18996"}}}
	}
	return rtc.NewAPI(rtc.WithSettingEngine(se)).NewPeerConnection(cfg)
}

func readyChannel(pc *rtc.PeerConnection) (chan struct{}, error) {
	hello, err := pc.CreateDataChannel("ready", nil)
	if err != nil {
		return nil, err
	}
	ready := make(chan struct{}, 1)
	hello.OnOpen(func() {
		if _, err := hello.Detach(); err == nil {
			ready <- struct{}{}
		}
	})
	return ready, nil
}

func main() {
	in := json.NewDecoder(os.Stdin)
	out := json.NewEncoder(os.Stdout)
	var opts settings
	check(in.Decode(&opts))
	pc, err := newPeer(net.ParseIP(opts.Address), net.ParseIP(opts.Stun))
	check(err)
	pc.OnConnectionStateChange(func(s rtc.PeerConnectionState) {
		if s == rtc.PeerConnectionStateFailed || s == rtc.PeerConnectionStateClosed {
			os.Exit(0)
		}
	})
	var ready chan struct{}
	var desc rtc.SessionDescription
	if opts.Offer != nil {
		pc.OnDataChannel(func(d *rtc.DataChannel) {
			if d.Label() == "tls" {
				attach(d, nil, opts.Port)
			} else {
				d.OnOpen(func() { d.Detach() })
			}
		})
		check(pc.SetRemoteDescription(*opts.Offer))
		desc, err = pc.CreateAnswer(nil)
	} else {
		ready, err = readyChannel(pc)
		check(err)
		desc, err = pc.CreateOffer(nil)
	}
	check(err)
	gathered := rtc.GatheringCompletePromise(pc)
	check(pc.SetLocalDescription(desc))
	<-gathered
	check(out.Encode(pc.LocalDescription()))
	if opts.Offer == nil {
		var answer rtc.SessionDescription
		check(in.Decode(&answer))
		check(pc.SetRemoteDescription(answer))
	}
	go func() { io.Copy(io.Discard, os.Stdin); os.Exit(0) }()
	if opts.Offer != nil {
		select {}
	}
	select {
	case <-ready:
	case <-time.After(7 * time.Second):
		return
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	check(err)
	check(out.Encode(l.Addr().(*net.TCPAddr).Port))
	for {
		c, err := l.Accept()
		check(err)
		dc, err := pc.CreateDataChannel("tls", nil)
		if err != nil {
			c.Close()
			continue
		}
		attach(dc, c, 0)
	}
}
