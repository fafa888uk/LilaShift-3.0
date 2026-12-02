// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"encoding/json"
	"encoding/pem"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

	"github.com/miekg/dns"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
)

func TestPacketFlowDNSFiltersBeforeUpstreamAndCachesReplies(t *testing.T) {
	var upstreamRequests atomic.Int32
	upstream := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			w.WriteHeader(405)
			return
		}
		body, err := io.ReadAll(io.LimitReader(r.Body, 4096))
		var query dns.Msg
		if err != nil || query.Unpack(body) != nil || len(query.Question) != 1 {
			w.WriteHeader(400)
			return
		}
		upstreamRequests.Add(1)
		response := (&dns.Msg{}).SetReply(&query)
		response.Answer = []dns.RR{&dns.A{Hdr: dns.RR_Header{
			Name: query.Question[0].Name, Rrtype: dns.TypeA, Class: dns.ClassINET, Ttl: 300,
		}, A: net.IPv4(192, 0, 2, 2)}}
		raw, err := response.Pack()
		if err != nil {
			w.WriteHeader(500)
			return
		}
		w.Header().Set("Content-Type", "application/dns-message")
		_, _ = w.Write(raw)
	}))
	upstream.EnableHTTP2 = true
	upstream.StartTLS()
	defer upstream.Close()
	certPath := filepath.Join(t.TempDir(), "test-resolver.pem")
	if err := os.WriteFile(certPath, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: upstream.Certificate().Raw}), 0600); err != nil {
		t.Fatal(err)
	}
	var config testFields
	if err := json.Unmarshal([]byte(testConfig), &config); err != nil {
		t.Fatal(err)
	}
	config["dns"] = testFields{
		"servers": []testFields{{
			"type": "https", "tag": "local-doh", "server": "127.0.0.1", "server_port": upstream.Listener.Addr().(*net.TCPAddr).Port,
			"tls": testFields{"server_name": "127.0.0.1", "certificate_path": certPath},
		}},
		"rules": []testFields{
			{"domain_suffix": []string{"allow.example.test"}, "action": "route", "server": "local-doh"},
			{"domain_suffix": []string{"example.test"}, "action": "reject"},
		}, "final": "local-doh", "cache_capacity": 1024,
	}
	config["route"] = testFields{"rules": []testFields{
		{"ip_cidr": []string{"172.19.0.2/32"}, "port": 53, "action": "hijack-dns"},
	}, "final": "direct", "default_domain_resolver": "local-doh"}
	raw, err := json.Marshal(config)
	if err != nil {
		t.Fatal(err)
	}
	core := NewCore()
	if err := core.Start(string(raw)); err != nil {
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
	check := func(name string, result int) {
		t.Helper()
		query := (&dns.Msg{}).SetQuestion(name, dns.TypeA)
		body, err := query.Pack()
		if err != nil {
			t.Fatal(err)
		}
		if err := conn.SetDeadline(time.Now().Add(4 * time.Second)); err != nil {
			t.Fatal(err)
		}
		if _, err := conn.Write(body); err != nil {
			t.Fatal(err)
		}
		response := make([]byte, 4096)
		n, err := conn.Read(response)
		if err != nil {
			t.Fatal(err)
		}
		var reply dns.Msg
		if err := reply.Unpack(response[:n]); err != nil {
			t.Fatal(err)
		}
		if reply.Id != query.Id || reply.Rcode != result {
			t.Fatalf("DNS response code = %d, expected %d", reply.Rcode, result)
		}
		if result == dns.RcodeSuccess && len(reply.Answer) != 1 {
			t.Fatal("expected one answer from upstream")
		}
	}
	check("tracker.example.test.", dns.RcodeRefused)
	if upstreamRequests.Load() != 0 {
		t.Fatal("a filtered query reached the upstream")
	}
	check("allow.example.test.", dns.RcodeSuccess)
	check("allow.example.test.", dns.RcodeSuccess)
	if n := upstreamRequests.Load(); n != 1 {
		t.Fatalf("expected one uncached DoH request, got %d", n)
	}
}
