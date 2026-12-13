import Darwin
import Foundation

enum UserDirectories {
    /// POSIX account data identifies the user's home even when Foundation maps home into the sandbox.
    static var home: URL {
        if let account = getpwuid(getuid()), let path = account.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
