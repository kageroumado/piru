// The keyed `LocalizedStringResource(_:defaultValue:comment:)` the shared code uses where one
// English word must translate apart from its other uses ("Strength" for a drink's ABV,
// "Common" for the Library list). Skip's bridge takes that defaultValue as an
// AndroidStringInterpolation, which a string literal does not convert to.

#if os(Android)
    import SkipAndroidBridge

    extension AndroidLocalizedStringResource {
        nonisolated init(_ key: StaticString, defaultValue: String, comment: StaticString? = nil) {
            var value = AndroidStringInterpolation(literalCapacity: defaultValue.count, interpolationCount: 0)
            value.appendLiteral(defaultValue)
            self.init(key, defaultValue: value, comment: comment)
        }
    }
#endif
