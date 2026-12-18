// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink_test

import (
	"bytes"
	"compress/zlib"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"sohrabi-core/sohrabi/profile"
	"sohrabi-core/sohrabi/sharelink"
)

func TestParseProtocols(t *testing.T){
	tests:=[]struct{raw,kind,host string;port int}{
		{"vless://id@example.org:443?type=ws&path=%2Fa%3Fed%3D2048&security=tls#Hello%20World","vless","example.org",443},
		{"trojan://p%40ss@[2001:db8::1]:8443?security=tls#IPv6","trojan","2001:db8::1",8443},
		{"socks5://dTpw@example.org:1080#SOCKS","socks","example.org",1080},
		{"hy2://secret@example.org?sni=example.org&obfs=salamander&obfs-password=x","hysteria2","example.org",443},
		{"ss://YWVzLTI1Ni1nY206cEBzcw@example.org:8388#SS","ss","example.org",8388},
		{sharelink.DefaultLink,"aether","",0},
	}
	for _,tt:=range tests{
		t.Run(tt.kind,func(t *testing.T){
			n,e:=sharelink.Parse(tt.raw);if e!=nil{t.Fatal(e)}
			if n.Kind!=tt.kind || n.Host!=tt.host || n.Port!=tt.port{t.Fatalf("unexpected non-secret node fields: %s %s %d",n.Kind,n.Host,n.Port)}
			if n.Name=="" || n.Link()==""{t.Fatal("missing display name or lossless link")}
		})
	}
}

func TestVMessJSONAndQueryDelimiters(t *testing.T){
	data:=`{"v":"2","ps":"Iran + space","add":"example.org","port":443,"id":"id","net":"grpc","type":"multi","host":"authority.example","path":"service","tls":"tls","fp":"unsafe","cs":"TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256","cp":"X25519,P256","esr":"1"}`
	link:="vmess://"+base64.RawURLEncoding.EncodeToString([]byte(data))
	n,e:=sharelink.Parse(link);if e!=nil{t.Fatal(e)}
	if n.Name!="Iran + space" || n.ServiceName!="service" || n.Mode!="multi" || n.Method!="auto"{t.Fatal("VMess field conversion lost")}
	n,e=sharelink.Parse("vless://id@example.org:443?security=tls&type=ws&fp=unsafe&cs=TLS_X&path=%2Fws%3Fed%3D2048%26token%3Da%3Db+c&alpn=h2,http%2F1.1")
	if e!=nil{t.Fatal(e)}
	if n.Path!="/ws?ed=2048&token=a=b+c"{t.Fatal("query split or plus decoding corrupted path")}
	if len(n.ALPN)!=1 || n.ALPN[0]!="http/1.1"{t.Fatal("PattNG imported ALPN repair missing")}
}

func TestSubscriptionBase64AndErrors(t *testing.T){
	link:="trojan://secret@example.org:443#One"
	raw:="# comment\r\n"+link+"\r\n"+link+"\n"
	nodes,e:=sharelink.DecodeSubscription(base64.StdEncoding.EncodeToString([]byte(raw)))
	if e!=nil || len(nodes)!=1{t.Fatalf("decode/dedup count %d error %v",len(nodes),e)}
	// One malformed entry must not discard a public subscription.
	nodes,st,e:=sharelink.DecodeSubscriptionStats(link+"\nvless://VERY_SECRET@example.org:0\nssr://abc")
	if e!=nil || len(nodes)!=1 || st.Unsupported!=2{t.Fatalf("tolerant decode: %d nodes %+v %v",len(nodes),st,e)}
	_,e=sharelink.DecodeSubscription("vless://VERY_SECRET@example.org:0")
	if e==nil || strings.Contains(e.Error(),"VERY_SECRET"){t.Fatal("errors must not disclose credentials")}
}

func TestSubscriptionFormats(t *testing.T){
	// Panel banner entries (0.0.0.0:1) are dropped, real ones kept.
	nodes,st,e:=sharelink.DecodeSubscriptionStats("vless://id@0.0.0.0:1?type=ws#info\nvless://id@104.24.3.207:443?security=tls&type=ws&host=a.workers.dev&sni=a.workers.dev&path=%2Fp#US")
	if e!=nil || len(nodes)!=1 || st.Placeholders!=1{t.Fatalf("placeholder filter: %+v %v",st,e)}
	if !sharelink.CDNFronted(nodes[0]){t.Fatal("worker config must be CDN-fronted")}
	l,ok:=sharelink.WithDialAddress(nodes[0],"188.114.99.0")
	n,e:=sharelink.Parse(l)
	if !ok || e!=nil || n.Host!="188.114.99.0" || n.SNI!="a.workers.dev"{t.Fatalf("clean-IP rewrite: %v %+v",e,n)}
	clash:="proxies:\n  - {name: c1, type: trojan, server: example.org, port: 443, password: p@ss, sni: example.org}\n  - name: c2\n    type: vless\n    server: example.net\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111111\n    tls: true\n    network: ws\n    ws-opts: {path: /ws, headers: {Host: example.net}}\n"
	nodes,_,e=sharelink.DecodeSubscriptionStats(clash)
	if e!=nil || len(nodes)!=2 || nodes[0].Password!="p@ss" || nodes[1].Transport!="ws" || nodes[1].Path!="/ws"{t.Fatalf("clash: %v %+v",e,nodes)}
	sb:=`{"outbounds":[{"type":"vless","tag":"s1","server":"example.com","server_port":443,"uuid":"11111111-1111-1111-1111-111111111111","tls":{"enabled":true,"server_name":"example.com","reality":{"enabled":true,"public_key":"pk","short_id":"ab"}}},{"type":"direct","tag":"direct"}]}`
	nodes,_,e=sharelink.DecodeSubscriptionStats(sb)
	if e!=nil || len(nodes)!=1 || nodes[0].Security!="reality" || nodes[0].PublicKey!="pk"{t.Fatalf("sing-box: %v %+v",e,nodes)}
	key:="++++++++++++++++++++++++++++++++++++++++++8="
	wg:="[Interface]\n# Proton VPN NL#1\nPrivateKey = "+key+"\nAddress = 10.2.0.2/32\nDNS = 10.2.0.1\n[Peer]\nPublicKey = "+key+"\nEndpoint = 185.1.2.3:51820\nAllowedIPs = 0.0.0.0/0\n"
	nodes,_,e=sharelink.DecodeSubscriptionStats(wg)
	if e!=nil || len(nodes)!=1 || nodes[0].Kind!="wireguard" || nodes[0].Password!=key{t.Fatalf("wg conf: %v %+v",e,nodes)}
}

func TestServerlessAndWarpLinks(t *testing.T){
	n,e:=sharelink.Parse("serverless://?mode=fragB#S")
	if e!=nil || n.Kind!="serverless"{t.Fatal(e)}
	b,e:=sharelink.BuildConfig(n,sharelink.Options{SocksPort:10808,BlockIPv6:true,BlockSTUN:true})
	if e!=nil || !strings.Contains(string(b),`"maxSplit"`) || !strings.Contains(string(b),`"noises"`){t.Fatalf("serverless config: %v",e)}
	w,e:=sharelink.Parse("warp://162.159.192.1:2408?mtu=1280#W")
	if e!=nil || w.Kind!="warp" || w.Port!=2408{t.Fatalf("warp: %v %+v",e,w)}
	if _,e=sharelink.Parse("warp://162.159.192.1:2408?chain=serverless%3A%2F%2F"); e==nil{t.Fatal("serverless must not be a chain hop")}
}

func TestShadowsocksLegacyAndPasswordColon(t *testing.T){
	payload:="aes-256-gcm:one:two@[2001:db8::1]:8388"
	n,e:=sharelink.Parse("ss://"+base64.RawStdEncoding.EncodeToString([]byte(payload))+"#Name")
	if e!=nil{t.Fatal(e)}
	if n.Password!="one:two" || n.Host!="2001:db8::1"{t.Fatal("SS legacy credential/address parsing")}
}

func TestWireGuardPlusReservedAndIPv6Block(t *testing.T){
	key:="++++++++++++++++++++++++++++++++++++++++++8="
	link:="wireguard://"+key+"@example.org:51820?publickey="+key+"&address=172.16.0.2%2F32&reserved=1,2,3&mtu=1280"
	n,e:=sharelink.Parse(link);if e!=nil{t.Fatal(e)}
	if n.Password!=key || n.PublicKey!=key{t.Fatal("WireGuard plus signs corrupted")}
	b,e:=sharelink.BuildConfig(n,sharelink.Options{SocksPort:10808,BlockIPv6:true});if e!=nil{t.Fatal(e)}
	if !strings.Contains(string(b),`"noKernelTun": true`) || !strings.Contains(string(b),`"::/0"`){t.Fatal("WireGuard userspace or IPv6 block missing")}
	var cfg map[string]any;if e=json.Unmarshal(b,&cfg);e!=nil{t.Fatal(e)}
	settings:=cfg["outbounds"].([]any)[0].(map[string]any)["settings"].(map[string]any)
	r:=settings["reserved"].([]any);if len(r)!=3 || r[2].(float64)!=3{t.Fatal("reserved bytes must be array, not Go []byte base64")}
}

func TestConfigSafetyAndTuning(t *testing.T){
	n,e:=sharelink.Parse("vless://id@example.org:443?security=tls&type=tcp")
	if e!=nil{t.Fatal(e)}
	b,e:=sharelink.BuildConfig(n,sharelink.Options{SocksPort:10808,HTTPPort:10809,Routing:"custom",CustomRules:[]string{"direct:domain:example.ir"},BlockIPv6:true,BlockSTUN:true,Fragment:"strong",Network:"cellular"})
	if e!=nil{t.Fatal(e)}
	var cfg map[string]any;if e=json.Unmarshal(b,&cfg);e!=nil{t.Fatal(e)}
	for _,in:=range cfg["inbounds"].([]any){if in.(map[string]any)["listen"]!="127.0.0.1"{t.Fatal("public listener")}}
	rules:=cfg["routing"].(map[string]any)["rules"].([]any)
	firstBlock:=-1;custom:=-1
	for i,r:=range rules{
		rule:=r.(map[string]any)
		if rule["outboundTag"]=="block" && firstBlock<0{firstBlock=i}
		if rule["outboundTag"]=="direct"{custom=i}
	}
	if firstBlock<0 || custom<firstBlock{t.Fatal("safety guards must precede custom bypasses")}
	proxy:=cfg["outbounds"].([]any)[0].(map[string]any)
	if proxy["mux"].(map[string]any)["concurrency"].(float64)!=2{t.Fatal("cellular mux tuning missing")}
	if !strings.Contains(string(b),`"dialerProxy": "fragment"`) || !strings.Contains(string(b),`"https://1.1.1.1/dns-query"`){t.Fatal("fragment or tunneled DoH missing")}
	if !strings.Contains(string(b),`"outboundTag": "dns-out"`) || !strings.Contains(string(b),`"nonIPQuery": "reject"`){t.Fatal("virtual Android DNS interception missing")}
}

func TestUnsupportedNeverSilentlySubstitutes(t *testing.T){
	for _,link:=range []string{
		"hy2://secret@example.org:443",
		"vless://id@example.org:443?type=h2&security=tls",
		"trojan://secret@example.org:443?security=tls&insecure=1",
	}{
		n,e:=sharelink.Parse(link);if e!=nil{t.Fatal(e)}
		if _,e=sharelink.BuildConfig(n,sharelink.Options{});!errors.Is(e,sharelink.ErrUnsupported){t.Fatalf("expected explicit unsupported, got %v",e)}
	}
	n,_:=sharelink.Parse("vless://id@example.org:443?security=tls&cs=TLS_X&fp=chrome")
	if _,e:=sharelink.BuildConfig(n,sharelink.Options{});e==nil{t.Fatal("custom cipher suites with uTLS must fail")}
}

func TestAetherActualFlags(t *testing.T){
	n,e:=sharelink.Parse(sharelink.DefaultLink);if e!=nil{t.Fatal(e)}
	args,e:=sharelink.AetherArguments(n,12000);if e!=nil{t.Fatal(e)}
	s:=strings.Join(args," ")
	for _,needle:=range []string{"--bind 127.0.0.1:12001","--protocol masque","--scan balanced","--ip v4","--h2","--psiphon-bind 127.0.0.1:12000","--psiphon-mode auto","--tls13-ciphers TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256","--disable-grease","--disable-ocsp-stapling","--disable-extension-permutation"}{
		if !strings.Contains(s,needle){t.Fatalf("missing upstream argument %s",needle)}
	}
	if strings.Contains(s,"--fingerprint") || strings.Contains(s,"--psiphon-server-entries"){t.Fatal("invented CLI flag or unwanted bundled servers")}
	n,_=sharelink.Parse("aether://?protocol=wg-over-masque&scan=stealth&outer=1.2.3.4:443&inner=5.6.7.8:2408")
	args,e=sharelink.AetherArguments(n,12000);if e!=nil{t.Fatal(e)}
	s=strings.Join(args," ")
	if !strings.Contains(s,"--protocol gool") || !strings.Contains(s,"--scan verified") || !strings.Contains(s,"--gool-peer 5.6.7.8:2408"){t.Fatal("Aether aliases/hops missing")}
	n,_=sharelink.Parse("aether://?protocol=masque&dns=--upstream")
	if _,e=sharelink.AetherArguments(n,12000);e==nil{t.Fatal("flag-shaped option injection accepted")}
}

func TestProfileProxyValidationAndDefaults(t *testing.T){
	p,e:=profile.Parse([]byte(`{"id":"p/1","shareLink":"trojan://secret@example.org:443#Profile","blockIPv6":true,"blockSTUN":true,"killSwitch":true}`))
	if e!=nil{t.Fatal(e)}
	if !p.IsProxy() || p.Kind!="trojan" || p.SocksPort!=10808 || p.ListenIP!="127.0.0.1" || p.Routing!="global" || p.ID!="p1"{t.Fatal("proxy defaults or DNS-optional validation missing")}
	if _,e=p.WriteEngineFiles(t.TempDir(),"auto");e==nil{t.Fatal("proxy profile must not accidentally start DNS engine")}
	p.Kind="vless";if p.Validate()==nil{t.Fatal("mismatched profile kind accepted")}
	legacy:=profile.Profile{Domains:[]string{"dns.example"},Resolvers:"1.1.1.1"}
	if e:=legacy.Validate();e!=nil || legacy.IsProxy() || legacy.Kind!="dns"{t.Fatal("legacy DNS profile regression")}
}

func TestCanceledRuntimeDoesNotStart(t *testing.T){
	ctx,cancel:=context.WithCancel(context.Background());cancel()
	if _,e:=sharelink.Start(ctx,"invalid",sharelink.RuntimeOptions{});!errors.Is(e,context.Canceled){t.Fatal("canceled context must abort before parsing or process creation")}
}

func TestPsiphonListRejectsUnsignedData(t *testing.T){
	var b bytes.Buffer
	z:=zlib.NewWriter(&b)
	_,_ = z.Write([]byte(`{"data":"untrusted","signingPublicKeyDigest":"AAAA","signature":"AAAA"}`))
	_ = z.Close()
	if _,e:=sharelink.UnpackPsiphonList(b.Bytes());e==nil{t.Fatal("untrusted Psiphon server list accepted")}
	if _,e:=sharelink.UnpackPsiphonList([]byte("not compressed"));e==nil{t.Fatal("invalid compression accepted")}
}
