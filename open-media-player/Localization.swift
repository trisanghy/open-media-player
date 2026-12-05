import Foundation
struct TranslationCatalog: Decodable {
    let languages: [String:String]
    let enabled: [String]
    let strings: [String:[String:String]]
}
enum I18n {
    static let catalog: TranslationCatalog = {
        let fallback=TranslationCatalog(languages:["en":"English"],enabled:["en"],strings:[:])
        guard let url=Bundle.main.url(forResource:"catalog",withExtension:"json"),
              let data=try? Data(contentsOf:url),let c=try? JSONDecoder().decode(TranslationCatalog.self,from:data) else {return fallback}
        return c
    }()
    static var language: String {
        let saved=UserDefaults.standard.string(forKey:"media.uiLanguage") ?? "en"
        return catalog.enabled.contains(saved) ? saved:"en"
    }
    static func text(_ key:String,_ args:String...)->String {
        var value=catalog.strings[language]?[key] ?? catalog.strings["en"]?[key] ?? key
        for (i,arg) in args.enumerated(){value=value.replacingOccurrences(of:"{\(i)}",with:arg)}
        return value
    }
    static func message(_ source:String)->String {
        if let direct=catalog.strings[language]?[source]{return direct}
        let dict=(catalog.strings["en"] ?? [:]).merging(catalog.strings[language] ?? [:]){_,translated in translated}
        for key in dict.keys.sorted(by:{$0.count>$1.count}) {
            if key.hasSuffix(" "),source.hasPrefix(key){return (dict[key] ?? key)+source.dropFirst(key.count)}
            if key.contains("{0}") {
                let parts=key.components(separatedBy:"{0}")
                if parts.count==2,!parts[1].contains("{1}"),source.hasPrefix(parts[0]),source.hasSuffix(parts[1]),source.count>=parts[0].count+parts[1].count {
                    return (dict[key] ?? key).replacingOccurrences(of:"{0}",with:String(source.dropFirst(parts[0].count).dropLast(parts[1].count)))
                }
            }
        }
        return source
    }
}
