# Hazel 网络核心（远程访问原型）

手机和家里的服务器之间建立直连并传数据的那一层。Go + quic-go。

- `core/`：身份（ed25519 长期密钥，按公钥指纹互相校验）、QUIC 通道（一条流 = 一个 http 请求）、与 QUIC 共用端口的 STUN 探测。
- `cmd/hazel-nettest/`：命令行测试工具（`serve` / `proxy` / `id`）。
- `mobile/`：给 App 用的 C 接口，编成各平台的原生库。

```bash
go test ./core                      # 字节精确、身份拒绝、取消传递、连续拖动
go test ./core -run x -bench .      # 本机回环吞吐
go build ./cmd/hazel-nettest
```

还没有接进 App 和服务端镜像；牵线服务、打洞、端口映射、TCP 退路尚未实现。
