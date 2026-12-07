import Foundation
import TsumigeyaCore

func L(_ key: String) -> String {
    guard let code = InterfaceLanguageStore.shared.resolved.localizationCode else {
        return key
    }
    if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
       let bundle = Bundle(path: path) {
        let translated = bundle.localizedString(forKey: key, value: nil, table: nil)
        if translated != key { return translated }
    }
    return L10n.string(key)
}

func L(_ key: String, _ args: CVarArg...) -> String {
    let format = L(key)
    return String(format: format, locale: InterfaceLanguageStore.shared.resolved.locale, arguments: args)
}
