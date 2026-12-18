// Package engine is the Sohrabi supervisor around the MasterDnsVPN client.
//
// It adds what a GUI app needs for stability:
//   - panic-safe engine runs with exponential backoff + jitter restarts;
//   - a watchdog that restarts a session stuck "not ready" for too long;
//   - an escalation ladder (auto preset: balanced -> survival) when a
//     network refuses to establish a session;
//   - network-change nudges (Android Wi-Fi <-> cellular) and instant retry;
//   - live status, throughput rates, health score and a log ring buffer.
//
// MIT License.
package engine

import (
	"context"
	"errors"
	"fmt"
	"math"
	"math/rand"
	"net"
	"path/filepath"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"sohrabi-core/internal/arq"
	"sohrabi-core/internal/client"
	"sohrabi-core/internal/config"
	"sohrabi-core/internal/logger"
	"sohrabi-core/internal/version"
	"sohrabi-core/sohrabi/httpproxy"
	"sohrabi-core/sohrabi/logring"
	"sohrabi-core/sohrabi/profile"
)

// Version of the Sohrabi layer.
const Version = "2.1.2"

// State of the supervisor.
type State string

const (
	StateIdle         State = "idle"
	StateConnecting   State = "connecting"
	StateConnected    State = "connected"
	StateReconnecting State = "reconnecting"
	StateStopping     State = "stopping"
	StateError        State = "error"
)

const (
	initialReadyDeadline = 150 * time.Second
	lostReadyDeadline    = 60 * time.Second
	maxBackoff           = 30 * time.Second
)

// Options configures a Manager.
type Options struct {
	DataDir  string
	Platform string
}

// Suggestion is a measured recommendation. The supervisor NEVER moves the user
// to another configuration by itself: it only reports a better path and waits
// for the GUI to ask for the switch.
type Suggestion struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	DelayMs   int64  `json:"delayMs"`
	CurrentMs int64  `json:"currentMs"`
	Reason    string `json:"reason"` // "slow" | "dead"
}

// Status is the JSON document polled by the GUI.
type Status struct {
	State          State                 `json:"state"`
	Profile        string                `json:"profile"`
	ProfileName    string                `json:"profileName"`
	Preset         string                `json:"preset"`
	Error          string                `json:"error"`
	Progress       string                `json:"progress"`
	StartedAt      int64                 `json:"startedAt"`
	ConnectedAt    int64                 `json:"connectedAt"`
	UptimeSec      int64                 `json:"uptimeSec"`
	Restarts       int                   `json:"restarts"`
	SocksAddr      string                `json:"socksAddr"`
	HTTPAddr       string                `json:"httpAddr"`
	UpBytes        uint64                `json:"upBytes"`
	DownBytes      uint64                `json:"downBytes"`
	UpRate         float64               `json:"upRate"`
	DownRate       float64               `json:"downRate"`
	Health         int                   `json:"health"`
	AvgRTTMs       float64               `json:"avgRttMs"`
	AvgLossPct     float64               `json:"avgLossPct"`
	Engine         client.EngineSnapshot `json:"engine"`
	DNS            client.DNSTurboStats  `json:"dns"`
	Resolvers      []client.ResolverView `json:"resolvers"`
	LogSeq         uint64                `json:"logSeq"`
	CoreVersion    string                `json:"coreVersion"`
	Exit           ExitInfo              `json:"exit"`
	Path           string                `json:"path,omitempty"`
	Pool           int                   `json:"pool"`
	Switches       int                   `json:"switches"`
	SohrabiVersion string                `json:"sohrabiVersion"`
	Suggest        *Suggestion           `json:"suggest,omitempty"`
}

// Manager supervises one engine at a time.
type Manager struct {
	opts      Options
	lifecycle sync.Mutex
	logs      *logring.Ring

	mu          sync.Mutex
	state       State
	lastErr     string
	progress    string
	prof        profile.Profile
	preset      string
	cancel      context.CancelFunc
	done        chan struct{}
	startedAt   time.Time
	connectedAt time.Time
	restarts    int
	httpSrv     *httpproxy.Server

	cli   atomic.Pointer[client.Client]
	nudge chan struct{}

	rateMu   sync.Mutex
	lastUp   uint64
	lastDown uint64
	lastAt   time.Time
	upRate   float64
	downRate float64

	scan         scanState
	quality      qualityBook
	proxyRTT     float64
	proxyHealthy bool
	exit         ExitInfo
	path         string
	pool         int
	switches     int
	suggest      *Suggestion
}

// New creates a Manager and routes engine logs into its ring buffer.
func New(opts Options) *Manager {
	m := &Manager{
		opts:  opts,
		logs:  logring.New(3000),
		state: StateIdle,
		nudge: make(chan struct{}, 1),
	}
	logger.SetGlobalSink(func(level int, line string) {
		m.logs.Add(logring.LevelName(level), line)
	})
	return m
}

// Logs returns log lines after seq.
func (m *Manager) Logs(after uint64, max int) []logring.Line { return m.logs.After(after, max) }

// ClearLogs empties the ring.
func (m *Manager) ClearLogs() { m.logs.Clear() }

func (m *Manager) logf(level string, format string, args ...any) {
	m.logs.Add(level, "[Sohrabi] "+fmt.Sprintf(format, args...))
}

// LogPlatform records a bounded, credential-free platform diagnostic in the
// same ring consumed by the GUI support bundle.
func (m *Manager) LogPlatform(level, message string) {
	level = strings.ToUpper(strings.TrimSpace(level))
	switch level {
	case "DEBUG", "INFO", "WARN", "ERROR":
	default:
		level = "INFO"
	}
	message = strings.TrimSpace(message)
	if len(message) > 512 {
		message = message[:512]
	}
	if message == "" {
		return
	}
	m.logf(level, "[platform] %s", message)
}

func (m *Manager) setState(s State) {
	m.mu.Lock()
	m.state = s
	m.mu.Unlock()
}

func (m *Manager) setError(err error) {
	m.mu.Lock()
	m.state = StateError
	m.progress = ""
	if err != nil {
		m.lastErr = err.Error()
	}
	m.mu.Unlock()
	if err != nil {
		m.logf("ERROR", "%v", err)
	}
}

// Running reports whether an engine is active.
func (m *Manager) Running() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.cancel != nil
}

// Start (re)starts the engine with p.
func (m *Manager) Start(p profile.Profile) error {
	m.lifecycle.Lock()
	defer m.lifecycle.Unlock()
	// Every control surface is local-only; imported profiles cannot expose an
	// unauthenticated public SOCKS/HTTP listener.
	p.ListenIP = "127.0.0.1"
	if err := p.Validate(); err != nil {
		return err
	}
	m.stop()

	if unknown := engineAdvancedKeys(p.UnknownAdvancedKeys()); len(unknown) > 0 {
		m.logf("WARN", "ignoring unknown advanced keys: %v", unknown)
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})

	m.mu.Lock()
	m.prof = p
	m.cancel = cancel
	m.done = done
	m.state = StateConnecting
	m.lastErr = ""
	m.progress = ""
	m.startedAt = time.Now()
	m.connectedAt = time.Time{}
	m.restarts = 0
	m.proxyRTT = 0
	m.proxyHealthy = false
	m.exit, m.path, m.pool, m.switches = ExitInfo{}, "", 0, 0
	m.suggest = nil
	m.mu.Unlock()

	if p.HTTPPort > 0 {
		listen := net.JoinHostPort(p.ListenIP, strconv.Itoa(p.HTTPPort))
		socks := net.JoinHostPort(p.ListenIP, strconv.Itoa(p.SocksPort))
		if srv, err := httpproxy.Start(listen, socks, func() string {
			if proxyProfile(p) {
				return ""
			}
			return p.SocksUser
		}(),
			func() string {
				if proxyProfile(p) {
					return ""
				}
				return p.SocksPass
			}()); err != nil {
			cancel()
			m.mu.Lock()
			m.cancel = nil
			m.state = StateError
			m.lastErr = "local HTTP proxy port is unavailable"
			m.mu.Unlock()
			close(done)
			return errors.New("local HTTP proxy port is unavailable")
		} else {
			m.mu.Lock()
			m.httpSrv = srv
			m.mu.Unlock()
			m.logf("INFO", "HTTP proxy bridge listening on %s", srv.Addr())
		}
	}

	m.logf("INFO", "starting profile %q (preset %s)", p.Name, p.Preset)
	if proxyProfile(p) {
		go m.superviseProxy(ctx, done, p)
	} else {
		go m.supervise(ctx, done, p)
	}
	return nil
}

// Stop shuts the engine down and waits for it.
func (m *Manager) Stop() {
	m.lifecycle.Lock()
	defer m.lifecycle.Unlock()
	m.stop()
}

func (m *Manager) stop() {
	m.mu.Lock()
	cancel, done, srv := m.cancel, m.done, m.httpSrv
	m.cancel, m.httpSrv = nil, nil
	if cancel != nil {
		m.state = StateStopping
	}
	m.mu.Unlock()

	if cancel != nil {
		cancel()
	}
	if srv != nil {
		srv.Close()
	}
	if cancel == nil {
		return
	}
	cancel()
	select {
	case <-done:
	case <-time.After(20 * time.Second):
		m.logf("WARN", "engine did not stop within 20s")
	}
	m.mu.Lock()
	if m.state != StateError {
		m.state = StateIdle
	}
	m.connectedAt = time.Time{}
	m.progress = ""
	m.suggest = nil
	m.mu.Unlock()
	m.logf("INFO", "stopped")
	releaseMemory()
}

var lastRelease atomic.Int64

// releaseMemory hands freed heap back to the OS after a tunnel is torn down, so
// a stopped client does not keep hundreds of MB resident. Throttled and async.
func releaseMemory() {
	now := time.Now().UnixNano()
	prev := lastRelease.Load()
	if now-prev < int64(3*time.Second) || !lastRelease.CompareAndSwap(prev, now) {
		return
	}
	go func() {
		time.Sleep(400 * time.Millisecond)
		debug.FreeOSMemory()
	}()
}

func (m *Manager) setSuggestion(s *Suggestion) {
	m.mu.Lock()
	m.suggest = s
	m.mu.Unlock()
}

func (m *Manager) hasSuggestion() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.suggest != nil
}

// NetworkChanged nudges the engine after an OS network switch.
func (m *Manager) NetworkChanged() {
	select {
	case m.nudge <- struct{}{}:
	default:
	}
}

func backoffDelay(failures int) time.Duration {
	if failures < 1 {
		failures = 1
	}
	base := time.Duration(math.Min(float64(maxBackoff), float64(time.Second)*math.Pow(2, float64(failures-1))))
	jitter := 0.7 + rand.Float64()*0.6
	return time.Duration(float64(base) * jitter)
}

type runOutcome int

const (
	outcomeStopped runOutcome = iota
	outcomeNeverConnected
	outcomeLost
)

func (m *Manager) supervise(ctx context.Context, done chan struct{}, p profile.Profile) {
	defer close(done)
	ladder := profile.Ladder(p.Preset)
	level, failures := 0, 0
	dir := filepath.Join(m.opts.DataDir, "profiles", p.ID)

	for ctx.Err() == nil {
		preset := ladder[min(level, len(ladder)-1)]
		m.mu.Lock()
		m.preset = preset
		m.mu.Unlock()

		cfgPath, err := p.WriteEngineFiles(dir, preset)
		if err != nil {
			m.setError(fmt.Errorf("core config: cannot write engine files under %q: %w", dir, err))
			m.clearCancel()
			return
		}
		cli, err := client.Bootstrap(cfgPath, "", config.ClientConfigOverrides{})
		if err != nil {
			// Configuration problems are not retryable.
			m.setError(fmt.Errorf("core config: engine rejected the generated configuration: %w", err))
			m.clearCancel()
			return
		}
		m.cli.Store(cli)
		outcome := m.runOnce(ctx, cli)
		m.cli.Store(nil)
		if ctx.Err() != nil || outcome == outcomeStopped {
			break
		}

		m.mu.Lock()
		m.restarts++
		m.state = StateReconnecting
		m.mu.Unlock()

		if outcome == outcomeNeverConnected {
			failures++
			if level < len(ladder)-1 {
				level++
				m.logf("WARN", "network looks hostile: escalating to preset %q", ladder[level])
			}
		} else {
			failures = 1
		}
		delay := backoffDelay(failures)
		m.logf("INFO", "restarting engine in %s", delay.Round(100*time.Millisecond))
		select {
		case <-ctx.Done():
		case <-time.After(delay):
		case <-m.nudge:
			m.logf("INFO", "network changed: retrying immediately")
		}
	}
}

func (m *Manager) clearCancel() {
	m.mu.Lock()
	m.cancel = nil
	m.mu.Unlock()
}

func (m *Manager) runOnce(ctx context.Context, cli *client.Client) runOutcome {
	runCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	errCh := make(chan error, 1)
	go func() {
		defer func() {
			if r := recover(); r != nil {
				errCh <- fmt.Errorf("engine panic: %v", r)
			}
		}()
		errCh <- cli.Run(runCtx)
	}()

	waitExit := func(limit time.Duration) {
		select {
		case <-errCh:
		case <-time.After(limit):
			m.logf("WARN", "engine shutdown is slow")
		}
	}

	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	everReady := false
	notReadySince := time.Now()

	for {
		select {
		case err := <-errCh:
			if err != nil && !errors.Is(err, context.Canceled) {
				m.logf("ERROR", "engine exited: %v", err)
			}
			if ctx.Err() != nil {
				return outcomeStopped
			}
			if everReady {
				return outcomeLost
			}
			return outcomeNeverConnected
		case <-ctx.Done():
			cancel()
			waitExit(15 * time.Second)
			return outcomeStopped
		case <-m.nudge:
			cli.NudgeNetworkChange()
		case now := <-ticker.C:
			if cli.SessionReady() {
				if !everReady {
					everReady = true
					m.mu.Lock()
					m.connectedAt = now
					m.mu.Unlock()
					m.logf("INFO", "tunnel is up")
				}
				notReadySince = time.Time{}
				m.setState(StateConnected)
				continue
			}
			if notReadySince.IsZero() {
				notReadySince = now
			}
			if everReady {
				m.setState(StateReconnecting)
			}
			limit := initialReadyDeadline
			if everReady {
				limit = lostReadyDeadline
			}
			if now.Sub(notReadySince) > limit {
				m.logf("WARN", "watchdog: session not ready for %s, restarting engine", limit)
				cancel()
				waitExit(15 * time.Second)
				if everReady {
					return outcomeLost
				}
				return outcomeNeverConnected
			}
		}
	}
}

func (m *Manager) rates(up, down uint64) (float64, float64) {
	m.rateMu.Lock()
	defer m.rateMu.Unlock()
	now := time.Now()
	if !m.lastAt.IsZero() {
		dt := now.Sub(m.lastAt).Seconds()
		if dt >= 0.25 {
			instUp := float64(up-m.lastUp) / dt
			instDown := float64(down-m.lastDown) / dt
			if up < m.lastUp {
				instUp = 0
			}
			if down < m.lastDown {
				instDown = 0
			}
			// EWMA smooths bursty DNS-tunnel throughput for the graphs.
			m.upRate = 0.6*instUp + 0.4*m.upRate
			m.downRate = 0.6*instDown + 0.4*m.downRate
			m.lastAt, m.lastUp, m.lastDown = now, up, down
		}
	} else {
		m.lastAt, m.lastUp, m.lastDown = now, up, down
	}
	return m.upRate, m.downRate
}

// Status returns the live status.
func (m *Manager) Status() Status {
	m.mu.Lock()
	st := Status{
		State:          m.state,
		Profile:        m.prof.ID,
		ProfileName:    m.prof.Name,
		Preset:         m.preset,
		Error:          m.lastErr,
		Progress:       m.progress,
		Restarts:       m.restarts,
		CoreVersion:    version.GetVersion(),
		SohrabiVersion: Version,
	}
	if !m.startedAt.IsZero() {
		st.StartedAt = m.startedAt.UnixMilli()
	}
	if !m.connectedAt.IsZero() {
		st.ConnectedAt = m.connectedAt.UnixMilli()
		st.UptimeSec = int64(time.Since(m.connectedAt).Seconds())
	}
	if m.cancel != nil {
		st.SocksAddr = net.JoinHostPort(m.prof.ListenIP, strconv.Itoa(m.prof.SocksPort))
		if m.httpSrv != nil {
			st.HTTPAddr = m.httpSrv.Addr()
		}
	}
	isProxy := proxyProfile(m.prof)
	proxyRTT, proxyHealthy := m.proxyRTT, m.proxyHealthy
	st.Exit, st.Path, st.Pool, st.Switches = m.exit, m.path, m.pool, m.switches
	if m.suggest != nil {
		copySuggest := *m.suggest
		st.Suggest = &copySuggest
	}
	m.mu.Unlock()

	st.UpBytes, st.DownBytes = arq.TrafficTotals()
	st.UpRate, st.DownRate = m.rates(st.UpBytes, st.DownBytes)
	if cli := m.cli.Load(); cli != nil {
		st.Engine = cli.Snapshot()
		st.DNS = cli.DNSTurboStats()
		st.Resolvers = cli.ResolverViews(40)
	}
	st.AvgRTTMs, st.AvgLossPct, st.Health = healthOf(st)
	if isProxy {
		// The DNS engine counters are not Xray counters. Never display invented
		// proxy throughput derived from a previous DNS session.
		st.UpBytes, st.DownBytes, st.UpRate, st.DownRate = 0, 0, 0, 0
		st.AvgRTTMs = proxyRTT
		if st.State == StateConnected && proxyHealthy {
			st.Health = int(math.Round(100 / (1 + m.quality.score(st.Profile)/1000)))
		} else {
			st.Health = 0
		}
	}
	st.LogSeq = m.logs.LastSeq()
	return st
}

// healthOf derives a 0..100 quality score from the active paths.
func healthOf(st Status) (float64, float64, int) {
	if st.State != StateConnected {
		return 0, 0, 0
	}
	var rttSum, lossSum float64
	var n int
	for _, r := range st.Resolvers {
		if !r.Active {
			continue
		}
		n++
		rttSum += r.RTTMs
		lossSum += r.LossPct
	}
	if n == 0 {
		return 0, 0, 25
	}
	rtt := rttSum / float64(n)
	loss := lossSum / float64(n)
	rttFactor := 1 - (rtt-250)/2500
	rttFactor = math.Max(0.2, math.Min(1, rttFactor))
	lossFactor := math.Max(0, 1-loss/40)
	redundancy := math.Min(1, 0.55+0.15*float64(n))
	score := 100 * rttFactor * (0.35 + 0.65*lossFactor) * redundancy
	return rtt, loss, int(math.Round(math.Max(5, math.Min(100, score))))
}

func engineAdvancedKeys(keys []string) []string {
	out := make([]string, 0, len(keys))
	for _, key := range keys {
		switch key {
		case "raceProfiles", "suggestProfiles", "cleanIp", "chainVia", "batterySaver", "meta":
			continue
		}
		out = append(out, key)
	}
	return out
}
