// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"os"
	"strings"
	"sync"
)

var aetherWorkDirs = struct {
	sync.Mutex
	busy map[string]bool
}{busy: make(map[string]bool)}

// Aether's lastconn TOMLs hold a validated gateway ring. Its Psiphon directory
// holds learned servers/tactics. Neither is disposable session scratch.
func acquireAetherWorkDir(identityDir string) (string, func(), error) {
	aetherWorkDirs.Lock()
	if !aetherWorkDirs.busy[identityDir] {
		aetherWorkDirs.busy[identityDir] = true
		aetherWorkDirs.Unlock()
		var once sync.Once
		return identityDir, func() { once.Do(func() {
			aetherWorkDirs.Lock()
			delete(aetherWorkDirs.busy, identityDir)
			aetherWorkDirs.Unlock()
		}) }, nil
	}
	aetherWorkDirs.Unlock()
	dir, err := os.MkdirTemp(identityDir, "probe-")
	if err != nil { return "", nil, err }
	// Only read small TOML snapshots. Never copy an open Psiphon/Badger DB.
	copyAetherKeys(identityDir, dir, false)
	return dir, func() { _ = os.RemoveAll(dir) }, nil
}

// Profile options own all Aether settings. An inherited log filter must not
// suppress the literal Psiphon readiness announcement; inherited config paths
// must not redirect one profile into another profile's datastore.
func aetherEnvironment() []string {
	env := make([]string, 0, len(os.Environ()))
	for _, entry := range os.Environ() {
		key, _, _ := strings.Cut(entry, "=")
		key = strings.ToUpper(key)
		if strings.HasPrefix(key, "AETHER_") || key == "RUST_LOG" { continue }
		env = append(env, entry)
	}
	return env
}

// Do not expose raw native lines: they can contain peer addresses, credentials
// and Psiphon notice payloads. Return only this closed set of safe explanations.
func aetherLogSummary(line string) (phase, reason string) {
	line = strings.ToLower(line)
	switch {
	case strings.Contains(line, "unknown option") || strings.Contains(line, "unknown argument"):
		return "", "aether_cli_mismatch: نسخهٔ Aether با گزینه‌های این برنامه سازگار نیست؛ بستهٔ کامل را به‌روز کنید."
	case strings.Contains(line, "psiphon") && (strings.Contains(line, "panic:") || strings.Contains(line, "stopped before") || strings.Contains(line, "not ready") || strings.Contains(line, "not installed") || strings.Contains(line, "did not come up") || strings.Contains(line, "would not start")):
		return "", "psiphon_not_ready: هستهٔ Psiphon شروع نشد یا به تونل نرسید؛ فایل همراه و دسترسی شبکه را بررسی کنید."
	case strings.Contains(line, "no usable") && strings.Contains(line, "gateway"):
		return "در حال جست‌وجوی دوبارهٔ مسیر Aether.", "aether_no_gateway: اسکن Aether هنوز مسیر پاسخ‌گو پیدا نکرده است؛ این شبکه ممکن است مسیرهای WARP را مسدود کند."
	case strings.Contains(line, "psiphon is ready"):
		return "زنجیرهٔ Psiphon آماده شد؛ در حال بررسی مسیر.", ""
	case strings.Contains(line, "starting psiphon"):
		return "مسیر Aether آماده شد؛ در حال راه‌اندازی Psiphon روی تونل.", ""
	case strings.Contains(line, "cached gateway") && strings.Contains(line, "skipping scan"):
		return "مسیر ذخیره‌شده پاسخ داد؛ اسکن تکراری انجام نشد.", ""
	case strings.Contains(line, "scan") || strings.Contains(line, "cached gateway"):
		return "در حال یافتن مسیر پاسخ‌گوی Aether؛ لطفاً منتظر بمانید.", ""
	case strings.Contains(line, "provision") || strings.Contains(line, "registering"):
		return "در حال ثبت امن هویت Aether.", ""
	}
	return "", ""
}
