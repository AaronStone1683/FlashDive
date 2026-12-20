# Glide over MCP

Glide 0.30 includes an optional [Model Context Protocol](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) server. Run it as a **local stdio subprocess**. Opening the floating bar normally starts no MCP server. There is no HTTP port.

## Connect a client

1. Install Glide, launch it once and configure an invite or your own Ark key. Allow Accessibility and Screen Recording for visual tasks.
2. In your MCP client, add a stdio server using the absolute path to **the same installed executable**. The example below uses the release DMG. For source builds, substitute the full path to your build. Do not place provider keys in the client configuration.
3. Reconnect the client. Call `glide_status` with `{}` and expect `{"state":"idle"}`. This requires neither a model request nor a screenshot.
4. Try `glide_run` with `{"command":"Open Safari"}`. Check the exact command in the native **Glide · MCP** window before clicking **Allow once**. Decline anything you did not request. Each new task requires a new approval.

Example JSON configuration

```json
{
  "mcpServers": {
    "glide": {
      "command": "/Applications/Glide.app/Contents/MacOS/Glide",
      "args": ["--mcp"]
    }
  }
}
```

Example [Codex TOML configuration](https://developers.openai.com/codex/mcp/)

```toml
[mcp_servers.glide]
command = "/Applications/Glide.app/Contents/MacOS/Glide"
args = ["--mcp"]
tool_timeout_sec = 180
```

## Tool contract

| Tool | Input | Behavior |
|---|---|---|
| `glide_run` | `{"command":"Open Safari"}` | One plain-text instruction, 1–300 Unicode scalars, single line. Waits for approval and execution. No automatic retries. |
| `glide_status` | `{}` | Reports the current or last state and, if present, a `taskId` for this connection. |
| `glide_cancel` | `{"taskId":"…"}` | Stops only the matching pending or running task. Get the ID with `glide_status`. |

Results are JSON text inside standard MCP text content. States are `idle`, `awaiting_approval`, `running`, `finished`, `declined`, `stopped`, `timed_out`, `needs_setup` and `failed`. A finished run reports the executor’s outcome. Verify important results in the target app. For `needs_setup`, open the ordinary Glide app to check permissions and provider access. After updating Glide, restart the MCP client to use the new executable.

- Only one active task per connection. Configure a single client at a time and avoid concurrent manual or voice tasks on the same Mac.
- The approval expires after 45 seconds. The run has a separate 120-second timeout. Allow at least 180 seconds in your client. Press **Esc** or click **Stop Glide MCP** in the menu bar to interrupt. A matching MCP cancellation notification or closing stdin also stops the task. Already dispatched actions cannot be undone.
- Every approved run starts an isolated Glide session. Provide the full task, including the app. The server does not start the microphone or load a prior conversation. The client receives status only. No screenshots, transcripts, provider keys or raw action logs are returned.
- Treat a command as a request for GUI control. The Mac can click, type and interact with running apps, including signed-in services. Approved visual tasks may send the command and target window images to DeepSeek through Ark. Use only trusted clients and never put credentials in commands.

## 本地接入

按上面的示例将安装版可执行文件和参数 `--mcp` 添加到客户端。正常打开 Glide 时不会启动 MCP。请先在 Glide 中完成激活和授权。客户端配置里无需填写 API 密钥。

先用 `glide_status` 检查连接，再用 `glide_run` 提交一条含目标应用的完整指令，如 `{"command":"打开 Safari"}`。每次都要在 Mac 上核对原文，点击 **Allow once** 后才执行。按 **Esc** 或点击菜单栏的 **Stop Glide MCP** 可停止。之前已执行的操作不会撤销。

每个任务使用独立会话，客户端只能收到状态和任务编号。视觉操作可能把指令和目标窗口截图经火山方舟发送给 DeepSeek。请勿在指令中输入密钥或密码。

## Offline verification

With Python 3 and a local build, run `python3 Tests/CheckMCP.py` from the checkout. Pass a different path as the first argument to test another binary. The optional `--prompt` flag also checks pending approvals and immediately cancels them. No desktop task is approved. These tests require a logged-in macOS GUI session.
