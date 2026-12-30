// SPDX-License-Identifier: GPL-3.0-only
// Package hubcore connects sing-box's userspace IP stack to a raw packet API.
package hubcore

import (
	"errors"
	"fmt"
	"runtime/debug"
	"sync"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
)

const (
	maxConfigBytes = 4 * 1024 * 1024
	// 1280 is the IPv6 minimum MTU: smaller packets and queues keep the
	// packet-tunnel extension (jetsam limit ~50 MB) from being killed
	// under burst traffic from other apps, which users saw as the VPN
	// dropping within a minute of switching apps.
	mtu        = 1280
	queueDepth = 128
)

type Core struct {
	mu  sync.RWMutex
	run *runningCore
}

type runningCore struct {
	box     *box.Box
	packets *packetTunnel
	traffic *routeTraffic
}

func init() { applyMemoryBudget() }

// applyMemoryBudget caps the Go heap well below the extension jetsam
// limit and collects more eagerly; sing-box + gVisor otherwise grow
// until iOS terminates the extension in the background. The heap cap
// alone does not bound resident memory: the runtime, goroutine
// stacks, gVisor buffers and the Swift host sit outside it, so the
// cap keeps a wide margin under the ~50 MB limit — at 42 MB the
// extension was still jetsam-killed after ~20 minutes of active use
// (user report, 2026-12-24: VPN switch off, manual reconnect),
// which is why the budget tightened to 32 MB with a lower GC
// target.
func applyMemoryBudget() {
	debug.SetMemoryLimit(32 << 20)
	debug.SetGCPercent(30)
}

func NewCore() *Core { return &Core{} }

// TrimMemory returns freed heap pages to the OS on memory pressure.
func (c *Core) TrimMemory() { debug.FreeOSMemory() }

// Start installs exactly one userspace TUN inbound. The native caller applies
// device routes before handing over any packets. Config comes from the app's
// config builder; it is never loaded from a subscription by the extension.
func (c *Core) Start(config string) error {
	applyMemoryBudget()
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.run != nil {
		return errors.New("packet core already running")
	}
	if len(config) == 0 || len(config) > maxConfigBytes {
		return errors.New("packet core configuration size invalid")
	}

	packets := newPacketTunnel()
	ctx := packetCoreContext(service.ContextWithDefaultRegistry(packets.ctx))
	ctx = service.ContextWith[adapter.PlatformInterface](ctx, &packetPlatform{packets: packets})
	options, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(config))
	if err != nil {
		_ = packets.Close()
		return fmt.Errorf("packet core configuration rejected: %w", err)
	}
	if len(options.Inbounds) != 1 || options.Inbounds[0].Type != "tun" ||
		len(options.Services) != 0 || !validMobileEndpoints(options.Endpoints) || options.Experimental != nil {
		_ = packets.Close()
		return errors.New("packet core configuration shape rejected")
	}
	options.Log = &option.LogOptions{Disabled: true}
	instance, err := box.New(box.Options{Options: options, Context: ctx})
	if err != nil {
		_ = packets.Close()
		return fmt.Errorf("packet core initialization failed: %w", err)
	}
	traffic := &routeTraffic{}
	instance.Router().AppendTracker(traffic)
	if err := instance.Start(); err != nil {
		_ = instance.Close()
		_ = packets.Close()
		return fmt.Errorf("packet core startup failed: %w", err)
	}
	c.run = &runningCore{box: instance, packets: packets, traffic: traffic}
	return nil
}

// The app emits at most eight client-only userspace WireGuard endpoints.
// Keep the startup guard narrow: registration alone does not imply that
// arbitrary endpoint kinds or system interfaces belong in an extension.
func validMobileEndpoints(endpoints []option.Endpoint) bool {
	if len(endpoints) > 8 {
		return false
	}
	for _, e := range endpoints {
		wg, ok := e.Options.(*option.WireGuardEndpointOptions)
		if e.Type != "wireguard" || !ok || wg == nil || wg.System || wg.ListenPort != 0 ||
			len(wg.Peers) == 0 || len(wg.Address) == 0 {
			return false
		}
	}
	return true
}

func (c *Core) Stop() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.run == nil {
		return
	}
	_ = c.run.box.Close()
	_ = c.run.packets.Close()
	c.run = nil
}

func (c *Core) NetworkChanged() {
	c.mu.RLock()
	defer c.mu.RUnlock()
	if c.run != nil {
		c.run.box.Network().ResetNetwork(c.run.packets.ctx)
	}
}

func (c *Core) InjectPacket(packet []byte) bool {
	c.mu.RLock()
	defer c.mu.RUnlock()
	return c.run != nil && c.run.packets.inject(packet)
}

// ReadPacket returns a single raw IP packet. Zero drains without waiting. The timeout is capped so that a
// blocked Swift worker can always recheck cancellation.
func (c *Core) ReadPacket(timeoutMillis int32) []byte {
	c.mu.RLock()
	run := c.run
	c.mu.RUnlock()
	if run == nil {
		return nil
	}
	return run.packets.read(time.Duration(max(0, min(timeoutMillis, 250))) * time.Millisecond)
}
