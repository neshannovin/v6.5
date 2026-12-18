package engine
import (
 "crypto/sha256"
 "encoding/hex"
 "errors"
 "strings"
 "sohrabi-core/sohrabi/profile"
 "sohrabi-core/sohrabi/sharelink"
)

// ImportLinks decodes plaintext or base64 subscriptions without fetching URLs.
// Network imports belong to the UI, which applies HTTPS, size and ETag policy.
func ImportLinks(text string) ([]profile.Profile,error) {
 if len(text)>4<<20 {return nil,errors.New("import exceeds 4 MiB")}
 nodes,err:=sharelink.DecodeSubscription(text)
 if err!=nil{return nil,err}
 if len(nodes)==0{return nil,errors.New("no importable profiles")}
 out:=make([]profile.Profile,0,len(nodes))
 seen:=make(map[string]bool)
 for _,n:=range nodes {
  link:=n.Link()
  if seen[link]{continue};seen[link]=true
  hash:=sha256.Sum256([]byte(link))
  name:=strings.TrimSpace(n.Name)
  if name=="" {name=strings.ToUpper(n.Kind)}
  p:=profile.Profile{ID:hex.EncodeToString(hash[:8]),Name:name,Kind:n.Kind,ShareLink:link,
   ListenIP:"127.0.0.1",SocksPort:10808,HTTPPort:10809,Preset:"auto",Routing:"global",
   Fragment:"off",Network:"auto",BlockIPv6:true,BlockSTUN:true,FakeDNS:true,LogLevel:"WARN"}
  // One odd entry must never discard a whole public subscription.
  if err:=p.Validate();err!=nil{continue}
  out=append(out,p)
  if len(out)>=sharelink.MaxSubscriptionNodes {break}
 }
 return out,nil
}

func (m *Manager) Capabilities() map[string]bool {
 caps:=sharelink.Capabilities(m.opts.DataDir)
 caps["windowsTun"]=false
 caps["proxyDelayTest"]=true
 return caps
}
