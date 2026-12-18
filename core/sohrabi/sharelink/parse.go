// SPDX-License-Identifier: GPL-3.0-or-later
// Package sharelink imports proxy links and owns their native runtime.
// Link semantics are adapted from PattNG/v2rayNG's Kotlin formatters.
package sharelink

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"net"
	"net/url"
	"strconv"
	"strings"

	"golang.org/x/net/idna"
)

const DefaultLink = "aether://?protocol=masque&scan=balanced&ip=v4&transport=h2&fingerprint=semi-python&psiphon=chain&psiphon_mode=auto&psiphon_bundled=0#Aether"

// Node deliberately retains Raw, including unknown query fields. It contains
// credentials: never include a Node or Link() in logs or error messages.
type Node struct {
	Kind string `json:"kind"`
	Name string `json:"name"`
	Raw string `json:"raw"`
	Host string `json:"host"`
	Port int `json:"port"`
	UUID string `json:"uuid,omitempty"`
	Username string `json:"username,omitempty"`
	Password string `json:"password,omitempty"`
	Method string `json:"method,omitempty"`
	AlterID int `json:"alterId,omitempty"`
	Transport string `json:"transport,omitempty"`
	Security string `json:"security,omitempty"`
	SNI string `json:"sni,omitempty"`
	Fingerprint string `json:"fingerprint,omitempty"`
	CipherSuites string `json:"cipherSuites,omitempty"`
	CurvePreferences []string `json:"curvePreferences,omitempty"`
	ALPN []string `json:"alpn,omitempty"`
	AllowInsecure bool `json:"allowInsecure,omitempty"`
	Flow string `json:"flow,omitempty"`
	PublicKey string `json:"publicKey,omitempty"`
	ShortID string `json:"shortId,omitempty"`
	SpiderX string `json:"spiderX,omitempty"`
	Path string `json:"path,omitempty"`
	HostHeader string `json:"hostHeader,omitempty"`
	ServiceName string `json:"serviceName,omitempty"`
	Authority string `json:"authority,omitempty"`
	Mode string `json:"mode,omitempty"`
	Query map[string]string `json:"query,omitempty"`
}

func (n Node) Link() string { return n.Raw }

// Parse validates syntax, not backend availability. Thus hy2 and retired h2
// transports can be imported/exported without pretending they can be connected.
func Parse(raw string) (Node, error) {
	raw = strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
	if len(raw) > 1<<20 { return Node{}, errors.New("share link exceeds 1 MiB") }
	scheme, body, ok := strings.Cut(raw, "://")
	if !ok { return Node{}, errors.New("expected a proxy share link") }
	kind := strings.ToLower(scheme)
	switch kind {
	case "hy2": kind = "hysteria2"
	case "socks5": kind = "socks"
	case "wg": kind = "wireguard"
	case "cloudflare-warp": kind = "warp"
	}
	n := Node{Kind:kind, Raw:kind+"://"+body, Transport:"tcp", Query:map[string]string{}}
	if kind == "vmess" && !strings.Contains(strings.SplitN(body,"?",2)[0], "@") {
		return parseVMess(n, body)
	}
	if kind == "ss" { return parseSS(n, body) }
	switch kind {
	case "vless", "vmess", "trojan", "socks", "hysteria2", "wireguard", "aether", "serverless", "warp":
	default: return Node{}, errors.New("unsupported share-link scheme")
	}
	parseRaw:=n.Raw
	// WireGuard/SOCKS links in the wild put unescaped standard-base64
	// credentials (including '/') in userinfo. Protect it before URI parsing.
	if kind=="wireguard" || kind=="socks"{
		end:=len(body)
		if i:=strings.IndexAny(body,"?#");i>=0{end=i}
		if at:=strings.LastIndexByte(body[:end],'@');at>=0{
			auth,e:=url.PathUnescape(body[:at]);if e!=nil{return Node{},errors.New("invalid credential escape")}
			user,pass,hasPass:=strings.Cut(auth,":")
			encoded:=url.User(user).String()
			if hasPass{encoded=url.UserPassword(user,pass).String()}
			parseRaw=kind+"://"+encoded+body[at:]
		}
	}
	u, err := url.Parse(parseRaw)
	if err != nil { return Node{}, errors.New("malformed share-link URI") }
	n.Name = u.Fragment
	n.Query, err = queryValues(u.RawQuery)
	if err != nil { return Node{}, err }
	if kind == "serverless" {
		if n.Name == "" { n.Name = "Serverless" }
		normalizeServerless(n.Query)
		return n, nil
	}
	if kind == "warp" {
		if n.Name == "" { n.Name = "WARP" }
		if u.Host != "" {
			if err := endpoint(&n, u, 2408); err != nil { return Node{}, err }
		}
		if err := normalizeWarp(n.Query); err != nil { return Node{}, err }
		return n, nil
	}
	if kind == "aether" {
		if n.Name == "" { n.Name = "Aether" }
		if u.Host != "" {
			if err := endpoint(&n, u, 0); err != nil { return Node{}, err }
		}
		normalizeAether(n.Query)
		return n, nil
	}
	def := 0
	if kind == "hysteria2" || kind == "trojan" { def = 443 }
	if err := endpoint(&n,u,def); err != nil { return Node{},err }
	user := ""
	if u.User != nil {
		user = u.User.Username()
		if pass, ok := u.User.Password(); ok { user += ":"+pass }
	}
	switch kind {
	case "vless","vmess":
		n.UUID = user
		if user == "" { return Node{},errors.New("missing proxy user ID") }
		n.Method = first(n.Query["encryption"],"none")
		if kind == "vmess" { n.Method = first(n.Query["scy"],"auto") }
	case "trojan","hysteria2":
		n.Password = user
		n.Security = "tls"
		if user == "" { return Node{},errors.New("missing proxy password") }
	case "socks":
		if user != "" {
			if !strings.Contains(user,":") {
				b, e := decode64(user); if e != nil { return Node{},errors.New("invalid SOCKS credentials") }; user = string(b)
			}
			var ok bool
			n.Username,n.Password,ok = strings.Cut(user,":")
			if !ok { return Node{},errors.New("SOCKS credentials need username:password") }
		}
	case "wireguard":
		n.Password = user // WireGuard private key; preserved byte-for-byte.
		n.PublicKey = n.Query["publickey"]
		if user == "" || n.PublicKey == "" { return Node{},errors.New("WireGuard requires private and public keys") }
	}
	applyQuery(&n)
	if n.Name == "" { n.Name = n.Host }
	return n,nil
}

func endpoint(n *Node, u *url.URL, def int) error {
	host := u.Hostname()
	if host == "" { return errors.New("missing server host") }
	if strings.ContainsAny(host, " \t\r\n/@") { return errors.New("invalid server host") }
	if net.ParseIP(host) == nil {
		ascii, err := idna.Lookup.ToASCII(host)
		if err != nil { return errors.New("invalid server hostname") }; host = ascii
	}
	n.Host = host
	n.Port = def
	if p:=u.Port();p!="" {
		v,e:=strconv.Atoi(p); if e!=nil { return errors.New("invalid server port") }; n.Port=v
	}
	if n.Port<1 || n.Port>65535 { return errors.New("server port must be 1..65535") }
	return nil
}

// PattNG uses decodeURIComponent, NOT form decoding. In particular '+' in
// WireGuard keys, passwords and paths must not become a space.
func queryValues(s string) (map[string]string,error) {
	out:=map[string]string{}
	for _,pair:=range strings.Split(s,"&") {
		k,v,ok:=strings.Cut(pair,"="); if !ok { continue }
		k,e:=url.PathUnescape(k); if e!=nil{return nil,errors.New("invalid query escape")}
		v,e=url.PathUnescape(v); if e!=nil{return nil,errors.New("invalid query escape")}
		out[k]=v
	}
	return out,nil
}

func applyQuery(n *Node) {
	q:=n.Query
	n.Transport=strings.ToLower(first(q["type"],n.Transport,"tcp"))
	n.Security=strings.ToLower(first(q["security"],n.Security,"none"))
	n.Path=q["path"]; n.HostHeader=q["host"]; n.ServiceName=q["serviceName"]
	n.Authority=q["authority"]; n.Mode=q["mode"]; n.SNI=q["sni"]
	n.Fingerprint=strings.ToLower(q["fp"])
	n.CipherSuites=first(q["cs"],q["cipherSuites"])
	n.CurvePreferences=csv(first(q["cp"],q["curvePreferences"]))
	n.ALPN=csv(q["alpn"]); n.Flow=q["flow"]
	n.PublicKey=first(q["pbk"],n.PublicKey); n.ShortID=q["sid"]; n.SpiderX=q["spx"]
	n.AllowInsecure=q["insecure"]=="1" || q["allowInsecure"]=="1" || q["allow_insecure"]=="1"
	// PattNG TlsSettingsCheck.fixImportedAlpn: WS/Upgrade speak HTTP/1.1,
	// even when an imported link advertises h2.
	if n.Security=="tls" && (n.Transport=="ws" || n.Transport=="websocket" || n.Transport=="httpupgrade") && len(n.ALPN)>0 {
		n.ALPN=[]string{"http/1.1"}
	}
}

func parseVMess(n Node, body string) (Node,error) {
	payload,_,_:=strings.Cut(body,"#")
	b,err:=decode64(payload);if err!=nil{return Node{},errors.New("invalid VMess base64")}
	var doc map[string]json.RawMessage
	if json.Unmarshal(b,&doc)!=nil { return Node{},errors.New("invalid VMess JSON") }
	get:=func(k string)string{
		var s string
		if json.Unmarshal(doc[k],&s)==nil{return s}
		var num json.Number
		if json.Unmarshal(doc[k],&num)==nil{return num.String()}
		return ""
	}
	n.Host=get("add");n.UUID=get("id");n.Name=get("ps")
	n.Port,_=strconv.Atoi(get("port")); n.AlterID,_=strconv.Atoi(get("aid"))
	u:=&url.URL{Host:net.JoinHostPort(n.Host,strconv.Itoa(n.Port))}
	if err:=endpoint(&n,u,0);err!=nil{return Node{},err}
	if n.UUID==""{return Node{},errors.New("VMess user ID is missing")}
	n.Method=first(get("scy"),"auto")
	for _,k:=range []string{"sni","fp","alpn","cs","cp","esr","insecure","vcn","pcs","dialMode","tut","ech","echOutbound"} { if v:=get(k);v!=""{n.Query[k]=v} }
	n.Query["type"]=first(get("net"),"tcp")
	n.Query["headerType"]=get("type");n.Query["host"]=get("host");n.Query["path"]=get("path")
	n.Query["security"]=first(get("tls"),"none")
	if n.Query["type"]=="grpc" {
		n.Query["serviceName"]=get("path");n.Query["authority"]=get("host");n.Query["mode"]=get("type")
	}
	if n.Query["type"]=="kcp"{n.Query["seed"]=get("path")}
	applyQuery(&n)
	if n.Name==""{n.Name=n.Host}
	return n,nil
}

func parseSS(n Node, body string) (Node,error) {
	base,frag,_:=strings.Cut(body,"#")
	name,err:=url.PathUnescape(frag);if err!=nil{return Node{},errors.New("invalid name escape")};n.Name=name
	endpointPart,query,_:=strings.Cut(base,"?")
	if !strings.Contains(endpointPart,"@") {
		decoded,e:=decode64(strings.TrimSuffix(endpointPart,"/"));if e!=nil{return Node{},errors.New("invalid Shadowsocks base64")};endpointPart=string(decoded)
	}
	at:=strings.LastIndexByte(endpointPart,'@')
	if at<1{return Node{},errors.New("missing Shadowsocks credentials")}
	auth:=endpointPart[:at]
	auth,err=url.PathUnescape(auth);if err!=nil{return Node{},errors.New("invalid Shadowsocks credentials escape")}
	if !strings.Contains(auth,":") {
		decoded,e:=decode64(auth);if e!=nil{return Node{},errors.New("invalid Shadowsocks credentials")};auth=string(decoded)
	}
	n.Method,n.Password,_=strings.Cut(auth,":")
	if n.Method=="" || n.Password==""{return Node{},errors.New("Shadowsocks needs cipher and password")}
	n.Method=strings.ToLower(n.Method)
	u,e:=url.Parse("ss://"+endpointPart[at+1:]);if e!=nil{return Node{},errors.New("invalid Shadowsocks server")}
	if err:=endpoint(&n,u,0);err!=nil{return Node{},err}
	n.Query,err=queryValues(query);if err!=nil{return Node{},err}
	// PattNG supports simple-obfs's HTTP request header disguise.
	if plugin:=n.Query["plugin"];plugin!="" {
		if strings.Contains(plugin,"obfs=http") {
			n.Query["headerType"]="http"
			for _,p:=range strings.Split(plugin,";") {
				k,v,_:=strings.Cut(p,"=")
				if k=="obfs-host"{n.Query["host"]=v};if k=="path"{n.Query["path"]=v}
			}
		} else { return Node{},errors.New("unsupported Shadowsocks plugin") }
	}
	applyQuery(&n)
	if n.Name==""{n.Name=n.Host}
	return n,nil
}

func decode64(s string)([]byte,error) {
	s=strings.Join(strings.Fields(s),"")
	for _,enc:=range []*base64.Encoding{base64.StdEncoding,base64.RawStdEncoding,base64.URLEncoding,base64.RawURLEncoding} {
		if b,err:=enc.DecodeString(s);err==nil{return b,nil}
	}
	return nil,errors.New("invalid base64")
}
func first(values ...string)string{for _,v:=range values{if v!=""{return v}};return ""}
func csv(s string)[]string{
	var out []string
	for _,v:=range strings.Split(s,","){if v=strings.TrimSpace(v);v!=""{out=append(out,v)}}
	return out
}
