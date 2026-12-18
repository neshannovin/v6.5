// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"encoding/json"
	"runtime"
)

// Serverless-for-Iran (XTLS/Xray-examples, patterniha): no remote server.
// TCP/TLS is fragmented locally and QUIC/UDP 443 is preceded by random noise
// packets. It does not hide the user's IP and is not an anonymity tool.
//
//	serverless://?mode=fragA|fragB|tls&dns=doh|doh-google|doh-quad9&noise=on|off#Serverless
func normalizeServerless(q map[string]string) {
	q["mode"] = choice(q["mode"], "fragA", "fragA", "fragB", "tls")
	q["dns"] = choice(q["dns"], "doh", "doh", "doh-google", "doh-quad9")
	q["noise"] = choice(q["noise"], "on", "on", "off")
}

func serverlessFragment(mode string) []any {
	direct := func(tag string, frag map[string]any, dialer string) map[string]any {
		out := map[string]any{"tag": tag, "protocol": "freedom",
			"settings": map[string]any{"domainStrategy": "ForceIP", "fragment": frag}}
		if dialer != "" {
			out["streamSettings"] = map[string]any{"sockopt": map[string]any{"dialerProxy": dialer}}
		}
		return out
	}
	full := map[string]any{"packets": "1-1", "length": "1", "interval": "4", "maxSplit": "517"}
	switch mode {
	case "fragB":
		return []any{
			direct("proxy", map[string]any{"packets": "1-1", "length": "130", "interval": "560", "maxSplit": "4"}, "sl-chain-skip"),
			direct("sl-chain-skip", map[string]any{"packets": "2-4", "length": "1", "interval": "4", "maxSplit": "130"}, ""),
		}
	case "tls":
		return []any{
			direct("proxy", map[string]any{"packets": "tlshello", "length": "6", "interval": "0"}, "sl-full"),
			direct("sl-full", full, ""),
		}
	default:
		return []any{direct("proxy", full, "")}
	}
}

func buildServerless(n Node, o Options) ([]byte, error) {
	q := map[string]string{}
	for k, v := range n.Query {
		q[k] = v
	}
	normalizeServerless(q)
	outbounds := serverlessFragment(q["mode"])
	noises := make([]any, 0, 16)
	for i := 0; i < 16; i++ {
		noises = append(noises, map[string]any{"type": "rand", "packet": "1250", "delay": "10"})
	}
	outbounds = append(outbounds,
		map[string]any{"tag": "direct", "protocol": "freedom", "settings": map[string]any{"domainStrategy": ipStrategy(o.BlockIPv6)}},
		map[string]any{"tag": "sl-udp-noise", "protocol": "freedom", "settings": map[string]any{"domainStrategy": ipStrategy(true), "noises": noises}},
		map[string]any{"tag": "block", "protocol": "blackhole", "settings": map[string]any{}},
		map[string]any{"tag": "dns-out", "protocol": "dns", "settings": map[string]any{"nonIPQuery": "reject"}},
	)
	rules, err := routingRules(o)
	if err != nil {
		return nil, err
	}
	// routingRules always ends with the catch-all proxy rule; UDP goes first.
	catchAll := rules[len(rules)-1]
	rules = rules[:len(rules)-1]
	field := func(m map[string]any) map[string]any { m["type"] = "field"; return m }
	if q["noise"] == "on" {
		rules = append(rules, field(map[string]any{"network": "udp", "port": "443", "outboundTag": "sl-udp-noise"}))
	}
	rules = append(rules, field(map[string]any{"network": "udp", "outboundTag": "direct"}), catchAll)
	dns := []string{"https://1.1.1.1/dns-query", "https://1.0.0.1/dns-query"}
	switch q["dns"] {
	case "doh-google":
		dns = []string{"https://8.8.8.8/dns-query", "https://8.8.4.4/dns-query"}
	case "doh-quad9":
		dns = []string{"https://9.9.9.9/dns-query"}
	}
	cfg := map[string]any{
		"log":       map[string]any{"loglevel": "warning"},
		"inbounds":  socksInbounds(o),
		"outbounds": outbounds,
		"dns":       map[string]any{"servers": dns, "queryStrategy": dnsStrategy(o.BlockIPv6), "tag": "dns-via-proxy", "disableFallback": true},
		"routing":   map[string]any{"domainStrategy": "AsIs", "rules": rules},
		"policy":    lowMemoryPolicy(),
	}
	return json.Marshal(cfg)
}

// lowMemoryPolicy keeps idle connections and per-connection buffers small.
// bufferSize is KiB per connection: small on phones, roomier on desktop.
func lowMemoryPolicy() map[string]any {
	buffer := 256
	if runtime.GOOS == "android" {
		buffer = 64
	}
	return map[string]any{"levels": map[string]any{"0": map[string]any{
		"handshake": 8, "connIdle": 240, "uplinkOnly": 2, "downlinkOnly": 5, "bufferSize": buffer}}}
}

func socksInbounds(o Options) []any {
	inbounds := []any{map[string]any{
		"tag": "socks-in", "listen": "127.0.0.1", "port": o.SocksPort, "protocol": "socks",
		"settings": map[string]any{"auth": "noauth", "udp": true, "ip": "127.0.0.1"},
		"sniffing": map[string]any{"enabled": true, "destOverride": []string{"http", "tls", "quic"}, "routeOnly": true},
	}}
	if o.HTTPPort > 0 {
		inbounds = append(inbounds, map[string]any{"tag": "http-in", "listen": "127.0.0.1", "port": o.HTTPPort, "protocol": "http", "settings": map[string]any{}})
	}
	return inbounds
}
