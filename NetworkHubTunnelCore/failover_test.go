// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/sagernet/sing-box/protocol/group"
	"github.com/sagernet/sing-box/protocol/socks"
)

func TestAutomaticRoutingSelectsCandidateWithRealReachability(t *testing.T) {
	endpoint := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	defer endpoint.Close()
	const password = "lilashift-test-fixture"
	port := fixturePort(t, false)
	server := startFixture(t, socks.RegisterInbound, testFields{
		"type": "socks", "listen": "127.0.0.1", "listen_port": port,
		"users": []testFields{{"username": "fixture", "password": password}},
	})
	defer server.Close()
	candidate := func(tag, password string) testFields {
		return testFields{"type": "socks", "tag": tag, "server": "127.0.0.1", "server_port": port,
			"version": "5", "username": "fixture", "password": password}
	}
	var configuration testFields
	if err := json.Unmarshal([]byte(testConfig), &configuration); err != nil {
		t.Fatal(err)
	}
	configuration["outbounds"] = []testFields{
		candidate("rejected", "wrong"),
		candidate("working", password),
		{"type": "urltest", "tag": "proxy", "outbounds": []string{"rejected", "working"},
			"url": endpoint.URL, "interval": "5m", "idle_timeout": "30m", "tolerance": 100},
	}
	configuration["route"] = testFields{"final": "proxy"}
	encoded, err := json.Marshal(configuration)
	if err != nil {
		t.Fatal(err)
	}
	core := NewCore()
	if err := core.Start(string(encoded)); err != nil {
		t.Fatal(err)
	}
	defer core.Stop()
	out, ok := core.run.box.Outbound().Outbound("proxy")
	if !ok {
		t.Fatal("proxy group missing")
	}
	urlTest := out.(*group.URLTest)
	until := time.Now().Add(3 * time.Second)
	for time.Now().Before(until) {
		if route := urlTest.Selected("tcp"); route != nil && route.Tag() == "working" {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("the URL test did not select the reachable candidate")
}
