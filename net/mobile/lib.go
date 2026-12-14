// 给 App 用的 C 接口（Flutter 通过 FFI 调用）。媒体字节只在 Go 里流动，不经过 Dart。
package main

/*
#include <stdlib.h>
*/
import "C"

import "unsafe"

import (
	"context"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/quic-go/quic-go"
	"hazel.direct/net/core"
)

var (
	mu    sync.Mutex
	next  C.int = 1
	conns       = map[C.int]*session{}
	last  string
)

type session struct {
	c   *core.Client
	tr  *quic.Transport
	pc  net.PacketConn
	srv *http.Server
}

func fail(err error) C.int {
	mu.Lock()
	last = err.Error()
	mu.Unlock()
	return -1
}

// HazelFingerprint 返回本设备指纹（调用方用 HazelFree 释放）；dir 是 App 私有目录。
//
//export HazelFingerprint
func HazelFingerprint(dir *C.char) *C.char {
	id, err := core.LoadOrCreate(C.GoString(dir))
	if err != nil {
		fail(err)
		return nil
	}
	return C.CString(id.Fingerprint())
}

// HazelConnect 连接服务器并在本机回环地址开一个 http 入口。
// 成功返回句柄（>0），端口写入 *port；失败返回 -1，原因见 HazelLastError。
//
//export HazelConnect
func HazelConnect(dir, addr, serverFP, token *C.char, timeoutMs C.int, port *C.int) C.int {
	id, err := core.LoadOrCreate(C.GoString(dir))
	if err != nil {
		return fail(err)
	}
	ua, err := net.ResolveUDPAddr("udp", C.GoString(addr))
	if err != nil {
		return fail(err)
	}
	pc, err := net.ListenUDP("udp", nil)
	if err != nil {
		return fail(err)
	}
	tr := &quic.Transport{Conn: pc}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMs)*time.Millisecond)
	defer cancel()
	c, err := core.Dial(ctx, tr, ua, id.ClientTLS(C.GoString(serverFP)))
	if err != nil {
		tr.Close()
		pc.Close()
		return fail(err)
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		c.Close()
		tr.Close()
		pc.Close()
		return fail(err)
	}
	srv := &http.Server{Handler: c.Handler(C.GoString(token))}
	go srv.Serve(ln)
	*port = C.int(ln.Addr().(*net.TCPAddr).Port)
	mu.Lock()
	defer mu.Unlock()
	h := next
	next++
	conns[h] = &session{c: c, tr: tr, pc: pc, srv: srv}
	return h
}

// HazelAlive：连接还在返回 1。
//
//export HazelAlive
func HazelAlive(h C.int) C.int {
	mu.Lock()
	s := conns[h]
	mu.Unlock()
	if s == nil {
		return 0
	}
	select {
	case <-s.c.Done():
		return 0
	default:
		return 1
	}
}

//export HazelClose
func HazelClose(h C.int) {
	mu.Lock()
	s := conns[h]
	delete(conns, h)
	mu.Unlock()
	if s != nil {
		s.srv.Close()
		s.c.Close()
		s.tr.Close()
		s.pc.Close()
	}
}

//export HazelLastError
func HazelLastError() *C.char {
	mu.Lock()
	defer mu.Unlock()
	return C.CString(last)
}

//export HazelFree
func HazelFree(p *C.char) { C.free(unsafe.Pointer(p)) }

func main() {}
