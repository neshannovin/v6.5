package engine

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"sohrabi-core/sohrabi/profile"
	"sohrabi-core/sohrabi/sharelink"
	"sohrabi-core/sohrabi/switchboard"
)

func batterySaver(p profile.Profile) bool {
	return p.Network == "metered" || (p.Advanced != nil && p.Advanced["batterySaver"] == true)
}

// evaluate measures one pool candidate twice in a private session. A healthy
// session is returned open so it can become the active path instantly.
func (m *Manager) evaluate(ctx context.Context, p profile.Profile) candidateResult {
	session, err := m.startSession(ctx, p, nil)
	if err != nil {
		m.recordPath(p, 0, err)
		return candidateResult{p: p, err: err}
	}
	d1, err := probeHTTPSWithin(ctx, session.SocksAddr(), "", "", 5*time.Second)
	m.recordPath(p, d1, err)
	if err != nil {
		_ = session.Close()
		return candidateResult{p: p, err: err}
	}
	return candidateResult{p: p, session: session, delay: d1}
}

func (m *Manager) markActive(c candidateResult) {
	m.mu.Lock()
	m.prof.ID, m.prof.Name = baseID(c.p.ID), c.p.Name
	m.proxyRTT = float64(c.delay) / float64(time.Millisecond)
	m.proxyHealthy = true
	m.path = ""
	if i := strings.Index(c.p.ID, variantSep); i >= 0 {
		m.path = "clean-ip " + strings.ReplaceAll(c.p.ID[i+len(variantSep):], "-", ".")
	}
	m.exit = ExitInfo{}
	m.mu.Unlock()
}

func (m *Manager) refreshExit(ctx context.Context, socks string) {
	go func() {
		ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
		defer cancel()
		info, err := exitTrace(ctx, socks, "", "", 7*time.Second)
		if err != nil {
			return
		}
		m.mu.Lock()
		m.exit = info
		m.mu.Unlock()
	}()
}

// nextCandidate picks the best-scoring pool member that is not active, not
// standby and not already tried during this connection.
func (m *Manager) nextCandidate(pool []profile.Profile, tried map[string]bool, skip ...string) (profile.Profile, bool) {
	best, found, bestScore := profile.Profile{}, false, 0.0
	for _, q := range pool {
		if tried[q.ID] || q.Kind == "aether" {
			continue
		}
		skipIt := false
		for _, s := range skip {
			if s == q.ID {
				skipIt = true
			}
		}
		if skipIt {
			continue
		}
		if sc := m.quality.score(q.ID); !found || sc < bestScore {
			best, found, bestScore = q, true, sc
		}
	}
	return best, found
}

// leanRace keeps a race to a single path when the best candidate has already
// proven itself in this session. Every extra Xray instance costs RAM and CPU,
// so a second one is only started when there is no trustworthy leader.
func (m *Manager) leanRace(race []profile.Profile) []profile.Profile {
	if len(race) < 2 {
		return race
	}
	top := race[0]
	if m.quality.samples(top.ID) > 0 && m.quality.score(top.ID) < 900 {
		return race[:1]
	}
	return race
}

// suggestBetter measures ONE untried pool member and, only if it is clearly
// better, publishes a Suggestion. It never switches the active path: the user
// confirms in the GUI. The probe session is closed immediately (no warm standby).
func (m *Manager) suggestBetter(ctx context.Context, pool []profile.Profile, tried map[string]bool,
	current profile.Profile, currentMs int64, reason string) {
	// Other dial addresses of the SAME configuration are not a different choice.
	for _, q := range pool {
		if baseID(q.ID) == baseID(current.ID) {
			tried[q.ID] = true
		}
	}
	next, ok := m.nextCandidate(pool, tried, current.ID)
	if !ok {
		return
	}
	tried[next.ID] = true
	r := m.evaluate(ctx, next)
	if r.err != nil || r.session == nil {
		return
	}
	delay := r.delay.Milliseconds()
	closeCandidate(r)
	if ctx.Err() != nil || delay <= 0 {
		return
	}
	if reason == "slow" && !(delay*2 <= currentMs && currentMs-delay >= 400) {
		return // not dramatically better: stay put silently
	}
	m.setSuggestion(&Suggestion{ID: baseID(next.ID), Name: next.Name,
		DelayMs: delay, CurrentMs: currentMs, Reason: reason})
	m.logf("INFO", "better path found (%dms vs %dms); waiting for the user to confirm", delay, currentMs)
}

// suggestPoolOf decodes the optional "suggestProfiles" list: alternatives the
// supervisor may MEASURE and recommend, never connect to on its own.
func suggestPoolOf(p profile.Profile) []profile.Profile {
	pool := []profile.Profile{p}
	if p.Advanced == nil {
		return pool
	}
	raw, err := json.Marshal(p.Advanced["suggestProfiles"])
	if err != nil {
		return pool
	}
	var others []profile.Profile
	if json.Unmarshal(raw, &others) != nil {
		return pool
	}
	seen := map[string]bool{p.ShareLink: true}
	for _, q := range others {
		q.Advanced = nil
		if !proxyProfile(q) || seen[q.ShareLink] || q.Validate() != nil || q.Kind == "aether" {
			continue
		}
		seen[q.ShareLink] = true
		q.Routing, q.CustomRules, q.Fragment, q.Network = p.Routing, p.CustomRules, p.Fragment, p.Network
		q.BlockIPv6, q.BlockSTUN, q.KillSwitch = p.BlockIPv6, p.BlockSTUN, p.KillSwitch
		pool = append(pool, q)
		if len(pool) >= 16 {
			break
		}
	}
	return pool
}

func (m *Manager) superviseProxy(ctx context.Context, done chan struct{}, p profile.Profile) {
	defer close(done)
	board, err := switchboard.Listen(net.JoinHostPort("127.0.0.1", strconv.Itoa(p.SocksPort)))
	if err != nil {
		m.setError(errors.New("local SOCKS port is unavailable"))
		m.clearCancel()
		return
	}
	defer board.Close()
	failures := 0
	saver := batterySaver(p)
	// Once a path has connected, the configuration is LOCKED: reconnects only
	// rebuild that same configuration. Moving to another one needs the user.
	locked := false
	active := p
	pool := suggestPoolOf(p)
	tried := map[string]bool{}
	deadScouts := 0
	for ctx.Err() == nil {
		attemptCtx, cancel := context.WithCancel(ctx)
		var race []profile.Profile
		if locked {
			race = []profile.Profile{active}
		} else {
			var candidatePool []profile.Profile
			race, candidatePool = m.candidates(attemptCtx, p)
			if p.Advanced != nil && p.Advanced["raceProfiles"] != nil {
				pool = candidatePool // smart connect: the ranked set is also the suggestion pool
			}
			race = m.leanRace(race)
		}
		winner, standby, err := m.race(attemptCtx, race)
		closeCandidate(standby) // lean: no idle warm standby holding RAM
		if err != nil {
			cancel()
			if ctx.Err() != nil {
				return
			}
			if errors.Is(err, sharelink.ErrUnsupported) && len(race) == 1 {
				m.setError(err)
				m.clearCancel()
				return
			}
			failures++
			m.mu.Lock()
			m.state = StateReconnecting
			m.lastErr = err.Error()
			m.restarts++
			m.mu.Unlock()
			// The current configuration keeps failing: do not hop silently,
			// but look for a working alternative and offer it.
			if locked && failures >= 3 && deadScouts < 4 && len(pool) > 1 && !m.hasSuggestion() {
				deadScouts++
				m.suggestBetter(ctx, pool, tried, active, 0, "dead")
			}
			// Before the first success every retry tries NEW candidates (failed ones
			// are penalised), so retry quickly instead of backing off for seconds.
			wait := backoffDelay(failures)
			if !locked && failures <= 6 {
				wait = 400 * time.Millisecond
			}
			select {
			case <-ctx.Done():
				return
			case <-m.nudge:
			case <-time.After(wait):
			}
			continue
		}
		failures = 0
		if !locked {
			locked = true
			active = winner.p
			active.Advanced = nil
			if c := chainOf(p); c != "" {
				active.Advanced = map[string]any{"chainVia": c}
			}
			for _, q := range race {
				tried[q.ID] = true
			}
		}
		board.SetTarget(winner.session.SocksAddr())
		m.markActive(winner)
		m.mu.Lock()
		m.state = StateConnected
		m.lastErr, m.progress = "", ""
		if m.connectedAt.IsZero() {
			m.connectedAt = time.Now()
		}
		m.mu.Unlock()
		m.refreshExit(attemptCtx, winner.session.SocksAddr())
		m.logf("INFO", "proxy ready (race of %d, pool %d); path is locked until you change it", len(race), len(pool))

		evalDone := make(chan struct{}, 1)
		evaluating := false
		rounds, maxRounds := 0, 4
		if saver {
			maxRounds = 2
		}
		sugTimer := time.NewTimer(45 * time.Second)
		healthEvery := 25 * time.Second
		healthTimer := time.NewTimer(healthEvery)
		missed, stable := 0, 0
		running := true
		for running {
			select {
			case <-ctx.Done():
				running = false
			case <-winner.session.Done():
				m.logf("WARN", "native session stopped; rebuilding the same path")
				running = false
			case <-m.nudge:
				// A new network invalidates NAT bindings and DNS state.
				m.logf("INFO", "network changed: rebuilding the same path")
				running = false
			case <-sugTimer.C:
				m.mu.Lock()
				rtt, healthy := m.proxyRTT, m.proxyHealthy
				m.mu.Unlock()
				slow := !healthy || rtt > 1200
				if evaluating || !slow || rounds >= maxRounds || len(pool) < 2 || m.hasSuggestion() {
					sugTimer.Reset(2 * time.Minute)
					break
				}
				rounds++
				evaluating = true
				go func(current int64) {
					m.suggestBetter(attemptCtx, pool, tried, active, current, "slow")
					evalDone <- struct{}{}
				}(int64(rtt))
			case <-evalDone:
				evaluating = false
				sugTimer.Reset(2 * time.Minute)
			case <-healthTimer.C:
				d, probeErr := probeHTTPSWithin(attemptCtx, winner.session.SocksAddr(), "", "", 8*time.Second)
				m.recordPath(winner.p, d, probeErr)
				m.mu.Lock()
				if probeErr == nil {
					m.proxyRTT = float64(d) / float64(time.Millisecond)
					m.proxyHealthy = true
				} else {
					m.proxyHealthy = false
				}
				m.mu.Unlock()
				if probeErr == nil {
					missed = 0
					stable++
					healthEvery = 25 * time.Second
					if stable >= 4 || saver {
						healthEvery = 60 * time.Second // a stable tunnel is probed rarely: fewer wakeups
					}
					healthTimer.Reset(healthEvery)
					continue
				}
				missed++
				stable = 0
				healthTimer.Reset(6 * time.Second) // confirm a stall quickly
				if missed >= 2 {
					m.logf("WARN", "repeated failed HTTPS probes: rebuilding the same path")
					running = false
				}
			}
		}
		sugTimer.Stop()
		healthTimer.Stop()
		board.SetTarget("")
		cancel()
		if evaluating {
			<-evalDone // the probe goroutine owns `tried` until it returns
		}
		closeCandidate(winner)
		if ctx.Err() != nil {
			return
		}
		m.mu.Lock()
		m.state = StateReconnecting
		m.restarts++
		m.mu.Unlock()
	}
}

// LeakCheck compares the tunnel exit with the device's direct IP and reports
// the active guards. It is a proxy-path observation, not an OS firewall audit.
func (m *Manager) LeakCheck(ctx context.Context) (map[string]any, error) {
	st := m.Status()
	if st.State != StateConnected || st.SocksAddr == "" {
		return nil, errors.New("connect before checking")
	}
	m.mu.Lock()
	p := m.prof
	m.mu.Unlock()
	if proxyProfile(p) {
		p.SocksUser, p.SocksPass = "", ""
	}
	exit, err := exitTrace(ctx, st.SocksAddr, p.SocksUser, p.SocksPass, 10*time.Second)
	if err != nil {
		return nil, errors.New("exit IP check through tunnel failed")
	}
	direct := ""
	dctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	if req, e := http.NewRequestWithContext(dctx, http.MethodGet, "https://api.ipify.org?format=json", nil); e == nil {
		client := &http.Client{Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true}, Timeout: 6 * time.Second}
		if res, e := client.Do(req); e == nil {
			var body struct {
				IP string `json:"ip"`
			}
			if res.StatusCode == 200 && json.NewDecoder(io.LimitReader(res.Body, 4096)).Decode(&body) == nil && net.ParseIP(body.IP) != nil {
				direct = body.IP
			}
			res.Body.Close()
		}
	}
	tunneled := direct == "" || direct != exit.IP
	score := 40
	if tunneled {
		score += 30
	}
	if p.BlockIPv6 {
		score += 15
	}
	if p.BlockSTUN {
		score += 15
	}
	return map[string]any{
		"exitIp": exit.IP, "country": exit.Country, "colo": exit.Colo, "warp": exit.Warp,
		"directIpKnown": direct != "", "sameAsDirect": direct != "" && direct == exit.IP,
		"tunneled": tunneled, "osWide": m.opts.Platform == "android",
		"dns":       "DoH (1.1.1.1) resolved inside the tunnel; system resolver is not used for proxied names",
		"ipv6Guard": p.BlockIPv6, "stunGuard": p.BlockSTUN, "score": score,
		"platform": m.opts.Platform,
		"warning":  "A proxy-path observation only. Android full-device blocking needs system Always-on VPN + Block connections without VPN. On Windows, apps that ignore the system proxy are outside this check.",
	}, nil
}
