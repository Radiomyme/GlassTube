import Foundation
import Observation
import SmartTubeCore
import os

#if os(iOS) && canImport(FoundationModels)
import FoundationModels
#endif

private let providerLog = Logger(subsystem: appSubsystem, category: "Intelligence")

// MARK: - TasteIntelligenceProvider
//
// Which `TasteIntelligence` writes the local profile's texts, and why: on an iPhone with Apple
// Intelligence ready and "Use Apple Intelligence" on, the on-device model (its answers checked by
// `FallbackTasteIntelligence`); otherwise, and always on Apple TV, the templates.
// `status` drives the line under the setting.

@MainActor
@Observable
public final class TasteIntelligenceProvider {
    /// Why the on-device model is used or not.
    public private(set) var status: IntelligenceStatus = .unavailableOnThisDevice
    /// What writes the texts now.
    public private(set) var active: any TasteIntelligence = TemplateTasteIntelligence()

    /// "Use Apple Intelligence" (`AppSettings.appleIntelligenceEnabled`).
    @ObservationIgnored private var enabled: Bool
    @ObservationIgnored private let locale: Locale

    public init(enabled: Bool, locale: Locale = .autoupdatingCurrent) {
        self.enabled = enabled
        self.locale = locale
        refresh()
    }

    /// The setting changed: recomputes `status` and `active`.
    public func update(enabled: Bool) {
        self.enabled = enabled
        refresh()
    }

    /// Recomputes `status` and `active`: Apple Intelligence may have been turned on, or its model
    /// downloaded, since the last check.
    public func refresh() {
        // `active` follows `status` alone, so an unchanged status keeps it (and its observers).
        let next = Self.currentStatus(enabled: enabled, locale: locale)
        guard next != status else { return }
        providerLog.notice("intelligence status: \(String(describing: next), privacy: .public)")
        status = next
        active = Self.intelligence(for: next)
    }

    private static func intelligence(for status: IntelligenceStatus) -> any TasteIntelligence {
        #if os(iOS) && canImport(FoundationModels)
        if status == .available {
            return FallbackTasteIntelligence(primary: FoundationModelsTasteIntelligence())
        }
        #endif
        return TemplateTasteIntelligence()
    }

    private static func currentStatus(enabled: Bool, locale: Locale) -> IntelligenceStatus {
        #if os(iOS) && canImport(FoundationModels)
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            guard enabled else { return .turnedOff }
            return model.supportsLocale(locale) ? .available : .unsupportedLanguage
        case .unavailable(.deviceNotEligible):
            // Before the switch's state: the setting is hidden on such a device.
            return .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled):
            return enabled ? .appleIntelligenceNotEnabled : .turnedOff
        case .unavailable(.modelNotReady):
            return enabled ? .modelNotReady : .turnedOff
        case .unavailable:
            // `UnavailableReason` isn't frozen: a reason added later.
            return enabled ? .modelNotReady : .turnedOff
        }
        #else
        return .unavailableOnThisDevice
        #endif
    }
}
