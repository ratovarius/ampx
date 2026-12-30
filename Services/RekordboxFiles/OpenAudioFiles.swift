import Darwin
import Foundation

private let audioExtensions: Set = ["mp3", "wav", "aif", "aiff", "flac", "m4a", "mp4", "aac"]

/// The audio files a process has open. Sorted, no duplicates.
func openAudioFiles(pid: pid_t) -> [String] {
    let stride = MemoryLayout<proc_fdinfo>.stride
    // Room for files opened between the two calls.
    let capacity = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / stride + 16
    var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(capacity * stride))
    guard size > 0 else { return [] }

    var paths: Set<String> = []
    for descriptor in descriptors.prefix(Int(size) / stride) where descriptor.proc_fdtype == PROX_FDTYPE_VNODE {
        var info = vnode_fdinfowithpath()
        let expected = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, expected) == expected else { continue }
        let path = withUnsafeBytes(of: &info.pvip.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        if audioExtensions.contains((path as NSString).pathExtension.lowercased()) {
            paths.insert(path)
        }
    }
    return paths.sorted()
}
