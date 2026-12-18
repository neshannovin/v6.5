// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"time"
)

// publicIPs drops loopback/private/link-local answers: a filtering carrier
// resolver typically "resolves" blocked names to such addresses.
func publicIPs(in []net.IP) []net.IP {
	var out []net.IP
	for _, ip := range in {
		if ip == nil || ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsUnspecified() || ip.IsMulticast() {
			continue
		}
		out = append(out, ip)
	}
	return out
}

// dohLookup resolves host over HTTPS to literal-IP providers (no DNS needed to
// reach them), racing two of them. Only used to locate the proxy server itself.
func dohLookup(ctx context.Context, host string, v4Only bool) ([]net.IP, error) {
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	type result struct {
		ips []net.IP
		err error
	}
	endpoints := []string{"https://1.1.1.1/dns-query", "https://8.8.8.8/resolve"}
	ch := make(chan result, len(endpoints))
	client := &http.Client{Timeout: 4 * time.Second, Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true}}
	for _, ep := range endpoints {
		go func(ep string) {
			q := url.Values{"name": {host}, "type": {"A"}}
			req, err := http.NewRequestWithContext(ctx, http.MethodGet, ep+"?"+q.Encode(), nil)
			if err != nil {
				ch <- result{nil, err}
				return
			}
			req.Header.Set("Accept", "application/dns-json")
			res, err := client.Do(req)
			if err != nil {
				ch <- result{nil, err}
				return
			}
			defer res.Body.Close()
			var doc struct {
				Answer []struct {
					Type int    `json:"type"`
					Data string `json:"data"`
				} `json:"Answer"`
			}
			if err := json.NewDecoder(io.LimitReader(res.Body, 64<<10)).Decode(&doc); err != nil {
				ch <- result{nil, err}
				return
			}
			var ips []net.IP
			for _, a := range doc.Answer {
				if a.Type == 1 {
					if ip := net.ParseIP(a.Data); ip != nil {
						ips = append(ips, ip)
					}
				}
			}
			ch <- result{publicIPs(ips), nil}
		}(ep)
	}
	var last error = errors.New("DoH returned no address")
	for range endpoints {
		select {
		case r := <-ch:
			if r.err == nil && len(r.ips) > 0 {
				return r.ips, nil
			}
			if r.err != nil {
				last = r.err
			}
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
	return nil, last
}
