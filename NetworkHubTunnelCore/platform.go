// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"errors"
	"net/netip"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/logger"
)

var _ adapter.PlatformInterface = (*packetPlatform)(nil)

// Packet Flow owns network settings. Only the gVisor inbound provided by the
// app may use this packet source; the core does not open a TUN device.
type packetPlatform struct {
	packets   *packetTunnel
	addresses []netip.Addr
}

func (*packetPlatform) Initialize(adapter.NetworkManager) error     { return nil }
func (*packetPlatform) UsePlatformAutoDetectInterfaceControl() bool { return false }
func (*packetPlatform) AutoDetectInterfaceControl(int) error        { return errors.ErrUnsupported }
func (*packetPlatform) UsePlatformInterface() bool                  { return true }
func (p *packetPlatform) OpenInterface(options *tun.Options, platform option.TunPlatformOptions) (tun.Tun, error) {
	if options.MTU != mtu || options.FileDescriptor != 0 || platform.HTTPProxy != nil {
		return nil, errors.ErrUnsupported
	}
	options.Name, _ = p.packets.Name()
	for _, addresses := range [][]netip.Prefix{options.Inet4Address, options.Inet6Address} {
		for _, address := range addresses {
			p.addresses = append(p.addresses, address.Addr())
		}
	}
	return p.packets, nil
}

func (*packetPlatform) ProcessPlatformOptions(option.TunPlatformOptions) error { return nil }
func (*packetPlatform) UsePlatformDefaultInterfaceMonitor() bool               { return true }
func (*packetPlatform) CreateDefaultInterfaceMonitor(logger.Logger) tun.DefaultInterfaceMonitor {
	return nil
}
func (*packetPlatform) UsePlatformNetworkInterfaces() bool { return false }
func (*packetPlatform) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	return nil, errors.ErrUnsupported
}
func (*packetPlatform) UnderNetworkExtension() bool                     { return true }
func (*packetPlatform) UnderAppStore() bool                             { return false }
func (*packetPlatform) NetworkExtensionIncludeAllNetworks() bool        { return false }
func (*packetPlatform) ClearDNSCache()                                  {}
func (*packetPlatform) RequestPermissionForWIFIState() error            { return errors.ErrUnsupported }
func (*packetPlatform) ReadWIFIState(context.Context) adapter.WIFIState { return adapter.WIFIState{} }
func (*packetPlatform) UsePlatformConnectionOwnerFinder() bool          { return false }
func (*packetPlatform) FindConnectionOwner(*adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	return nil, errors.ErrUnsupported
}
func (*packetPlatform) UsePlatformWIFIMonitor() bool                 { return false }
func (*packetPlatform) UsePlatformNotification() bool                { return false }
func (*packetPlatform) SendNotification(*adapter.Notification) error { return errors.ErrUnsupported }
func (*packetPlatform) CancelNotification(string, int32) error       { return errors.ErrUnsupported }
func (p *packetPlatform) MyInterfaceAddress() []netip.Addr           { return p.addresses }
func (*packetPlatform) UsePlatformNeighborResolver() bool            { return false }
func (*packetPlatform) StartNeighborMonitor(adapter.NeighborUpdateListener) error {
	return errors.ErrUnsupported
}
func (*packetPlatform) CloseNeighborMonitor(adapter.NeighborUpdateListener) error {
	return errors.ErrUnsupported
}
func (*packetPlatform) UsePlatformShell() bool    { return false }
func (*packetPlatform) CheckPlatformShell() error { return errors.ErrUnsupported }
func (*packetPlatform) OpenShellSession(*adapter.PlatformUser, string, []string, string, int32, int32) (adapter.ShellSession, error) {
	return nil, errors.ErrUnsupported
}
func (*packetPlatform) LookupUser(string) (*adapter.PlatformUser, error) {
	return nil, errors.ErrUnsupported
}
func (*packetPlatform) LookupSFTPServer() (string, error)     { return "", errors.ErrUnsupported }
func (*packetPlatform) ReadSystemSSHHostKey() ([]byte, error) { return nil, errors.ErrUnsupported }
func (*packetPlatform) TailscaleHostname() string             { return "" }
func (*packetPlatform) UsePlatformBridge() bool               { return false }
func (*packetPlatform) CreateBridge(adapter.BridgeOptions) (adapter.BridgeSession, error) {
	return nil, errors.ErrUnsupported
}
