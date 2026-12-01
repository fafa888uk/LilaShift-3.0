// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"math/big"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"testing"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/hysteria2"
	"github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing-box/protocol/trojan"
	"github.com/sagernet/sing-box/protocol/tuic"
	"github.com/sagernet/sing-box/protocol/vless"
	"github.com/sagernet/sing-box/protocol/vmess"
	sjson "github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
)

type testFields = map[string]any

func TestActualProxyProtocols(t *testing.T) {
	const id = "a4f0665f-8f72-4f9b-b278-f61a2e85e567"
	const password = "lilashift-test-fixture"
	modernPSK := base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{17}, 16))
	type testCase struct {
		name, protocol string
		register       func(*inbound.Registry)
		server, client testFields
		tls, udp       bool
	}
	users := func(user testFields) testFields { return testFields{"users": []testFields{user}} }
	for _, tc := range []testCase{
		{"SOCKS5", "socks", socks.RegisterInbound, users(testFields{"username": "test", "password": password}), testFields{"version": "5", "username": "test", "password": password}, false, false},
		{"HTTP", "http", http.RegisterInbound, users(testFields{"username": "test", "password": password}), testFields{"username": "test", "password": password}, false, false},
		{"HTTPS", "http", http.RegisterInbound, users(testFields{"username": "test", "password": password}), testFields{"username": "test", "password": password}, true, false},
		{"VLESS", "vless", vless.RegisterInbound, users(testFields{"uuid": id}), testFields{"uuid": id}, false, false},
		{"VLESS Vision", "vless", vless.RegisterInbound, users(testFields{"uuid": id, "flow": "xtls-rprx-vision"}), testFields{"uuid": id, "flow": "xtls-rprx-vision"}, true, false},
		{"VMess", "vmess", vmess.RegisterInbound, users(testFields{"uuid": id}), testFields{"uuid": id, "security": "auto"}, false, false},
		{"Trojan", "trojan", trojan.RegisterInbound, users(testFields{"password": password}), testFields{"password": password}, true, false},
		{"Shadowsocks", "shadowsocks", shadowsocks.RegisterInbound, testFields{"method": "aes-128-gcm", "password": password}, testFields{"method": "aes-128-gcm", "password": password}, false, false},
		{"Shadowsocks 2022", "shadowsocks", shadowsocks.RegisterInbound, testFields{"method": "2022-blake3-aes-128-gcm", "password": modernPSK}, testFields{"method": "2022-blake3-aes-128-gcm", "password": modernPSK}, false, false},
		{"Hysteria2", "hysteria2", hysteria2.RegisterInbound, users(testFields{"password": password}), testFields{"password": password}, true, true},
		{"TUIC", "tuic", tuic.RegisterInbound, users(testFields{"uuid": id, "password": password}), testFields{"uuid": id, "password": password}, true, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			port := fixturePort(t, tc.udp)
			tc.server["type"], tc.server["listen"], tc.server["listen_port"] = tc.protocol, "127.0.0.1", port
			tc.client["type"], tc.client["server"], tc.client["server_port"], tc.client["tag"] = tc.protocol, "127.0.0.1", port, "local-fixture"
			if tc.tls {
				cert, key := fixtureCertificate(t)
				tc.server["tls"] = testFields{"enabled": true, "certificate_path": cert, "key_path": key}
				tc.client["tls"] = testFields{"enabled": true, "server_name": "127.0.0.1", "certificate_path": cert}
			}
			server := startFixture(t, tc.register, tc.server)
			defer server.Close()
			var cfg testFields
			if err := json.Unmarshal([]byte(testConfig), &cfg); err != nil {
				t.Fatal(err)
			}
			cfg["outbounds"] = []testFields{tc.client}
			cfg["route"] = testFields{"final": "local-fixture"}
			encoded, err := json.Marshal(cfg)
			if err != nil {
				t.Fatal(err)
			}
			core := NewCore()
			if err := core.Start(string(encoded)); err != nil {
				t.Fatal(err)
			}
			defer core.Stop()
			peer, shutdown := testPeer(t, core, netip.MustParseAddr("172.19.0.1"))
			defer shutdown()
			address := hostIPv4(t)
			testTCP(t, peer, address, address.String())
			var stats routeTrafficSnapshot
			if err := json.Unmarshal([]byte(core.TrafficSnapshot()), &stats); err != nil {
				t.Fatal(err)
			}
			if stats.ProxyUpload == 0 || stats.ProxyDownload == 0 || stats.DirectUpload != 0 || stats.DirectDownload != 0 {
				t.Fatalf("unexpected proxy traffic counters: %+v", stats)
			}
		})
	}
}

func TestRealityVisionHandshake(t *testing.T) {
	const identity = "a4f0665f-8f72-4f9b-b278-f61a2e85e567"
	certPath, keyPath := fixtureCertificate(t)
	keyPair, err := tls.LoadX509KeyPair(certPath, keyPath)
	if err != nil {
		t.Fatal(err)
	}
	tlsTarget, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{
		Certificates: []tls.Certificate{keyPair}, MinVersion: tls.VersionTLS13, NextProtos: []string{"h2", "http/1.1"},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer tlsTarget.Close()
	go func() {
		for {
			conn, err := tlsTarget.Accept()
			if err != nil {
				return
			}
			go func() {
				defer conn.Close()
				_ = conn.SetDeadline(time.Now().Add(3 * time.Second))
				_ = conn.(*tls.Conn).Handshake()
			}()
		}
	}()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	port := fixturePort(t, false)
	server := startFixture(t, vless.RegisterInbound, testFields{
		"type": "vless", "listen": "127.0.0.1", "listen_port": port,
		"users": []testFields{{"uuid": identity, "flow": "xtls-rprx-vision"}},
		"tls": testFields{"enabled": true, "server_name": "reality.example.test", "reality": testFields{
			"enabled": true, "private_key": base64.RawURLEncoding.EncodeToString(key.Bytes()),
			"short_id":  []string{"aa"},
			"handshake": testFields{"server": "127.0.0.1", "server_port": tlsTarget.Addr().(*net.TCPAddr).Port},
		}},
	})
	defer server.Close()
	var config testFields
	if err := json.Unmarshal([]byte(testConfig), &config); err != nil {
		t.Fatal(err)
	}
	config["outbounds"] = []testFields{{
		"type": "vless", "tag": "reality", "server": "127.0.0.1", "server_port": port, "uuid": identity, "flow": "xtls-rprx-vision",
		"tls": testFields{"enabled": true, "server_name": "reality.example.test",
			"utls":    testFields{"enabled": true, "fingerprint": "chrome"},
			"reality": testFields{"enabled": true, "short_id": "aa", "public_key": base64.RawURLEncoding.EncodeToString(key.PublicKey().Bytes())}},
	}}
	config["route"] = testFields{"final": "reality"}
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
	target := hostIPv4(t)
	testTCP(t, peer, target, target.String())
}

func startFixture(t *testing.T, register func(*inbound.Registry), config testFields) *box.Box {
	t.Helper()
	ctx := packetCoreContext(service.ContextWithDefaultRegistry(context.Background()))
	register(service.FromContext[adapter.InboundRegistry](ctx).(*inbound.Registry))
	raw, err := json.Marshal(testFields{"log": testFields{"disabled": true}, "inbounds": []testFields{config}, "outbounds": []testFields{{"type": "direct"}}})
	if err != nil {
		t.Fatal(err)
	}
	opts, err := sjson.UnmarshalExtendedContext[option.Options](ctx, raw)
	if err != nil {
		t.Fatal(err)
	}
	fixture, err := box.New(box.Options{Options: opts, Context: ctx})
	if err != nil {
		t.Fatal(err)
	}
	if err := fixture.Start(); err != nil {
		_ = fixture.Close()
		t.Fatal(err)
	}
	return fixture
}

func fixturePort(t *testing.T, udp bool) uint16 {
	t.Helper()
	if udp {
		conn, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		return uint16(conn.LocalAddr().(*net.UDPAddr).Port)
	}
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	return uint16(listener.Addr().(*net.TCPAddr).Port)
}

func fixtureCertificate(t *testing.T) (string, string) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	cert := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "LilaShift fixture"},
		NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour), IsCA: true, BasicConstraintsValid: true,
		IPAddresses: []net.IP{net.IPv4(127, 0, 0, 1)},
		KeyUsage:    x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	rawCert, err := x509.CreateCertificate(rand.Reader, cert, cert, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	rawKey, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	certPath, keyPath := filepath.Join(dir, "cert.pem"), filepath.Join(dir, "key.pem")
	if err := os.WriteFile(certPath, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: rawCert}), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: rawKey}), 0600); err != nil {
		t.Fatal(err)
	}
	return certPath, keyPath
}
