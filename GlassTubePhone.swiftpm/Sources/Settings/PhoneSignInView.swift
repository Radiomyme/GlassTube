import GlassTubeKit
import SwiftUI

/// Signing in with Google's device code, as on Apple TV: the activation page opens in Safari
/// with the code filled in, and the app signs in as soon as it's approved there.
struct PhoneSignInView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsError = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Image(systemName: AppSymbol.personCircle)
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                Text("Sign in to GlassTube").font(.title.bold())
                if let info = auth.pendingActivation {
                    activation(info)
                } else {
                    ProgressView("Connecting to Google…")
                }
                Spacer()
            }
            .padding(24)
            .padding(.top, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        auth.cancelSignIn()
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        // A form sheet on iPad, not the whole screen; on iPhone, a sheet as before.
        .presentationSizing(.form)
        .alert("Sign-In Failed", isPresented: $showsError, presenting: auth.error) { _ in
            Button("Try Again") { Task { await auth.beginSignIn() } }
            // Nothing runs after a failure: staying would leave "Connecting to Google…" spinning.
            Button("Cancel", role: .cancel) {
                auth.error = nil
                auth.cancelSignIn()
                dismiss()
            }
        } message: { error in
            Text(error.localizedDescription)
        }
        .onChange(of: auth.error != nil) { _, hasError in if hasError { showsError = true } }
        .onChange(of: auth.isSignedIn) { _, signedIn in if signedIn { dismiss() } }
        .task { await auth.beginSignIn() }
        .onDisappear { if !auth.isSignedIn { auth.cancelSignIn() } }
    }

    private func activation(_ info: AuthService.ActivationInfo) -> some View {
        VStack(spacing: 20) {
            Text("Open Google's activation page and enter this code, or let GlassTube open it with the code filled in.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text(info.userCode)
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .tracking(3)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .textSelection(.enabled)
                .padding(.vertical, 14)
                .padding(.horizontal, 24)
                .background(.quaternary, in: .rect(cornerRadius: 14))
            Button {
                UIPasteboard.general.string = info.userCode
                openURL(activationURL(info))
            } label: {
                Label("Copy Code and Open Google", systemImage: AppSymbol.share)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text(info.verificationURL.absoluteString).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ProgressView()
                Text("Waiting for authorisation…").font(.footnote).foregroundStyle(.secondary)
            }
            Text(timerInterval: Date.now...max(Date.now, info.expiresAt), countsDown: true)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    /// The activation page with the code in its query, as the Apple TV's QR code opens it.
    private func activationURL(_ info: AuthService.ActivationInfo) -> URL {
        guard var components = URLComponents(url: info.verificationURL, resolvingAgainstBaseURL: false) else {
            return info.verificationURL
        }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "user_code", value: info.userCode)]
        return components.url ?? info.verificationURL
    }
}
