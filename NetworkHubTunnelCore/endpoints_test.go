// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"testing"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
)

func TestMobileEndpointPolicy(t *testing.T) {
	ctx := packetCoreContext(service.ContextWithDefaultRegistry(context.Background()))
	const fixture = `{"endpoints":[{"type":"wireguard","tag":"node-test",
    "address":["10.0.0.2/32"],"peers":[{"address":"example.test","port":51820,
    "persistent_keepalive_interval":25,"allowed_ips":["0.0.0.0/0","::/0"]}]}]}`
	config, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(fixture))
	if err != nil {
		t.Fatal(err)
	}
	if len(config.Endpoints) != 1 || !validMobileEndpoints(config.Endpoints) || !validMobileEndpoints(nil) {
		t.Fatal("registered user-space endpoint must reach the core")
	}
	endpoint := config.Endpoints[0]
	options := endpoint.Options.(*option.WireGuardEndpointOptions)
	if options.Peers[0].PersistentKeepaliveInterval != 25 {
		t.Fatal("keepalive unit changed")
	}
	options.System = true
	if validMobileEndpoints(config.Endpoints) {
		t.Fatal("system interface allowed")
	}
	options.System = false
	options.ListenPort = 51820
	if validMobileEndpoints(config.Endpoints) {
		t.Fatal("listener allowed")
	}
	options.ListenPort = 0
	var many []option.Endpoint
	for range 9 {
		many = append(many, endpoint)
	}
	if !validMobileEndpoints(many[:8]) || validMobileEndpoints(many) {
		t.Fatal("endpoint budget changed")
	}
	endpoint.Type = "unexpected"
	if validMobileEndpoints([]option.Endpoint{endpoint}) {
		t.Fatal("unexpected endpoint allowed")
	}
}
