// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	stdtls "crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"strconv"
	"strings"
)

// Options configure local listeners and routing. Network is a network-quality
// hint (auto/wifi/mobile/metered), not an override of the server's transport.
// AetherSocksPort is internal plumbing for an already-running Aether sidecar.
type Options struct {
	SocksPort int
	HTTPPort int
	Routing string
	CustomRules []string
	Fragment string
	Network string
	BlockIPv6 bool
	BlockSTUN bool
	AetherSocksPort int
	// GeoAssets enables the optional Iran IP/category rules only when both
	// real Xray geo databases are staged in the runtime's asset directory.
	GeoAssets bool
	// Chain is an optional first hop: the main outbound dials through it
	// (dialerProxy). Used for WARP-over-config and Proton-over-WARP chains.
	Chain *Node
}

var ErrUnsupported = errors.New("backend unavailable")

// BuildConfig never starts a process. It returns credential-bearing JSON, which
// must not be logged. Unknown/retired transports fail closed rather than being
// quietly substituted with a different wire protocol.
func BuildConfig(n Node, opts Options)([]byte,error) {
	if opts.SocksPort==0{opts.SocksPort=10808}
	if err:=validateOptions(opts);err!=nil{return nil,err}
	if n.Kind=="serverless"{return buildServerless(n,opts)}
	if n.Kind=="warp"{return nil,errors.New("WARP needs its registered account; start it through the runtime")}
	var outbound map[string]any
	var err error
	if n.Kind=="aether" {
		if opts.AetherSocksPort<1 || opts.AetherSocksPort>65535{return nil,errors.New("Aether requires a running sidecar SOCKS port")}
		outbound=map[string]any{"tag":"proxy","protocol":"socks","settings":map[string]any{"servers":[]any{map[string]any{"address":"127.0.0.1","port":opts.AetherSocksPort}}}}
	} else {
		outbound,err=proxyOutbound(n,opts)
		if err!=nil{return nil,err}
	}
	outbounds:=[]any{
		outbound,
		map[string]any{"tag":"direct","protocol":"freedom","settings":map[string]any{"domainStrategy":ipStrategy(opts.BlockIPv6)}},
		map[string]any{"tag":"block","protocol":"blackhole","settings":map[string]any{}},
		// Android's TUN DNS 172.19.0.2 is virtual. Intercept its packets
		// through Xray's internal DNS client instead of forwarding them to a
		// nonexistent resolver. Non-address queries receive a local rejection,
		// never a fallback to the host's DNS or raw UDP.
		map[string]any{"tag":"dns-out","protocol":"dns","settings":map[string]any{"nonIPQuery":"reject"}},
	}
	fragTarget:=n
	if opts.Chain!=nil && n.Kind!="aether" {
		hop,err:=proxyOutbound(*opts.Chain,opts)
		if err!=nil{return nil,fmt.Errorf("chain hop: %w",err)}
		hop["tag"]="chain-hop"
		delete(hop,"mux")
		if _,ok:=outbound["streamSettings"];!ok{outbound["streamSettings"]=map[string]any{"sockopt":map[string]any{}}}
		outbound["streamSettings"].(map[string]any)["sockopt"].(map[string]any)["dialerProxy"]="chain-hop"
		delete(outbound,"mux")
		outbounds=append(outbounds,hop)
		// Fragmentation protects the first hop's TLS handshake, the one the censor sees.
		outbound,fragTarget=hop,*opts.Chain
	}
	if opts.Fragment!="" && opts.Fragment!="off" && opts.Fragment!="none" && n.Kind!="aether" {
		n:=fragTarget
		if n.Kind=="wireguard" || (n.Security!="tls" && n.Security!="reality") {
			return nil,errors.New("TLS fragmentation needs a TLS/REALITY Xray outbound; Aether uses its own link fragment option")
		}
		length,interval:="100-200","10-20"
		switch opts.Fragment {
		case "light":length,interval="100-200","1-5"
		case "balanced","auto":
		case "aggressive","strong":length,interval="10-30","10-30"
		default:return nil,errors.New("unknown fragment preset")
		}
		stream:=outbound["streamSettings"].(map[string]any)
		sock:=stream["sockopt"].(map[string]any)
		sock["dialerProxy"]="fragment"
		outbounds=append(outbounds,map[string]any{"tag":"fragment","protocol":"freedom","settings":map[string]any{"domainStrategy":ipStrategy(opts.BlockIPv6),"fragment":map[string]any{"packets":"tlshello","length":length,"interval":interval}}})
	}
	rules,err:=routingRules(opts);if err!=nil{return nil,err}
	// The numeric DoH endpoint avoids a bootstrap DNS query. Its HTTPS connection
	// follows the proxy-first outbound/routing path, never a "local" DNS server.
	dnsServers:=[]string{"https://1.1.1.1/dns-query"}
	if n.Kind=="wireguard" && n.Query["dns"]!=""{
		// PattNG's WireGuard remoteDNS accepts literal IPs only. Stock Xray
		// lacks that fork's outbound remoteDNS field, so configure its internal
		// DNS client instead; dns-via-proxy keeps these requests INSIDE WG.
		dnsServers=nil
		for _,server:=range csv(n.Query["dns"]){
			server=strings.TrimSuffix(strings.TrimPrefix(server,"["),"]")
			ip:=net.ParseIP(server)
			if ip==nil{return nil,errors.New("WireGuard remote DNS entries must be IP addresses")}
			if opts.BlockIPv6 && ip.To4()==nil{continue}
			dnsServers=append(dnsServers,server)
		}
		if len(dnsServers)==0{return nil,errors.New("WireGuard has no allowed remote DNS address")}
	}
	cfg:=map[string]any{
		"log":map[string]any{"loglevel":"warning"},
		"inbounds":socksInbounds(opts),"outbounds":outbounds,
		"dns":map[string]any{"servers":dnsServers,"queryStrategy":dnsStrategy(opts.BlockIPv6),"tag":"dns-via-proxy","disableFallback":true},
		"routing":map[string]any{"domainStrategy":"AsIs","rules":rules},
		"policy":lowMemoryPolicy(),
	}
	return json.MarshalIndent(cfg,"","  ")
}

func validateOptions(o Options)error{
	if o.SocksPort<1 || o.SocksPort>65535 || o.HTTPPort<0 || o.HTTPPort>65535{return errors.New("invalid local proxy port")}
	if o.SocksPort==o.HTTPPort{return errors.New("SOCKS and HTTP ports must differ")}
	switch o.Routing{case "","global","iran","custom":default:return errors.New("routing must be global, iran or custom")}
	switch o.Network{case "","auto","wifi","mobile","cellular","metered","ethernet":default:return errors.New("unknown network quality hint")}
	switch o.Fragment{case "","off","none","auto","light","balanced","strong","aggressive":default:return errors.New("unknown fragment preset")}
	return nil
}
func ipStrategy(v4 bool)string{if v4{return "UseIPv4"};return "UseIP"}
func dnsStrategy(v4 bool)string{if v4{return "UseIPv4"};return "UseIP"}

func proxyOutbound(n Node,o Options)(map[string]any,error){
	if n.Kind=="hysteria2"{return nil,fmt.Errorf("%w: Hysteria2 needs a separate compatible backend; stock Xray is not used as a hy2 outbound",ErrUnsupported)}
	if n.Host=="" || n.Port<1 || n.Port>65535{return nil,errors.New("proxy endpoint is missing")}
	out:=map[string]any{"tag":"proxy","protocol":n.Kind}
	settings:=map[string]any{}
	server:=map[string]any{"address":n.Host,"port":n.Port}
	switch n.Kind{
	case "vmess","vless":
		if n.UUID==""{return nil,errors.New("proxy ID is missing")}
		user:=map[string]any{"id":n.UUID,"level":0}
		if n.Kind=="vmess" {
			if n.AlterID!=0{return nil,fmt.Errorf("%w: legacy VMess alterId is not supported by current Xray",ErrUnsupported)}
			user["security"]=first(n.Method,"auto")
		}else{user["encryption"]=first(n.Method,"none");if n.Flow!=""{user["flow"]=n.Flow}}
		server["users"]=[]any{user};settings["vnext"]=[]any{server}
	case "trojan":
		server["password"]=n.Password;settings["servers"]=[]any{server}
	case "ss":
		out["protocol"]="shadowsocks"
		server["method"]=n.Method;server["password"]=n.Password;settings["servers"]=[]any{server}
	case "socks":
		if n.Username!=""{server["users"]=[]any{map[string]any{"user":n.Username,"pass":n.Password}}}
		settings["servers"]=[]any{server}
	case "wireguard":
		var err error
		settings,err=wireguardSettings(n,o);if err!=nil{return nil,err}
	default:return nil,fmt.Errorf("%w: proxy protocol",ErrUnsupported)
	}
	out["settings"]=settings
	if n.Kind=="wireguard"{return out,nil}
	stream,err:=streamSettings(n,o);if err!=nil{return nil,err};out["streamSettings"]=stream
	// Multiplex only protocols for which Xray supports it, never Vision flows.
	// Metered links keep fewer parallel TCP streams; mobile links prefer XUDP.
	if (n.Kind=="vmess" || n.Kind=="vless") && n.Flow=="" && n.Transport!="grpc" && n.Transport!="xhttp" && n.Transport!="splithttp" {
		concurrency:=8
		if o.Network=="mobile" || o.Network=="cellular" || o.Network=="metered"{concurrency=2}
		out["mux"]=map[string]any{"enabled":true,"concurrency":concurrency,"xudpConcurrency":8,"xudpProxyUDP443":"reject"}
	}
	return out,nil
}

func streamSettings(n Node,o Options)(map[string]any,error){
	network:=first(n.Transport,"tcp");q:=n.Query
	stream:=map[string]any{"network":network,"security":first(n.Security,"none")}
	sock:=map[string]any{"tcpKeepAliveIdle":30,"tcpKeepAliveInterval":15}
	if o.BlockIPv6{sock["domainStrategy"]="UseIPv4"}
	stream["sockopt"]=sock
	if tut:=q["tut"];tut!=""{
		v,e:=strconv.Atoi(tut);if e!=nil || v<1 || v>3600000{return nil,errors.New("invalid TCP user timeout")};sock["tcpUserTimeout"]=v
	}
	switch network{
	case "tcp","raw":
		header:=map[string]any{"type":"none"}
		if q["headerType"]=="http"{
			header=map[string]any{"type":"http","request":map[string]any{"version":"1.1","method":"GET","path":[]string{first(n.Path,"/")},"headers":map[string]any{"Host":csv(first(n.HostHeader,n.Host))}}}
		}
		stream["tcpSettings"]=map[string]any{"header":header}
	case "ws","websocket":
		stream["network"]="ws"
		path:=first(n.Path,"/"); ws:=map[string]any{"path":path,"host":n.HostHeader}
		// PattNG/Xray early-data parameter travels inside the WS path.
		u,e:=urlPath(path);if e!=nil{return nil,errors.New("invalid WebSocket path/early data")}
		if u.ed>0{ws["path"]=u.path;ws["maxEarlyData"]=u.ed;ws["earlyDataHeaderName"]="Sec-WebSocket-Protocol"}
		stream["wsSettings"]=ws
	case "httpupgrade":
		stream["httpupgradeSettings"]=map[string]any{"path":first(n.Path,"/"),"host":n.HostHeader}
	case "grpc":
		stream["grpcSettings"]=map[string]any{"serviceName":n.ServiceName,"authority":n.Authority,"multiMode":n.Mode=="multi","idle_timeout":60,"health_check_timeout":20}
	case "xhttp","splithttp":
		x:=map[string]any{"host":n.HostHeader,"path":first(n.Path,"/"),"mode":first(n.Mode,"auto")}
		if o.Fragment!="" && o.Fragment!="off" && o.Fragment!="none"{
			// XHTTP's supported padding obscures request sizes; never invent
			// TLS padding knobs on transports that do not implement them.
			x["xPaddingBytes"]="100-1000"
			if o.Fragment=="strong" || o.Fragment=="aggressive"{x["xPaddingBytes"]="500-2000"}
		}
		if extra:=q["extra"];extra!=""{
			var m map[string]any;if json.Unmarshal([]byte(extra),&m)!=nil || m==nil{return nil,errors.New("xhttp extra must be a JSON object")}
			if padding,ok:=x["xPaddingBytes"];ok{m["xPaddingBytes"]=padding}
			x["extra"]=m
		}
		stream["xhttpSettings"]=x
	case "h2","http","h3":
		return nil,fmt.Errorf("%w: legacy HTTP/2 transport was removed from stock Xray; obtain an XHTTP link from the server (not wire-compatible)",ErrUnsupported)
	case "kcp","mkcp":
		return nil,fmt.Errorf("%w: legacy KCP masks require migration to current Xray finalmask syntax",ErrUnsupported)
	default:return nil,fmt.Errorf("%w: transport",ErrUnsupported)
	}
	switch n.Security{
	case "","none":
	case "tls":
		if (n.CipherSuites!="" || len(n.CurvePreferences)>0) && n.Fingerprint!="unsafe"{
			return nil,errors.New("cipherSuites/curvePreferences require fp=unsafe, as in PattNG")
		}
		tls:=map[string]any{"serverName":first(n.SNI,firstHost(n.HostHeader),n.Authority,n.Host),"fingerprint":first(n.Fingerprint,"chrome"),"enableSessionResumption":q["esr"]=="1"}
		if n.AllowInsecure {
			// Pinned Xray removes allowInsecure at runtime after 2026-06-01.
			// Do not silently weaken validation or report it as implemented.
			return nil,fmt.Errorf("%w: insecure TLS is retired by the pinned Xray; use a valid certificate or pcs pin",ErrUnsupported)
		}
		if len(n.ALPN)>0{tls["alpn"]=n.ALPN}
		if n.CipherSuites!=""{
			ciphers,e:=cipherSuites(n.CipherSuites);if e!=nil{return nil,e};tls["cipherSuites"]=ciphers
		}
		if len(n.CurvePreferences)>0{
			curves,e:=curvePreferences(n.CurvePreferences);if e!=nil{return nil,e};tls["curvePreferences"]=curves
		}
		for k,dst:=range map[string]string{"ech":"echConfigList","echOutbound":"echForceQuery","vcn":"verifyPeerCertByName","pcs":"pinnedPeerCertSha256"}{if q[k]!=""{tls[dst]=q[k]}}
		stream["tlsSettings"]=tls
	case "reality":
		if n.PublicKey==""{return nil,errors.New("REALITY public key is missing")}
		if n.Fingerprint=="unsafe"{return nil,errors.New("REALITY cannot use fp=unsafe")}
		stream["realitySettings"]=map[string]any{"serverName":first(n.SNI,n.Host),"fingerprint":first(n.Fingerprint,"chrome"),"publicKey":n.PublicKey,"shortId":n.ShortID,"spiderX":n.SpiderX,"mldsa65Verify":q["pqv"]}
	default:return nil,errors.New("unsupported stream security")
	}
	// Unknown fork-specific masks must never be ignored on a security path.
	if q["fm"]!="" || q["finalMask"]!="" || q["finalmask"]!=""{
		var mask map[string]any
		raw:=first(q["fm"],q["finalMask"],q["finalmask"])
		if json.Unmarshal([]byte(raw),&mask)!=nil || mask==nil{return nil,errors.New("finalmask must be a current Xray JSON object")}
		stream["finalmask"]=mask
	}
	if q["dialMode"]!=""{return nil,fmt.Errorf("%w: fork-specific dialMode is not available in stock Xray",ErrUnsupported)}
	return stream,nil
}

func firstHost(s string)string{if v:=csv(s);len(v)>0{return v[0]};return ""}

func cipherSuites(s string)(string,error){
	known:=map[string]bool{}
	// Xray's crypto/tls adapter reads tls.CipherSuites, not
	// InsecureCipherSuites. TLS 1.3 ordering is not configurable in Go.
	for _,suite:=range stdtls.CipherSuites(){
		if suite.ID!=stdtls.TLS_AES_128_GCM_SHA256 && suite.ID!=stdtls.TLS_AES_256_GCM_SHA384 && suite.ID!=stdtls.TLS_CHACHA20_POLY1305_SHA256{known[suite.Name]=true}
	}
	var out []string
	for _,name:=range strings.FieldsFunc(s,func(r rune)bool{return r==':' || r==','}){
		name=strings.TrimSpace(name)
		if !known[name]{return "",fmt.Errorf("%w: cipher suite is not configurable by stock Xray's Go TLS adapter",ErrUnsupported)}
		out=append(out,name)
	}
	if len(out)==0{return "",errors.New("cipher suite list is empty")}
	return strings.Join(out,":"),nil
}
func curvePreferences(values []string)([]string,error){
	var out []string
	aliases:=map[string]string{"p256":"CurveP256","p-256":"CurveP256","curvep256":"CurveP256","p384":"CurveP384","p-384":"CurveP384","curvep384":"CurveP384","p521":"CurveP521","p-521":"CurveP521","curvep521":"CurveP521","x25519":"X25519","x25519mlkem768":"X25519MLKEM768","secp256r1mlkem768":"SecP256r1MLKEM768","secp384r1mlkem1024":"SecP384r1MLKEM1024"}
	for _,v:=range values{
		if canonical,ok:=aliases[strings.ToLower(v)];ok{out=append(out,canonical)}else{return nil,fmt.Errorf("%w: TLS curve is not supported by stock Xray",ErrUnsupported)}
	}
	return out,nil
}

func wireguardSettings(n Node,o Options)(map[string]any,error){
	q:=n.Query
	for _,key:=range []string{n.Password,n.PublicKey,q["presharedkey"]}{
		if key==""{continue}
		b,e:=decode64(key);if e!=nil || len(b)!=32{return nil,errors.New("WireGuard keys must be 32-byte base64")}
	}
	standardKey:=func(key string)string{
		if key==""{return ""}
		b,_:=decode64(key);return base64.StdEncoding.EncodeToString(b)
	}
	if n.Password=="" || n.PublicKey==""{return nil,errors.New("WireGuard requires private and public keys")}
	address:=csv(q["address"])
	if len(address)==0{address=[]string{"172.16.0.2/32"}}
	for _,a:=range address{if _,_,e:=net.ParseCIDR(a);e!=nil{return nil,errors.New("invalid WireGuard local address")}}
	if o.BlockIPv6{
		var v4 []string
		for _,a:=range address{ip,_,_:=net.ParseCIDR(a);if ip.To4()!=nil{v4=append(v4,a)}}
		if len(v4)==0{v4=[]string{"172.16.0.2/32"}}
		address=v4
	}
	mtu:=1420
	if q["mtu"]!=""{v,e:=strconv.Atoi(q["mtu"]);if e!=nil || v<576 || v>9000{return nil,errors.New("invalid WireGuard MTU")};mtu=v}
	reserved:=[]int{0,0,0}
	if r:=q["reserved"];r!=""{
		parts:=csv(r)
		if len(parts)==3 {
			for i,p:=range parts{v,e:=strconv.Atoi(p);if e!=nil || v<0 || v>255{return nil,errors.New("invalid WireGuard reserved bytes")};reserved[i]=v}
		}else{
			b,e:=decode64(r);if e!=nil || len(b)!=3{return nil,errors.New("invalid WireGuard reserved bytes")};for i,v:=range b{reserved[i]=int(v)}
		}
	}
	allowed:=[]string{"0.0.0.0/0","::/0"}
	if o.BlockIPv6{allowed=allowed[:1]}
	peer:=map[string]any{"publicKey":standardKey(n.PublicKey),"endpoint":net.JoinHostPort(n.Host,strconv.Itoa(n.Port)),"allowedIPs":allowed,"keepAlive":25}
	if q["presharedkey"]!=""{peer["preSharedKey"]=standardKey(q["presharedkey"])}
	if q["fm"]!="" || q["dialMode"]!=""{return nil,fmt.Errorf("%w: WireGuard fork masks/dialMode",ErrUnsupported)}
	strategy:="ForceIP";if o.BlockIPv6{strategy="ForceIPv4"}
	return map[string]any{"secretKey":standardKey(n.Password),"address":address,"peers":[]any{peer},"mtu":mtu,"reserved":reserved,"noKernelTun":true,"domainStrategy":strategy},nil
}
