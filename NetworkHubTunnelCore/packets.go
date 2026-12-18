// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"encoding/binary"
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	tun "github.com/sagernet/sing-tun"
)

var _ tun.GVisorTun = (*packetTunnel)(nil)

type packetTunnel struct {
	ctx      context.Context
	cancel   context.CancelFunc
	endpoint *channel.Endpoint
	output   chan []byte
	done     chan struct{}
	once     sync.Once
	dropped  atomic.Int64
}

func newPacketTunnel() *packetTunnel {
	ctx, cancel := context.WithCancel(context.Background())
	p := &packetTunnel{
		ctx: ctx, cancel: cancel, endpoint: channel.New(queueDepth, mtu, ""),
		output: make(chan []byte, queueDepth), done: make(chan struct{}),
	}
	go p.collectOutput()
	return p
}

func (p *packetTunnel) collectOutput() {
	defer close(p.done)
	for {
		packet := p.endpoint.ReadContext(p.ctx)
		if packet == nil {
			return
		}
		_, _ = p.WritePacket(packet)
		packet.DecRef()
	}
}

func (p *packetTunnel) Name() (string, error)                { return "LilaShiftPacketFlow", nil }
func (p *packetTunnel) Start() error                         { return nil }
func (p *packetTunnel) UpdateRouteOptions(tun.Options) error { return errors.ErrUnsupported }

func (p *packetTunnel) Close() error {
	p.once.Do(func() {
		p.cancel()
		<-p.done
		p.endpoint.Close()
	})
	return nil
}

func (p *packetTunnel) Read([]byte) (int, error) { return 0, errors.ErrUnsupported }

func (p *packetTunnel) Write(data []byte) (int, error) {
	if packetFamily(data) == 0 {
		return 0, errors.New("invalid IP packet")
	}
	return p.emit(append([]byte(nil), data...))
}

func (p *packetTunnel) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	return p.endpoint, stack.NICOptions{}, nil
}

func (p *packetTunnel) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	if pkt.Size() < 20 || pkt.Size() > mtu {
		return 0, errors.New("invalid IP packet size")
	}
	raw := make([]byte, 0, pkt.Size())
	for _, part := range pkt.AsSlices() {
		raw = append(raw, part...)
	}
	return p.emit(raw)
}

// emit applies brief backpressure instead of dropping on a momentarily full
// queue: the Swift writer drains in batches, so a short wait absorbs bursts
// (DNS replies, TCP window updates) that an instant drop would turn into
// multi-second retransmit stalls. The wait is bounded so a stalled writer
// cannot wedge the userspace stack, and drops are counted for diagnostics.
func (p *packetTunnel) emit(packet []byte) (int, error) {
	select {
	case p.output <- packet:
		return len(packet), nil
	case <-p.ctx.Done():
		return 0, net.ErrClosed
	default:
	}
	timer := time.NewTimer(25 * time.Millisecond)
	defer timer.Stop()
	select {
	case p.output <- packet:
		return len(packet), nil
	case <-p.ctx.Done():
		return 0, net.ErrClosed
	case <-timer.C:
		p.dropped.Add(1)
		return 0, errors.New("packet flow queue full")
	}
}

func (p *packetTunnel) read(timeout time.Duration) []byte {
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case <-p.ctx.Done():
		return nil
	case <-timer.C:
		return nil
	case packet := <-p.output:
		return packet
	}
}

func (p *packetTunnel) inject(raw []byte) bool {
	protocol := packetFamily(raw)
	if protocol == 0 || p.ctx.Err() != nil {
		return false
	}
	packet := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(raw)})
	defer packet.DecRef()
	p.endpoint.InjectInbound(protocol, packet)
	return true
}

func packetFamily(raw []byte) tcpip.NetworkProtocolNumber {
	if len(raw) < 20 || len(raw) > mtu {
		return 0
	}
	switch raw[0] >> 4 {
	case 4:
		headerLen := int(raw[0]&15) * 4
		if headerLen >= 20 && headerLen <= len(raw) && int(binary.BigEndian.Uint16(raw[2:4])) == len(raw) {
			return header.IPv4ProtocolNumber
		}
	case 6:
		if len(raw) >= 40 && 40+int(binary.BigEndian.Uint16(raw[4:6])) == len(raw) {
			return header.IPv6ProtocolNumber
		}
	}
	return 0
}
