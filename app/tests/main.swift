import Foundation
var bad = 0
func t(_ n: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", n); if !ok { bad += 1 } }
func mac(_ gpu: String, _ cpu: String, hybrid: Bool) -> Machine {
    var m = Machine(); m.cpu.name = cpu; m.cpu.hybrid = hybrid
    var g = GPU(vendor: "8086", id: gpu); g.integrated = true; g.family = gpuFamilies[UInt16(gpu, radix: 16)!] ?? ""; m.gpus = [g]; return m }
func lv(_ m: Machine) -> [Level] { modules(m, kexts: []).map(\.level) }
t("G15", lv(mac("a78b", "13th Gen Intel(R) Core(TM) i5-13450HX", hybrid: true)) == [.recommended, .recommended])
t("issue 7 laptop", lv(mac("46a8", "12th Gen Intel(R) Core(TM) i5-1235U", hybrid: true)) == [.recommended, .reported])
t("Tiger Lake: no hybrid cores", lv(mac("9a49", "11th Gen Intel(R) Core(TM) i7-1165G7", hybrid: false)) == [.reported, .unsupported])
t("issue 6 laptop", lv(mac("46a6", "12th Gen Intel(R) Core(TM) i7-12700H", hybrid: true)) == [.reported, .experimental])
t("issue 16 laptop", lv(mac("a7a0", "13th Gen Intel(R) Core(TM) i9-13900H", hybrid: true)) == [.reported, .reported])
t("issue 14 laptop", lv(mac("46a3", "12th Gen Intel(R) Core(TM) i5-12450H", hybrid: true)) == [.reported, .reported])
t("i7-12700H is not the i7-12700F", lv(mac("46a6", "x i7-12700F", hybrid: true))[1] == .reported)
for (v, l) in [("26.7.3", Level.recommended), ("15.8.4", .unsupported), ("27.0", .unsupported)] { var m = mac("a78b", "13th Gen Intel(R) Core(TM) i5-13450HX", hybrid: true); m.macOS = v
    t("IntelHybridCores on macOS \(v)", lv(m) == [.recommended, l]) }
t("Panther Lake's CPU is known", lv(mac("a78b", "Intel(R) Core(TM) Ultra X7 358H", hybrid: true))[1] == .reported)
for (n, bar, refused, done, starting, enabled, want) in [
    ("bar turned on: opens at login", true, false, false, false, false, LoginStep.add), ("bar on since an earlier version", true, false, false, true, false, .add),
    ("taken out in System Settings: left out", true, false, true, true, false, .none), ("turned off in the app: left out", true, true, true, false, false, .none),
    ("already there", true, false, true, false, true, .none), ("last bar turned off: taken out", false, false, true, false, true, .remove),
    ("no bar at a start: untouched", false, false, false, true, true, .none), ("no bar, not there", false, false, false, false, false, .none)] {
    t("login: " + n, loginStep(bar: bar, refused: refused, done: done, starting: starting, enabled: enabled) == want) }
t("Comet Lake refused", lv(mac("9bc4", "Intel(R) Core(TM) i7-10750H CPU", hybrid: false)) == [.unsupported, .unsupported])
t("no Intel GPU", lv(Machine()) == [.unsupported, .unsupported])
let me = NSUserName(), sn = services("IOPlatformExpertDevice").first?["IOPlatformSerialNumber"] as? String ?? ""
let r = redact("/Users/\(me)/x \(me) \(sn) aa:bb:cc:dd:ee:ff 192.168.0.12 A1B2C3D4-1111-2222-3333-444455556666 a@b.com Lilu (1.7.3)")
t("personal data out", !r.contains(me) && (sn.isEmpty || !r.contains(sn)) && !r.contains("aa:bb") && !r.contains("192.168") && !r.contains("A1B2") && !r.contains("a@b"))
t("versions stay", r.contains("(1.7.3)"))
var d = Diagnosis(); d.checks = [Check(id: "x", title: Loc("Título", "Title"), status: .ok, detail: Loc("não", "no"))]
t("JSON in English, reads back", (try? JSONDecoder().decode(Diagnosis.self, from: machineJSON(d)))?.checks.first?.detail.p == "no")
t("a FAT volume is refused off USB", refusesVolume(type: "msdos", bus: "PCI-Express") && refusesVolume(type: "msdos", bus: "SATA") && refusesVolume(type: "msdos", bus: nil) && !refusesVolume(type: "msdos", bus: "USB") && !refusesVolume(type: "apfs", bus: "PCI-Express"))

func efi(_ kexts: [String], args: String, vault: String = "Optional") -> Data {
    let guid = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
    let c: [String: Any] = ["Kernel": ["Add": kexts.map { ["BundlePath": $0, "Enabled": true] as [String: Any] }, "Block": [[String: Any]]()], "DeviceProperties": ["Add": [String: Any]()],
        "Misc": ["Security": ["Vault": vault, "ScanPolicy": 0] as [String: Any]], "NVRAM": ["Add": [guid: ["boot-args": args]], "Delete": [guid: [String]()]]]
    return try! PropertyListSerialization.data(fromPropertyList: c, format: .xml, options: 0) }
func list(_ d: Data) -> [String] { let r = try! PropertyListSerialization.propertyList(from: d, format: nil) as! [String: Any]
    return ((r["Kernel"] as! [String: Any])["Add"] as! [[String: Any]]).map { ($0["BundlePath"] as! String) + ($0["Enabled"] as! Bool ? "" : " off") } }
func fails(_ d: Data, _ o: EFIOptions) -> Bool { (try? planEFI(d, o, coresPresent: false)) == nil }
let both = EFIOptions(video: true, cores: true), base = efi(["Lilu.kext", "WhateverGreen.kext", "CpuTopologyRebuild.kext"], args: "keepsyms=1 -wegnoegpu")
let p1 = try! planEFI(base, both, coresPresent: false)
t("kexts: order and what is off", list(p1.config) == ["Lilu.kext", "IntelHybridCores.kext", "WhateverGreen.kext off", "CpuTopologyRebuild.kext off"] && p1.copyCores)
let p2 = try! planEFI(p1.config, both, coresPresent: true)
t("a second time changes nothing", p2.changes.isEmpty && !p2.copyCores)
t("nothing chosen, nothing changed", try! planEFI(base, EFIOptions(), coresPresent: false).changes.isEmpty)
t("ctrsmt=off keeps CpuTopologyRebuild", list(try! planEFI(efi(["Lilu.kext", "CpuTopologyRebuild.kext"], args: "ctrsmt=off"), EFIOptions(cores: true), coresPresent: true).config).last == "CpuTopologyRebuild.kext")
t("no Lilu, Vault or another file: refused", fails(efi(["VirtualSMC.kext"], args: ""), both) && fails(efi(["Lilu.kext"], args: "", vault: "Secure"), both) && fails(Data("x".utf8), both))
t("an argument replaces its old value only", setArg(["nvfb=1", "nvfbheads=4", "-nvoff"], "nvfb=0") == ["nvfbheads=4", "-nvoff", "nvfb=0"])
t("removing and keeping arguments", try! planEFI(base, EFIOptions(args: ["alcid=3"], remove: ["keepsyms=1"]), coresPresent: false).args == ["-wegnoegpu", "alcid=3"])
t("a required argument cannot be removed", try! planEFI(p1.config, EFIOptions(video: true, remove: ["xegfxboot=1"]), coresPresent: true).args.contains("xegfxboot=1"))
t("a beta comes before its release", readVersion("v0.3.2-beta.2\n") == .release("0.3.2-beta.2") && isNewer("0.3.2", than: "0.3.2-beta.2") && !isNewer("0.3.2-beta.2", than: "0.3.2") && isNewer("0.3.2-beta.10", than: "0.3.2-beta.2") &&
  isNewer("0.3.2-beta.2", than: "0.3.1") && !isNewer("0.3.1", than: "0.3.2-beta.2") && isNewer("0.2.1-2", than: "0.2.1") && isNewer("0.3.0", than: "0.2.1-2") && !isNewer("0.3.2", than: "0.3.2") && isNewer("1.7.2", than: "1.7.1"))
t("versions", readVersion("v0.1.7\n") == .release("0.1.7") && readVersion("v0.1.6-7-gd940e7d") == .build("v0.1.6-7-gd940e7d") && readVersion("v0.2.1-2\n") == .release("0.2.1-2") && readVersion("v0.2.1-2-3-gd940e7d") == .build("v0.2.1-2-3-gd940e7d") && isNewer("0.2.1-2", than: "0.2.1") && isNewer("0.2.2", than: "0.2.1-2") && isNewer("0.2.1-10", than: "0.2.1-2") && !isNewer("0.2.1", than: "0.2.1-2") && isNewer("0.1.10", than: "0.1.9") && !isNewer("0.1.6", than: "0.1.6"))
func rel(_ url: String, _ dig: String) -> Release? { try? parseRelease(try! JSONSerialization.data(withJSONObject: ["tag_name": "v0.1.6", "assets": [["name": "XeGfx-0.1.6.zip", "size": 1, "browser_download_url": url, "digest": dig]]])) }
let good = "https://github.com/rodgod-rr/XeGfx-intel-drivers/releases/download/v0.1.6/XeGfx-0.1.6.zip", dig = "sha256:" + String(repeating: "a", count: 64)
t("only this project's release, with its sum", rel(good, dig) != nil && rel(good, "") == nil && rel(good.replacingOccurrences(of: "rodgod-rr", with: "x"), dig) == nil && rel(good.replacingOccurrences(of: "https", with: "http"), dig) == nil)
t("signing: refused unless clear", signing(authority: nil, amfiOff: false, helpers: []) == .refused && signing(authority: nil, amfiOff: true, helpers: []) == .adHoc && signing(authority: "Own", amfiOff: true, helpers: ["AMFIPass"]) == .own("Own") && signing(authority: nil, amfiOff: false, helpers: ["AMFIPass", "AMFIAnchor"]) == .own("AMFIAnchor"))
t("signing: AMFIPass alone is refused", signing(authority: nil, amfiOff: false, helpers: ["AMFIPass"]) == .refused)
t("signing: what works now, and kexts without a Metal plugin, still go", signing(authority: nil, amfiOff: false, helpers: ["AMFIPass"], works: true) == .adHoc && signing(authority: nil, amfiOff: false, helpers: ["AMFIPass"], kexts: true) == .adHoc
  && signing(authority: nil, amfiOff: false, helpers: [], kexts: true) == .refused && signing(authority: nil, amfiOff: false, helpers: ["AMFIAnchor"], works: true) == .own("AMFIAnchor"))
for (n, a, off, k, w, want) in [("ad hoc with AMFI on", nil, false, KeyState.none, false, Status.failure), ("ad hoc, a key made or accepted later", nil, false, .accepted, false, .failure), ("ad hoc with AMFI off", nil, true, .none, false, .ok),
    ("ad hoc, but the screen is composed", nil, false, .none, true, .ok), ("this Mac's key, accepted", "XeGfx Setup 1", false, .accepted, false, .ok), ("this Mac's key, not accepted", "XeGfx Setup 1", false, .made, false, .failure),
    ("another certificate", "Somebody", false, .none, false, .info)] as [(String, String?, Bool, KeyState, Bool, Status)] {
    let c = signatureCheck(authority: a, amfiOff: off, key: k, works: w); t("driver signature: " + n, c.0 == want && !c.1.e.contains("Somebody")) }
// the last start that failed: the guard's own lines, as in issue 49
let g49 = "22:00:14 boot-args: xegfxboot=1\n22:00:14 guardas: xegfx-boot-starts=%00 \n22:00:14 estagio=0 quadros= falhas= windowserver=207 hang=0\n22:00:20 estagio=7 quadros=0 falhas=0 windowserver=207 hang=0\n22:00:25 estagio=7 quadros=0 falhas=0 windowserver= hang=0\n22:11:02 estagio=7 quadros=0 falhas=0 windowserver= hang=0\n"
let f49 = failedStart("20261229-220014", guardLog: g49, kernel: "k1\nk2\n", crash: ["why"])
t("failed start: told in English", f49 == ["  20261229-220014, from 22:00:14 to 22:11:02: stage 7 of 7, 0 frames, 0 failed, 0 GPU hangs", "  WindowServer: 207, gone", "  WindowServer crash: why", "  kernel: k1", "  kernel: k2"])
t("failed start: not one that was confirmed", failedStart("x", guardLog: g49 + "22:12:00 CONFIRMADO: area de trabalho no XeGfx por 3 min (xegfx-boot-starts=%00)\n", kernel: "").isEmpty && failedStart("x", guardLog: g49 + "22:12:00 CONFIRMADO, desligamento em ordem com a area de trabalho no XeGfx:x\n", kernel: "").isEmpty)
t("failed start: a refused confirmation and GC6's word are no confirmation", !failedStart("x", guardLog: g49 + "22:12:00 NAO CONFIRMADO: x\n22:12:01 GC6 CONFIRMADO, 1 (2): x\n", kernel: "").isEmpty)
t("failed start: not one without the driver", failedStart("x", guardLog: "22:00:14 estagio=0 quadros= falhas= windowserver=207 hang=0\n", kernel: "").isEmpty && failedStart("x", guardLog: "", kernel: "").isEmpty)
let ips = "{\"app_name\":\"WindowServer\"}\n{\"exception\":{\"type\":\"EXC_CRASH\",\"signal\":\"SIGABRT\"},\"termination\":{\"indicator\":\"Abort trap: 6\"},\"asi\":{\"CoreDisplay\":[\"no device\"]},\"faultingThread\":0,\"threads\":[{\"frames\":[{\"symbol\":\"abort\"},{\"imageOffset\":1},{\"symbol\":\"CreateDisplay\"}]}]}"
t("crash reason", crashReason(ips) == ["EXC_CRASH, SIGABRT, Abort trap: 6", "CoreDisplay: no device", "in abort < CreateDisplay"] && crashReason("").isEmpty && crashReason("a\nb").isEmpty && crashReason("{}\n{\"faultingThread\":3,\"threads\":[]}").isEmpty)
do { let fm = FileManager.default, base = NSTemporaryDirectory() + "starts \(getpid())", logs = base + "/logs", dr = base + "/dr"; let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyyMMdd-HHmmss"; let now = Date()
    func start(_ ago: Double, _ g: String, wrote: Double) -> String { let n = day.string(from: now.addingTimeInterval(-ago)), p = logs + "/" + n; try! fm.createDirectory(atPath: p, withIntermediateDirectories: true); try! g.write(toFile: p + "/guarda.log", atomically: true, encoding: .utf8)
        try! fm.setAttributes([.modificationDate: now.addingTimeInterval(-wrote)], ofItemAtPath: p + "/guarda.log"); return n }
    func crash(_ n: String, _ ago: Double) { try! ips.write(toFile: dr + "/" + n, atomically: true, encoding: .utf8); try! fm.setAttributes([.modificationDate: now.addingTimeInterval(-ago)], ofItemAtPath: dr + "/" + n) }
    try! fm.createDirectory(atPath: dr, withIntermediateDirectories: true); try! fm.createDirectory(atPath: logs + "/.other", withIntermediateDirectories: true)
    t("failed start: none yet", lastFailedStart(base + "/none").isEmpty && lastFailedStart(logs, crashes: dr, now: now).isEmpty)
    let bad = start(3600, g49, wrote: 3000); _ = start(1800, "22:00:14 estagio=0 quadros= falhas= windowserver=207 hang=0\n", wrote: 600); crash("WindowServer-a.ips", 3500); crash("WindowServer-b.ips", 60); crash("Other-c.ips", 3400)
    let l = lastFailedStart(logs, crashes: dr, now: now); t("failed start: found behind a start without the driver, with its own crash", l.first?.contains(bad) == true && l.filter { $0.contains("SIGABRT") }.count == 1)
    crash("WindowServer-a.ips", 7200); t("failed start: a crash of another start stays out", !lastFailedStart(logs, crashes: dr, now: now).joined().contains("SIGABRT"))
    let live = start(60, g49, wrote: 2); t("failed start: the one still being watched is not judged", lastFailedStart(logs, crashes: dr, now: now).first?.contains(bad) == true && lastFailedStart(logs, crashes: dr, now: now.addingTimeInterval(300)).first?.contains(live) == true)
    try? fm.removeItem(atPath: base) }
// the root script, run as this user on a package whose instalar.sh only says how it was called
let tmp = NSTemporaryDirectory() + "xs it's \(getpid())", fm = FileManager.default; try! fm.createDirectory(atPath: tmp + "/XeGfx-9.9.9", withIntermediateDirectories: true); try! fm.createDirectory(atPath: tmp + "/root", withIntermediateDirectories: true)
try! "echo \"$1 ADHOC=$ADHOC ASSINA=$ASSINA\"; [ \"$1\" != \"$FAIL\" ]".write(toFile: tmp + "/XeGfx-9.9.9/instalar.sh", atomically: true, encoding: .utf8)
try! fm.copyItem(atPath: CommandLine.arguments[0], toPath: tmp + "/XeGfx-9.9.9/xgprobe")
_ = run("/usr/bin/ditto", ["-c", "-k", "--keepParent", tmp + "/XeGfx-9.9.9", tmp + "/p.zip"])
let sum = String(run("/usr/bin/shasum", ["-a", "256", tmp + "/p.zip"]).out.prefix(64)), fake = Release(version: "9.9.9", url: URL(string: good)!, size: 1, sha: sum)
func sh(_ r: Release, _ s: String?, _ pre: String = "") -> (code: Int32, out: String) { run("/bin/sh", ["-c", pre + installScript(zip: tmp + "/p.zip", release: r, signer: s, temp: tmp + "/root")]) }
t("script: rehearsal, then install, ad hoc", sh(fake, nil) == (0, "ensaio ADHOC=1 ASSINA=\ninstalar ADHOC=1 ASSINA=\n"))
func signer(_ body: String) -> String { let p = tmp + "/it's a signer.sh"; try! body.write(toFile: p, atomically: true, encoding: .utf8); return p }
t("script: own signer, path with a quote", { let g = signer("[ \"$SUDO_USER\" = \(NSUserName()) ] && cp /usr/bin/true \"$1\""), x = sh(fake, g); return x.code == 0 && x.out.hasSuffix("instalar ADHOC= ASSINA=\(g)\n") }())
for (n, b) in [("fails", "exit 2"), ("does nothing", ":"), ("signs ad hoc", "codesign -f -s - \"$1\"")] { t("script: a signer that \(n) stops it before anything", { let x = sh(fake, signer(b)); return x.code != 0 && !x.out.contains("ensaio") && !x.out.contains("instalar") }()) }
t("script: a failed rehearsal stops it", { let x = sh(fake, nil, "export FAIL=ensaio; "); return x.code != 0 && !x.out.contains("instalar") }())
t("script: another sum stops it", { let x = sh(Release(version: "9.9.9", url: fake.url, size: 1, sha: String(repeating: "0", count: 64)), nil); return x.code != 0 && x.out.contains("package changed") }())
// this Mac's own key, made in a throwaway folder as this user
let kh = tmp + "/key's home", tool = CommandLine.arguments[1]
func mk(_ tool: String) -> (code: Int32, out: String) { run("/bin/sh", ["-c", makeKeyScript(tool: tool, home: kh, tag: "test")]) }
t("key: another signing tool is refused, nothing left", mk("/usr/bin/true").code != 0 && !(try! fm.contentsOfDirectory(atPath: tmp)).contains { $0.hasPrefix("key's") })
t("key: made", { let x = mk(tool); if x.code != 0 { print(x.out) }; return x.code == 0 }())
let mode = { (p: String) in ((try? fm.attributesOfItem(atPath: kh + p))?[.posixPermissions] as? NSNumber)?.intValue }
t("key: only its owner reads it", mode("/private") == 0o700 && ["root", "intermediate", "leaf"].allSatisfy { mode("/private/\($0).key") == 0o600 } && Set((try? fm.contentsOfDirectory(atPath: kh + "/private")) ?? []) == ["root.key", "intermediate.key", "leaf.key"])
let before = try! Data(contentsOf: URL(fileURLWithPath: kh + "/root.pem"))
t("key: never replaced", mk(tool).code != 0 && (try! Data(contentsOf: URL(fileURLWithPath: kh + "/root.pem"))) == before)
t("key: signs a whole install", { let x = sh(fake, kh + "/sign.sh"); if x.code != 0 { print(x.out) }; return x.code == 0 && x.out.contains("instalar ADHOC= ASSINA=\(kh)/sign.sh") }())
t("key: a file that cannot be signed fails", run("/bin/bash", [kh + "/sign.sh", tmp + "/none"]).code != 0)
let an = readAnchor(kh)!, ku = try! writeAnchorKext(an, in: URL(fileURLWithPath: tmp)), kd = readKext(ku)!
t("anchor kext needs AMFIAnchor", kd.bundles[0].id == anchorID && kd.bundles[0].needs == [engineID] && kd.bundles[0].executable == "")
try! fm.copyItem(atPath: kh + "/root.pem", toPath: tmp + "/root-public.pem")
t("anchor kext: same key as AMFIAnchor's own tool", { let g = tmp + "/Ref.kext", x = run("/usr/bin/python3", ["-I", CommandLine.arguments[2], "--certificate", tmp + "/root-public.pem", "--bundle", g, "--bundle-id", "org.x.Ref", "--anchor-id", "ref"])
    func a(_ u: String) -> NSDictionary? { let p = NSDictionary(contentsOfFile: u + "/Contents/Info.plist"); return (((p?["IOKitPersonalities"] as? NSDictionary)?.allValues.first as? NSDictionary)?["AMFIAnchorConfig"] as? NSDictionary) }
    let r = (a(g)?["Anchors"] as? NSDictionary)?.allValues.first as? NSDictionary, m = (a(ku.path)?["Anchors"] as? NSDictionary)?.allValues.first as? NSDictionary
    return x.code == 0 && r != nil && r == m && a(g)?["SchemaVersion"] as? Int == a(ku.path)?["SchemaVersion"] as? Int }())
let eng: [[String: Any]] = [["InstallStatus": 1, "AnchorReady": 1]]
func prov(_ s: Data, _ st: Int = 1, _ rej: Int = 0) -> [[String: Any]] { [["AMFIAnchorProviderID": anchorID, "AnchorRegistrationStatus": st, "RejectedAnchorCount": rej, "AMFIAnchorConfig": ["Anchors": ["x": ["SPKI": s, "SKID": an.skid]]]]] }
t("key accepted only with a running engine and this very key", anchorAccepted(an, engine: eng, providers: prov(an.spki)) && !anchorAccepted(an, engine: [], providers: prov(an.spki)) && !anchorAccepted(an, engine: [["InstallStatus": 0, "AnchorReady": 1]], providers: prov(an.spki))
  && !anchorAccepted(an, engine: eng, providers: prov(Data([1]))) && !anchorAccepted(an, engine: eng, providers: prov(an.spki, 0)) && !anchorAccepted(an, engine: eng, providers: prov(an.spki, 1, 1)))
let mine = "XeGfx Setup test Software"
t("AMFI argument goes only at the end", amfiStep(.made, authority: mine, unsigned: []) == .notYet && amfiStep(.accepted, authority: nil, unsigned: []) == .notYet && amfiStep(.accepted, authority: "Other", unsigned: []) == .notYet
  && amfiStep(.accepted, authority: mine, unsigned: ["NVMTLDriver.bundle"]) == .blocked(["NVMTLDriver.bundle"]) && amfiStep(.accepted, authority: mine, unsigned: []) == .ready)
t("signing with the app's key", signing(authority: nil, amfiOff: true, helpers: ["AMFIAnchor"], key: .accepted) == .appKey && signing(authority: nil, amfiOff: true, helpers: [], key: .made) == .adHoc && signing(authority: mine, amfiOff: false, helpers: ["AMFIAnchor"], key: .made) == .refused
  && signing(authority: mine, amfiOff: true, helpers: [], key: .made) == .appKey && signing(authority: "G15", amfiOff: false, helpers: ["AMFIAnchor"], key: .none) == .own("G15") && signing(authority: "G15", amfiOff: false, helpers: ["AMFIAnchor"], key: .accepted) == .own("G15"))
// a plain EFI: Lilu only and AMFI off. AMFIAnchor.kext is beside this test; run with -keyHome <a test key>
let oc = tmp + "/usb/EFI/OC"; try! fm.createDirectory(atPath: oc + "/Kexts/Lilu.kext/Contents/MacOS", withIntermediateDirectories: true)
func lilu(_ v: String) { try! (["CFBundleIdentifier": "as.vit9696.Lilu", "CFBundleExecutable": "Lilu", "CFBundleShortVersionString": v] as NSDictionary).write(to: URL(fileURLWithPath: oc + "/Kexts/Lilu.kext/Contents/Info.plist")) }
lilu("1.7.2"); fm.createFile(atPath: oc + "/Kexts/Lilu.kext/Contents/MacOS/Lilu", contents: Data()); fm.createFile(atPath: oc + "/OpenCore.efi", contents: Data())
try! efi(["Lilu.kext", "VirtualSMC.kext"], args: "amfi_get_out_of_my_way=1 keepsyms=1").write(to: URL(fileURLWithPath: oc + "/config.plist"))
let usb = try! EFIFolder(URL(fileURLWithPath: tmp + "/usb")), a1 = try! usb.plan(EFIOptions(anchor: true))
t("EFI: AMFIAnchor and the key go right after Lilu's users, AMFI stays off", list(a1.config).filter { !$0.hasPrefix("Virtual") } == ["Lilu.kext", engineKext, anchorKext] && a1.args.contains("amfi_get_out_of_my_way=1"))
func anchorOrder(_ k: [String]) -> [String] { let u = tmp + "/ord\(k.count)\(k.last!)", o = u + "/EFI/OC"; try! fm.createDirectory(atPath: u + "/EFI", withIntermediateDirectories: true); try! fm.copyItem(atPath: oc, toPath: o)
    for n in k where !n.hasPrefix("Lilu") { let i = ["AMFIPass.kext": "com.dhinakg.AMFIPass", engineKext: engineID][n] ?? "x." + n; if n == engineKext { try! fm.copyItem(atPath: fm.currentDirectoryPath + "/" + engineKext, toPath: o + "/Kexts/" + n); continue }
        try! fm.createDirectory(atPath: o + "/Kexts/\(n)/Contents/MacOS", withIntermediateDirectories: true); fm.createFile(atPath: o + "/Kexts/\(n)/Contents/MacOS/x", contents: Data())
        try! (["CFBundleIdentifier": i, "CFBundleExecutable": "x", "CFBundleShortVersionString": "1", "OSBundleLibraries": ["as.vit9696.Lilu": "1.2.0"]] as NSDictionary).write(to: URL(fileURLWithPath: o + "/Kexts/\(n)/Contents/Info.plist")) }
    try! efi(k, args: "keepsyms=1").write(to: URL(fileURLWithPath: o + "/config.plist")); return list((try! EFIFolder(URL(fileURLWithPath: u)).plan(EFIOptions(anchor: true))).config) }
t("EFI: AMFIAnchor goes before AMFIPass", anchorOrder(["Lilu.kext", "AMFIPass.kext", "VirtualSMC.kext"]) == ["Lilu.kext", engineKext, anchorKext, "AMFIPass.kext", "VirtualSMC.kext"])
t("EFI: AMFIAnchor already there, after AMFIPass, is moved", anchorOrder(["Lilu.kext", "AMFIPass.kext", engineKext]) == ["Lilu.kext", engineKext, anchorKext, "AMFIPass.kext"])
t("EFI: without AMFIPass the order is as before", anchorOrder(["Lilu.kext", "Zeta.kext"]) == ["Lilu.kext", "Zeta.kext", engineKext, anchorKext])
t("EFI: AMFIPass already after AMFIAnchor stays", anchorOrder(["Lilu.kext", engineKext, "AMFIPass.kext", "Zeta.kext"]) == ["Lilu.kext", engineKext, anchorKext, "AMFIPass.kext", "Zeta.kext"])
for (n, off, h, a, w, want) in [("AMFI off", true, ["AMFIPass"], nil, false, Status.ok), ("AMFIPass only", false, ["AMFIPass"], nil, false, .warning), ("nothing", false, [], nil, false, .warning), ("AMFIAnchor in place", false, ["AMFIAnchor", "AMFIPass"], 1, false, .ok),
    ("AMFIAnchor behind another kext, as in issue 49", false, ["AMFIAnchor", "AMFIPass"], 2, false, .failure), ("AMFIAnchor silent", false, ["AMFIAnchor"], nil, false, .warning), ("the driver works", false, ["AMFIPass"], nil, true, .ok)] as [(String, Bool, [String], Int?, Bool, Status)] {
    t("AMFI check: " + n, amfiCheck(amfiOff: off, helpers: h, anchor: a, works: w).0 == want) }
t("AMFIAnchor's state", anchorState([["InstallStatus": 2, "AnchorReady": 0, "AnchorCount": 0]])?.install == 2 && anchorState([]) == nil && anchorState([[:]])?.install == -1)
t("EFI: taking the AMFI argument out too early is refused", (try? usb.plan(EFIOptions(remove: ["amfi_get_out_of_my_way=1"], anchor: true))) == nil && (try? usb.plan(EFIOptions(remove: ["amfi_get_out_of_my_way=1"], anchor: true, amfi: .blocked(["x"])))) == nil)
try? fm.removeItem(at: supportFolder.appendingPathComponent(anchorKext))   // as on a Mac that never used this: the preview and the change must agree
let last = EFIOptions(args: ["amfi_get_out_of_my_way=1"], anchor: true, amfi: .ready), a2 = try! usb.plan(last)
t("EFI: at the end the app takes the AMFI argument out by itself", a2.args == ["keepsyms=1"])
try! usb.apply(last, expected: a2)
t("EFI: written", usb.bootArgs == ["keepsyms=1"] && fm.fileExists(atPath: oc + "/Kexts/\(engineKext)/Contents/MacOS/AMFIAnchor") && readKextFolder(URL(fileURLWithPath: oc + "/Kexts")).good.count == 3)
try! usb.undo(); t("EFI: undone", usb.bootArgs.count == 2 && (try! fm.contentsOfDirectory(atPath: oc + "/Kexts")) == ["Lilu.kext"])
// an older IntelHybridCores on the stick gives way to the one beside this test, and comes back
let hc = oc + "/Kexts/" + coresKext, ours = readBundle(URL(fileURLWithPath: coresKext), path: coresKext)!.version
func version(_ p: String) -> String { readBundle(URL(fileURLWithPath: p), path: coresKext)?.version ?? "none" }
func stick(_ v: String) { try? fm.removeItem(atPath: hc); try! fm.createDirectory(atPath: hc + "/Contents/MacOS", withIntermediateDirectories: true); fm.createFile(atPath: hc + "/Contents/MacOS/IntelHybridCores", contents: Data("old".utf8))
    try! (["CFBundleIdentifier": "io.github.rodgod-rr.IntelHybridCores", "CFBundleExecutable": "IntelHybridCores", "CFBundleShortVersionString": v] as NSDictionary).write(to: URL(fileURLWithPath: hc + "/Contents/Info.plist")) }
try! efi(["Lilu.kext", coresKext], args: "").write(to: URL(fileURLWithPath: oc + "/config.plist"))
stick("0.5.1"); let c1 = try! usb.plan(EFIOptions(cores: true)); t("cores: 0.5.2 in the app, 0.5.1 replaced", ours == "0.5.2" && c1.copyCores && c1.changes.count == 1)
try! usb.apply(EFIOptions(cores: true), expected: c1); t("cores: written", version(hc) == ours && fm.contents(atPath: hc + "/Contents/MacOS/IntelHybridCores") == fm.contents(atPath: coresKext + "/Contents/MacOS/IntelHybridCores"))
try! usb.undo(); t("cores: the old one is back", version(hc) == "0.5.1" && fm.contents(atPath: hc + "/Contents/MacOS/IntelHybridCores") == Data("old".utf8) && !fm.fileExists(atPath: oc + "/xegfx-setup-old-kexts"))
for v in [ours, "0.5.10", "0.6.0"] { stick(v); t("cores: \(v) stays", (try! usb.plan(EFIOptions(cores: true))).changes.isEmpty) }
try! fm.removeItem(atPath: hc); let c2 = try! usb.plan(EFIOptions(cores: true)); try! usb.apply(EFIOptions(cores: true), expected: c2); t("cores: copied when missing", version(hc) == ours); try! usb.undo(); t("cores: and taken out", !fm.fileExists(atPath: hc))
let kinds = { (s: String?) in (0..<16).map(coreKinds(s)).joined(separator: ",") }
t("cores: kinds", kinds("state 1 mode 2 auto P 0xff E 0xf00 LPE 0xf000 off tab") == "P,P,P,P,P,P,P,P,E,E,E,E,LP,LP,LP,LP" && kinds("mode 2 P 0xfff E 0xf000 bg E/P") == "P,P,P,P,P,P,P,P,P,P,P,P,E,E,E,E" && kinds(nil) == String(repeating: ",", count: 15))
lilu("1.6.8"); t("EFI: an old Lilu is refused", (try? usb.plan(EFIOptions(anchor: true))) == nil)
try! fm.createDirectory(atPath: tmp + "/gpu/a.bundle", withIntermediateDirectories: true); try! fm.copyItem(atPath: CommandLine.arguments[0], toPath: tmp + "/gpu/a.bundle/x"); try! fm.copyItem(atPath: tool, toPath: tmp + "/gpu/signed"); try! "x".write(toFile: tmp + "/gpu/text", atomically: true, encoding: .utf8)
t("a driver without a certificate is named", unsignedDrivers([tmp + "/gpu"], home: kh) == ["a.bundle"])
// with a certificate: this Mac's key and Apple pass, another key of this same app does not
let kh2 = tmp + "/other key"; _ = run("/bin/sh", ["-c", makeKeyScript(tool: tool, home: kh2, tag: "other")])
for (n, k) in [("mine", kh), ("other", kh2)] { let f = tmp + "/gpu/" + n; try! fm.copyItem(atPath: CommandLine.arguments[0], toPath: f); t("AMFI: \(n) is signed", run("/bin/bash", [k + "/sign.sh", f]).code == 0) }
try! fm.copyItem(atPath: "/usr/bin/true", toPath: tmp + "/gpu/apple")
t("AMFI: a driver signed with another key is named", Set(unsignedDrivers([tmp + "/gpu"], home: kh)) == ["a.bundle", "other"] && Set(unsignedDrivers([tmp + "/gpu"], home: kh2)) == ["a.bundle", "mine"])
t("AMFI: without a key only Apple's pass", Set(unsignedDrivers([tmp + "/gpu"], home: tmp + "/no key")).isSuperset(of: ["a.bundle", "other", "mine"]) && !unsignedDrivers([tmp + "/gpu"], home: tmp + "/no key").contains("apple"))
t("script: leaves nothing behind", (try! fm.contentsOfDirectory(atPath: tmp + "/root")).isEmpty); try? fm.removeItem(atPath: tmp)
t("installed binary has an identity", installedDriver() == .none || machOUUID(fm.contents(atPath: "/Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx")!) != nil)
func kx(_ n: String, _ id: String, needs: [String] = [], v: String = "1", plugins: [Bundle1] = []) -> Dropped { Dropped(url: URL(fileURLWithPath: "/x/" + n), bundles: [Bundle1(path: n, id: id, version: v, executable: "Contents/MacOS/x", needs: needs)] + plugins) }
func pres(_ k: [Dropped]) -> [String: Bundle1] { Dictionary(uniqueKeysWithValues: k.flatMap(\.bundles).map { ($0.path, $0) }) }
func order(_ e: [String], _ there: [Dropped], _ add: [Dropped]) -> [String]? { (try? planEFI(efi(e, args: ""), EFIOptions(kexts: add), coresPresent: false, present: pres(there))).map { list($0.config) } }
let lilu = kx("Lilu.kext", "lilu"), nvme = kx("NVMeFix.kext", "nvme", needs: ["lilu"]), i2c = kx("I2C.kext", "i2c", needs: ["gpio"], plugins: [Bundle1(path: "I2C.kext/Contents/PlugIns/GPIO.kext", id: "gpio", version: "1", executable: "", needs: [])]), hid = kx("AHID.kext", "hid", needs: ["i2c"])
t("kexts: needed ones first, plugins too", order([], [], [hid, i2c, nvme, lilu]) == ["I2C.kext/Contents/PlugIns/GPIO.kext", "I2C.kext", "AHID.kext", "Lilu.kext", "NVMeFix.kext"])
t("kexts: before one already there that needs it", order(["A.kext", "NVMeFix.kext"], [kx("A.kext", "a"), nvme], [lilu]) == ["A.kext", "Lilu.kext", "NVMeFix.kext"])
t("kexts: a missing one is refused", order(["A.kext"], [kx("A.kext", "a")], [nvme]) == nil)
t("kexts: a circle is refused", order([], [], [kx("X.kext", "x", needs: ["y"]), kx("Y.kext", "y", needs: ["x"])]) == nil)
t("kexts: the same identifier is not loaded twice", order(["A.kext"], [kx("A.kext", "a")], [kx("B.kext", "a")]) == ["A.kext"])
t("kexts: a new version keeps its place", order(["Lilu.kext", "NVMeFix.kext"], [lilu, nvme], [kx("Lilu.kext", "lilu", v: "2")]) == ["Lilu.kext", "NVMeFix.kext"] && (try! planEFI(efi(["Lilu.kext"], args: ""), EFIOptions(kexts: [kx("Lilu.kext", "lilu", v: "2")]), coresPresent: false, present: pres([lilu]))).kexts.count == 1)
t("kexts: WhateverGreen stays out with XeGfx", (try! planEFI(efi(["Lilu.kext"], args: ""), EFIOptions(video: true, kexts: [kx("WhateverGreen.kext", "weg", needs: ["lilu"])]), coresPresent: false, present: pres([lilu]))).kexts.isEmpty)
let withMisc: Data = { let r = try! PropertyListSerialization.propertyList(from: efi(["Lilu.kext"], args: "a=1"), options: .mutableContainersAndLeaves, format: nil) as! NSMutableDictionary
    r["Misc"] = NSMutableDictionary(dictionary: ["Boot": NSMutableDictionary(dictionary: ["ShowPicker": false])]); return try! PropertyListSerialization.data(fromPropertyList: r, format: .xml, options: 0) }()
let rp = try! planEFI(withMisc, EFIOptions(rescue: true), coresPresent: false), rr = try! PropertyListSerialization.propertyList(from: rp.config, format: nil) as! NSDictionary
t("rescue: two entries, menu shown, nothing else", (rr.value(forKeyPath: "Misc.Tools.Arguments") as? [String]) == ["off", "on"] && rr.value(forKeyPath: "Misc.Boot.ShowPicker") as? Bool == true && rp.args == ["a=1"] && rp.copyRescue)
t("rescue: a second time changes nothing", (try! planEFI(rp.config, EFIOptions(rescue: true), coresPresent: false, rescuePresent: true)).changes.isEmpty)
t("driver kept off", keptOff(boot: 0x81, panel: 0x82) && keptOff(boot: 0, panel: 0x82) && !keptOff(boot: 0x80, panel: 0) && !keptOff(boot: 0, panel: 0x81) && !keptOff(boot: 1, panel: 1))
// the counts cleared: nvram here writes only the first variable of a call, and then leaves with 1
let nt = NSTemporaryDirectory() + "xegfx-nvram-\(getpid())"; try? fm.createDirectory(atPath: nt, withIntermediateDirectories: true)
try! "#!/bin/bash\nD='\(nt)'; case \"$1\" in *=*) n=${1%%=*}; [ -e \"$D/no\" ] || echo \"${1#*=}\" > \"$D/$n\"; exit 1;; *) [ -f \"$D/$1\" ] && printf '%s\\t%s\\n' \"$1\" \"$(cat \"$D/$1\")\";; esac\n".write(toFile: nt + "/nvram", atomically: true, encoding: .utf8)
chmod(nt + "/nvram", 0o755)
func turnOn() -> Int32 { for v in ["xegfx-boot-starts", "xeintelfb-starts"] { try! "%81\n".write(toFile: nt + "/" + v, atomically: true, encoding: .utf8) }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", turnOnScript.replacingOccurrences(of: "/usr/sbin/nvram", with: nt + "/nvram")]; p.standardOutput = Pipe(); try! p.run(); p.waitUntilExit(); return p.terminationStatus }
func counts() -> [String] { ["xegfx-boot-starts", "xeintelfb-starts"].map { (try? String(contentsOfFile: nt + "/" + $0, encoding: .utf8))?.trimmingCharacters(in: .newlines) ?? "" } }
let on1 = turnOn(); t("turning the driver on again clears both counts", on1 == 0 && counts() == ["%00", "%00"])
fm.createFile(atPath: nt + "/no", contents: nil); let on2 = turnOn(); t("turning it on says when NVRAM refused", on2 == 1 && counts() == ["%81", "%81"]); try? fm.removeItem(atPath: nt)
// the mux
let muxHere = "panel here, asked for here, error 0 | told 0, asked 6, online 1, handler 1 | switch X, points to 1, firmware mode 3, moved 0"
let muxAway = "panel away, asked for the other GPU, error 0 | handler 1 | switch X, points to 2, firmware mode 3, moved 1"
t("mux: where the panel is", muxState(muxHere, lit: 2)?.place == .intel && muxState(muxAway, lit: 1)?.place == .trying && muxState(muxAway.replacingOccurrences(of: "GPU,", with: "GPU to stay,"), lit: 1)?.place == .nvidia && muxState("panel going", lit: 0)?.place == .changing && muxState(nil, lit: 2) == nil && muxState("", lit: 2) == nil)
t("mux: ready", muxNeeds(muxState(muxHere, lit: 2), args: muxArgs + ["x=1"], tool: true).isEmpty)
t("mux: nothing asked with the panel there", muxNeeds(muxState(muxAway.replacingOccurrences(of: "GPU,", with: "GPU to stay,"), lit: 1), args: [], tool: false).isEmpty)
t("mux: boot arguments missing", muxNeeds(nil, args: ["xegfxmux=10"], tool: true) == [.bootArgs(muxArgs)] && muxNeeds(muxState(muxHere, lit: 0), args: ["xegfxmux=1", "nvrmmux=1", "nvrmacpibl=1"], tool: true) == [.bootArgs(["nvfbmuxpanel=1"])])
t("mux: NullMoth without the panel", muxNeeds(muxState(muxHere, lit: nil), args: muxArgs, tool: true) == [.kexts])
t("mux: not waiting, no mux, old command", muxNeeds(muxState(muxHere, lit: 0), args: muxArgs, tool: true) == [.panelNotWaited] && muxNeeds(muxState(muxHere.replacingOccurrences(of: "mode 3", with: "mode 1"), lit: 2), args: muxArgs, tool: true) == [.notHybrid] && muxNeeds(muxState(muxHere, lit: 2), args: muxArgs, tool: false) == [.oldTool])
let mt = NSTemporaryDirectory() + "mux test '\(getpid())"; try! "#!/bin/bash\necho \"$1 $XEGFX_MUX_LANG $(cat \"$XEGFX_MUX_ANSWER\" 2>/dev/null)\"; exit ${MUXCODE:-0}\n".write(toFile: mt, atomically: true, encoding: .utf8); try! "stay".write(toFile: mt + ".a", atomically: true, encoding: .utf8)
let mo = run("/bin/sh", ["-c", muxScript(.nvidia, answer: mt + ".a", tool: mt)]).out, mi = run("/bin/sh", ["-c", "export MUXCODE=2; " + muxScript(.intel, answer: nil, tool: mt)]).out
t("mux: the script", mo == "nvidia \(pt ? "pt" : "en") stay\ncode 0\n" && mi.hasPrefix("intel ") && mi.hasSuffix("code 2\n"))
t("mux: the answer in words", muxResult(mo, to: .nvidia).ok && muxResult(mi, to: .nvidia).text.e.hasPrefix("Not confirmed") && !muxResult("why\ncode 1\n", to: .nvidia).ok && muxResult("why\ncode 1\n", to: .nvidia).text.e.hasSuffix("why") && !muxResult("", to: .intel).ok)
let is1 = Release(version: "9.9.9", url: URL(string: "https://x")!, size: 1, sha: "0"), im = installScript(zip: "/x.zip", release: is1, signer: nil, action: "mux"), ii = installScript(zip: "/x.zip", release: is1, signer: nil)
t("mux: the kexts' script", im.contains("instalar.sh mux 2>&1") && !im.contains("ensaio") && ii.contains("instalar.sh ensaio 2>&1; /bin/bash instalar.sh instalar 2>&1"))
t("mux: nobody answered", muxUnanswered("x\n\nNo answer\ncode 2\n") && !muxUnanswered("x\ncode 0\n") && !muxUnanswered(""))
// GC6 of the NVIDIA GPU
func g6(_ d: [String: Any] = [:], args: [String] = ["nvrmgc6=1"], starts: UInt8 = 0, nvrm: Bool = true, guarded: Bool = true, laptop: Bool = true, none: Bool = false) -> GC6Facts {
    GC6Facts(status: none ? nil : GC6Status(["Wanted": true, "State": "active", "Cut": "yes", "CutWhy": "", "CutNow": false, "Entries": 0, "Exits": 0, "Failures": 0, "Cuts": 0, "CutBusy": 0, "BackMs": 0, "HeldOff": false, "Why": ""].merging(d) { $1 }), args: args, laptop: laptop, nvrm: nvrm, guarded: guarded, starts: starts) }
func g6t(_ f: GC6Facts) -> String { let l = gc6Line(f); return "\(l.status.rawValue): \(l.title.e) " + l.detail.map(\.e).joined(separator: " ") + (l.retry ? " [retry]" : "") }
t("gc6: off", g6t(g6(args: [], none: true)) == "info: GC6 is off ")
t("gc6: asked for, nobody answers", g6t(g6(none: true)).hasPrefix("warning: GC6 is asked for, but the NVIDIA driver does not answer"))
t("gc6: awake, asleep, powered off", g6t(g6()) == "ok: GC6 is on: the NVIDIA GPU is awake " && g6t(g6(["State": "gc6"])) == "ok: NVIDIA GPU in GC6 " && g6t(g6(["State": "gc6", "CutNow": true])) == "ok: NVIDIA GPU powered off, in GC6 ")
t("gc6: starting says nothing about the power yet", g6t(g6(["State": "starting", "Cut": "unavailable", "CutWhy": "not looked up yet"])) == "info: GC6 is on: getting ready ")
t("gc6: no cut, with the reason", g6t(g6(["Cut": "unavailable", "CutWhy": "no power resource"])).hasSuffix("still powered, and saves less. Reason: no power resource") && g6t(g6(["Cut": "no"])).hasSuffix("still powered, and saves less.") && !g6t(g6()).contains("No power cut"))
t("gc6: a cut that was not done", g6t(g6(["CutWhy": "the HDMI audio was in use"])).hasSuffix("Last power cut not done: the HDMI audio was in use"))
t("gc6: counters", g6t(g6(["Entries": 5, "Exits": 4, "Failures": 1, "Cuts": 3, "CutBusy": 2, "BackMs": 1240])).contains("In 5, back 4, failed 1, with 3 power cuts. Last way back: 1240 ms. Power cut put off 2 times"))
t("gc6: lost", g6t(g6(["State": "lost", "Why": "no answer"], starts: 1)) == "failure: The NVIDIA GPU did not come back from GC6. Restart the Mac. no answer")
t("gc6: refused, says why and nothing about the power", g6t(g6(["State": "off", "Cut": "unavailable", "CutWhy": "no way", "Why": "this GPU does not support GC6"])) == "warning: GC6 is asked for, but not in use this GPU does not support GC6")
t("gc6: the same reason is told once", g6t(g6(["Cut": "unavailable", "CutWhy": "no way", "Why": "no way"])).components(separatedBy: "no way").count == 2)
t("gc6: held off, with the button until it is pressed", g6t(g6(["State": "off", "HeldOff": true], starts: 1)).contains("the Mac hung or went off at once. So this one came up without it. [retry]") && g6t(g6(["State": "off", "HeldOff": true], starts: 0)) == "warning: GC6 is off, by the start guard The next start tries it again." && g6t(g6(["State": "off", "HeldOff": true], starts: 0x80)).hasSuffix("[retry]"))
t("gc6: a start not confirmed yet", g6t(g6(starts: 1)).contains("not confirmed yet") && !g6t(g6(starts: 0)).contains("not confirmed yet"))
t("gc6: what is missing", gc6Needs(g6()).isEmpty && gc6Needs(g6(laptop: false)) == [.noGPU] && gc6Needs(g6(args: [], nvrm: false, guarded: false, none: true)) == [.kexts, .oldDriver, .key] && gc6Needs(g6(args: ["nvrmgc6=0"], none: true)) == [.key]
  && gc6Needs(g6(none: true)) == [.restart] && gc6Needs(g6(nvrm: false)) == [.kexts] && gc6Needs(g6(args: ["nvrmgc6=2", "-nvoff"], none: true)) == [.nvidiaOff])
t("gc6: turned on only when something can act on it", gc6CanTurnOn([.key]) && gc6CanTurnOn([.nvidiaOff, .key]) && !gc6CanTurnOn([.kexts, .key]) && !gc6CanTurnOn([.oldDriver]) && !gc6CanTurnOn([.noGPU]))
let rmk = "nvregdwords=DynamicPowerManagement=3;DynamicPowerManagementVideoMemoryThreshold=0;Other=1"
t("gc6: older arguments", gc6Old(["nvrmdynpm=2", "nvrtd3=1", "nvrtd3=0", rmk, "nvregdwords=Other=1", "nvrmgc6=1"]) == ["nvrmdynpm=2", "nvrtd3=1", rmk] && gc6Clean(["a", "nvrmdynpm=2", rmk, "nvregdwords=DynamicPowerManagement=3", "nvrtd3=0"]) == ["a", "nvregdwords=Other=1", "nvrtd3=0"])
t("gc6: the report", { let r = gc6Report(g6(["CutResource": "PXP1"], starts: 1), owner: "X").joined(separator: "\n"); return r.contains("CutResource PXP1") && r.contains("nvrm-gc6-starts 1") && r.contains("power switched by X") && gc6Report(g6(args: [], laptop: false, none: true), owner: nil).isEmpty }())
t("gc6: no readings while it sleeps or is lost", gc6Rest(true, nil)?.asleep == true && gc6Rest(nil, "gc6")?.asleep == true && gc6Rest(false, "lost")?.asleep == false && gc6Rest(true, "lost")?.asleep == false
  && gc6Rest(false, "active") == nil && gc6Rest(nil, nil) == nil && gc6Rest(nil, "off") == nil)
t("gc6: left in the EFI after a removal", gc6Left(["nvrmgc6=1"]).e.contains("nvrmgc6=1") && gc6Left([]).e.isEmpty)
// the change in an EFI, in a folder
let gt = NSTemporaryDirectory() + "gc6 test \(getpid())", go = gt + "/EFI/OC"; try! fm.createDirectory(atPath: go + "/Kexts", withIntermediateDirectories: true); fm.createFile(atPath: go + "/OpenCore.efi", contents: Data())
func conf() -> Data { fm.contents(atPath: go + "/config.plist")! }
func names() -> Set<String> { Set(try! fm.contentsOfDirectory(atPath: go)) }
func put6(_ args: String) { for n in names().subtracting(["Kexts", "OpenCore.efi"]) { try! fm.removeItem(atPath: go + "/" + n) }; try! withMisc6(args).write(to: URL(fileURLWithPath: go + "/config.plist")) }
func withMisc6(_ args: String) -> Data { let r = try! PropertyListSerialization.propertyList(from: efi(["Lilu.kext"], args: args), options: .mutableContainersAndLeaves, format: nil) as! NSMutableDictionary
    (r["Misc"] as! NSMutableDictionary)["Boot"] = NSMutableDictionary(dictionary: ["ShowPicker": false]); return try! PropertyListSerialization.data(fromPropertyList: r, format: .xml, options: 0) }
let clean6 = names().union(["config.plist"]); put6("keepsyms=1 nvrmdynpm=2 \(rmk)"); let ge = try! EFIFolder(URL(fileURLWithPath: gt))
func turn(_ on: Bool) throws { try ge.applyGC6(try ge.planGC6(on: on)) }
let c0 = conf(); try! turn(true)
t("gc6 EFI: on, without the older arguments", ge.gc6 && ge.bootArgs == ["keepsyms=1", "nvregdwords=Other=1", "nvrmgc6=1"] && fm.contents(atPath: go + "/config.before-nvidia-gc6.plist") == c0)
t("gc6 EFI: nothing else changed", { let a = try! PropertyListSerialization.propertyList(from: conf(), format: nil) as! NSDictionary, b = try! PropertyListSerialization.propertyList(from: c0, format: nil) as! NSDictionary; return a["Kernel"] as! NSDictionary == b["Kernel"] as! NSDictionary && a["Misc"] as! NSDictionary == b["Misc"] as! NSDictionary
  && a.value(forKeyPath: "NVRAM.Delete") as! NSDictionary == ["7C436110-AB2A-4BBB-A880-FE41995C9F82": ["boot-args"]] }())
t("gc6 EFI: on twice changes nothing", try! ge.planGC6(on: true).changes.isEmpty)
let po = try! ge.planGC6(on: false); try! ge.applyGC6(po)
t("gc6 EFI: off, byte for byte as before, nothing left", conf() == c0 && names() == clean6 && po.changes.contains { $0.e.contains("put back nvrmdynpm=2") })
t("gc6 EFI: off without it changes nothing", try! ge.planGC6(on: false).changes.isEmpty)
try! turn(true); try! String(decoding: conf(), as: UTF8.self).replacingOccurrences(of: "keepsyms=1", with: "keepsyms=1 alcid=3").write(toFile: go + "/config.plist", atomically: true, encoding: .utf8); try! turn(false)
t("gc6 EFI: edited since: only the argument goes, the edit stays", ge.bootArgs == ["keepsyms=1", "alcid=3", "nvregdwords=Other=1"] && !fm.fileExists(atPath: go + "/nvidia-gc6.json"))
put6("a nvrmgc6=2 b"); let gx = conf(); try! turn(true); t("gc6 EFI: another value gives way", ge.bootArgs == ["a", "b", "nvrmgc6=1"]); try! turn(false); t("gc6 EFI: off is off, also when it was on before the app", ge.bootArgs == ["a", "b"] && gx != conf())
put6("a"); let stale = try! ge.planGC6(on: true); try! withMisc6("a b").write(to: URL(fileURLWithPath: go + "/config.plist"))
t("gc6 EFI: changed after the preview: refused, untouched", (try? ge.applyGC6(stale)) == nil && conf() == withMisc6("a b") && names() == clean6)
t("gc6 EFI: Vault refused, -nvoff told", (try? gc6Plan(efi([], args: "", vault: "Secure"), on: true)) == nil && (try! gc6Plan(efi([], args: "-nvoff"), on: true)).warnings.count == 1)
// with the test EFI's own change, in both orders
func layer() { try! ge.apply(EFIOptions(args: ["x=1"]), expected: try! ge.plan(EFIOptions(args: ["x=1"]))) }
put6("a"); let l0 = conf(); layer(); try! turn(true)
t("gc6 EFI: the test EFI is undone only after it", { do { try ge.undo(); return false } catch { return (error as? EFIError)?.text.e.contains("turn NVIDIA's GC6 off") == true } }())
try! ge.withoutOurs(); t("gc6 EFI: rescue stick, GC6 last", conf() == l0 && names() == clean6)
put6("a"); try! turn(true); layer(); try! ge.withoutOurs(); t("gc6 EFI: rescue stick, GC6 first", conf() == l0 && names() == clean6)
put6("a nvrmgc6=1"); try! ge.withoutOurs(); t("gc6 EFI: rescue stick, GC6 by hand", ge.bootArgs == ["a"])
// the boot arguments by use
let g15m: Machine = { var m = mac("a78b", "13th Gen Intel(R) Core(TM) i5-13450HX", hybrid: true); m.macOS = "26.7.3"; m.gpus.append(GPU(vendor: "10de", id: "25a2")); return m }()
let adl: Machine = { var m = mac("46a6", "12th Gen Intel(R) Core(TM) i5-12500H", hybrid: true); m.macOS = "15.8.4"; return m }()
func ai(_ id: String) -> ArgInfo { argInfos.first { $0.id == id }! }
t("args: each option once, in words of both languages", Set(argInfos.map(\.id)).count == argInfos.count && argInfos.allSatisfy { !$0.title.p.isEmpty && !$0.what.p.isEmpty && $0.title.p != $0.title.e || $0.id == "xeoff" } && argInfos.allSatisfy { $0.use != .beta && $0.what.p != $0.what.e })
t("args: a name with a value has something to choose or to type", argInfos.allSatisfy { i in i.name.map { $0.hasSuffix("=") && i.args.count == 1 } ?? i.args.allSatisfy { !$0.hasSuffix("=") } })
let hcBin = String(decoding: fm.contents(atPath: "IntelHybridCores.kext/Contents/MacOS/IntelHybridCores")!, as: UTF8.self)
t("args: IntelHybridCores knows its own", argInfos.filter { $0.driver == .cores }.allSatisfy { i in i.args.allSatisfy { hcBin.contains($0.hasSuffix("=") ? String($0.dropLast()) : $0) } })
let around = ["-v", "keepsyms=1", "alcid=3"]
t("args: on and off, one by one, leave the rest alone", argInfos.allSatisfy { i in
    (i.picks.map(\.value) + (i.name == nil ? [""] : i.id == "blmin" ? ["5"] : i.id == "hcpl1" ? ["55,157"] : [])).allSatisfy { v in
        let on = argSet(i, v, around); return argValue(i, on) == v && argTypedGood(i, v) && Array(on.prefix(3)) == around && argSet(i, v, on) == on && argSet(i, nil, on) == around } })
t("args: another value takes the place of the first, and a second copy goes", argSet(ai("hcpower"), "3,2", ["a", "hcpower=4,2", "b", "hcpower=1,1"]) == ["a", "hcpower=3,2", "b"])
t("args: the mux is on with all four only", argValue(ai("mux"), Array(muxArgs.dropLast())) == nil && argSet(ai("mux"), nil, ["x"] + muxArgs.dropLast()) == ["x"] && argSet(ai("mux"), "", ["nvrmmux=0", "x"]) == ["nvrmmux=1", "x", "xegfxmux=1", "nvfbmuxpanel=1", "nvrmacpibl=1"])
t("args: GC6 without the older ones", argSet(ai("gc6"), "1", ["nvrmdynpm=2", "a"]) == ["a", "nvrmgc6=1"])
t("args: typed values", ["0", "13", "64"].allSatisfy { argTypedGood(ai("blmin"), $0) } && ["65", "", "-1", "5 -v", "a"].allSatisfy { !argTypedGood(ai("blmin"), $0) } && argTypedGood(ai("hcpl1"), "0,msr") && ["55", "55,", "55,157 -x", "55, 157"].allSatisfy { !argTypedGood(ai("hcpl1"), $0) })
t("args: what suits the G15", argInfos.filter { argUnfit($0, g15m) != nil }.map(\.id) == ["power13", "scalerfix"])
t("args: what suits an Alder Lake-P on macOS 15", Set(argInfos.filter { argUnfit($0, adl) != nil }.map(\.id)) == Set(argInfos.filter { $0.driver == .cores || $0.use == .nvidia || $0.use == .display12 }.map(\.id)))
t("args: one name for two displays: the one of this Mac speaks", argShown(ai("power12"), ["xeintelfbpower=1"], g15m) == "1" && argShown(ai("power13"), ["xeintelfbpower=1"], g15m) == nil && argShown(ai("power13"), ["xeintelfbpower=1"], adl) == "1" && argShown(ai("power12"), ["xeintelfbpower=1"], adl) == nil)
t("args: every GPU of the list has a display", gpuFamilies.values.allSatisfy { displayVersion($0) != nil })
t("args: a dash too many or too few", argDashes(["-xegfxboot=1", "xegfxvmloose", "-xefbsleep=1", "-hcmode=4"]).map(\.right) == ["xegfxboot=1", "-xegfxvmloose", "-xefbsleep", "hcmode=4"])
t("args: every argument of ours is written right", argDashes(argInfos.flatMap(\.args) + argInfos.compactMap { i in i.name.map { $0 + (i.picks.first?.value ?? "1") } } + ["-v", "keepsyms=1", "-foo=1", "alcid=11", "igfxfw=2"]).isEmpty)
t("args: the warning names both", argWarnings(["-xegfxboot=1"]).map(\.e) == ["Nobody reads -xegfxboot=1: write xegfxboot=1"])
t("args: warnings", argWarnings(["hcmode=4", "hcpower=4,2"]).count == 1 && argWarnings(["-nvoff", "nvrmgc6=1"]).count == 1 && argWarnings(["xegfxmux=1"]).first?.e.contains("nvfbmuxpanel=1") == true && argWarnings(muxArgs).isEmpty && argWarnings(["hcmode=4"], cores: false).count == 1 && argWarnings(["-hcoff"]).isEmpty && argWarnings(around).isEmpty)
t("args: words for an argument in other tabs", argText("nvrmacpibl=1")?.e.contains("mux") == true && argText("hcpower=4,2")?.e == "Mode on battery and on AC" && argText("alcid=3")?.e == "Audio layout")
func putA(_ l: [String]) throws { try ge.applyArgs(try ge.planArgs(l)) }
put6("a b"); let a0 = conf(); try! putA(["a", "xegfxboost=1"])
t("args EFI: applied, the copy beside", ge.bootArgs == ["a", "xegfxboost=1"] && fm.contents(atPath: go + "/config.before-boot-args.plist") == a0 && ge.argsChanged && ge.argsLast)
try! putA(["a", "xegfxboost=1", "hcmode=4"]); try! ge.undoArgs(); t("args EFI: two changes, one undo, byte for byte", conf() == a0 && names() == clean6 && !ge.argsChanged)
try! putA(["a", "b"]); t("args EFI: the same list writes nothing", conf() == a0 && names() == clean6)
try! putA(["a", "hcmode=4"]); try! String(decoding: conf(), as: UTF8.self).replacingOccurrences(of: "a hcmode=4", with: "a hcmode=4 mine=1").write(toFile: go + "/config.plist", atomically: true, encoding: .utf8)
t("args EFI: edited since", !ge.argsLast && ge.argsChanged); try! putA(["a", "hcmode=4", "mine=1", "-hctput"]); try! ge.undoArgs()
t("args EFI: edited in between: only ours go, theirs come back", ge.bootArgs == ["a", "mine=1", "b"] && !ge.argsChanged)
put6("a"); let staleA = try! ge.planArgs(["z=1"]); try! withMisc6("a b").write(to: URL(fileURLWithPath: go + "/config.plist"))
t("args EFI: changed after the preview: refused, untouched", (try? ge.applyArgs(staleA)) == nil && conf() == withMisc6("a b") && names() == clean6)
t("args EFI: Vault refused", (try? argsPlan(efi([], args: "", vault: "Secure"), ["a"])) == nil)
// with GC6 and the test EFI, in every order: the rescue stick gets the EFI of before
let steps: [(String, () -> Void)] = [("args", { try! putA(ge.bootArgs + ["hcmode=4"]) }), ("gc6", { try! turn(true) }), ("test EFI", { layer() })]
for o in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0], [0, 2], [2, 0], [0, 1], [1, 0]] {
    put6("a"); let was = conf(); o.forEach { steps[$0].1() }; let all = ge.bootArgs; let ok = (try? ge.withoutOurs()) != nil
    t("args EFI: rescue stick after " + o.map { steps[$0].0 }.joined(separator: ", "), all.contains("hcmode=4") && ok && ge.bootArgs == ["a"] && !ge.changed && !ge.argsChanged && !ge.gc6 && (try! openConfig(conf()).root) == (try! openConfig(was).root)) }
put6("a"); layer(); try! putA(ge.bootArgs + ["hcmode=4"]); t("args EFI: the test EFI is undone only after it", { do { try ge.undo(); return false } catch { return (error as? EFIError)?.text.e.contains("Boot-args tab") == true } }()); try! ge.undoArgs(); try! ge.undo()
put6("a"); let roA = conf(); try! fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: go); let wroteA = (try? putA(["b"])) != nil; try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: go)
t("args EFI: a stick that cannot be written stays as it was", !wroteA && conf() == roA && names() == clean6)
put6("a")
put6("a"); let ro = conf(); try! fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: go); let wrote = (try? turn(true)) != nil; try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: go)
t("gc6 EFI: a stick that cannot be written stays as it was", !wrote && conf() == ro && names() == clean6)
try! turn(true); let was6 = (conf(), names()), kept = go + "/config.before-nvidia-gc6.plist"; _ = run("/usr/bin/chflags", ["uchg", kept]); let cut6 = (try? turn(false)) != nil; _ = run("/usr/bin/chflags", ["nouchg", kept])
t("gc6 EFI: turning off that fails at the end stays on", !cut6 && conf() == was6.0 && names() == was6.1); try! turn(false)
try! fm.createDirectory(atPath: go + "/nvidia-gc6.json", withIntermediateDirectories: true); let half = (try? turn(true)) != nil
t("gc6 EFI: failed halfway: nothing stays behind", !half && conf() == ro && names() == clean6)

// the third language: nothing here is written to the preferences
func speak(_ l: String) { UserDefaults.standard.setVolatileDomain(["language": l], forName: UserDefaults.argumentDomain) }
let zhFile = NSDictionary(contentsOfFile: fm.currentDirectoryPath + "/zh-Hans.strings") as? [String: String] ?? [:]
t("zh: the file reads", zhFile.count > 200 && !zhFile.values.contains("")); chinese = zhFile
speak("zh"); let old9 = "1.0", new9 = "2.0"
t("zh: a text", L("Instalar", "Install") == "安装" && Loc("nenhum", "none").shown == "无" && numberLocale.identifier.hasPrefix("zh"))
t("zh: without a translation, in English", L("x", "No such text \(new9)") == "No such text 2.0" && Loc("x", "No such text").shown == "No such text")
chinese["Replace \u{25}@ \u{25}@ with \u{25}@"] = "用 %3$@ 替换 %1$@ %2$@"; chinese["Copy \u{25}@"] = "拷贝 %@"; chinese["Lose \u{25}@"] = "丢失"; chinese["Twice \u{25}@"] = "%1$@ %2$@"; chinese["Empty"] = ""
t("zh: values moved", L("x", "Replace \("A") \(old9) with \(new9)") == "用 2.0 替换 A 1.0" && L("x", "Copy \("50%@")") == "拷贝 50%@")
t("zh: a value that is a text", L("x", "Copy \(Loc("Memória", "Memory").e)") == "拷贝 内存")
t("zh: values that do not match, or an empty one, in English", L("x", "Lose \(1)") == "Lose 1" && L("x", "Twice \(1)") == "Twice 1" && L("x", "Empty") == "Empty")
let sum9 = Loc("Pôr ", "Add ") + "a.kext"; t("zh: joined texts", sum9.shown == "添加 a.kext" && sum9.e == "Add a.kext" && sum9.p == "Pôr a.kext")
t("zh: the report and the JSON stay in English", String(decoding: try! JSONEncoder().encode([sum9]), as: UTF8.self) == "[\"Add a.kext\"]" && !machineJSON(d).contains { $0 >= 0xE4 && $0 <= 0xE9 })
speak("pt"); t("zh: Portuguese as before", L("Instalar", "Install") == "Instalar" && sum9.shown == "Pôr a.kext"); speak("xx"); t("zh: an unknown language is English", L("Instalar", "Install") == "Install" && sum9.shown == "Add a.kext")
UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
try? fm.removeItem(atPath: gt)
for f in [mt, mt + ".a"] { try? fm.removeItem(atPath: f) }
exit(bad == 0 ? 0 : 1)
