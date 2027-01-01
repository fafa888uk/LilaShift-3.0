// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Standalone copy helper for the kernel lab app.
///
/// The channel layer resolves its bilingual strings through
/// `LilaCopy.localized`, which in the shipping app is backed by
/// the app's in-app language selection and its shared
/// localization stack. The lab app is deliberately decoupled
/// from that stack, so it carries this small equivalent with the
/// same contract: Chinese on Chinese systems (Simplified as
/// written, converted for Traditional), English otherwise. The
/// lab follows the system language only; it has no language
/// picker of its own.
enum LilaCopy {
    static func localized(_ chinese: String, _ english: String) -> String {
        let selection = Locale.preferredLanguages.first ?? "en"
        guard selection.hasPrefix("zh") else { return english }
        guard selection.hasPrefix("zh-Hant") else { return chinese }
        return chinese.applyingTransform(
            StringTransform("Hans-Hant"), reverse: false) ?? chinese
    }
}
