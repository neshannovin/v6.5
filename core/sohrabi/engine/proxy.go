package engine

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"sohrabi-core/sohrabi/httpproxy"
	"sohrabi-core/sohrabi/profile"
	"sohrabi-core/sohrabi/sharelink"
)

func proxyProfile(p profile.Profile) bool {
	return p.ShareLink != "" || (p.Kind != "" && p.Kind != "dns")
}

// variantSep marks engine-generated clean-IP variants of a stored profile.
const variantSep = "--cdn"

func baseID(id string) string { b, _, _ := strings.Cut(id, variantSep); return b }

// ------------------------------------------------------------------ quality

type quality struct {
	Latency, Jitter, TCP float64
	Failures, Samples    int
	TCPDead              bool
}
type qualityBook struct {
	mu   sync.Mutex
	rows map[string]quality
}

func (b *qualityBook) row(id string) quality {
	if b.rows == nil {
		b.rows = make(map[string]quality)
	}
	if len(b.rows) > 8192 {
		b.rows = make(map[string]quality) // bounded memory for huge subscriptions
	}
	return b.rows[id]
}
func (b *qualityBook) record(id string, d time.Duration, err error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	q := b.row(id)
	if err != nil {
		q.Failures++
		b.rows[id] = q
		return
	}
	sample := float64(d) / float64(time.Millisecond)
	if q.Samples == 0 {
		q.Latency = sample
	} else {
		q.Jitter = .25*math.Abs(sample-q.Latency) + .75*q.Jitter
		q.Latency = .3*sample + .7*q.Latency
	}
	q.Samples++
	q.Failures = 0
	q.TCPDead = false
	b.rows[id] = q
}
func (b *qualityBook) recordTCP(id string, d time.Duration, ok bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	q := b.row(id)
	q.TCPDead = !ok
	if ok {
		q.TCP = float64(d) / float64(time.Millisecond)
	}
	b.rows[id] = q
}
func (b *qualityBook) score(id string) float64 {
	b.mu.Lock()
	defer b.mu.Unlock()
	q := b.rows[id]
	penalty := float64(q.Failures) * 2500
	if q.TCPDead {
		penalty += 6000
	}
	if q.Samples == 0 {
		if q.TCP > 0 {
			return 700 + 2.2*q.TCP + penalty // a TCP RTT predicts the tunnel RTT well
		}
		return 1500 + penalty
	}
	return q.Latency + 2*q.Jitter + penalty
}
func (b *qualityBook) samples(id string) int {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.rows[id].Samples
}

// ------------------------------------------------------------------ sessions

func sparePort() (int, error) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return 0, err
	}
	port := l.Addr().(*net.TCPAddr).Port
	return port, l.Close()
}

func chainOf(p profile.Profile) string {
	if p.Advanced == nil {
		return ""
	}
	if v, ok := p.Advanced["chainVia"].(string); ok {
		return strings.TrimSpace(v)
	}
	return ""
}

func (m *Manager) startSession(ctx context.Context, p profile.Profile, progress func(string)) (*sharelink.Session, error) {
	port, err := sparePort()
	if err != nil {
		return nil, err
	}
	return sharelink.Start(ctx, p.ShareLink, sharelink.RuntimeOptions{
		SocksPort: port, HTTPPort: 0, DataDir: m.opts.DataDir,
		Routing: p.Routing, CustomRules: p.CustomRules, Fragment: p.Fragment,
		Network: p.Network, BlockIPv6: p.BlockIPv6, BlockSTUN: p.BlockSTUN, Progress: progress,
		Chain: chainOf(p),
	})
}

func socksClient(address, user, pass string, timeout time.Duration) (*http.Client, *http.Transport) {
	tr := &http.Transport{
		Proxy: nil, DisableKeepAlives: true, TLSHandshakeTimeout: timeout - time.Second,
		ResponseHeaderTimeout: timeout - time.Second,
		DialContext: func(ctx context.Context, network, target string) (net.Conn, error) {
			return httpproxy.DialSOCKS5(ctx, address, target, user, pass)
		},
	}
	return &http.Client{Transport: tr, Timeout: timeout,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}, tr
}

// probeHTTPS includes a real SOCKS handshake, remote DNS, TLS certificate
// validation and a bounded HTTP response. It is not an ICMP/server TCP ping.
func probeHTTPS(ctx context.Context, address, user, pass string) (time.Duration, error) {
	return probeHTTPSWithin(ctx, address, user, pass, 9*time.Second)
}

func probeHTTPSWithin(ctx context.Context, address, user, pass string, timeout time.Duration) (time.Duration, error) {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	client, tr := socksClient(address, user, pass, timeout)
	defer tr.CloseIdleConnections()
	start := time.Now()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://www.gstatic.com/generate_204", nil)
	if err != nil {
		return 0, err
	}
	res, err := client.Do(req)
	if err != nil {
		return 0, errors.New("tunneled HTTPS probe failed")
	}
	defer res.Body.Close()
	_, _ = io.CopyN(io.Discard, res.Body, 1024)
	if res.StatusCode != http.StatusNoContent {
		return 0, fmt.Errorf("probe returned HTTP %d", res.StatusCode)
	}
	return time.Since(start), nil
}

// ExitInfo is what the destination side observes; it is measured, not guessed
// from a profile name.
type ExitInfo struct {
	IP      string `json:"ip,omitempty"`
	Country string `json:"country,omitempty"`
	Colo    string `json:"colo,omitempty"`
	Warp    string `json:"warp,omitempty"`
}

func exitTrace(ctx context.Context, socks, user, pass string, timeout time.Duration) (ExitInfo, error) {
	client, tr := socksClient(socks, user, pass, timeout)
	defer tr.CloseIdleConnections()
	get := func(url string) ([]byte, error) {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
		if err != nil {
			return nil, err
		}
		res, err := client.Do(req)
		if err != nil {
			return nil, err
		}
		defer res.Body.Close()
		if res.StatusCode != 200 {
			return nil, fmt.Errorf("HTTP %d", res.StatusCode)
		}
		return io.ReadAll(io.LimitReader(res.Body, 8192))
	}
	var info ExitInfo
	if body, err := get("https://www.cloudflare.com/cdn-cgi/trace"); err == nil {
		sc := bufio.NewScanner(strings.NewReader(string(body)))
		for sc.Scan() {
			k, v, _ := strings.Cut(sc.Text(), "=")
			switch k {
			case "ip":
				info.IP = v
			case "loc":
				info.Country = strings.ToUpper(v)
			case "colo":
				info.Colo = v
			case "warp":
				info.Warp = v
			}
		}
		if net.ParseIP(info.IP) != nil && len(info.Country) == 2 {
			return info, nil
		}
	}
	body, err := get("https://api.country.is/")
	if err != nil {
		return ExitInfo{}, errors.New("exit lookup failed")
	}
	var doc struct {
		IP      string `json:"ip"`
		Country string `json:"country"`
	}
	if json.Unmarshal(body, &doc) != nil || net.ParseIP(doc.IP) == nil {
		return ExitInfo{}, errors.New("exit lookup returned invalid data")
	}
	return ExitInfo{IP: doc.IP, Country: strings.ToUpper(doc.Country)}, nil
}

// Ping tests a profile without disrupting the active tunnel.
func (m *Manager) Ping(ctx context.Context, p profile.Profile) (int64, error) {
	info, err := m.PingInfo(ctx, p, false)
	if err != nil {
		return -1, err
	}
	return info["delayMs"].(int64), nil
}

// PingInfo is Ping plus the measured exit country/IP when geo is requested.
func (m *Manager) PingInfo(ctx context.Context, p profile.Profile, geo bool) (map[string]any, error) {
	if err := p.Validate(); err != nil {
		return nil, err
	}
	if !proxyProfile(p) {
		st := m.Status()
		if st.Profile != p.ID || st.State != StateConnected {
			return nil, errors.New("DNS mode: connect first or use the resolver/MTU scanner")
		}
		d, err := probeHTTPS(ctx, st.SocksAddr, p.SocksUser, p.SocksPass)
		m.quality.record(p.ID, d, err)
		if err != nil {
			return nil, fmt.Errorf("probe_failed: %w", err)
		}
		return map[string]any{"delayMs": d.Milliseconds()}, nil
	}
	session, err := m.startSession(ctx, p, nil)
	if err != nil {
		m.quality.record(p.ID, 0, err)
		return nil, err
	}
	defer session.Close()
	d, err := probeHTTPS(ctx, session.SocksAddr(), "", "")
	m.quality.record(p.ID, d, err)
	if err != nil {
		return nil, fmt.Errorf("probe_failed: %w", err)
	}
	out := map[string]any{"delayMs": d.Milliseconds()}
	if geo {
		gctx, cancel := context.WithTimeout(ctx, 5*time.Second)
		if info, e := exitTrace(gctx, session.SocksAddr(), "", "", 5*time.Second); e == nil {
			out["exitIp"], out["country"], out["colo"], out["warp"] = info.IP, info.Country, info.Colo, info.Warp
		}
		cancel()
	}
	return out, nil
}

// ------------------------------------------------------------------ candidates

func raceWidth(p profile.Profile) int {
	// Two candidates are sufficient for a winner plus a warm standby. Racing
	// four complete Xray instances on cold start creates CPU and memory
	// contention that can make every path slower, especially on Android.
	// Keep the same bounded width on metered links to preserve failover.
	return 2
}

// candidates returns the race set and the full pool used by the background
// optimizer. Policy (routing, guards, fragment, chain) always follows the
// selected profile, never a candidate.
func (m *Manager) candidates(ctx context.Context, p profile.Profile) ([]profile.Profile, []profile.Profile) {
	pool := []profile.Profile{p}
	seen := map[string]bool{p.ShareLink: true}
	policy := func(q profile.Profile) profile.Profile {
		q.Routing, q.CustomRules, q.Fragment, q.Network = p.Routing, p.CustomRules, p.Fragment, p.Network
		q.BlockIPv6, q.BlockSTUN, q.KillSwitch = p.BlockIPv6, p.BlockSTUN, p.KillSwitch
		q.Advanced = nil
		if c := chainOf(p); c != "" {
			q.Advanced = map[string]any{"chainVia": c}
		}
		return q
	}
	if p.Advanced != nil {
		if raw, err := json.Marshal(p.Advanced["raceProfiles"]); err == nil {
			var others []profile.Profile
			if json.Unmarshal(raw, &others) == nil {
				for _, q := range others {
					q.Advanced = nil
					if !proxyProfile(q) || seen[q.ShareLink] || q.Validate() != nil || q.Kind == "aether" {
						continue
					}
					seen[q.ShareLink] = true
					pool = append(pool, policy(q))
					if len(pool) >= 32 {
						break
					}
				}
			}
		}
	}
	if p.Advanced != nil && p.Advanced["cleanIp"] == true {
		pool = append(pool, m.cleanVariants(pool, seen, policy)...)
	}
	// Do not block the connect critical path on a TCP-only preflight. It adds
	// a fixed multi-second wait on first launch and is weaker than the real
	// tunneled HTTPS probe below (a reachable TCP port may still be unusable).
	// Historical full-tunnel measurements are enough to order the first race.
	sort.SliceStable(pool, func(i, j int) bool { return m.quality.score(pool[i].ID) < m.quality.score(pool[j].ID) })
	width := raceWidth(p)
	// Cold start (nothing ever measured): try MANY candidates of every protocol
	// type; the first one that really passes an HTTPS probe wins and the rest
	// are dropped. Concurrency is bounded inside race().
	cold := true
	for _, q := range pool {
		if m.quality.samples(q.ID) > 0 {
			cold = false
			break
		}
	}
	if cold {
		width = 12
	}
	race := make([]profile.Profile, 0, width)
	for _, q := range pool {
		if q.Kind == "aether" && q.ID != p.ID {
			continue
		}
		race = append(race, q)
		if len(race) == width {
			break
		}
	}
	// A slow-starting Aether selected by the user still races with the fast set.
	if p.Kind == "aether" && !containsID(race, p.ID) {
		race[len(race)-1] = p
	}
	m.mu.Lock()
	m.pool = len(pool)
	m.mu.Unlock()
	return race, pool
}

func containsID(list []profile.Profile, id string) bool {
	for _, q := range list {
		if q.ID == id {
			return true
		}
	}
	return false
}

// cleanVariants adds Cloudflare clean-IP dial variants for CDN-fronted links.
func (m *Manager) cleanVariants(pool []profile.Profile, seen map[string]bool, policy func(profile.Profile) profile.Profile) []profile.Profile {
	ips := append([]string(nil), sharelink.CleanIPs...)
	sort.SliceStable(ips, func(i, j int) bool { return m.quality.score("cip:"+ips[i]) < m.quality.score("cip:"+ips[j]) })
	var out []profile.Profile
	fronted := 0
	for _, q := range pool {
		if fronted >= 6 {
			break
		}
		node, err := sharelink.Parse(q.ShareLink)
		if err != nil || !sharelink.CDNFronted(node) {
			continue
		}
		fronted++
		for i, ip := range ips[:3] {
			link, ok := sharelink.WithDialAddress(node, ip)
			if !ok || seen[link] {
				continue
			}
			v := q
			v.ID, v.ShareLink = baseID(q.ID)+variantSep+strconv.Itoa(i), link
			if v.Validate() != nil {
				continue
			}
			v.ID = baseID(q.ID) + variantSep + ip
			v.ID = strings.NewReplacer(".", "-", ":", "-").Replace(v.ID)
			seen[link] = true
			out = append(out, policy(v))
		}
	}
	return out
}

// prefilter does one bounded, concurrent TCP connect per TCP-based server so
// a race never wastes full Xray sessions on dead hosts.
func (m *Manager) prefilter(ctx context.Context, list []profile.Profile) {
	ctx, cancel := context.WithTimeout(ctx, 2500*time.Millisecond)
	defer cancel()
	sem := make(chan struct{}, 16)
	var wg sync.WaitGroup
	for _, q := range list {
		if m.quality.samples(q.ID) > 0 {
			continue // tunnel samples beat TCP hints
		}
		node, err := sharelink.Parse(q.ShareLink)
		if err != nil || node.Host == "" || node.Port < 1 {
			continue
		}
		switch node.Kind {
		case "wireguard", "hysteria2", "warp", "aether", "serverless":
			continue
		}
		wg.Add(1)
		go func(id, target string) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
			case <-ctx.Done():
				return
			}
			defer func() { <-sem }()
			d := net.Dialer{Timeout: 1800 * time.Millisecond}
			start := time.Now()
			c, err := d.DialContext(ctx, "tcp", target)
			if err != nil {
				if ctx.Err() == nil {
					m.quality.recordTCP(id, 0, false)
				}
				return
			}
			_ = c.Close()
			m.quality.recordTCP(id, time.Since(start), true)
		}(q.ID, net.JoinHostPort(node.Host, strconv.Itoa(node.Port)))
	}
	wg.Wait()
}

type candidateResult struct {
	p       profile.Profile
	session *sharelink.Session
	delay   time.Duration
	err     error
}

func (m *Manager) recordPath(p profile.Profile, d time.Duration, err error) {
	m.quality.record(p.ID, d, err)
	if i := strings.Index(p.ID, variantSep); i >= 0 {
		m.quality.record("cip:"+strings.ReplaceAll(p.ID[i+len(variantSep):], "-", "."), d, err)
	}
}

// race starts complete proxy sessions; the first successful response opens
// a 180ms window to prefer a lower-jitter candidate. Losers are closed and
// the second healthy session is retained as a warm standby.
var errRaceSkipped = errors.New("race finished before this candidate started")

func (m *Manager) race(ctx context.Context, profiles []profile.Profile) (candidateResult, candidateResult, error) {
	results := make(chan candidateResult, len(profiles))
	limit := 6
	if m.opts.Platform == "android" {
		limit = 4
	}
	sem := make(chan struct{}, limit)
	stopCh := make(chan struct{})
	defer close(stopCh) // candidates still queued for a slot never start
	for _, p := range profiles {
		go func(p profile.Profile) {
			select {
			case sem <- struct{}{}:
			case <-stopCh:
				results <- candidateResult{p: p, err: errRaceSkipped}
				return
			case <-ctx.Done():
				results <- candidateResult{p: p, err: ctx.Err()}
				return
			}
			session, err := m.startSession(ctx, p, func(message string) {
				if ctx.Err() != nil {
					return
				}
				m.mu.Lock()
				changed := (m.state == StateConnecting || m.state == StateReconnecting) && m.progress != message
				if changed {
					m.progress = message
				}
				m.mu.Unlock()
				if changed {
					m.logf("INFO", "%s", message)
				}
			})
			var d time.Duration
			if err == nil {
				d, err = probeHTTPSWithin(ctx, session.SocksAddr(), "", "", 5*time.Second)
			}
			m.recordPath(p, d, err)
			if err != nil && session != nil {
				_ = session.Close()
				session = nil
			}
			<-sem
			results <- candidateResult{p: p, session: session, delay: d, err: err}
		}(p)
	}
	pending := len(profiles)
	var good []candidateResult
	var firstErr error
	var window <-chan time.Time
	var timer *time.Timer
	defer func() {
		if timer != nil {
			timer.Stop()
		}
	}()
collect:
	for pending > 0 {
		select {
		case r := <-results:
			pending--
			if errors.Is(r.err, errRaceSkipped) {
				continue
			}
			if r.err != nil && (firstErr == nil || (errors.Is(firstErr, sharelink.ErrUnsupported) && !errors.Is(r.err, sharelink.ErrUnsupported))) {
				firstErr = r.err
			}
			if r.err == nil {
				good = append(good, r)
				if timer == nil {
					timer = time.NewTimer(100 * time.Millisecond)
					window = timer.C
				}
			}
		case <-window:
			break collect
		case <-ctx.Done():
			break collect
		}
	}
	if pending > 0 {
		go func(n int) {
			for i := 0; i < n; i++ {
				if r := <-results; r.session != nil {
					_ = r.session.Close()
				}
			}
		}(pending)
	}
	if len(good) == 0 {
		if firstErr != nil {
			return candidateResult{}, candidateResult{}, fmt.Errorf("no healthy path: %w", firstErr)
		}
		return candidateResult{}, candidateResult{}, errors.New("no profile passed a tunneled HTTPS probe")
	}
	sort.SliceStable(good, func(i, j int) bool {
		return float64(good[i].delay.Milliseconds())+m.quality.score(good[i].p.ID) <
			float64(good[j].delay.Milliseconds())+m.quality.score(good[j].p.ID)
	})
	var standby candidateResult
	if len(good) > 1 {
		standby = good[1]
	}
	for i := 2; i < len(good); i++ {
		_ = good[i].session.Close()
	}
	return good[0], standby, nil
}

func closeCandidate(c candidateResult) {
	if c.session != nil {
		_ = c.session.Close()
	}
}
