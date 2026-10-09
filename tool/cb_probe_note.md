// 端到端探针：验证 CloudBase 链路（登录/PG/存储）。
// 用 dart test 不方便（依赖 Flutter secure storage），
// 这里用 curl 序列等价验证，脚本化见 tool/cb_probe.sh。
