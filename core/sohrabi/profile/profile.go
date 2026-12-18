// Package profile converts a Sohrabi GUI profile into MasterDnsVPN engine
// configuration files. MIT License.
package profile

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"runtime"
	"sort"
	"strings"
	"sync"

	"sohrabi-core/internal/config"
	"sohrabi-core/sohrabi/sharelink"
)

// Profile is the JSON document exchanged with the GUI.
type Profile struct {
	Kind                string         `json:"kind"`
	ShareLink           string         `json:"shareLink"`
	Routing             string         `json:"routing"`
	CustomRules         []string       `json:"customRules"`
	Fragment            string         `json:"fragment"`
	Network             string         `json:"network"`
	KillSwitch          bool           `json:"killSwitch"`
	BlockIPv6           bool           `json:"blockIPv6"`
	BlockSTUN           bool           `json:"blockSTUN"`
	ID                  string         `json:"id"`
	Name                string         `json:"name"`
	Domains             []string       `json:"domains"`
	Key                 string         `json:"key"`
	Encryption          int            `json:"encryption"`
	Resolvers           string         `json:"resolvers"`
	Preset              string         `json:"preset"`
	Protocol            string         `json:"protocol"`
	ListenIP            string         `json:"listenIp"`
	SocksPort           int            `json:"socksPort"`
	HTTPPort            int            `json:"httpPort"`
	SocksUser           string         `json:"socksUser"`
	SocksPass           string         `json:"socksPass"`
	LocalDNS            bool           `json:"localDns"`
	LocalDNSPort        int            `json:"localDnsPort"`
	FakeDNS             bool           `json:"fakeDns"`
	Strategy            *int           `json:"strategy,omitempty"`
	Duplication         *int           `json:"duplication,omitempty"`
	UploadCompression   *int           `json:"uploadCompression,omitempty"`
	DownloadCompression *int           `json:"downloadCompression,omitempty"`
	LogLevel            string         `json:"logLevel"`
	Advanced            map[string]any `json:"advanced,omitempty"`
}

// Parse decodes and validates a profile.
func Parse(raw []byte) (Profile, error) {
	var p Profile
	if err := json.Unmarshal(raw, &p); err != nil {
		return p, fmt.Errorf("invalid profile JSON: %w", err)
	}
	if err := p.Validate(); err != nil {
		return p, err
	}
	return p, nil
}

var safeID = regexp.MustCompile(`[^a-zA-Z0-9_-]+`)

// IsProxy preserves legacy DNS profiles (empty kind), while links always
// select proxy mode, including links imported into an old DNS-shaped document.
func (p Profile) IsProxy() bool {
	return (p.Kind != "" && p.Kind != "dns") || p.ShareLink != ""
}

// Validate checks the mandatory fields.
func (p *Profile) Validate() error {
	p.Kind = strings.ToLower(strings.TrimSpace(p.Kind))
	if p.IsProxy() {
		if strings.TrimSpace(p.ShareLink) == "" {
			return errors.New("proxy profile needs a share link")
		}
		node, err := sharelink.Parse(p.ShareLink)
		if err != nil {
			return fmt.Errorf("invalid proxy profile: %w", err)
		}
		if p.Kind != "" && p.Kind != "dns" && p.Kind != node.Kind {
			return errors.New("profile kind does not match its share link")
		}
		p.Kind = node.Kind
		p.ShareLink = node.Link()
		if p.Name == "" {
			p.Name = node.Name
		}
		if p.SocksPort < 0 || p.SocksPort > 65535 || p.HTTPPort < 0 || p.HTTPPort > 65535 {
			return errors.New("invalid port")
		}
		if p.SocksPort == 0 {
			p.SocksPort = 10808
		}
		if p.HTTPPort != 0 && p.HTTPPort == p.SocksPort {
			return errors.New("SOCKS and HTTP ports must differ")
		}
		// Proxy listeners never bind publicly, even for imported DNS documents.
		p.ListenIP = "127.0.0.1"
		if p.ID = safeID.ReplaceAllString(p.ID, ""); p.ID == "" {
			p.ID = "default"
		}
		if p.Routing == "" {
			p.Routing = "global"
		}
		switch p.Routing {
		case "global", "iran", "custom":
		default:
			return errors.New("invalid routing mode")
		}
		if p.Fragment == "" {
			p.Fragment = "off"
		}
		switch p.Fragment {
		case "off", "none", "auto", "light", "balanced", "strong", "aggressive":
		default:
			return errors.New("invalid fragment preset")
		}
		if p.Network == "" {
			p.Network = "auto"
		}
		switch p.Network {
		case "auto", "wifi", "ethernet", "mobile", "cellular", "metered":
		default:
			return errors.New("invalid network hint")
		}
		if len(p.CustomRules) > 2048 {
			return errors.New("too many custom routing rules")
		}
		for _, rule := range p.CustomRules {
			if len(rule) > 4096 {
				return errors.New("custom routing rule is too long")
			}
		}
		return nil
	}
	p.Kind = "dns"
	clean := make([]string, 0, len(p.Domains))
	for _, d := range p.Domains {
		d = strings.TrimSuffix(strings.ToLower(strings.TrimSpace(d)), ".")
		if d != "" {
			clean = append(clean, d)
		}
	}
	p.Domains = clean
	if len(p.Domains) == 0 {
		return errors.New("profile needs at least one tunnel domain")
	}
	if p.Encryption < 0 || p.Encryption > 5 {
		return fmt.Errorf("invalid encryption method %d", p.Encryption)
	}
	if p.Encryption != 0 && strings.TrimSpace(p.Key) == "" {
		return errors.New("encryption key is required")
	}
	if len(ResolverLines(p.Resolvers)) == 0 {
		return errors.New("profile needs at least one resolver")
	}
	if p.SocksPort < 0 || p.SocksPort > 65535 || p.HTTPPort < 0 || p.HTTPPort > 65535 {
		return errors.New("invalid port")
	}
	if p.SocksPort == 0 {
		p.SocksPort = 10808
	}
	if p.ListenIP == "" {
		p.ListenIP = "127.0.0.1"
	}
	if p.ID = safeID.ReplaceAllString(p.ID, ""); p.ID == "" {
		p.ID = "default"
	}
	if p.Preset == "" {
		p.Preset = "auto"
	}
	return nil
}

// ResolverLines returns cleaned resolver lines (comments removed).
func ResolverLines(text string) []string {
	var out []string
	seen := map[string]bool{}
	for _, line := range strings.FieldsFunc(text, func(r rune) bool { return r == '\n' || r == '\r' || r == ',' || r == ';' }) {
		if i := strings.IndexByte(line, '#'); i >= 0 {
			line = line[:i]
		}
		line = strings.TrimSpace(line)
		if line == "" || seen[line] {
			continue
		}
		seen[line] = true
		out = append(out, line)
	}
	return out
}

// Preset names.
const (
	PresetAuto     = "auto"
	PresetBalanced = "balanced"
	PresetTurbo    = "turbo"
	PresetSurvival = "survival"
	PresetStealth  = "stealth"
)

// Ladder returns the escalation order used by the self-healing supervisor.
// "auto" starts balanced and escalates to survival when the network is hard.
func Ladder(preset string) []string {
	switch preset {
	case PresetTurbo, PresetSurvival, PresetStealth, PresetBalanced:
		return []string{preset}
	default:
		return []string{PresetBalanced, PresetSurvival}
	}
}

// presetValues are engine overrides per preset (TOML keys).
func presetValues(preset string) map[string]any {
	switch preset {
	case PresetTurbo:
		// Clean networks: less duplication, more parallelism, faster timers.
		return map[string]any{
			"PACKET_DUPLICATION_COUNT":                  1,
			"SETUP_PACKET_DUPLICATION_COUNT":            2,
			"RESOLVER_BALANCING_STRATEGY":               9,
			"MAX_ACTIVE_RESOLVERS":                      24,
			"RX_TX_WORKERS":                             6,
			"ARQ_WINDOW_SIZE":                           900,
			"ARQ_INITIAL_RTO_SECONDS":                   0.7,
			"ARQ_MAX_RTO_SECONDS":                       4.0,
			"DISPATCHER_IDLE_POLL_INTERVAL_SECONDS":     0.010,
			"PING_AGGRESSIVE_INTERVAL_SECONDS":          0.080,
			"MTU_TEST_PARALLELISM":                      32,
			"MICRO_BURST_PARALLELISM":                   16,
			"STREAM_RESOLVER_FAILOVER_RESEND_THRESHOLD": 1,
			"STREAM_RESOLVER_FAILOVER_COOLDOWN":         1.5,
		}
	case PresetSurvival:
		// Hostile / lossy networks: redundancy and patience over speed.
		return map[string]any{
			"PACKET_DUPLICATION_COUNT":            3,
			"SETUP_PACKET_DUPLICATION_COUNT":      5,
			"RESOLVER_BALANCING_STRATEGY":         6,
			"MIN_DOWNLOAD_MTU":                    100,
			"MAX_UPLOAD_MTU":                      120,
			"MAX_BURST_LOSS_RATIO":                0.35,
			"ARQ_INITIAL_RTO_SECONDS":             1.5,
			"ARQ_MAX_RTO_SECONDS":                 8.0,
			"AUTO_DISABLE_TIMEOUT_WINDOW_SECONDS": 60.0,
			"SESSION_INIT_RACING_COUNT":           5,
			"MTU_TEST_RETRIES":                    3,
			"MTU_TEST_TIMEOUT":                    3.0,
		}
	case PresetStealth:
		// Low query rate: fewer resolvers, slower pings, gentle probing.
		return map[string]any{
			"PACKET_DUPLICATION_COUNT":         1,
			"SETUP_PACKET_DUPLICATION_COUNT":   2,
			"RX_TX_WORKERS":                    2,
			"MAX_ACTIVE_RESOLVERS":             8,
			"PING_AGGRESSIVE_INTERVAL_SECONDS": 0.25,
			"PING_LAZY_INTERVAL_SECONDS":       1.5,
			"MTU_TEST_PARALLELISM":             6,
			"MICRO_BURST_PARALLELISM":          4,
		}
	default: // balanced
		return map[string]any{
			"PACKET_DUPLICATION_COUNT":       2,
			"SETUP_PACKET_DUPLICATION_COUNT": 3,
			"RESOLVER_BALANCING_STRATEGY":    9,
		}
	}
}

// platformValues applies host-specific tuning recommended by upstream docs.
func platformValues() map[string]any {
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		return map[string]any{
			"MICRO_BURST_PARALLELISM": 6,
			"MTU_TEST_PARALLELISM":    12,
		}
	}
	return map[string]any{}
}

// EngineValues builds the engine key/value map for one ladder step.
func (p Profile) EngineValues(preset string, dataDir string) map[string]any {
	values := map[string]any{
		"PROTOCOL_TYPE":                     "SOCKS5",
		"LISTEN_IP":                         p.ListenIP,
		"LISTEN_PORT":                       p.SocksPort,
		"DOMAINS":                           p.Domains,
		"DATA_ENCRYPTION_METHOD":            p.Encryption,
		"ENCRYPTION_KEY":                    p.Key,
		"LOG_LEVEL":                         "INFO",
		"INTERACTIVE_STATS_ENABLED":         false,
		"RUNTIME_STATS_INTERVAL_SECONDS":    0.0,
		"AUTO_SAVE_RANKED_RESOLVERS":        true,
		"RECHECK_INACTIVE_SERVERS_ENABLED":  true,
		"LOCAL_DNS_ENABLED":                 p.LocalDNS,
		"LOCAL_DNS_IP":                      "127.0.0.1",
		"LOCAL_DNS_CACHE_PERSIST_TO_FILE":   true,
		"LOCAL_DNS_TTL_AWARE":               true,
		"LOCAL_DNS_PENDING_TIMEOUT_SECONDS": 4.0,
		"FAKE_DNS_ENABLED":                  p.FakeDNS,
		"SOCKS5_AUTH":                       p.SocksUser != "",
		"SOCKS5_USER":                       p.SocksUser,
		"SOCKS5_PASS":                       p.SocksPass,
	}
	if strings.EqualFold(p.Protocol, "TCP") {
		values["PROTOCOL_TYPE"] = "TCP"
	}
	if p.LocalDNSPort > 0 {
		values["LOCAL_DNS_PORT"] = p.LocalDNSPort
	} else {
		values["LOCAL_DNS_PORT"] = 5353
	}
	if p.LogLevel != "" {
		values["LOG_LEVEL"] = strings.ToUpper(p.LogLevel)
	}
	for k, v := range platformValues() {
		values[k] = v
	}
	for k, v := range presetValues(preset) {
		values[k] = v
	}
	if p.Strategy != nil {
		values["RESOLVER_BALANCING_STRATEGY"] = *p.Strategy
	}
	if p.Duplication != nil {
		values["PACKET_DUPLICATION_COUNT"] = *p.Duplication
		if *p.Duplication+1 > 2 {
			values["SETUP_PACKET_DUPLICATION_COUNT"] = *p.Duplication + 1
		}
	}
	if p.UploadCompression != nil {
		values["UPLOAD_COMPRESSION_TYPE"] = *p.UploadCompression
	}
	if p.DownloadCompression != nil {
		values["DOWNLOAD_COMPRESSION_TYPE"] = *p.DownloadCompression
	}
	for k, v := range p.Advanced {
		values[strings.ToUpper(strings.TrimSpace(k))] = v
	}
	return values
}

// UnknownAdvancedKeys lists advanced keys that the engine does not know,
// so typos are reported instead of being silently ignored.
func (p Profile) UnknownAdvancedKeys() []string {
	known := map[string]bool{}
	t := reflect.TypeOf(config.ClientConfig{})
	for i := 0; i < t.NumField(); i++ {
		if tag := t.Field(i).Tag.Get("toml"); tag != "" && tag != "-" {
			known[tag] = true
		}
	}
	var unknown []string
	for k := range p.Advanced {
		if !known[strings.ToUpper(strings.TrimSpace(k))] {
			unknown = append(unknown, k)
		}
	}
	sort.Strings(unknown)
	return unknown
}

// WriteEngineFiles writes client_config.json and client_resolvers.txt into
// dir and returns the config path. The engine's auto-ranked resolver block
// from previous runs is preserved, giving an instant "warm start".
func (p Profile) WriteEngineFiles(dir string, preset string) (string, error) {
	if p.IsProxy() {
		return "", errors.New("proxy profiles must use the sharelink runtime")
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	raw, err := json.MarshalIndent(p.EngineValues(preset, dir), "", "  ")
	if err != nil {
		return "", err
	}
	cfgPath := filepath.Join(dir, "client_config.json")
	if err := writeAtomic(cfgPath, raw); err != nil {
		return "", err
	}
	resolversPath := filepath.Join(dir, "client_resolvers.txt")
	var b strings.Builder
	if previous, err := os.ReadFile(resolversPath); err == nil {
		if block := rankedBlock(string(previous)); block != "" {
			b.WriteString(block)
			b.WriteString("\n")
		}
	}
	b.WriteString("# Sohrabi resolver list (managed by the app)\n")
	for _, line := range ResolverLines(p.Resolvers) {
		b.WriteString(line)
		b.WriteString("\n")
	}
	if err := writeAtomic(resolversPath, []byte(b.String())); err != nil {
		return "", err
	}
	return cfgPath, nil
}

func rankedBlock(text string) string {
	start := strings.Index(text, config.AutoRankedHeaderMarker)
	end := strings.Index(text, config.AutoRankedFooterMarker)
	if start < 0 || end < start {
		return ""
	}
	return text[start : end+len(config.AutoRankedFooterMarker)]
}

var atomicWriteMu sync.Mutex

func writeAtomic(path string, data []byte) error {
	atomicWriteMu.Lock()
	defer atomicWriteMu.Unlock()
	// A unique temp file avoids collisions when Windows antivirus/indexing or
	// two profile operations overlap. Keep it in the destination directory so
	// the final rename stays on the same volume.
	tmp, err := os.CreateTemp(filepath.Dir(path), ".sohrabi-config-*.tmp")
	if err != nil {
		return fmt.Errorf("create temporary config: %w", err)
	}
	tmpPath := tmp.Name()
	defer os.Remove(tmpPath)
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write temporary config: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("flush temporary config: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("close temporary config: %w", err)
	}
	if err := os.Rename(tmpPath, path); err == nil {
		return nil
	}

	// Windows does not replace an existing destination with os.Rename.
	// Move the old file aside first, and restore it if the new rename fails.
	backup := path + ".sohrabi-backup"
	if err := os.Remove(backup); err != nil && !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("remove stale config backup: %w", err)
	}
	if _, statErr := os.Stat(path); statErr == nil {
		if err := os.Rename(path, backup); err != nil {
			return fmt.Errorf("move previous config aside: %w", err)
		}
	} else if !errors.Is(statErr, os.ErrNotExist) {
		return fmt.Errorf("inspect previous config: %w", statErr)
	}
	if err := os.Rename(tmpPath, path); err != nil {
		if _, backupErr := os.Stat(backup); backupErr == nil {
			_ = os.Rename(backup, path)
		}
		return fmt.Errorf("install new config: %w", err)
	}
	_ = os.Remove(backup)
	return nil
}
