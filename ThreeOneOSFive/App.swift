import SwiftUI
import UIKit
import CoreLocation
import AVFoundation
import Security
import UserNotifications
import CryptoKit


// MARK: - Seleccion de version de Free Fire antes de Patches
enum PantherGameChoice: String {
    case freeFire = "ff"
    case freeFireMax = "ff_max"

    var title: String {
        switch self {
        case .freeFire: return "FREE FIRE"
        case .freeFireMax: return "FREE FIRE MAX"
        }
    }
}

private struct PantherGameEnvironmentKey: EnvironmentKey {
    static let defaultValue: PantherGameChoice? = nil
}

extension EnvironmentValues {
    var pantherSelectedGame: PantherGameChoice? {
        get { self[PantherGameEnvironmentKey.self] }
        set { self[PantherGameEnvironmentKey.self] = newValue }
    }
}

@MainActor
enum PantherFeedbackAudio {
    static var player: AVAudioPlayer?
    static func play(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "m4a") else {
            print("Audio no encontrado en el bundle: \(name).m4a")
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            player = try AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
            player?.play()
        } catch {
            print("No se pudo reproducir el audio: \(error.localizedDescription)")
        }
    }
}


// Presenta las notificaciones también cuando la aplicación está abierta.
final class PantherNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

@main
struct ThreeOneOSFiveApp: App {
    private let notificationDelegate = PantherNotificationDelegate()
    @StateObject private var appState = AppState()
    @StateObject private var pantherSession = PantherSession()
    @StateObject private var patchDraftCoordinator = PatchDraftCoordinator()
    @StateObject private var fileOperationCoordinator = FileOperationCoordinator()
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.english.rawValue
    @State private var showOnboarding = false
    @State private var showKeyMenu = false
    @State private var showPantherNotificationIntro = false
    @AppStorage("PantherNotificationIntroSeen") private var notificationIntroSeen = false
    @State private var showAttribution = false
    @State private var updateOffer: AppUpdateChecker.Offer?
    @StateObject private var versionGate = PantherVersionGate()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = notificationDelegate
        setupLogCapture()
        log("app: 3105 launching — iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) \(AppInfo.machineName)")
    }

    private var language: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .english
    }

    private func checkForUpdate() {
        Task {
            guard let offer = await AppUpdateChecker.check() else { return }
            await MainActor.run { updateOffer = offer }
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.black.ignoresSafeArea()
                Group {
                    if versionGate.updateRequired {
                        PantherMandatoryUpdateView(downloadURL: versionGate.downloadURL, ipa: versionGate.ipa)
                    } else if pantherSession.role == nil {
                        ZStack {
                            PantherCompassHomeView()
                            if showKeyMenu {
                                PantherLoginView(session: pantherSession)
                                    .transition(.opacity)
                                    .overlay(alignment: .topTrailing) {
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.2)) { showKeyMenu = false }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 30))
                                                .foregroundStyle(.white.opacity(0.85))
                                                .padding(18)
                                        }
                                        .accessibilityLabel("Cerrar menú de Key")
                                    }
                                    .zIndex(2)
                            }
                        }
                        .overlay {
                            if !showKeyMenu {
                                FourFingerTripleTapRecognizer {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                        showKeyMenu = true
                                    }
                                }
                                .allowsHitTesting(true)
                            }
                        }
                    } else {
                        ContentView()
                    }
                }
                    .environmentObject(appState)
                    .environmentObject(pantherSession)
                    .environmentObject(patchDraftCoordinator)
                    .environmentObject(fileOperationCoordinator)
                    .environment(\.appLanguage, language)
                    .environment(\.locale, language.locale)
                    .opacity(showOnboarding && pantherSession.role != nil ? 0 : 1)
                    .allowsHitTesting(!showOnboarding || pantherSession.role == nil)

                if false && showOnboarding && pantherSession.role != nil {
                    OnboardingView {
                        OnboardingStore.markCompleted()
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                            showOnboarding = false
                        }
                        appState.detectSupport()
                        // Automatic update prompt disabled.
                    }
                    .environment(\.appLanguage, language)
                    .environment(\.locale, language.locale)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(1)
                }
            }
            .sheet(isPresented: $showPantherNotificationIntro) {
                PantherNotificationIntro(onContinue: {
                    notificationIntroSeen = true
                    showPantherNotificationIntro = false
                }, onLater: {
                    // Permite continuar sin forzar el permiso de notificaciones.
                    notificationIntroSeen = true
                    showPantherNotificationIntro = false
                })
            }
            .displayIdentityAttribution(isPresented: $showAttribution, enabled: !showOnboarding && pantherSession.role == "admin")
            .sheet(isPresented: $showAttribution) {
                DisplayAttributionSheet()
            }
            .alert(item: $updateOffer) { offer in
                Alert(
                    title: Text(language.text("update.title")),
                    message: Text(language.text("update.message", offer.version)),
                    primaryButton: .default(Text(language.text("update.agree"))) {
                        // No external GitHub navigation from the patch menu.
                    },
                    secondaryButton: .cancel(Text(language.text("update.dismiss"))) {
                        AppUpdateChecker.dismiss(version: offer.version)
                    }
                )
            }
            .task {
                await versionGate.check()
                if !versionGate.updateRequired {
                    await pantherSession.restoreSavedKey()
                }
            }
            .task {
                while !Task.isCancelled {
                    if scenePhase == .active { await versionGate.check() }
                    do { try await Task.sleep(nanoseconds: 30_000_000_000) }
                    catch { break }
                }
            }
            .onAppear {
                if !showOnboarding && pantherSession.role != nil {
                    appState.detectSupport()
                    // Automatic update prompt disabled.
                }
            }
            .onChange(of: scenePhase) { phase in
                guard phase == .active, !showOnboarding, pantherSession.role != nil else { return }
                appState.detectSupport()
            }
            .task(id: pantherSession.role) {
                // Re-check the active key with Lovable every 30 seconds while logged in.
                // SwiftUI cancels this task automatically when the role changes.
                guard pantherSession.role != nil else { return }
                // Los patches solo se reciben del catálogo del servidor.
                await pantherSession.revalidate()
                while !Task.isCancelled && pantherSession.role != nil {
                    do {
                        try await Task.sleep(nanoseconds: 30_000_000_000)
                    } catch { break }
                    guard !Task.isCancelled, pantherSession.role != nil else { break }
                    await pantherSession.revalidate()
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    Task {
                        await versionGate.check()
                        if !versionGate.updateRequired { await pantherSession.revalidate() }
                    }
                }
            }
            .onChange(of: pantherSession.role) { newRole in
                if newRole == nil {
                    UserDefaults.standard.removeObject(forKey: "PantherSelectedGame")
                }
                if newRole != nil && !notificationIntroSeen {
                    showPantherNotificationIntro = true
                }
            }
            .onOpenURL { url in
                if pantherSession.role == "admin" { patchDraftCoordinator.presentImport(url) }
            }
        }
    }
}


class AppState: ObservableObject {
    @Published var exploitStatus: ExploitStatus = .notStarted
    @Published var unsupportedMessage: String?
    @Published var kernelExploitRunning = false

    private var autoRunAttempted = false

    var kernelExploitApplicable: Bool {
        KernelExploit.isApplicable(
            major: AppInfo.versionTuple.major,
            minor: AppInfo.versionTuple.minor,
            patch: AppInfo.versionTuple.patch,
            build: AppInfo.osBuild
        )
    }

    var isSupported: Bool { unsupportedMessage == nil }

    func detectSupport() {
        let v = AppInfo.versionTuple
        let supported = ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--simulate-access") {
            exploitStatus = .success(method: "Simulator preview")
        }
#endif

        unsupportedMessage = supported ? nil : "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))"
        if let unsupportedMessage {
            exploitStatus = .unsupported(unsupportedMessage)
            return
        }

        let applicable = KernelExploit.isApplicable(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard applicable else { return }

        refreshKernelExploitStatus()
        maybeAutoRunKernelExploit()
    }

    private func maybeAutoRunKernelExploit() {
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted else { return }
        autoRunAttempted = true
        log("app: starting kernel exploit automatically")
        runKernelExploitIfNeeded()
    }

    private func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        // iOS < 26: kernel R/W success persists (no sandbox probe)
        // iOS >= 26: verify full sandbox escape is still active
        if KernelExploit.requiresSandboxEscape {
            if KernelExploit.hasSandboxAccess() {
                if !exploitStatus.isSuccess {
                    exploitStatus = .success(method: "kexploit")
                    log("app: existing sandbox access is still active; skipping kernel exploit")
                }
            } else if exploitStatus.isSuccess {
                exploitStatus = .notStarted
                log("app: sandbox access is no longer active")
            }
        }
    }

    func runKernelExploitIfNeeded() {
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitRunning = true
        exploitStatus = .notStarted
        log("app: running kernel exploit on background...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                self.kernelExploitRunning = false
                if ok {
                    self.exploitStatus = .success(method: "kexploit")
                    if KernelExploit.requiresSandboxEscape {
                        log("app: kernel exploit success — sandbox access verified")
                    } else {
                        log("app: kernel exploit success — kernel access active")
                    }
                } else {
                    self.exploitStatus = .failed(method: "kexploit", code: -1)
                    log("app: kernel exploit failed — relaunch the app before retrying")
                }
            }
        }
    }
}



// Pantalla de marca antes del diálogo de permisos del sistema.
private struct PantherNotificationIntro: View {
    let onContinue: () -> Void
    let onLater: () -> Void
    @State private var working = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(red: 0.02, green: 0.08, blue: 0.20), .black],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                Image("PantherLaunch")
                    .resizable().scaledToFit().frame(maxWidth: 290, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                Text("PANTHER iOS").font(.system(size: 30, weight: .black))
                    .foregroundStyle(.white)
                Text("Activa las notificaciones para recibir tu bienvenida, los avisos cada hora en las últimas 24 horas y el aviso de vencimiento de tu key.")
                    .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 26)
                Spacer()
                Button {
                    guard !working else { return }
                    working = true
                    Task {
                        let center = UNUserNotificationCenter.current()
                        let settings = await center.notificationSettings()
                        if settings.authorizationStatus == .notDetermined {
                            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                        }
                        onContinue()
                    }
                } label: {
                    Text(working ? "Continuando…" : "Continuar")
                        .font(.headline).frame(maxWidth: .infinity).padding()
                        .background(Color.blue, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }.disabled(working)
                Button("Ahora no") { onLater() }
                    .foregroundStyle(.white.opacity(0.8)).padding(.bottom, 24)
            }.padding(24)
        }
    }
}

// MARK: - Recordatorio local de licencia
// Cada instalación programa su propio aviso a partir de la fecha verificada por el servidor.
@MainActor
enum PantherExpiryReminder {
    private static let identifierPrefix = "panther.license.expires.hourly."
    private static let legacyIdentifier = "panther.license.expires.in.24h"
    private static let expiredIdentifier = "panther.license.expired"
    private static let welcomeIdentifier = "panther.license.welcome"
    private static let hour: TimeInterval = 60 * 60

    static func cancel() {
        let ids = [legacyIdentifier, expiredIdentifier] + (0..<24).map { "\(identifierPrefix)\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UserDefaults.standard.removeObject(forKey: "PantherExpiryScheduledStamp")
    }

    private static func pantherAttachment() -> UNNotificationAttachment? {
        guard let image = UIImage(named: "PantherLaunch"),
              let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("panther-notification.jpg")
        guard (try? data.write(to: path, options: .atomic)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "panther", url: path, options: nil)
    }

    static func welcome(key: String) async {
        // Una sola bienvenida por key nueva en esta instalación.
        let fingerprint = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let storageKey = "PantherWelcomedKey." + fingerprint
        guard !UserDefaults.standard.bool(forKey: storageKey) else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined { return }
        let updated = await center.notificationSettings()
        guard updated.authorizationStatus == .authorized || updated.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = "🐆 PANTHER iOS"
        content.body = "¡Gracias por preferir Panther iOS!"
        content.sound = .default
        if let attachment = pantherAttachment() { content.attachments = [attachment] }
        let request = UNNotificationRequest(identifier: welcomeIdentifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false))
        center.removePendingNotificationRequests(withIdentifiers: [welcomeIdentifier])
        do {
            try await center.add(request)
            UserDefaults.standard.set(true, forKey: storageKey)
        } catch { print("Panther welcome notification error: \(error.localizedDescription)") }
    }

    static func update(expiry: Date?, permanent: Bool, key: String?) async {
        let center = UNUserNotificationCenter.current()
        guard !permanent, let expiry, expiry > Date() else {
            cancel()
            return
        }
        // No borrar y recrear avisos en cada verificación de 30 segundos.
        let expiryStamp = String(Int(expiry.timeIntervalSince1970))
        let scheduledStamp = UserDefaults.standard.string(forKey: "PantherExpiryScheduledStamp")
        let existing = await center.pendingNotificationRequests()
        if scheduledStamp == expiryStamp && existing.contains(where: {
            $0.identifier.hasPrefix(identifierPrefix) || $0.identifier == expiredIdentifier
        }) { return }
        cancel()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined { return }
        let updatedSettings = await center.notificationSettings()
        guard updatedSettings.authorizationStatus == .authorized || updatedSettings.authorizationStatus == .provisional else { return }

        // Avisos en las horas 24, 23, ..., 1 antes del vencimiento.
        // Al renovar, se cancelan y se reconstruyen usando la fecha nueva del servidor.
        for remainingHours in (1...24).reversed() {
            let fireDate = expiry.addingTimeInterval(-Double(remainingHours) * hour)
            let seconds = fireDate.timeIntervalSinceNow
            guard seconds > 0 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "🐆 PANTHER iOS"
            content.body = "A tu Eternal ya le faltan menos de 24 horas para vencer. ¡Renueva tu key!"
            content.sound = .default
            content.categoryIdentifier = "PANTHER_KEY_EXPIRY"
            if let attachment = pantherAttachment() { content.attachments = [attachment] }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            let identifier = "\(identifierPrefix)\(24 - remainingHours)"
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }
        // El aviso final queda programado para el instante exacto del vencimiento.
        // Al renovar y revalidar, update() cancela este aviso y lo reprograma.
        let expired = UNMutableNotificationContent()
        expired.title = "🐆 PANTHER iOS — Key vencida"
        let displayedKey = (key ?? "tu key").trimmingCharacters(in: .whitespacesAndNewlines)
        expired.body = "Tu key \(displayedKey) ha vencido. Compra otra key o renuévala con @Panther ios en Telegram."
        expired.sound = .default
        if let attachment = pantherAttachment() { expired.attachments = [attachment] }
        let secondsToExpiry = expiry.timeIntervalSinceNow
        if secondsToExpiry > 0 {
            try? await center.add(UNNotificationRequest(identifier: expiredIdentifier, content: expired,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: secondsToExpiry, repeats: false)))
        }
        UserDefaults.standard.set(expiryStamp, forKey: "PantherExpiryScheduledStamp")
    }
}


// MARK: - Control remoto de compilaciones (independiente de las keys)
@MainActor
final class PantherVersionGate: ObservableObject {
    @Published private(set) var updateRequired = false
    @Published private(set) var downloadURL: URL?
    @Published private(set) var ipa: PantherReleaseIPA?

    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    private var checking = false
    private var baseURL: String {
        (Bundle.main.object(forInfoDictionaryKey: "PantherAPIBaseURL") as? String
         ?? "https://panther-servidor.onrender.com")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func check() async {
        guard !checking, let url = URL(string: baseURL + "/v1/app/version"),
              url.scheme == "https" else { return }
        checking = true
        defer { checking = false }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(Self.buildNumber, forHTTPHeaderField: "X-App-Build")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let policy = try JSONDecoder().decode(PantherRemoteVersionPolicy.self, from: data)
            // Si la comprobación falla, conservamos la última decisión conocida.
            updateRequired = policy.update_required
            ipa = policy.ipa
            downloadURL = policy.ipa == nil ? nil : URL(string: baseURL + "/v1/app/ipa")
        } catch {
            print("No se pudo consultar la versión: \(error.localizedDescription)")
        }
    }
}

struct PantherReleaseIPA: Decodable {
    let filename: String
    let size_bytes: Int64
}

private struct PantherRemoteVersionPolicy: Decodable {
    let update_required: Bool
    let download_url: String
    let ipa: PantherReleaseIPA?
}

private struct PantherMandatoryUpdateView: View {
    let downloadURL: URL?
    let ipa: PantherReleaseIPA?
    @State private var expanded = false
    @State private var downloading = false
    @State private var localFile: URL?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "arrow.down.app.fill")
                .font(.system(size: 62))
                .foregroundStyle(.cyan)
            Text("ACTUALIZACIÓN OBLIGATORIA")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Descarga la nueva versión de Panther iOS para continuar. Tu licencia conserva su vencimiento original.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
            Button {
                expanded = true
            } label: {
                Text("Descargar nueva versión")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.cyan, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.black)
            }
            if expanded {
                if let ipa, let downloadURL {
                    VStack(spacing: 12) {
                        Label(ipa.filename, systemImage: "doc.zipper")
                        Text(ByteCountFormatter.string(fromByteCount: ipa.size_bytes, countStyle: .file))
                            .font(.caption)
                        if downloading {
                            ProgressView("Descargando IPA…").tint(.cyan)
                        } else if let localFile {
                            ShareLink(item: localFile) {
                                Label("Guardar o compartir IPA", systemImage: "square.and.arrow.up")
                            }.foregroundStyle(.cyan)
                        } else {
                            Button("Descargar IPA") {
                                Task { await download(downloadURL, expectedSize: ipa.size_bytes) }
                            }.foregroundStyle(.cyan)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                } else {
                    Text("Todavía no hay una IPA publicada. Vuelve a comprobar en unos segundos.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.orange)
            }
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(true)
    }

    @MainActor
    private func download(_ url: URL, expectedSize: Int64) async {
        guard !downloading else { return }
        downloading = true
        errorMessage = nil
        defer { downloading = false }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 600
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (temporary, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: temporary) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard Int64(size) == expectedSize else { throw URLError(.cannotDecodeContentData) }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent("Panther-iOS.ipa")
            try FileManager.default.moveItem(at: temporary, to: destination)
            localFile = destination
        } catch {
            errorMessage = "No se pudo descargar la IPA. Inténtalo de nuevo."
        }
    }
}

// MARK: - Panther iOS license API (Lovable)
@MainActor
final class PantherSession: ObservableObject {
    @Published var role: String?
    @Published var expiresAt: Date?
    @Published var permanent = false
    @Published var expiredNotice = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var publishedPatches: [PantherPatch] = []
    @Published var catalogMessage: String?
    @Published var catalogLoading = false

    private let apiBase = (Bundle.main.object(forInfoDictionaryKey: "PantherAPIBaseURL") as? String ?? "https://panther-servidor.onrender.com")
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    // The key is saved in the iOS Keychain, never in a public app resource.
    private let savedKeyService = "PantherIOS.ActiveLicense"
    private let savedKeyAccount = "current-device"
    private var activeKey: String?
    private var accessToken: String?

    private func saveKey(_ key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: savedKeyService,
                                    kSecAttrAccount as String: savedKeyAccount]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { print("Could not save license in Keychain: \(status)") }
    }

    private func readSavedKey() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: savedKeyService,
                                    kSecAttrAccount as String: savedKeyAccount,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func clearSavedKey() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: savedKeyService,
                       kSecAttrAccount as String: savedKeyAccount] as CFDictionary)
    }

    func restoreSavedKey() async {
        guard role == nil, !isLoading, let saved = readSavedKey() else { return }
        await activate(key: saved, restored: true)
        // If revoked or expired, require a new key on the next launch.
        if role == nil, let errorMessage,
           errorMessage.contains("revocada") || errorMessage.contains("vencid") || errorMessage.contains("no existe") || errorMessage.contains("otro dispositivo") {
            clearSavedKey()
        }
    }
    private var deviceID: String {
        UIDevice.current.identifierForVendor?.uuidString ?? "unavailable-device"
    }

    private var deviceModelDescription: String {
        // "model" suele ser solo "iPhone"; añadimos el identificador real de hardware.
        var systemInfo = utsname()
        guard uname(&systemInfo) == 0 else { return UIDevice.current.model }
        let identifier = withUnsafeBytes(of: &systemInfo.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        // Correspondencias conocidas; para dispositivos nuevos conservamos el código exacto.
        let models: [String: String] = [
            "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max",
            "iPhone12,8": "iPhone SE (2.ª gen.)",
            "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12",
            "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
            "iPhone14,6": "iPhone SE (3.ª gen.)",
            "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max",
            "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
            "iPhone18,5": "iPhone 17e"
        ]
        guard !identifier.isEmpty, identifier != "arm64", identifier != "x86_64" else {
            return UIDevice.current.model
        }
        let friendlyName = models[identifier] ?? UIDevice.current.model
        return "\(friendlyName) (\(identifier))"
    }

    private func post(_ path: String, key: String, deviceName: String? = nil) async throws -> (Data, Int) {
        guard let url = URL(string: apiBase + path), url.scheme == "https" else {
            throw PantherAPIError.message("La URL HTTPS de Panther Servidor no está configurada.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(PantherVersionGate.buildNumber, forHTTPHeaderField: "X-App-Build")
        var payload: [String: String] = ["key": key, "device_id": deviceID]
        // Compartir el nombre y modelo solo cuando la persona lo ve y confirma en el login.
        if path == "/v1/activate", let deviceName {
            let cleanedName = String(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            if !cleanedName.isEmpty { payload["device_name"] = cleanedName }
            payload["device_model"] = String(deviceModelDescription.prefix(100))
            payload["ios_version"] = String(UIDevice.current.systemVersion.prefix(40))
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PantherAPIError.message("Respuesta HTTP no válida.")
        }
        return (data, http.statusCode)
    }

    private func message(_ data: Data, status: Int) -> String {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let code = body["error"] as? String ?? ""
        switch code {
        case "invalid_key": return "La key no existe."
        case "device_mismatch": return "Esta key está vinculada a otro dispositivo."
        case "revoked": return "Esta key fue revocada."
        case "expired": return "La key ha vencido."
        case "not_activated": return "La key aún no está activada."
        case "invalid_request": return "La key o el identificador del dispositivo no es válido."
        case "UPDATE_REQUIRED": return "Debes instalar la nueva versión para continuar."
        default: return "El servidor rechazó la solicitud (HTTP \(status))."
        }
    }

    private func getAuthorized(_ path: String) async throws -> (Data, Int) {
        guard let accessToken else { throw PantherAPIError.message("Falta el token de sesión. Vuelve a ingresar tu key.") }
        guard let url = URL(string: apiBase + path), url.scheme == "https" else {
            throw PantherAPIError.message("La URL HTTPS de Panther Servidor no está configurada.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 25
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(PantherVersionGate.buildNumber, forHTTPHeaderField: "X-App-Build")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PantherAPIError.message("Respuesta HTTP no válida.") }
        return (data, http.statusCode)
    }

    fileprivate func galleryResources(_ game: PantherGameChoice) async throws -> [PantherGalleryResource] {
        let (data, status) = try await getAuthorized("/v1/resources/\(game.rawValue)")
        guard status == 200 else { throw PantherAPIError.message("Catálogo: HTTP \(status)") }
        return try JSONDecoder().decode([PantherGalleryResource].self, from: data)
            .filter { $0.edition == game.rawValue && $0.mime == "image/jpeg" }
    }

    fileprivate func galleryImage(_ item: PantherGalleryResource, game: PantherGameChoice) async throws -> UIImage {
        guard item.edition == game.rawValue, UUID(uuidString: item.id) != nil else {
            throw PantherAPIError.message("Recurso inválido.")
        }
        let (data, status) = try await getAuthorized("/v1/resources/\(game.rawValue)/\(item.id)")
        guard status == 200, data.count <= 20 * 1024 * 1024, let image = UIImage(data: data) else {
            throw PantherAPIError.message("No se pudo cargar la imagen.")
        }
        return image
    }

    func activate(key: String, restored: Bool = false, deviceName: String? = nil) async {
        let enteredKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !enteredKey.isEmpty else { errorMessage = "Introduce una key."; return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let (data, status) = try await post("/v1/activate", key: enteredKey, deviceName: restored ? nil : deviceName)
            guard (200...299).contains(status) else {
                errorMessage = status == 426 ? "Actualización obligatoria. Abre de nuevo la aplicación para consultar la versión." : message(data, status: status)
                return
            }
            let result = try JSONDecoder().decode(PantherActivationResponse.self, from: data)
            guard !result.token.isEmpty else { errorMessage = "El servidor no devolvió un token válido."; return }
            guard result.permanent == true || result.expiry != nil else { errorMessage = "El servidor no devolvió la fecha de vencimiento."; return }
            if let date = result.expiry, date <= Date(), result.permanent != true { errorMessage = "Key vencida."; return }
            expiresAt = result.expiry
            permanent = result.permanent == true
            expiredNotice = false
            activeKey = enteredKey
            accessToken = result.token
            saveKey(enteredKey)
            role = "patches"
            await PantherExpiryReminder.update(expiry: expiresAt, permanent: permanent, key: activeKey)
            if !restored { await PantherExpiryReminder.welcome(key: enteredKey) }
            await refreshCatalog()
        } catch {
            errorMessage = "No se pudo verificar la key: \(error.localizedDescription)"
        }
    }

    func checkExpiry() {
        if role != nil && !permanent, let expiresAt, Date() >= expiresAt { signOut(expired: true) }
    }
    func revalidate() async {
        guard let activeKey, role != nil else { return }
        do {
            let (data, status) = try await post("/v1/activate", key: activeKey)
            guard (200...299).contains(status) else {
                if status == 426 { return } // Nunca borrar la licencia por una actualización obligatoria.
                if status == 401 || status == 403 {
                    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                    signOut(expired: (obj?["error"] as? String) == "expired")
                }
                return
            }
            let result = try JSONDecoder().decode(PantherActivationResponse.self, from: data)
            guard !result.token.isEmpty, result.permanent == true || result.expiry != nil else { signOut(); return }
            accessToken = result.token
            expiresAt = result.expiry
            permanent = result.permanent == true
            await PantherExpiryReminder.update(expiry: expiresAt, permanent: permanent, key: activeKey)
            checkExpiry()
        } catch { checkExpiry() }
    }
    func refreshCatalog() async {
        guard activeKey != nil else { return }
        catalogLoading = true
        catalogMessage = nil
        defer { catalogLoading = false }
        do {
            let (data, status) = try await getAuthorized("/v1/patches")
            guard (200...299).contains(status) else {
                catalogMessage = message(data, status: status)
                return
            }
            let result = try JSONDecoder().decode(PantherPatchResponse.self, from: data)
            publishedPatches = result.patches
            if result.patches.isEmpty { catalogMessage = "No hay patches publicados todavía." }
        } catch {
            catalogMessage = "No se pudo actualizar el catálogo: \(error.localizedDescription)"
        }
    }

    // Descarga autenticada: el servidor debe validar key + dispositivo en cada solicitud.
    func downloadPatch(_ patch: PantherPatch) async throws -> URL {
        guard activeKey != nil else { throw PantherAPIError.message("Inicia sesión con una key válida.") }
        guard let identifier = patch.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw PantherAPIError.message("Identificador de patch inválido.")
        }
        let (data, status) = try await getAuthorized("/v1/patches/\(identifier)/download")
        guard (200...299).contains(status) else { throw PantherAPIError.message(message(data, status: status)) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PantherRemotePatches", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let filename = UUID().uuidString + ".3105"
        let destination = directory.appendingPathComponent(filename)
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        return destination
    }

    func signOut(expired: Bool = false) {
        if !expired { PantherExpiryReminder.cancel() }
        clearSavedKey()
        expiredNotice = expired
        expiresAt = nil
        permanent = false
        publishedPatches = []
        catalogMessage = nil
        role = nil
        activeKey = nil
        accessToken = nil
        errorMessage = nil
    }
}

private enum PantherAPIError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let value) = self { return value }
        return nil
    }
}

private struct PantherActivationResponse: Decodable {
    let token: String
    let expires_at: String?
    let permanent: Bool?
    var expiry: Date? {
        guard let expires_at else { return nil }
        let parser = ISO8601DateFormatter()
        if let date = parser.date(from: expires_at) { return date }
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: expires_at)
    }
}

private struct PantherPatchResponse: Decodable {
    let patches: [PantherPatch]
}

struct PantherPatch: Decodable, Identifiable {
    let id: String
    let name: String
    let description: String?
    let version: String?
    let category: String?
    let download_url: String?
    enum CodingKeys: String, CodingKey { case id, name, description, version, category, download_url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        if let v = try? c.decode(String.self, forKey: .version) { version = v }
        else if let v = try? c.decode(Int.self, forKey: .version) { version = String(v) }
        else { version = nil }
        category = try c.decodeIfPresent(String.self, forKey: .category)
        download_url = try c.decodeIfPresent(String.self, forKey: .download_url)
    }
}
private struct PantherNeonBrand: View {
    var body: some View {
        HStack(spacing: 6) {
            Image("PantherAppMark")
                .resizable()
                .scaledToFit()
                .frame(width: 59, height: 59)
                .clipShape(Circle())
            Text("Panther iOS")
                .font(.system(size: 37, weight: .bold, design: .serif))
                .italic()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Image(systemName: "crown.fill")
                .font(.system(size: 23))
                .foregroundStyle(.cyan)
        }
        .shadow(color: .cyan.opacity(0.9), radius: 8)
        .accessibilityElement(children: .combine)
    }
}


// Reproductor de fondos integrado: vídeo en bucle, sin controles y sin sonido.
// El UIViewRepresentable administra el reproductor con el ciclo de vida de SwiftUI.
struct PantherLoopingVideoBackground: UIViewRepresentable {
    let number: Int
    var contentMode: AVLayerVideoGravity = .resizeAspectFill

    func makeUIView(context: Context) -> PantherLoopingVideoUIView {
        let view = PantherLoopingVideoUIView()
        view.configure(number: number, gravity: contentMode)
        return view
    }

    func updateUIView(_ uiView: PantherLoopingVideoUIView, context: Context) {
        uiView.configure(number: number, gravity: contentMode)
    }

    static func dismantleUIView(_ uiView: PantherLoopingVideoUIView, coordinator: ()) {
        uiView.stop()
    }
}

final class PantherLoopingVideoUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var currentNumber: Int?

    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    func configure(number: Int, gravity: AVLayerVideoGravity) {
        playerLayer.videoGravity = gravity
        guard currentNumber != number else { return }
        stop()
        currentNumber = number
        guard (1...5).contains(number),
              let url = Bundle.main.url(forResource: String(number), withExtension: "mp4", subdirectory: "VideoBackgrounds") else {
            currentNumber = nil
            return
        }
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.actionAtItemEnd = .none
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        playerLayer.player = queue
        queue.play()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { player?.play() } else { player?.pause() }
    }

    func stop() {
        player?.pause()
        playerLayer.player = nil
        looper?.disableLooping()
        looper = nil
        player?.removeAllItems()
        player = nil
        currentNumber = nil
    }
}

private struct PantherLoginView: View {
    @ObservedObject var session: PantherSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var key = ""
    // iOS 16+ puede ocultar el nombre personalizado: permitir corregirlo manualmente.
    @State private var deviceDisplayName = UIDevice.current.name

    // Los controles conservan proporciones y se centran sin estirar las imágenes.
    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size
            let uiScale = min(available.width / 390, available.height / 844, 1.15)
            let canvasWidth = 390 * uiScale
            let canvasHeight = 844 * uiScale

            ZStack {
                Color.black
                PantherLoopingVideoBackground(number: 5)
                    .frame(width: available.width, height: available.height)
                    .clipped()
                    .accessibilityHidden(true)

                LinearGradient(colors: [.clear, .black.opacity(0.22), .black.opacity(0.45)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)

                ZStack(alignment: .topLeading) {
                    PantherNeonBrand()
                        .frame(width: 350, height: 68)
                        .position(x: 195, y: 365)

                    HStack(spacing: 12) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 21))
                            .foregroundStyle(.white)
                        Rectangle()
                            .fill(Color.cyan.opacity(0.7))
                            .frame(width: 1, height: 27)
                        TextField("", text: $key,
                                  prompt: Text("Ingresa tu Key")
                                    .foregroundColor(.white.opacity(0.38)))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundStyle(.white)
                            .font(.system(size: 20, weight: .medium))
                    }
                    .padding(.horizontal, 20)
                    .frame(width: 350, height: 57)
                    .background(Color.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.cyan, lineWidth: 2))
                    .shadow(color: .cyan.opacity(0.75), radius: 8)
                    .position(x: 195, y: 447)

                    HStack(spacing: 10) {
                        Image(systemName: "iphone.gen3")
                            .foregroundStyle(.cyan)
                        TextField("Nombre de este iPhone", text: $deviceDisplayName)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .foregroundStyle(.white)
                            .font(.system(size: 16))
                    }
                    .padding(.horizontal, 16)
                    .frame(width: 350, height: 48)
                    .background(Color.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.cyan.opacity(0.8), lineWidth: 1))
                    .position(x: 195, y: 513)

                    Text("Al entrar, se enviarán este nombre y el modelo a Panther. Si iOS muestra solo «iPhone», corrige el nombre según Ajustes > General > Información.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .frame(width: 348, height: 39)
                        .position(x: 195, y: 563)

                    Group {
                        if session.expiredNotice {
                            Text("Key vencida")
                        } else if let message = session.errorMessage {
                            Text(message)
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 340, height: 34)
                    .position(x: 195, y: 604)

                    Button {
                        Task { await session.activate(key: key, deviceName: deviceDisplayName) }
                    } label: {
                        Label(session.isLoading ? "Verificando..." : "Entrar",
                              systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 275, height: 57)
                            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 19))
                            .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.cyan, lineWidth: 2))
                            .shadow(color: .cyan.opacity(0.9), radius: 9)
                    }
                    .disabled(session.isLoading)
                    .position(x: 195, y: 662)

                    Text("¿No tienes una Key?")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .position(x: 195, y: 738)

                    Link(destination: URL(string: "https://t.me/+6L89Qcso3w9kN2Yx")!) {
                        Label("Únete a mi Telegram", systemImage: "paperplane.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.cyan)
                            .frame(width: 320, height: 52)
                            .background(Color.black.opacity(0.85), in: Capsule())
                            .overlay(Capsule().stroke(Color.cyan, lineWidth: 2))
                            .shadow(color: .cyan.opacity(0.6), radius: 7)
                    }
                    .position(x: 195, y: 792)
                }
                .frame(width: 390, height: 844)
                .scaleEffect(uiScale, anchor: .center)
                .frame(width: canvasWidth, height: canvasHeight)
            }
            .frame(width: available.width, height: available.height)
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
    }
}

// Normal keys use the same original patch project interface as the administrator.
// No per-key patch assignments, online catalog or separate package viewer.
private struct PantherAssignedPatchesView: View {
    @ObservedObject var session: PantherSession

    var body: some View {
        PatchProjectsView(ghostTheme: true)
        .preferredColorScheme(.dark)
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(true)
    }
}


// Independent authenticated image galleries, without game file access.
private struct PantherGalleryResource: Decodable, Identifiable {
    let id: String
    let edition: String
    let title: String
    let mime: String
}

private struct PantherEditionMenu: View {
    let game: PantherGameChoice
    @ObservedObject var session: PantherSession
    let onBack: () -> Void
    @State private var items: [PantherGalleryResource] = []
    @State private var images: [String: UIImage] = [:]
    @State private var message = ""
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var now = Date()
    @State private var background = 1
    @State private var showBackgrounds = false
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private var accent: Color {
        [Color(red: 1, green: 0.23, blue: 0.32), Color.orange, Color.pink.opacity(0.8), Color(red: 1, green: 0.16, blue: 0.43), Color.purple][background - 1]
    }
    private var countdown: String {
        if session.permanent { return "Acceso permanente" }
        guard let expiry = session.expiresAt else { return "Verificando key..." }
        let t = max(0, expiry.timeIntervalSince(now))
        let seconds = Int(t)
        return String(format: "%dd %02dh %02ds %03dms", seconds / 86400, seconds % 86400 / 3600, seconds % 60, Int((t - Double(seconds)) * 1000))
    }
    private var backgroundKey: String { "panther.edition.background." + game.rawValue }
    private var asset: String { "PantherCustomBackground\(background)" }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geo in
                PantherLoopingVideoBackground(number: background)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .accessibilityHidden(true)
            }.ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 18) {
                HStack {
                    Button(action: onBack) { Label("Volver", systemImage: "chevron.left") }
                    Spacer()
                    Button { showBackgrounds = true } label: { Image(systemName: "photo.on.rectangle.angled") }
                    Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(busy)
                }.foregroundStyle(accent)
                Spacer().frame(height: 100)
                HStack(spacing: 7) {
                    Image("PantherAppMark").resizable().scaledToFill().frame(width: 45, height: 45).clipShape(Circle())
                    Text("Panther iOS").font(.system(size: 39, weight: .bold, design: .serif)).italic().foregroundStyle(.white).minimumScaleFactor(0.7).lineLimit(1)
                    Image(systemName: "crown.fill").foregroundStyle(accent)
                }.shadow(color: accent, radius: 9)
                HStack {
                    Label("Key activa", systemImage: "key.fill")
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("Tiempo restante:")
                        Text(countdown).monospacedDigit().foregroundStyle(accent)
                    }
                }.font(.caption.bold()).foregroundStyle(.white).padding(14)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(accent))
                Text(game.title + " · RECURSOS").font(.headline).foregroundStyle(.white)
                if busy { ProgressView().tint(accent) }
                Text(message).font(.caption).foregroundStyle(.gray)
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item.title).font(.headline).foregroundStyle(.white)
                                if let image = images[item.id] {
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 240)
                                    Button("Quitar copia temporal") { images.removeValue(forKey: item.id) }
                                        .foregroundStyle(accent)
                                } else {
                                    Button { Task { await loadImage(item) } } label: {
                                        Label("Ver imagen", systemImage: "photo")
                                    }.foregroundStyle(accent)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                                .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }.refreshable { await reload() }
                Button { session.signOut() } label: { Label("Cerrar sesión", systemImage: "rectangle.portrait.and.arrow.right").padding(12).foregroundStyle(.white).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(accent)) }
            }.padding(22)
        }.statusBarHidden(true)
            .onReceive(timer) { now = $0; session.checkExpiry() }
            .task {
                let saved = UserDefaults.standard.integer(forKey: backgroundKey)
                background = (1...5).contains(saved) ? saved : 1
                await reload()
            }
            .sheet(isPresented: $showBackgrounds) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                        ForEach(1...5, id: \.self) { n in
                            Button {
                                background = n
                                UserDefaults.standard.set(n, forKey: backgroundKey)
                                showBackgrounds = false
                            } label: {
                                VStack {
                                    Image("PantherCustomBackground\(n)").resizable().scaledToFill().frame(height: 125).clipped()
                                    Text("Fondo \(n)")
                                }
                            }
                        }
                    }.padding()
                }.preferredColorScheme(.dark)
            }
    }
    @MainActor private func reload() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            items = try await session.galleryResources(game)
            images = images.filter { entry in items.contains { $0.id == entry.key } }
            message = items.isEmpty ? "No hay recursos publicados." : "\(items.count) recursos disponibles"
        } catch {
            items = []
            images = [:]
            message = error.localizedDescription
        }
    }
    @MainActor private func loadImage(_ item: PantherGalleryResource) async {
        do {
            let image = try await session.galleryImage(item, game: game)
            if items.contains(where: { $0.id == item.id }) { images[item.id] = image }
        } catch { message = error.localizedDescription }
    }
}


// MARK: - Brújula nativa integrada
@MainActor
private final class PantherCompassManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var heading: Double = 0
    @Published var latitude: Double?
    @Published var longitude: Double?
    @Published var altitude: Double?
    @Published var place = ""
    @Published var permissionDenied = false

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 1
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func start() {
        guard CLLocationManager.locationServicesEnabled() else {
            permissionDenied = true
            return
        }
        manager.requestWhenInUseAuthorization()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            permissionDenied = false
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        case .denied, .restricted:
            permissionDenied = true
            if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let value = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        heading = (value + 360).truncatingRemainder(dividingBy: 360)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        altitude = location.altitude
        guard geocoder.isGeocoding == false else { return }
        geocoder.reverseGeocodeLocation(location) { [weak self] marks, _ in
            guard let mark = marks?.first else { return }
            Task { @MainActor in
                let city = mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea ?? ""
                let region = mark.administrativeArea ?? mark.country ?? ""
                self?.place = [city, region].filter { !$0.isEmpty }.joined(separator: ", ")
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Panther compass location error: \(error.localizedDescription)")
    }

    var coordinateText: String {
        guard let latitude, let longitude else { return "Buscando ubicación…" }
        return Self.dms(latitude, positive: "N", negative: "S") + "   " +
            Self.dms(longitude, positive: "E", negative: "O")
    }

    var altitudeText: String {
        guard let altitude else { return "" }
        return "\(Int((altitude * 3.28084).rounded())) pies de altitud"
    }

    private static func dms(_ value: Double, positive: String, negative: String) -> String {
        let absolute = abs(value)
        let degrees = Int(absolute)
        let minuteValue = (absolute - Double(degrees)) * 60
        let minutes = Int(minuteValue)
        let seconds = Int(((minuteValue - Double(minutes)) * 60).rounded())
        return "\(degrees)°\(minutes)′\(seconds)″ \(value >= 0 ? positive : negative)"
    }
}

private struct PantherCompassHomeView: View {
    @StateObject private var compass = PantherCompassManager()
    private let directions = ["N", "NE", "E", "SE", "S", "SO", "O", "NO"]
    private var direction: String { directions[Int((compass.heading / 45).rounded()) % 8] }

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width * 0.84, geo.size.height * 0.43)
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                compassFace(size: diameter)
                Spacer(minLength: 30)
                Text("\(Int(compass.heading.rounded()) % 360)° \(direction)")
                    .font(.system(size: min(geo.size.width * 0.155, 76), weight: .ultraLight, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, 28)
                Text(compass.coordinateText)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if !compass.place.isEmpty {
                    Text(compass.place).font(.system(size: 17)).foregroundStyle(.white).padding(.top, 8)
                }
                if !compass.altitudeText.isEmpty {
                    Text(compass.altitudeText).font(.system(size: 17)).foregroundStyle(.white).padding(.top, 8)
                }
                if compass.permissionDenied {
                    Text("Permite la ubicación en Ajustes para mostrar coordenadas y norte verdadero.")
                        .font(.caption).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.55)).padding(.horizontal, 30).padding(.top, 12)
                }
                Spacer(minLength: 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .onAppear { compass.start() }
        }
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
    }

    private func compassFace(size: CGFloat) -> some View {
        ZStack {
            // Marcas y números giran según el rumbo medido por CoreLocation.
            ZStack {
                ForEach(0..<180, id: \.self) { index in
                    Capsule()
                        .fill(Color.white.opacity(index % 15 == 0 ? 1 : 0.88))
                        .frame(width: index % 15 == 0 ? 2.5 : 1.15,
                               height: index % 15 == 0 ? size * 0.065 : size * 0.045)
                        .offset(y: -size * 0.405)
                        .rotationEffect(.degrees(Double(index) * 2))
                }
                ForEach(Array(stride(from: 0, to: 360, by: 30)), id: \.self) { angle in
                    Text("\(angle)")
                        .font(.system(size: size * 0.052, weight: .regular))
                        .foregroundStyle(.white)
                        .offset(y: -size * 0.49)
                        .rotationEffect(.degrees(Double(angle)))
                }
                ForEach(0..<4, id: \.self) { index in
                    let cardinal = ["N", "E", "S", "O"][index]
                    Text(cardinal)
                        .font(.system(size: size * 0.09, weight: .regular))
                        .foregroundStyle(.white)
                        .offset(y: -size * 0.27)
                        .rotationEffect(.degrees(Double(index) * 90))
                }
            }
            .rotationEffect(.degrees(-compass.heading))
            Circle().fill(Color(white: 0.15)).frame(width: size * 0.30, height: size * 0.30)
            Path { path in
                path.move(to: CGPoint(x: size / 2, y: size * 0.23))
                path.addLine(to: CGPoint(x: size / 2, y: size * 0.77))
                path.move(to: CGPoint(x: size * 0.23, y: size / 2))
                path.addLine(to: CGPoint(x: size * 0.77, y: size / 2))
            }.stroke(Color.white.opacity(0.5), lineWidth: 0.7)
            Rectangle().fill(Color.white).frame(width: 4, height: size * 0.22).offset(y: -size * 0.39)
            Image(systemName: "triangle.fill")
                .font(.system(size: size * 0.045))
                .foregroundStyle(.red)
                .offset(y: -size * 0.34)
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.12), value: compass.heading)
    }
}

// Reconoce exactamente tres toques simultáneos de cuatro dedos sin mostrar controles.
private struct FourFingerTripleTapRecognizer: UIViewRepresentable {
    let onRecognized: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRecognized: onRecognized) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        let recognizer = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle))
        recognizer.numberOfTouchesRequired = 4
        recognizer.numberOfTapsRequired = 3
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        view.addGestureRecognizer(recognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onRecognized = onRecognized
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onRecognized: () -> Void
        init(onRecognized: @escaping () -> Void) { self.onRecognized = onRecognized }
        @objc func handle() { onRecognized() }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}
