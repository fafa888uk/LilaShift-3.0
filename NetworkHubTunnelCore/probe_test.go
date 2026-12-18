// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/sagernet/sing-box/protocol/socks"
)

func TestProxyMeasurementUsesTheAuthenticatedOutbound(t *testing.T) {
	endpoint := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"ip":"192.0.2.34"}`))
	}))
	defer endpoint.Close()
	trusted := x509.NewCertPool()
	trusted.AddCert(endpoint.Certificate())
	const password = "lilashift-test-fixture"
	port := fixturePort(t, false)
	server := startFixture(t, socks.RegisterInbound, testFields{
		"type": "socks", "listen": "127.0.0.1", "listen_port": port,
		"users": []testFields{{"username": "fixture", "password": password}},
	})
	defer server.Close()
	build := func(password string) *Core {
		t.Helper()
		var configuration testFields
		if err := json.Unmarshal([]byte(testConfig), &configuration); err != nil {
			t.Fatal(err)
		}
		configuration["outbounds"] = []testFields{
			{"type": "direct", "tag": "direct"},
			{"type": "socks", "tag": "proxy", "server": "127.0.0.1", "server_port": port, "version": "5",
				"username": "fixture", "password": password},
		}
		encoded, err := json.Marshal(configuration)
		if err != nil {
			t.Fatal(err)
		}
		core := NewCore()
		if err := core.Start(string(encoded)); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(core.Stop)
		return core
	}
	probe := func(core *Core) (proxyMeasurement, error) {
		outbound, ok := core.run.box.Outbound().Outbound("proxy")
		if !ok {
			t.Fatal("proxy outbound missing")
		}
		return measureProxy(context.Background(), outbound, endpoint.URL, &tls.Config{RootCAs: trusted})
	}
	got, err := probe(build(password))
	if err != nil {
		t.Fatal(err)
	}
	if got.Address != "192.0.2.34" || got.Milliseconds <= 0 {
		t.Fatalf("bad measurement: %+v", got)
	}
	if _, err := probe(build("wrong")); err == nil {
		t.Fatal("measurement bypassed proxy authentication")
	}
}

func TestRedactProbeDetail(t *testing.T) {
	detail := redactProbeDetail("dial vmess://a4f0665f-8f72-4f9b-b278-f61a2e85e567@node.example.test:443 " +
		"uuid a4f0665f-8f72-4f9b-b278-f61a2e85e567 token abcdefghijklmnopqrstuvwxyz0123456789 " +
		"sub https://example.test/sub?token=secretvalue: connection refused")
	for _, leaked := range []string{"vmess://", "a4f0665f", "abcdefghijklmnopqrstuvwxyz0123456789", "secretvalue", "https://"} {
		if strings.Contains(detail, leaked) {
			t.Fatalf("redacted detail leaks %q: %s", leaked, detail)
		}
	}
	if !strings.Contains(detail, "connection refused") {
		t.Fatalf("redacted detail lost the failure wording: %s", detail)
	}
}
