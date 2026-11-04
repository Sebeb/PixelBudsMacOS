import AppKit
import Combine
import ExtensionRuntime
import HeadphoneCore
import SwiftUI

struct ProviderHostConfiguration {
    let root: URL
    let seedDirectory: URL
    let availableDirectories: [URL]
    let compatibility: HostCompatibility
    let trust: any BundleTrustVerifier

    static func bundled(_ bundle: Bundle = .main) -> Self {
        let resources = bundle.resourceURL ?? bundle.bundleURL.appendingPathComponent("Contents/Resources")
        let seeds = resources.appendingPathComponent("SeedExtensions")
        let development = bundle.object(forInfoDictionaryKey: "ManufacturerDevelopmentMode") as? Bool == true
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = support.appendingPathComponent("com.kshmlg.PixelBudsBar")
            .appendingPathComponent(development ? "ManufacturerExtensions-Development" : "ManufacturerExtensions")
        let directories = (bundle.object(forInfoDictionaryKey: "ManufacturerDevelopmentRoots") as? [String] ?? [])
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        let trust: any BundleTrustVerifier
        if development {
            trust = DeveloperFixtureTrust(allowedRoots: [root, seeds] + directories)
        } else {
            trust = ReleaseBundleTrust(
                approvedPublisherTeams: bundle.object(forInfoDictionaryKey: "ManufacturerPublisherTeams") as? [String: String] ?? [:],
                approvedExtensionPublishers: bundle.object(forInfoDictionaryKey: "ManufacturerExtensionPublishers") as? [String: String] ?? [:])
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        return Self(root: root, seedDirectory: seeds, availableDirectories: [seeds] + (development ? directories : []),
                    compatibility: HostCompatibility(version: .init(1, 0, 0),
                        osVersion: .init(os.majorVersion, os.minorVersion, os.patchVersion), architecture: architecture), trust: trust)
    }
}

/// Keeps package installation separate from opening a selected device session.
@MainActor
final class ExtensionHost: ObservableObject {
    @Published private(set) var management: ExtensionManagementModel?
    @Published private(set) var startupError: String?
    private var retryStartup: (() async -> Void)?
    private var storeURL: URL?
    private var catalogWindow: DeveloperDeviceCatalogWindowController?
    private var starting = false

    func start(model: BudsViewModel, configuration: ProviderHostConfiguration = .bundled(),
               healthCheck: ExtensionManager.HealthCheck? = nil) async {
        guard !starting, management == nil else { return }
        starting = true
        startupError = nil
        storeURL = configuration.root
        retryStartup = { [weak self, weak model] in
            guard let self, let model else { return }
            await self.start(model: model, configuration: configuration, healthCheck: healthCheck)
        }
        defer { starting = false }
        do {
            let manager = try ExtensionManager(root: configuration.root, compatibility: configuration.compatibility, trust: configuration.trust)
            var candidates: [AvailableProvider] = []
            var failures: [String] = []
            for directory in configuration.availableDirectories {
                let packages = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
                for package in packages.filter({ $0.pathExtension == "app" }).sorted(by: { $0.path < $1.path }) {
                    do {
                        let bundle = try await manager.validatePackage(from: package)
                        candidates.append(AvailableProvider(manifest: bundle.manifest, bundleURL: package))
                        let isSeed = directory.standardizedFileURL == configuration.seedDirectory.standardizedFileURL
                        if isSeed, await manager.shouldInstallSeed(bundle.manifest) {
                            _ = try await manager.install(from: package, healthCheck: healthCheck)
                        }
                    } catch { failures.append("\(package.deletingPathExtension().lastPathComponent): \(ExtensionManagementModel.message(for: error))") }
                }
            }
            let refresh: () async -> Void = { [weak model] in
                let inspections = await manager.inspections()
                let providers = inspections.compactMap { inspection -> InstalledProvider? in
                    guard inspection.record.enabled, !inspection.record.removed, let bundle = inspection.bundle else { return nil }
                    return InstalledProvider(manifest: bundle.manifest, executableURL: bundle.executableURL,
                                             resourcesURL: bundle.url.appendingPathComponent("Contents/Resources"))
                }
                model?.replaceProviders(providers)
            }
            let management = ExtensionManagementModel(manager: manager, compatibility: configuration.compatibility,
                available: candidates, healthCheck: healthCheck,
                prepareChange: { [weak model] id in await model?.prepareProviderChange(id) }, registryChanged: refresh)
            self.management = management
            await refresh()
            model.bootstrapBackgroundMonitoring()
            await management.reload()
            if !failures.isEmpty { startupError = failures.joined(separator: "\n") }
        } catch {
            startupError = ExtensionManagementModel.message(for: error)
            model.replaceProviders([])
        }
    }

    func retry() async { await retryStartup?() }

    func revealStore() {
        if let storeURL { NSWorkspace.shared.open(storeURL) }
    }

    func showCatalog() {
        guard let management else { return }
        if catalogWindow == nil { catalogWindow = DeveloperDeviceCatalogWindowController(model: management) }
        NSApp.activate(ignoringOtherApps: true)
        catalogWindow?.show()
    }
}

struct ExtensionSettingsPage: View {
    @ObservedObject var host: ExtensionHost
    var body: some View {
        VStack(spacing: 0) {
            if let error = host.startupError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).textSelection(.enabled).padding(16)
                if host.management == nil {
                    HStack {
                        Button("Retry") { Task { await host.retry() } }
                        Button("Show Extension Store") { host.revealStore() }
                    }.padding(.bottom, 16)
                }
            }
            if let management = host.management {
                ProviderExtensionsView(model: management)
                HStack {
                    Spacer()
                    Button("Device Catalog…") { host.showCatalog() }
                }.padding([.horizontal, .bottom], 20)
            } else if host.startupError == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { Spacer() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
