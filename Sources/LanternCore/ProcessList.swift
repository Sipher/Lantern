import Darwin
import Foundation

/// Every process on this Mac and the file it runs, straight from the kernel.
enum ProcessList {
    static func all() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(0, got))).filter { $0 > 0 }
    }

    /// The most `proc_pidpath` takes.
    private static let longestPath = 4 * Int(MAXPATHLEN)

    static func path(of pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: longestPath)
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : nil
    }

    /// Processes whose program file is inside `folder`, a real path that ends in a slash. One buffer
    /// and no strings: this looks at every process every few seconds, during a game too.
    static func inside(_ folder: String) -> [pid_t] {
        var path = [CChar](repeating: 0, count: longestPath)
        return all().filter { proc_pidpath($0, &path, UInt32(path.count)) > 0 && strncmp(path, folder, folder.utf8.count) == 0 }
    }
}
