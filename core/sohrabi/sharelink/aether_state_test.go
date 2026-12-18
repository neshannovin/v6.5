// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestAetherPersistentLeaseAndIsolatedProbe(t *testing.T) {
	identity:=t.TempDir()
	cache:=filepath.Join(identity,"aether-masque-lastconn.toml")
	if err:=os.WriteFile(cache,[]byte("peer = \"1.1.1.1:443\"\n"),0600);err!=nil{t.Fatal(err)}
	dir,release,err:=acquireAetherWorkDir(identity)
	if err!=nil{t.Fatal(err)}
	defer release()
	if dir!=identity{t.Fatal("first owner must use durable state")}
	probe,releaseProbe,err:=acquireAetherWorkDir(identity)
	if err!=nil{t.Fatal(err)}
	defer releaseProbe()
	if probe==identity{t.Fatal("probe shares live Psiphon datastore")}
	if _,err:=os.Stat(filepath.Join(probe,filepath.Base(cache)));err!=nil{t.Fatal("probe lacks gateway snapshot")}
	releaseProbe()
	if _,err:=os.Stat(probe);!os.IsNotExist(err){t.Fatal("probe scratch retained")}
	release()
	release() // idempotent lease cleanup
	if _,err:=os.Stat(cache);err!=nil{t.Fatal("disconnect deleted validated gateway cache")}
	next,releaseNext,err:=acquireAetherWorkDir(identity)
	if err!=nil{t.Fatal(err)}
	defer releaseNext()
	if next!=identity{t.Fatal("reconnect must reuse persistent state")}
}

func TestAetherDiagnosticsNeverEchoNativeSecrets(t *testing.T) {
	const secret="vless://private-token@example.invalid"
	for _,line:=range []string{
		"unknown option "+secret,
		"psiphon panic: "+secret,
		"no usable MASQUE gateway found: "+secret,
		"starting psiphon through the tunnel at "+secret,
		"cached gateway "+secret+" still works; skipping scan",
	}{
		phase,reason:=aetherLogSummary(line)
		if phase=="" && reason==""{t.Fatal("expected a safe summary")}
		if strings.Contains(phase+reason,secret){t.Fatal("native credential escaped")}
	}
}

func TestInheritedAetherSettingsCannotSuppressReadiness(t *testing.T) {
	t.Setenv("AETHER_CONFIG","private-config")
	t.Setenv("RUST_LOG","off")
	for _,entry:=range aetherEnvironment(){
		key,_,_:=strings.Cut(entry,"=")
		if strings.HasPrefix(strings.ToUpper(key),"AETHER_") || strings.EqualFold(key,"RUST_LOG"){
			t.Fatal("inherited native setting leaked")
		}
	}
}
