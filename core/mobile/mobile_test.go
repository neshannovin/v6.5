package mobile

import (
	"net"
	"net/url"
	"testing"
	"time"

	"sohrabi-core/sohrabi/profile"
)

func TestWaitForLocalListener(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		for {
			conn, acceptErr := listener.Accept()
			if acceptErr != nil {
				return
			}
			_ = conn.Close()
		}
	}()
	if err := waitForLocalListener(listener.Addr().String(), time.Second); err != nil {
		t.Fatalf("listener should become ready: %v", err)
	}
}

func TestWaitForLocalListenerTimesOut(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	address := listener.Addr().String()
	_ = listener.Close()
	if err := waitForLocalListener(address, 250*time.Millisecond); err == nil {
		t.Fatal("expected timeout for a closed listener")
	}
}

func TestSocksProxyURLCarriesEscapedLegacyCredentials(t *testing.T) {
	p := profile.Profile{Kind: "dns", SocksPort: 10808, SocksUser: "mobile user", SocksPass: "p@ss:/word"}
	u, err := url.Parse(socksProxyURL(p))
	if err != nil {
		t.Fatal(err)
	}
	if u.Scheme != "socks5" || u.Host != "127.0.0.1:10808" {
		t.Fatalf("unexpected proxy endpoint: %s", u)
	}
	user, pass, ok := u.User.Password()
	if !ok || user != p.SocksUser || pass != p.SocksPass {
		t.Fatalf("credentials did not round-trip: user=%q pass=%q", user, pass)
	}
}

func TestSocksProxyURLDoesNotAuthenticateXrayInbound(t *testing.T) {
	p := profile.Profile{Kind: "vless", ShareLink: "vless://id@example.com:443", SocksPort: 10808, SocksUser: "ignored", SocksPass: "ignored"}
	u, err := url.Parse(socksProxyURL(p))
	if err != nil {
		t.Fatal(err)
	}
	if u.User != nil {
		t.Fatalf("Xray no-auth inbound must not receive local credentials: %s", u)
	}
}
