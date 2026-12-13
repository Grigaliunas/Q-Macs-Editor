import Darwin
import Foundation

/// Private temporary files and atomic replacement inside an already authorized directory.
enum PrivateFileStorage {
    static func replace(_ data: Data, at url: URL) throws {
        try withStagedFile(data, in: url.deletingLastPathComponent()) { staged in
            guard Darwin.rename(staged.path, url.path) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    }

    /// Pin the inode, reject links and special files, and bound growth while reading.
    static func read(at url: URL, maxBytes: Int, prefixLimit: Int? = nil) throws -> Data {
        guard maxBytes >= 0, maxBytes < Int.max else { throw CocoaError(.fileReadTooLarge) }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { Darwin.close(descriptor) }
        var attributes = stat()
        guard Darwin.fstat(descriptor, &attributes) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard attributes.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
        guard attributes.st_size >= 0, attributes.st_size <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        if let prefixLimit {
            guard prefixLimit > 0, prefixLimit <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
            return try handle.read(upToCount: prefixLimit) ?? Data()
        }
        var data = Data()
        data.reserveCapacity(Int(attributes.st_size))
        while let chunk = try handle.read(upToCount: min(256 * 1024, maxBytes - data.count + 1)), !chunk.isEmpty {
            guard chunk.count <= maxBytes - data.count else { throw CocoaError(.fileReadTooLarge) }
            data.append(chunk)
        }
        return data
    }

    static func withStagedFile(_ data: Data, in directory: URL, perform: (URL) throws -> Void) throws {
        let temporaryURL = directory.appendingPathComponent(".qmacs-\(UUID().uuidString).tmp")
        let descriptor = Darwin.open(temporaryURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer {
            Darwin.close(descriptor)
            Darwin.unlink(temporaryURL.path)
        }
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(descriptor, base.advanced(by: offset), rawBuffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                guard written > 0 else {
                    throw CocoaError(.fileWriteUnknown)
                }
                offset += written
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        try perform(temporaryURL)
    }
}
