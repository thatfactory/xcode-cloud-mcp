import Foundation

/// Only explicitly selected diagnostics may cross the stdio boundary.
struct Failure: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}
