//
//  fetchkcache.swift
//  Tsush1ma
//
//  Created by ruter on 12.05.26.
//

import Foundation
import Darwin

func syskcpath() -> String? {
    guard let hash = getbmhash() else { return nil }
    return "/private/preboot/\(hash)/System/Library/Caches/com.apple.kernelcaches/kernelcache"
}

func larakcpath() -> String? {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
    return docs.appendingPathComponent("kernelcache").path
}

// MARK: - Redirect target ("fake read") selection

// A vnode keeps its UBC page cache. Reusing the same fake path for a second
// redirected read returns the bytes of the file fetched before. So every fetch
// needs a fake path (vnode) that was never read during this boot.

private func awBootTime() -> String {
    var tv = timeval()
    var size = MemoryLayout<timeval>.size
    var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
    if sysctl(&mib, 2, &tv, &size, nil, 0) == 0 {
        return "\(tv.tv_sec)"
    }
    return "0"
}

private func awUsedFakePaths() -> Set<String> {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
    let url = docs.appendingPathComponent("aw_used_fakes.txt")
    guard let txt = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    let lines = txt.split(separator: "\n").map(String.init)
    guard lines.first == awBootTime() else { return [] }
    return Set(lines.dropFirst())
}

private func awMarkFakePathUsed(_ path: String) {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
    var used = awUsedFakePaths()
    used.insert(path)
    let body = ([awBootTime()] + used.sorted()).joined(separator: "\n") + "\n"
    try? body.write(to: docs.appendingPathComponent("aw_used_fakes.txt"), atomically: true, encoding: .utf8)
}

private let awCryptexCoreServices = "/private/preboot/Cryptexes/OS/System/Library/CoreServices"

private func awPickFakePath() -> String? {
    let used = awUsedFakePaths()
    let cryptex = "/private/preboot/Cryptexes/OS"
    var fresh: [String] = []
    let dirs = [cryptex + "/usr/lib", cryptex + "/usr/libexec", awCryptexCoreServices]
    for d in dirs {
        if let names = try? FileManager.default.contentsOfDirectory(atPath: d) {
            globallogger.log("(fakepath) \(d): \(names.count) entries")
            for n in names where !n.hasPrefix(".") {
                let p = d + "/" + n
                if !used.contains(p) { fresh.append(p) }
            }
        } else {
            globallogger.log("(fakepath) listdir \(d) failed errno=\(errno)")
        }
    }
    // Random order so a reinstall (which drops the local used list) picks a
    // different vnode with high probability and does not hit a stale UBC cache.
    fresh.shuffle()
    for c in fresh {
        if access(c, R_OK) == 0 {
            awMarkFakePathUsed(c)
            globallogger.log("(fakepath) picked \(c)")
            return c
        }
    }
    // Last resort: CoreServices plists.
    for c in [awCryptexCoreServices + "/SystemVersion.plist", awCryptexCoreServices + "/RestoreVersion.plist"] {
        if !used.contains(c) && access(c, R_OK) == 0 {
            awMarkFakePathUsed(c)
            globallogger.log("(fakepath) picked fallback \(c)")
            return c
        }
    }
    globallogger.log("(fakepath) no usable fake path (errno=\(errno))")
    return nil
}

// Read srcpath through a redirect of a fresh fake vnode (path based, proven
// working). logs errno on failure.
func readViaRedirect(srcpath: String, outpath: String) -> Bool {
    guard let fakeread = awPickFakePath() else {
        globallogger.log("(redirect) no fake path for \(srcpath)")
        return false
    }
    unlink(outpath)

    var ogvn: UInt64 = 0
    var ogvd: UInt64 = 0
    let redirect = srcpath.withCString { cPath in
        vn_fileredirect(fakeread, cPath, &ogvn, &ogvd)
    }
    if !redirect {
        globallogger.log("(redirect) vn_fileredirect failed for \(srcpath) errno=\(errno)")
        return false
    }

    let src = open(fakeread, O_RDONLY)
    if src < 0 {
        let e = errno
        vn_fileunredirect(ogvn, ogvd)
        globallogger.log("(redirect) open fake path failed errno=\(e)")
        return false
    }
    let dst = open(outpath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    if dst < 0 {
        let e = errno
        close(src)
        vn_fileunredirect(ogvn, ogvd)
        globallogger.log("(redirect) open output failed errno=\(e)")
        return false
    }

    defer {
        close(src)
        close(dst)
        vn_fileunredirect(ogvn, ogvd)
    }

    var buffer = [UInt8](repeating: 0, count: 0x4000)
    let bufferSize = buffer.count
    var totalBytes = 0
    while true {
        let n = buffer.withUnsafeMutableBytes { rawBuffer in
            read(src, rawBuffer.baseAddress!, bufferSize)
        }
        if n < 0 {
            globallogger.log("(redirect) read failed errno=\(errno)")
            return false
        }
        if n == 0 { break }
        var written = 0
        while written < n {
            let w = buffer.withUnsafeBytes { rawBuffer in
                write(dst, rawBuffer.baseAddress!.advanced(by: written), n - written)
            }
            if w <= 0 {
                globallogger.log("(redirect) write failed errno=\(errno)")
                return false
            }
            written += w
        }
        totalBytes += n
    }
    globallogger.log("(redirect) copied \(totalBytes) bytes for \(srcpath)")
    return totalBytes > 0 && FileManager.default.fileExists(atPath: outpath)
}

func fetchkcache() -> Bool {
    guard ds_is_ready(),
          ds_get_our_proc() != 0,
          ds_get_our_task() != 0,
          off_proc_p_fd != 0,
          off_filedesc_fd_ofiles != 0,
          off_fileproc_fp_glob != 0,
          off_fileglob_fg_data != 0,
          off_vnode_v_data != 0,
          off_namecache_nc_vp != 0,
          off_namecache_nc_child_tqe_next != 0 else {
        globallogger.log("(fetchkcache) exploit, self proc/task, or offsets not ready")
        return false
    }

    guard let kcpath = syskcpath() else {
        globallogger.log("(fetchkcache) failed to get kernelcache path")
        return false
    }

    guard let outpath = larakcpath() else {
        globallogger.log("(fetchkcache) failed to get output path")
        return false
    }

    if !readViaRedirect(srcpath: kcpath, outpath: outpath) {
        return false
    }

    guard let handle = FileHandle(forReadingAtPath: outpath) else {
        globallogger.log("(fetchkcache) kernelcache output missing")
        return false
    }

    let magic = handle.readData(ofLength: 2)
    handle.closeFile()

    globallogger.log("(fetchkcache) magic=\(magic.map { String(format: "%02x", $0) }.joined())")
    guard magic.count == 2, magic[magic.startIndex] == 0x30, magic[magic.index(after: magic.startIndex)] == 0x84 else {
        globallogger.log("(fetchkcache) invalid kernelcache output (keeping file for inspection)")
        return false
    }

    globallogger.log("(fetchkcache) kernelcache fetch success!")
    return true
}

// Copy one file from /private/preboot/<boot-manifest-hash>/<rel> into Documents/<outName>.
func copyPrebootFile(rel: String, outName: String) -> Bool {
    guard ds_is_ready(),
          ds_get_our_proc() != 0,
          ds_get_our_task() != 0,
          off_proc_p_fd != 0,
          off_filedesc_fd_ofiles != 0,
          off_fileproc_fp_glob != 0,
          off_fileglob_fg_data != 0,
          off_vnode_v_data != 0,
          off_namecache_nc_vp != 0,
          off_namecache_nc_child_tqe_next != 0 else {
        globallogger.log("(prebootfile) exploit or offsets not ready")
        return false
    }
    guard let hash = getbmhash() else {
        globallogger.log("(prebootfile) failed to get preboot hash")
        return false
    }
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
        return false
    }
    let srcpath = "/private/preboot/\(hash)/\(rel)"
    let outpath = docs.appendingPathComponent(outName).path
    if !readViaRedirect(srcpath: srcpath, outpath: outpath) {
        globallogger.log("(prebootfile) failed for \(rel)")
        return false
    }
    globallogger.log("(prebootfile) \(outName) fetched")
    return true
}

func fetchsptmtxm() -> Bool {
    let s = copyPrebootFile(rel: "usr/standalone/firmware/FUD/Ap,SecurePageTableMonitor.img4", outName: "sptm.img4")
    let t = copyPrebootFile(rel: "usr/standalone/firmware/FUD/Ap,TrustedExecutionMonitor.img4", outName: "txm.img4")
    globallogger.log("(research) sptm/txm fetch sptm=\(s) txm=\(t)")
    return s && t
}
