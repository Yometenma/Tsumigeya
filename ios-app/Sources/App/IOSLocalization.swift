import Foundation
import TsumigeyaCore

func L(_ key: String) -> String {
    let language = InterfaceLanguageStore.shared.language
    let translated = L10n.string(key, language: language, bundle: Bundle.main)
    if translated != key { return translated }
    return L10n.string(key)
}

func L(_ key: String, _ args: CVarArg...) -> String {
    let format = L(key)
    return String(format: format, locale: InterfaceLanguageStore.shared.resolved.locale, arguments: args)
}
