import Foundation

/// A known development folder. A path here is a hint about where to look, never permission to delete.
struct KnownFolder: Sendable {
    let name: String
    let paths: [String]
    let group: ItemGroup
    let safety: Safety
    let inside: String
    let consequence: String

    init(_ name: String, _ paths: [String], _ group: ItemGroup, _ safety: Safety, _ inside: String, _ consequence: String) {
        self.name = name; self.paths = paths; self.group = group
        self.safety = safety; self.inside = inside; self.consequence = consequence
    }
}

enum Catalog {
    static let packageCaches: [KnownFolder] = [
        .init("npm", ["~/.npm/_cacache"], .packageCaches, .rebuilds, "Downloaded packages", "Downloads again on the next install"),
        .init("npx", ["~/.npm/_npx"], .packageCaches, .rebuilds, "Tools run with npx", "Downloads again the next time you use npx"),
        .init("pnpm", ["~/Library/pnpm/store", "~/.local/share/pnpm/store", "~/.pnpm-store", "~/Library/Caches/pnpm"], .packageCaches, .rebuilds, "Shared package store", "Projects keep working. New installs download again"),
        .init("Yarn", ["~/Library/Caches/Yarn", "~/.yarn/berry/cache"], .packageCaches, .rebuilds, "Downloaded packages", "Downloads again on the next install"),
        .init("Bun", ["~/.bun/install/cache"], .packageCaches, .rebuilds, "Downloaded packages", "Downloads again on the next install"),
        .init("Corepack", ["~/.cache/node/corepack"], .packageCaches, .rebuilds, "Package manager versions", "Downloads again when a project needs it"),
        .init("Playwright browsers", ["~/Library/Caches/ms-playwright"], .packageCaches, .rebuilds, "Test browsers", "Run npx playwright install"),
        .init("Puppeteer browsers", ["~/.cache/puppeteer"], .packageCaches, .rebuilds, "Test browsers", "Downloads again on the next install"),
        .init("Cypress", ["~/Library/Caches/Cypress"], .packageCaches, .rebuilds, "Test runner", "Run npx cypress install"),
        .init("Electron", ["~/Library/Caches/electron", "~/Library/Caches/electron-builder"], .packageCaches, .rebuilds, "Electron downloads", "Downloads again on the next build"),
        .init("node-gyp", ["~/Library/Caches/node-gyp"], .packageCaches, .rebuilds, "Node headers", "Downloads again on the next native build"),
        .init("TypeScript", ["~/Library/Caches/typescript"], .packageCaches, .rebuilds, "Editor type definitions", "Your editor downloads it again"),
        .init("Deno", ["~/Library/Caches/deno"], .packageCaches, .rebuilds, "Downloaded modules", "Downloads again on the next run"),
    ]

    static let docker = KnownFolder("Docker", ["~/Library/Containers/com.docker.docker"], .containers, .yours, "Images, build cache and volumes", "Volumes can hold local databases. Open Docker and check them first.")

    static let tools: [KnownFolder] = [
        docker,
        .init("OrbStack", ["~/Library/Group Containers/HUAQ24HBR6.dev.orbstack"], .containers, .yours, "Containers and Linux machines", "Holds your containers and volumes. Manage it in OrbStack."),
        .init("Colima", ["~/.colima", "~/.lima"], .containers, .yours, "Virtual machine disks", "Holds your containers and volumes"),

        .init("Gradle", ["~/.gradle"], .toolCaches, .rebuilds, "Android dependencies and build cache", "Downloads again on the next Android build"),
        .init("Maven", ["~/.m2/repository"], .toolCaches, .rebuilds, "Java dependencies", "Downloads again. Locally installed artifacts do not"),
        .init("CocoaPods", ["~/Library/Caches/CocoaPods", "~/.cocoapods"], .toolCaches, .rebuilds, "Downloaded pods and specs", "Downloads again on the next pod install"),
        .init("Swift packages", ["~/Library/Caches/org.swift.swiftpm"], .toolCaches, .rebuilds, "Downloaded Swift packages", "Downloads again when Xcode resolves packages"),
        .init("Carthage", ["~/Library/Caches/org.carthage.CarthageKit"], .toolCaches, .rebuilds, "Downloaded frameworks", "Downloads again on the next update"),
        .init("Homebrew downloads", ["~/Library/Caches/Homebrew"], .toolCaches, .rebuilds, "Old installers and bottles", "Your installed apps keep working"),
        .init("pip", ["~/Library/Caches/pip"], .toolCaches, .rebuilds, "Downloaded Python packages", "Downloads again on the next pip install"),
        .init("uv", ["~/.cache/uv"], .toolCaches, .rebuilds, "Downloaded Python packages", "Downloads again on the next uv sync"),
        .init("Poetry", ["~/Library/Caches/pypoetry"], .toolCaches, .yours, "Packages and virtual environments", "Projects may need poetry install again"),
        .init("Cargo", ["~/.cargo/registry", "~/.cargo/git"], .toolCaches, .rebuilds, "Rust crates and their source", "Downloads again on the next cargo build"),
        .init("Go modules", ["~/go/pkg/mod", "~/Library/Caches/go-build"], .toolCaches, .rebuilds, "Modules and build cache", "Downloads again on the next go build"),
        .init("Dart and Flutter", ["~/.pub-cache"], .toolCaches, .rebuilds, "Downloaded packages", "Run flutter pub get"),
        .init("JetBrains caches", ["~/Library/Caches/JetBrains"], .toolCaches, .rebuilds, "Project indexes", "Your IDE indexes projects again"),
        .init("Xcode downloads", ["~/Library/Developer/DVTDownloads", "~/Library/Caches/com.apple.dt.Xcode"], .toolCaches, .rebuilds, "Components and documentation", "Xcode downloads them again"),
        .init("Prisma engines", ["~/.cache/prisma"], .toolCaches, .rebuilds, "Database engine binaries", "Downloads again on the next generate"),

        .init("Android SDK", ["~/Library/Android/sdk"], .toolInstalls, .yours, "Platforms, build tools, NDKs", "Manage versions in Android Studio’s SDK Manager"),
        .init("Android emulators", ["~/.android/avd"], .toolInstalls, .yours, "Virtual devices and their app data", "Manage devices in Android Studio’s Device Manager"),
        .init("Homebrew packages", ["/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Cellar", "/usr/local/Caskroom"], .toolInstalls, .yours, "Installed command line tools", "Use brew list and brew uninstall"),
        .init("Rust toolchains", ["~/.rustup"], .toolInstalls, .yours, "Compilers and standard libraries", "Use rustup toolchain list"),
        .init("Python versions", ["~/.pyenv/versions", "~/.local/share/uv"], .toolInstalls, .yours, "Python installs", "Projects using them stop working"),
        .init("Conda", ["~/miniconda3", "~/anaconda3", "~/miniforge3", "/opt/miniconda3", "/opt/anaconda3"], .toolInstalls, .yours, "Environments and packages", "Your environments are stored here"),
        .init("Ruby versions", ["~/.rbenv/versions", "~/.rvm", "~/.gem"], .toolInstalls, .yours, "Ruby installs and gems", "Projects using them stop working"),
        .init("Global npm packages", ["/opt/homebrew/lib/node_modules", "/usr/local/lib/node_modules"], .toolInstalls, .yours, "Command line tools", "Use npm uninstall -g"),
        .init("VS Code extensions", ["~/.vscode/extensions"], .toolInstalls, .yours, "Installed extensions", "Manage them inside VS Code"),
        .init("Cursor extensions", ["~/.cursor/extensions"], .toolInstalls, .yours, "Installed extensions", "Manage them inside Cursor"),
        .init("XcodeBuildMCP", ["~/Library/Developer/XcodeBuildMCP"], .toolInstalls, .yours, "Workspaces and build output", "May hold builds you are using"),

        .init("Hugging Face models", ["~/.cache/huggingface"], .aiModels, .yours, "Models and datasets", "Downloads again, which can take hours"),
        .init("Ollama models", ["~/.ollama/models"], .aiModels, .yours, "Local language models", "Use ollama rm for one model"),
        .init("LM Studio models", ["~/.lmstudio/models", "~/.cache/lm-studio/models"], .aiModels, .yours, "Local language models", "Manage them inside LM Studio"),
        .init("Google AI Edge models", ["~/.ai-edge"], .aiModels, .yours, "On-device models", "Downloads again"),
        .init("Whisper models", ["~/.cache/whisper"], .aiModels, .yours, "Speech models", "Downloads again on next use"),
        .init("PyTorch models", ["~/.cache/torch"], .aiModels, .yours, "Model weights", "Downloads again on next use"),
    ]

    static func expand(_ path: String, home: String) -> String {
        path.hasPrefix("~/") ? home + path.dropFirst(1) : path
    }

    static func allPaths(home: String) -> [String] {
        (packageCaches + tools).flatMap(\.paths).map { expand($0, home: home) }
    }

    // MARK: Apps whose data outlives them

    struct AppData: Sendable { let name: String; let bundleIDs: [String]; let folders: [String] }

    static let apps: [AppData] = [
        .init(name: "Postman", bundleIDs: ["com.postmanlabs.mac"], folders: ["~/Library/Application Support/Postman", "~/Library/Caches/com.postmanlabs.mac"]),
        .init(name: "Insomnia", bundleIDs: ["com.insomnia.app"], folders: ["~/Library/Application Support/Insomnia"]),
        .init(name: "Atom", bundleIDs: ["com.github.atom"], folders: ["~/.atom", "~/Library/Application Support/Atom"]),
        .init(name: "VS Code", bundleIDs: ["com.microsoft.VSCode"], folders: ["~/Library/Application Support/Code"]),
        .init(name: "Cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"], folders: ["~/Library/Application Support/Cursor"]),
        .init(name: "Sublime Text", bundleIDs: ["com.sublimetext.4", "com.sublimetext.3"], folders: ["~/Library/Application Support/Sublime Text"]),
        .init(name: "GitHub Desktop", bundleIDs: ["com.github.GitHubClient"], folders: ["~/Library/Application Support/GitHub Desktop"]),
        .init(name: "TablePlus", bundleIDs: ["com.tinyapp.TablePlus"], folders: ["~/Library/Application Support/com.tinyapp.TablePlus"]),
        .init(name: "Figma", bundleIDs: ["com.figma.Desktop"], folders: ["~/Library/Application Support/Figma"]),
    ]

    static let androidStudioIDs = ["com.google.android.studio", "com.google.android.studio-EAP"]

    // MARK: Generated folders inside projects

    typealias Evidence = @Sendable (_ parent: String, _ folder: String) -> Bool

    struct BuildRule: Sendable {
        let folder: String
        let label: String
        let safety: Safety
        let consequence: String
        /// Checks the files around the folder: a name alone proves nothing.
        let evidence: Evidence
    }

    private static func beside(_ names: String...) -> Evidence {
        { parent, _ in names.contains { FileFacts.exists(parent + "/" + $0) } }
    }

    private static let gradleFiles = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
    private static let besideGradle: Evidence = { parent, _ in
        gradleFiles.contains { FileFacts.exists(parent + "/" + $0) }
    }

    static let buildRules: [String: [BuildRule]] = {
        let web = [".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".expo", ".angular"].map {
            BuildRule(folder: $0, label: "Web build", safety: .rebuilds, consequence: "Comes back on the next build", evidence: beside("package.json"))
        }
        let isVirtualEnv: Evidence = { _, folder in FileFacts.exists(folder + "/pyvenv.cfg") }
        let mixed = "May hold apps you exported. Check inside first"
        let rules = web + [
            BuildRule(folder: "Pods", label: "CocoaPods", safety: .rebuilds, consequence: "Run pod install", evidence: beside("Podfile")),
            BuildRule(folder: ".build", label: "Swift build", safety: .rebuilds, consequence: "Comes back on the next swift build", evidence: beside("Package.swift")),
            BuildRule(folder: "DerivedData", label: "Xcode build", safety: .rebuilds, consequence: "Xcode rebuilds it", evidence: { _, folder in FileFacts.exists(folder + "/Build") || FileFacts.exists(folder + "/ModuleCache.noindex") }),
            BuildRule(folder: "target", label: "Rust or Java build", safety: .yours, consequence: mixed, evidence: beside("Cargo.toml", "pom.xml")),
            BuildRule(folder: "build", label: "Flutter build", safety: .yours, consequence: mixed, evidence: beside("pubspec.yaml")),
            BuildRule(folder: "build", label: "Android build", safety: .yours, consequence: mixed, evidence: besideGradle),
            BuildRule(folder: "build", label: "iOS build", safety: .yours, consequence: mixed, evidence: beside("Podfile")),
            BuildRule(folder: ".gradle", label: "Gradle", safety: .rebuilds, consequence: "Comes back on the next build", evidence: besideGradle),
            BuildRule(folder: ".cxx", label: "Android native build", safety: .rebuilds, consequence: "Comes back on the next build", evidence: besideGradle),
            BuildRule(folder: ".dart_tool", label: "Dart build", safety: .rebuilds, consequence: "Run flutter pub get", evidence: beside("pubspec.yaml")),
            BuildRule(folder: ".venv", label: "Python environment", safety: .rebuilds, consequence: "Install the project’s requirements again", evidence: isVirtualEnv),
            BuildRule(folder: "venv", label: "Python environment", safety: .rebuilds, consequence: "Install the project’s requirements again", evidence: isVirtualEnv),
        ]
        return Dictionary(grouping: rules, by: \.folder)
    }()

    static func buildRule(parent: String, name: String) -> BuildRule? {
        buildRules[name]?.first { $0.evidence(parent, parent + "/" + name) }
    }
}
