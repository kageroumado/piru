import Foundation

/// Where the audit exports write their Markdown: `<repo>/Audits/` when an export was asked for
/// (`PIRU_AUDIT_EXPORT` or `PIRU_AUDIT_EXPORT_ALL`), else a temporary folder. Export from the
/// simulator: the Mac test host is sandboxed and cannot write to the checkout.
enum AuditExportFolder {
    /// `pipeline/xc.py` compiles a mirror of the checkout, so `#filePath` names the mirror; the
    /// script passes the checkout in `PIRU_REPO_ROOT`.
    static func make(file: StaticString = #filePath) throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let exports = environment["PIRU_AUDIT_EXPORT"] != nil || environment["PIRU_AUDIT_EXPORT_ALL"] != nil
        let root = if !exports {
            FileManager.default.temporaryDirectory
        } else if let checkout = environment["PIRU_REPO_ROOT"] {
            URL(fileURLWithPath: checkout)
        } else {
            URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        }
        let folder = root.appending(path: "Audits", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
