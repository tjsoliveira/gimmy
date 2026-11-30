import Foundation

/// The installed build, from Info.plist. The CI writes the build number (the Build IPA run number on
/// GitHub Actions), the commit and when it was built, so the About screen can tell which build this is.
struct AppVersion: Equatable {
    /// "1.0".
    var version: String
    /// "58": the run number on GitHub Actions; "1" for a build made elsewhere.
    var build: String
    /// Short commit ("40c601d"); nil for a build made outside the CI.
    var commit: String?
    var builtAt: Date?

    init(version: String, build: String, commit: String? = nil, builtAt: Date? = nil) {
        self.version = version
        self.build = build
        self.commit = commit
        self.builtAt = builtAt
    }

    /// Reads the keys the build fills in; a placeholder left unfilled ("$(…)") or empty counts as missing.
    init(info: [String: Any]) {
        func value(_ key: String) -> String? {
            let raw = (info[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty || raw.contains("$(") ? nil : raw
        }
        self.init(
            version: value("CFBundleShortVersionString") ?? "—",
            build: value("CFBundleVersion") ?? "—",
            commit: value("GimmyCommit"),
            builtAt: value("GimmyBuiltAt").flatMap { ISO8601DateFormatter().date(from: $0) }
        )
    }

    static var current: AppVersion { AppVersion(info: Bundle.main.infoDictionary ?? [:]) }

    /// "1.0 (build 58)".
    var title: String { "\(version) (build \(build))" }

    /// "30/11/2026 às 16:10", São Paulo time.
    var builtText: String? {
        builtAt.map { Self.dateFormatter.string(from: $0) }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.timeZone = TimeZone(identifier: "America/Sao_Paulo")
        f.dateFormat = "dd/MM/yyyy 'às' HH:mm"
        return f
    }()
}
