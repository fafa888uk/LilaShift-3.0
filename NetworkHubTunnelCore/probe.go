// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"regexp"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"syscall"
	"time"

	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
)

type proxyMeasurement struct {
	Address      string  `json:"address,omitempty"`
	Milliseconds float64 `json:"milliseconds,omitempty"`
	// Error is a stable machine-readable category so the app can show a
	// specific Simplified Chinese diagnosis instead of a bare failure.
	// Detail carries the underlying error text for on-device
	// debugging, redacted: node credentials, subscription URLs and
	// UUIDs must never reach the UI or a shared diagnostic.
	Error  string `json:"error,omitempty"`
	Detail string `json:"detail,omitempty"`
}

func measurementFailure(category string, err error) string {
	result := proxyMeasurement{Error: category}
	if err != nil {
		result.Detail = redactProbeDetail(err.Error())
	}
	data, marshalErr := json.Marshal(result)
	if marshalErr != nil {
		return `{"error":"unknown"}`
	}
	return string(data)
}

var (
	probeURLPattern   = regexp.MustCompile(`[a-zA-Z][a-zA-Z0-9+.-]*://[^\s"'<>]+`)
	probeUUIDPattern  = regexp.MustCompile(`(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}`)
	probeTokenPattern = regexp.MustCompile(`[A-Za-z0-9+/=_-]{32,}`)
)

// redactProbeDetail strips anything credential-shaped from a dialer
// error before it is shown: full URLs (subscription links, proxy
// URIs with embedded passwords), UUIDs (node identities) and long
// opaque tokens. Host names and the failure wording stay, which is
// what makes the detail useful on device.
func redactProbeDetail(detail string) string {
	detail = probeURLPattern.ReplaceAllString(detail, "[url]")
	detail = probeUUIDPattern.ReplaceAllString(detail, "[uuid]")
	detail = probeTokenPattern.ReplaceAllString(detail, "[token]")
	if len(detail) > 240 {
		detail = detail[:240]
	}
	return detail
}

// classifyProbeError buckets a measurement failure by the stage that broke:
// name resolution, reaching the node, the TLS handshake to the probe target,
// or the HTTP exchange itself. The categories are part of the app-facing
// contract; keep them stable.
func classifyProbeError(err error) string {
	if err == nil {
		return ""
	}
	var dnsError *net.DNSError
	if errors.As(err, &dnsError) {
		return "dns"
	}
	if errors.Is(err, context.DeadlineExceeded) {
		return "timeout"
	}
	if errors.Is(err, context.Canceled) {
		return "canceled"
	}
	var recordError tls.RecordHeaderError
	var certificateError x509.CertificateInvalidError
	var hostnameError x509.HostnameError
	var authorityError x509.UnknownAuthorityError
	if errors.As(err, &recordError) || errors.As(err, &certificateError) ||
		errors.As(err, &hostnameError) || errors.As(err, &authorityError) {
		return "tls"
	}
	if errors.Is(err, syscall.ECONNREFUSED) {
		return "connect_refused"
	}
	if errors.Is(err, syscall.ECONNRESET) || errors.Is(err, syscall.EPIPE) {
		return "connect_reset"
	}
	if errors.Is(err, syscall.EHOSTUNREACH) || errors.Is(err, syscall.ENETUNREACH) {
		return "unreachable"
	}
	var netError net.Error
	if errors.As(err, &netError) && netError.Timeout() {
		return "timeout"
	}
	// Proxy protocol errors surface as plain text from the outbound dialer.
	text := strings.ToLower(err.Error())
	switch {
	case strings.Contains(text, "lookup") || strings.Contains(text, "no such host") ||
		strings.Contains(text, "server misbehaving") || strings.Contains(text, "dns"):
		return "dns"
	case strings.Contains(text, "tls") || strings.Contains(text, "certificate") ||
		strings.Contains(text, "handshake"):
		return "tls"
	case strings.Contains(text, "connection refused"):
		return "connect_refused"
	case strings.Contains(text, "connection reset") || strings.Contains(text, "broken pipe") ||
		strings.Contains(text, "unexpected eof") || strings.Contains(text, "eof"):
		return "connect_reset"
	case strings.Contains(text, "i/o timeout") || strings.Contains(text, "deadline exceeded") ||
		strings.Contains(text, "timed out"):
		return "timeout"
	case strings.Contains(text, "unreachable") || strings.Contains(text, "no route"):
		return "unreachable"
	case strings.Contains(text, "authentication") || strings.Contains(text, "auth") ||
		strings.Contains(text, "password") || strings.Contains(text, "uuid"):
		return "auth"
	}
	return "unknown"
}

var (
	errProbeHTTPStatus = errors.New("IP lookup rejected")
	errProbeBadBody    = errors.New("IP lookup response invalid")
)

// MeasureProxy explicitly dials the selected proxy tag via the running core.
// It does not use the operating system's default HTTP transport or rule path.
// It always returns JSON: either the egress address, or an error category.
func (c *Core) MeasureProxy() string {
	c.mu.RLock()
	run := c.run
	c.mu.RUnlock()
	if run == nil {
		return measurementFailure("not_running", nil)
	}
	outbound, ok := run.box.Outbound().Outbound("proxy")
	if !ok {
		return measurementFailure("no_proxy", nil)
	}
	result, err := measureProxy(run.packets.ctx, outbound, "https://api.ipify.org?format=json", nil)
	if err != nil {
		category := classifyProbeError(err)
		if errors.Is(err, errProbeHTTPStatus) {
			category = "http_status"
		} else if errors.Is(err, errProbeBadBody) {
			category = "bad_response"
		}
		return measurementFailure(category, err)
	}
	data, err := json.Marshal(result)
	if err != nil {
		return measurementFailure("unknown", err)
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
		return proxyMeasurement{}, errProbeHTTPStatus
	}
	raw, err := io.ReadAll(io.LimitReader(response.Body, 4097))
	if err != nil || len(raw) > 4096 {
		return proxyMeasurement{}, errProbeBadBody
	}
	var data struct {
		IP string `json:"ip"`
	}
	if err := json.Unmarshal(raw, &data); err != nil {
		return proxyMeasurement{}, errProbeBadBody
	}
	ip, err := netip.ParseAddr(data.IP)
	if err != nil {
		return proxyMeasurement{}, errProbeBadBody
	}
	return proxyMeasurement{Address: ip.String(), Milliseconds: float64(time.Since(start)) / float64(time.Millisecond)}, nil
}
