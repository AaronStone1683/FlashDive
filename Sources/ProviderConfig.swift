import Foundation

/// External provider configuration for OpenAI-compatible model gateways.
///
/// Strictly excludes credentials (API keys remain in Keychain or `--ark-key-stdin`).
/// Discovery order:
/// 1. CLI `--provider-config <path>` (or UserDefaults `-providerConfig <path>`)
/// 2. Environment variable `FLASHDIVE_PROVIDER_CONFIG` or `GLIDE_PROVIDER_CONFIG`
/// 3. Standard local config `~/Library/Application Support/Glide/provider.json`
/// 4. Built-in Volcengine Ark Coding only when no configuration was selected.
struct ProviderConfig: Equatable {
    static let maxFileBytes = 16 * 1024
    static let maxModelLength = 128
    static let maxProviderLength = 128
    static let maxAcceptModels = 16
    static let configDefaultsKey = "providerConfig"

    static let defaultProvider = "Volcengine Ark Coding"
    static let defaultEndpoint = "https://ark.cn-beijing.volces.com/api/coding/v3/chat/completions"
    static let defaultModel = "deepseek-v4-1-flash-1214-261214"
    static let defaultAcceptModels = [defaultModel, "deepseek-v4-1-flash-1214"]

    static let forbiddenSecretKeys: Set<String> = [
        "apikey", "api_key", "key", "token", "secret", "authorization",
        "access_token", "accesstoken", "bearer", "password", "passwd", "credential", "credentials"
    ]

    // Exactly one wire dialect. Existing configs keep the Ark/DeepSeek opt-out;
    // OpenAI-style "none" is not interchangeable with that opt-out.
    enum ReasoningEffort: String, CaseIterable {
        case disabled, omit, none, minimal, low, medium, high, xhigh

        func apply(to body: inout [String: Any]) {
            body.removeValue(forKey: "thinking")
            body.removeValue(forKey: "reasoning_effort")
            switch self {
            case .disabled: body["thinking"] = ["type": "disabled"]
            case .omit: break
            default: body["reasoning_effort"] = rawValue
            }
        }
    }

    let reasoningEffort: ReasoningEffort
    let provider: String
    let endpoint: String
    let model: String
    let acceptModels: [String]
    let sourceDescription: String
    let isDefault: Bool

    static let `default` = ProviderConfig(
        reasoningEffort: .disabled,
        provider: defaultProvider,
        endpoint: defaultEndpoint,
        model: defaultModel,
        acceptModels: defaultAcceptModels,
        sourceDescription: "Default (Volcengine Ark Coding)",
        isDefault: true
    )

    static var configDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Glide", isDirectory: true)
    }

    static var standardConfigURL: URL {
        configDirectory.appendingPathComponent("provider.json", isDirectory: false)
    }

    // Requests can outlive a settings view and carry a bare key. Pin the destination
    // for the entire process; changing provider requires restarting the app.
    private static let resolution = resolve()
    static var active: ProviderConfig { resolution.0 }
    static var lastWarning: String? { resolution.1 }

    // Several request builders force-unwrap URL(string: Ark.endpoint). Supply a
    // parseable, hostless, non-network URL on failure, never a real fallback host.
    private static func rejected(_ origin: String, _ reason: String) -> (ProviderConfig, String?) {
        let disabled = ProviderConfig(reasoningEffort: .omit, provider: "Provider disabled", endpoint: "glide-disabled:invalid-config",
                                      model: "", acceptModels: [], sourceDescription: origin, isDefault: false)
        return (disabled, "Provider config (\(origin)) rejected: \(reason) Requests blocked. Fix the config and restart.")
    }

    var usesArkEndpoint: Bool { endpoint.utf8.elementsEqual(Self.defaultEndpoint.utf8) }

    func accepts(_ id: String) -> Bool {
        guard !model.isEmpty else { return false }
        if id == model { return true }
        return acceptModels.contains(id)
    }

    var label: String {
        isDefault ? "DeepSeek 4.1 Flash" : model + " · " + provider
    }

    static func isValidEndpoint(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 2048,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty,
              url.user == nil,
              url.password == nil else {
            return false
        }
        if scheme == "https" { return true }
        return scheme == "http" && (host == "127.0.0.1" || host == "localhost")
    }

    static func isValidModelID(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= maxModelLength,
              trimmed == raw,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil else {
            return false
        }
        return true
    }

    /// Strip `--provider-config <path>` pairs from raw CLI arguments so positional mode parsing is unaffected.
    static func strippingFlag(from arguments: [String]) -> [String] {
        guard let executable = arguments.first else { return arguments }
        var filtered = [executable]
        var i = 1
        while i < arguments.count {
            let arg = arguments[i]
            if arg == "--provider-config" || arg == "-providerConfig" {
                i += (i + 1 < arguments.count && !arguments[i + 1].hasPrefix("-")) ? 2 : 1
                continue
            }
            if arg.hasPrefix("--provider-config=") || arg.hasPrefix("-providerConfig=") {
                i += 1
                continue
            }
            filtered.append(arg)
            i += 1
        }
        return filtered
    }

    /// nil means absent; an empty value is an explicit, invalid selection.
    static func cliPath(in arguments: [String], flag: String = "--provider-config") -> String? {
        var path: String?
        for i in arguments.indices.dropFirst() {
            let arg = arguments[i]
            if arg == flag {
                guard path == nil, i + 1 < arguments.count, !arguments[i + 1].hasPrefix("-") else { return "" }
                path = arguments[i + 1]
            } else if arg.hasPrefix(flag + "=") {
                guard path == nil else { return "" }
                path = String(arg.dropFirst(flag.count + 1))
            }
        }
        return path?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func expandPath(_ raw: String) -> URL {
        let expanded = NSString(string: raw).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }

    private static func resolve(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaults: UserDefaults = .standard,
        standardURL: URL = standardConfigURL
    ) -> (ProviderConfig, String?) {
        func explicit(_ raw: String, _ origin: String) -> (ProviderConfig, String?) {
            let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return rejected(origin, "Missing or ambiguous path.") }
            do { return (try load(from: expandPath(path), sourcePrefix: origin), nil) }
            catch { return rejected(origin, error.localizedDescription) }
        }
        if let cli = cliPath(in: arguments) { return explicit(cli, "CLI --provider-config") }
        if let def = cliPath(in: arguments, flag: "-providerConfig") {
            return explicit(def, "UserDefaults -\(configDefaultsKey)")
        }
        if let def = defaults.object(forKey: configDefaultsKey) {
            return explicit(def as? String ?? "", "UserDefaults -\(configDefaultsKey)")
        }
        for name in ["FLASHDIVE_PROVIDER_CONFIG", "GLIDE_PROVIDER_CONFIG"] {
            if let path = environment[name] { return explicit(path, "Env " + name) }
        }

        // fileExists also returns false for inaccessible files and broken symlinks.
        // Only a genuinely absent standard file permits the built-in destination.
        do {
            _ = try FileManager.default.attributesOfItem(atPath: standardURL.path)
        } catch CocoaError.fileReadNoSuchFile {
            return (.default, nil)
        } catch {
            return rejected(standardURL.lastPathComponent, "Cannot inspect provider config.")
        }
        do { return (try load(from: standardURL), nil) }
        catch { return rejected(standardURL.lastPathComponent, error.localizedDescription) }
    }

    /// Load and validate a provider configuration file from disk.
    /// Rejects directories, oversized files (> 16 KB), embedded secrets, invalid endpoints, and invalid model IDs.
    static func load(from url: URL) throws -> ProviderConfig {
        try load(from: url, sourcePrefix: "Config file")
    }

    private static func load(from url: URL, sourcePrefix: String) throws -> ProviderConfig {
        let resolvedURL = url.standardizedFileURL
        let attrs: [FileAttributeKey: Any]
        do {
            attrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.path)
        } catch {
            throw Problem("Provider config file not readable: \(resolvedURL.lastPathComponent).")
        }

        if let fileType = attrs[.type] as? FileAttributeType {
            if fileType == .typeSymbolicLink {
                let targetAttrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.resolvingSymlinksInPath().path)
                guard (targetAttrs[.type] as? FileAttributeType) == .typeRegular else {
                    throw Problem("Provider config must be a regular file.")
                }
                if let size = (targetAttrs[.size] as? NSNumber)?.intValue, size > maxFileBytes {
                    throw Problem("Provider config exceeds \(maxFileBytes) bytes.")
                }
            } else if fileType != .typeRegular {
                throw Problem("Provider config must be a regular file.")
            }
        }

        if let size = (attrs[.size] as? NSNumber)?.intValue, size > maxFileBytes {
            throw Problem("Provider config exceeds \(maxFileBytes) bytes.")
        }

        let data: Data
        do {
            data = try Data(contentsOf: resolvedURL)
        } catch {
            throw Problem("Could not read provider config file.")
        }
        guard data.count <= maxFileBytes else {
            throw Problem("Provider config exceeds \(maxFileBytes) bytes.")
        }

        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw Problem("Provider config is not valid JSON.")
        }
        guard let root = parsed as? [String: Any] else {
            throw Problem("Provider config root must be a JSON object.")
        }

        if let secretKey = findForbiddenSecretKey(in: root) {
            throw Problem("Provider config must not contain credentials (found '\(secretKey)'). Store API keys in Keychain or pass via stdin.")
        }

        guard let rawEndpoint = root["endpoint"] as? String else {
            throw Problem("Provider config is missing a valid 'endpoint' string.")
        }
        let endpoint = rawEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidEndpoint(endpoint) else {
            throw Problem("Provider config 'endpoint' must be https:// (or http://127.0.0.1 / http://localhost) without user credentials.")
        }

        guard let rawModel = root["model"] as? String else {
            throw Problem("Provider config is missing a valid 'model' string.")
        }
        let model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidModelID(model) else {
            throw Problem("Provider config 'model' must be non-empty, <= \(maxModelLength) chars, with no control characters.")
        }

        let allowed: Set<String> = ["provider", "endpoint", "model", "acceptModels", "reasoningEffort"]
        guard Set(root.keys).isSubset(of: allowed),
              let rawEffort = (root["reasoningEffort"] ?? "disabled") as? String,
              let effort = ReasoningEffort(rawValue: rawEffort) else {
            throw Problem("Unknown provider field or invalid reasoningEffort. Check provider.json.")
        }
        var acceptModels = [model]
        if let rawAccept = root["acceptModels"] {
            guard let list = rawAccept as? [Any], !list.isEmpty, list.count <= maxAcceptModels else {
                throw Problem("Provider config 'acceptModels' must be a non-empty string array (max \(maxAcceptModels)).")
            }
            var validated = [String]()
            for entry in list {
                guard let s = entry as? String else {
                    throw Problem("Provider config 'acceptModels' must contain only strings.")
                }
                let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard isValidModelID(clean) else {
                    throw Problem("Provider config 'acceptModels' contains an invalid model ID.")
                }
                if !validated.contains(clean) { validated.append(clean) }
            }
            if !validated.contains(model) { validated.insert(model, at: 0) }
            acceptModels = validated
        }

        let provider: String
        if let rawProvider = root["provider"] {
            guard let s = rawProvider as? String else {
                throw Problem("Provider config 'provider' must be a string.")
            }
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty,
                  clean.count <= maxProviderLength,
                  clean.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw Problem("Provider config 'provider' must be non-empty, <= \(maxProviderLength) chars, with no control characters.")
            }
            provider = clean
        } else {
            provider = URL(string: endpoint)?.host ?? "Custom Endpoint"
        }

        let isDefault = (endpoint == defaultEndpoint && model == defaultModel)
        let source = "\(sourcePrefix) (\(resolvedURL.lastPathComponent))"
        return ProviderConfig(
            reasoningEffort: effort,
            provider: provider,
            endpoint: endpoint,
            model: model,
            acceptModels: acceptModels,
            sourceDescription: source,
            isDefault: isDefault
        )
    }

    private static func findForbiddenSecretKey(in value: Any) -> String? {
        if let dict = value as? [String: Any] {
            for (k, v) in dict {
                let normalized = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if forbiddenSecretKeys.contains(normalized) {
                    return k
                }
                if let nested = findForbiddenSecretKey(in: v) {
                    return nested
                }
            }
        } else if let array = value as? [Any] {
            for element in array {
                if let nested = findForbiddenSecretKey(in: element) {
                    return nested
                }
            }
        }
        return nil
    }

    /// Offline self-tests using a temporary directory only (no Keychain, no network, no user home mutations).
    static func verify() throws {
        func require(_ condition: Bool, _ label: String) throws {
            if !condition { throw Problem("ProviderConfig.verify failed: \(label)") }
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("provider-config-verify-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // 1. Default fallback when no config exists
        let missing = tempDir.appendingPathComponent("nonexistent.json")
        let (fallback, fallbackWarning) = resolve(
            arguments: ["Glide"],
            environment: [:],
            defaults: UserDefaults(suiteName: "ProviderConfigVerify-\(UUID().uuidString)")!,
            standardURL: missing
        )
        try require(fallback == .default, "default fallback equals built-in default")
        try require(fallback.isDefault, "default fallback isDefault")
        try require(fallback.endpoint == defaultEndpoint, "default endpoint")
        try require(fallback.model == defaultModel, "default model")
        try require(fallback.accepts(defaultModel), "default accepts exact model")
        try require(fallback.accepts("deepseek-v4-1-flash-1214"), "default accepts short alias")
        try require(!fallback.accepts("deepseek-v4-1-flash-261017"), "default rejects unknown model")
        try require(fallback.sourceDescription == "Default (Volcengine Ark Coding)", "default sourceDescription")
        try require(fallbackWarning == nil, "no warning on clean default fallback")

        // 2. Valid external config parsing
        let validFile = tempDir.appendingPathComponent("provider.json")
        let validJSON = """
        {
          "provider": "Team Gateway",
          "endpoint": "https://api.example.com/v1/chat/completions",
          "model": "deepseek-v4-flash",
          "acceptModels": ["deepseek-v4-flash", "deepseek-v4-flash-alias"]
        }
        """
        try Data(validJSON.utf8).write(to: validFile)
        let loaded = try load(from: validFile)
        try require(loaded.provider == "Team Gateway", "loaded provider")
        try require(loaded.endpoint == "https://api.example.com/v1/chat/completions", "loaded endpoint")
        try require(loaded.model == "deepseek-v4-flash", "loaded model")
        try require(!loaded.isDefault, "custom config is not default")
        try require(loaded.accepts("deepseek-v4-flash"), "accepts primary model")
        try require(loaded.accepts("deepseek-v4-flash-alias"), "accepts alias")
        try require(!loaded.accepts("other-model"), "rejects unlisted model")
        try require(loaded.sourceDescription == "Config file (provider.json)", "loaded sourceDescription")

        try require(loaded.reasoningEffort == .disabled && fallback.reasoningEffort == .disabled, "legacy reasoning default")
        let policyFile = tempDir.appendingPathComponent("reasoning.json")
        for setting in ReasoningEffort.allCases {
            let config = ["endpoint": loaded.endpoint, "model": "fixture", "reasoningEffort": setting.rawValue]
            try JSONSerialization.data(withJSONObject: config).write(to: policyFile)
            let parsed = try load(from: policyFile)
            var body: [String: Any] = ["thinking": true, "reasoning_effort": "stale", "model": "fixture"]
            parsed.reasoningEffort.apply(to: &body)
            try require(parsed.reasoningEffort == setting && body["model"] as? String == "fixture", "reasoning setting")
            switch setting {
            case .disabled:
                try require((body["thinking"] as? [String:String]) == ["type":"disabled"] && body["reasoning_effort"] == nil, "legacy disabled")
            case .omit:
                try require(body.count == 1, "omit both reasoning fields")
            default:
                try require(body["thinking"] == nil && body["reasoning_effort"] as? String == setting.rawValue, "effort only")
            }
        }
        for invalid: [String:Any] in [["reasoningEffort":"unknown"], ["reasoningEffort":true], ["reasoningEffort":NSNull()],
                                     ["reasoning_effort":"minimal"], ["reasoningEffort":"low", "thinking":["type":"disabled"]]] {
            var config: [String:Any] = ["endpoint":loaded.endpoint, "model":"fixture"]
            config.merge(invalid) { _,new in new }
            try JSONSerialization.data(withJSONObject:config).write(to:policyFile)
            try require((try? load(from:policyFile)) == nil, "invalid or conflicting reasoning config")
        }
        // 2b. Localhost http allowed for local proxy debugging
        let localFile = tempDir.appendingPathComponent("local.json")
        try Data(#"{"endpoint":"http://127.0.0.1:8080/v1/chat/completions","model":"local-model"}"#.utf8).write(to: localFile)
        let localLoaded = try load(from: localFile)
        try require(localLoaded.endpoint == "http://127.0.0.1:8080/v1/chat/completions", "127.0.0.1 http allowed")
        try require(localLoaded.provider == "127.0.0.1", "fallback provider uses host")

        // 2c. Priority order: CLI > Env > Standard file
        let envFile = tempDir.appendingPathComponent("env.json")
        try Data(#"{"provider":"Env Gateway","endpoint":"https://env.example.com/v1/chat/completions","model":"env-model"}"#.utf8).write(to: envFile)
        let cliFile = tempDir.appendingPathComponent("cli.json")
        try Data(#"{"provider":"CLI Gateway","endpoint":"https://cli.example.com/v1/chat/completions","model":"cli-model"}"#.utf8).write(to: cliFile)

        let isolatedDefaults = UserDefaults(suiteName: "ProviderConfigPriority-\(UUID().uuidString)")!
        let (fromCLI, _) = resolve(
            arguments: ["Glide", "--provider-config", cliFile.path, "--verify", "/tmp/out"],
            environment: ["FLASHDIVE_PROVIDER_CONFIG": envFile.path],
            defaults: isolatedDefaults,
            standardURL: validFile
        )
        try require(fromCLI.provider == "CLI Gateway", "CLI beats env and standard file")

        let (fromEnv, _) = resolve(
            arguments: ["Glide"],
            environment: ["FLASHDIVE_PROVIDER_CONFIG": envFile.path],
            defaults: isolatedDefaults,
            standardURL: validFile
        )
        try require(fromEnv.provider == "Env Gateway", "Env beats standard file")

        let (fromStd, _) = resolve(
            arguments: ["Glide"],
            environment: [:],
            defaults: isolatedDefaults,
            standardURL: validFile
        )
        try require(fromStd.provider == "Team Gateway", "Standard file used when CLI/Env absent")

        // 2d. CLI stripping preserves positional args
        let stripped = strippingFlag(from: ["Glide", "--provider-config", cliFile.path, "--verify", "/tmp/out"])
        try require(stripped == ["Glide", "--verify", "/tmp/out"], "strippingFlag removes --provider-config pair")
        let strippedEq = strippingFlag(from: ["Glide", "--provider-config=" + cliFile.path, "--verify", "/tmp/out"])
        try require(strippedEq == ["Glide", "--verify", "/tmp/out"], "strippingFlag removes --provider-config=value")

        // 3. Reject public http:// endpoint
        let httpFile = tempDir.appendingPathComponent("http.json")
        try Data(#"{"endpoint":"http://api.example.com/v1/chat/completions","model":"m"}"#.utf8).write(to: httpFile)
        try require((try? load(from: httpFile)) == nil, "reject public http endpoint")

        // 4. Reject URL with embedded user:pass@ credentials
        let credURLFile = tempDir.appendingPathComponent("cred-url.json")
        try Data(#"{"endpoint":"https://user:pass@api.example.com/v1/chat/completions","model":"m"}"#.utf8).write(to: credURLFile)
        try require((try? load(from: credURLFile)) == nil, "reject credential-bearing URL")

        // 5. Reject config containing secret fields (top-level or nested)
        for forbidden in ["apiKey", "api_key", "key", "token", "secret", "authorization"] {
            let secretFile = tempDir.appendingPathComponent("secret-\(forbidden).json")
            let body = #"{"endpoint":"https://api.example.com/v1/chat/completions","model":"m","\#(forbidden)":"sk-test-123"}"#
            try Data(body.utf8).write(to: secretFile)
            try require((try? load(from: secretFile)) == nil, "reject config with \(forbidden)")
        }
        let nestedSecretFile = tempDir.appendingPathComponent("nested-secret.json")
        try Data(#"{"endpoint":"https://api.example.com/v1/chat/completions","model":"m","headers":{"Authorization":"Bearer x"}}"#.utf8).write(to: nestedSecretFile)
        try require((try? load(from: nestedSecretFile)) == nil, "reject nested secret field")

        // 5b. A bad selection must not route credentials to Ark or a lower-priority config.
        let badSecretFile = tempDir.appendingPathComponent("secret-apiKey.json")
        let brokenLink = tempDir.appendingPathComponent("broken.json")
        try fm.createSymbolicLink(at: brokenLink, withDestinationURL: missing)
        let rejectedCases: [([String], [String: String], URL)] = [
            (["--provider-config", badSecretFile.path], [:], validFile),
            (["--provider-config=" + missing.path], ["GLIDE_PROVIDER_CONFIG": validFile.path], missing),
            (["--provider-config"], [:], missing),
            (["--provider-config="], [:], missing),
            (["--provider-config", "--ark-key-stdin"], [:], missing),
            (["-providerConfig", missing.path], [:], validFile),
            ([], ["FLASHDIVE_PROVIDER_CONFIG": "", "GLIDE_PROVIDER_CONFIG": validFile.path], validFile),
            ([], ["GLIDE_PROVIDER_CONFIG": missing.path], validFile),
            ([], [:], badSecretFile),
            ([], [:], brokenLink)
        ]
        for (args, env, standard) in rejectedCases {
            let (blocked, warning) = resolve(arguments: ["Glide"] + args, environment: env,
                                             defaults: isolatedDefaults, standardURL: standard)
            try require(warning != nil && !blocked.isDefault && !blocked.usesArkEndpoint, "invalid config blocks Ark")
            try require(URL(string: blocked.endpoint) != nil && URL(string: blocked.endpoint)?.host == nil
                        && !isValidEndpoint(blocked.endpoint), "disabled destination is not a network endpoint")
        }
        try require(strippingFlag(from: ["Glide", "--provider-config", "--ark-key-stdin"]) == ["Glide", "--ark-key-stdin"],
                    "missing config path must not consume the stdin mode")

        // 6. Reject directory and oversized file (> 16 KB)
        try require((try? load(from: tempDir)) == nil, "reject directory")
        let bigFile = tempDir.appendingPathComponent("oversized.json")
        let padding = String(repeating: " ", count: maxFileBytes + 64)
        try Data((#"{"endpoint":"https://api.example.com/v1/chat/completions","model":"m"}"# + padding).utf8).write(to: bigFile)
        try require((try? load(from: bigFile)) == nil, "reject oversized file")

        // 7. Reject invalid model (empty, control char, > 128 chars)
        let emptyModel = tempDir.appendingPathComponent("empty-model.json")
        try Data(#"{"endpoint":"https://api.example.com/v1/chat/completions","model":""}"#.utf8).write(to: emptyModel)
        try require((try? load(from: emptyModel)) == nil, "reject empty model")

        let ctrlModel = tempDir.appendingPathComponent("ctrl-model.json")
        try Data(#"{"endpoint":"https://api.example.com/v1/chat/completions","model":"bad\nmodel"}"#.utf8).write(to: ctrlModel)
        try require((try? load(from: ctrlModel)) == nil, "reject control char in model")

        let longModel = tempDir.appendingPathComponent("long-model.json")
        try Data(("{\"endpoint\":\"https://api.example.com/v1/chat/completions\",\"model\":\"" + String(repeating: "a", count: 129) + "\"}").utf8).write(to: longModel)
        try require((try? load(from: longModel)) == nil, "reject >128 char model")

        print("ProviderConfig verification passed")
    }
}
