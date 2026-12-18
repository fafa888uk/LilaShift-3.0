// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"testing"
	"time"

	"github.com/miekg/dns"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
)

// The generated app configuration resolves through a primary DNS server with
// an evaluate/respond fallback chain. This mirrors that shape with a dead
// primary (nothing listening) and a live fallback, and drives a real
// hijacked query through the packet flow. TCP transports stand in for the
// generated UDP/DoH servers so the test does not depend on UDP loopback;
// the UDP bootstrap server in the same config proves that transport is
// registered and accepted.
func TestDNSFallbackChainUsesBackupWhenPrimaryIsDead(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	upstream := &dns.Server{Listener: listener, Handler: dns.HandlerFunc(
		func(writer dns.ResponseWriter, query *dns.Msg) {
			response := (&dns.Msg{}).SetReply(query)
			if len(query.Question) == 1 {
				response.Answer = []dns.RR{&dns.A{Hdr: dns.RR_Header{
					Name: query.Question[0].Name, Rrtype: dns.TypeA, Class: dns.ClassINET, Ttl: 60,
				}, A: net.IPv4(192, 0, 2, 55)}}
			}
			_ = writer.WriteMsg(response)
		})}
	go func() { _ = upstream.ActivateAndServe() }()
	defer upstream.Shutdown()
	fallbackPort := listener.Addr().(*net.TCPAddr).Port
	deadPort := fixturePort(t, false)

	config := fmt.Sprintf(`{
	  "inbounds":[{"type":"tun","tag":"packet-flow","mtu":1500,"stack":"gvisor",
	    "address":["172.19.0.1/30","fdfe:dcba:9876::1/126"],"auto_route":true,"dns_mode":"hijack",
	    "dns_address":["172.19.0.2","fdfe:dcba:9876::2"]}],
	  "outbounds":[{"type":"direct","tag":"direct","domain_resolver":{"server":"bootstrap","strategy":"prefer_ipv4"}}],
	  "dns":{"servers":[
	      {"type":"udp","tag":"bootstrap","server":"127.0.0.1","server_port":%d},
	      {"type":"tcp","tag":"bootstrap-backup","server":"127.0.0.1","server_port":%d},
	      {"type":"tcp","tag":"direct-dns","server":"127.0.0.1","server_port":%d}],
	    "rules":[
	      {"action":"evaluate","server":"direct-dns","tag":"primary","timeout":"2s"},
	      {"action":"evaluate","server":"bootstrap-backup","tag":"fallback"},
	      {"match_response":"primary","response_rcode":0,"action":"respond"},
	      {"match_response":"fallback","action":"respond"}],
	    "final":"direct-dns","strategy":"prefer_ipv4","cache_capacity":1024},
	  "route":{"rules":[{"ip_cidr":["172.19.0.2/32","fdfe:dcba:9876::2/128"],"port":53,"action":"hijack-dns"}],
	    "final":"direct","default_domain_resolver":{"server":"bootstrap","strategy":"prefer_ipv4","timeout":"5s"}}
	}`, fallbackPort, fallbackPort, deadPort)

	core := NewCore()
	if err := core.Start(config); err != nil {
		t.Fatal(err)
	}
	defer core.Stop()
	peer, shutdown := testPeer(t, core, netip.MustParseAddr("172.19.0.1"))
	defer shutdown()
	dest := netip.MustParseAddr("172.19.0.2")
	conn, err := gonet.DialUDP(peer, nil, &tcpip.FullAddress{
		NIC: 1, Addr: tcpip.AddrFromSlice(dest.AsSlice()), Port: 53,
	}, peerNetwork(dest))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	query := (&dns.Msg{}).SetQuestion("fallback.example.test.", dns.TypeA)
	body, err := query.Pack()
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	if err := conn.SetDeadline(time.Now().Add(8 * time.Second)); err != nil {
		t.Fatal(err)
	}
	if _, err := conn.Write(body); err != nil {
		t.Fatal(err)
	}
	response := make([]byte, 4096)
	count, err := conn.Read(response)
	if err != nil {
		t.Fatalf("hijacked DNS query never answered via fallback: %v", err)
	}
	var reply dns.Msg
	if err := reply.Unpack(response[:count]); err != nil {
		t.Fatal(err)
	}
	if reply.Rcode != dns.RcodeSuccess || len(reply.Answer) != 1 {
		t.Fatalf("unexpected fallback reply: rcode=%d answers=%d", reply.Rcode, len(reply.Answer))
	}
	if answer, ok := reply.Answer[0].(*dns.A); !ok || !answer.A.Equal(net.IPv4(192, 0, 2, 55)) {
		t.Fatalf("unexpected fallback answer: %v", reply.Answer[0])
	}
	if elapsed := time.Since(start); elapsed > 6*time.Second {
		t.Fatalf("fallback took too long: %v", elapsed)
	}
}

func TestProbeErrorClassification(t *testing.T) {
	cases := []struct {
		err  error
		want string
	}{
		{&net.DNSError{Err: "no such host", Name: "node.example.test"}, "dns"},
		{errors.New("dial tcp: lookup node.example.test: server misbehaving"), "dns"},
		{errors.New("dial tcp 192.0.2.1:443: connect: connection refused"), "connect_refused"},
		{errors.New("read: connection reset by peer"), "connect_reset"},
		{errors.New("dial tcp: i/o timeout"), "timeout"},
		{errors.New("tls: first record does not look like a TLS handshake"), "tls"},
		{errors.New("authentication failed"), "auth"},
		{errors.New("something else"), "unknown"},
	}
	for _, test := range cases {
		if got := classifyProbeError(test.err); got != test.want {
			t.Fatalf("classifyProbeError(%v) = %q, want %q", test.err, got, test.want)
		}
	}
	core := NewCore()
	var result proxyMeasurement
	if err := json.Unmarshal([]byte(core.MeasureProxy()), &result); err != nil {
		t.Fatal(err)
	}
	if result.Error != "not_running" {
		t.Fatalf("stopped core measurement = %+v, want not_running", result)
	}
}

// Mirrors the exact JSON shape HubTunnelConfiguration generates for a
// shadowsocks node with an obfs plugin and for a vmess websocket node, so a
// field the core rejects is caught here instead of on device.
func TestGeneratedConfigShapeAccepted(t *testing.T) {
	for name, outbound := range map[string]string{
		"shadowsocks-plugin": `{"type":"shadowsocks","tag":"proxy","server":"node.example.test","server_port":8388,
			"method":"aes-128-gcm","password":"fixture","plugin":"obfs-local","plugin_opts":"obfs=http;obfs-host=cdn.example.test",
			"domain_resolver":{"server":"bootstrap","strategy":"prefer_ipv4","timeout":"5s"}}`,
		"vmess-websocket": `{"type":"vmess","tag":"proxy","server":"node.example.test","server_port":443,
			"uuid":"a4f0665f-8f72-4f9b-b278-f61a2e85e567","security":"aes-128-gcm","alter_id":4,
			"tls":{"enabled":true,"server_name":"tls.example.test"},
			"transport":{"type":"ws","path":"/feed","headers":{"Host":"edge.example.test"},
				"max_early_data":2048,"early_data_header_name":"Sec-WebSocket-Protocol"},
			"domain_resolver":{"server":"bootstrap","strategy":"prefer_ipv4","timeout":"5s"}}`,
	} {
		t.Run(name, func(t *testing.T) {
			config := `{
			  "inbounds":[{"type":"tun","tag":"packet-flow","mtu":1500,"stack":"gvisor",
			    "address":["172.19.0.1/30","fdfe:dcba:9876::1/126"],"auto_route":true,"dns_mode":"hijack",
			    "dns_address":["172.19.0.2","fdfe:dcba:9876::2"]}],
			  "outbounds":[{"type":"direct","tag":"direct",
			      "domain_resolver":{"server":"bootstrap","strategy":"prefer_ipv4","timeout":"5s"}},
			    ` + outbound + `],
			  "dns":{"servers":[
			      {"type":"udp","tag":"bootstrap","server":"223.5.5.5","server_port":53},
			      {"type":"udp","tag":"bootstrap-backup","server":"119.29.29.29","server_port":53},
			      {"type":"https","tag":"direct-dns","server":"dns.alidns.com","server_port":443,
			        "tls":{"server_name":"dns.alidns.com"},"path":"/dns-query","domain_resolver":"bootstrap"},
			      {"type":"https","tag":"proxy-dns","server":"1.1.1.1","server_port":443,
			        "tls":{"server_name":"cloudflare-dns.com"},"path":"/dns-query","detour":"proxy"}],
			    "rules":[
			      {"domain_suffix":["apple.com"],"action":"route","server":"direct-dns"},
			      {"action":"evaluate","server":"proxy-dns","tag":"primary","timeout":"5s"},
			      {"action":"evaluate","server":"direct-dns","tag":"fallback"},
			      {"match_response":"primary","response_rcode":0,"action":"respond"},
			      {"match_response":"fallback","action":"respond"}],
			    "final":"proxy-dns","strategy":"prefer_ipv4","cache_capacity":1024},
			  "route":{"rules":[{"action":"sniff"},{"protocol":"dns","action":"hijack-dns"},
			      {"ip_cidr":["172.19.0.2/32","fdfe:dcba:9876::2/128"],"port":53,"action":"hijack-dns"},
			      {"ip_is_private":true,"outbound":"direct"}],
			    "final":"proxy","rule_set":[],
			    "default_domain_resolver":{"server":"bootstrap","strategy":"prefer_ipv4","timeout":"5s"}}
			}`
			core := NewCore()
			if err := core.Start(config); err != nil {
				t.Fatal(err)
			}
			core.Stop()
		})
	}
}
