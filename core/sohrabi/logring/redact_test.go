package logring
import("strings";"testing")
func TestRedactShareCredentials(t *testing.T){
 text:=Redact(`failure vless://private@example.org:443?security=tls {"password":"secret"}`)
 if strings.Contains(text,"private@")||strings.Contains(text,`"secret"`){t.Fatal(text)}
}
