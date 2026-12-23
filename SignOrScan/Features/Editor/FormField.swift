import CoreGraphics
import Foundation

enum FieldKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case signature, initials, date, name, text

    var id: String { rawValue }

    var title: String {
        switch self {
        case .signature: "Signature"
        case .initials: "Initials"
        case .date: "Date"
        case .name: "Name"
        case .text: "Text"
        }
    }

    var symbol: String {
        switch self {
        case .signature: "signature"
        case .initials: "pencil.and.scribble"
        case .date: "calendar"
        case .name: "person"
        case .text: "textformat"
        }
    }

    var usesInk: Bool { self == .signature || self == .initials }

    /// Only labels that clearly refer to the signer are auto-filled. A "date of birth" or
    /// "child's name" blank stays free text so it is never filled with the wrong value.
    static func classify(_ label: String) -> FieldKind {
        let text = label.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet(charactersIn: ":*()_"))
            .joined(separator: " ")
            .split(separator: " ")
            .joined(separator: " ")
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        if matches(#"\binitials?\b"#) { return .initials }
        if matches(#"\bdate(d)?\b"#) {
            return matches(#"^(today'?s |signing |signature )?date(d)?( signed| of signature| of signing| signature)?$"#)
                ? .date : .text
        }
        if matches(#"\b(signature|sign here|signed by)\b"#) || text == "x" { return .signature }
        if matches(#"^(your |full |print |printed |print full |signer'?s? )?name( print| printed)?$"#)
            || matches(#"^name of signer$"#) { return .name }
        return .text
    }
}

/// A fillable blank on a page. `bounds` is the writing area in page coordinates;
/// `right` and `down` are the page-space reading directions of the form.
struct FormField: Equatable, Sendable {
    let pageIndex: Int
    let bounds: CGRect
    let kind: FieldKind
    let label: String
    var right = CGVector(dx: 1, dy: 0)
    var down = CGVector(dx: 0, dy: -1)
}
