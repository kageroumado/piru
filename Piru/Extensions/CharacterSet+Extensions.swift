import Foundation

extension CharacterSet {
    /// `.urlQueryAllowed` minus `&`, `+`, `=` and `;`, which a server reads as
    /// query syntax. Use it for any value placed inside a query string, so a
    /// name like "BPC-157 + TB-500" arrives with its `+` intact rather than as
    /// a space.
    static let urlQueryValueAllowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=;"))
}
