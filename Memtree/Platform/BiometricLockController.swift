import Foundation
import LocalAuthentication
import Observation
import SwiftUI

/// Pure-local Face ID / Touch ID / System Passcode privacy lock controller (`LocalAuthentication`).
@MainActor
@Observable
final class BiometricLockController {
    enum LockDelay: Int, CaseIterable, Identifiable {
        case immediately = 0
        case oneMinute = 60
        case fiveMinutes = 300

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .immediately: "立即锁定"
            case .oneMinute: "离开 1 分钟后"
            case .fiveMinutes: "离开 5 分钟后"
            }
        }
    }

    private enum Keys {
        static let enabled = "security.biometricLockEnabled"
        static let delay = "security.biometricLockDelay"
    }

    private let defaults: UserDefaults
    private var backgroundedAt: Date?

    private(set) var isEnabled: Bool
    var lockDelay: LockDelay {
        didSet { defaults.set(lockDelay.rawValue, forKey: Keys.delay) }
    }

    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    private(set) var errorMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let enabled = defaults.bool(forKey: Keys.enabled)
        self.isEnabled = enabled
        let rawDelay = defaults.object(forKey: Keys.delay) as? Int ?? LockDelay.immediately.rawValue
        self.lockDelay = LockDelay(rawValue: rawDelay) ?? .immediately
        // Lock immediately on cold launch when privacy lock is enabled.
        self.isLocked = enabled
    }

    var isHardwareAvailable: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    var biometryDisplayName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch context.biometryType {
        case .faceID: "面容 ID"
        case .touchID: "触控 ID"
        case .opticID: "视网膜 ID"
        default: "系统密码"
        }
    }

    var biometrySymbolName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch context.biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "lock.shield"
        }
    }

    /// Toggles the privacy lock; verifies identity first so nobody can lock out the device owner.
    func setEnabled(_ target: Bool) async {
        guard target != isEnabled else { return }
        errorMessage = nil
        let verified = await evaluate(reason: target ? "验证身份以开启 Memtree 隐私锁" : "验证身份以关闭 Memtree 隐私锁")
        if verified {
            isEnabled = target
            defaults.set(target, forKey: Keys.enabled)
            if !target {
                isLocked = false
                backgroundedAt = nil
            }
        }
    }

    func handleSceneBackground() {
        guard isEnabled else { return }
        backgroundedAt = Date()
        if lockDelay == .immediately {
            isLocked = true
        }
    }

    func handleSceneActive() {
        guard isEnabled else { return }
        if let bg = backgroundedAt {
            let elapsed = Date().timeIntervalSince(bg)
            if elapsed >= Double(lockDelay.rawValue) {
                isLocked = true
            }
            backgroundedAt = nil
        }
    }

    func lockNow() {
        guard isEnabled else { return }
        isLocked = true
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        errorMessage = nil
        let ok = await evaluate(reason: "验证身份以解锁 Memtree 本地知识库")
        if ok {
            withAnimation(.easeOut(duration: 0.2)) {
                isLocked = false
            }
        }
    }

    private func evaluate(reason: String) async -> Bool {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            errorMessage = authError?.localizedDescription ?? "当前设备未配置系统密码或生物识别"
            return false
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return success
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

/// Full-window monochrome Apple-native privacy shield displayed while `BiometricLockController.isLocked` is true.
struct BiometricLockShieldView: View {
    let controller: BiometricLockController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Theme.windowBackground
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Image(colorScheme == .dark ? "DockIconDark" : "DockIconLight")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)

                VStack(spacing: 6) {
                    Label("Memtree 已锁定", systemImage: "lock.fill")
                        .font(.title3.weight(.bold))
                    Text("纯本地隐私保护已启用，请验证身份以查看导图与卡片")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Button {
                    Task { await controller.unlock() }
                } label: {
                    Label("使用\(controller.biometryDisplayName)解锁", systemImage: controller.biometrySymbolName)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                }
                .nativeGlassButton(prominent: true)
                .controlSize(.large)
                .disabled(controller.isAuthenticating)

                if let err = controller.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
            }
            .padding(32)
        }
        .task {
            await controller.unlock()
        }
    }
}
