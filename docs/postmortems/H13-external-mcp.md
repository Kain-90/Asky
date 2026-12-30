# H13 — MCPGateway IPC & MCP Bridge

- **Hotspot ID**: `H13-external-mcp`
- **Historical Fix Commits**: `cc0100b5`, `a51aacf9`, `272d7f8c`, `a321e353`
- **Affected Paths**: `Packages/KulaCore/Sources/MCPGateway/`, `Packages/KulaCore/Sources/MCPLink/`, `MCPBridge/`

## 故障现象（Symptoms）
3. MCPGateway Unix socket 阻塞写入卡死 Swift 并发协作线程池。
4. 只读 MCP 会话错误暴露 `cli_*` 工具。

## 引爆根因（Root Cause & Blast Chain）
1. **旧式 Foundation 管道读取与裸 `kill()`**：使用非 throwing `availableData`/`readDataToEndOfFile()` 以及单 PID `kill()` 而非进程组清理（E27、E29）。

## 防复发检查清单（Anti-Recurrence Checklist）
- [ ] 管道读取统一使用 throwing `read(upToCount:)` / `readToEnd()` 并放在 GCD 队列（E27、`scripts/check-code-health.py --category subprocess-and-boundaries --strict`）。
- [ ] 终止插件子进程必须通过 `PluginProcessTree` / `killpg` 清理整棵进程树（E29）。
- [ ] Socket 写入非阻塞且离开 Swift cooperative pool，空闲连接及时回收。
- [ ] 只读 MCP 禁止暴露 `cli_*`；MCP 服务默认关闭，仅由用户开启。

## 必跑验证命令（Verification）
```sh
(cd Packages/KulaCore && swift test --filter MCPGateway)
```
