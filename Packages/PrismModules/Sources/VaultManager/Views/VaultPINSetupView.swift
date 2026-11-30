import PrismCore
import SwiftUI

public struct VaultPINSetupView: View {
    private enum PINField: Hashable {
        case newPIN
        case confirmPIN
    }

    private enum PINFeedback: Equatable {
        case success(String)
        case error(String)

        var message: String {
            switch self {
            case .success(let text), .error(let text):
                return text
            }
        }

        var isSuccess: Bool {
            if case .success = self { return true }
            return false
        }
    }

    @Bindable private var authService: BiometricAuthService
    @State private var themeEngine = PrismThemeEngine.shared
    @State private var newPIN = ""
    @State private var confirmPIN = ""
    @State private var feedback: PINFeedback?
    @State private var showRemoveConfirm = false
    @FocusState private var focusedField: PINField?

    public init(authService: BiometricAuthService = .shared) {
        self.authService = authService
    }

    private var canSubmitPIN: Bool {
        newPIN.count >= 4 && confirmPIN.count >= 4
    }

    public var body: some View {
        let tokens = themeEngine.tokens
        Form {
            Section {
                SecureField("New PIN (4+ digits)", text: $newPIN)
                    .keyboardType(.numberPad)
                    .textContentType(.newPassword)
                    .focused($focusedField, equals: .newPIN)
                    .prismGlassListRow()

                SecureField("Confirm PIN", text: $confirmPIN)
                    .keyboardType(.numberPad)
                    .textContentType(.newPassword)
                    .focused($focusedField, equals: .confirmPIN)
                    .prismGlassListRow()

                Button(authService.hasConfiguredPIN ? "Update Custom PIN" : "Save Custom PIN") {
                    focusedField = nil
                    savePIN()
                }
                .disabled(!canSubmitPIN)
                .prismGlassListRow()
            } header: {
                Text("Custom Backup PIN")
            } footer: {
                Text("Stored as a salted PBKDF2-HMAC-SHA256 hash in iOS Keychain. Works as a fallback alongside \(authService.biometryLabel).")
            }

            if let feedback {
                Section {
                    Label(
                        feedback.message,
                        systemImage: feedback.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(feedback.isSuccess ? .green : tokens.destructive)
                    .prismGlassListRow()
                }
            }

            if authService.hasConfiguredPIN {
                Section {
                    Button("Remove Custom PIN", role: .destructive) {
                        focusedField = nil
                        showRemoveConfirm = true
                    }
                    .prismGlassListRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .prismThemedScrollChrome()
        .contentMargins(.bottom, 100, for: .scrollContent)
        .navigationTitle("Private Vault PIN")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    focusedField = nil
                }
                .fontWeight(.semibold)
            }
        }
        .confirmationDialog(
            "Remove Custom PIN?",
            isPresented: $showRemoveConfirm,
            titleVisibility: .visible
        ) {
            Button("Remove PIN", role: .destructive) {
                removePIN()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Private Vault will rely solely on \(authService.biometryLabel) until you configure a new PIN.")
        }
    }

    private func savePIN() {
        guard newPIN == confirmPIN else {
            feedback = .error("PIN entries do not match.")
            return
        }
        let candidatePIN = newPIN
        Task { @MainActor in
            if !authService.isPrivateUnlocked {
                let ok = await authService.authenticate(reason: "Authenticate to update your Private Vault PIN")
                guard ok else {
                    feedback = .error(authService.lastErrorMessage ?? "Authentication required to save PIN.")
                    return
                }
            }
            if authService.configurePIN(candidatePIN) {
                newPIN = ""
                confirmPIN = ""
                feedback = .success("Custom Private Vault PIN saved securely in Keychain.")
            } else {
                feedback = .error(authService.lastErrorMessage ?? "Failed to save PIN.")
            }
        }
    }

    private func removePIN() {
        Task { @MainActor in
            if !authService.isPrivateUnlocked {
                let ok = await authService.authenticate(reason: "Authenticate to remove your Private Vault PIN")
                guard ok else {
                    feedback = .error(authService.lastErrorMessage ?? "Authentication required to remove PIN.")
                    return
                }
            }
            if authService.removeConfiguredPIN() {
                newPIN = ""
                confirmPIN = ""
                feedback = .success("Custom PIN removed.")
            } else {
                feedback = .error(authService.lastErrorMessage ?? "Failed to remove PIN.")
            }
        }
    }
}
