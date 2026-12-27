//
//  fetchkcache.swift
//  lara
//
//  Created by ruter on 12.05.26.
//

import Foundation

func syskcpath() -> String? {
    guard let hash = getbmhash() else { return nil }
    return "/private/preboot/\(hash)/System/Library/Caches/com.apple.kernelcaches/kernelcache"
}

func larakcpath() -> String? {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
    return docs.appendingPathComponent("kernelcache").path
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

    // Use a fresh empty file in Documents as the redirect target vnode.
    // A reused vnode keeps its old UBC page cache, so a second redirect on the
    // same path returns the previous file's bytes.
    guard let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
        return false
    }
    let fakeread = docsDir.appendingPathComponent("aw_fake_\(UUID().uuidString).bin").path
    FileManager.default.createFile(atPath: fakeread, contents: Data())
    defer { unlink(fakeread) }

    unlink(outpath)

    // Open the temp fd BEFORE the v_data swap; open() after the swap fails.
    let src = open(fakeread, O_RDONLY)
    if src < 0 {
        globallogger.log("(fetchkcache) failed to open temp vnode")
        return false
    }

    var ogvn: UInt64 = 0
    var ogvd: UInt64 = 0

    let redirect = kcpath.withCString { kcCString in
        vn_fdredirect(src, kcCString, &ogvn, &ogvd)
    }
    if !redirect {
        close(src)
        globallogger.log("(fetchkcache) failed to redirect vnode")
        return false
    }

    let dst = open(outpath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    if dst < 0 {
        close(src)
        vn_fileunredirect(ogvn, ogvd)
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
            globallogger.log("(fetchkcache) failed to read kernelcache")
            return false
        }

        if n == 0 {
            break
        }

        var written = 0
        while written < n {
            let w = buffer.withUnsafeBytes { rawBuffer in
                write(dst, rawBuffer.baseAddress!.advanced(by: written), n - written)
            }

            if w <= 0 {
                globallogger.log("(fetchkcache) failed to write kernelcache")
                return false
            }

            written += w
        }

        totalBytes += n
    }

    if !FileManager.default.fileExists(atPath: outpath) || totalBytes == 0 {
        globallogger.log("(fetchkcache) kernelcache output missing")
        return false
    }

    guard let handle = FileHandle(forReadingAtPath: outpath) else {
        globallogger.log("(fetchkcache) kernelcache output missing")
        return false
    }

    let magic = handle.readData(ofLength: 2)
    handle.closeFile()

    globallogger.log("(fetchkcache) copied \(totalBytes) bytes, magic=\(magic.map { String(format: "%02x", $0) }.joined())")
    guard magic.count == 2, magic[magic.startIndex] == 0x30, magic[magic.index(after: magic.startIndex)] == 0x84 else {
        globallogger.log("(fetchkcache) invalid kernelcache output (keeping file for inspection)")
        return false
    }

    globallogger.log("(fetchkcache) kernelcache fetch success!")
    return true
}

// Copy one file from /private/preboot/<boot-manifest-hash>/<rel> into Documents/<outName>
// using the same vnode redirect trick as fetchkcache().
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
    // Fresh vnode per file: a reused fake path would hit its UBC page cache
    // and return bytes of the file that was fetched before.
    let fakeread = docs.appendingPathComponent("aw_fake_\(UUID().uuidString).bin").path
    FileManager.default.createFile(atPath: fakeread, contents: Data())
    defer { unlink(fakeread) }

    unlink(outpath)

    // Open the temp fd BEFORE the v_data swap; open() after the swap fails.
    let src = open(fakeread, O_RDONLY)
    if src < 0 {
        globallogger.log("(prebootfile) failed to open temp vnode for \(rel)")
        return false
    }

    var ogvn: UInt64 = 0
    var ogvd: UInt64 = 0
    let redirect = srcpath.withCString { cPath in
        vn_fdredirect(src, cPath, &ogvn, &ogvd)
    }
    if !redirect {
        close(src)
        globallogger.log("(prebootfile) failed to redirect vnode for \(rel)")
        return false
    }
    let dst = open(outpath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    if dst < 0 {
        close(src)
        vn_fileunredirect(ogvn, ogvd)
        globallogger.log("(prebootfile) open output failed for \(outName)")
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
        if n < 0 { return false }
        if n == 0 { break }
        var written = 0
        while written < n {
            let w = buffer.withUnsafeBytes { rawBuffer in
                write(dst, rawBuffer.baseAddress!.advanced(by: written), n - written)
            }
            if w <= 0 { return false }
            written += w
        }
        totalBytes += n
    }
    if totalBytes == 0 || !FileManager.default.fileExists(atPath: outpath) {
        globallogger.log("(prebootfile) \(outName) empty or missing")
        return false
    }
    globallogger.log("(prebootfile) \(outName) fetched: \(totalBytes) bytes")
    return true
}

func fetchsptmtxm() -> Bool {
    let s = copyPrebootFile(rel: "usr/standalone/firmware/FUD/Ap,SecurePageTableMonitor.img4", outName: "sptm.img4")
    let t = copyPrebootFile(rel: "usr/standalone/firmware/FUD/Ap,TrustedExecutionMonitor.img4", outName: "txm.img4")
    globallogger.log("(research) sptm/txm fetch sptm=\(s) txm=\(t)")
    return s && t
}
