// Package mobile is the gomobile binding used by the Sohrabi Android app.
//
// Build: gomobile bind -target=android -androidapi 24 -javapkg=app.sohrabi.core -o sohrabi.aar ./mobile
// Java/Kotlin: app.sohrabi.core.mobile.Mobile.start(...)
//
// VPN mode wires Android's TUN fd into tun2socks (gVisor netstack), which
// forwards every TCP flow and DNS datagram to the engine's local SOCKS5
// listener. The app itself is excluded from the VPN (addDisallowedApplication)
// so the engine's resolver sockets never loop back into the tunnel.
//
// MIT License.
package mobile

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"os"
	"runtime/debug"
	"strconv"
	"sync"
	"time"

	"github.com/xjasonlyu/tun2socks/v2/engine"

	"sohrabi-core/internal/logger"
	sohrabi "sohrabi-core/sohrabi/engine"
	"sohrabi-core/sohrabi/profile"
	"sohrabi-core/sohrabi/sharelink"
)

var (
	mu        sync.Mutex
	mgr       *sohrabi.Manager
	tunActive bool
)

// Init prepares the engine with the app's private files directory.
func Init(dataDir string) error {
	mu.Lock()
	defer mu.Unlock()
	if dataDir == "" {
		return errors.New("empty data dir")
	}
	if mgr == nil {
		// Phones: collect earlier and keep a soft heap ceiling so several warm
		// Xray paths never push the VPN process into the low-memory killer.
		// A ceiling that is too tight makes the collector run continuously
		// (CPU burn + latency spikes). 60% growth with a 224 MiB soft limit keeps
		// RSS low while leaving headroom for a single Xray path + tun2socks.
		debug.SetGCPercent(60)
		debug.SetMemoryLimit(224 << 20)
		logger.SetConsoleEnabled(false)
		mgr = sohrabi.New(sohrabi.Options{DataDir: dataDir, Platform: "android"})
	}
	return nil
}

func manager() (*sohrabi.Manager, error) {
	mu.Lock()
	defer mu.Unlock()
	if mgr == nil {
		return nil, errors.New("mobile.Init was not called")
	}
	return mgr, nil
}

// StartProxy runs the tunnel as a local SOCKS5/HTTP proxy only.
func StartProxy(profileJSON string) error {
	m, err := manager()
	if err != nil {
		return err
	}
	p, err := profile.Parse([]byte(profileJSON))
	if err != nil {
		return err
	}
	stopTun()
	return m.Start(p)
}

// StartVPN runs the tunnel and routes the whole device through it.
// tunFd must be a detached TUN file descriptor (Go takes ownership).
func StartVPN(profileJSON string, tunFd int, mtu int) error {
	// Kotlin hands us a dup, retaining its original ParcelFileDescriptor.
	// On early failure we consume that duplicate exactly as on success.
	handedToTun := false
	defer func() {
		if !handedToTun && tunFd > 0 {
			_ = os.NewFile(uintptr(tunFd), "sohrabi-tun").Close()
		}
	}()

	m, err := manager()
	if err != nil {
		return err
	}
	if tunFd <= 0 {
		return errors.New("invalid TUN file descriptor")
	}
	if mtu <= 0 {
		mtu = 1500
	}
	p, err := profile.Parse([]byte(profileJSON))
	if err != nil {
		return err
	}
	// Android VPN intentionally sinks IPv6 through the Xray routing guard.
	p.BlockIPv6 = true
	// The engine must listen on loopback for tun2socks.
	p.ListenIP = "127.0.0.1"
	// Stop the old userspace bridge before replacing the manager session. The
	// Java-owned TUN descriptor remains open and becomes the fail-closed sink
	// until this new bridge is successfully attached.
	stopTun()
	if err := m.Start(p); err != nil {
		return err
	}
	// Proxy profiles expose a stable switchboard immediately. The legacy DNS
	// engine opens its SOCKS listener only after MTU/session initialization, so
	// do not impose this short proxy-only readiness deadline on DNS mode.
	if p.IsProxy() {
		if err := waitForLocalListener(net.JoinHostPort(p.ListenIP, strconv.Itoa(p.SocksPort)), 8*time.Second); err != nil {
			m.Stop()
			return err
		}
	}

	key := &engine.Key{
		MTU:        mtu,
		Proxy:      socksProxyURL(p),
		Device:     fmt.Sprintf("fd://%d", tunFd),
		LogLevel:   "warn",
		UDPTimeout: 60 * time.Second,
		// Larger windows keep the DNS tunnel's long RTT from throttling TCP.
		TCPModerateReceiveBuffer: true,
	}
	handedToTun = true // tun2socks now owns the descriptor, including its shutdown.
	if err := startTun(key); err != nil {
		m.Stop()
		return err
	}
	return nil
}

func socksProxyURL(p profile.Profile) string {
	proxyURL := &url.URL{
		Scheme: "socks5",
		Host:   net.JoinHostPort("127.0.0.1", strconv.Itoa(p.SocksPort)),
	}
	// Share-link/Xray SOCKS inbounds are deliberately no-auth. Only the
	// legacy DNS engine honours the profile's local SOCKS credentials.
	if !p.IsProxy() && p.SocksUser != "" {
		proxyURL.User = url.UserPassword(p.SocksUser, p.SocksPass)
	}
	return proxyURL.String()
}

// waitForLocalListener prevents tun2socks from being attached before the
// Android-facing SOCKS endpoint exists. It checks only the local TCP listener;
// remote reachability remains the supervisor's responsibility.
func waitForLocalListener(address string, timeout time.Duration) error {
	deadline := time.Now().Add(timeout)
	var lastErr error
	for time.Now().Before(deadline) {
		conn, err := net.DialTimeout("tcp", address, 250*time.Millisecond)
		if err == nil {
			_ = conn.Close()
			return nil
		}
		lastErr = err
		time.Sleep(100 * time.Millisecond)
	}
	if lastErr == nil {
		lastErr = errors.New("listener did not accept a connection")
	}
	return fmt.Errorf("local SOCKS listener did not become ready: %w", lastErr)
}

func startTun(key *engine.Key) (err error) {
	mu.Lock()
	defer mu.Unlock()
	defer func() {
		if r := recover(); r != nil {
			err = fmt.Errorf("tun2socks failed: %v", r)
		}
	}()
	engine.Insert(key)
	engine.Start()
	tunActive = true
	return nil
}

func stopTun() {
	mu.Lock()
	defer mu.Unlock()
	if !tunActive {
		return
	}
	func() {
		defer func() { _ = recover() }()
		engine.Stop()
	}()
	tunActive = false
}

// Stop stops the tunnel (and the TUN bridge, if any).
func Stop() {
	stopTun()
	if m, err := manager(); err == nil {
		m.Stop()
	}
}

// NetworkChanged must be called from a ConnectivityManager callback.
func NetworkChanged() {
	if m, err := manager(); err == nil {
		m.NetworkChanged()
	}
}

// Status returns the live status JSON.
func Status() string {
	m, err := manager()
	if err != nil {
		return `{"state":"idle"}`
	}
	raw, _ := json.Marshal(m.Status())
	return string(raw)
}

// Logs returns log lines with seq > after as a JSON array.
func Logs(after int64, max int) string {
	m, err := manager()
	if err != nil || after < 0 {
		return "[]"
	}
	raw, _ := json.Marshal(m.Logs(uint64(after), max))
	return string(raw)
}

// ClearLogs empties the log buffer.
func ClearLogs() {
	if m, err := manager(); err == nil {
		m.ClearLogs()
	}
}

// ScanStart tests the profile's resolvers in the background.
func ScanStart(profileJSON string) error {
	m, err := manager()
	if err != nil {
		return err
	}
	p, err := profile.Parse([]byte(profileJSON))
	if err != nil {
		return err
	}
	return m.StartScan(p)
}

// ScanStatus returns the scan JSON.
func ScanStatus() string {
	m, err := manager()
	if err != nil {
		return `{"running":false}`
	}
	raw, _ := json.Marshal(m.ScanStatus())
	return string(raw)
}

// ScanStop cancels a scan.
func ScanStop() {
	if m, err := manager(); err == nil {
		m.StopScan()
	}
}

// Version returns the Sohrabi layer version.
func Version() string { return sohrabi.Version }

// ConfigureNativeDir is called before Init with Android's extracted native
// library directory. Never execute binaries downloaded into writable storage.
func ConfigureNativeDir(dir string) {
	if dir != "" {
		_ = os.Setenv("SOHRABI_NATIVE_DIR", dir)
	}
}
func ImportLinks(text string) (string, error) {
	profiles, err := sohrabi.ImportLinks(text)
	if err != nil {
		return "", err
	}
	raw, err := json.Marshal(profiles)
	return string(raw), err
}
func Ping(profileJSON string) (int64, error) {
	m, err := manager()
	if err != nil {
		return -1, err
	}
	p, err := profile.Parse([]byte(profileJSON))
	if err != nil {
		return -1, err
	}
	timeout := 25 * time.Second
	if p.Kind == "aether" {
		timeout = sharelink.AetherStartupTimeout + time.Minute
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	return m.Ping(ctx, p)
}

// PingInfo returns {"delayMs":..,"exitIp":..,"country":..} as JSON.
func PingInfo(profileJSON string, geo bool) (string, error) {
	m, err := manager()
	if err != nil {
		return "", err
	}
	p, err := profile.Parse([]byte(profileJSON))
	if err != nil {
		return "", err
	}
	timeout := 30 * time.Second
	if p.Kind == "aether" {
		timeout = sharelink.AetherStartupTimeout + time.Minute
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	info, err := m.PingInfo(ctx, p, geo)
	if err != nil {
		return "", err
	}
	raw, err := json.Marshal(info)
	return string(raw), err
}
func Capabilities() string {
	caps := sharelink.Capabilities("")
	if m, err := manager(); err == nil {
		caps = m.Capabilities()
	}
	caps["vpn"] = true
	caps["systemProxy"] = false
	caps["windowsTun"] = false
	raw, _ := json.Marshal(caps)
	return string(raw)
}
func LeakCheck() (string, error) {
	m, err := manager()
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	result, err := m.LeakCheck(ctx)
	if err != nil {
		return "", err
	}
	raw, err := json.Marshal(result)
	return string(raw), err
}

// LogPlatform adds bounded Android host diagnostics to the in-app log ring.
// Callers must redact profile links and credentials before passing messages.
func LogPlatform(level string, message string) {
	m, err := manager()
	if err != nil {
		return
	}
	m.LogPlatform(level, message)
}
