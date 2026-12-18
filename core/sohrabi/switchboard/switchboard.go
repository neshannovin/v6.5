// Package switchboard keeps the client-facing SOCKS TCP port stable while an
// upstream changes. Existing streams may reconnect; it is not a stream migrator.
package switchboard

import (
 "errors"
 "io"
 "net"
 "sync"
 "time"
)

type Board struct {
 ln net.Listener
 mu sync.Mutex
 target string
 closed bool
 conns map[net.Conn]bool
 wg sync.WaitGroup
}

func Listen(address string) (*Board, error) {
 ln, err := net.Listen("tcp", address)
 if err != nil { return nil, err }
 b := &Board{ln:ln, conns:make(map[net.Conn]bool)}
 b.wg.Add(1)
 go b.accept()
 return b, nil
}

func (b *Board) SetTarget(target string) {
 b.mu.Lock()
 b.target = target
 b.mu.Unlock()
}

func (b *Board) track(c net.Conn) bool {
 b.mu.Lock()
 defer b.mu.Unlock()
 if b.closed { _ = c.Close(); return false }
 b.conns[c] = true
 return true
}
func (b *Board) forget(c net.Conn) {
 b.mu.Lock(); delete(b.conns,c); b.mu.Unlock()
 _ = c.Close()
}
func (b *Board) accept() {
 defer b.wg.Done()
 for {
  c, err := b.ln.Accept()
  if err != nil { if errors.Is(err,net.ErrClosed) { return }; continue }
  if !b.track(c) { return }
  b.wg.Add(1)
  go func() {
   defer b.wg.Done()
   defer b.forget(c)
   b.mu.Lock(); target := b.target; b.mu.Unlock()
   // Deliberately fail closed: no DIRECT fallback, even while reconnecting.
   if target == "" { return }
   upstream, err := net.DialTimeout("tcp",target,5*time.Second)
   if err != nil { return }
   if !b.track(upstream) { return }
   defer b.forget(upstream)
   done := make(chan struct{},2)
   copyStream := func(dst,src net.Conn) {
    _,_ = io.Copy(dst,src)
    if tcp,ok := dst.(*net.TCPConn); ok { _ = tcp.CloseWrite() }
    done <- struct{}{}
   }
   go copyStream(c,upstream)
   go copyStream(upstream,c)
   <-done
   _ = c.SetDeadline(time.Now().Add(2*time.Second))
   _ = upstream.SetDeadline(time.Now().Add(2*time.Second))
   <-done
  }()
 }
}
func (b *Board) Close() {
 b.mu.Lock()
 if b.closed { b.mu.Unlock(); return }
 b.closed = true
 _ = b.ln.Close()
 for c := range b.conns { _ = c.Close() }
 b.mu.Unlock()
 b.wg.Wait()
}
