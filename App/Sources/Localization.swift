import Foundation

extension String {
    /// This text in the user's language, for strings built outside SwiftUI literals
    /// (labels from DeskmatesCore, values passed around as String). Unknown text stays as it is.
    var loc: String { Bundle.main.localizedString(forKey: self, value: self, table: nil) }
}
