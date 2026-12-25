// Sensitive-file detection. Only a category, a reason code and a confidence are kept: matched text is never stored or shown.
import Foundation

public struct SensitiveHit {
    public var category: String, rule: String, confidence: Double, reason = "", strong = true
    public var code: String {
        !reason.isEmpty ? reason : Sensitive.reasons[rule] ?? (rule.hasPrefix("name-") || rule.hasPrefix("ext-") ? "filename_only" : rule)
    }
    func weak(_ r: String = "") -> SensitiveHit { SensitiveHit(category: category, rule: rule, confidence: confidence, reason: r.isEmpty ? code : r, strong: false) }
    public var why: String { "sensitive (\(category)): reason \(code) (\(strong ? "strong" : "weak")), confidence \(fixed(confidence, 2)); matched text is never shown" }
}

public enum Sensitive {
    public static let folder = "_Sensitive_Data"
    public static let categories = ["Keys", "Credentials", "Identity", "Financial", "Medical", "Other"]
    static let window = 256 * 1024
    static let aiExt: Set = ["pdf", "doc", "docx", "txt", "md", "rtf", "odt", "csv", "xls", "xlsx", "json", "xml", "html", "htm", "eml"]
    static let reasons = [
        "pem-private": "pem_private_key", "openssh-private": "openssh_private_key", "pgp-private": "pgp_private_key", "putty-private": "putty_private_key",
        "certificate": "certificate", "keepass-db": "keepass_db", "keychain-db": "keychain_db", "java-keystore": "java_keystore", "pkcs12": "pkcs12_container",
        "aws-access-key": "aws_access_key", "aws-secret": "aws_secret_key", "gcp-service-account": "gcp_service_account", "google-api-key": "google_api_key",
        "github-token": "github_token", "github-pat": "github_token", "slack-token": "slack_token", "slack-webhook": "slack_webhook", "openai-key": "openai_key",
        "stripe-key": "stripe_key", "netrc-password": "netrc_password", "git-credentials": "git_credentials_url", "pgpass-entry": "pgpass_entry",
        "htpasswd-hash": "htpasswd_hash", "oauth-client-secret": "oauth_client_secret", "docker-auth": "docker_auth", "secret-assignment": "keyword_kv",
        "us-ssn": "ssn_valid", "luhn-card": "luhn_card", "bank-routing-account": "routing_account", "form-w2": "tax_form", "form-1040": "tax_form",
        "form-1099": "tax_form", "passport": "passport_doc", "driver-licence": "licence_doc", "medical-record": "medical_record",
        "local-classifier": "ai_classifier", "identical-copy": "identical_copy",
    ]
    static func best(_ hits: [SensitiveHit]) -> SensitiveHit? {
        hits.min { a, b in
            if a.strong != b.strong { return a.strong }
            let fa = a.code == "filename_only", fb = b.code == "filename_only"
            if fa != fb { return !fa }
            let ca = pyRound(a.confidence, 2), cb = pyRound(b.confidence, 2)
            if ca != cb { return ca > cb }
            let pa = categories.firstIndex(of: a.category) ?? 99, pb = categories.firstIndex(of: b.category) ?? 99
            return pa != pb ? pa < pb : cpLess(a.rule, b.rule)
        }
    }
    private static func set(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    // MARK: names
    static let keyExt = set("p12 pfx kdbx kdb keychain keychain-db jks keystore ppk p8"), certExt = set("pem crt cer der key asc")
    static let sshName = Rx(#"^id_(rsa|dsa|ecdsa|ed25519)(_sk)?([._-][\w.-]*)?$"#, Rx.i)
    static let credNames: [String: Double] = [".netrc": 0.95, "_netrc": 0.95, ".pgpass": 0.95, ".git-credentials": 0.95, ".pypirc": 0.8, ".htpasswd": 0.9, "credentials.json": 0.85, "client_secret.json": 0.9, "secrets.json": 0.75, "secrets.yaml": 0.75, "secrets.yml": 0.75, ".dockercfg": 0.8, "keystore.properties": 0.7]
    static let env = Rx(#"^\.env(\.[\w-]+)?$"#, Rx.i), envSafe = Rx(#"\.(example|sample|template|dist|defaults?|tpl)$"#, Rx.i)
    static let nameRules: [(String, String, Rx)] = [
        ("Identity", "name-passport", Rx(#"(?<![a-z])passports?(?![a-z])"#, Rx.i)),
        ("Identity", "name-licence", Rx(#"driver'?s?[ _-]*licen[cs]e|(?<![a-z])dl[ _-]?scan(?![a-z])"#, Rx.i)),
        ("Identity", "name-ssn", Rx(#"social[ _-]*security[ _-]*card|(?<![a-z])ssn(?![a-z])"#, Rx.i)),
        ("Financial", "name-taxform", Rx(#"(?<![a-z0-9])(w-?2|1099(-[a-z]{1,4})?|1040(-?[a-z]{1,3})?)(?![a-z0-9])"#, Rx.i)),
    ]
    static let taxCtx = Rx(#"(?<![a-z])(tax|irs|form|return|wages?)(?![a-z])|(?<!\d)(19|20)\d\d(?!\d)"#, Rx.i)
    static func extOf(_ low: String) -> String { low.lstrip(".").contains(".") ? low.rpart(".").tail : "" }
    static func nameHits(_ name: String) -> [SensitiveHit] {
        let low = name.lowercased(), ext = extOf(low)
        var out: [(String, String, Double)] = []
        if keyExt.contains(ext) { out.append(("Keys", "ext-\(ext)", 0.9)) }
        if sshName.match(name) != nil, !low.hasSuffix(".pub") { out.append(("Keys", "ssh-key-name", 0.85)) }
        if let c = credNames[low] { out.append(("Credentials", "cred-file", c)) }
        if env.match(name) != nil, !envSafe.test(name) { out.append(("Credentials", "dotenv", 0.85)) }
        if ext == "json", ["service-account", "service_account", "client_secret"].contains(where: { low.hasPrefix($0) }) { out.append(("Credentials", "cloud-cred-file", 0.75)) }
        let stem = ext.isEmpty ? low : low.rpart(".").head
        for (cat, rule, rx) in nameRules where rx.test(stem) && (rule != "name-taxform" || taxCtx.test(rx.sub(stem, " "))) { out.append((cat, rule, 0.6)) }
        return out.map { SensitiveHit(category: $0.0, rule: $0.1, confidence: $0.2, reason: "filename_only", strong: false) }
    }

    // MARK: context
    static let vendorDirs = set("node_modules .venv venv site-packages dist-packages .git .hg .svn __pycache__ bower_components jspm_packages vendor .tox .mypy_cache .pytest_cache .ruff_cache Pods .gradle .cargo .npm .yarn DerivedData .terraform .bundle .dirlume")
    static let lockNames = set("package-lock.json npm-shrinkwrap.json yarn.lock pnpm-lock.yaml poetry.lock pipfile.lock cargo.lock gemfile.lock composer.lock go.sum uv.lock packages.lock.json mix.lock flake.lock podfile.lock")
    static let minified = Rx(#"\.(min\.(js|mjs|css)|bundle\.js|chunk\.js|map)$"#, Rx.i)
    static let configExt = set("json jsonc json5 yaml yml toml ini cfg conf config properties xml plist env npmrc yarnrc editorconfig tfvars service desktop reg gradle xcconfig pbxproj csproj sln iml")
    static let codeExt = set("py pyw pyi ipynb js mjs cjs ts tsx jsx java kt kts scala go rb php c h cc cpp cxx hpp cs swift m mm rs sh bash zsh fish ps1 psm1 bat cmd sql r pl pm lua dart vue svelte html htm css scss sass less tf hcl groovy mk cmake ex exs erl hs clj jl nim zig vb vbs asm coffee elm ml fs gd applescript awk sed patch diff")
    static let codeNames = set("makefile dockerfile vagrantfile rakefile gemfile podfile jenkinsfile procfile brewfile cmakelists.txt docker-compose.yml docker-compose.yaml")
    static let exampleDirs = set("test tests __tests__ spec specs fixtures fixture testdata test_data examples example samples sample docs doc documentation mocks mock __mocks__ demo demos stubs")
    static let exampleDirsNotes = set("tests __tests__ fixtures testdata test_data examples __mocks__ stubs")
    static let exampleName = Rx(#"example|sample|template|dummy|fake|mock|fixture|placeholder|(^|[._-])(tests?|spec)([._-]|$)|^(readme|changelog|license|contributing|history|news)\b"#, Rx.i)
    static func kind(_ name: String) -> String {
        let low = name.lowercased(), ext = extOf(low)
        if codeNames.contains(low) || codeExt.contains(ext) { return "code" }
        if configExt.contains(ext) || env.match(name) != nil || (low.hasPrefix(".") && ext.isEmpty) || low.hasSuffix("rc") { return "config" }
        return "doc"
    }
    static func context(_ name: String, _ rel: String = "") -> String {
        let low = name.lowercased(), parts = rel.split(separator: "/").dropLast().map(String.init)
        if parts.contains(where: vendorDirs.contains) || lockNames.contains(low) || minified.test(low) { return "skip" }
        let k = kind(name)
        if k != "doc" || low.hasSuffix(".txt") || low.hasSuffix(".md") || low.hasSuffix(".markdown") {
            let stem = low.lstrip(".").contains(".") ? low.rpart(".").head : low
            let dirs = k != "doc" ? exampleDirs : exampleDirsNotes
            if parts.contains(where: { dirs.contains($0.lowercased()) }) || exampleName.test(stem) || envSafe.test(low) { return "example" }
        }
        return ""
    }

    // MARK: contents
    static let pemPriv = Rx("-----BEGIN ((?:RSA |EC |DSA |ENCRYPTED |OPENSSH )?)PRIVATE KEY-----") // gitleaks:allow (a pattern, not a key)
    static let pemBlock = Rx(#"-----BEGIN ((?:RSA |EC |DSA |ENCRYPTED |OPENSSH )?)PRIVATE KEY-----[ \t]*\r?\n(?:[A-Za-z-]+:[^\n]*\r?\n)*(?:\r?\n)?((?:[A-Za-z0-9+/=]{16,}[ \t]*\r?\n){2,})-----END \1PRIVATE KEY-----"#) // gitleaks:allow (a pattern, not a key)
    static let pgpBlock = Rx(#"-----BEGIN PGP PRIVATE KEY BLOCK-----[ \t]*\r?\n(?:[A-Za-z-]+:[^\n]*\r?\n)*\r?\n((?:[A-Za-z0-9+/=]{16,}[ \t]*\r?\n){2,})"#) // gitleaks:allow (a pattern, not a key)
    static let putty = Rx(#"^PuTTY-User-Key-File-\d"#, .anchorsMatchLines), puttyPriv = Rx(#"^Private-Lines: *\d+\r?\n[A-Za-z0-9+/=]{16,}"#, .anchorsMatchLines)
    static let tokens: [(String, Rx, Double, Double)] = [
        ("aws-access-key", Rx(#"(?<![A-Z0-9])(?:AKIA|ASIA)([0-9A-Z]{16})(?![A-Z0-9])"#), 0.9, 3.0),
        ("aws-secret", Rx(#"(?i)aws_?secret_?access_?key\s*[=:]\s*["']?([A-Za-z0-9/+=]{40})(?![A-Za-z0-9/+=])"#), 0.95, 4.0),
        ("google-api-key", Rx(#"(?<![\w-])AIza([0-9A-Za-z_\-]{35})(?![\w-])"#), 0.85, 3.8),
        ("github-token", Rx(#"(?<![A-Za-z0-9_])gh[pousr]_([A-Za-z0-9]{36,255})(?![A-Za-z0-9_])"#), 0.95, 4.0),
        ("github-pat", Rx(#"(?<![A-Za-z0-9_])github_pat_([A-Za-z0-9_]{60,255})"#), 0.95, 4.0),
        ("slack-token", Rx(#"(?<![A-Za-z0-9])xox[baprse]-([A-Za-z0-9-]{20,250})"#), 0.9, 3.5),
        ("slack-webhook", Rx(#"hooks\.slack\.com/services/T[A-Z0-9]{6,}/B[A-Z0-9]{6,}/([A-Za-z0-9]{16,})"#), 0.9, 3.5),
        ("openai-key", Rx(#"(?<![A-Za-z0-9_-])sk-(?:proj-|svcacct-|ant-(?:api\d\d-)?)?([A-Za-z0-9_\-]{32,})(?![A-Za-z0-9_-])"#), 0.85, 4.0),
        ("stripe-key", Rx(#"(?<![A-Za-z0-9])[sr]k_live_([0-9A-Za-z]{20,})"#), 0.95, 3.8),
    ]
    static let gcp = Rx(#""type"\s*:\s*"service_account"[\s\S]{0,4000}"private_key"\s*:\s*"-----BEGIN PRIVATE KEY-----(?:\\n)?([A-Za-z0-9+/=\\n]{200,})"#)
    static let assign = Rx(#"(?im)^[ \t]*(?:export[ \t]+|set[ \t]+)?["']?[A-Za-z0-9_.\- ]{0,30}?(password|passwd|pwd|passphrase|secret|api[_-]?key|apikey|access[_-]?token|auth[_-]?token|client[_-]?secret|private[_-]?key|bearer)["']?[ \t]*[:=][ \t]*["']?([^\s"'#,;]{8,})"#)
    static let placeholder = Rx(#"^(?:\$\{?|<|\{\{|%\(|\*{3,}|x{3,}|\.{3}|#\{)|change.?me|your[_-]|example|placeholder|dummy|redacted|sample|test|fake|secret|password|passw|todo|fixme|replace|insert|enter|default|^(?:none|null|nil|true|false|undefined|string|required|optional|env|os\.environ)$|getenv|environ|process\.env|\(|\)|\[|\]|\{|\}|=>|->"#, Rx.i)
    static let ident = Rx(#"^(?:[a-z_][a-z0-9_]*|[A-Z_][A-Z0-9_]*|[a-z]+(?:[A-Z][a-z0-9]+)+)$"#)
    static let netrc = Rx(#"(?m)\bmachine\s+\S+[\s\S]{0,300}?\bpassword\s+(\S{6,})"#), gitCred = Rx(#"https?://[^\s:/@]+:([^\s@/]{8,})@[\w.-]+"#)
    static let pgpass = Rx(#"(?m)^[^#\s:][^:\n]*:[^:\n]*:[^:\n]*:[^:\n]+:([^:\n]{6,})$"#)
    static let htpasswd = Rx(#"(?m)^[^:#\s]+:(\$apr1\$|\$2[aby]\$|\{SHA\}|\$[56]\$)[./A-Za-z0-9$=+]{20,}$"#)
    static let clientSecret = Rx(#""client_secret"\s*:\s*"([A-Za-z0-9_\-]{20,})""#), dockerAuth = Rx(#""auth"\s*:\s*"([A-Za-z0-9+/=]{20,})""#)
    static let ssn = Rx(#"(?<![\d-])(\d{3})([- ])(\d{2})\2(\d{4})(?![\d-])"#), ssnCtx = Rx(#"(?i)\b(ssn|social\s+security|soc\.?\s*sec|ss#|taxpayer\s+id|tin)\b"#)
    static let card = Rx(#"(?<![\d-])(\d(?:[ -]?\d){12,18})(?![\d-])"#)
    static let cardCtx = Rx(#"(?i)(card|visa|master\s?card|amex|american\s+express|discover|cvv|cvc|exp(?:iry|iration)?\b|credit|debit)"#)
    static let testCards = set("4111111111111111 4242424242424242 4012888888881881 5555555555554444 5105105105105100 378282246310005 371449635398431 6011111111111117 6011000990139424 3530111333300000 3566002020360505 30569309025904 38520000023237 4000056655665556 5200828282828210 2223003122003222 4000000000000002 4222222222222 4000000000000077 4000000000009995 5454545454545454 4917610000000000 6011000000000004")
    static let routing = Rx(#"(?<!\d)(\d{9})(?!\d)"#), routingCtx = Rx(#"(?i)\b(routing|aba|rtn|transit)\b"#), accountCtx = Rx(#"(?i)\b(account|acct|a/c)\b[^\n\d]{0,20}\d{4,17}"#)
    static let forms: [(String, String, Rx, Rx, Double)] = [
        ("Financial", "form-w2", Rx(#"(?i)\bW-?2\b"#), Rx(#"(?i)wage\s+and\s+tax\s+statement"#), 0.85),
        ("Financial", "form-1040", Rx(#"(?i)\bform\s+1040"#), Rx(#"(?i)individual\s+income\s+tax\s+return"#), 0.85),
        ("Financial", "form-1099", Rx(#"(?i)\b(form\s+)?1099(-[A-Z]{1,4})?\b"#), Rx(#"(?i)\bpayer'?s?\b[\s\S]{0,600}\brecipient'?s?\b|\brecipient'?s?\b[\s\S]{0,600}\bpayer'?s?\b"#), 0.8),
        ("Identity", "passport", Rx(#"(?i)\bpassport\b"#), Rx(#"(?i)passport\s*(?:no|number|#)\.?\s*[:#]?\s*[A-Z0-9]{6,9}\b|P<[A-Z]{3}[A-Z<]{5,}"#), 0.85),
        ("Identity", "driver-licence", Rx(#"(?i)driver'?s?\s+licen[cs]e"#), Rx(#"(?i)(?:licen[cs]e|\bDL)\s*(?:no|number|#)\.?\s*[:#]?\s*[A-Z0-9-]{5,}|\b(?:DOB|date\s+of\s+birth)\b"#), 0.8),
    ]
    static let med = [Rx(#"(?i)\bpatient\b"#), Rx(#"(?i)\b(date\s+of\s+birth|DOB)\b"#), Rx(#"(?i)\b(diagnos[ie]s|MRN|medical\s+record\s+(no|number)|ICD-?10|prescri(bed|ption))\b"#)]
    static let docOnly = set("secret-assignment git-credentials form-w2 form-1040 form-1099 passport driver-licence medical-record")

    static func entropy(_ s: String) -> Double {
        var c: [Unicode.Scalar: Int] = [:]
        for u in s.unicodeScalars { c[u, default: 0] += 1 }
        let n = Double(s.clen)
        return n == 0 ? 0 : -c.values.reduce(0.0) { $0 + Double($1) / n * log2(Double($1) / n) }
    }
    static func looksRandom(_ v: String, _ bits: Double) -> Bool {
        let low = v.lowercased(), n = v.clen
        if low.contains("example") || low.contains("xxxx") || (low.contains("abcdef") && Set(low).count < 12) { return false }
        if n < 30, v.contains("0000000") || v.contains("1234567") { return false }
        return Set(v).count >= max(4, n / 5) && entropy(v) >= bits
    }
    private static let classes = [Rx("[a-z]"), Rx("[A-Z]"), Rx(#"\d"#), Rx("[^A-Za-z0-9]")]
    static func plausibleSecret(_ val: String) -> Bool {
        let v = val.trimmed.strip("\"'" + "\u{60}")
        if v.clen < 8 || placeholder.test(v) || ident.match(v) != nil || v.hasPrefix("/") || v.hasPrefix("http") || v.hasPrefix("~") || v.hasPrefix(".") { return false }
        if v.filter({ $0 != "." && $0 != "-" }).isDigits, v.clen < 10 { return false }
        return classes.filter { $0.test(v) }.count >= 2 && entropy(v) >= 3 && Set(v).count >= 6
    }
    static func luhn(_ d: [Int]) -> Bool {
        d.reversed().enumerated().reduce(0) { t, x in let v = x.offset % 2 == 1 ? x.element * 2 : x.element; return t + (v > 9 ? v - 9 : v) } % 10 == 0
    }
    static func isCard(_ raw: String) -> Bool {
        let seps = Set(raw.filter { !("0"..."9").contains($0) })
        if seps.count > 1 { return false }
        let ds = raw.filter { ("0"..."9").contains($0) }, d = ds.map { Int(String($0))! }, n = d.count
        if let s = seps.first {
            let g = raw.split(separator: s, omittingEmptySubsequences: false).map(\.count)
            if !g.dropLast().allSatisfy({ $0 == 4 }) && g != [4, 6, 5] && g != [4, 6, 4] { return false }
        }
        guard (13...19).contains(n), Set(d).count > 1 else { return false }
        let two = d[0] * 10 + d[1], three = two * 10 + d[2], four = three * 10 + d[3]
        let iin: Bool
        if d[0] == 4 { iin = [13, 16, 19].contains(n) } else if (51...55).contains(two) || (2221...2720).contains(four) { iin = n == 16 } else if two == 34 || two == 37 { iin = n == 15 } else if four == 6011 || two == 65 || (644...649).contains(three) || (3528...3589).contains(four) { iin = n >= 16 } else if (300...305).contains(three) || two == 36 || two == 38 { iin = n == 14 || n == 16 } else { iin = false }
        return iin && luhn(d)
    }
    static func routingOK(_ s: String) -> Bool {
        let d = s.compactMap { $0.wholeNumberValue }
        guard d.count == 9, Set(d).count > 1 else { return false }
        let p = d[0] * 10 + d[1]
        return ((0...12).contains(p) || (21...32).contains(p) || (61...72).contains(p) || p == 80) && zip(d, [3, 7, 1, 3, 7, 1, 3, 7, 1]).reduce(0) { $0 + $1.0 * $1.1 } % 10 == 0
    }
    private static func around(_ t: NSString, _ m: RxMatch, _ pad: Int) -> String {
        let a = max(0, m.start - pad), b = min(t.length, m.end + pad)
        return t.substring(with: NSRange(location: a, length: b - a))
    }
    static func textHits(_ text: String, _ name: String = "") -> [SensitiveHit] {
        var out: [SensitiveHit] = []
        let low = name.lowercased(), ns = text as NSString
        func h(_ c: String, _ r: String, _ conf: Double, strong: Bool = true) { out.append(SensitiveHit(category: c, rule: r, confidence: conf, reason: reasons[r] ?? r, strong: strong)) }
        for (rule, rx, conf, bits) in tokens {
            for m in rx.all(text) {
                let body = m[1]!
                if rule == "openai-key", !Rx(#"\d"#).test(body) || !Rx("[A-Za-z]{3}").test(body) { continue }
                if looksRandom(body, bits) { h("Credentials", rule, conf); break }
            }
        }
        if let m = gcp.search(text), looksRandom(m[1]!.replacingOccurrences(of: "\\n", with: ""), 4.5) { h("Credentials", "gcp-service-account", 0.95) }
        if low == ".netrc" || low == "_netrc", let m = netrc.search(text), plausibleSecret(m[1]!) { h("Credentials", "netrc-password", 0.95) }
        if low == ".pgpass", pgpass.all(text).contains(where: { plausibleSecret($0[1]!) }) { h("Credentials", "pgpass-entry", 0.95) }
        if low == ".htpasswd", htpasswd.test(text) { h("Credentials", "htpasswd-hash", 0.9) }
        if low == "credentials.json" || low.hasPrefix("client_secret"), let m = clientSecret.search(text), looksRandom(m[1]!, 3.5) { h("Credentials", "oauth-client-secret", 0.9) }
        if low == ".dockercfg" || low == "config.json", let m = dockerAuth.search(text), looksRandom(m[1]!, 3.5) { h("Credentials", "docker-auth", 0.85) }
        if gitCred.all(text).contains(where: { plausibleSecret($0[1]!) }) { h("Credentials", "git-credentials", low == ".git-credentials" ? 0.9 : 0.8) }
        if assign.all(text).contains(where: { plausibleSecret($0[2]!) }) { h("Credentials", "secret-assignment", 0.75) }
        var valid = 0, ctxAny = false
        for m in ssn.all(text) {
            let a = Int(m[1]!)!, g = m[3]!, s = m[4]!
            if a == 0 || a == 666 || a >= 900 || g == "00" || s == "0000" || ["078-05-1120", "219-09-9999", "123-45-6789"].contains("\(m[1]!)-\(g)-\(s)") { continue }
            let ctx = ssnCtx.test(around(ns, m, 40))
            let datey = (1...12).contains(Int(g)!) && (1900...2099).contains(Int(s)!)
            if !ctx, datey || m[2] == " " { continue }
            valid += 1; ctxAny = ctxAny || ctx
        }
        if valid > 0 { ctxAny ? h("Identity", "us-ssn", 0.95) : h("Identity", "us-ssn", valid >= 2 ? 0.75 : 0.6, strong: false) }
        var weakCard = false
        for m in card.all(text) where isCard(m[1]!) && !testCards.contains(m[1]!.filter { ("0"..."9").contains($0) }) {
            if cardCtx.test(around(ns, m, 60)) { h("Financial", "luhn-card", 0.9); weakCard = false; break }
            weakCard = true
        }
        if weakCard { h("Financial", "luhn-card", 0.7, strong: false) }
        for m in routing.all(text) where routingOK(m[1]!) && routingCtx.test(around(ns, m, 80)) && accountCtx.test(around(ns, m, 160)) { h("Financial", "bank-routing-account", 0.85); break }
        for (cat, rule, a, b, conf) in forms where a.test(text) && b.test(text) { h(cat, rule, conf) }
        if med.allSatisfy({ $0.test(text) }) { h("Medical", "medical-record", 0.7) }
        return out
    }
    private static let space = Rx(#"\s"#)
    static func binaryHits(_ head: Data, _ ext: String) -> [SensitiveHit] {
        var out: [SensitiveHit] = []
        func h(_ r: String, _ conf: Double, _ reason: String = "", strong: Bool = true) { out.append(SensitiveHit(category: "Keys", rule: r, confidence: conf, reason: reason.isEmpty ? reasons[r]! : reason, strong: strong)) }
        func dense(_ b: String) -> Bool { let c = space.sub(b, ""); return c.count >= 120 && entropy(c) >= 4.5 }
        if head.range(of: Data("PRIVATE KEY".utf8)) != nil || head.range(of: Data("PuTTY".utf8)) != nil {
            let t = String(data: head, encoding: .isoLatin1) ?? ""
            if let m = pemBlock.all(t).first(where: { dense($0[2]!) }) { h("pem-private", 0.99, m[1] == "OPENSSH " ? "openssh_private_key" : "pem_private_key") } else if pemPriv.test(t) { h("pem-private", 0.7, "pem_header_only", strong: false) }
            if let m = pgpBlock.search(t), dense(m[1]!) { h("pgp-private", 0.99) } else if t.contains("-----BEGIN PGP PRIVATE KEY BLOCK-----") { h("pgp-private", 0.7, "pgp_header_only", strong: false) }
            if putty.test(t) { puttyPriv.test(t) ? h("putty-private", 0.95) : h("putty-private", 0.6, "putty_header_only", strong: false) }
        }
        let b = [UInt8](head.prefix(4))
        if ext == "kdbx" || ext == "kdb", b == [0x03, 0xd9, 0xa2, 0x9a] { h("keepass-db", 0.95) }
        if ext == "keychain" || ext == "keychain-db", b == Array("kych".utf8) { h("keychain-db", 0.95) }
        if ext == "jks" || ext == "keystore", b == [0xfe, 0xed, 0xfe, 0xed] || b == [0xce, 0xce, 0xce, 0xce] { h("java-keystore", 0.9) }
        if ext == "p12" || ext == "pfx", head.count > 64, b[0] == 0x30, [0x80, 0x82, 0x83, 0x84].contains(b[1]) { h("pkcs12", 0.9) }
        if out.isEmpty, certExt.contains(ext), head.range(of: Data("-----BEGIN CERTIFICATE-----".utf8)) != nil { h("certificate", 0.6, strong: false) }
        return out
    }
    static func contextualize(_ hits: [SensitiveHit], _ name: String, _ rel: String, inProject: Bool = false) -> [SensitiveHit] {
        if inProject { return hits.map { $0.weak("in_project") } }
        switch context(name, rel) {
        case "skip": return []
        case "example": return hits.map { $0.weak("example_or_test") }
        default: return kind(name) == "doc" ? hits : hits.map { $0.strong && docOnly.contains($0.rule) ? $0.weak() : $0 }
        }
    }
    private static let binaryMagic: [[UInt8]] = [Array("%PDF".utf8), [0x50, 0x4b, 3, 4], [0x89, 0x50, 0x4e, 0x47], [0xff, 0xd8, 0xff], Array("GIF8".utf8), [0xd0, 0xcf, 0x11, 0xe0]]
    /// The best hit for one file, or nil. Never returns the matched text.
    public static func detect(_ path: String, name: String, rel: String = "", inProject: Bool = false) -> SensitiveHit? {
        if !inProject, context(name, rel) == "skip" { return nil }
        guard let st = FS.lstat(path), st.isFile, Scanner.placeholder(name, st).isEmpty else { return nil }
        let ext = extOf(name.lowercased())
        var hits = nameHits(name)
        let head = st.size > 0 ? FS.read(path, limit: window) ?? Data() : Data()
        if ext == "key", head.starts(with: Array("PK".utf8)) { hits.removeAll { $0.rule == "ext-key" } }
        if sshName.match(name) != nil {
            let t = String(decoding: head.prefix(400), as: UTF8.self).trimmed
            if t.hasPrefix("ssh-") || t.hasPrefix("ecdsa-") || t.cprefix(200).contains("PUBLIC KEY") { hits.removeAll { $0.rule == "ssh-key-name" } }
        }
        hits += binaryHits(head, ext)
        if !head.isEmpty, !head.prefix(8192).contains(0), !binaryMagic.contains(where: { head.starts(with: $0) }) {
            let bom = head.starts(with: [0xff, 0xfe]) || head.starts(with: [0xfe, 0xff])
            let text = String(data: head, encoding: .utf8) ?? (bom ? String(data: head, encoding: .utf16) : nil) ?? String(data: head, encoding: .isoLatin1) ?? ""
            hits += textHits(text, name)
        }
        return best(contextualize(hits.filter { $0.confidence > 0 }, name, rel, inProject: inProject))
    }
    static let aiSystem = "You check whether a document holds sensitive personal data. Reply with JSON only: {\"category\": \"none|Identity|Financial|Medical|Credentials|Other\", \"confidence\": 0.0-1.0}. Identity: passport, ID card, driver licence, birth certificate, social security. Financial: tax forms, bank or card statements, payslips, account numbers. Medical: health records, diagnoses, prescriptions, lab results, insurance claims. Credentials: passwords, keys, tokens. Other: other private personal data. Ordinary documents, articles, manuals and books are none."
    static func classify(_ text: String, _ server: ModelServer, _ model: String) throws -> SensitiveHit? {
        let reply = try server.chat(model: model, system: aiSystem, user: text.cprefix(1500), json: true, maxTokens: 40, temperature: 0)
        guard let row = try? JSON.extract(reply) else { return nil }
        let cat = row["category"].text.trimmed.pyTitle, conf = max(0, min(1, row["confidence"].num ?? 0))
        guard categories.contains(cat), cat != "Keys" else { return nil }
        return SensitiveHit(category: cat, rule: "local-classifier", confidence: pyRound(min(conf, 0.85), 2), reason: "ai_classifier")
    }
}
