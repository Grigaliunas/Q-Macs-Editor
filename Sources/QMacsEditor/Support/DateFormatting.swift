import Foundation

extension Date {
    var qmacsSidebarTimestamp: String {
        formatted(date: .abbreviated, time: .shortened)
    }
}
