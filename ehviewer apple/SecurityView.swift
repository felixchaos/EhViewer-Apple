//
//  SecurityView.swift
//  ehviewer apple
//
//  安全锁屏视图 (对应 Android SecurityScene)
//  支持 Face ID / Touch ID / 设备密码解锁
//  Fix F1-1: 无生物识别时自动降级到设备密码; 设备无密码时自动跳过
//  Fix F1-2: 生物识别锁定后显示"使用密码"按钮; 重试锁定 60 秒后自动恢复
//

import SwiftUI
import LocalAuthentication
import EhSettings

/// 安全锁屏视图
/// 应用启动时如果启用了安全功能，需要先通过认证
struct SecurityView: View {
    let onAuthenticated: () -> Void
    
    @State private var isAuthenticating = false
    @State private var authenticationContext: LAContext?
    @State private var authError: String?
    @State private var retryCount = 0
    /// 是否已被锁定 (生物识别 lockout 或重试次数过多)
    @State private var isLockedOut = false
    /// 锁定倒计时秒数
    @State private var lockoutRemaining = 0
    @State private var lockoutTimer: Timer?
    /// 设备是否完全不支持任何认证 (无生物识别+无密码)
    @State private var deviceHasNoAuth = false
    
    private let maxRetries = 5
    private let lockoutDuration = 60 // 锁定 60 秒后自动恢复
    
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var fixtureAttempts = 0
    #endif

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(EhColor.textSecondary)
                    .accessibilityHidden(true)

                Text("验证身份后继续")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("startup-lock-title")

                if deviceHasNoAuth {
                    Text("此设备未设置锁屏密码或生物识别")
                    Text("继续将关闭应用锁。")
                        .font(EhFont.caption)
                } else {
                    if let error = authError {
                        Text(error)
                            .foregroundStyle(EhColor.danger)
                            .accessibilityIdentifier("startup-lock-error")
                    }
                    if isLockedOut && lockoutRemaining > 0 {
                        Text("生物识别已暂时锁定，\(lockoutRemaining) 秒后可重试")
                            .foregroundStyle(EhColor.warning)
                    } else if retryCount > 0 && retryCount < maxRetries {
                        Text("生物识别剩余尝试：\(maxRetries - retryCount)")
                            .foregroundStyle(EhColor.textSecondary)
                    }
                }
            }
            .font(EhFont.body)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                unlockActions
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity)
            .background(EhColor.windowBackground)
        }
        .background(EhColor.windowBackground)
        .task {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.startupAdmissionFlow { return }
            #endif
            checkDeviceCapabilities()
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !deviceHasNoAuth else { return }
            if hasBiometrics { authenticateWithBiometrics() }
            else { authenticateWithPasscode() }
        }
        .onDisappear {
            authenticationContext?.invalidate()
            authenticationContext = nil
            lockoutTimer?.invalidate()
            lockoutTimer = nil
        }
    }

    @ViewBuilder
    private var unlockActions: some View {
        if deviceHasNoAuth {
            Button("关闭应用锁并继续") {
                AppSettings.shared.enableSecurity = false
                onAuthenticated()
            }
            .buttonStyle(.borderedProminent)
        } else {
            VStack(spacing: 6) {
                if hasBiometrics {
                    Button(action: authenticateWithBiometrics) {
                        Label("使用 \(biometricName) 解锁", systemImage: biometricSystemImage)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isAuthenticating || isLockedOut)
                }
                Button(action: authenticateWithPasscode) {
                    Label("使用设备密码解锁", systemImage: "lock.shield")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isAuthenticating)
                .accessibilityIdentifier("startup-lock-passcode")
            }
        }
    }

    // MARK: - 设备能力检测
    
    /// 检测设备是否支持任何认证方式
    private func checkDeviceCapabilities() {
        let context = LAContext()
        var error: NSError?
        let canAuthenticate = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        // Only an explicit missing passcode exposes the existing voluntary
        // disable action. A temporary or unknown policy error keeps the lock.
        deviceHasNoAuth = !canAuthenticate && (error as? LAError)?.code == .passcodeNotSet
    }
    
    // MARK: - 生物识别类型
    
    private var hasBiometrics: Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.startupAdmissionFlow { return false }
        #endif
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }
    
    private var biometricType: LABiometryType {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType
    }
    
    private var biometricName: String {
        switch biometricType {
        case .none:
            return "密码"
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        case .opticID:
            return "Optic ID"
        @unknown default:
            return "生物识别"
        }
    }
    
    private var biometricSystemImage: String {
        switch biometricType {
        case .none:
            return "lock.shield"
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        @unknown default:
            return "lock.shield"
        }
    }
    
    // MARK: - 认证 (生物识别)
    
    private func authenticateWithBiometrics() {
        guard !isAuthenticating else { return }
        guard !isLockedOut else { return }
        guard retryCount < maxRetries else {
            startLockout()
            return
        }
        
        isAuthenticating = true
        authError = nil
        
        let context = LAContext()
        authenticationContext = context
        context.localizedCancelTitle = "取消"
        // 不显示系统的 "输入密码" 回退按钮, 由我们自己的按钮处理
        context.localizedFallbackTitle = ""
        
        context.evaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            localizedReason: "验证身份以访问 EhViewer"
        ) { success, authenticationError in
            DispatchQueue.main.async {
                guard authenticationContext === context else { return }
                authenticationContext = nil
                isAuthenticating = false
                if success {
                    onAuthenticated()
                } else {
                    handleBiometricError(authenticationError)
                }
            }
        }
    }
    
    // MARK: - 认证 (设备密码 — Fallback)
    
    /// 使用 deviceOwnerAuthentication 策略弹出系统密码输入界面
    private func authenticateWithPasscode() {
        guard !isAuthenticating else { return }
        
        isAuthenticating = true
        authError = nil
        
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.startupAdmissionFlow {
            fixtureAttempts += 1
            completePasscodeAuthentication(success: fixtureAttempts > 1, error: LAError(.userCancel))
            return
        }
        #endif
        let context = LAContext()
        authenticationContext = context
        context.localizedCancelTitle = "取消"

        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "验证身份以访问 EhViewer"
        ) { success, authenticationError in
            DispatchQueue.main.async {
                guard authenticationContext === context else { return }
                authenticationContext = nil
                completePasscodeAuthentication(success: success, error: authenticationError)
            }
        }
    }

    private func completePasscodeAuthentication(success: Bool, error: Error?) {
        isAuthenticating = false
        if success {
            retryCount = 0
            isLockedOut = false
            lockoutTimer?.invalidate()
            lockoutTimer = nil
            onAuthenticated()
        } else if let laError = error as? LAError, laError.code == .userCancel {
            authError = "认证已取消"
        } else {
            authError = error?.localizedDescription ?? "密码认证失败"
        }
    }

    // MARK: - 错误处理
    
    private func handleBiometricError(_ error: Error?) {
        retryCount += 1
        
        guard let laError = error as? LAError else {
            authError = error?.localizedDescription
            return
        }
        
        switch laError.code {
        case .userCancel:
            // 用户取消不算重试
            retryCount -= 1
            authError = "认证已取消，请点击按钮重试"
        case .userFallback:
            // 用户选择使用密码
            retryCount -= 1
            authenticateWithPasscode()
        case .biometryNotAvailable:
            authError = "生物识别不可用，请使用密码解锁"
        case .biometryNotEnrolled:
            authError = "未设置生物识别，请使用密码解锁"
        case .biometryLockout:
            // Fix F1-2: 生物识别被系统锁定 — 引导使用密码
            authError = "生物识别已锁定。可使用密码解锁。"
            startLockout()
        case .authenticationFailed:
            if retryCount >= maxRetries {
                startLockout()
            } else {
                authError = "认证失败，请重试"
            }
        default:
            authError = laError.localizedDescription
        }
    }
    
    // MARK: - 锁定管理
    
    /// Fix F1-2: 启动锁定倒计时, 60 秒后自动恢复
    private func startLockout() {
        isLockedOut = true
        lockoutRemaining = lockoutDuration
        authError = "生物识别重试次数过多。可使用密码解锁，或等待 \(lockoutDuration) 秒。"
        
        lockoutTimer?.invalidate()
        lockoutTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            DispatchQueue.main.async {
                lockoutRemaining -= 1
                if lockoutRemaining <= 0 {
                    isLockedOut = false
                    retryCount = 0
                    authError = nil
                    lockoutTimer?.invalidate()
                    lockoutTimer = nil
                }
            }
        }
    }
}

#Preview {
    SecurityView(onAuthenticated: { print("Authenticated") })
}
