# github.com/pion/sctp v1.12.4，改了一处

原样取自 <https://github.com/pion/sctp>（MIT，见 LICENSE），去掉了测试。

改的是 `association.go` 的 `tlrAllowSendLocked`：补发丢掉的包时，原来每轮只许发 1.25～4 个包，而且没有设置能关。
跨洋丢包的线上，这样补一次要很多个往返，网页以为断线了。路上放多少本来就由 `cmd/hazel-net/web/web.go` 的 `measure` 管着。
量的结果在 `docs/perf.md`。

升级：换成新版的文件，再把这一处改回来；上游要是给了开关，就删掉这个目录和 `cmd/hazel-net/go.mod` 里的那行 replace。
