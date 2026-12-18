// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"errors"
	"net"
	"net/url"
	"strconv"
	"strings"
)

// Custom rules are "direct|proxy|block:<domain selector or CIDR>".
// Examples: direct:domain:example.ir, block:full:ads.example, proxy:10.0.0.0/8.
// They are data, never shell commands or arbitrary JSON. Safety rules precede
// user rules so a custom bypass cannot re-enable IPv6 or STUN.
func routingRules(o Options)([]any,error){
	var rules []any
	add:=func(m map[string]any){m["type"]="field";rules=append(rules,m)}
	add(map[string]any{"inboundTag":[]string{"dns-via-proxy"},"outboundTag":"proxy"})
	if o.BlockIPv6{add(map[string]any{"ip":[]string{"::/0"},"outboundTag":"block"})}
	// Includes Android's 172.19.0.2:53 virtual resolver and applications using
	// their own port-53 resolver. The internal DoH tag above prevents recursion.
	add(map[string]any{"network":"tcp,udp","port":"53","outboundTag":"dns-out"})
	if o.BlockSTUN{
		add(map[string]any{"network":"udp","port":"3478-3481,5349,19302-19309","outboundTag":"block"})
		add(map[string]any{"domain":[]string{"keyword:stun.","keyword:turn."},"network":"udp","outboundTag":"block"})
	}
	// Local private subnets are deliberately NOT bypassed globally: importing a
	// profile must not allow malicious custom links to expose local LAN services.
	if o.Routing=="custom"{
		for _,raw:=range o.CustomRules{
			raw=strings.TrimSpace(raw);if raw=="" || strings.HasPrefix(raw,"#"){continue}
			action,value,ok:=strings.Cut(raw,":")
			if !ok || (action!="direct" && action!="proxy" && action!="block"){return nil,errors.New("custom rule must be direct|proxy|block:selector")}
			value=strings.TrimSpace(value)
			if value=="" || strings.ContainsAny(value,"\r\n"){return nil,errors.New("invalid custom rule selector")}
			m:=map[string]any{"outboundTag":action}
			if strings.HasPrefix(value,"ip:"){
				value=strings.TrimPrefix(value,"ip:")
				if net.ParseIP(value)==nil{
					if _,_,err:=net.ParseCIDR(value);err!=nil{return nil,errors.New("invalid custom rule IP/CIDR")}
				}
				m["ip"]=[]string{value};add(m);continue
			}
			if net.ParseIP(value)!=nil{m["ip"]=[]string{value}
			}else if _,_,e:=net.ParseCIDR(value);e==nil{m["ip"]=[]string{value}
			}else{
				switch{
				case strings.HasPrefix(value,"domain:"),strings.HasPrefix(value,"full:"),strings.HasPrefix(value,"keyword:"),strings.HasPrefix(value,"regexp:"),strings.HasPrefix(value,"geosite:"):
				default:value="domain:"+value
				}
				m["domain"]=[]string{value}
			}
			add(m)
		}
	}
	if o.Routing=="iran" {
		domains:=[]string{"domain:ir"}
		if o.GeoAssets{domains=append(domains,"geosite:category-ir")}
		add(map[string]any{"domain":domains,"outboundTag":"direct"})
		if o.GeoAssets{add(map[string]any{"ip":[]string{"geoip:ir"},"outboundTag":"direct"})}
	}
	// Always end with proxy; no implicit direct fallback on an error.
	add(map[string]any{"network":"tcp,udp","outboundTag":"proxy"})
	return rules,nil
}

type earlyPath struct{path string;ed int}
func urlPath(path string)(earlyPath,error){
	u,err:=url.Parse(path);if err!=nil{return earlyPath{},err}
	q:=u.Query();v:=q.Get("ed")
	if v==""{return earlyPath{path:path},nil}
	ed,e:=strconv.Atoi(v);if e!=nil || ed<0 || ed>65535{return earlyPath{},errors.New("invalid websocket early data")}
	q.Del("ed");u.RawQuery=q.Encode()
	return earlyPath{path:u.String(),ed:ed},nil
}
