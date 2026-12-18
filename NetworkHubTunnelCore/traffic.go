// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"encoding/json"
	"net"
	"sync/atomic"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/bufio"
	N "github.com/sagernet/sing/common/network"
)

type routeTraffic struct {
	direct trafficDirection
	proxy  trafficDirection
	hits   atomic.Int64
}

var _ adapter.ConnectionTracker = (*routeTraffic)(nil)

type trafficDirection struct {
	up   atomic.Int64
	down atomic.Int64
}

func (t *routeTraffic) direction(rule adapter.Rule, outbound adapter.Outbound) *trafficDirection {
	if rule != nil {
		t.hits.Add(1)
	}
	if outbound.Type() == "direct" {
		return &t.direct
	}
	return &t.proxy
}

func (t *routeTraffic) RoutedConnection(_ context.Context, conn net.Conn, _ adapter.InboundContext, rule adapter.Rule, outbound adapter.Outbound) net.Conn {
	direction := t.direction(rule, outbound)
	return bufio.NewInt64CounterConn(conn, []*atomic.Int64{&direction.up}, []*atomic.Int64{&direction.down})
}

func (t *routeTraffic) RoutedPacketConnection(_ context.Context, conn N.PacketConn, _ adapter.InboundContext, rule adapter.Rule, outbound adapter.Outbound) N.PacketConn {
	direction := t.direction(rule, outbound)
	return bufio.NewInt64CounterPacketConn(conn, []*atomic.Int64{&direction.up}, nil, []*atomic.Int64{&direction.down}, nil)
}

func (t *routeTraffic) RoutedFlow(_ context.Context, _ adapter.InboundContext, rule adapter.Rule, outbound adapter.Outbound) tun.FlowTracker {
	return t.direction(rule, outbound)
}

func (d *trafficDirection) AttachFlow(tun.FlowHandle)     {}
func (d *trafficDirection) CountForward(n int)            { d.up.Add(int64(n)) }
func (d *trafficDirection) CountReverse(n int)            { d.down.Add(int64(n)) }
func (d *trafficDirection) FlowEstablished()              {}
func (d *trafficDirection) CloseFlow(tun.FlowCloseReason) {}

type routeTrafficSnapshot struct {
	DirectUpload   int64 `json:"directUpload"`
	DirectDownload int64 `json:"directDownload"`
	ProxyUpload    int64 `json:"proxyUpload"`
	ProxyDownload  int64 `json:"proxyDownload"`
	RouteMatches   int64 `json:"routeMatches"`
	DroppedPackets int64 `json:"droppedPackets"`
}

// TrafficSnapshot exposes aggregate payload bytes and accepted rule matches.
// It contains no source addresses, destinations, user identifiers or rule text.
func (c *Core) TrafficSnapshot() string {
	c.mu.RLock()
	defer c.mu.RUnlock()
	if c.run == nil {
		return ""
	}
	t := c.run.traffic
	data, _ := json.Marshal(routeTrafficSnapshot{
		DirectUpload: t.direct.up.Load(), DirectDownload: t.direct.down.Load(),
		ProxyUpload: t.proxy.up.Load(), ProxyDownload: t.proxy.down.Load(),
		RouteMatches: t.hits.Load(), DroppedPackets: c.run.packets.dropped.Load(),
	})
	return string(data)
}
