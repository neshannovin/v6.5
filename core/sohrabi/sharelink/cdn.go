// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"encoding/base64"
	"encoding/json"
	"net"
	"net/url"
	"strconv"
	"strings"
)

var cloudflareNets = func() []*net.IPNet {
	var out []*net.IPNet
	for _, c := range []string{"173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22",
		"141.101.64.0/18", "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20", "197.234.240.0/22",
		"198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13", "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22"} {
		_, n, _ := net.ParseCIDR(c)
		out = append(out, n)
	}
	return out
}()

// CleanIPs are Cloudflare anycast edges that often stay reachable from Iranian
// ISPs. They are only alternative *dial addresses*: SNI and Host remain the
// original domain, so TLS still validates the real certificate.
var CleanIPs = []string{"188.114.99.0", "188.114.98.0", "188.114.97.7", "188.114.96.7",
	"162.159.38.233", "104.16.21.229", "190.93.247.33", "104.25.171.203"}

func inCloudflare(ip net.IP) bool {
	for _, n := range cloudflareNets {
		if n.Contains(ip) {
			return true
		}
	}
	return false
}

// CDNFronted reports a Cloudflare-fronted TLS transport whose dial address may be swapped.
func CDNFronted(n Node) bool {
	switch n.Kind {
	case "vless", "vmess", "trojan":
	default:
		return false
	}
	if n.Security != "tls" {
		return false
	}
	switch n.Transport {
	case "ws", "websocket", "grpc", "xhttp", "splithttp", "httpupgrade":
	default:
		return false
	}
	name := strings.ToLower(first(n.SNI, firstHost(n.HostHeader)))
	if name == "" || net.ParseIP(name) != nil {
		return false
	}
	if ip := net.ParseIP(n.Host); ip != nil {
		return inCloudflare(ip)
	}
	return strings.HasSuffix(name, ".workers.dev") || strings.HasSuffix(name, ".pages.dev")
}

// WithDialAddress returns the same link dialing addr, pinning SNI/Host to the
// original names. ok=false means the link form is not rewritable.
func WithDialAddress(n Node, addr string) (string, bool) {
	if net.ParseIP(addr) == nil {
		return "", false
	}
	sni := first(n.SNI, firstHost(n.HostHeader), n.Host)
	hostHeader := first(n.HostHeader, sni)
	raw, frag, _ := strings.Cut(n.Raw, "#")
	body := strings.TrimPrefix(raw, "vmess://")
	if n.Kind == "vmess" && !strings.Contains(strings.SplitN(body, "?", 2)[0], "@") {
		b, err := decode64(body)
		if err != nil {
			return "", false
		}
		var doc map[string]any
		if json.Unmarshal(b, &doc) != nil {
			return "", false
		}
		doc["add"] = addr
		if s, _ := doc["sni"].(string); s == "" {
			doc["sni"] = sni
		}
		if h, _ := doc["host"].(string); h == "" {
			doc["host"] = hostHeader
		}
		enc, _ := json.Marshal(doc)
		return "vmess://" + base64.StdEncoding.EncodeToString(enc), true
	}
	at := strings.LastIndexByte(raw, '@')
	if at < 0 {
		return "", false
	}
	rest := raw[at+1:]
	endHost := len(rest)
	if i := strings.IndexAny(rest, "/?"); i >= 0 {
		endHost = i
	}
	tail := rest[endHost:]
	if n.Query["sni"] == "" {
		tail = addQuery(tail, "sni", sni)
	}
	if n.Query["host"] == "" && n.Transport != "grpc" {
		tail = addQuery(tail, "host", hostHeader)
	}
	out := raw[:at+1] + net.JoinHostPort(addr, strconv.Itoa(n.Port)) + tail
	if frag != "" {
		out += "#" + frag
	}
	return out, true
}

func addQuery(tail, key, value string) string {
	if value == "" {
		return tail
	}
	sep := "?"
	if strings.Contains(tail, "?") {
		sep = "&"
	}
	return tail + sep + key + "=" + url.QueryEscape(value)
}
