// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"

	xray "github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
	_ "github.com/xtls/xray-core/main/distro/all"
)

type RuntimeOptions struct {
	SocksPort int
	HTTPPort int
	DataDir string
	Routing string
	CustomRules []string
	Fragment string
	Network string
	BlockIPv6 bool
	BlockSTUN bool
	// Chain is an optional first-hop share link (raw or base64url).
	Chain string
	// Progress receives fixed, credential-free startup phases; never native log text.
	Progress func(string)
}

// Session owns Xray and, when used, exactly one Aether child. Close is
// idempotent and safe concurrently with parent-context cancellation.
type Session struct {
	instance *xray.Instance
	socksAddr string
	cancel context.CancelFunc
	child *exec.Cmd
	childDone chan struct{}
	childStop func()
	cleanup func()
	done chan struct{}
	once sync.Once
	closeErr error
}

// Done closes when the native child or the session stops.
func (s *Session) Done() <-chan struct{} { return s.done }

func (s *Session) SocksAddr()string{if s==nil{return ""};return s.socksAddr}
func (s *Session) Close()error{
	if s==nil{return nil}
	s.once.Do(func(){
		s.cancel()
		if s.instance!=nil{s.closeErr=s.instance.Close()}
		if s.child!=nil{
			// CommandContext also kills it; this makes shutdown immediate even if
			// a custom parent context delays scheduling its cancellation watcher.
			s.childStop()
			<-s.childDone // reap; Wait owns pipe drain and process resources.
		}
		if s.cleanup!=nil{s.cleanup()}
		close(s.done)
	})
	return s.closeErr
}

// Start confirms a local SOCKS5 listener, NOT remote Internet reachability.
// The caller must perform a proxied HTTPS health check before showing connected.
// DNS endpoint bootstrap may use the host resolver before the tunnel is up.
func Start(parent context.Context,link string,opts RuntimeOptions)(*Session,error){
	if parent==nil{return nil,errors.New("runtime context is required")}
	if err:=parent.Err();err!=nil{return nil,err}
	n,err:=Parse(link);if err!=nil{return nil,err}
	o:=Options{SocksPort:opts.SocksPort,HTTPPort:opts.HTTPPort,Routing:opts.Routing,CustomRules:opts.CustomRules,Fragment:opts.Fragment,Network:opts.Network,BlockIPv6:opts.BlockIPv6,BlockSTUN:opts.BlockSTUN}
	if o.SocksPort==0{o.SocksPort=10808}
	if err:=validateOptions(o);err!=nil{return nil,err}
	chainLink:=opts.Chain
	if n.Kind=="warp" && n.Query["chain"]!=""{chainLink=n.Query["chain"]}
	if chainLink!="" && n.Kind!="aether" && n.Kind!="serverless"{
		c,err:=DecodeChain(chainLink);if err!=nil{return nil,err}
		if c.Kind=="warp"{
			// Proton/any WireGuard over WARP: WARP is the first hop here.
			if n.Kind=="warp"{return nil,errors.New("WARP cannot be chained through WARP")}
			if opts.DataDir==""{return nil,errors.New("runtime DataDir is required")}
			account,ok:=loadWarpAccount(opts.DataDir)
			if !ok{
				account,err=registerWarp(parent,opts.DataDir,"")
				if err!=nil{return nil,err}
			}
			c=warpNode(c,account)
		}
		o.Chain=&c
	}
	if n.Kind!="aether" && n.Kind!="warp"{
		// Reject unsupported imported links before any DNS lookup or I/O.
		if _,err:=BuildConfig(n,o);err!=nil{return nil,err}
	}
	if opts.DataDir==""{return nil,errors.New("runtime DataDir is required")}
	dataDir,err:=filepath.Abs(opts.DataDir);if err!=nil{return nil,err}
	o.GeoAssets=geoAssetsAvailable(dataDir)
	if err:=os.MkdirAll(dataDir,0o700);err!=nil{return nil,fmt.Errorf("create runtime data directory: %w",err)}
	// Xray's asset path is process-global. Multiple sessions may share this
	// directory, but changing it while a session is alive is refused.
	release,err:=acquireAssets(dataDir);if err!=nil{return nil,err}
	ctx,cancel:=context.WithCancel(parent)
	s:=&Session{socksAddr:net.JoinHostPort("127.0.0.1",strconv.Itoa(o.SocksPort)),cancel:cancel,done:make(chan struct{})}
	fail:=func(err error)(*Session,error){_ = s.Close();release();return nil,err}
	for _,port:=range []int{o.SocksPort,o.HTTPPort}{
		if port>0{if err:=checkFree(port);err!=nil{return fail(errors.New("local proxy port is already in use"))}}
	}
	if n.Kind=="aether"{
		if opts.BlockIPv6 && n.Query["ip"]!="v4"{n.Query["ip"]="v4"}
		if opts.Fragment!="" && opts.Fragment!="off" && opts.Fragment!="none"{
			p:=n.Query["protocol"]
			if !(p=="masque" || p=="mim" || p=="wg-over-masque") || !overMasqueHTTP2(n.Query){
				return fail(errors.New("Aether fragmentation requires MASQUE over HTTP/2"))
			}
			n.Query["fragment"]="1"
			n.Query["fragment_size"]="100-200";n.Query["fragment_delay"]="10-20"
			if opts.Fragment=="light"{n.Query["fragment_delay"]="1-5"}
			if opts.Fragment=="strong" || opts.Fragment=="aggressive"{n.Query["fragment_size"]="10-30";n.Query["fragment_delay"]="10-30"}
		}
		o.AetherSocksPort,err=startAether(ctx,s,n,dataDir,opts.Progress)
		if err!=nil{return fail(err)}
	}else if n.Kind=="warp"{
		account,ok:=loadWarpAccount(dataDir)
		if !ok{
			if opts.Progress!=nil{opts.Progress("ثبت دستگاه WARP…")}
			account,err=registerWarp(ctx,dataDir,"")
			if err!=nil && o.Chain!=nil{
				// Registration API blocked: register through the chain hop itself.
				port,e:=freeSidecarPort(false)
				if e==nil{
					hop,e:=Start(ctx,o.Chain.Raw,RuntimeOptions{SocksPort:port,DataDir:dataDir,Network:opts.Network,BlockIPv6:opts.BlockIPv6,BlockSTUN:true})
					if e==nil{account,err=registerWarp(ctx,dataDir,hop.SocksAddr());_ = hop.Close()}
				}
			}
			if err!=nil{return fail(err)}
		}
		n=warpNode(n,account)
		if o.Chain!=nil{
			if err:=resolveEndpoint(ctx,o.Chain,opts.BlockIPv6);err!=nil{return fail(err)}
		}
	}else if n.Kind!="serverless"{
		if o.Chain!=nil{
			if err:=resolveEndpoint(ctx,o.Chain,opts.BlockIPv6);err!=nil{return fail(err)}
		}
		// Resolve server sockets before Xray starts so a forced IPv4 strategy
		// cannot recurse through its own DoH upstream. The TLS/HTTP name stays
		// the original hostname. Only endpoint metadata, never user traffic,
		// is resolved by the host resolver.
		if err:=resolveEndpoint(ctx,&n,opts.BlockIPv6);err!=nil{return fail(err)}
	}
	raw,err:=BuildConfig(n,o);if err!=nil{return fail(err)}
	config,err:=serial.LoadJSONConfig(bytes.NewReader(raw))
	if err!=nil{
		// Xray parser errors may embed user credentials/config JSON.
		return fail(errors.New("Xray rejected generated config; check transport, keys and required geo assets"))
	}
	s.instance,err=xray.New(config)
	if err!=nil{return fail(errors.New("Xray initialization failed"))}
	if err:=s.instance.Start();err!=nil{return fail(errors.New("Xray listener startup failed"))}
	readyCtx,readyCancel:=context.WithTimeout(ctx,5*time.Second)
	err=awaitSOCKS(readyCtx,s.socksAddr,s.childDone,nil);readyCancel()
	if err!=nil{return fail(err)}
	go func(){
		defer release()
		select{
		case <-ctx.Done():
		case <-s.childDone:
		case <-s.done:
		}
		_ = s.Close()
	}()
	return s,nil
}

var assetState struct{sync.Mutex;dir string;active int}
func acquireAssets(dir string)(func(),error){
	assetState.Lock();defer assetState.Unlock()
	if assetState.active>0 && assetState.dir!=dir{return nil,errors.New("concurrent Xray sessions must share one DataDir")}
	if assetState.active==0{
		if err:=os.Setenv("xray.location.asset",dir);err!=nil{return nil,err};assetState.dir=dir
	}
	assetState.active++
	var once sync.Once
	return func(){once.Do(func(){assetState.Lock();assetState.active--;assetState.Unlock()})},nil
}

type cachedEndpoint struct{ip string;at time.Time}
var endpointCache=struct{sync.Mutex;entries map[string]cachedEndpoint}{entries:map[string]cachedEndpoint{}}
func resolveEndpoint(ctx context.Context,n *Node,v4 bool)error{
	if ip:=net.ParseIP(n.Host);ip!=nil{
		if v4 && ip.To4()==nil{return errors.New("IPv6 server is disabled by this profile")};return nil
	}
	host:=n.Host;network:="ip";if v4{network="ip4"}
	key:=network+":"+host
	endpointCache.Lock();entry,hit:=endpointCache.entries[key];endpointCache.Unlock()
	if !hit || time.Since(entry.at)>2*time.Minute{
		lookupCtx,cancel:=context.WithTimeout(ctx,3*time.Second)
		ips,err:=net.DefaultResolver.LookupIP(lookupCtx,network,host);cancel()
		if err==nil{ips=publicIPs(ips)}
		if err!=nil || len(ips)==0{
			// Carrier DNS failed or lied (private answer): ask DoH on literal IPs.
			ips,err=dohLookup(ctx,host,v4)
			if err!=nil || len(ips)==0{return errors.New("could not resolve proxy server")}
		}
		// Prefer IPv4 for dual-stack networks to avoid a dead IPv6 route. An
		// explicitly IPv6-only link is still supported unless BlockIPv6 is set.
		ip:=ips[0];for _,candidate:=range ips{if candidate.To4()!=nil{ip=candidate;break}}
		entry=cachedEndpoint{ip:ip.String(),at:time.Now()}
		endpointCache.Lock()
		if len(endpointCache.entries)>=256{endpointCache.entries=map[string]cachedEndpoint{}}
		endpointCache.entries[key]=entry;endpointCache.Unlock()
	}
	if n.SNI==""{n.SNI=first(firstHost(n.HostHeader),n.Authority,host)}
	if n.HostHeader=="" && (n.Transport=="ws" || n.Transport=="websocket" || n.Transport=="httpupgrade" || n.Transport=="xhttp" || n.Transport=="splithttp"){n.HostHeader=host}
	n.Host=entry.ip
	return nil
}

func checkFree(port int)error{
	l,e:=net.Listen("tcp",net.JoinHostPort("127.0.0.1",strconv.Itoa(port)));if e!=nil{return e}
	return l.Close()
}
func freeSidecarPort(chain bool)(int,error){
	for i:=0;i<32;i++{
		l,e:=net.Listen("tcp","127.0.0.1:0");if e!=nil{return 0,e}
		port:=l.Addr().(*net.TCPAddr).Port
		if port>=65535{_ = l.Close();continue}
		if !chain{_ = l.Close();return port,nil}
		next,e:=net.Listen("tcp",net.JoinHostPort("127.0.0.1",strconv.Itoa(port+1)))
		_ = l.Close()
		if e==nil{_ = next.Close();return port,nil}
	}
	return 0,errors.New("could not reserve Aether local ports")
}

// Await a SOCKS protocol greeting, not just an open TCP socket. For a chain,
// PattNG additionally requires the core's literal "psiphon is ready" log word.
func awaitSOCKS(ctx context.Context,addr string,exited <-chan struct{},ready <-chan struct{})error{
	ticker:=time.NewTicker(100*time.Millisecond);defer ticker.Stop()
	chainReady:=ready==nil
	for{
		if !chainReady{select{case <-ready:chainReady=true;default:}}
		if chainReady && answersSOCKS(ctx,addr){return nil}
		select{
		case <-ctx.Done():return fmt.Errorf("SOCKS listener not ready: %w",ctx.Err())
		case <-exited:return errors.New("native sidecar exited before readiness")
		case <-ticker.C:
		}
	}
}
func answersSOCKS(ctx context.Context,addr string)bool{
	d:=net.Dialer{Timeout:250*time.Millisecond}
	c,e:=d.DialContext(ctx,"tcp",addr);if e!=nil{return false};defer c.Close()
	_ = c.SetDeadline(time.Now().Add(300*time.Millisecond))
	if _,e=c.Write([]byte{5,1,0});e!=nil{return false}
	var reply [2]byte;_,e=io.ReadFull(c,reply[:]);return e==nil && reply==[2]byte{5,0}
}

// A scan, provisioning and Psiphon's own 180-second readiness are sequential.
// Desktop/mobile ping callers must allow this budget plus the HTTPS probe.
const AetherStartupTimeout = 6*time.Minute

func startAether(ctx context.Context,s *Session,n Node,dataDir string,progress func(string))(int,error){
	binary:=findBinary("aether",dataDir)
	if binary==""{return 0,fmt.Errorf("%w: aether_missing: فایل اجرایی Aether در این نسخه نصب نشده است؛ بستهٔ کامل برنامه را دریافت کنید.",ErrUnsupported)}
	psiphon:=n.Query["psiphon"]
	needsPsiphon:=psiphon!="off" || (!overMasqueHTTP2(n.Query) && n.Query["handshake_via"]!="")
	helper:=findBinary("psiphon",dataDir)
	if needsPsiphon && helper==""{return 0,fmt.Errorf("%w: psiphon_missing: این پروفایل به فایل Psiphon نیاز دارد؛ psiphon_bundled=0 فقط فهرست همراه را غیرفعال می‌کند، نه فایل اجرایی را.",ErrUnsupported)}
	port,e:=freeSidecarPort(psiphon=="chain");if e!=nil{return 0,e}
	args,e:=AetherArguments(n,port);if e!=nil{return 0,e}
	// Stable per-link identity; no credentials in directory names. Aether owns
	// its native key files. A different link never overwrites another identity.
	hash:=sha256.Sum256([]byte(n.Raw))
	identityDir:=filepath.Join(dataDir,"aether",hex.EncodeToString(hash[:8]))
	if e:=os.MkdirAll(identityDir,0o700);e!=nil{return 0,e}
	// Keep the first owner's identity, lastconn ring and Psiphon datastore
	// on disk. Concurrent delay probes get isolated snapshots, never a live DB.
	dir,cleanup,e:=acquireAetherWorkDir(identityDir);if e!=nil{return 0,e}
	s.cleanup=cleanup
	if progress!=nil{progress("در حال آماده‌سازی Aether؛ اسکن نخست و زنجیرهٔ Psiphon ممکن است چند دقیقه طول بکشد.")}
	// Skip bundled entries exactly as PattNG does when psiphon_bundled=0.
	if needsPsiphon && n.Query["psiphon_bundled"]!="0"{
		list,e:=stagePsiphonList(dataDir,dir);if e!=nil{return 0,e}
		if list!=""{args=append(args,"--psiphon-server-entries",list)}
		// Missing list: upstream fetches/uses its persisted list. No false
		// promise that a bundled list exists.
	}
	cmd:=exec.CommandContext(ctx,binary,args...)
	prepareProcess(cmd)
	cmd.WaitDelay=2*time.Second
	var stopOnce sync.Once
	s.childStop=func(){stopOnce.Do(func(){stopProcess(cmd)})}
	cmd.Cancel=func()error{s.childStop();return nil}
	cmd.Dir=dir
	cmd.Env=append(aetherEnvironment(),
		"HOME="+dir,
		"AETHER_CONFIG="+filepath.Join(dir,"aether.toml"),
		"AETHER_MASQUE_CONFIG="+filepath.Join(dir,"aether-masque.toml"),
		"AETHER_WG_CONFIG="+filepath.Join(dir,"aether-wg.toml"),
		"AETHER_PSIPHON_DIR="+filepath.Join(dir,"psiphon"))
	if helper!=""{cmd.Env=append(cmd.Env,"AETHER_PSIPHON_BIN="+helper)}
	if runtime.GOOS=="android"{
		// PattNG's helper is a static GOOS=linux ELF on Android. It does not
		// know Android's Conscrypt CA location or have /etc/resolv.conf.
		var certs []string
		for _,p:=range []string{"/apex/com.android.conscrypt/cacerts","/system/etc/security/cacerts"}{if st,e:=os.Stat(p);e==nil && st.IsDir(){certs=append(certs,p)}}
		if len(certs)>0{cmd.Env=append(cmd.Env,"SSL_CERT_DIR="+strings.Join(certs,":"))}
		overlay:=filepath.Join(dir,"psiphon-overlay.json")
		if e:=os.WriteFile(overlay,[]byte(`{"DNSResolverAlternateServers":["1.1.1.1","1.0.0.1","8.8.8.8","8.8.4.4"]}`),0o600);e!=nil{return 0,e}
		cmd.Env=append(cmd.Env,"AETHER_PSIPHON_CONFIG="+overlay)
	}
	// io.Pipe keeps stdout and stderr merged without buffering unbounded native
	// logs or leaking links/keys into application logs.
	reader,writer:=io.Pipe()
	cmd.Stdout=writer;cmd.Stderr=writer
	ready:=make(chan struct{});var readyOnce sync.Once
	var diagnosticMu sync.Mutex
	diagnostic:=""
	logDone:=make(chan struct{})
	go func(){
		defer close(logDone)
		scan:=bufio.NewScanner(reader);scan.Buffer(make([]byte,4096),1<<20)
		for scan.Scan(){
			line:=strings.ToLower(scan.Text())
			if strings.Contains(line,"psiphon is ready"){readyOnce.Do(func(){close(ready)})}
			phase,reason:=aetherLogSummary(line)
			if phase!="" && progress!=nil{progress(phase)}
			if reason!=""{diagnosticMu.Lock();diagnostic=reason;diagnosticMu.Unlock()}
		}
		_ = reader.Close()
	}()
	releaseProcess,e:=startNativeProcess(cmd)
	if e!=nil{
		_ = writer.Close();<-logDone
		return 0,fmt.Errorf("%w: aether_launch_failed: اجرای Aether ممکن نشد؛ نصب کامل، مجوز اجرا و قرنطینهٔ Windows Security را بررسی کنید. محافظ امنیتی را خاموش نکنید.",ErrUnsupported)
	}
	s.child=cmd;s.childDone=make(chan struct{})
	var waitErr error
	go func(){
		err:=cmd.Wait()
		// Closing the Windows job also reaps Psiphon if Aether crashes.
		releaseProcess()
		_ = writer.Close();<-logDone
		diagnosticMu.Lock();waitErr=err;diagnosticMu.Unlock()
		close(s.childDone)
	}()
	var chainReady <-chan struct{}
	if psiphon=="chain" || psiphon=="only"{chainReady=ready}
	readyCtx,cancel:=context.WithTimeout(ctx,AetherStartupTimeout);defer cancel()
	if e:=awaitSOCKS(readyCtx,net.JoinHostPort("127.0.0.1",strconv.Itoa(port)),s.childDone,chainReady);e!=nil{
		if ctx.Err()!=nil{return 0,ctx.Err()}
		diagnosticMu.Lock();reason,exitErr:=diagnostic,waitErr;diagnosticMu.Unlock()
		if reason!=""{
			if strings.HasPrefix(reason,"aether_cli_mismatch:"){return 0,fmt.Errorf("%w: %s",ErrUnsupported,reason)}
			return 0,errors.New(reason)
		}
		if exitErr!=nil{
			if status,ok:=exitErr.(*exec.ExitError);ok{
				return 0,fmt.Errorf("aether_exited: هستهٔ Aether پیش از آماده‌شدن متوقف شد (کد %d)؛ فایل Psiphon، شبکه و Windows Security را بررسی کنید.",status.ExitCode())
			}
		}
		return 0,errors.New("aether_not_ready: Aether یا زنجیرهٔ Psiphon در مهلت شش‌دقیقه‌ای آماده نشد؛ دسترسی شبکه را بررسی کنید. تلاش دوباره با فاصله انجام می‌شود.")
	}
	if progress!=nil{progress("Aether آماده است؛ در حال بررسی HTTPS از داخل تونل.")}
	return port,nil
}

var keyFilesMu sync.Mutex
func copyAetherKeys(from,to string,onlyMissing bool){
	keyFilesMu.Lock();defer keyFilesMu.Unlock()
	entries,e:=os.ReadDir(from);if e!=nil{return}
	for _,entry:=range entries{
		name:=entry.Name()
		if entry.IsDir() || !strings.HasPrefix(name,"aether") || !strings.HasSuffix(name,".toml"){continue}
		info,e:=entry.Info();if e!=nil || !info.Mode().IsRegular() || info.Size()>1<<20{continue}
		dest:=filepath.Join(to,name)
		if onlyMissing{if _,e:=os.Stat(dest);e==nil{continue}}
		b,e:=os.ReadFile(filepath.Join(from,name));if e!=nil{continue}
		// Destination is not read by a live native process: session copies are
		// made before launch; persistent copies are read only under this lock.
		_ = os.WriteFile(dest,b,0o600)
	}
}
