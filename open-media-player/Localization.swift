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
    // A view that already observes its language can share immutable lookup
    // tables across its rows and presentation modifiers. Keep the original
    // dynamic API for callers without a live language binding.
    struct ViewTranslations {
        fileprivate let selected:[String:String]
        fileprivate let english:[String:String]
        func text(_ key:String,_ args:String...)->String {
            var value=selected[key] ?? english[key] ?? key
            for (i,arg) in args.enumerated(){value=value.replacingOccurrences(of:"{\(i)}",with:arg)}
            return value
        }
    }
    static func viewTranslations(_ requested:String)->ViewTranslations {
        let selected=catalog.enabled.contains(requested) ? requested:"en"
        return ViewTranslations(selected:catalog.strings[selected] ?? [:],english:catalog.strings["en"] ?? [:])
    }
    // The catalog is immutable for the lifetime of the process. Compile only
    // rules that can actually match dynamic messages, once per language.
    private struct MessageRule {
        let prefix: String
        let suffix: String?
        let prefixLength: Int
        let suffixLength: Int
        let translation: String

        func match(_ source: String) -> String? {
            guard source.hasPrefix(prefix) else { return nil }
            guard let suffix = suffix else {
                return translation + source.dropFirst(prefixLength)
            }
            guard source.hasSuffix(suffix),
                  source.count >= prefixLength + suffixLength else { return nil }
            let argument = String(source.dropFirst(prefixLength).dropLast(suffixLength))
            return translation.replacingOccurrences(of:"{0}",with:argument)
        }
    }
    // Preserve the original rule priority, including templates with no
    // literal prefix, while skipping rules that cannot match the first
    // Character of a message. Catalog indexes are immutable and bounded.
    private struct MessageRuleIndex {
        let wildcard:[MessageRule]
        let byFirst:[Character:[MessageRule]]
        init(_ rules:[MessageRule]){
            wildcard=rules.filter{$0.prefix.isEmpty}
            let initials=Set(rules.compactMap{$0.prefix.first})
            byFirst=Dictionary(uniqueKeysWithValues:initials.map{initial in
                (initial,rules.filter{$0.prefix.isEmpty || $0.prefix.first==initial})
            })
        }
        func candidates(_ source:String)->[MessageRule]{
            source.first.flatMap{byFirst[$0]} ?? wildcard
        }
    }
    private static let messageRules: [String:MessageRuleIndex] = {
        let languages = Set(catalog.enabled + ["en"])
        return Dictionary(uniqueKeysWithValues: languages.map { language in
            let dict = (catalog.strings["en"] ?? [:]).merging(catalog.strings[language] ?? [:]) { _,translated in translated }
            let candidates = dict.keys.filter { $0.hasSuffix(" ") || $0.contains("{0}") }
                .map { (key:$0, length:$0.count) }
                .sorted { $0.length > $1.length }
            var rules: [MessageRule] = []
            for candidate in candidates {
                let key = candidate.key
                let translation = dict[key] ?? key
                if key.hasSuffix(" ") {
                    rules.append(MessageRule(prefix:key,suffix:nil,prefixLength:candidate.length,suffixLength:0,translation:translation))
                }
                if key.contains("{0}") {
                    let parts = key.components(separatedBy:"{0}")
                    if parts.count == 2, !parts[1].contains("{1}") {
                        rules.append(MessageRule(prefix:parts[0],suffix:parts[1],prefixLength:parts[0].count,suffixLength:parts[1].count,translation:translation))
                    }
                }
            }
            return (language,MessageRuleIndex(rules))
        })
    }()
    static func message(_ source:String)->String {
        let selected = language
        if let direct = catalog.strings[selected]?[source] { return direct }
        for rule in messageRules[selected]?.candidates(source) ?? [] {
            if let result = rule.match(source) { return result }
        }
        return source
    }
}
