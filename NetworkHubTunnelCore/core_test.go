// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/tcp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/udp"
)

const testConfig = `{
  "inbounds":[{"type":"tun","tag":"packet-flow","mtu":1500,"stack":"gvisor",
    "address":["172.19.0.1/30","fdfe:dcba:9876::1/126"],"auto_route":true,"dns_mode":"hijack",
    "dns_address":["172.19.0.2","fdfe:dcba:9876::2"]}],
  "outbounds":[{"type":"direct","tag":"direct"}],
  "dns":{"servers":[{"type":"https","tag":"bootstrap","server":"1.1.1.1","tls":{"server_name":"cloudflare-dns.com"}}],
    "final":"bootstrap","cache_capacity":1024},
  "route":{"rules":[{"action":"sniff"},{"protocol":"dns","action":"hijack-dns"}],
    "final":"direct","default_domain_resolver":"bootstrap"}
}`

func TestCoreLifecycle(t *testing.T) {
	core := NewCore()
	if err := core.Start(testConfig); err != nil {
		t.Fatal(err)
	}
	defer core.Stop()
	if err := core.Start(testConfig); err == nil {
		t.Fatal("allowed a second core")
	}
	if core.InjectPacket([]byte{0x45, 1, 2}) {
		t.Fatal("accepted truncated IPv4")
	}
	if core.ReadPacket(5) != nil {
		t.Fatal("empty queue returned a packet")
	}
	core.Stop()
	core.Stop()
	if core.InjectPacket(make([]byte, 40)) {
		t.Fatal("accepted a packet after stop")
	}
	if err := core.Start(testConfig); err != nil {
		t.Fatal(err)
	}
}

func TestPacketFlowForwardsRealTCPAndUDP(t *testing.T) {
	for _, test := range []struct {
		source, destination string
		udp                 bool
	}{
		{"172.19.0.1", "127.0.0.1", false},
		{"172.19.0.1", "127.0.0.1", true},
		{"fdfe:dcba:9876::1", "::1", false},
		{"fdfe:dcba:9876::1", "::1", true},
	} {
		t.Run(fmt.Sprintf("%s/%t", test.destination, test.udp), func(t *testing.T) {
			core := NewCore()
			if err := core.Start(testConfig); err != nil {
				t.Fatal(err)
			}
			defer core.Stop()
			source := netip.MustParseAddr(test.source)
			destination := netip.MustParseAddr(test.destination)
			// gVisor loopback addresses are routed internally. Address the local
			// echo server using the host's routable address for IPv4.
			if destination.Is4() {
				destination = hostIPv4(t)
			}
			if !destination.Is4() {
				// Use a test-only route override from an IPv6 ULA to a real ::1 socket.
				destination = netip.MustParseAddr("fd00:1234::5")
				core.Stop()
				config := overrideIPv6TestRoute()
				if err := core.Start(config); err != nil {
					t.Fatal(err)
				}
			}
			peer, peerShutdown := testPeer(t, core, source)
			defer peerShutdown()
			realDestination := destination.String()
			if destination.Is6() {
				realDestination = "::1"
			}
			if test.udp {
				testUDP(t, peer, destination, realDestination)
			} else {
				testTCP(t, peer, destination, realDestination)
			}
			want := routeTrafficSnapshot{DirectUpload: int64(len(echoBody)), DirectDownload: int64(len(echoBody))}
			if destination.Is6() {
				want.RouteMatches = 1
			}
			assertRoutedTraffic(t, core, want)
		})
	}
}

func TestInlineCIDRRuleFeedOverridesProxyDefault(t *testing.T) {
	address := hostIPv4(t)
	config := fmt.Sprintf(`{
		"inbounds":[{"type":"tun","tag":"packet-flow","mtu":1500,"stack":"gvisor","address":["172.19.0.1/30"]}],
		"outbounds":[{"type":"direct","tag":"direct"},{"type":"socks","tag":"proxy","server":"127.0.0.1","server_port":1,"version":"5"}],
		"route":{"rules":[{"rule_set":["feed"],"outbound":"direct"}],"final":"proxy",
		         "rule_set":[{"type":"inline","tag":"feed","rules":[{"ip_cidr":["%s/32"]}]}]}
	}`, address)
	core := NewCore()
	if err := core.Start(config); err != nil {
		t.Fatal(err)
	}
	defer core.Stop()
	peer, shutdown := testPeer(t, core, netip.MustParseAddr("172.19.0.1"))
	defer shutdown()
	testTCP(t, peer, address, address.String())
	assertRoutedTraffic(t, core, routeTrafficSnapshot{
		DirectUpload: int64(len(echoBody)), DirectDownload: int64(len(echoBody)), RouteMatches: 1,
	})
}

func overrideIPv6TestRoute() string {
	return `{
"inbounds":[{"type":"tun","tag":"packet-flow","mtu":1500,"stack":"gvisor","address":["fdfe:dcba:9876::1/126"]}],
"outbounds":[{"type":"direct","tag":"direct"}],
"route":{"rules":[{"action":"route","override_address":"::1","outbound":"direct"}],"final":"direct"}
}`
}

func hostIPv4(t *testing.T) netip.Addr {
	t.Helper()
	addresses, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	for _, address := range addresses {
		if prefix, err := netip.ParsePrefix(address.String()); err == nil &&
			prefix.Addr().Is4() && !prefix.Addr().IsLoopback() {
			return prefix.Addr()
		}
	}
	t.Skip("test host has no routable IPv4 interface")
	return netip.Addr{}
}

func testPeer(t *testing.T, core *Core, source netip.Addr) (*stack.Stack, func()) {
	t.Helper()
	network := ipv6.ProtocolNumber
	route := headerIPv6Default()
	if source.Is4() {
		network = ipv4.ProtocolNumber
		route = headerIPv4Default()
	}
	peer := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	link := channel.New(queueDepth, mtu, "")
	if err := peer.CreateNIC(1, link); err != nil {
		t.Fatal(err)
	}
	if err := peer.AddProtocolAddress(1, tcpip.ProtocolAddress{
		Protocol: network, AddressWithPrefix: tcpip.AddressWithPrefix{
			Address: tcpip.AddrFromSlice(source.AsSlice()), PrefixLen: source.BitLen(),
		},
	}, stack.AddressProperties{}); err != nil {
		t.Fatal(err)
	}
	peer.SetRouteTable([]tcpip.Route{{Destination: route, NIC: 1}})
	ctx, cancel := context.WithCancel(context.Background())
	outDone, inDone := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(outDone)
		for {
			pkt := link.ReadContext(ctx)
			if pkt == nil {
				return
			}
			view := pkt.ToView()
			core.InjectPacket(view.AsSlice())
			view.Release()
			pkt.DecRef()
		}
	}()
	go func() {
		defer close(inDone)
		for ctx.Err() == nil {
			raw := core.ReadPacket(20)
			if raw == nil {
				continue
			}
			pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(raw)})
			link.InjectInbound(packetFamily(raw), pkt)
			pkt.DecRef()
		}
	}()
	return peer, func() { cancel(); <-outDone; <-inDone; peer.Close(); link.Close() }
}

func headerIPv4Default() tcpip.Subnet {
	return tcpip.AddressWithPrefix{Address: tcpip.AddrFrom4([4]byte{}), PrefixLen: 0}.Subnet()
}
func headerIPv6Default() tcpip.Subnet {
	return tcpip.AddressWithPrefix{Address: tcpip.AddrFrom16([16]byte{}), PrefixLen: 0}.Subnet()
}

func testTCP(t *testing.T, peer *stack.Stack, addr netip.Addr, host string) {
	t.Helper()
	listener, err := net.Listen("tcp", net.JoinHostPort(host, "0"))
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		conn, err := listener.Accept()
		if err == nil {
			defer conn.Close()
			_, _ = io.Copy(conn, conn)
		}
	}()
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	conn, err := gonet.DialContextTCP(ctx, peer, tcpip.FullAddress{
		NIC: 1, Addr: tcpip.AddrFromSlice(addr.AsSlice()), Port: uint16(listener.Addr().(*net.TCPAddr).Port),
	}, peerNetwork(addr))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	assertEcho(t, conn)
}

func testUDP(t *testing.T, peer *stack.Stack, addr netip.Addr, host string) {
	t.Helper()
	listener, err := net.ListenPacket("udp", net.JoinHostPort(host, "0"))
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		raw := make([]byte, 128)
		if n, remote, err := listener.ReadFrom(raw); err == nil {
			_, _ = listener.WriteTo(raw[:n], remote)
		}
	}()
	conn, err := gonet.DialUDP(peer, nil, &tcpip.FullAddress{
		NIC: 1, Addr: tcpip.AddrFromSlice(addr.AsSlice()), Port: uint16(listener.LocalAddr().(*net.UDPAddr).Port),
	}, peerNetwork(addr))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	assertEcho(t, conn)
}

const echoBody = "lilashift packet-flow integration"

func assertRoutedTraffic(t *testing.T, core *Core, want routeTrafficSnapshot) {
	t.Helper()
	deadline := time.Now().Add(time.Second)
	for {
		var got routeTrafficSnapshot
		if err := json.Unmarshal([]byte(core.TrafficSnapshot()), &got); err != nil {
			t.Fatal(err)
		}
		if got == want {
			return
		}
		// The peer can receive a packet just before the forwarding worker
		// commits its byte counter. Wait for the completed I/O accounting.
		if time.Now().After(deadline) {
			t.Fatalf("unexpected routed traffic counters: got %+v, want %+v", got, want)
		}
		time.Sleep(time.Millisecond)
	}
}

func assertEcho(t *testing.T, conn net.Conn) {
	t.Helper()
	if err := conn.SetDeadline(time.Now().Add(4 * time.Second)); err != nil {
		t.Fatal(err)
	}
	if _, err := conn.Write([]byte(echoBody)); err != nil {
		t.Fatal(err)
	}
	raw := make([]byte, len(echoBody))
	if _, err := io.ReadFull(conn, raw); err != nil {
		t.Fatal(err)
	}
	if string(raw) != echoBody {
		t.Fatalf("echo mismatch: %q", raw)
	}
}

func peerNetwork(addr netip.Addr) tcpip.NetworkProtocolNumber {
	if addr.Is4() {
		return ipv4.ProtocolNumber
	}
	return ipv6.ProtocolNumber
}
