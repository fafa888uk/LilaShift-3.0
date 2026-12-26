// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter/certificate"
	"github.com/sagernet/sing-box/adapter/endpoint"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/adapter/outbound"
	boxservice "github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/dns/transport/local"
	"github.com/sagernet/sing-box/protocol/anytls"
	"github.com/sagernet/sing-box/protocol/direct"
	"github.com/sagernet/sing-box/protocol/group"
	"github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/hysteria2"
	"github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing-box/protocol/ssh"
	"github.com/sagernet/sing-box/protocol/trojan"
	"github.com/sagernet/sing-box/protocol/tuic"
	"github.com/sagernet/sing-box/protocol/tun"
	"github.com/sagernet/sing-box/protocol/vless"
	"github.com/sagernet/sing-box/protocol/vmess"
	"github.com/sagernet/sing-box/protocol/wireguard"
)

func packetCoreContext(ctx context.Context) context.Context {
	input := inbound.NewRegistry()
	tun.RegisterInbound(input)

	output := outbound.NewRegistry()
	direct.RegisterOutbound(output)
	group.RegisterURLTest(output)
	// anytls (outbound) and wireguard (endpoint) back the Swift
	// converter's support for those node types; without registering
	// them here the core would reject converted configurations as
	// unknown types. Their module requirements (sing-anytls,
	// wireguard-go, wintun) are pinned in go.mod/go.sum at the
	// versions sing-box v1.14.11 itself requires.
	anytls.RegisterOutbound(output)
	http.RegisterOutbound(output)
	hysteria2.RegisterOutbound(output)
	shadowsocks.RegisterOutbound(output)
	socks.RegisterOutbound(output)
	ssh.RegisterOutbound(output)
	trojan.RegisterOutbound(output)
	tuic.RegisterOutbound(output)
	vless.RegisterOutbound(output)
	vmess.RegisterOutbound(output)

	endpoints := endpoint.NewRegistry()
	wireguard.RegisterEndpoint(endpoints)

	resolver := dns.NewTransportRegistry()
	local.RegisterTransport(resolver)
	transport.RegisterUDP(resolver)
	transport.RegisterTCP(resolver)
	transport.RegisterHTTPS(resolver)
	transport.RegisterTLS(resolver)
	return box.Context(ctx, input, output, endpoints, resolver, boxservice.NewRegistry(), certificate.NewRegistry())
}
