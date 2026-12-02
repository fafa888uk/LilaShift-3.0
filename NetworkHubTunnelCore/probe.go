// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"time"

	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
)

type proxyMeasurement struct {
	Address      string  `json:"address"`
	Milliseconds float64 `json:"milliseconds"`
}

// MeasureProxy explicitly dials the selected proxy tag via the running core.
// It does not use the operating system's default HTTP transport or rule path.
func (c *Core) MeasureProxy() string {
	c.mu.RLock()
	run := c.run
	c.mu.RUnlock()
	if run == nil {
		return ""
	}
	outbound, ok := run.box.Outbound().Outbound("proxy")
	if !ok {
		return ""
	}
	result, err := measureProxy(run.packets.ctx, outbound, "https://api.ipify.org?format=json", nil)
	if err != nil {
		return ""
	}
	data, err := json.Marshal(result)
	if err != nil {
		return ""
	}
	return string(data)
}

func measureProxy(ctx context.Context, outbound adapter.Outbound, url string, tlsConfig *tls.Config) (proxyMeasurement, error) {
	start := time.Now()
	transport := &http.Transport{
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			return outbound.DialContext(ctx, network, M.ParseSocksaddr(address))
		},
		TLSClientConfig:        tlsConfig,
		DisableKeepAlives:      true,
		MaxResponseHeaderBytes: 8192,
		TLSHandshakeTimeout:    5 * time.Second,
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, Timeout: 10 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return proxyMeasurement{}, err
	}
	request.Header.Set("User-Agent", "LilaShift-NetworkHub/5.2")
	response, err := client.Do(request)
	if err != nil {
		return proxyMeasurement{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return proxyMeasurement{}, errors.New("IP lookup rejected")
	}
	raw, err := io.ReadAll(io.LimitReader(response.Body, 4097))
	if err != nil || len(raw) > 4096 {
		return proxyMeasurement{}, errors.New("IP lookup response too large")
	}
	var data struct {
		IP string `json:"ip"`
	}
	if err := json.Unmarshal(raw, &data); err != nil {
		return proxyMeasurement{}, err
	}
	ip, err := netip.ParseAddr(data.IP)
	if err != nil {
		return proxyMeasurement{}, err
	}
	return proxyMeasurement{Address: ip.String(), Milliseconds: float64(time.Since(start)) / float64(time.Millisecond)}, nil
}
