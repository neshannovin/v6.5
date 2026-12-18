// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"sort"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

// DecodeStats describes what a subscription contained. It never includes
// links, hosts or credentials, so it is safe to show and log.
type DecodeStats struct {
	Format       string `json:"format"`
	Accepted     int    `json:"accepted"`
	Unsupported  int    `json:"unsupported"`
	Placeholders int    `json:"placeholders"`
	Duplicates   int    `json:"duplicates"`
}

// MaxSubscriptionNodes bounds memory for very large public aggregators.
const MaxSubscriptionNodes = 5000

// DecodeSubscription accepts plain or base64 link lists, Clash/Mihomo YAML,
// sing-box JSON, Xray JSON (single or array), SIP008 and WireGuard .conf.
// Unsupported or malformed lines are skipped instead of failing the whole
// subscription; panel "info" placeholders (0.0.0.0:1 etc.) are dropped.
func DecodeSubscription(raw string) ([]Node, error) {
	nodes, _, err := DecodeSubscriptionStats(raw)
	return nodes, err
}

func DecodeSubscriptionStats(raw string) ([]Node, DecodeStats, error) {
	return decodeSubscription(raw, 0)
}

func decodeSubscription(raw string, depth int) ([]Node, DecodeStats, error) {
	var st DecodeStats
	raw = strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
	if len(raw) > 8<<20 {
		return nil, st, errors.New("subscription exceeds 8 MiB")
	}
	if raw == "" {
		return nil, st, errors.New("subscription is empty")
	}
	var links []string
	var err error
	switch {
	case looksWireGuardINI(raw): // before JSON: "[Interface]" starts with '['
		st.Format = "wireguard-conf"
		links, err = wireGuardINILinks(raw)
	case looksJSON(raw):
		st.Format = "json"
		links, err = jsonLinks(raw)
	case looksClash(raw):
		st.Format = "clash"
		links, err = clashLinks(raw)
	case !strings.Contains(raw, "://"):
		b, e := decode64(raw)
		if e != nil || depth > 1 {
			return nil, st, errors.New("unrecognised subscription format")
		}
		nodes, inner, e := decodeSubscription(string(b), depth+1)
		if inner.Format == "links" {
			inner.Format = "base64"
		}
		return nodes, inner, e
	default:
		st.Format = "links"
		links = splitLinks(raw)
	}
	if err != nil {
		return nil, st, err
	}
	nodes := make([]Node, 0, min(len(links), MaxSubscriptionNodes))
	seen := make(map[string]bool, len(links))
	for _, line := range links {
		n, e := Parse(line)
		if e != nil {
			st.Unsupported++
			continue
		}
		if IsPlaceholder(n) {
			st.Placeholders++
			continue
		}
		key := DedupeKey(n)
		if seen[key] {
			st.Duplicates++
			continue
		}
		seen[key] = true
		nodes = append(nodes, n)
		if len(nodes) >= MaxSubscriptionNodes {
			break
		}
	}
	st.Accepted = len(nodes)
	if len(nodes) == 0 {
		if st.Unsupported > 0 {
			return nil, st, fmt.Errorf("subscription has no supported proxy links (%d unsupported entries)", st.Unsupported)
		}
		return nil, st, errors.New("subscription contains no proxy links")
	}
	return nodes, st, nil
}

func looksJSON(s string) bool { return strings.HasPrefix(s, "{") || strings.HasPrefix(s, "[") }
func looksClash(s string) bool {
	for _, line := range strings.SplitN(s, "\n", 400) {
		if strings.HasPrefix(strings.TrimSpace(line), "proxies:") {
			return true
		}
	}
	return false
}
func looksWireGuardINI(s string) bool {
	return strings.Contains(s, "[Interface]") && strings.Contains(s, "[Peer]")
}

// splitLinks accepts one link per line, and also several links separated by
// whitespace on one line (common in Telegram exports).
func splitLinks(raw string) []string {
	var out []string
	for _, line := range strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) > 1 {
			for _, f := range fields {
				if strings.Contains(f, "://") {
					out = append(out, f)
				}
			}
			continue
		}
		out = append(out, line)
	}
	return out
}

// IsPlaceholder reports panel banner/usage entries and unreachable endpoints.
func IsPlaceholder(n Node) bool {
	switch n.Kind {
	case "aether", "serverless", "warp":
		return false
	}
	h := strings.ToLower(strings.Trim(n.Host, "[]"))
	if h == "" || h == "localhost" || n.Port <= 1 {
		return true
	}
	if ip := net.ParseIP(h); ip != nil {
		return ip.IsUnspecified() || ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsMulticast()
	}
	return false
}

// DedupeKey identifies the same server/credential/transport tuple across
// subscriptions that only rename it.
func DedupeKey(n Node) string {
	if n.Kind == "aether" || n.Kind == "serverless" || n.Kind == "warp" {
		base, _, _ := strings.Cut(n.Raw, "#")
		return base
	}
	return strings.Join([]string{n.Kind, strings.ToLower(n.Host), strconv.Itoa(n.Port), n.UUID, n.Password,
		n.Method, n.Transport, n.Security, strings.ToLower(n.SNI), n.Path, strings.ToLower(n.HostHeader),
		n.ServiceName, n.PublicKey, n.ShortID, n.Flow}, "|")
}

// ---------------------------------------------------------------- builders

type linkSpec struct {
	kind, name, host string
	port             int
	user             string // already escaped userinfo
	q                map[string]string
}

func esc(s string) string { return strings.ReplaceAll(url.QueryEscape(s), "+", "%20") }

func (s linkSpec) String() string {
	if s.host == "" || s.port < 1 || s.port > 65535 {
		return ""
	}
	var b strings.Builder
	b.WriteString(s.kind + "://")
	if s.user != "" {
		b.WriteString(s.user + "@")
	}
	b.WriteString(net.JoinHostPort(strings.Trim(s.host, "[]"), strconv.Itoa(s.port)))
	keys := make([]string, 0, len(s.q))
	for k, v := range s.q {
		if v != "" {
			keys = append(keys, k)
		}
	}
	sort.Strings(keys)
	for i, k := range keys {
		if i == 0 {
			b.WriteByte('?')
		} else {
			b.WriteByte('&')
		}
		b.WriteString(k + "=" + esc(s.q[k]))
	}
	if s.name != "" {
		b.WriteString("#" + esc(s.name))
	}
	return b.String()
}

func anyStr(v any) string {
	switch x := v.(type) {
	case nil:
		return ""
	case string:
		return x
	case bool:
		if x {
			return "true"
		}
		return "false"
	case int:
		return strconv.Itoa(x)
	case int64:
		return strconv.FormatInt(x, 10)
	case float64:
		return strconv.FormatFloat(x, 'f', -1, 64)
	case json.Number:
		return x.String()
	case []any:
		parts := make([]string, 0, len(x))
		for _, p := range x {
			if s := anyStr(p); s != "" {
				parts = append(parts, s)
			}
		}
		return strings.Join(parts, ",")
	}
	return fmt.Sprint(v)
}
func anyMap(v any) map[string]any {
	switch x := v.(type) {
	case map[string]any:
		return x
	case map[any]any:
		out := make(map[string]any, len(x))
		for k, val := range x {
			out[fmt.Sprint(k)] = val
		}
		return out
	}
	return nil
}
func get(m map[string]any, keys ...string) any {
	cur := any(m)
	for _, k := range keys {
		mm := anyMap(cur)
		if mm == nil {
			return nil
		}
		cur = mm[k]
	}
	return cur
}
func gs(m map[string]any, keys ...string) string { return anyStr(get(m, keys...)) }
func gi(m map[string]any, keys ...string) int    { v, _ := strconv.Atoi(gs(m, keys...)); return v }
func gb(m map[string]any, keys ...string) bool   { return gs(m, keys...) == "true" }
func list(v any) []any {
	if l, ok := v.([]any); ok {
		return l
	}
	return nil
}

func userPass(kind, user, pass string) string {
	if kind == "ss" {
		return base64.RawURLEncoding.EncodeToString([]byte(user + ":" + pass))
	}
	if pass != "" {
		return esc(user) + ":" + esc(pass)
	}
	return esc(user)
}

// ---------------------------------------------------------------- JSON

func jsonLinks(raw string) ([]string, error) {
	dec := json.NewDecoder(strings.NewReader(raw))
	dec.UseNumber()
	var doc any
	if err := dec.Decode(&doc); err != nil {
		return nil, errors.New("invalid JSON subscription")
	}
	var out []string
	var walk func(v any, name string, depth int)
	walk = func(v any, name string, depth int) {
		if depth > 3 {
			return
		}
		if arr := list(v); arr != nil {
			for _, item := range arr {
				walk(item, name, depth+1)
			}
			return
		}
		m := anyMap(v)
		if m == nil {
			return
		}
		if remarks := gs(m, "remarks"); remarks != "" {
			name = remarks
		}
		if obs := list(m["outbounds"]); obs != nil {
			for _, o := range obs {
				om := anyMap(o)
				if om == nil {
					continue
				}
				if om["type"] != nil {
					if l := singBoxLink(om); l != "" {
						out = append(out, l)
					}
				} else if om["protocol"] != nil {
					if l := xrayLink(om, name); l != "" {
						out = append(out, l)
					}
				}
			}
			return
		}
		if servers := list(m["servers"]); servers != nil { // SIP008
			for _, s := range servers {
				sm := anyMap(s)
				if sm == nil {
					continue
				}
				l := linkSpec{kind: "ss", name: first(gs(sm, "remarks"), gs(sm, "name")), host: gs(sm, "server"), port: gi(sm, "server_port"),
					user: userPass("ss", gs(sm, "method"), gs(sm, "password"))}.String()
				if l != "" {
					out = append(out, l)
				}
			}
			return
		}
		if proxies := list(m["proxies"]); proxies != nil {
			for _, p := range proxies {
				if l := clashLink(anyMap(p)); l != "" {
					out = append(out, l)
				}
			}
			return
		}
		if m["type"] != nil && m["server"] != nil {
			if l := singBoxLink(m); l != "" {
				out = append(out, l)
			}
		}
	}
	walk(doc, "", 0)
	return out, nil
}

func singBoxLink(m map[string]any) string {
	kind := gs(m, "type")
	q := map[string]string{}
	s := linkSpec{name: gs(m, "tag"), host: gs(m, "server"), port: gi(m, "server_port"), q: q}
	if tls := anyMap(m["tls"]); tls != nil && gb(tls, "enabled") {
		q["security"] = "tls"
		q["sni"] = gs(tls, "server_name")
		q["alpn"] = gs(tls, "alpn")
		q["fp"] = gs(tls, "utls", "fingerprint")
		if gb(tls, "insecure") {
			q["allowInsecure"] = "1"
		}
		if r := anyMap(tls["reality"]); r != nil && gb(r, "enabled") {
			q["security"] = "reality"
			q["pbk"] = gs(r, "public_key")
			q["sid"] = gs(r, "short_id")
		}
	}
	if t := anyMap(m["transport"]); t != nil {
		switch gs(t, "type") {
		case "ws":
			q["type"] = "ws"
			q["path"] = gs(t, "path")
			q["host"] = first(gs(t, "headers", "Host"), gs(t, "headers", "host"))
			if ed := gi(t, "max_early_data"); ed > 0 && !strings.Contains(q["path"], "ed=") {
				sep := "?"
				if strings.Contains(q["path"], "?") {
					sep = "&"
				}
				q["path"] += sep + "ed=" + strconv.Itoa(ed)
			}
		case "grpc":
			q["type"] = "grpc"
			q["serviceName"] = gs(t, "service_name")
		case "httpupgrade":
			q["type"] = "httpupgrade"
			q["path"] = gs(t, "path")
			q["host"] = gs(t, "host")
		case "http":
			q["type"] = "http"
			q["path"] = gs(t, "path")
			q["host"] = gs(t, "host")
		}
	}
	switch kind {
	case "vless":
		s.kind = "vless"
		s.user = esc(gs(m, "uuid"))
		q["encryption"] = "none"
		q["flow"] = gs(m, "flow")
	case "vmess":
		s.kind = "vmess"
		s.user = esc(gs(m, "uuid"))
		q["scy"] = first(gs(m, "security"), "auto")
		if aid := gi(m, "alter_id"); aid != 0 {
			return "" // legacy alterId is unsupported by current Xray
		}
	case "trojan":
		s.kind = "trojan"
		s.user = esc(gs(m, "password"))
		if q["security"] == "" {
			q["security"] = "none"
		}
	case "shadowsocks":
		s.kind = "ss"
		s.user = userPass("ss", gs(m, "method"), gs(m, "password"))
	case "hysteria2":
		s.kind = "hysteria2"
		s.user = esc(gs(m, "password"))
		delete(q, "security")
	case "socks":
		s.kind = "socks"
		if u := gs(m, "username"); u != "" {
			s.user = userPass("socks", u, gs(m, "password"))
		}
	case "wireguard":
		peer := m
		if peers := list(m["peers"]); len(peers) > 0 {
			if pm := anyMap(peers[0]); pm != nil {
				peer = pm
				s.host, s.port = first(gs(pm, "server"), gs(pm, "address")), first2(gi(pm, "server_port"), gi(pm, "port"))
			}
		}
		s.kind = "wireguard"
		s.user = esc(gs(m, "private_key"))
		q["publickey"] = first(gs(peer, "peer_public_key"), gs(peer, "public_key"))
		q["presharedkey"] = first(gs(peer, "pre_shared_key"), gs(m, "pre_shared_key"))
		q["address"] = first(gs(m, "local_address"), gs(m, "address"))
		q["reserved"] = gs(peer, "reserved")
		if mtu := gi(m, "mtu"); mtu > 0 {
			q["mtu"] = strconv.Itoa(mtu)
		}
		delete(q, "security")
	default:
		return ""
	}
	return s.String()
}

func first2(values ...int) int {
	for _, v := range values {
		if v != 0 {
			return v
		}
	}
	return 0
}

func xrayLink(m map[string]any, name string) string {
	protocol := gs(m, "protocol")
	settings := anyMap(m["settings"])
	if settings == nil {
		return ""
	}
	q := map[string]string{}
	s := linkSpec{name: first(name, gs(m, "tag")), q: q}
	switch protocol {
	case "vless", "vmess":
		vnext := list(settings["vnext"])
		var server, user map[string]any
		if len(vnext) > 0 {
			server = anyMap(vnext[0])
			if users := list(server["users"]); len(users) > 0 {
				user = anyMap(users[0])
			}
		} else if settings["address"] != nil { // newer flat form
			server, user = settings, settings
		}
		if server == nil || user == nil {
			return ""
		}
		s.kind, s.host, s.port, s.user = protocol, gs(server, "address"), gi(server, "port"), esc(gs(user, "id"))
		if protocol == "vless" {
			q["encryption"] = first(gs(user, "encryption"), "none")
			q["flow"] = gs(user, "flow")
		} else {
			q["scy"] = first(gs(user, "security"), "auto")
			if gi(user, "alterId") != 0 {
				return ""
			}
		}
	case "trojan", "shadowsocks":
		servers := list(settings["servers"])
		var server map[string]any
		if len(servers) > 0 {
			server = anyMap(servers[0])
		} else if settings["address"] != nil {
			server = settings
		}
		if server == nil {
			return ""
		}
		s.host, s.port = gs(server, "address"), gi(server, "port")
		if protocol == "trojan" {
			s.kind, s.user = "trojan", esc(gs(server, "password"))
		} else {
			s.kind, s.user = "ss", userPass("ss", gs(server, "method"), gs(server, "password"))
		}
	default:
		return ""
	}
	stream := anyMap(m["streamSettings"])
	if stream != nil {
		network := first(gs(stream, "network"), "tcp")
		q["type"] = network
		security := first(gs(stream, "security"), "none")
		q["security"] = security
		var tls map[string]any
		switch security {
		case "tls":
			tls = anyMap(stream["tlsSettings"])
			if tls != nil {
				q["sni"], q["fp"], q["alpn"] = gs(tls, "serverName"), gs(tls, "fingerprint"), gs(tls, "alpn")
			}
		case "reality":
			tls = anyMap(stream["realitySettings"])
			if tls != nil {
				q["sni"], q["fp"], q["pbk"], q["sid"], q["spx"] = gs(tls, "serverName"), gs(tls, "fingerprint"), gs(tls, "publicKey"), gs(tls, "shortId"), gs(tls, "spiderX")
			}
		}
		switch network {
		case "ws":
			w := anyMap(stream["wsSettings"])
			q["path"], q["host"] = gs(w, "path"), first(gs(w, "host"), gs(w, "headers", "Host"))
		case "grpc":
			g := anyMap(stream["grpcSettings"])
			q["serviceName"], q["authority"] = gs(g, "serviceName"), gs(g, "authority")
			if gb(g, "multiMode") {
				q["mode"] = "multi"
			}
		case "xhttp", "splithttp":
			xs := anyMap(stream["xhttpSettings"])
			if xs == nil {
				xs = anyMap(stream["splithttpSettings"])
			}
			q["path"], q["host"], q["mode"] = gs(xs, "path"), gs(xs, "host"), gs(xs, "mode")
		case "httpupgrade":
			h := anyMap(stream["httpupgradeSettings"])
			q["path"], q["host"] = gs(h, "path"), gs(h, "host")
		case "tcp", "raw":
			if gs(stream, "tcpSettings", "header", "type") == "http" {
				q["headerType"] = "http"
				q["host"] = gs(stream, "tcpSettings", "header", "request", "headers", "Host")
				q["path"] = gs(stream, "tcpSettings", "header", "request", "path")
			}
		}
	}
	return s.String()
}

// ---------------------------------------------------------------- Clash

func clashLinks(raw string) ([]string, error) {
	var doc struct {
		Proxies []map[string]any `yaml:"proxies"`
	}
	if err := yaml.Unmarshal([]byte(raw), &doc); err != nil {
		return nil, errors.New("invalid Clash YAML subscription")
	}
	out := make([]string, 0, len(doc.Proxies))
	for _, p := range doc.Proxies {
		if l := clashLink(p); l != "" {
			out = append(out, l)
		}
	}
	return out, nil
}

func clashLink(m map[string]any) string {
	if m == nil {
		return ""
	}
	q := map[string]string{}
	s := linkSpec{name: gs(m, "name"), host: gs(m, "server"), port: gi(m, "port"), q: q}
	if gb(m, "tls") {
		q["security"] = "tls"
	}
	q["sni"] = first(gs(m, "servername"), gs(m, "sni"))
	q["fp"] = gs(m, "client-fingerprint")
	q["alpn"] = gs(m, "alpn")
	if gb(m, "skip-cert-verify") {
		q["allowInsecure"] = "1"
	}
	if r := anyMap(m["reality-opts"]); r != nil {
		q["security"] = "reality"
		q["pbk"], q["sid"] = gs(r, "public-key"), gs(r, "short-id")
	}
	switch network := gs(m, "network"); network {
	case "ws":
		q["type"] = "ws"
		q["path"] = gs(m, "ws-opts", "path")
		q["host"] = first(gs(m, "ws-opts", "headers", "Host"), gs(m, "ws-opts", "headers", "host"))
		if ed := gi(m, "ws-opts", "max-early-data"); ed > 0 && !strings.Contains(q["path"], "ed=") {
			q["path"] += "?ed=" + strconv.Itoa(ed)
		}
	case "grpc":
		q["type"] = "grpc"
		q["serviceName"] = gs(m, "grpc-opts", "grpc-service-name")
	case "h2", "http":
		q["type"] = network
		q["path"] = gs(m, "h2-opts", "path")
		q["host"] = gs(m, "h2-opts", "host")
	case "httpupgrade":
		q["type"] = "httpupgrade"
		q["path"] = gs(m, "ws-opts", "path")
		q["host"] = gs(m, "ws-opts", "headers", "Host")
	case "xhttp":
		q["type"] = "xhttp"
		q["path"] = gs(m, "xhttp-opts", "path")
		q["host"] = gs(m, "xhttp-opts", "host")
		q["mode"] = gs(m, "xhttp-opts", "mode")
	}
	switch gs(m, "type") {
	case "vless":
		s.kind, s.user = "vless", esc(gs(m, "uuid"))
		q["encryption"], q["flow"] = "none", gs(m, "flow")
	case "vmess":
		if gi(m, "alterId") != 0 {
			return ""
		}
		s.kind, s.user = "vmess", esc(gs(m, "uuid"))
		q["scy"] = first(gs(m, "cipher"), "auto")
	case "trojan":
		s.kind, s.user = "trojan", esc(gs(m, "password"))
		if q["security"] == "" {
			q["security"] = "tls"
		}
	case "ss":
		if plugin := gs(m, "plugin"); plugin != "" {
			if plugin != "obfs" || gs(m, "plugin-opts", "mode") != "http" {
				return ""
			}
			q["plugin"] = "obfs-local;obfs=http;obfs-host=" + gs(m, "plugin-opts", "host")
		}
		s.kind, s.user = "ss", userPass("ss", gs(m, "cipher"), gs(m, "password"))
	case "hysteria2":
		s.kind, s.user = "hysteria2", esc(gs(m, "password"))
		delete(q, "security")
	case "socks5":
		s.kind = "socks"
		if u := gs(m, "username"); u != "" {
			s.user = userPass("socks", u, gs(m, "password"))
		}
	case "wireguard":
		s.kind, s.user = "wireguard", esc(gs(m, "private-key"))
		q["publickey"], q["presharedkey"] = gs(m, "public-key"), gs(m, "pre-shared-key")
		addr := gs(m, "ip")
		if !strings.Contains(addr, "/") && addr != "" {
			addr += "/32"
		}
		if v6 := gs(m, "ipv6"); v6 != "" {
			if !strings.Contains(v6, "/") {
				v6 += "/128"
			}
			addr += "," + v6
		}
		q["address"], q["reserved"] = addr, gs(m, "reserved")
		if mtu := gi(m, "mtu"); mtu > 0 {
			q["mtu"] = strconv.Itoa(mtu)
		}
		delete(q, "security")
	default:
		return ""
	}
	return s.String()
}

// ---------------------------------------------------------------- WireGuard .conf

// wireGuardINILinks converts wg-quick files (Proton VPN, Mullvad, WARP via
// wgcf ...) into wireguard:// links. One file may hold several peers.
func wireGuardINILinks(raw string) ([]string, error) {
	var out []string
	section := ""
	iface := map[string]string{}
	var peers []map[string]string
	name := ""
	for _, line := range strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "#") {
			c := strings.TrimSpace(strings.TrimLeft(line, "#"))
			if k, v, ok := strings.Cut(c, "="); ok && strings.EqualFold(strings.TrimSpace(k), "name") && name == "" {
				name = strings.TrimSpace(v)
			} else if strings.Contains(strings.ToLower(c), "proton") && name == "" {
				name = "Proton " + c
			}
			continue
		}
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") {
			section = strings.ToLower(strings.Trim(line, "[] "))
			if section == "peer" {
				peers = append(peers, map[string]string{})
			}
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		k, v = strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
		switch section {
		case "interface":
			iface[k] = v
		case "peer":
			peers[len(peers)-1][k] = v
		}
	}
	if iface["privatekey"] == "" || len(peers) == 0 {
		return nil, errors.New("WireGuard config needs [Interface] PrivateKey and a [Peer]")
	}
	for i, p := range peers {
		host, portText, err := net.SplitHostPort(p["endpoint"])
		if err != nil {
			continue
		}
		port, _ := strconv.Atoi(portText)
		label := first(name, "WireGuard "+host)
		if len(peers) > 1 {
			label = fmt.Sprintf("%s #%d", label, i+1)
		}
		q := map[string]string{"publickey": p["publickey"], "presharedkey": p["presharedkey"],
			"address": strings.ReplaceAll(iface["address"], " ", ""), "mtu": iface["mtu"]}
		var dns []string
		for _, d := range csv(iface["dns"]) {
			if net.ParseIP(d) != nil {
				dns = append(dns, d)
			}
		}
		q["dns"] = strings.Join(dns, ",")
		if l := (linkSpec{kind: "wireguard", name: label, host: host, port: port, user: esc(iface["privatekey"]), q: q}).String(); l != "" {
			out = append(out, l)
		}
	}
	return out, nil
}
