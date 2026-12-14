// 给 App 用的 C 接口（Flutter 通过 FFI 调用）。媒体字节只在 Go 里流动，不经过 Dart。
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"sync"
	"unsafe"

	"hazel.direct/net/core"
)

var (
	mu      sync.Mutex
	tunnels = map[string]*entry{} // 服务器指纹 → 本机入口
	last    string
)

type entry struct {
	t    *core.Tunnel
	port int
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

// HazelTunnel 为一台服务器开本机入口，返回回环端口（>0）；同一指纹重复调用返回同一个端口。
// 只开监听，不联网：第一个请求到来时才去找服务器。失败返回 -1，原因见 HazelLastError。
//
//export HazelTunnel
func HazelTunnel(dir, broker, brokerFP, serverFP, stun *C.char) C.int {
	fp := C.GoString(serverFP)
	mu.Lock()
	if e := tunnels[fp]; e != nil {
		mu.Unlock()
		return C.int(e.port)
	}
	mu.Unlock()
	id, err := core.LoadOrCreate(C.GoString(dir))
	if err != nil {
		return fail(err)
	}
	t := &core.Tunnel{
		ID:       id,
		Broker:   core.BrokerAddr{Addr: C.GoString(broker), FP: C.GoString(brokerFP)},
		ServerFP: fp,
		Dir:      C.GoString(dir),
		Stun:     C.GoString(stun),
	}
	port, err := t.Start()
	if err != nil {
		return fail(err)
	}
	mu.Lock()
	defer mu.Unlock()
	if e := tunnels[fp]; e != nil { // 两个线程同时开：留先到的
		t.Close()
		return C.int(e.port)
	}
	tunnels[fp] = &entry{t: t, port: port}
	return C.int(port)
}

// HazelSetCode 把用户输入的连接码交给通道（用来向服务器证明这台设备有权配对）。要先 HazelTunnel。成功返回 0。
//
//export HazelSetCode
func HazelSetCode(serverFP, code *C.char) C.int {
	mu.Lock()
	e := tunnels[C.GoString(serverFP)]
	mu.Unlock()
	if e == nil {
		return -1
	}
	e.t.SetCode(C.GoString(code))
	return 0
}

// HazelStatus 返回这台服务器当前连接状态的 JSON（用 HazelFree 释放）；没开过入口返回 NULL。
//
//export HazelStatus
func HazelStatus(serverFP *C.char) *C.char {
	mu.Lock()
	e := tunnels[C.GoString(serverFP)]
	mu.Unlock()
	if e == nil {
		return nil
	}
	b, _ := json.Marshal(e.t.Status())
	return C.CString(string(b))
}

// HazelReset 丢掉所有现有连接（网络变了的时候调），下一个请求自动重连。
//
//export HazelReset
func HazelReset() {
	mu.Lock()
	defer mu.Unlock()
	for _, e := range tunnels {
		e.t.Reset()
		e.t.Warm()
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
