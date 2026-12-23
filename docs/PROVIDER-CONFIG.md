# Provider Configuration

Glide / FlashDive defaults to **Volcengine Ark Coding** out of the box. To point it at a team or custom OpenAI-compatible gateway without modifying source code, provide an external JSON config file.

## Config Format

Copy `config/provider.example.json` to `~/Library/Application Support/Glide/provider.json` (or any custom path):

```json
{
  "provider": "Custom OpenAI-Compatible Gateway",
  "endpoint": "https://api.example.com/v1/chat/completions",
  "model": "deepseek-v4-flash",
  "reasoningEffort": "disabled",
  "acceptModels": ["deepseek-v4-flash"]
}
```

- **`provider`** (optional): Display name shown in the UI and error messages. Defaults to the endpoint host.
- **`endpoint`** (required): Chat Completions URL. Must use `https://` (or `http://127.0.0.1` / `http://localhost` for local proxies). Embedded credentials (`user:pass@`) are rejected.
- **`model`** (required): Model ID sent in API requests (non-empty, <= 128 chars, no control characters).
- **`acceptModels`** (optional): List of model IDs accepted in streaming responses. Defaults to `[model]`.

## Per-model reasoning

Keep one file per model profile, e.g. `config/provider.lite.local.json` (ignored). Start a **new process** with `--provider-config /absolute/path/to/profile.json`. A profile never contains a credential. The visual planner, research, voice decisions on this provider and auxiliary requests all use the same setting. Other providers such as Jev use their own protocols.

| `reasoningEffort` in the profile | Sent to the chat completions endpoint |
|---|---|
| absent or `disabled` | `"thinking":{"type":"disabled"}` (legacy Ark/DeepSeek behavior) |
| `none`, `minimal`, `low`, `medium`, `high`, `xhigh` | `"reasoning_effort":"<value>"` only |
| `omit` | Neither parameter; provider defaults apply |

Use [the Gemini Lite profile](../config/provider.gemini.example.json) with the real endpoint substituted for `api.example.com`. `minimal` is a request for reduced reasoning, **not a guarantee of zero reasoning tokens**. Check the model's supported levels; unsupported levels may fail or be ignored by the gateway. Do not combine dialects. Unknown fields, nulls and misspelled settings are rejected. Developer settings and `start.reasoningEffort` show the requested setting. A `model_usage` trace event records only the numeric count returned in `usage.completion_tokens_details.reasoning_tokens` on a completed stream; absence means unknown.

## Security Rules

- **Never put API keys or secrets in `provider.json`**, including in URL parameters. Fields such as `apiKey`, `api_key`, `key`, `token`, `secret`, or `authorization` cause rejection.
- `--ark-key-stdin` still supplies a session-only key for the selected endpoint. Check the endpoint before supplying it. No saved key is needed.
- New Developer saves and key imports bind the model key to a SHA-256 fingerprint of the exact trimmed endpoint URL, including port, path and query. Changing only the display name or model does not change the binding. Jev remains a separate credential for TypeSafe.
- A different endpoint cannot reuse or prefill the saved model key. Switch back and restart to use the original entry, or explicitly save a replacement in Settings → Developer. There is one saved access record, not a separate key store per endpoint. Switching does not migrate, rewrite or delete it.
- Invites, legacy records without a binding, and Home’s automatic local Ark key loading are limited to the built-in Ark URL. Older records have no proof of origin: if you previously saved a custom gateway key in an older build, re-save it under the correct config before reverting to the default. Do not manually load an Ark key for a custom gateway.
- Config files must be regular files `<= 16 KB`.

## Discovery Priority

1. CLI flag: `--provider-config <path>` (or UserDefaults `-providerConfig <path>`)
2. Environment variable: `FLASHDIVE_PROVIDER_CONFIG` or `GLIDE_PROVIDER_CONFIG`
3. Standard local path: `~/Library/Application Support/Glide/provider.json`
4. Only when no configuration is selected or present: Volcengine Ark Coding (`https://ark.cn-beijing.volces.com/api/coding/v3/chat/completions`, `deepseek-v4-1-flash-1214-261214`)

**The first selected source wins, even on failure.** Empty or missing explicit paths, unreadable files, and invalid configs (including an invalid standard file) block model requests and saving access. No key is sent to a lower-priority gateway or to default Ark. Check Settings → Developer for the error. Fix or remove the selection and restart; the destination is fixed for the lifetime of the process.
