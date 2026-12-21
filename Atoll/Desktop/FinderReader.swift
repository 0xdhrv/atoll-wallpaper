import AppKit
import AtollCore
import CoreServices

/// Reads desktop items and icon view options from Finder with raw Apple Events.
/// Only `get` events are sent: Atoll never moves, opens or changes files.
///
/// Every read runs on a private serial queue with a 2 s budget, so neither the
/// main thread nor the render thread ever waits on Finder.
actor FinderReader {
    static let finderBundleID = "com.apple.finder"
    static let budget: TimeInterval = 2

    private let queue = DispatchQueue(label: "app.atoll.finder-reader", qos: .utility)

    func read() async -> Result<FinderReply, ReadFailure> {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Self.readSync())
            }
        }
    }

    /// Asks the system for Automation access, showing the consent prompt if needed.
    func requestAccess() async -> ReadFailure? {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Self.determinePermission(ask: true))
            }
        }
    }

    // MARK: - Sync implementation (private queue only)

    private static func permissionStatus(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: finderBundleID)
        guard let desc = target.aeDesc else { return -1 }
        return AEDeterminePermissionToAutomateTarget(desc, fourCC("core"), fourCC("getd"), ask)
    }

    private static func determinePermission(ask: Bool) -> ReadFailure? {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).first != nil else {
            return .finderNotRunning
        }
        let status = permissionStatus(ask: ask)
        switch status {
        case noErr: return nil
        case OSStatus(errAEEventNotPermitted), OSStatus(errAEEventWouldRequireUserConsent): return .permissionDenied
        case OSStatus(procNotFound): return .finderNotRunning
        default: return .other(Int(status))
        }
    }

    private static func readSync() -> Result<FinderReply, ReadFailure> {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: finderBundleID).first != nil else {
            return .failure(.finderNotRunning)
        }
        // No decision on record (first run, or a rebuilt app whose old grant no
        // longer matches): ask once. An explicit "Don't Allow" is never re-asked.
        if permissionStatus(ask: false) == OSStatus(errAEEventWouldRequireUserConsent),
           let failure = determinePermission(ask: true) {
            return .failure(failure)
        }
        let deadline = Date().addingTimeInterval(budget)
        let desktop = property("desk", of: .null())
        let items = everyElement("cobj", of: desktop)
        let viewOptions = property("icop", of: property("cwnd", of: desktop))

        do {
            let names = try get(property("pnam", of: items), deadline: deadline).listItems.map { $0.stringValue ?? "" }
            let displayNames = try get(property("dnam", of: items), deadline: deadline).listItems.map { $0.stringValue ?? "" }
            let classes = try get(property("pcls", of: items), deadline: deadline).listItems.map { fourCCString($0.typeCodeValue) }
            let rawPositions = try get(property("dpos", of: items), deadline: deadline)
            var positions = rawPositions.listItems.map(point)
            if names.count == 1, positions.count != 1 {
                // A single item may come back as a bare point rather than a list of points.
                positions = [point(rawPositions)]
            }

            // View options are best effort: Finder's defaults apply when they fail.
            let iconSize = try? get(property("lvis", of: viewOptions), deadline: deadline).int32Value
            let textSize = try? get(property("fsiz", of: viewOptions), deadline: deadline).int32Value
            let labelPos = (try? get(property("lpos", of: viewOptions), deadline: deadline)).map { fourCCString($0.enumCodeValue) }
            // Modification dates are best effort too: moss and bottles go without them.
            let modified = (try? get(property("asmo", of: items), deadline: deadline))?.listItems.map {
                $0.dateValue?.timeIntervalSince1970 ?? 0
            }

            return .success(FinderReply(
                names: names,
                displayNames: displayNames.count == names.count ? displayNames : nil,
                classes: classes,
                positions: positions,
                iconSize: iconSize.map(Int.init),
                textSize: textSize.map(Int.init),
                labelPosition: labelPos,
                desktopHidden: DesktopVisibility.isHidden(),
                modified: modified?.count == names.count ? modified : nil
            ))
        } catch let failure as ReadFailure {
            return .failure(failure)
        } catch {
            return .failure(.other(-1))
        }
    }

    private static func get(_ spec: NSAppleEventDescriptor, deadline: Date) throws -> NSAppleEventDescriptor {
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0.05 else { throw ReadFailure.timeout }
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: fourCC("core"),
            eventID: fourCC("getd"),
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: finderBundleID),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(spec, forKeyword: fourCC("----"))
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: remaining)
        } catch let error as NSError {
            throw mapError(error.code)
        }
        if let errn = reply.paramDescriptor(forKeyword: fourCC("errn")), errn.int32Value != 0 {
            throw mapError(Int(errn.int32Value))
        }
        return reply.paramDescriptor(forKeyword: fourCC("----")) ?? .list()
    }

    private static func mapError(_ code: Int) -> ReadFailure {
        switch code {
        case -1743, -1744: return .permissionDenied
        case -1712: return .timeout
        case -600, -609: return .finderNotRunning
        default: return .other(code)
        }
    }

    // MARK: - Object specifiers

    private static func property(_ code: String, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        specifier(want: NSAppleEventDescriptor(typeCode: fourCC("prop")),
                  form: NSAppleEventDescriptor(enumCode: fourCC("prop")),
                  seld: NSAppleEventDescriptor(typeCode: fourCC(code)),
                  from: container)
    }

    private static func everyElement(_ cls: String, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        // Descriptor data is native-endian, like NSAppleEventDescriptor(typeCode:).
        var all = fourCC("all ")
        let seld = NSAppleEventDescriptor(descriptorType: fourCC("abso"), bytes: &all, length: 4)!
        return specifier(want: NSAppleEventDescriptor(typeCode: fourCC(cls)),
                         form: NSAppleEventDescriptor(enumCode: fourCC("indx")),
                         seld: seld,
                         from: container)
    }

    private static func specifier(
        want: NSAppleEventDescriptor, form: NSAppleEventDescriptor, seld: NSAppleEventDescriptor, from: NSAppleEventDescriptor
    ) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(want, forKeyword: fourCC("want"))
        record.setDescriptor(form, forKeyword: fourCC("form"))
        record.setDescriptor(seld, forKeyword: fourCC("seld"))
        record.setDescriptor(from, forKeyword: fourCC("from"))
        return record.coerce(toDescriptorType: fourCC("obj ")) ?? record
    }

    /// Finder answers `desktop position` as a list {x, y} or a QuickDraw point.
    private static func point(_ d: NSAppleEventDescriptor) -> [Double] {
        if d.numberOfItems == 2, let x = d.atIndex(1), let y = d.atIndex(2) {
            return [Double(x.int32Value), Double(y.int32Value)]
        }
        if let list = d.coerce(toDescriptorType: fourCC("list")), list.numberOfItems == 2,
           let x = list.atIndex(1), let y = list.atIndex(2) {
            return [Double(x.int32Value), Double(y.int32Value)]
        }
        if let qd = d.coerce(toDescriptorType: fourCC("QDpt")), qd.data.count >= 4 {
            let v = qd.data.withUnsafeBytes { $0.load(fromByteOffset: 0, as: Int16.self) }
            let h = qd.data.withUnsafeBytes { $0.load(fromByteOffset: 2, as: Int16.self) }
            return [Double(h), Double(v)]
        }
        return []
    }
}

/// Whether Finder is hiding desktop items with `CreateDesktop false`.
///
/// The Desktop & Dock "Show items" settings (com.apple.WindowManager
/// `StandardHideDesktopIcons`, `HideDesktop`) are not used: on a Mac with
/// visible icons both read 1, so they don't say what is on screen.
enum DesktopVisibility {
    static func isHidden() -> Bool {
        guard let create = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString) else {
            return false
        }
        if let b = create as? Bool { return !b }
        if let s = create as? String { return ["0", "false", "no"].contains(s.lowercased()) }
        return false
    }
}

extension NSAppleEventDescriptor {
    var listItems: [NSAppleEventDescriptor] {
        let list = descriptorType == fourCC("list") ? self : (coerce(toDescriptorType: fourCC("list")) ?? self)
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0) }
    }
}

func fourCC(_ s: String) -> FourCharCode {
    s.utf8.prefix(4).reduce(0) { ($0 << 8) | FourCharCode($1) }
}

func fourCCString(_ code: FourCharCode) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
    return String(bytes: bytes, encoding: .macOSRoman) ?? "????"
}
