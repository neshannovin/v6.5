// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"sohrabi-core/sohrabi/httpproxy"
)

// Public Cloudflare WARP through Xray's WireGuard outbound.
//
//	warp://162.159.192.1:2408?mtu=1280&chain=<share link or base64url>#WARP
//
// The device account is registered once and kept in the app-private data
// directory (0600). chain= dials WARP *through* another profile, giving a
// Cloudflare exit IP on top of any working config ("WARP chain").
func normalizeWarp(q map[string]string) error {
	if q["mtu"] == "" {
		q["mtu"] = "1280"
	}
	if v, err := strconv.Atoi(q["mtu"]); err != nil || v < 1000 || v > 1500 {
		return errors.New("WARP MTU must be 1000..1500")
	}
	if c := q["chain"]; c != "" {
		if _, err := DecodeChain(c); err != nil {
			return err
		}
	}
	return nil
}

// DecodeChain accepts a raw share link or its base64/base64url form.
func DecodeChain(v string) (Node, error) {
	v = strings.TrimSpace(v)
	if !strings.Contains(v, "://") {
		b, err := decode64(v)
		if err != nil {
			return Node{}, errors.New("chain must be a share link or base64url share link")
		}
		v = string(b)
	}
	n, err := Parse(v)
	if err != nil {
		return Node{}, fmt.Errorf("chain: %w", err)
	}
	switch n.Kind {
	case "serverless", "aether":
		return Node{}, errors.New("chain first hop must be a server-based profile or WARP")
	}
	return n, nil
}

type warpAccount struct {
	ID         string `json:"id"`
	PrivateKey string `json:"privateKey"`
	PeerKey    string `json:"peerKey"`
	V4         string `json:"v4"`
	V6         string `json:"v6"`
	Reserved   []int  `json:"reserved"`
}

var warpMu sync.Mutex

const warpPeerKey = "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="

func loadWarpAccount(dataDir string) (warpAccount, bool) {
	b, err := os.ReadFile(filepath.Join(dataDir, "warp", "account.json"))
	if err != nil {
		return warpAccount{}, false
	}
	var a warpAccount
	if json.Unmarshal(b, &a) != nil || a.PrivateKey == "" || a.V4 == "" {
		return warpAccount{}, false
	}
	return a, true
}

// registerWarp creates a free WARP device. viaSocks optionally sends the
// registration through an already working local tunnel.
func registerWarp(ctx context.Context, dataDir, viaSocks string) (warpAccount, error) {
	warpMu.Lock()
	defer warpMu.Unlock()
	if a, ok := loadWarpAccount(dataDir); ok {
		return a, nil
	}
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return warpAccount{}, err
	}
	body, _ := json.Marshal(map[string]any{"key": base64.StdEncoding.EncodeToString(key.PublicKey().Bytes()),
		"install_id": "", "fcm_token": "", "tos": time.Now().UTC().Format(time.RFC3339), "model": "PC",
		"serial_number": "", "locale": "en_US"})
	tr := &http.Transport{Proxy: nil, TLSHandshakeTimeout: 8 * time.Second, ResponseHeaderTimeout: 10 * time.Second}
	if viaSocks != "" {
		tr.DialContext = func(ctx context.Context, network, target string) (net.Conn, error) {
			return httpproxy.DialSOCKS5(ctx, viaSocks, target, "", "")
		}
	}
	defer tr.CloseIdleConnections()
	client := &http.Client{Transport: tr, Timeout: 15 * time.Second}
	var res *http.Response
	for attempt := 0; attempt < 2; attempt++ {
		req, e := http.NewRequestWithContext(ctx, http.MethodPost, "https://api.cloudflareclient.com/v0a2158/reg", bytes.NewReader(body))
		if e != nil {
			return warpAccount{}, e
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("User-Agent", "okhttp/3.12.1")
		req.Header.Set("CF-Client-Version", "a-6.30-3596")
		res, err = client.Do(req)
		if err == nil && res.StatusCode < 500 && res.StatusCode != 429 {
			break
		}
		if res != nil {
			res.Body.Close()
			res = nil
		}
		select {
		case <-ctx.Done():
			return warpAccount{}, ctx.Err()
		case <-time.After(time.Duration(800+attempt*1200) * time.Millisecond):
		}
	}
	if res == nil {
		return warpAccount{}, errors.New("WARP registration is unreachable; use chain= with a working profile")
	}
	defer res.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil {
		return warpAccount{}, errors.New("WARP registration response was cut short")
	}
	if res.StatusCode != 200 {
		return warpAccount{}, fmt.Errorf("WARP registration returned HTTP %d", res.StatusCode)
	}
	var doc struct {
		ID     string `json:"id"`
		Config struct {
			ClientID string `json:"client_id"`
			Peers    []struct {
				PublicKey string `json:"public_key"`
			} `json:"peers"`
			Interface struct {
				Addresses struct {
					V4 string `json:"v4"`
					V6 string `json:"v6"`
				} `json:"addresses"`
			} `json:"interface"`
		} `json:"config"`
	}
	if json.Unmarshal(raw, &doc) != nil || doc.Config.Interface.Addresses.V4 == "" {
		return warpAccount{}, errors.New("WARP registration response was not understood")
	}
	a := warpAccount{ID: doc.ID, PrivateKey: base64.StdEncoding.EncodeToString(key.Bytes()), PeerKey: warpPeerKey,
		V4: doc.Config.Interface.Addresses.V4, V6: doc.Config.Interface.Addresses.V6, Reserved: []int{0, 0, 0}}
	if len(doc.Config.Peers) > 0 && doc.Config.Peers[0].PublicKey != "" {
		a.PeerKey = doc.Config.Peers[0].PublicKey
	}
	if cid, e := base64.StdEncoding.DecodeString(doc.Config.ClientID); e == nil && len(cid) == 3 {
		a.Reserved = []int{int(cid[0]), int(cid[1]), int(cid[2])}
	}
	path := filepath.Join(dataDir, "warp", "account.json")
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return warpAccount{}, err
	}
	enc, _ := json.Marshal(a)
	if err := os.WriteFile(path, enc, 0o600); err != nil {
		return warpAccount{}, err
	}
	return a, nil
}

// warpNode turns the stored account into a WireGuard node for BuildConfig.
func warpNode(n Node, a warpAccount) Node {
	host, port := n.Host, n.Port
	if host == "" {
		host, port = "162.159.192.1", 2408
	}
	address := a.V4 + "/32"
	if a.V6 != "" {
		address += "," + a.V6 + "/128"
	}
	reserved := make([]string, 0, 3)
	for _, r := range a.Reserved {
		reserved = append(reserved, strconv.Itoa(r))
	}
	return Node{Kind: "wireguard", Name: n.Name, Raw: n.Raw, Host: host, Port: port, Password: a.PrivateKey,
		PublicKey: a.PeerKey, Query: map[string]string{"publickey": a.PeerKey, "address": address,
			"reserved": strings.Join(reserved, ","), "mtu": first(n.Query["mtu"], "1280"), "dns": "1.1.1.1,1.0.0.1"}}
}
