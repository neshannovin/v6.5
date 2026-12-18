// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
)

// Literal argument tables ported from PattNG AetherOption.kt. Keeping all
// ClientHello details matters: "semi-python" is NOT a --fingerprint CLI flag.
//go:embed aether_fingerprints.json
var fingerprintJSON []byte

func normalizeAether(q map[string]string){
	q["protocol"]=choice(q["protocol"],"wg","wg","masque","gool","mim","wg-over-masque")
	q["transport"]=choice(q["transport"],"h3","h2","h3")
	if q["scan"]=="stealth"{q["scan"]="verified"}
	q["scan"]=choice(q["scan"],"balanced","turbo","balanced","thorough","verified","ironclad")
	q["ip"]=choice(q["ip"],"v4","v4","v6","both")
	q["noize"]=choice(q["noize"],"auto","auto","off","light","firewall","balanced","gfw","aggressive")
	q["psiphon"]=choice(q["psiphon"],"off","off","chain","reverse","only")
	q["psiphon_mode"]=choice(q["psiphon_mode"],"auto","auto","cdn","direct")
	q["psiphon_tactics"]=choice(q["psiphon_tactics"],"auto","auto","on","off")
	q["fingerprint"]=choice(q["fingerprint"],"chrome","chrome","chrome-120","firefox","semi-python","go")
}

func choice(v,def string,allowed ...string)string{
	for _,a:=range allowed{if v==a{return v}}
	return def
}

// AetherArguments reproduces PattNG's local SOCKS topology. For psiphon=chain,
// Psiphon listens at socksPort and the WARP core at socksPort+1. Reverse uses
// an ephemeral Psiphon bind. No shell is involved.
func AetherArguments(n Node,socksPort int)([]string,error){
	if n.Kind!="aether"{return nil,errors.New("expected an Aether node")}
	if socksPort<1 || socksPort>65534{return nil,errors.New("invalid Aether local port")}
	q:=map[string]string{};for k,v:=range n.Query{q[k]=v};normalizeAether(q)
	for _,v:=range q{
		if strings.HasPrefix(strings.TrimSpace(v),"-") || strings.ContainsAny(v,"\x00\r\n"){
			return nil,errors.New("invalid Aether option value")
		}
	}
	if q["tor"]!="" && q["tor"]!="off"{return nil,fmt.Errorf("%w: Tor chains are not integrated",ErrUnsupported)}
	protocol:=q["protocol"];psiphon:=q["psiphon"]
	overMasque:=protocol=="masque" || protocol=="mim" || protocol=="wg-over-masque"
	if psiphon=="reverse" && !overMasque{return nil,errors.New("reverse Psiphon requires a MASQUE protocol")}
	own:=socksPort
	if psiphon=="chain"{own++}
	args:=[]string{"--bind",net.JoinHostPort("127.0.0.1",strconv.Itoa(own))}
	add:=func(flag,value string){if value!=""{args=append(args,flag,value)}}
	if psiphon!="only"{
		coreProtocol:=protocol;if protocol=="wg-over-masque"{coreProtocol="gool"}
		add("--protocol",coreProtocol)
		if protocol=="gool"{args=append(args,"--gool-classic")}
		add("--scan",q["scan"]);add("--ip",q["ip"])
		h2:=overMasque && (q["transport"]=="h2" || psiphon=="reverse")
		if q["noize"]!="auto" && !h2{add("--noize",q["noize"])}
		add("--dns",q["dns"]);add("--exit-loc",q["exit_loc"])
		if overMasque{
			add("--masque-sni",first(q["sni"],"www.chess.com"))
			if h2{
				args=append(args,"--h2")
				if q["fragment"]=="1"{
					args=append(args,"--fragment")
					for _,key:=range []string{"fragment_size","fragment_delay"}{
						if q[key]!=""{
							if !validRange(q[key],key=="fragment_size"){return nil,errors.New("invalid Aether fragment range")}
							add("--"+strings.ReplaceAll(key,"_","-"),q[key])
						}
					}
				}
			}
			if q["ech"]=="1"{
				add("--ech","auto");add("--ech-dns",first(q["ech_dns"],"udp://1.1.1.1"));add("--ech-domain",first(q["ech_domain"],"cloudflare-ech.com"))
			}
			var presets map[string][]string
			if json.Unmarshal(fingerprintJSON,&presets)!=nil || len(presets[q["fingerprint"]])==0{return nil,errors.New("Aether fingerprint table is unavailable")}
			args=append(args,presets[q["fingerprint"]]...)
			if !h2 && q["opener"]!="" && q["opener"]!="auto"{
				if choice(q["opener"],"invalid","stun","quic-v2","off")=="invalid"{return nil,errors.New("invalid Aether opener")}
				add("--opener",q["opener"])
			}
			if !h2 && q["handshake_via"]!=""{
				region:=strings.ToUpper(q["handshake_via"])
				if len(region)!=2 || region[0]<'A' || region[0]>'Z' || region[1]<'A' || region[1]>'Z'{return nil,errors.New("Aether handshake_via must be a two-letter region")}
				add("--handshake-via",region)
			}
		}
		outer,inner:=q["outer"],q["inner"]
		for _,ep:=range []string{outer,inner}{if ep!=""{if !validEndpoint(ep){return nil,errors.New("invalid Aether hop endpoint")}}}
		switch protocol{
		case "wg-over-masque":
			add("--peer",outer);add("--gool-peer",inner);add("--nat64",q["nat64"])
		case "gool","mim":
			if outer!="" && inner!=""{
				a,_,_:=net.SplitHostPort(outer);b,_,_:=net.SplitHostPort(inner)
				if a==b{return nil,errors.New("Aether hops must use different addresses")}
			}
			hop:="--wiw";if protocol=="mim"{hop="--mim"}
			add(hop+"-outer",outer);add(hop+"-inner",inner)
			if outer=="" && inner==""{args=append(args,hop+"-scan")}
		default:
			if n.Host!=""{add("--peer",net.JoinHostPort(n.Host,strconv.Itoa(n.Port)))}
		}
		args=append(args,"--quick-reconnect")
	}
	switch psiphon{
	case "chain":args=append(args,"--psiphon");add("--psiphon-bind",net.JoinHostPort("127.0.0.1",strconv.Itoa(socksPort)))
	case "reverse":args=append(args,"--psiphon-reverse");add("--psiphon-bind","127.0.0.1:0")
	case "only":args=append(args,"--psiphon-only")
	}
	if psiphon!="off" || (!overMasqueHTTP2(q) && q["handshake_via"]!=""){
		add("--psiphon-mode",q["psiphon_mode"])
		if q["psiphon_mode"]!="direct"{
			add("--psiphon-cdn-ips",q["cdn_ips"]);if q["cdn_ips"]!=""{add("--psiphon-cdn-sni",q["cdn_sni"])}
			add("--psiphon-cdn-sets",q["cdn_sets"])
		}
		if psiphon!="off"{add("--psiphon-region",q["region"])}
		switch q["psiphon_tactics"]{case "on":add("--psiphon-tactics","1");case "off":add("--psiphon-tactics","0")}
		// Only a real staged list is appended by startAether. No synthetic list.
	}
	add("--log-level","info")
	return args,nil
}

func overMasqueHTTP2(q map[string]string)bool{return q["transport"]=="h2" || q["psiphon"]=="reverse"}
func validRange(s string,positive bool)bool{
	a,b,ok:=strings.Cut(s,"-");if !ok{b=a}
	x,e:=strconv.Atoi(a);y,f:=strconv.Atoi(b)
	return e==nil && f==nil && x>=0 && (!positive || x>0) && y>=x && y<=65535
}
func validEndpoint(s string)bool{
	host,p,e:=net.SplitHostPort(s);if e!=nil || host==""{return false}
	port,e:=strconv.Atoi(p);return e==nil && port>0 && port<=65535
}

// Capabilities report backend/binary availability, not a successful tunnel.
// Android Init must set SOHRABI_NATIVE_DIR to nativeLibraryDir before this call.
func Capabilities(dataDir string)map[string]bool{
	a:=findBinary("aether",dataDir)!=""
	p:=findBinary("psiphon",dataDir)!=""
	return map[string]bool{"xray":true,"vmess":true,"vless":true,"trojan":true,"ss":true,"socks":true,"wireguard":true,"hysteria2":false,"aether":a,"psiphon":a && p,"h2":false,"xhttp":true,"reality":true,"iranGeoIP":geoAssetsAvailable(dataDir),"serverless":true,"warp":true,"chain":true,"cleanIp":true,"clash":true,"singbox":true}
}

func geoAssetsAvailable(dir string)bool{
	if dir==""{return false}
	for _,name:=range []string{"geoip.dat","geosite.dat"}{
		info,err:=os.Stat(filepath.Join(dir,name));if err!=nil || !info.Mode().IsRegular() || info.Size()==0{return false}
	}
	return true
}

func findBinary(kind,dataDir string)string{
	var names []string
	switch kind{
	case "aether":
		names=[]string{"aether","aether.exe"}
		if runtime.GOOS=="android"{names=[]string{"libaether.so"}}else if runtime.GOOS=="windows"{names=[]string{"aether.exe"}}
	case "psiphon":
		names=[]string{"psiphon-tunnel-core","psiphon-tunnel-core.exe","psiphon.exe"}
		if runtime.GOOS=="android"{names=[]string{"libpsiphon-tunnel-core.so"}}else if runtime.GOOS=="windows"{names=[]string{"psiphon-tunnel-core.exe","psiphon.exe"}}
	}
	dirs:=[]string{os.Getenv("SOHRABI_NATIVE_DIR")}
	if exe,e:=os.Executable();e==nil{dirs=append(dirs,filepath.Dir(exe),filepath.Join(filepath.Dir(exe),"pt"))}
	if dataDir!=""{dirs=append(dirs,dataDir,filepath.Join(dataDir,"native"))}
	for _,dir:=range dirs{
		if dir==""{continue}
		for _,name:=range names{
			p:=filepath.Join(dir,name);st,e:=os.Stat(p)
			if e==nil && st.Mode().IsRegular() && (runtime.GOOS=="windows" || st.Mode().Perm()&0o111!=0){
				if abs,e:=filepath.Abs(p);e==nil{return abs}
			}
		}
	}
	return ""
}
