import AppKit
import IOKit

let supportFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/XeGfx Setup")
let issuePage = "https://github.com/rodgod-rr/XeGfx-intel-drivers/issues/new"

/// Takes out what identifies the person or this one computer. The report is also built only from named fields.
func redact(_ s: String) -> String {
    var r = s
    for (p, t) in [("[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}", "<uuid>"), ("\\b([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\\b", "<mac>"),
                   ("/Users/[^/\\s]+", "/Users/<user>"), ("\\b(\\d{1,3}\\.){3}\\d{1,3}\\b(?!\\))", "<ip>"), ("[\\w.+-]+@[\\w-]+\\.[A-Za-z]{2,}", "<email>")] {
        r = r.replacingOccurrences(of: p, with: t, options: .regularExpression) }
    let ex = services("IOPlatformExpertDevice").first ?? [:]
    let board = ex["board-serial-number"] as? String
    let names: [(String?, String)] = [(ex["IOPlatformSerialNumber"] as? String, "<serial>"), (board, "<serial>"), (NSFullUserName(), "<name>"), (NSUserName(), "<user>"),
        (Host.current().localizedName, "<host>"), (sys("kern.hostname")?.split(separator: ".").first.map(String.init), "<host>")]
    for (n, t) in names { if let n, n.count > 2 {
        r = r.replacingOccurrences(of: "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: n) + "(?![A-Za-z0-9])", with: t, options: [.regularExpression, .caseInsensitive]) } }
    return r
}

/// The machine data later steps of the app read: what was found, what suits it, and the checks.
func machineJSON(_ d: Diagnosis) -> Data {
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return Data(redact(String(decoding: (try? e.encode(d)) ?? Data(), as: UTF8.self)).utf8)
}

/// The last start with the driver that never got a working desktop, from what the start guard wrote. The report is made in a later start, where nothing of it is left to see.
/// Empty for a start that was confirmed, and for one where the driver was not even tried (stage 0).
func failedStart(_ name: String, guardLog: String, kernel: String, crash: [String] = []) -> [String] {
    let lines = guardLog.split(separator: "\n").map(String.init)
    if lines.contains(where: { $0.range(of: "^\\S+ CONFIRMADO", options: .regularExpression) != nil }) { return [] }
    let steps = lines.compactMap { l -> (time: String, v: [String: String])? in
        guard l.contains(" estagio=") else { return nil }
        var v: [String: String] = [:]; for f in l.split(separator: " ").dropFirst() { let p = f.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false); if p.count == 2 { v[String(p[0])] = String(p[1]) } }
        return (String(l.prefix(8)), v) }
    guard let a = steps.first, let z = steps.last, let stage = steps.compactMap({ Int($0.v["estagio"] ?? "") }).max(), stage > 0 else { return [] }
    var ws: [String] = []; for s in steps { let p = s.v["windowserver"] ?? "", n = p.isEmpty ? "gone" : p; if ws.last != n { ws.append(n) } }
    func last(_ k: String) -> String { steps.last { !($0.v[k] ?? "").isEmpty }?.v[k] ?? "0" }
    var o = ["  \(name), from \(a.time) to \(z.time): stage \(stage) of 7, \(last("quadros")) frames, \(last("falhas")) failed, \(last("hang")) GPU hangs",
             "  WindowServer: " + ws.prefix(8).joined(separator: ", ") + (ws.count > 8 ? ", and \(ws.count - 8) more changes" : "")]
    o += crash.map { "  WindowServer crash: " + $0.prefix(300) }
    o += kernel.split(separator: "\n").suffix(25).map { "  kernel: " + $0.prefix(200) }
    return o }
/// Why a program ended, from its crash report (.ips: a line of JSON, then the rest).
func crashReason(_ ips: String) -> [String] {
    guard let n = ips.firstIndex(of: "\n"), let b = (try? JSONSerialization.jsonObject(with: Data(ips[n...].utf8))) as? [String: Any] else { return [] }
    var o: [String] = []; let e = b["exception"] as? [String: Any], t = b["termination"] as? [String: Any]
    let why = [e?["type"], e?["signal"], t?["indicator"]].compactMap { $0 as? String }; if !why.isEmpty { o.append(why.joined(separator: ", ")) }
    o += (t?["reasons"] as? [String] ?? []).prefix(3)
    for (k, v) in (b["asi"] as? [String: [String]] ?? [:]).sorted(by: { $0.key < $1.key }).prefix(3) { o.append(k + ": " + v.joined(separator: " | ")) }
    if let i = b["faultingThread"] as? Int, let th = b["threads"] as? [[String: Any]], th.indices.contains(i) {
        let f = (th[i]["frames"] as? [[String: Any]] ?? []).compactMap { $0["symbol"] as? String }.prefix(8); if !f.isEmpty { o.append("in " + f.joined(separator: " < ")) } }
    return o }
/// Of the last 8 starts, the newest that failed. One still being watched by the guard is not judged yet.
func lastFailedStart(_ dir: String = "/Library/XeGfx-G15/logs", crashes: String = "/Library/Logs/DiagnosticReports", now: Date = Date()) -> [String] {
    let f = FileManager.default; func text(_ p: String) -> String { (try? Data(contentsOf: URL(fileURLWithPath: p))).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    func date(_ p: String) -> Date { ((try? f.attributesOfItem(atPath: p))?[.modificationDate] as? Date) ?? .distantPast }
    let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyyMMdd-HHmmss"
    for n in ((try? f.contentsOfDirectory(atPath: dir)) ?? []).filter({ day.date(from: $0) != nil }).sorted().suffix(8).reversed() {
        let p = dir + "/" + n, start = day.date(from: n)!, end = date(p + "/guarda.log")
        if now.timeIntervalSince(end) < 20, now.timeIntervalSince(start) < 240 { continue }
        let c = ((try? f.contentsOfDirectory(atPath: crashes)) ?? []).filter { $0.hasPrefix("WindowServer") && $0.hasSuffix(".ips") }.map { crashes + "/" + $0 }
            .filter { date($0) >= start && date($0) <= end.addingTimeInterval(120) }.max { date($0) < date($1) }
        let r = failedStart(n, guardLog: text(p + "/guarda.log"), kernel: text(p + "/xegfx.log"), crash: c.map { crashReason(text($0)) } ?? [])
        if !r.isEmpty { return r } }
    return [] }

/// Always in English: it is read by whoever answers the issue.
func reportText(_ d: Diagnosis) -> String {
    let m = d.machine, c = m.cpu
    var o = ["XeGfx Setup \(d.app) | \(d.date) | \(d.passed ? "PASSED" : "FAILED")",
        "cpu      \(c.name) | family \(c.family) model \(c.model) stepping \(c.stepping) \(c.generation)\(c.hybrid ? ", hybrid" : "") | \(c.physicalCores) cores, \(c.logicalCores) threads, \(c.perfLevels) levels" + (c.spoofedModel.map { " | macOS sees model \($0)" } ?? "")]
    for g in m.gpus { o.append("gpu      \(g.vendor):\(g.id) rev \(g.revision) \(g.family)\(g.integrated ? ", integrated" : "")" + (g.spoofedID.map { " | macOS sees \($0)" } ?? "")) }
    o += ["macOS    \(m.macOS) (\(m.build)) | \(m.smbios) | OpenCore \(m.openCore ?? "unknown")", "args     \(d.bootArgs.joined(separator: " "))"]
    o += d.modules.map { "module   \($0.id): \($0.level.rawValue)\($0.installed ? ", installed" : "")" }
    o.append("checks"); o += d.checks.map { "  [\($0.status.rawValue)] \($0.id): \($0.detail.e)" }
    if let a = anchorState(registry("AMFIAnchor")) { o.append("AMFIAnchor: install status \(a.install), ready \(a.ready), anchors \(a.anchors) | this app's key: \(readKey())") }
    let g6 = gc6Report(readGC6Facts(), owner: gc6Owner()); if !g6.isEmpty { o.append("GC6 of the NVIDIA GPU"); o += g6 }
    let kexts = run("/usr/bin/kmutil", ["showloaded", "--list-only"]).out.split(separator: "\n").compactMap { l -> String? in
        guard let r = l.range(of: "(org\\.watchthelight|org\\.xegfx|com\\.nullmoth|io\\.github\\.rodgod-rr|as\\.vit9696\\.(Lilu|Whatever)|com\\.dhinakg\\.AMFIPass|org\\.b00t0x)[A-Za-z0-9.-]* \\([^)]*\\)", options: .regularExpression) else { return nil }
        return "  " + l[r] }
    if !kexts.isEmpty { o.append("kexts"); o += kexts }
    let counters = run("/usr/sbin/sysctl", ["-a"]).out.split(separator: "\n").filter { $0.range(of: "^debug\\.(xegfx|xeaccel|xefb|hc)_", options: .regularExpression) != nil && !$0.contains("_log") }
    if !counters.isEmpty { o.append("counters"); o += counters.map { "  " + $0.prefix(200) } }
    for (t, n, k) in [("driver log", "debug.xegfx_log", 150), ("cores log", "debug.hc_log", 40)] {
        let l = sysLog(n, lines: k); if !l.isEmpty { o.append(t); o += l.map { "  " + $0.prefix(240) } } }
    let failed = lastFailedStart(); if !failed.isEmpty { o.append("last start that was not confirmed"); o += failed }
    return redact(o.joined(separator: "\n") + "\n")
}

/// machine.json only after a pass, so later steps can trust it; the report in both cases, because a failure is what needs reading.
func save(_ d: Diagnosis, report: String) throws -> [URL] {
    try FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true)
    let r = supportFolder.appendingPathComponent("report.txt"), j = supportFolder.appendingPathComponent("machine.json")
    try report.write(to: r, atomically: true, encoding: .utf8)
    if d.passed { try machineJSON(d).write(to: j, options: .atomic); return [j, r] }
    try? FileManager.default.removeItem(at: j); return [r]
}

/// Nothing is uploaded by the app: it opens GitHub's own form, and the person pastes, reads and publishes.
func openIssue(_ d: Diagnosis, report: String) {
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report, forType: .string)
    var u = URLComponents(string: issuePage)!
    u.queryItems = [URLQueryItem(name: "template", value: "1-test-report.yml"),
                    URLQueryItem(name: "title", value: "[Test] \(d.machine.cpu.name), 8086:\(d.machine.intelGPU?.id ?? "none"): \(d.passed ? "diagnosis passed" : "diagnosis failed")")]
    if let url = u.url { NSWorkspace.shared.open(url) }
}
