// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloAdminKit
import SiloClient
import SiloDiscovery
import SiloKit
import SmdKit
import SmdSidecar
import Synchronization
import Testing

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The console against a silo-shaped stub: every test hands the protocol the answers a real
/// silo would give and pins the engine's replies to the spec's promises — the classes, the
/// wire order, and what is and is not stored. Serial because the handler is one static seam.
@Suite(.serialized)
struct AdminConsoleTests {
    private final class Stub: URLProtocol, @unchecked Sendable {
        static let handler = Mutex<@Sendable (URLRequest) throws -> (Int, Data)?>({ _ in nil })

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            do {
                guard let (status, data) = try Self.handler.withLock({ try $0(request) }),
                    let url = request.url,
                    let response = HTTPURLResponse(
                        url: url,
                        statusCode: status,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )
                else { throw SiloClientError.badPath(request.url?.absoluteString ?? "") }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    private static let clock = Date(timeIntervalSince1970: 1_790_000_000)

    /// The verify probe's admission: OperatorStatus, not ServerInfo, is what /v1/operator serves.
    private static let active = #"{"phase":"active"}"#

    private static func serverInfo(_ id: String, _ name: String, bootstrap: Bool) -> String {
        #"{"id":"\#(id)","name":"\#(name)","bootstrap":\#(bootstrap)}"#
    }

    /// A console wired to the stub, its clock stopped at `clock` and its browse fixed.
    private static func console(
        registry: SiloRegistry = SiloRegistry(),
        drafts: DraftStore = DraftStore(),
        passkeys: InMemoryPasskeyStore = InMemoryPasskeyStore(),
        discovered: [DiscoveredSilo] = [],
        answering handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)?
    ) -> AdminConsole {
        answer(with: handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return AdminConsole(
            registry: registry,
            drafts: drafts,
            passkeys: passkeys,
            session: URLSession(configuration: configuration),
            now: { clock },
            browse: { discovered }
        )
    }

    private static func answer(with handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)?) {
        Stub.handler.withLock { $0 = handler }
    }

    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: 1024)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private func row(
        _ id: String,
        in rows: [AdminConsole.Silo],
        fileID: String = #fileID,
        filePath: String = #filePath,
        line: Int = #line,
        column: Int = #column
    ) throws -> AdminConsole.Silo {
        try #require(
            rows.first { $0.id == id },
            "no row for \(id)",
            sourceLocation: SourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
        )
    }

    // MARK: - The registry

    @Test func browsingRefreshesNeverForgets() async throws {
        let registry = SiloRegistry()
        let lastSeen = Date(timeIntervalSince1970: 1_700_000_000)
        try registry.merge(
            RegisteredSilo(
                id: "attic",
                name: "Attic Silo",
                url: URL(string: "http://attic.local:8080")!,
                lastSeen: lastSeen,
                hasStoredPasskey: false
            )
        )
        let wire = Mutex<[String]>([])
        let console = Self.console(
            registry: registry,
            discovered: [DiscoveredSilo(name: "Living Room Silo", host: "living.local", port: 8080)]
        ) { request in
            guard let url = request.url else { return nil }
            wire.withLock { $0.append("\(request.httpMethod ?? "?") \(url.host ?? "?")\(url.path)") }
            guard url.host == "living.local", url.path == "/v1/server" else { return nil }
            return (200, Data(Self.serverInfo("living", "Living Room Silo", bootstrap: true).utf8))
        }

        let rows = await console.refresh()

        let attic = try row("attic", in: rows)
        #expect(attic.lastSeen == lastSeen, "an absent silo renders with its last-seen time")
        #expect(attic.classification == .unreachable, "absent is a class of its own now")
        #expect(attic.lastKnownAccess == nil, "never probed, so nothing known of access")
        let living = try row("living", in: rows)
        #expect(living.classification == .bootstrap)
        #expect(living.lastSeen == Self.clock)
        let merged = try #require(registry.entry(for: "living"))
        #expect(merged.name == "Living Room Silo")
        #expect(merged.url == URL(string: "http://living.local:8080"))
        #expect(merged.lastSeen == Self.clock)
        #expect(!merged.hasStoredPasskey)
        #expect(wire.withLock { $0 } == ["GET living.local/v1/server"], "the absent silo is never asked anything")
    }

    @Test func aTypedAddressResolvesAndMerges() async throws {
        let registry = SiloRegistry()
        let console = Self.console(registry: registry) { request in
            guard let url = request.url, url.host == "corner.local", url.path == "/v1/server" else { return nil }
            return (200, Data(Self.serverInfo("corner", "Corner Silo", bootstrap: false).utf8))
        }

        let rows = await console.refresh(typedURLs: [URL(string: "http://corner.local:9000")!])

        let corner = try row("corner", in: rows)
        #expect(corner.classification == .withoutAccess, "first contact: reachable, nothing held — the act is to claim")
        #expect(corner.url == URL(string: "http://corner.local:9000"))
        let merged = try #require(registry.entry(for: "corner"))
        #expect(merged.url == URL(string: "http://corner.local:9000"))
        #expect(merged.lastSeen == Self.clock)
    }

    // MARK: - The four classes

    @Test func everyShownSiloIsExactlyOneClass() async throws {
        let registry = SiloRegistry()
        for id in ["access", "locked", "nohands"] {
            try registry.merge(
                RegisteredSilo(
                    id: id,
                    name: id,
                    url: URL(string: "http://\(id).local:8080")!,
                    lastSeen: Self.clock,
                    hasStoredPasskey: id != "nohands"
                )
            )
        }
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("key-a", for: "access")
        passkeys.store("key-b", for: "locked")
        let noderequests = Mutex<[String?]>([])
        // nohands is registered but not discovered: it is the row that has gone quiet.
        let console = Self.console(
            registry: registry,
            passkeys: passkeys,
            discovered: ["boot", "newbie", "access", "locked"].map {
                DiscoveredSilo(name: $0, host: "\($0).local", port: 8080)
            }
        ) { request in
            guard let url = request.url, let host = url.host else { return nil }
            let id = String(host.split(separator: ".")[0])
            switch (id, url.path) {
            case ("boot", "/v1/server"):
                return (200, Data(Self.serverInfo("boot", "Boot", bootstrap: true).utf8))
            case ("newbie", "/v1/server"):
                return (200, Data(Self.serverInfo("newbie", "Newbie", bootstrap: false).utf8))
            case ("access", "/v1/server"):
                return (200, Data(Self.serverInfo("access", "Access", bootstrap: false).utf8))
            case ("access", "/v1/operator"):
                noderequests.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization")) }
                return request.value(forHTTPHeaderField: "Authorization") == "Bearer key-a"
                    ? (200, Data(Self.active.utf8)) : (401, Data())
            case ("locked", "/v1/server"):
                return (200, Data(Self.serverInfo("locked", "Locked", bootstrap: false).utf8))
            case ("locked", "/v1/operator"):
                noderequests.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization")) }
                return (401, Data())
            default:
                return nil
            }
        }

        let rows = await console.refresh()

        #expect(try row("boot", in: rows).classification == .bootstrap)
        let newbie = try row("newbie", in: rows)
        #expect(newbie.classification == .withoutAccess)
        #expect(newbie.lastKnownAccess == nil, "never asked, so no verdict")
        let access = try row("access", in: rows)
        #expect(access.classification == .withAccess)
        #expect(access.lastKnownAccess == true)
        let locked = try row("locked", in: rows)
        #expect(locked.classification == .withoutAccess)
        #expect(locked.lastKnownAccess == false, "the refusal is the last thing known of it")
        let nohands = try row("nohands", in: rows)
        #expect(nohands.classification == .unreachable)
        #expect(nohands.lastKnownAccess == nil, "the registry kept no verdict for it")
        #expect(Set(rows.map(\.id)).count == 5, "each silo exactly one row")
        #expect(
            noderequests.withLock { $0 }.map { $0 ?? "(none)" }.sorted() == ["Bearer key-a", "Bearer key-b"],
            "the probe asks only reachable silos with a passkey, with that passkey as bearer"
        )
    }

    @Test func theProbeDecides() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "probe",
                name: "Probe",
                url: URL(string: "http://probe.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: true
            )
        )
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "probe")
        let accepts = Mutex("held")
        let console = Self.console(
            registry: registry,
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Probe", host: "probe.local", port: 8080)]
        ) { request in
            guard let url = request.url else { return nil }
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("probe", "Probe", bootstrap: false).utf8))
            case "/v1/operator":
                return request.value(forHTTPHeaderField: "Authorization") == "Bearer \(accepts.withLock { $0 })"
                    ? (200, Data(Self.active.utf8)) : (401, Data())
            default: return nil
            }
        }

        let first = try row("probe", in: await console.refresh())
        #expect(first.classification == .withAccess)
        #expect(first.lastKnownAccess == true)

        accepts.withLock { $0 = "rotated" }
        let second = try row("probe", in: await console.refresh())
        #expect(second.classification == .withoutAccess)
        #expect(second.lastKnownAccess == false, "the probe's refusal is what is now known")
        #expect(passkeys.passkey(for: "probe") == "held", "a refused probe removes nothing")
    }

    @Test func unreachableIsLastKnownNotUnknown() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "home",
                name: "Home Silo",
                url: URL(string: "http://home.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: true
            )
        )
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("key", for: "home")
        let alive = Mutex(true)
        let probed = Mutex(0)
        let console = Self.console(
            registry: registry,
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8080)]
        ) { request in
            guard alive.withLock({ $0 }), let url = request.url else { return nil }
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case "/v1/operator":
                probed.withLock { $0 += 1 }
                return (200, Data(Self.active.utf8))
            default: return nil
            }
        }

        #expect(try row("home", in: await console.refresh()).classification == .withAccess)
        #expect(registry.entry(for: "home")?.lastKnownAccess == true, "the verdict outlives the refresh that earned it")
        #expect(probed.withLock { $0 } == 1)

        alive.withLock { $0 = false }
        let held = try row("home", in: await console.refresh())
        #expect(held.classification == .withAccess, "one miss changes nothing the operator can see")
        #expect(held.lastSeen == Self.clock)

        let gone = try row("home", in: await console.refresh())
        #expect(gone.classification == .unreachable)
        #expect(gone.lastKnownAccess == true, "last-known, not unknown")
        #expect(gone.lastSeen == Self.clock)
        #expect(probed.withLock { $0 } == 1, "an unreachable silo is not probed")
    }

    @Test func oneMissDisturbsNothing() async throws {
        let alive = Mutex(true)
        let console = Self.console(discovered: [DiscoveredSilo(name: "Attic Silo", host: "attic.local", port: 8080)]) {
            request in
            guard alive.withLock({ $0 }), let url = request.url, url.host == "attic.local", url.path == "/v1/server"
            else { return nil }
            return (200, Data(Self.serverInfo("attic", "Attic Silo", bootstrap: true).utf8))
        }

        let met = try row("attic", in: await console.refresh())
        #expect(met.classification == .bootstrap)
        #expect(met.lastSeen == Self.clock)

        alive.withLock { $0 = false }
        let held = try row("attic", in: await console.refresh())
        #expect(held.classification == .bootstrap, "the last verified class holds through one miss")
        #expect(held.lastSeen == Self.clock, "the last-seen clock stands still")

        let quiet = try row("attic", in: await console.refresh())
        #expect(quiet.classification == .unreachable, "the second consecutive miss may call it quiet")
        #expect(quiet.lastSeen == Self.clock)
    }

    @Test func contactHealsAtOnce() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "probe",
                name: "Probe",
                url: URL(string: "http://probe.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: true
            )
        )
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "probe")
        let alive = Mutex(true)
        let accepts = Mutex("held")
        let console = Self.console(
            registry: registry,
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Probe", host: "probe.local", port: 8080)]
        ) { request in
            guard alive.withLock({ $0 }), let url = request.url else { return nil }
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("probe", "Probe", bootstrap: false).utf8))
            case "/v1/operator":
                return request.value(forHTTPHeaderField: "Authorization") == "Bearer \(accepts.withLock { $0 })"
                    ? (200, Data(Self.active.utf8)) : (401, Data())
            default: return nil
            }
        }

        #expect(try row("probe", in: await console.refresh()).classification == .withAccess)

        alive.withLock { $0 = false }
        #expect(
            try row("probe", in: await console.refresh()).classification == .withAccess,
            "one miss holds the last verified class"
        )

        accepts.withLock { $0 = "rotated" }
        alive.withLock { $0 = true }
        let healed = try row("probe", in: await console.refresh())
        #expect(healed.classification == .withoutAccess, "contact renders this sweep's verdict at once, whatever it is")
        #expect(healed.lastKnownAccess == false, "the refusal is what is now known")
    }

    @Test func launchedIntoSilenceReadsTheRegistrysVerdicts() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "home",
                name: "Home Silo",
                url: URL(string: "http://home.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: true,
                lastKnownAccess: true
            )
        )
        try registry.merge(
            RegisteredSilo(
                id: "attic",
                name: "Attic Silo",
                url: URL(string: "http://attic.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: false
            )
        )
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("key", for: "home")
        let probed = Mutex(0)
        let console = Self.console(
            registry: registry,
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8080)]
        ) { request in
            if request.url?.path == "/v1/operator" { probed.withLock { $0 += 1 } }
            return nil
        }

        let rows = await console.refresh()
        #expect(try row("home", in: rows).classification == .withAccess, "a kept access verdict holds the first miss")
        #expect(try row("attic", in: rows).classification == .unreachable, "nothing recorded, so nothing to hold")
        #expect(probed.withLock { $0 } == 0, "a missed silo is never probed")

        let again = await console.refresh()
        let gone = try row("home", in: again)
        #expect(gone.classification == .unreachable, "the second miss is the one that calls it quiet")
        #expect(gone.lastKnownAccess == true, "last-known, not unknown")
    }

    // MARK: - One sweep at a time

    @Test func twoCallsOneSweep() async throws {
        let asked = Mutex(0)
        let console = Self.console(discovered: [DiscoveredSilo(name: "Hall Silo", host: "hall.local", port: 8080)]) {
            request in
            guard let url = request.url, url.host == "hall.local", url.path == "/v1/server" else { return nil }
            asked.withLock { $0 += 1 }
            Thread.sleep(forTimeInterval: 0.15)
            return (200, Data(Self.serverInfo("hall", "Hall Silo", bootstrap: true).utf8))
        }

        async let first = console.refresh()
        async let second = console.refresh()
        let (one, two) = await (first, second)

        #expect(asked.withLock { $0 } == 1, "the second call joins the sweep in flight — the silo is asked once")
        #expect(one.map(\.id) == two.map(\.id), "both callers receive the sweep's rows")
    }

    // MARK: - The setup flow

    @Test func setupFromTheChair() async throws {
        let store = InMemoryPasskeyStore()
        let registry = SiloRegistry()
        let wire = Mutex<[String]>([])
        let console = Self.console(
            registry: registry,
            passkeys: store,
            discovered: [DiscoveredSilo(name: "Fresh Silo", host: "fresh.local", port: 8080)]
        ) { request in
            guard let url = request.url else { return nil }
            switch url.path {
            case "/v1/server":
                return request.httpMethod == "GET"
                    ? (200, Data(Self.serverInfo("s1", "Fresh Silo", bootstrap: true).utf8)) : nil
            case "/v1/setup":
                wire.withLock { $0.append("stage") }
                return (202, Data(#"{"id":"s1","name":"Living Room Silo","confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
            case "/v1/setup/confirm":
                if store.passkey(for: "s1") == nil { Issue.record("the confirm raced the Keychain write") }
                wire.withLock { $0.append("confirm") }
                return (201, Data(Self.serverInfo("s1", "Living Room Silo", bootstrap: false).utf8))
            default:
                return nil
            }
        }

        let fresh = try row("s1", in: await console.refresh())
        let prepared = try await console.prepareSetup(fresh)
        guard case .minted(let shown) = prepared.presentation else {
            Issue.record("a fresh attempt mints and shows the passkey")
            return
        }

        let rendered = try await console.runSetup(prepared, name: "Living Room Silo")

        #expect(wire.withLock { $0 } == ["stage", "confirm"])
        #expect(store.passkey(for: "s1") == shown, "the passkey is stored before the confirm is sent")
        #expect(rendered.classification == .withAccess)
        #expect(rendered.lastKnownAccess == true)
        #expect(rendered.name == "Living Room Silo")
        let merged = try #require(registry.entry(for: "s1"))
        #expect(merged.hasStoredPasskey)
        #expect(merged.lastKnownAccess == true)
        #expect(
            try row("s1", in: await console.silos).classification == .withAccess,
            "the rendered list moves with the flow"
        )
    }

    @Test func aLiveStageIsFinishedByConsent() async throws {
        let store = InMemoryPasskeyStore()
        store.store("kept-from-attempt-one", for: "s7")
        let wire = Mutex<[String]>([])
        let console = Self.console(
            passkeys: store,
            discovered: [DiscoveredSilo(name: "Fresh Silo", host: "fresh.local", port: 8080)]
        ) { request in
            guard let url = request.url else { return nil }
            wire.withLock { $0.append("\(request.httpMethod ?? "?") \(url.path)") }
            switch url.path {
            case "/v1/server":
                return request.httpMethod == "GET"
                    ? (200, Data(Self.serverInfo("s7", "Fresh Silo", bootstrap: true).utf8)) : nil
            case "/v1/operator":
                return request.value(forHTTPHeaderField: "Authorization") == "Bearer kept-from-attempt-one"
                    ? (200, Data(#"{"phase":"pending","confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
                    : (401, Data())
            case "/v1/setup":
                Issue.record("a resumed stage re-stages nothing")
                return nil
            case "/v1/setup/confirm":
                #expect(
                    request.value(forHTTPHeaderField: "Authorization") == "Bearer kept-from-attempt-one",
                    "the confirm spends the residue, not something minted"
                )
                return (201, Data(Self.serverInfo("s7", "Fresh Silo", bootstrap: false).utf8))
            default:
                return nil
            }
        }

        let fresh = try row("s7", in: await console.refresh())
        let prepared = try await console.prepareSetup(fresh)
        #expect(prepared.presentation == .reused, "the residue is never shown again")
        #expect(
            prepared.resumingUntil?.timeIntervalSince1970 == 1_790_244_600,
            "the sheet learns when the standing window shuts"
        )

        let rendered = try await console.runSetup(prepared, name: nil)

        #expect(rendered.classification == .withAccess)
        #expect(rendered.lastKnownAccess == true)
        #expect(
            wire.withLock { $0 } == ["GET /v1/server", "GET /v1/operator", "POST /v1/setup/confirm"],
            "probe first; consent sends the confirm alone"
        )
    }

    @Test func aDeadResidueIsReplaced() async throws {
        let store = InMemoryPasskeyStore()
        store.store("dead-key", for: "s8")
        let staged = Mutex<String?>(nil)
        let heldAtConfirm = Mutex<String?>(nil)
        let wire = Mutex<[String]>([])
        let console = Self.console(
            passkeys: store,
            discovered: [DiscoveredSilo(name: "Fresh Silo", host: "fresh.local", port: 8080)]
        ) { request in
            guard let url = request.url else { return nil }
            wire.withLock { $0.append("\(request.httpMethod ?? "?") \(url.path)") }
            switch url.path {
            case "/v1/server":
                return request.httpMethod == "GET"
                    ? (200, Data(Self.serverInfo("s8", "Fresh Silo", bootstrap: true).utf8)) : nil
            case "/v1/operator":
                return (401, Data())
            case "/v1/setup":
                let body = Self.body(of: request).flatMap {
                    try? JSONSerialization.jsonObject(with: $0) as? [String: String]
                }
                staged.withLock { $0 = body?["passkey"] }
                return (202, Data(#"{"id":"s8","name":"Fresh Silo","confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
            case "/v1/setup/confirm":
                heldAtConfirm.withLock { $0 = store.passkey(for: "s8") }
                return (201, Data(Self.serverInfo("s8", "Fresh Silo", bootstrap: false).utf8))
            default:
                return nil
            }
        }

        let fresh = try row("s8", in: await console.refresh())
        let prepared = try await console.prepareSetup(fresh)
        guard case .minted(let shown) = prepared.presentation else {
            Issue.record("a dead residue is replaced, not reused")
            return
        }
        #expect(shown != "dead-key")
        #expect(prepared.resumingUntil == nil, "a dead stage offers nothing to finish")
        #expect(store.passkey(for: "s8") == "dead-key", "the residue is discarded only by being replaced")

        _ = try await console.runSetup(prepared, name: nil)

        #expect(staged.withLock { $0 } == shown, "the new stage sends the fresh mint, not the residue")
        #expect(heldAtConfirm.withLock { $0 } == shown, "the write-ahead overwrote the residue in the Keychain")
        #expect(
            wire.withLock { $0 } == ["GET /v1/server", "GET /v1/operator", "POST /v1/setup", "POST /v1/setup/confirm"],
            "probe first, then the pair in full"
        )
    }

    @Test func someoneElseGotThereFirst() async throws {
        let store = InMemoryPasskeyStore()
        store.store("stay-key", for: "residue")
        let console = Self.console(
            passkeys: store,
            discovered: [
                DiscoveredSilo(name: "Fresh", host: "fresh.local", port: 8080),
                DiscoveredSilo(name: "Residue", host: "residue.local", port: 8080),
            ]
        ) { request in
            guard let url = request.url, let host = url.host else { return nil }
            let id = host == "fresh.local" ? "fresh" : "residue"
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo(id, id, bootstrap: true).utf8))
            case "/v1/setup": return (410, Data())
            case "/v1/operator": return (401, Data())
            default: return nil
            }
        }
        let rows = await console.refresh()

        let fresh = try await console.prepareSetup(row("fresh", in: rows))
        guard case .minted(let minted) = fresh.presentation else {
            Issue.record("nothing held, so minted")
            return
        }
        do {
            _ = try await console.runSetup(fresh, name: nil)
            Issue.record("a finished silo must refuse the staging")
        } catch AdminConsole.SetupRefusal.noLongerInBootstrap {}
        #expect(store.passkey(for: "fresh") == nil, "the minted passkey is discarded, not filed")
        #expect(minted != "stay-key")
        let finished = try row("fresh", in: await console.silos)
        #expect(finished.classification == .withoutAccess, "classified by the probe's refusal")
        #expect(finished.lastKnownAccess == nil, "nothing held, so nothing asked")

        let residue = try await console.prepareSetup(row("residue", in: rows))
        do {
            _ = try await console.runSetup(residue, name: nil)
            Issue.record("a finished silo must refuse the staging")
        } catch AdminConsole.SetupRefusal.noLongerInBootstrap {}
        #expect(store.passkey(for: "residue") == "stay-key", "what the Keychain held from before stays")
        let held = try row("residue", in: await console.silos)
        #expect(held.classification == .withoutAccess)
        #expect(held.lastKnownAccess == false, "the held key was asked and refused")
    }

    @Test func setupStagedElsewhere() async throws {
        let store = InMemoryPasskeyStore()
        let registry = SiloRegistry()
        let wire = Mutex<[String]>([])
        let console = Self.console(
            registry: registry,
            passkeys: store,
            discovered: [DiscoveredSilo(name: "Busy Silo", host: "busy.local", port: 8080)]
        ) { request in
            guard let url = request.url else { return nil }
            wire.withLock { $0.append(url.path) }
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("busy", "Busy Silo", bootstrap: true).utf8))
            case "/v1/setup": return (409, Data(#"{"confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
            default: return nil
            }
        }

        let busy = try row("busy", in: await console.refresh())
        let prepared = try await console.prepareSetup(busy)

        do {
            _ = try await console.runSetup(prepared, name: nil)
            Issue.record("staging over another console's stage")
        } catch AdminConsole.SetupRefusal.stagedElsewhere(let until) {
            #expect(until.timeIntervalSince1970 == 1_790_244_600, "the operator is shown the window being waited out")
        }
        #expect(store.passkey(for: "busy") == nil)
        #expect(registry.entry(for: "busy")?.hasStoredPasskey != true)
        #expect(wire.withLock { $0 } == ["/v1/server", "/v1/setup"], "nothing follows a 409 — no store, no confirm")
    }

    // MARK: - Claim

    @Test func wrongPasskeyNothingKept() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "known",
                name: "Known Silo",
                url: URL(string: "http://known.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: false
            )
        )
        let store = InMemoryPasskeyStore()
        let console = Self.console(registry: registry, passkeys: store) { request in
            guard let url = request.url else { return nil }
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("known", "Known Silo", bootstrap: false).utf8))
            case "/v1/operator": return (401, Data())
            default: return nil
            }
        }

        let rows = await console.refresh(typedURLs: [URL(string: "http://known.local:8080")!])
        let known = try row("known", in: rows)
        #expect(known.classification == .withoutAccess)

        do {
            _ = try await console.claim(known, passkey: "nope")
            Issue.record("a refused passkey must keep nothing")
        } catch is AdminConsole.ClaimRefused {}
        #expect(store.passkey(for: "known") == nil)
        #expect(registry.entry(for: "known")?.hasStoredPasskey == false)
        let spared = try row("known", in: await console.refresh(typedURLs: [URL(string: "http://known.local:8080")!]))
        #expect(spared.classification == .withoutAccess, "the silo stays without access")
        #expect(spared.lastKnownAccess == nil, "a refused claim leaves nothing stored, so nothing probed")
    }

    @Test func aClaimVerifiesBeforeItStores() async throws {
        let registry = SiloRegistry()
        let store = InMemoryPasskeyStore()
        let storedTooSoon = Mutex(false)
        let console = Self.console(registry: registry, passkeys: store) { request in
            guard let url = request.url else { return nil }
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("found", "Found Silo", bootstrap: false).utf8))
            case "/v1/operator":
                if store.passkey(for: "found") != nil { storedTooSoon.withLock { $0 = true } }
                return request.value(forHTTPHeaderField: "Authorization") == "Bearer filed"
                    ? (200, Data(Self.active.utf8)) : (401, Data())
            default: return nil
            }
        }

        let found = try row("found", in: await console.refresh(typedURLs: [URL(string: "http://found.local:8080")!]))
        #expect(found.classification == .withoutAccess, "never met and met-then-refused are the same act")

        let claimed = try await console.claim(found, passkey: "filed")

        #expect(!storedTooSoon.withLock { $0 }, "the probe is the gate, not the aftermath")
        #expect(claimed.classification == .withAccess)
        #expect(claimed.lastKnownAccess == true)
        #expect(store.passkey(for: "found") == "filed")
        let merged = try #require(registry.entry(for: "found"))
        #expect(merged.hasStoredPasskey)
        #expect(merged.lastKnownAccess == true)
    }

    // MARK: - Settings

    private static func settingsReport(name: String, embeddedNode: Bool = false) -> String {
        #"{"editable":{"name":"\#(name)","embeddedNode":\#(embeddedNode),"advertise":true,"libraries":[{"id":"films","path":"/srv/media/films"}]},"readOnly":{"serverID":"home","host":"0.0.0.0","port":8742,"libraryRoots":["/srv/media"],"stateDirectory":"/var/lib/silo"}}"#
    }

    @Test func settingsAreAskedWithTheHeldPasskey() async throws {
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)]
        ) { request in
            guard let url = request.url else { return nil }
            let operatorBearer = request.value(forHTTPHeaderField: "Authorization") == "Bearer held"
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case "/v1/operator": return operatorBearer ? (200, Data(Self.active.utf8)) : (401, Data())
            case "/v1/settings":
                return operatorBearer ? (200, Data(Self.settingsReport(name: "Home Silo").utf8)) : (401, Data())
            default: return nil
            }
        }
        let home = try row("home", in: await console.refresh())
        #expect(home.classification == .withAccess)

        let report = try await console.settings(of: home)
        #expect(
            report.editable
                == SiloClient.SettingsReport.Editable(
                    name: "Home Silo",
                    embeddedNode: false,
                    advertise: true,
                    libraries: [SiloClient.SettingsReport.Library(id: "films", path: "/srv/media/films")]
                )
        )
        #expect(report.readOnly.stateDirectory == "/var/lib/silo")
        #expect(report.readOnly.libraryRoots == ["/srv/media"])

        passkeys.store("rotated-away", for: "home")
        await #expect(throws: AdminConsole.NoAccess.self) { try await console.settings(of: home) }
        passkeys.remove(for: "home")
        await #expect(throws: AdminConsole.NoAccess.self) { try await console.settings(of: home) }
    }

    @Test func aSettingsChangeSendsOnlyWhatChangedAndARenameIsRendered() async throws {
        let registry = SiloRegistry()
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let sent = Mutex<[String]>([])
        let console = Self.console(
            registry: registry,
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)]
        ) { request in
            guard let url = request.url else { return nil }
            switch (request.httpMethod, url.path) {
            case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
            case ("PATCH", "/v1/settings"):
                let body = String(decoding: Self.body(of: request) ?? Data(), as: UTF8.self)
                sent.withLock { $0.append(body) }
                struct Patch: Decodable { var name: String? }
                let patch = try JSONDecoder().decode(Patch.self, from: Data(body.utf8))
                if patch.name == "" { return (400, Data(#"{"detail":"the name cannot be empty"}"#.utf8)) }
                return (200, Data(Self.settingsReport(name: patch.name ?? "Home Silo", embeddedNode: true).utf8))
            default: return nil
            }
        }
        let home = try row("home", in: await console.refresh())

        await #expect(throws: AdminConsole.SettingsRefused(reason: "the name cannot be empty")) {
            try await console.updateSettings(of: home, SiloClient.SettingsPatch(name: ""))
        }
        #expect(try row("home", in: await console.silos).name == "Home Silo", "a refusal changes nothing")

        let report = try await console.updateSettings(of: home, SiloClient.SettingsPatch(name: "Loft Silo"))
        #expect(report.editable.name == "Loft Silo")
        #expect(sent.withLock { $0.last } == #"{"name":"Loft Silo"}"#, "only what changed travels")
        #expect(try row("home", in: await console.silos).name == "Loft Silo", "the row takes the new name at once")
        #expect(registry.entry(for: "home")?.name == "Loft Silo", "and the registry keeps it")
    }

    // MARK: - Rulesets

    /// A silo with access holding `household`: version 3 on the standard, version 4 on a trial branch,
    /// and version 3's audio rules every one of them conditioned.
    private static func rulesetSilo(
        pending: Int = 0,
        asked: @escaping @Sendable (String) -> Void
    ) -> @Sendable (URLRequest) throws -> (Int, Data)? {
        { request in
            guard let url = request.url else { return nil }
            asked(url.path + (url.query.map { "?\($0)" } ?? ""))
            switch url.path {
            case "/v1/server": return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case "/v1/operator": return (200, Data(Self.active.utf8))
            case "/v1/settings": return (200, Data(Self.settingsReport(name: "Home Silo").utf8))
            case "/v1/rulesets":
                return (
                    200,
                    Data(
                        #"[{"name":"household","version":4,"standard":3,"versions":[{"version":1,"branch":"standard","presentations":3},{"version":2,"branch":"standard","parent":1,"presentations":0},{"version":3,"branch":"standard","parent":2,"presentations":1},{"version":4,"branch":"trial","parent":3,"presentations":0}]}]"#
                            .utf8
                    )
                )
            case "/v1/rulesets/household/branches":
                return (
                    200,
                    Data(
                        #"[{"name":"standard","head":3,"closed":false},{"name":"trial","base":3,"head":4,"upToDateWith":3,"closed":false}]"#
                            .utf8
                    )
                )
            case "/v1/rulesets/household":
                let reading =
                    ##"{"name":"household","rules":[{"name":"#1","scope":"video","conditions":[],"action":{"copy":{}}},{"name":"lossless-main","scope":"audio","conditions":[{"fact":"audio.lossless","test":"is","value":"true"}],"action":{"copy":{}}},{"name":"commentary","scope":"audio","conditions":[{"fact":"audio.role","test":"is","value":"commentary"}],"action":{"encode":{"_0":{"codec":"aac","bitrate":"96k","channels":2,"filters":[],"options":{}}}}}],"outputs":[{"container":"mkv"}]}"##
                return (
                    200,
                    Data(
                        ##"{"name":"household","version":3,"branch":"standard","document":"<ruleset/>","reading":\##(reading)}"##
                            .utf8
                    )
                )
            case "/v1/libraries/films/out-of-date":
                let stack = #"{"ruleset":{"name":"household","version":1},"layers":[]}"#
                return (
                    200,
                    Data(
                        #"{"presentations":[{"container":"00000000000000f1","item":"feature","recipe":"r1","outcome":"outOfDate","madeBy":\#(stack),"checkedAgainst":{"ruleset":{"name":"household","version":3},"layers":[]},"changes":[{"kind":"audio","index":2,"was":{"copy":{}},"now":{"drop":{}}}],"sources":[{"id":"s1","copies":[]}]}],"pending":\#(pending),"placedWithoutJob":0}"#
                            .utf8
                    )
                )
            default: return nil
            }
        }
    }

    @Test func aRulesetOpensAtItsStandardsHeadBesideTheSilosReading() async throws {
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let sent = Mutex<[String]>([])
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)],
            answering: Self.rulesetSilo { path in sent.withLock { $0.append(path) } }
        )
        let home = try row("home", in: await console.refresh())

        let opened = try await console.open(ruleset: "household", of: home)
        #expect(
            sent.withLock { $0 }.contains("/v1/rulesets/household?version=3"),
            "the standard's head, not the latest version, which is on a branch"
        )
        #expect(opened.document.version == 3)
        #expect(opened.branches.map(\.name) == ["standard", "trial"])
        #expect(opened.summary.versions?.map(\.presentations) == [3, 0, 1, 0])
        let reading = try #require(opened.document.reading)
        #expect(reading.byScope.map(\.scope) == [.video, .audio])
        #expect(
            reading.byScope[1].rules.map(\.name) == ["lossless-main", "commentary"],
            "in document order within the scope"
        )
        #expect(reading.scopesWithoutCatchAll == [.audio], "every audio rule has conditions; the video rule has none")
        #expect(reading.rules[2].action.summary == "encode aac 96k 2ch")

        _ = try await console.open(ruleset: "household", version: 4, of: home)
        #expect(sent.withLock { $0 }.last == "/v1/rulesets/household?version=4", "and any other version, when chosen")
    }

    @Test func eachLibrarysOutOfDateIsReadWithWhatIsStillToCheck() async throws {
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let sent = Mutex<[String]>([])
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)],
            answering: Self.rulesetSilo(pending: 12) { path in sent.withLock { $0.append(path) } }
        )
        let home = try row("home", in: await console.refresh())

        let reports = try await console.outOfDate(of: home)
        #expect(reports.map(\.library) == ["films"])
        #expect(reports[0].report.pending == 12, "twelve still to be checked")
        let presentation = try #require(reports[0].report.presentations.first)
        #expect(presentation.madeBy.summary == "household@1")
        #expect(presentation.changes.map { "\($0.was.summary) → \($0.now.summary)" } == ["copy → drop"])
        #expect(!presentation.everySourceHasACopy, "its one source has no copy")
        #expect(
            !sent.withLock { $0 }.contains { $0.contains("/jobs") || $0.contains("/apply") },
            "and nothing is made again"
        )
    }

    // MARK: - Pending actions

    /// A library's digests as a silo answers them, from its sidecars, by SiloKit's formula.
    private static func digestJSON(_ sidecar: Sidecar, parent: ContainerID? = nil) -> String {
        let digest = SiloKit.ContainerDigest.digest(of: sidecar)
        let parent = parent.map { #","parent":"\#($0.value)""# } ?? ""
        let omitted = digest.omitted.map { #""\#($0)""# }.joined(separator: ",")
        return
            #"{"id":"\#(sidecar.container.id.value)","displayTitle":"\#(sidecar.container.displayTitle)"\#(parent),"digest":"\#(digest.digest)","omitted":[\#(omitted)]}"#
    }

    /// Each library's pending actions are read with its out-of-date report, its attention's first
    /// page and every page of its digests; compared with smddb's clone by digest alone, a field smddb
    /// never takes being no difference; and grouped for each section: a season missing with its
    /// episodes is one entry, and the containers smddb lacks gather under the highest of them.
    @Test func eachLibrarysPendingActionsAreReadAndComparedWithSmddbByDigest() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }

        var matching = Container(
            id: ContainerID("00000000000000f1")!,
            type: .movie,
            title: Title("Alien")!,
            year: 1979,
            yearInTitle: true
        )
        matching.outline = "The library's outline, read from TMDb."
        var record = matching
        record.outline = "smddb's own outline."
        try await database.save(record)
        let corrected = Container(
            id: ContainerID("00000000000000f2")!,
            type: .movie,
            title: Title("Aliens")!,
            year: 1986,
            yearInTitle: true
        )
        var older = corrected
        older.year = 1985
        try await database.save(older)
        let lacking = [Self.series(naming: [Self.season12]), Self.season12, Self.ark]

        let tmdb = [Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)]
        let digests = [
            Self.digestJSON(Sidecar(container: matching, attributions: tmdb)),
            Self.digestJSON(Sidecar(container: corrected)),
            Self.digestJSON(Sidecar(container: lacking[0])),
            Self.digestJSON(Sidecar(container: lacking[1]), parent: lacking[0].id),
            Self.digestJSON(Sidecar(container: lacking[2]), parent: lacking[1].id),
        ]
        let missing = #""missing":{"reason":"%@","since":"2026-12-22T10:00:00Z","path":"%@"}"#
        func entry(_ id: String, _ reason: String, group: String) -> String {
            let marked = String(format: missing, reason, "\(id)/container.smd")
            return
                #"{"kind":"missing","group":"\#(group)","container":"\#(id)","path":"\#(id)/container.smd",\#(marked)}"#
        }
        let counts =
            #"{"missing":{"gone":1,"unreached":2},"findings":[{"kind":"layoutName","severity":"warning","count":1}],"outOfDate":1,"pending":12}"#
        let season = lacking[1].id.value
        let firstPage = [entry(season, "gone", group: season), entry(lacking[2].id.value, "unreached", group: season)]
        let secondPage = [
            entry("0000000000000065", "unreached", group: season),
            #"{"kind":"layoutName","group":"00000000000000f2","container":"00000000000000f2","path":"Aliens (1985)/container.smd","severity":"warning","text":"not the layout's name"}"#,
        ]

        let sent = Mutex<[String]>([])
        let outOfDate = Self.rulesetSilo(pending: 12) { path in sent.withLock { $0.append(path) } }
        let console = Self.console(
            passkeys: { () -> InMemoryPasskeyStore in
                let passkeys = InMemoryPasskeyStore()
                passkeys.store("held", for: "home")
                return passkeys
            }(),
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)]
        ) { request in
            guard let url = request.url else { return nil }
            let query = url.query ?? ""
            switch url.path {
            case "/v1/libraries/films/attention":
                sent.withLock { $0.append(url.path + "?" + query) }
                let page = query.contains("next=two") ? secondPage : firstPage
                let next = query.contains("next=two") ? "" : #","next":"two""#
                return (
                    200,
                    Data(
                        #"{"available":true,"counts":\#(counts),"entries":[\#(page.joined(separator: ","))]\#(next)}"#
                            .utf8
                    )
                )
            case "/v1/libraries/films/digests":
                sent.withLock { $0.append(url.path + "?" + query) }
                let page = query.contains("next=") ? Array(digests[3...]) : Array(digests[..<3])
                let next = query.contains("next=") ? "" : #","next":"three""#
                return (200, Data(#"{"containers":[\#(page.joined(separator: ","))]\#(next)}"#.utf8))
            default: return try outOfDate(request)
            }
        }
        let home = try row("home", in: await console.refresh())

        let pending = try await console.pending(of: home)
        #expect(pending.map(\.library) == ["films"])
        let films = try #require(pending.first)
        #expect(films.outOfDate.pending == 12, "the rules section says twelve are still to be checked")
        #expect(films.digests.count == 5, "every page of the digests")
        #expect(films.attention.counts.disk == 4)
        #expect(films.attention.next == "two", "the attention a page at a time")
        #expect(
            !sent.withLock { $0 }.contains { $0.contains("/containers") || $0.contains("/smd") },
            "no container is read to compare it"
        )

        let compared = try await AdminConsole.compare(films, with: database)
        #expect(compared.differing.map(\.id) == [corrected.id.value], "the corrected year, and not the TMDb outline")
        #expect(compared.lacking.map(\.head) == [lacking[0].id.value], "the series, with what is beneath it")
        #expect(compared.lacking.first?.items.count == 3)
        #expect(compared.count == 2)

        #expect(AdminConsole.rulesGroups(of: films).map(\.head) == ["00000000000000f1"])

        let rest = try await console.attention(of: "films", after: "two", of: home)
        let groups = AdminConsole.diskGroups(of: films.attention.entries + rest.entries)
        #expect(groups.map(\.head) == ["missing/\(season)", "layoutName/00000000000000f2"])
        #expect(groups.first?.items.count == 3, "the season with the episodes missing beneath it, across pages")
    }

    // MARK: - Nodes

    @Test func aSilosNodesAreListedAndDecidedFromTheConsole() async throws {
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        struct Held: Sendable {
            var states = ["producer": "pending", "worker": "approved"]
            var decisions: [String] = []
        }
        let held = Mutex(Held())
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)],
            answering: { request in
                guard let url = request.url else { return nil }
                func node(_ id: String, _ state: String) -> String {
                    let (name, requested, grantedIfApproved) =
                        id == "producer"
                        ? ("Ripper", #"["ingest"]"#, #"["ingest"]"#) : ("Box", #"["encode"]"#, #"["encode"]"#)
                    let granted = state == "pending" ? "[]" : grantedIfApproved
                    return
                        #"{"id":"\#(id)","name":"\#(name)","platform":"macOS","state":"\#(state)","capabilities":[],"requested":\#(requested),"granted":\#(granted),"registeredAt":"2026-12-01T10:00:00Z"}"#
                }
                switch (request.httpMethod ?? "GET", url.path) {
                case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
                case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
                case ("GET", "/v1/nodes"):
                    guard request.value(forHTTPHeaderField: "Authorization") == "Bearer held" else {
                        return (401, Data())
                    }
                    let states = held.withLock { $0.states }
                    // The silo lists oldest first: the worker registered before the producer.
                    return (
                        200,
                        Data("[\(node("worker", states["worker"]!)),\(node("producer", states["producer"]!))]".utf8)
                    )
                case ("POST", let path) where path.hasPrefix("/v1/nodes/"):
                    guard request.value(forHTTPHeaderField: "Authorization") == "Bearer held" else {
                        return (401, Data())
                    }
                    let parts = path.split(separator: "/").map(String.init)
                    let (id, act) = (parts[2], parts[3])
                    let state = held.withLock {
                        $0.decisions.append("\(act) \(id)")
                        $0.states[id] = act == "approve" ? "approved" : "revoked"
                        return $0.states[id]!
                    }
                    return (200, Data(node(id, state).utf8))
                default: return nil
                }
            }
        )
        let home = try row("home", in: await console.refresh())

        let listed = try await console.nodes(of: home)
        #expect(listed.map(\.id) == ["producer", "worker"], "the waiting node first")
        #expect(listed[0].isWaiting)
        #expect(listed[0].asksBeyondGrant == [.ingest])
        #expect(!listed[1].isWaiting)
        #expect(listed.filter(\.isWaiting).count == 1, "the count the section's title shows")

        try await console.approve(node: "producer", on: home)
        let approved = try await console.nodes(of: home)
        #expect(approved.first { $0.id == "producer" }?.granted == [.ingest])
        #expect(approved.allSatisfy { !$0.isWaiting }, "nothing waits once it is granted")

        held.withLock { $0.states["producer"] = "pending" }
        try await console.revoke(node: "producer", on: home)
        let turnedDown = try #require(try await console.nodes(of: home).first { $0.id == "producer" })
        #expect(turnedDown.state == .revoked)
        #expect(!turnedDown.isWaiting, "a request turned down waits on nobody")
        #expect(held.withLock { $0.decisions } == ["approve producer", "revoke producer"])
    }

    // MARK: - Changing rulesets

    /// What the changing silo was sent: method, path with its query, and body.
    private struct Asked: Sendable {
        var method: String
        var path: String
        var body: String
    }

    /// A silo with access holding `household` on its standard at version `head`, with a trial branch
    /// from version 1 up to date with it, whose stores and promotions answer as the silo's would.
    private static func changingSilo(
        head: Int,
        asked: @escaping @Sendable (Asked) -> Void
    ) -> @Sendable (URLRequest) throws -> (Int, Data)? {
        { request in
            guard let url = request.url else { return nil }
            let method = request.httpMethod ?? "GET"
            let body = String(decoding: Self.body(of: request) ?? Data(), as: UTF8.self)
            asked(Asked(method: method, path: url.path + (url.query.map { "?\($0)" } ?? ""), body: body))
            func document(_ version: Int, branch: String = "standard") -> Data {
                Data(
                    #"{"name":"household","version":\#(version),"branch":"\#(branch)","document":"<v\#(version)/>"}"#
                        .utf8
                )
            }
            switch (method, url.path) {
            case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
            case ("POST", "/v1/rulesets/household/check"):
                if body.contains("subtitle.forcd") {
                    return (400, Data(#"{"detail":"subtitle.forcd is not a fact a rule can test"}"#.utf8))
                }
                return (200, Data(#"{"name":"household","rules":[],"outputs":[{"container":"mkv"}]}"#.utf8))
            case ("POST", "/v1/rulesets/household/impact"): return (200, Data("[]".utf8))
            case ("PUT", "/v1/rulesets/household"):
                struct Store: Decodable {
                    var basedOn: Int?
                    var branch: String?
                }
                let store = try JSONDecoder().decode(Store.self, from: Data(body.utf8))
                if store.branch == nil || store.branch == "standard", let based = store.basedOn, based != head {
                    return (
                        409,
                        Data(
                            #"{"detail":"household's standard is at household@\#(head), not household@\#(based)"}"#.utf8
                        )
                    )
                }
                return (201, document(head + 1, branch: store.branch ?? "standard"))
            case ("POST", "/v1/rulesets/household/branches"):
                return (
                    201,
                    Data(
                        #"{"name":"speech","base":\#(head),"head":\#(head),"upToDateWith":\#(head),"closed":false}"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets/household/branches"):
                return (
                    200,
                    Data(
                        #"[{"name":"standard","head":\#(head),"closed":false},{"name":"trial","base":1,"head":2,"upToDateWith":1,"closed":false}]"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets"):
                let versions =
                    ([
                        #"{"version":1,"branch":"standard","presentations":0}"#,
                        #"{"version":2,"branch":"trial","parent":1,"presentations":0}"#,
                    ]
                    + (3...max(3, head)).map { #"{"version":\#($0),"branch":"standard","presentations":0}"# }).joined(
                        separator: ","
                    )
                return (
                    200,
                    Data(
                        #"[{"name":"household","version":\#(head),"standard":\#(head),"versions":[\#(versions)]}]"#.utf8
                    )
                )
            case (_, "/v1/rulesets/household"):
                let version = url.query.flatMap { Int($0.replacingOccurrences(of: "version=", with: "")) } ?? head
                return (200, document(version, branch: version == 2 ? "trial" : "standard"))
            case ("POST", "/v1/rulesets/household/branches/trial/promote"):
                return (
                    409,
                    Data(
                        #"{"detail":"household's branch trial has not taken in household@3, household@\#(head) from the standard"}"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets/household/branches/trial/impact"): return (200, Data("[]".utf8))
            case ("PUT", "/v1/libraries/films/ruleset"):
                return body.contains("nothing")
                    ? (404, Data())
                    : (
                        200,
                        Data(
                            #"{"id":"films","ruleset":"household","containers":2,"presentations":5,"available":true}"#
                                .utf8
                        )
                    )
            case ("GET", "/v1/libraries"):
                return (200, Data(#"[{"id":"films","containers":2,"presentations":5,"available":false}]"#.utf8))
            case ("GET", "/v1/libraries/films/scan"):
                return (
                    200,
                    Data(
                        #"{"walkedAt":"2026-10-19T09:30:00Z","available":false,"report":{"read":0,"unchanged":0,"removed":0,"findings":[{"severity":"error","text":"not applied: its folder does not exist"}]}}"#
                            .utf8
                    )
                )
            case ("POST", "/v1/libraries/check"):
                return (
                    200,
                    Data(
                        #"{"path":"/srv/media/Shows/New","components":[{"path":"/srv","state":"folder"},{"path":"/srv/media","state":"folder"},{"path":"/srv/media/Shows","state":"missing"},{"path":"/srv/media/Shows/New","state":"missing"}],"root":"/srv/media","creates":["/srv/media/Shows","/srv/media/Shows/New"]\#(body.contains("create") ? "" : #","refusal":{"status":422,"detail":"/srv/media/Shows/New is not a folder that exists"}"#)}"#
                            .utf8
                    )
                )
            case ("POST", "/v1/libraries"):
                if body.contains("etc") {
                    return (403, Data(#"{"detail":"/etc lies within none of the library roots: /srv/media"}"#.utf8))
                }
                return (201, Data(#"{"id":"shows","containers":4,"presentations":40,"available":true}"#.utf8))
            case ("DELETE", "/v1/libraries/films"):
                return (409, Data(#"{"detail":"job j1 is encoding and files into films"}"#.utf8))
            case ("DELETE", "/v1/libraries/shows"): return (204, Data())
            default: return nil
            }
        }
    }

    private static func homeWithAccess(head: Int) async throws -> (AdminConsole, AdminConsole.Silo) {
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)],
            answering: Self.changingSilo(head: head) { _ in }
        )
        let home = try #require(await console.refresh().first { $0.id == "home" })
        return (console, home)
    }

    @Test func aMistypedFactIsRefusedBeforeTheStore() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        Self.answer(with: Self.changingSilo(head: 3) { request in asked.withLock { $0.append(request) } })
        var draft = Draft.change(try await console.open(ruleset: "household", of: home).document)
        guard case .reading = try await console.check(draft, of: home) else {
            Issue.record("a draft that reads is read")
            return
        }
        draft.text =
            #"<ruleset format="1" name="household"><subtitle><when fact="subtitle.forcd" is="true"/><copy/></subtitle></ruleset>"#
        #expect(
            try await console.check(draft, of: home) == .refused("subtitle.forcd is not a fact a rule can test"),
            "the silo's words"
        )
        #expect(!asked.withLock { $0 }.contains { $0.method == "PUT" }, "and nothing is stored")
    }

    @Test func aStoreNamesItsBaseAndAVersionThatLandedFirstKeepsTheDraft() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        var draft = Draft.change(try await console.open(ruleset: "household", of: home).document)
        draft.text = "<changed/>"

        // Version 4 lands from another Mac before this one stores.
        Self.answer(with: Self.changingSilo(head: 4) { request in asked.withLock { $0.append(request) } })
        #expect(try await console.impact(of: draft, of: home).isEmpty)
        struct ImpactBody: Decodable, Equatable {
            var basedOn: Int
            var document: String
        }
        let impactBody = try JSONDecoder().decode(
            ImpactBody.self,
            from: Data((asked.withLock { $0 }.last?.body ?? "").utf8)
        )
        #expect(
            impactBody == ImpactBody(basedOn: 3, document: "<changed/>"),
            "the impact of the draft against its base"
        )
        guard case .landedFirst(let landed) = try await console.store(draft, to: .baseBranch, of: home) else {
            Issue.record("a store based on 3 when the head is 4 lands nothing")
            return
        }
        #expect(landed.version == 4 && landed.document == "<v4/>", "version 4 is shown, to be read against 3")
        let put = try #require(asked.withLock { $0 }.first { $0.method == "PUT" })
        #expect(put.body.contains(#""basedOn":3"#), "the store named its base")

        let rebased = draft.rebased(on: landed)
        guard case .stored(let stored) = try await console.store(rebased, to: .baseBranch, of: home) else {
            Issue.record("re-based on 4, it is stored")
            return
        }
        #expect(stored.version == 5)
        #expect(LineDifference.changes(from: "<v3/>", to: landed.document).map(\.text) == ["<v3/>", "<v4/>"])
    }

    @Test func aDraftIsStoredOnANewBranchStartedFromItsBase() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        Self.answer(with: Self.changingSilo(head: 3) { request in asked.withLock { $0.append(request) } })
        var draft = Draft.change(try await console.open(ruleset: "household", of: home).document)
        draft.text = "<trial/>"
        guard case .stored = try await console.store(draft, to: .newBranch("speech"), of: home) else {
            Issue.record("stored")
            return
        }
        let sent = asked.withLock { $0 }.filter { $0.method != "GET" }
        #expect(
            sent.map { "\($0.method) \($0.path)" } == [
                "POST /v1/rulesets/household/branches", "PUT /v1/rulesets/household",
            ]
        )
        #expect(sent[0].body == #"{"from":3,"name":"speech"}"# || sent[0].body == #"{"name":"speech","from":3}"#)
        #expect(
            sent[1].body.contains(#""branch":"speech""#) && sent[1].body.contains(#""basedOn":3"#),
            "at the new branch's head, its base"
        )

        let fresh = Draft.starter(named: "household")
        _ = try await console.store(fresh, to: .baseBranch, of: home)
        #expect(
            asked.withLock { $0 }.last { $0.method == "PUT" }?.body.contains(#""basedOn":0"#) == true,
            "a new ruleset is based on zero"
        )
    }

    @Test func aRefusedPromotionNamesWhatTheBranchHasNotTakenIn() async throws {
        let (console, home) = try await Self.homeWithAccess(head: 9)
        #expect(try await console.impact(ofBranch: "trial", of: "household", on: home).isEmpty)
        do {
            _ = try await console.promote("trial", of: "household", on: home)
            Issue.record("the standard has moved on since the branch's base")
        } catch let refused as AdminConsole.PromotionRefused {
            #expect(
                refused.notTakenIn.map(\.version) == [3, 4, 5, 6, 7, 8, 9],
                "every standard version since the branch is up to date with 1"
            )
            #expect(refused.base?.version == 1, "read against the branch's base")
            #expect(refused.reason.contains("household@9"))
        }
        // A draft on the branch taking the standard's head in.
        var takingIn = Draft.change(try await console.open(ruleset: "household", version: 2, of: home).document)
        takingIn.upToDateWith = 9
        let asked = Mutex<[Asked]>([])
        Self.answer(with: Self.changingSilo(head: 9) { request in asked.withLock { $0.append(request) } })
        _ = try await console.store(takingIn, to: .baseBranch, of: home)
        let put = try #require(asked.withLock { $0 }.last)
        #expect(
            put.body.contains(#""branch":"trial""#) && put.body.contains(#""upToDateWith":9"#)
                && put.body.contains(#""basedOn":2"#)
        )
    }

    /// The console reads each library's availability and last walk, adds a library at a path within a
    /// root, and shows a removal's refusal naming the job; it has no way to start a walk.
    @Test func librariesAreAddedAndRemovedFromTheConsole() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        Self.answer(with: Self.changingSilo(head: 3) { request in asked.withLock { $0.append(request) } })
        #expect(try await console.libraries(of: home).map(\.available) == [false])
        let walks = try await console.lastWalks(of: home)
        #expect(walks["films"]?.available == false)
        #expect(walks["films"]?.walkedAt == ISO8601DateFormatter().date(from: "2026-10-19T09:30:00Z"))
        #expect(walks["films"]?.report.findings.map(\.text) == ["not applied: its folder does not exist"])

        #expect(AdminConsole.path("Shows/", within: "/srv/media") == "/srv/media/Shows")
        #expect(AdminConsole.path("", within: "/srv/media") == "/srv/media")
        let added = try await console.addLibrary(
            id: "shows",
            path: AdminConsole.path("Shows", within: "/srv/media"),
            on: home
        )
        #expect(added.id == "shows" && added.available)
        let sent = try JSONDecoder().decode(
            [String: String].self,
            from: Data(try #require(asked.withLock { $0 }.last).body.utf8)
        )
        #expect(sent == ["id": "shows", "path": "/srv/media/Shows"])
        do {
            _ = try await console.addLibrary(id: "escape", path: "/etc", on: home)
            Issue.record("a path outside the roots is refused")
        } catch let refused as AdminConsole.SettingsRefused {
            #expect(refused.reason == "/etc lies within none of the library roots: /srv/media")
        }

        try await console.removeLibrary("shows", on: home)
        do {
            try await console.removeLibrary("films", on: home)
            Issue.record("a library a live job files into is kept")
        } catch let refused as AdminConsole.SettingsRefused {
            #expect(refused.reason == "job j1 is encoding and files into films", "naming the job")
        }
        #expect(
            !asked.withLock { $0 }.contains { $0.method == "POST" && $0.path.hasSuffix("/scan") },
            "nothing asks for a walk"
        )
    }

    /// A silo whose `films` library holds one film, Alien, whose sidecar is `sidecar` until a store
    /// writes another; the last walk reports a warning on its sidecar and an error on another's. A
    /// store or dry run whose document removes the theatrical alternative is refused with its findings.
    /// The sidecar the stub silo holds, shared between the stub and the test.
    private final class HeldSidecar: Sendable {
        let bytes: Mutex<Data>
        init(_ bytes: Data) { self.bytes = Mutex(bytes) }
    }

    private static func containerSilo(
        sidecar: HeldSidecar,
        asked: @escaping @Sendable (Asked) -> Void
    ) -> @Sendable (URLRequest) throws -> (Int, Data)? {
        { request in
            guard let url = request.url else { return nil }
            let method = request.httpMethod ?? "GET"
            let body = Self.body(of: request) ?? Data()
            asked(Asked(method: method, path: url.path, body: String(decoding: body, as: UTF8.self)))
            let held = sidecar.bytes.withLock { $0 }
            let digest = String(held.count)
            let film = "0000000000000014"
            func result(applied: Bool, _ findings: String) -> Data {
                Data(
                    #"{"applied":\#(applied),"sidecar":"<container/>","digest":"\#(digest)-next","findings":[\#(findings)]}"#
                        .utf8
                )
            }
            switch (method, url.path) {
            case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
            case ("GET", "/v1/libraries/films/containers"):
                return (
                    200,
                    Data(
                        #"[{"id":"\#(film)","library":"films","type":"movie","title":"Alien","displayTitle":"Alien (1997)","listed":true}]"#
                            .utf8
                    )
                )
            case ("GET", "/v1/libraries/films/containers/\(film)"):
                let container =
                    #"{"id":"\#(film)","library":"films","type":"movie","title":"Alien","displayTitle":"Alien (1997)","year":1997,"listed":true,"alternatives":[],"features":[],"sequences":[{"id":"main","exploded":"never","items":[{"id":"feature","type":"movie","title":"Alien","optional":false,"externalRefs":[],"presentations":[{"id":"p1","alternative":"theatrical","displayName":"Theatrical","file":"Alien - Theatrical.mkv"}]}]}],"extras":[],"children":[],"externalRefs":[]}"#
                return (
                    200,
                    Data(
                        #"{"library":"films","path":"Alien (1997)/container.smd","digest":"\#(digest)","artwork":["poster"],"container":\#(container)}"#
                            .utf8
                    )
                )
            case ("GET", "/v1/libraries/films/containers/\(film)/smd"): return (200, held)
            case ("GET", "/v1/libraries/films/scan"):
                return (
                    200,
                    Data(
                        #"{"walkedAt":"2026-10-19T09:30:00Z","available":true,"report":{"read":1,"unchanged":0,"removed":0,"findings":[{"severity":"warning","path":"Alien (1997)/container.smd","text":"folder \"Alien (1997)\" is not the name the layout would give it, \"Alien (1979)\""},{"severity":"error","path":"Brief/container.smd","text":"unreadable"}]}}"#
                            .utf8
                    )
                )
            case ("PUT", "/v1/libraries/films/containers/\(film)"):
                struct Edit: Decodable {
                    var document: String
                    var basedOn: String
                    var dryRun: Bool?
                }
                let edit = try JSONDecoder().decode(Edit.self, from: body)
                guard edit.basedOn == digest else {
                    return (409, Data(#"{"detail":"the sidecar is now \#(digest), not \#(edit.basedOn)"}"#.utf8))
                }
                if !edit.document.contains("theatrical") {
                    return (
                        422,
                        result(
                            applied: false,
                            #"{"severity":"error","path":"Alien (1997)/container.smd","text":"item feature: presentation names alternative theatrical, which is not there"}"#
                        )
                    )
                }
                guard edit.dryRun != true else {
                    // A silo that moves folders says which; the rest of these answers come from one
                    // that says nothing of them.
                    let moved = #"{"from":"Alien (1997)","to":"Alien (1979)"}"#
                    var answer = String(decoding: result(applied: false, ""), as: UTF8.self)
                    answer.removeLast()
                    return (200, Data((answer + #","moves":[\#(moved)]}"#).utf8))
                }
                sidecar.bytes.withLock { $0 = Data(edit.document.utf8) + Data(" ".utf8) }
                return (200, result(applied: true, ""))
            case ("PUT", "/v1/libraries/films/containers/\(film)/artwork/poster"):
                return body.starts(with: [0xFF, 0xD8, 0xFF])
                    ? (200, Data(#"{"kind":"poster","format":"jpg"}"#.utf8)) : (415, Data())
            case ("DELETE", "/v1/libraries/films/containers/\(film)/artwork/poster"): return (204, Data())
            case ("DELETE", "/v1/libraries/films/containers/\(film)/artwork/logo"): return (404, Data())
            default: return (404, Data())
            }
        }
    }

    /// A container the library's walk no longer reaches reads with why and since when, in the library's
    /// list and by itself, and is forgotten through the operator's route; one the walk reached is
    /// refused in words. `Attention.md`.
    @Test func aMissingContainerReadsAsMissingAndIsForgotten() async throws {
        let film = "0000000000000014"
        let forgotten = Mutex(false)
        let missing = #""missing":{"reason":"gone","since":"2026-12-22T10:00:00Z","path":"Alien (1997)/container.smd"}"#
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)]
        ) { request in
            guard let url = request.url else { return nil }
            switch (request.httpMethod ?? "GET", url.path) {
            case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
            case ("GET", "/v1/libraries/films/containers"):
                return (
                    200,
                    Data(
                        #"[{"id":"\#(film)","library":"films","type":"movie","title":"Alien","displayTitle":"Alien (1979)","listed":true,\#(missing)}]"#
                            .utf8
                    )
                )
            case ("GET", "/v1/libraries/films/containers/\(film)"):
                let container =
                    #"{"id":"\#(film)","library":"films","type":"movie","title":"Alien","displayTitle":"Alien (1979)","listed":true,"alternatives":[],"features":[],"sequences":[],"extras":[],"children":[],"externalRefs":[],\#(missing)}"#
                return (
                    200,
                    Data(
                        #"{"library":"films","path":"Alien (1997)/container.smd","digest":"1","artwork":[],"container":\#(container),\#(missing)}"#
                            .utf8
                    )
                )
            case ("GET", "/v1/libraries/films/containers/\(film)/smd"): return (200, Data("<container/>".utf8))
            case ("DELETE", "/v1/libraries/films/missing/\(film)"):
                forgotten.withLock { $0 = true }
                return (204, Data())
            case ("DELETE", "/v1/libraries/films/missing/0000000000000015"):
                return (409, Data(#"{"detail":"it is not missing"}"#.utf8))
            default: return (404, Data())
            }
        }
        let home = try #require(await console.refresh().first { $0.id == "home" })
        let expected = SiloClient.Missing(
            reason: "gone",
            since: try #require(ISO8601DateFormatter().date(from: "2026-12-22T10:00:00Z")),
            path: "Alien (1997)/container.smd"
        )

        #expect(try await console.containers(in: "films", of: home).map(\.missing) == [expected])
        let opened = try await console.open(container: film, in: "films", of: home)
        #expect(opened.container.missing == expected)
        #expect(opened.container.container.missing == expected)
        var summary = try #require(try await console.containers(in: "films", of: home).first)
        summary.missing = nil
        summary.take(opened.container.container)
        #expect(summary.missing == expected, "a later reading of the container says it is missing")

        try await console.forgetMissing(film, in: "films", on: home)
        #expect(forgotten.withLock { $0 })
        await #expect(throws: AdminConsole.SettingsRefused.self, "one the walk reached is not missing") {
            try await console.forgetMissing("0000000000000015", in: "films", on: home)
        }
        await #expect(throws: AdminConsole.SettingsRefused.self, "one the library does not hold") {
            try await console.forgetMissing("0000000000000016", in: "films", on: home)
        }
    }

    /// The console reads a library's containers and one container as its sidecar says it, with the
    /// last walk's findings on that sidecar alone; a draft of an edit is kept on this Mac, checked by a
    /// dry run, refused with the silo's findings, stored onto its base, and kept when another edit
    /// landed first; artwork is put and removed, and a refusal said in words.
    @Test func aLibrarysContainersAreBrowsedAndEditedFromTheConsole() async throws {
        var alien = Container(
            id: ContainerID("0000000000000014")!,
            type: .movie,
            title: Title("Alien")!,
            year: 1997,
            yearInTitle: true
        )
        alien.alternatives = [Alternative(id: "theatrical", sequence: "main", title: "Theatrical")]
        alien.sequences = [
            Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie, title: "Alien"))])
        ]
        let sidecar = HeldSidecar(
            try SidecarFile.data(
                for: Sidecar(
                    container: alien,
                    presentations: [
                        "feature": [Presentation(alternative: "theatrical", file: "Alien - Theatrical.mkv")]
                    ]
                )
            )
        )
        let asked = Mutex<[Asked]>([])
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)],
            answering: Self.containerSilo(sidecar: sidecar) { request in asked.withLock { $0.append(request) } }
        )
        let home = try #require(await console.refresh().first { $0.id == "home" })

        #expect(try await console.containers(in: "films", of: home).map(\.displayTitle) == ["Alien (1997)"])
        let opened = try await console.open(container: alien.id.value, in: "films", of: home)
        #expect(opened.container.artwork == ["poster"])
        #expect(
            opened.container.container.sequences.first?.items.first?.presentations.map(\.file) == [
                "Alien - Theatrical.mkv"
            ]
        )
        #expect(
            opened.findings.map(\.text) == [
                "folder \"Alien (1997)\" is not the name the layout would give it, \"Alien (1979)\""
            ],
            "the findings on its sidecar, and no other's"
        )

        var draft = try ContainerDraft.change(opened.container, sidecar: opened.sidecar)
        #expect(draft.value == alien, "the draft is the sidecar's container, without the library's facts")
        #expect(!draft.isChanged)
        var corrected = alien
        corrected.year = 1979
        draft.set(corrected)
        #expect(draft.difference.contains { $0.kind == .added && $0.text.contains("1979") })
        try console.containerDrafts.save(draft, for: home.id)
        #expect(
            console.containerDrafts.draft(of: alien.id.value, in: "films", of: home.id)?.value?.year == 1979,
            "kept on this Mac"
        )

        guard case .wouldWrite(let dry) = try await console.check(draft, of: home) else {
            Issue.record("a draft that applies is checked")
            return
        }
        #expect(!dry.applied)
        #expect(
            dry.moves == [SiloClient.FolderMove(from: "Alien (1997)", to: "Alien (1979)")],
            "the folder it would move"
        )
        #expect(sidecar.bytes.withLock { $0 } == opened.sidecar, "a check writes nothing")

        var refused = draft
        var noTheatrical = corrected
        noTheatrical.alternatives = []
        refused.set(noTheatrical)
        guard case .refused(let refusal) = try await console.check(refused, of: home) else {
            Issue.record("the silo's findings refuse it")
            return
        }
        #expect(
            refusal.findings.map(\.text) == [
                "item feature: presentation names alternative theatrical, which is not there"
            ]
        )
        guard case .refused = try await console.store(refused, of: home) else {
            Issue.record("a store is refused alike")
            return
        }

        guard case .stored(let stored) = try await console.store(draft, of: home) else {
            Issue.record("a store onto its base is written")
            return
        }
        #expect(stored.applied)
        let put = try #require(asked.withLock { $0 }.last { $0.method == "PUT" })
        #expect(put.body.contains(#""basedOn":"\#(draft.base)""#), "naming its base")

        // The sidecar has moved on from the draft's base: the dry run says so, and a store hands back
        // what landed, for the draft to be re-based on it.
        #expect(
            try await console.check(draft, of: home)
                == .behind("the sidecar is now \(sidecar.bytes.withLock { $0 }.count), not \(draft.base)")
        )
        guard case .landedFirst(let landed) = try await console.store(draft, of: home) else {
            Issue.record("an edit that landed first is handed back")
            return
        }
        #expect(landed.container.digest != draft.base)
        let rebased = try draft.rebased(on: landed.container, sidecar: landed.sidecar)
        #expect(rebased.base == landed.container.digest && rebased.text == draft.text)
        #expect(!rebased.isBehind(landed.container.digest))

        try await console.putArtwork(
            Data([0xFF, 0xD8, 0xFF, 0xE0]),
            as: "poster",
            of: alien.id.value,
            in: "films",
            on: home
        )
        do {
            try await console.putArtwork(Data("text".utf8), as: "poster", of: alien.id.value, in: "films", on: home)
            Issue.record("a file that is not an image is refused")
        } catch let refused as AdminConsole.SettingsRefused {
            #expect(refused.reason == "the silo takes artwork as a JPEG or a PNG, and this is neither")
        }
        try await console.removeArtwork("poster", of: alien.id.value, in: "films", on: home)
        await #expect(throws: AdminConsole.SettingsRefused(reason: "the library no longer holds the container")) {
            try await console.removeArtwork("logo", of: alien.id.value, in: "films", on: home)
        }
        #expect(
            console.artworkURL("poster", of: alien.id.value, in: "films", of: home).path
                == "/v1/libraries/films/containers/0000000000000014/artwork/poster"
        )

        await console.forget(home)
        #expect(console.containerDrafts.drafts(of: home.id).isEmpty, "forgetting a silo ends its container drafts")
    }

    /// The console asks what an addition would find before it is made — each folder along the path
    /// and the refusal it would meet — and asks for the missing folders to be made only when told to.
    @Test func aLibrarysPathIsCheckedAndItsFoldersMadeFromTheConsole() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        Self.answer(with: Self.changingSilo(head: 3) { request in asked.withLock { $0.append(request) } })
        let check = try await console.checkLibrary(id: "shows", path: "/srv/media/Shows/New", create: false, on: home)
        #expect(check.components.map(\.state) == [.folder, .folder, .missing, .missing])
        #expect(check.root == "/srv/media")
        #expect(check.creates == ["/srv/media/Shows", "/srv/media/Shows/New"])
        #expect(
            check.present == "/srv/media" && check.absent == "/Shows/New",
            "the path split where it stops being there, for the sheet to colour"
        )
        let blocked = try SiloClient.decoder.decode(
            SiloClient.LibraryCheck.self,
            from: Data(
                #"{"path":"/srv/media/notes.txt/Films","components":[{"path":"/srv","state":"folder"},{"path":"/srv/media","state":"folder"},{"path":"/srv/media/notes.txt","state":"notAFolder"}],"creates":[],"refusal":{"status":422,"detail":"/srv/media/notes.txt is not a folder"}}"#
                    .utf8
            )
        )
        #expect(
            blocked.present == "/srv/media" && blocked.absent == "/notes.txt/Films",
            "a file in the way is apart with what lies past it"
        )
        #expect(blocked.refusesPath(create: true), "a file in the way refuses the path whatever is asked")
        #expect(check.refusal?.status == 422)
        #expect(check.refusal?.detail == "/srv/media/Shows/New is not a folder that exists")
        #expect(check.refusesPath(create: false), "missing folders not asked for refuse the path")
        let named = try SiloClient.decoder.decode(
            SiloClient.LibraryCheck.self,
            from: Data(
                #"{"path":"/srv/media/Shows","components":[{"path":"/srv","state":"folder"},{"path":"/srv/media","state":"folder"},{"path":"/srv/media/Shows","state":"missing"}],"root":"/srv/media","creates":["/srv/media/Shows"],"refusal":{"status":409,"detail":"there is already a library shows"}}"#
                    .utf8
            )
        )
        #expect(!named.refusesPath(create: true), "a name already taken leaves the path good")
        let mounted = try SiloClient.decoder.decode(
            SiloClient.LibraryCheck.self,
            from: Data(
                #"{"path":"/Volumes/Media","components":[{"path":"/Volumes","state":"folder"},{"path":"/Volumes/Media","state":"missing"}],"creates":["/Volumes/Media"],"refusal":{"status":403,"detail":"it would be created where drives are mounted"}}"#
                    .utf8
            )
        )
        #expect(mounted.refusesPath(create: true), "a drive's mount point refuses the path even when asked to make it")
        #expect(mounted.refusesPath(create: false), "and when not")
        let checked = try JSONDecoder().decode(
            [String: String].self,
            from: Data(try #require(asked.withLock { $0 }.last).body.utf8)
        )
        #expect(checked == ["id": "shows", "path": "/srv/media/Shows/New"], "create is sent only when asked for")
        #expect(
            try await console.checkLibrary(id: "shows", path: "/srv/media/Shows/New", create: true, on: home).refusal
                == nil
        )

        _ = try await console.addLibrary(id: "shows", path: "/srv/media/Shows/New", create: true, on: home)
        let sent =
            try JSONSerialization.jsonObject(with: Data(try #require(asked.withLock { $0 }.last).body.utf8))
            as? [String: Any]
        #expect(sent?["create"] as? Bool == true)
        #expect(
            asked.withLock { $0 }.filter { $0.method == "POST" && $0.path == "/v1/libraries" }.count == 1,
            "a check adds nothing"
        )
    }

    @Test func aLibrarysStandardIsNamedFromTheConsole() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        Self.answer(with: Self.changingSilo(head: 3) { request in asked.withLock { $0.append(request) } })
        #expect(try await console.libraries(of: home).map(\.ruleset) == [nil])
        let library = try await console.setStandard("household", of: "films", on: home)
        #expect(library.ruleset == "household", "the standard the silo answered with")
        #expect(asked.withLock { $0 }.last?.body == #"{"ruleset":"household"}"#)
        await #expect(throws: AdminConsole.SettingsRefused.self) {
            try await console.setStandard("nothing", of: "films", on: home)
        }
    }

    /// A library whose folders were renamed by hand is laid out from the console: the dry run's moves
    /// are listed before anything moves, the layout applies them, and the library's walk then warns of
    /// none of them; a library the silo cannot reach is refused in words.
    @Test func aLibraryIsLaidOutFromTheConsole() async throws {
        let asked = Mutex<[Asked]>([])
        let laid = Mutex(false)
        let (console, home) = try await Self.homeWithAccess(head: 3)
        let base = Self.changingSilo(head: 3) { _ in }
        let move = #"{"from":"Doctor Who (1963)/Season 13","to":"Doctor Who (1963)/01 - Season 13"}"#
        let warning =
            #"{"severity":"warning","path":"Doctor Who (1963)/Season 13/container.smd","text":"folder \"Season 13\" is not the name the layout would give it, \"01 - Season 13\""}"#
        Self.answer { request in
            guard let url = request.url else { return nil }
            let method = request.httpMethod ?? "GET"
            let body = String(decoding: Self.body(of: request) ?? Data(), as: UTF8.self)
            switch (method, url.path) {
            case ("POST", "/v1/libraries/films/layout"):
                asked.withLock { $0.append(Asked(method: method, path: url.path, body: body)) }
                let dryRun = body.contains(#""dryRun":true"#)
                if !dryRun { laid.withLock { $0 = true } }
                return (200, Data(#"{"applied":\#(!dryRun),"moves":[\#(move)],"findings":[]}"#.utf8))
            case ("POST", "/v1/libraries/shows/layout"): return (503, Data())
            case ("GET", "/v1/libraries/films/scan"):
                let findings = laid.withLock { $0 } ? "" : warning
                return (
                    200,
                    Data(
                        #"{"walkedAt":"2026-10-21T09:30:00Z","available":true,"report":{"read":2,"unchanged":0,"removed":0,"findings":[\#(findings)]}}"#
                            .utf8
                    )
                )
            default: return try base(request)
            }
        }
        #expect(try await console.lastWalks(of: home)["films"]?.report.findings.count == 1)

        let planned = try await console.layOut("films", on: home, dryRun: true)
        #expect(!planned.applied)
        #expect(
            planned.moves == [
                SiloClient.FolderMove(from: "Doctor Who (1963)/Season 13", to: "Doctor Who (1963)/01 - Season 13")
            ]
        )
        #expect(!laid.withLock { $0 }, "nothing moves before the operator confirms")

        let applied = try await console.layOut("films", on: home, dryRun: false)
        #expect(applied.applied)
        #expect(applied.moves == planned.moves)
        #expect(asked.withLock { $0 }.map(\.body) == [#"{"dryRun":true}"#, "{}"])
        #expect(try await console.lastWalks(of: home)["films"]?.report.findings.isEmpty == true)

        await #expect(throws: AdminConsole.SettingsRefused.self) {
            try await console.layOut("shows", on: home, dryRun: true)
        }
    }

    // MARK: - Trials

    /// A recipe for binding `b1`'s commentary, its second audio stream, at the bitrate given.
    private static func commentaryRecipe(
        _ id: String,
        binding: String = "b1",
        version: Int,
        bitrate: String
    ) -> StoredRecipe {
        let facts = SourceFacts(audio: [
            AudioFacts(index: 1, absoluteIndex: 1, codec: "flac", lossless: true, channels: 2),
            AudioFacts(index: 2, absoluteIndex: 2, codec: "flac", lossless: true, channels: 2),
        ])
        let main = StreamDecision(
            kind: .audio,
            sourceIndex: 1,
            sourceAbsoluteIndex: 1,
            rule: "lossless-main",
            action: .copy
        )
        let commentary = StreamDecision(
            kind: .audio,
            sourceIndex: 2,
            sourceAbsoluteIndex: 2,
            rule: "commentary",
            action: .encode(EncodeSettings(codec: "aac", bitrate: bitrate, channels: 2))
        )
        let recipe = Recipe(
            ruleset: RulesetRef(name: "household", version: version),
            decisions: [main, commentary],
            output: OutputPolicy(),
            layout: OutputLayout(keeping: [main, commentary])
        )
        return StoredRecipe(id: id, binding: binding, facts: facts, recipe: recipe)
    }

    /// A silo with access whose branch `speech-96k`, at version 4, would change binding `b1`'s placed
    /// presentation; binding `b2` cannot be resolved through it, and trial jobs are made as asked.
    private static func tryingSilo(
        asked: @escaping @Sendable (Asked) -> Void
    ) -> @Sendable (URLRequest) throws -> (Int, Data)? {
        { request in
            guard let url = request.url else { return nil }
            let method = request.httpMethod ?? "GET"
            let body = String(decoding: Self.body(of: request) ?? Data(), as: UTF8.self)
            asked(Asked(method: method, path: url.path + (url.query.map { "?\($0)" } ?? ""), body: body))
            let placed = Self.commentaryRecipe("placed-1", version: 3, bitrate: "160k")
            let tried = Self.commentaryRecipe("tried-1", version: 4, bitrate: "96k")
            switch (method, url.path) {
            case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
            case ("GET", "/v1/rulesets/household/branches/speech-96k/impact"):
                return (
                    200,
                    Data(
                        #"[{"presentation":"p1","container":"Pyramids of Mars","item":"Part Three","recipe":"placed-1","outcome":"outOfDate","madeBy":{"ruleset":{"name":"household","version":3},"layers":[]},"checkedAgainst":{"ruleset":{"name":"household","version":4},"layers":[]},"changes":[],"sources":[]}]"#
                            .utf8
                    )
                )
            case ("GET", "/v1/recipes/placed-1"): return (200, try SiloClient.encoder.encode(placed))
            case ("GET", "/v1/recipes/tried-1"): return (200, try SiloClient.encoder.encode(tried))
            case ("POST", "/v1/bindings/b1/recipes"): return (201, try SiloClient.encoder.encode([tried]))
            case ("POST", "/v1/bindings/b2/recipes"):
                return (422, Data(#"{"detail":"no rule decides audio 3 (ac3 2ch en main)"}"#.utf8))
            case ("POST", "/v1/jobs"):
                var job = Job(id: "job-1", recipe: "tried-1", requirements: ["aac"], trial: true)
                job.state = .pending
                return (201, try SiloClient.encoder.encode(job))
            case ("GET", "/v1/trials"):
                return (
                    200,
                    Data(
                        #"[{"job":"job-1","recipe":"tried-1","ruleset":"household","version":4,"branch":"speech-96k","binding":"b1","createdAt":"2026-10-14T10:00:00Z"}]"#
                            .utf8
                    )
                )
            default: return nil
            }
        }
    }

    @Test func aBranchsVersionIsTriedOnChosenBindingsAndComparedWithWhatIsPlaced() async throws {
        let asked = Mutex<[Asked]>([])
        let (console, home) = try await Self.homeWithAccess(head: 3)
        Self.answer(with: Self.tryingSilo { request in asked.withLock { $0.append(request) } })

        let candidates = try await console.trialCandidates(of: "household", branch: "speech-96k", on: home)
        #expect(
            candidates.map(\.binding) == ["b1"],
            "the binding whose placed presentation the branch would change, offered first"
        )
        #expect(candidates.first?.item == "Part Three")

        let started = try await console.startTrials(
            of: "household",
            branch: "speech-96k",
            version: 4,
            on: ["b1", "b2"],
            of: home
        )
        #expect(started.first?.jobs.map(\.id) == ["job-1"] && started.first?.jobs.first?.trial == true)
        #expect(
            started.last?.refusal == "no rule decides audio 3 (ac3 2ch en main)",
            "a binding the version cannot resolve is told in the silo's words"
        )
        let requests = asked.withLock { $0 }
        #expect(
            requests.contains {
                $0.path == "/v1/bindings/b1/recipes" && $0.body.contains(#""branch":"speech-96k""#)
                    && $0.body.contains(#""version":4"#)
            },
            "applied at the version, on its branch"
        )
        #expect(requests.contains { $0.path == "/v1/jobs" && $0.body.contains(#""trial":true"#) }, "a trial job")
        #expect(!requests.contains { $0.path.hasSuffix("/place") }, "nothing placed")

        let compared = try #require(try await console.trials(of: "household", branch: "speech-96k", on: home).first)
        #expect(compared.trial.job == "job-1")
        #expect(compared.streams.map(\.stream) == ["audio 1", "audio 2"])
        #expect(
            compared.streams.last?.placed?.summary == "encode aac 160k 2ch"
                && compared.streams.last?.tried?.summary == "encode aac 96k 2ch",
            "the commentary at 96k where it was 160k"
        )
        #expect(compared.streams.first?.placed == compared.streams.first?.tried, "the main mix as it was")
        #expect(compared.trialFile.absoluteString.hasSuffix("/v1/trials/job-1/file"))
        #expect(compared.placedFile?.absoluteString.hasSuffix("/v1/media/p1") == true, "both files to play")
    }

    // MARK: - Forget

    @Test func forgetPurgesTheRegistryAndThePasskey() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "quiet",
                name: "Quiet Silo",
                url: URL(string: "http://quiet.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: true,
                lastKnownAccess: true
            )
        )
        let store = InMemoryPasskeyStore()
        store.store("old-key", for: "quiet")
        let drafts = DraftStore()
        try drafts.save(Draft.starter(named: "one"), for: "quiet")
        try drafts.save(Draft.starter(named: "two"), for: "quiet")
        try drafts.save(Draft.starter(named: "elsewhere"), for: "other")
        let console = Self.console(registry: registry, drafts: drafts, passkeys: store) { _ in nil }

        _ = await console.refresh()
        let quiet = try row("quiet", in: await console.refresh())
        #expect(quiet.classification == .unreachable, "gone quiet — twice — is the moment to forget")

        await console.forget(quiet)

        #expect(store.passkey(for: "quiet") == nil, "this Mac no longer holds the passkey")
        #expect(registry.entry(for: "quiet") == nil, "the registry keeps nothing of it")
        #expect(await console.silos.isEmpty, "the row leaves the rendered list")
        #expect(drafts.drafts(of: "quiet").isEmpty, "and its drafts are deleted")
        #expect(drafts.drafts(of: "other").count == 1, "another silo's are not")
    }

    @Test func aRediscoveryRestartsHistory() async throws {
        let registry = SiloRegistry()
        try registry.merge(
            RegisteredSilo(
                id: "quiet",
                name: "Quiet Silo",
                url: URL(string: "http://quiet.local:8080")!,
                lastSeen: Self.clock,
                hasStoredPasskey: true,
                lastKnownAccess: true
            )
        )
        let store = InMemoryPasskeyStore()
        store.store("old-key", for: "quiet")
        let console = Self.console(registry: registry, passkeys: store) { _ in nil }

        await console.forget(try row("quiet", in: await console.refresh()))
        #expect(registry.entry(for: "quiet") == nil, "forgotten before it answers again")

        Self.answer { request in
            guard let url = request.url, url.host == "quiet.local", url.path == "/v1/server" else { return nil }
            return (200, Data(Self.serverInfo("quiet", "Quiet Silo", bootstrap: false).utf8))
        }
        let found = try row("quiet", in: await console.refresh(typedURLs: [URL(string: "http://quiet.local:8080")!]))
        #expect(found.classification == .withoutAccess, "a forgotten silo arrives as never met")
        #expect(found.lastKnownAccess == nil)
        let merged = try #require(registry.entry(for: "quiet"))
        #expect(!merged.hasStoredPasskey)
        #expect(merged.lastKnownAccess == nil, "a rediscovery restarts history")
    }
}

// MARK: - smddb

extension AdminConsoleTests {
    /// The sidecars a fake library holds, by container id, as a silo would keep them.
    private final class HeldLibrary: Sendable {
        let sidecars: Mutex<[String: Data]>
        /// The library each container is in, `tv` unless filed elsewhere.
        let libraries: Mutex<[String: String]>
        /// The artwork kinds each container's folder holds.
        let artwork: Mutex<[String: Set<String>]> = Mutex([:])
        /// The records of the stores sent, by library and key, and the images held for them.
        let stores: Mutex<[String: Data]> = Mutex([:])
        let blobs: Mutex<Set<String>> = Mutex([])
        /// The key and steps of each store sent, in the order they were sent, a store sent again included.
        let sent: Mutex<[(key: String, steps: [SiloClient.StoreStep])]> = Mutex([])
        /// Whether a store is made a step each time it is asked after, rather than whole when it is sent.
        let stepwise = Mutex(false)
        /// How many of the stores' answers to lose, each as a dropped connection: a store sent is taken
        /// first, and a store asked after is not.
        let losing = Mutex(0)
        /// The steps of each store under way stepwise, by library and key.
        let underWay: Mutex<[String: [SiloClient.StoreStep]]> = Mutex([:])

        /// The answer, or, while answers are being lost, a dropped connection in its place.
        func answering(_ answer: (Int, Data)) throws -> (Int, Data) {
            let lost = losing.withLock { losing in
                defer { losing = max(0, losing - 1) }
                return losing > 0
            }
            if lost { throw URLError(.networkConnectionLost) }
            return answer
        }
        init(_ containers: [Container] = []) {
            sidecars = Mutex(
                Dictionary(
                    uniqueKeysWithValues: containers.map {
                        ($0.id.value, try! SidecarFile.data(for: Sidecar(container: $0)))
                    }
                )
            )
            libraries = Mutex([:])
        }
        func container(_ id: ContainerID) -> Container? {
            sidecars.withLock { $0[id.value] }.flatMap { try? SidecarFile.sidecar(from: $0).container }
        }
        func sidecar(_ id: ContainerID) -> Sidecar? {
            sidecars.withLock { $0[id.value] }.flatMap { try? SidecarFile.sidecar(from: $0) }
        }
        func library(of id: String) -> String { libraries.withLock { $0[id] } ?? "tv" }
        /// Files a sidecar in a library other than `tv`.
        func file(_ sidecar: Sidecar, in library: String) {
            sidecars.withLock { $0[sidecar.container.id.value] = try! SidecarFile.data(for: sidecar) }
            libraries.withLock { $0[sidecar.container.id.value] = library }
        }
    }

    private static func digest(_ data: Data) -> String {
        "\(data.count)-\(data.reduce(0) { $0 &* 31 &+ Int($1) })"
    }

    /// A silo with access whose library `tv` holds `held`'s sidecars and nothing else: it answers each
    /// one's library route and bytes, edits them onto their digest, and makes containers beneath one it
    /// holds, refusing one held already and a parent that does not name the top, as the silo would. A
    /// container titled `Refused` stands for one the silo's validator refuses, made or edited.
    private static func smddbSilo(_ held: HeldLibrary) -> @Sendable (URLRequest) throws -> (Int, Data)? {
        { request in
            guard let url = request.url else { return nil }
            let method = request.httpMethod ?? "GET"
            let body = Self.body(of: request) ?? Data()
            let parts = url.path.split(separator: "/").map(String.init)
            let library = parts.count > 3 && parts[1] == "libraries" ? parts[2] : "tv"
            let prefix = "/v1/libraries/\(library)/containers"
            func finding(_ text: String) -> String { #"{"severity":"error","text":"\#(text)"}"# }
            func summary(_ container: Container) -> String {
                #"{"id":"\#(container.id)","library":"\#(held.library(of: container.id.value))","type":"\#(container.type.rawValue)","title":"\#(container.title.rawValue)","displayTitle":"\#(container.displayTitle)","listed":\#(container.listed)}"#
            }
            func json<Value: Encodable>(_ value: Value) -> String {
                String(decoding: try! JSONEncoder().encode(value), as: UTF8.self)
            }
            switch (method, url.path) {
            case ("GET", "/v1/lookup"):
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let ref = ExternalRef(
                    provider: Provider(rawValue: query.first { $0.name == "provider" }?.value ?? ""),
                    value: query.first { $0.name == "value" }?.value ?? ""
                )
                let carrying = held.sidecars.withLock { $0.values }.compactMap {
                    try? SidecarFile.sidecar(from: $0).container
                }
                .filter { container in
                    container.externalRefs.contains(ref)
                        || (container.sequences.flatMap(\.items) + container.extras).contains {
                            $0.externalRefs.contains(ref)
                        }
                }
                return (200, Data("[\(carrying.map(summary).joined(separator: ","))]".utf8))
            case (_, "/v1/server"): return (200, Data(Self.serverInfo("home", "Home Silo", bootstrap: false).utf8))
            case (_, "/v1/operator"): return (200, Data(Self.active.utf8))
            case ("GET", prefix):
                // The library's containers no other names, listed or not.
                let all = held.sidecars.withLock { $0 }.compactMap { id, bytes in
                    held.library(of: id) == library ? try? SidecarFile.sidecar(from: bytes).container : nil
                }
                let named = Set(all.flatMap(\.childContainerIDs))
                let top = all.filter { !named.contains($0.id) }.sorted { $0.id.value < $1.id.value }
                return (200, Data("[\(top.map(summary).joined(separator: ","))]".utf8))
            case ("POST", prefix):
                struct Create: Decodable {
                    struct Attributed: Decodable {
                        var container: String
                        var subject: String
                        var provider: String
                        var value: String
                        var read: String
                    }
                    var documents: [String]
                    var parent: String?
                    var dryRun: Bool?
                    var attributions: [Attributed]?
                }
                let create = try JSONDecoder().decode(Create.self, from: body)
                let containers = try create.documents.map { try ContainerFile.container(from: Data($0.utf8)) }
                let named = Set(containers.flatMap(\.childContainerIDs))
                guard let top = containers.first(where: { !named.contains($0.id) }) else { return (400, Data()) }
                var findings: [String] = []
                if let parent = create.parent {
                    guard let holder = held.container(ContainerID(parent)!) else { return (404, Data()) }
                    if !holder.childContainerIDs.contains(top.id) {
                        findings.append(finding("\(parent) does not name \(top.id) as a child"))
                    }
                }
                for container in containers where held.container(container.id) != nil {
                    findings.append(finding("container \(container.id) is already at \\\"\(container.id)\\\""))
                }
                for container in containers where container.title.rawValue == "Refused" {
                    findings.append(finding("\(container.id): the validator refuses it"))
                }
                let writes = containers.map { #"{"path":"\#($0.id)/container.smd","creates":true}"# }
                func result(_ applied: Bool) -> Data {
                    Data(
                        #"{"applied":\#(applied),"writes":[\#(writes.joined(separator: ","))],"findings":[\#(findings.joined(separator: ","))]}"#
                            .utf8
                    )
                }
                guard findings.isEmpty else { return (422, result(false)) }
                guard create.dryRun != true else { return (200, result(false)) }
                for container in containers {
                    let attributions = (create.attributions ?? []).filter { $0.container == container.id.value }.map {
                        Attribution(
                            subject: Attribution.Subject(rawValue: $0.subject),
                            provider: Provider(rawValue: $0.provider),
                            value: $0.value,
                            read: CalendarDate($0.read)!
                        )
                    }
                    held.file(Sidecar(container: container, attributions: attributions), in: library)
                }
                return (200, result(true))
            case ("POST", "/v1/libraries/\(library)/stores"):
                return try held.answering(try Self.store(body, in: library, of: held))
            case ("GET", let path) where path.hasPrefix("/v1/libraries/\(library)/stores/"):
                let key = String(path.dropFirst("/v1/libraries/\(library)/stores/".count))
                // An answer lost to a dropped connection on the way there makes nothing.
                _ = try held.answering((0, Data()))
                if let steps = held.underWay.withLock({ $0["\(library)/\(key)"] }) {
                    return try held.answering(try Self.advance(key, steps, in: library, of: held))
                }
                return try held.answering(
                    held.stores.withLock { $0["\(library)/\(key)"] }.map { (200, $0) } ?? (404, Data())
                )
            case ("GET", let path) where path.hasPrefix("/v1/blobs/"):
                let digest = String(path.dropFirst("/v1/blobs/".count))
                guard held.blobs.withLock({ $0.contains(digest) }) else { return (404, Data()) }
                return (200, Data(#"{"digest":"\#(digest)","size":5}"#.utf8))
            case ("PUT", let path) where path.hasPrefix("/v1/blobs/"):
                _ = held.blobs.withLock { $0.insert(String(path.dropFirst("/v1/blobs/".count))) }
                return (204, Data())
            case (let method, let path) where path.hasPrefix(prefix + "/"):
                let rest = path.dropFirst(prefix.count + 1).split(separator: "/").map(String.init)
                guard let bytes = held.sidecars.withLock({ $0[rest[0]] }), held.library(of: rest[0]) == library,
                    let sidecar = try? SidecarFile.sidecar(from: bytes)
                else { return (404, Data()) }
                let container = sidecar.container
                let digest = Self.digest(bytes)
                if rest.count == 2, rest[1] == "smd" { return (200, bytes) }
                if rest.count == 3, rest[1] == "artwork", method == "PUT" {
                    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                    let provider = query.first { $0.name == "provider" }?.value
                    let value = query.first { $0.name == "value" }?.value
                    let read = query.first { $0.name == "read" }?.value ?? ""
                    var attributions = sidecar.attributions.filter { $0.subject != .artwork(rest[2]) }
                    if let provider, let value {
                        attributions.append(
                            Attribution(
                                subject: .artwork(rest[2]),
                                provider: Provider(rawValue: provider),
                                value: value,
                                read: CalendarDate(read)!
                            )
                        )
                    }
                    let written = try SidecarFile.data(settingAttributions: attributions, in: bytes)
                    held.sidecars.withLock { $0[rest[0]] = written }
                    held.artwork.withLock { $0[rest[0], default: []].insert(rest[2]) }
                    return (200, Data(#"{"kind":"\#(rest[2])","format":"jpg"}"#.utf8))
                }
                if rest.count == 3, rest[1] == "artwork", method == "DELETE" {
                    guard held.artwork.withLock({ $0[rest[0]]?.remove(rest[2]) != nil }) else { return (404, Data()) }
                    let attributions = sidecar.attributions.filter { $0.subject != .artwork(rest[2]) }
                    let written = try SidecarFile.data(settingAttributions: attributions, in: bytes)
                    held.sidecars.withLock { $0[rest[0]] = written }
                    return (204, Data())
                }
                if method == "PUT" {
                    struct Edit: Decodable {
                        var document: String
                        var basedOn: String
                        var dryRun: Bool?
                        var attributions: [SiloClient.Container.Attribution]?
                        var declined: [SiloClient.Container.ExternalRef]?
                    }
                    let edit = try JSONDecoder().decode(Edit.self, from: body)
                    guard edit.basedOn == digest else { return (409, Data(#"{"detail":"moved"}"#.utf8)) }
                    let value = try ContainerFile.container(from: Data(edit.document.utf8))
                    if value.title.rawValue == "Refused" {
                        return (
                            422,
                            Data(
                                #"{"applied":false,"sidecar":"","digest":"","findings":[\#(finding("the validator refuses it"))]}"#
                                    .utf8
                            )
                        )
                    }
                    var written = try SidecarFile.data(settingContainer: value, in: bytes)
                    if let attributions = edit.attributions {
                        written = try SidecarFile.data(
                            settingAttributions: attributions.map {
                                Attribution(
                                    subject: Attribution.Subject(rawValue: $0.subject),
                                    provider: Provider(rawValue: $0.provider),
                                    value: $0.value,
                                    read: CalendarDate($0.read)!
                                )
                            } + sidecar.attributions.filter { $0.subject.artworkKind != nil },
                            in: written
                        )
                    }
                    if let declined = edit.declined {
                        written = try SidecarFile.data(
                            settingDeclined: declined.map {
                                ExternalRef(provider: Provider(rawValue: $0.provider), value: $0.value)
                            },
                            in: written
                        )
                    }
                    if edit.dryRun != true { held.sidecars.withLock { $0[rest[0]] = written } }
                    return (
                        200,
                        Data(
                            #"{"applied":\#(edit.dryRun != true),"sidecar":"","digest":"\#(Self.digest(written))","findings":[]}"#
                                .utf8
                        )
                    )
                }
                let attributions = json(sidecar.attributions.map(AdminConsoleTests.wire))
                let declined = json(
                    sidecar.declined.map {
                        SiloClient.Container.ExternalRef(provider: $0.provider.rawValue, value: $0.value)
                    }
                )
                let parent = held.sidecars.withLock { $0 }.first { _, bytes in
                    (try? SidecarFile.sidecar(from: bytes))?.container.childContainerIDs.contains(container.id) == true
                }?.key
                let refs = json(
                    container.externalRefs.map {
                        SiloClient.Container.ExternalRef(provider: $0.provider.rawValue, value: $0.value)
                    }
                )
                let parentField = parent.map { #","parent":"\#($0)""# } ?? ""
                let containerJSON =
                    #"{"id":"\#(container.id)","library":"\#(library)","type":"\#(container.type.rawValue)","title":"\#(container.title.rawValue)","displayTitle":"\#(container.displayTitle)","listed":true,"alternatives":[],"features":[],"sequences":[],"extras":[],"children":[],"externalRefs":\#(refs),"attributions":\#(attributions)\#(parentField)}"#
                let artwork = json(Array(held.artwork.withLock { $0[container.id.value] ?? [] }).sorted())
                return (
                    200,
                    Data(
                        #"{"library":"\#(library)","path":"\#(container.id)/container.smd","digest":"\#(digest)","artwork":\#(artwork),"container":\#(containerJSON),"declined":\#(declined)}"#
                            .utf8
                    )
                )
            default: return (404, Data())
            }
        }
    }

    private struct StoreRecord: Codable {
        var key: String
        var state: String
        var made: Int
        var steps: Int
        var step: Int?
        var reason: String?
    }

    /// A store as the fake silo takes it: its edits' bases checked before any step, and then each step
    /// made through the library's own routes, in order, ending at the first refused; made whole at once,
    /// or, stepwise, a step each time it is asked after. A key sent again is answered its record.
    private static func store(_ body: Data, in library: String, of held: HeldLibrary) throws -> (Int, Data) {
        struct Request: Decodable {
            var key: String
            var steps: [SiloClient.StoreStep]
        }
        let request = try JSONDecoder().decode(Request.self, from: body)
        held.sent.withLock { $0.append((request.key, request.steps)) }
        if let record = held.stores.withLock({ $0["\(library)/\(request.key)"] }) { return (200, record) }
        var made: Set<String> = []
        for (position, step) in request.steps.enumerated() {
            made.formUnion(makes(step))
            guard case .edit(let edit) = step, !made.contains(edit.container) else { continue }
            let digest = held.sidecars.withLock { $0[edit.container] }.map(Self.digest) ?? ""
            if digest != edit.basedOn {
                let record = StoreRecord(
                    key: request.key,
                    state: "refused",
                    made: 0,
                    steps: request.steps.count,
                    step: position,
                    reason: "the sidecar is now \(digest), not \(edit.basedOn)"
                )
                return (202, try kept(record, in: library, of: held))
            }
        }
        let record = StoreRecord(key: request.key, state: "underWay", made: 0, steps: request.steps.count, step: 0)
        _ = try kept(record, in: library, of: held)
        guard !held.stepwise.withLock({ $0 }) else {
            held.underWay.withLock { $0["\(library)/\(request.key)"] = request.steps }
            return (202, try kept(record, in: library, of: held))
        }
        var answer = (0, Data())
        for _ in request.steps { answer = try advance(request.key, request.steps, in: library, of: held) }
        return (202, answer.1)
    }

    private static func kept(_ record: StoreRecord, in library: String, of held: HeldLibrary) throws -> Data {
        let data = try JSONEncoder().encode(record)
        held.stores.withLock { $0["\(library)/\(record.key)"] = data }
        if record.state != "underWay" { held.underWay.withLock { $0["\(library)/\(record.key)"] = nil } }
        return data
    }

    /// The edit a step sent is, or nil for a step of another kind.
    static func editing(_ step: SiloClient.StoreStep?) -> SiloClient.StoreEdit? {
        guard case .edit(let edit) = step else { return nil }
        return edit
    }

    private static func makes(_ step: SiloClient.StoreStep) -> [String] {
        guard case .create(let create) = step else { return [] }
        return create.documents.compactMap { try? ContainerFile.container(from: Data($0.utf8)).id.value }
    }

    /// Makes the store's next step through the library's routes, and answers its record.
    private static func advance(
        _ key: String,
        _ steps: [SiloClient.StoreStep],
        in library: String,
        of held: HeldLibrary
    ) throws -> (Int, Data) {
        let data = try #require(held.stores.withLock { $0["\(library)/\(key)"] })
        var record = try JSONDecoder().decode(StoreRecord.self, from: data)
        guard record.state == "underWay" else { return (200, data) }
        let position = record.made
        let made = Set(steps[..<position].flatMap(makes))
        let answer = try make(steps[position], after: made, in: library, of: held)
        if let reason = answer {
            record.state = "refused"
            record.reason = reason
        } else {
            record.made += 1
            record.step = record.made < steps.count ? record.made : nil
            if record.made == steps.count { record.state = "made" }
        }
        return (200, try kept(record, in: library, of: held))
    }

    /// Makes one step through the library's own routes; nil when it is made, or why it is refused.
    private static func make(
        _ step: SiloClient.StoreStep,
        after made: Set<String>,
        in library: String,
        of held: HeldLibrary
    ) throws -> String? {
        let silo = smddbSilo(held)
        let prefix = "/v1/libraries/\(library)/containers"
        func route(_ method: String, _ path: String, _ body: Data?) throws -> (Int, Data) {
            var routed = URLRequest(url: URL(string: "http://home.local:8742\(path)")!)
            routed.httpMethod = method
            routed.httpBody = body
            return try silo(routed) ?? (404, Data())
        }
        var answer: (Int, Data)
        switch step {
        case .create(let create):
            answer = try route("POST", prefix, try JSONEncoder().encode(create))
        case .edit(var edit):
            if edit.basedOn.isEmpty, made.contains(edit.container) {
                edit.basedOn = held.sidecars.withLock { $0[edit.container] }.map(Self.digest) ?? ""
            }
            answer = try route("PUT", "\(prefix)/\(edit.container)", try JSONEncoder().encode(edit))
        case .putArtwork(let artwork):
            guard held.blobs.withLock({ $0.contains(artwork.image ?? "") }) else {
                return "the silo holds no image \(artwork.image ?? "")"
            }
            var query = ""
            if let provider = artwork.provider, let value = artwork.value, let read = artwork.read {
                query = "?provider=\(provider)&value=\(value)&read=\(read)"
            }
            answer = try route("PUT", "\(prefix)/\(artwork.container)/artwork/\(artwork.kind)\(query)", FakeTMDb.jpeg)
        case .removeArtwork(let artwork):
            answer = try route("DELETE", "\(prefix)/\(artwork.container)/artwork/\(artwork.kind)", nil)
            // A kind already gone is answered as removed.
            if answer.0 == 404, held.sidecars.withLock({ $0[artwork.container] }) != nil { answer = (204, Data()) }
        }
        guard !(200..<300).contains(answer.0) else { return nil }
        let findings =
            (try? JSONSerialization.jsonObject(with: answer.1) as? [String: Any])?["findings"] as? [[String: Any]]
        return findings?.compactMap { $0["text"] as? String }.joined(separator: "; ")
            ?? "the library does not hold the container"
    }

    fileprivate static func wire(_ attribution: Attribution) -> SiloClient.Container.Attribution {
        SiloClient.Container.Attribution(
            subject: attribution.subject.rawValue,
            provider: attribution.provider.rawValue,
            value: attribution.value,
            read: attribution.read.description
        )
    }

    private static func clone() -> (LocalRepository, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("smddb-clone-\(UUID().uuidString)")
        return (LocalRepository(root: folder), folder)
    }

    private static func smddbConsole(_ held: HeldLibrary) async throws -> (AdminConsole, AdminConsole.Silo) {
        let passkeys = InMemoryPasskeyStore()
        passkeys.store("held", for: "home")
        let console = Self.console(
            passkeys: passkeys,
            discovered: [DiscoveredSilo(name: "Home Silo", host: "home.local", port: 8742)],
            answering: Self.smddbSilo(held)
        )
        let home = try #require(await console.refresh().first { $0.id == "home" })
        return (console, home)
    }

    /// A season, a serial of it, and a series naming the season, as smddb and a library each say them.
    private static let ark = Container(
        id: ContainerID("0000000000000063")!,
        type: .serial,
        title: Title("The Ark in Space")!
    )
    private static let season12: Container = {
        var season = Container(id: ContainerID("0000000000000062")!, type: .season, title: Title("Season 12")!)
        season.sequences = [
            Sequence(id: "stories", items: [.child(Entry.Child(id: ItemID("ark")!, container: ark.id))])
        ]
        return season
    }()
    private static let season13 = Container(
        id: ContainerID("0000000000000064")!,
        type: .season,
        title: Title("Season 13")!
    )
    private static func series(naming seasons: [Container]) -> Container {
        var series = Container(
            id: ContainerID("0000000000000061")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .tvdb, value: "76107")]
        )
        series.sequences = [
            Sequence(
                id: "seasons",
                items: seasons.map {
                    .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                }
            )
        ]
        return series
    }

    /// Each container of a library says whether its own fields are smddb's, differ from them, or are in
    /// no record of smddb's; the clone is searched by title and by a provider's id.
    @Test func aLibrarysContainersStandAgainstSmddb() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var alien = Container(type: .movie, title: Title("Alien")!, year: 1979, yearInTitle: true)
        try await database.save(alien)
        let matching = try SidecarFile.data(for: Sidecar(container: alien))
        #expect(try await AdminConsole.standing(of: matching, in: database) == .matches)

        var corrected = alien
        corrected.year = 1997
        let differing = try SidecarFile.data(for: Sidecar(container: corrected))
        #expect(try await AdminConsole.standing(of: differing, in: database) == .differs(alien))
        let unknown = try SidecarFile.data(for: Sidecar(container: Self.ark))
        #expect(try await AdminConsole.standing(of: unknown, in: database) == .absent)

        var outlined = alien
        outlined.outline = "TMDb's words"
        let tmdb = Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)
        let attributed = try SidecarFile.data(for: Sidecar(container: outlined, attributions: [tmdb]))
        #expect(
            try await AdminConsole.standing(of: attributed, in: database) == .matches,
            "an outline smddb never takes is no difference"
        )
        let own = try SidecarFile.data(for: Sidecar(container: outlined))
        #expect(try await AdminConsole.standing(of: own, in: database) == .differs(alien), "the library's own is")

        alien.externalRefs = [ExternalRef(provider: .tmdb, value: "348")]
        try await database.save(alien)
        try await database.save(Self.series(naming: []))
        #expect(try await AdminConsole.search("alien", in: database).map(\.id) == [alien.id])
        #expect(try await AdminConsole.search("348", in: database).map(\.id) == [alien.id])
        #expect(try await AdminConsole.search("tvdb:76107", in: database).map(\.title.rawValue) == ["Doctor Who"])
        #expect(Set(try await AdminConsole.search("", in: database).map(\.id)).count == 2, "every root")
    }

    /// smddb's record is taken for one container of many: stored over the library's own fields; left alone
    /// where they differ only in what smddb never takes, or no longer; and refused in the silo's words,
    /// the library keeping its own.
    @Test func smddbsRecordIsTakenForEachContainerThatDiffersAndARefusalIsAnOutcome() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        func film(_ id: String, _ title: String, year: Int) -> Container {
            Container(id: ContainerID(id)!, type: .movie, title: Title(title)!, year: year, yearInTitle: true)
        }
        let alien = film("00000000000000f1", "Alien", year: 1979)
        let aliens = film("00000000000000f2", "Aliens", year: 1986)
        let refused = film("00000000000000f3", "Refused", year: 2000)
        for record in [alien, aliens, refused] { try await database.save(record) }

        var mistaken = alien
        mistaken.year = 1997
        var outlined = aliens
        outlined.outline = "The library's outline, read from TMDb."
        var older = refused
        older.title = Title("Accepted")!
        let held = HeldLibrary([mistaken, older, Self.ark])
        let tmdb = [Attribution(subject: .outline, provider: .tmdb, value: "679", read: .today)]
        held.file(Sidecar(container: outlined, attributions: tmdb), in: "tv")
        let (console, home) = try await Self.smddbConsole(held)

        func take(_ id: ContainerID) async throws -> AdminConsole.TakeOutcome {
            try await console.takeSmddbRecord(of: id.value, in: "tv", of: home, from: database)
        }
        #expect(try await take(alien.id) == .taken)
        #expect(held.container(alien.id) == alien, "the library's fields are smddb's")
        #expect(try await take(alien.id) == .nothingToTake, "and there is nothing left to take")
        #expect(try await take(aliens.id) == .nothingToTake, "a TMDb outline is no difference")
        #expect(held.container(aliens.id)?.outline == outlined.outline, "so it is kept")
        outlined.year = 1985
        held.file(Sidecar(container: outlined, attributions: tmdb), in: "tv")
        #expect(try await take(aliens.id) == .taken)
        #expect(held.container(aliens.id)?.year == 1986, "the year is smddb's")
        #expect(held.container(aliens.id)?.outline == outlined.outline, "and the TMDb outline still kept")
        #expect(held.sidecar(aliens.id)?.attributions == tmdb, "with its attribution")

        // The operator's own words stay, and are what is left to settle once the rest is taken.
        outlined.year = 1985
        let own = [Attribution.ownWords(.outline)]
        held.file(Sidecar(container: outlined, attributions: own), in: "tv")
        #expect(try await take(aliens.id) == .taken)
        #expect(held.container(aliens.id)?.year == 1986)
        #expect(held.container(aliens.id)?.outline == outlined.outline)
        #expect(held.sidecar(aliens.id)?.attributions == own)
        guard case .kept(let differing) = try await take(aliens.id) else {
            Issue.record("the outline still differs, and there is nothing to take")
            return
        }
        #expect(differing.contains("propose it"))
        outlined.alternatives = [Alternative(id: "uk", sequence: "main", outline: "My words")]
        held.file(
            Sidecar(container: outlined, attributions: [.ownWords(.outline(ofAlternative: "uk"))]),
            in: "tv"
        )
        guard case .kept(let dropped) = try await take(aliens.id) else {
            Issue.record("an alternative with the operator's words is not dropped unseen")
            return
        }
        #expect(dropped.contains("alternative"))
        #expect(held.container(aliens.id) == outlined)

        #expect(try await take(refused.id) == .kept("the validator refuses it"))
        #expect(held.container(refused.id) == older, "a refusal leaves the library's")
        #expect(try await take(Self.ark.id) == .nothingToTake, "smddb has no record of it")
        #expect(
            try await take(ContainerID("00000000000000ff")!) == .kept("the library no longer holds it")
        )
    }

    /// An import goes beneath the nearest of smddb's ancestors the library holds, with the descendants
    /// chosen; a parent whose sidecar is older than smddb's record is offered as an edit draft from
    /// smddb first; and a container the library holds is offered as an edit, never imported.
    @Test func aContainerIsImportedFromSmddbBeneathTheNearestHeldAncestor() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let series = Self.series(naming: [Self.season12, Self.season13])
        for container in [series, Self.season12, Self.ark, Self.season13] { try await database.save(container) }
        // The library's series was filed before smddb's gained Season 12.
        let held = HeldLibrary([Self.series(naming: [Self.season13]), Self.season13])
        let (console, home) = try await Self.smddbConsole(held)

        guard
            case .plan(let plan) = try await console.planImport(Self.season12.id, into: "tv", of: home, from: database)
        else {
            Issue.record("Season 12 is not held, and is planned")
            return
        }
        #expect(plan.parent == series.id)
        #expect(plan.ancestors.isEmpty)
        #expect(plan.descendants.map(\.id) == [Self.ark.id])
        #expect(plan.documents(choosing: []).count == 1, "the season alone, its serial not chosen")
        #expect(plan.children(of: Self.season12.id).map(\.id) == [Self.ark.id], "the tree the sheet shows")
        #expect(plan.subtree(of: Self.season12.id) == [Self.ark.id])
        #expect(plan.children(of: Self.ark.id).isEmpty && plan.heldChildren(of: Self.season12.id).isEmpty)

        guard
            case .refused(let refused, let parentDraft?) = try await console.importContainers(
                plan,
                choosing: [Self.ark.id],
                dryRun: true,
                of: home,
                from: database
            )
        else {
            Issue.record("the dry run is refused, with the series offered from smddb")
            return
        }
        #expect(refused.findings.map(\.text) == ["\(series.id) does not name \(Self.season12.id) as a child"])
        #expect(parentDraft.value == series, "the draft's document is smddb's record")
        guard case .stored = try await console.store(parentDraft, of: home) else {
            Issue.record("the series' edit is stored")
            return
        }

        let made = try await console.importContainers(
            plan,
            choosing: [Self.ark.id],
            dryRun: false,
            of: home,
            from: database
        )
        guard case .made(let result) = made else {
            Issue.record("the import is made once the series names the season")
            return
        }
        #expect(result.writes.count == 2)
        #expect(held.container(Self.ark.id) == Self.ark)

        // A container the library holds is an edit from smddb's record, based on its sidecar.
        guard
            case .held(let draft) = try await console.planImport(Self.season13.id, into: "tv", of: home, from: database)
        else {
            Issue.record("Season 13 is held")
            return
        }
        #expect(draft.container == Self.season13.id.value)
        #expect(!draft.isNew)

        // Into a library holding none of the lineage, the ancestors are made too. The fake silo is the
        // file's one stub, so this console's library answers from here on.
        let empty = HeldLibrary()
        let (other, otherHome) = try await Self.smddbConsole(empty)
        guard case .plan(let whole) = try await other.planImport(Self.ark.id, into: "tv", of: otherHome, from: database)
        else {
            Issue.record("a serial nothing holds is planned")
            return
        }
        #expect(whole.parent == nil)
        #expect(whole.ancestors.map(\.id) == [series.id, Self.season12.id])

        // A library holding one season of the series: the plan's tree shows it beneath the series,
        // held, beside the season it can make, and an all-or-none choice covers that season's serial.
        let (partial, partialHome) = try await Self.smddbConsole(HeldLibrary([Self.season13]))
        guard
            case .plan(let tree) = try await partial.planImport(series.id, into: "tv", of: partialHome, from: database)
        else {
            Issue.record("the series is planned")
            return
        }
        #expect(tree.children(of: series.id).map(\.id) == [Self.season12.id])
        #expect(tree.heldChildren(of: series.id).map(\.id) == [Self.season13.id])
        #expect(tree.subtree(of: series.id) == [Self.season12.id, Self.ark.id])
    }

    /// A new container takes its id from smddb's client, is a draft on this Mac until it is made, and is
    /// made at the top of a library or, after an edit of its parent names it, beneath that parent.
    @Test func aContainerIsCreatedWithAProvisionalID() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await database.save(Self.ark)
        let held = HeldLibrary([Self.series(naming: [Self.season13]), Self.season13])
        let (console, home) = try await Self.smddbConsole(held)

        let film = try await console.newContainer(
            .movie,
            titled: Title("The Five Doctors")!,
            in: "tv",
            at: ContainerDraft.Creating(),
            of: home,
            from: database
        )
        let id = try #require(ContainerID(film.container))
        #expect(try await database.container(id) == nil, "an id the clone has no file for")
        #expect(console.containerDrafts.draft(of: film.container, in: "tv", of: home.id) != nil, "kept on this Mac")
        #expect(film.isNew && film.isChanged && !film.isBehind("anything"))
        guard case .wouldWrite = try await console.check(new: film, of: home) else {
            Issue.record("the silo's dry run would make it")
            return
        }
        guard case .created = try await console.create(film, of: home) else {
            Issue.record("the film is made")
            return
        }
        #expect(held.container(id)?.title == Title("The Five Doctors")!)
        #expect(console.containerDrafts.draft(of: film.container, in: "tv", of: home.id) == nil, "made, the draft ends")

        let seasonDraft = try await console.newContainer(
            .season,
            titled: Title("Season 14")!,
            in: "tv",
            at: ContainerDraft.Creating(parent: Self.series(naming: []).id.value, sequence: "seasons", position: 1),
            of: home,
            from: database
        )
        guard case .wouldWrite = try await console.check(new: seasonDraft, of: home) else {
            Issue.record("the parent's edit would be written")
            return
        }
        guard case .created = try await console.create(seasonDraft, of: home) else {
            Issue.record("the season is made beneath the series")
            return
        }
        let seasonID = try #require(ContainerID(seasonDraft.container))
        #expect(held.container(Self.series(naming: []).id)?.childContainerIDs == [Self.season13.id, seasonID])
        #expect(held.container(seasonID) != nil)
    }

    /// A library's container is offered to smddb as its sidecar's own fields, with the difference from
    /// smddb's record shown first and the containers it names that smddb lacks offered with it.
    @Test func aLibrarysContainerIsProposedToSmddb() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var alien = Container(id: ContainerID("0000000000000071")!, type: .movie, title: Title("Alien")!, year: 1997)
        alien.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie))])]
        try await database.save(alien)
        var corrected = alien
        corrected.year = 1979
        var nowhere = Self.series(naming: [Self.season13])
        nowhere.extras = [.ref(EntryRef(container: ContainerID("00000000000000ee")!, item: ItemID("elsewhere")!))]
        let held = HeldLibrary([Self.season13, nowhere])
        held.sidecars.withLock {
            $0[corrected.id.value] = try! SidecarFile.data(
                for: Sidecar(container: corrected, presentations: ["feature": [Presentation(file: "Alien.mkv")]])
            )
        }
        let (console, home) = try await Self.smddbConsole(held)

        let correction = try await console.planExport(corrected.id.value, in: "tv", of: home, to: database)
        #expect(correction.root.record == alien)
        #expect(correction.root.difference.filter { $0.kind != .same }.allSatisfy { $0.text.contains("year") })
        #expect(correction.nodes.count == 1 && correction.unavailable.isEmpty)
        #expect(correction.differing == [corrected.id])
        let written = try await console.export(correction, choosing: correction.differing, to: database)
        let file = try #require(try database.url(of: corrected.id))
        #expect(written == .written([file]))
        #expect(file.deletingLastPathComponent().lastPathComponent == "Alien [\(corrected.id)]", "in the clone's tree")
        #expect(try await database.container(corrected.id) == corrected, "the year, and none of the presentations")
        #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("Alien.mkv"))

        // A series smddb lacks offers the season it names, which smddb lacks too, and names the ref's
        // container neither has as the reason it would be refused.
        let series = try await console.planExport(nowhere.id.value, in: "tv", of: home, to: database)
        #expect(series.root.record == nil)
        #expect(series.nodes.map(\.id) == [nowhere.id, Self.season13.id])
        #expect(series.written(choosing: []) == [nowhere.id, Self.season13.id], "both, as smddb has neither")
        #expect(series.unavailable == [ContainerID("00000000000000ee")!])
        await #expect(throws: ContributionError.self) {
            try await console.export(series, choosing: [], to: database)
        }
    }

    /// A proposal's plan is the tree its container leads to, each node beside smddb's record of it: a
    /// season smddb lacks is written with the series naming it, and its episode with it; a season
    /// smddb holds otherwise is the operator's choice, and the episode it names that smddb lacks goes
    /// only with it; a season as smddb has it writes nothing.
    @Test func aProposalIsATreeOfWhatSmddbHoldsAndLacks() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        func episode(_ id: String, _ title: String) -> Container {
            Container(id: ContainerID(id)!, type: .episode, title: Title(title)!)
        }
        func season(_ id: String, _ title: String, holding episodes: [Container]) -> Container {
            var season = Container(id: ContainerID(id)!, type: .season, title: Title(title)!)
            season.sequences = [
                Sequence(
                    id: "episodes",
                    items: episodes.map {
                        .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                    }
                )
            ]
            return season
        }
        let terror = episode("00000000000000e1", "Terror")
        let robot = episode("00000000000000e2", "Robot")
        let ark = episode("00000000000000e3", "Ark")
        let new = season("00000000000000a1", "Season 13", holding: [terror])
        let recorded = season("00000000000000a2", "Season 12", holding: [ark])
        let changed = season("00000000000000a2", "Season 12", holding: [ark, robot])
        let same = season("00000000000000a3", "Season 11", holding: [])
        var series = Container(id: ContainerID("00000000000000a0")!, type: .series, title: Title("Doctor Who")!)
        series.sequences = [
            Sequence(
                id: "seasons",
                items: [new, changed, same].map {
                    .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                }
            )
        ]
        var recordedSeries = series
        recordedSeries.sequences[0].items.removeFirst()
        for container in [recordedSeries, recorded, ark, same] { try await database.save(container) }
        let (console, home) = try await Self.smddbConsole(
            HeldLibrary([series, new, terror, changed, robot, ark, same])
        )

        let plan = try await console.planExport(series.id.value, in: "tv", of: home, to: database)
        #expect(plan.nodes.map(\.id) == [series.id, new.id, changed.id, same.id, terror.id, ark.id, robot.id])
        #expect(plan.children(of: series.id).map(\.id) == [new.id, changed.id, same.id])
        #expect(plan.children(of: changed.id).map(\.id) == [ark.id, robot.id])
        #expect(plan.node(same.id)?.standing == .matches)
        #expect(plan.node(ark.id)?.standing == .matches)
        #expect(plan.differing == [series.id, changed.id])

        #expect(plan.written(choosing: [series.id]) == [series.id, new.id, terror.id])
        #expect(plan.written(choosing: [changed.id]) == [changed.id, robot.id], "the new season waits on the series")
        #expect(plan.written(choosing: []).isEmpty)
        _ = try await console.export(plan, choosing: plan.differing, to: database)
        #expect(try await database.container(robot.id) == robot)
        #expect(try await database.container(changed.id) == changed)
    }

    /// A container smddb holds that the plan reaches only through a ref is a node, and its tree is not
    /// read; one reached through a ref before its holder is found moves beneath its holder, and its
    /// tree is read.
    @Test func aProposalFollowsAHeldContainersTreeOnlyFromItsHolder() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        func holding(_ container: Container, _ children: [Container]) -> Container {
            var container = container
            container.sequences = [
                Sequence(
                    id: "main",
                    items: children.map {
                        .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                    }
                )
            ]
            return container
        }
        func ref(_ container: Container) -> Entry {
            .ref(EntryRef(container: container.id, item: ItemID("feature")!))
        }
        let clip = Container(id: ContainerID("00000000000000c2")!, type: .episode, title: Title("Clip")!)
        let elsewhere = holding(
            Container(id: ContainerID("00000000000000c1")!, type: .movie, title: Title("Elsewhere")!),
            [clip]
        )
        let part = Container(id: ContainerID("00000000000000b3")!, type: .episode, title: Title("Part")!)
        let episode = holding(
            Container(id: ContainerID("00000000000000b2")!, type: .episode, title: Title("Episode")!),
            [part]
        )
        let held = holding(
            Container(id: ContainerID("00000000000000b1")!, type: .season, title: Title("Held")!),
            [episode]
        )
        var new = Container(id: ContainerID("00000000000000b0")!, type: .season, title: Title("New")!)
        new.extras = [ref(episode), ref(elsewhere)]
        let series = holding(
            Container(id: ContainerID("00000000000000ba")!, type: .series, title: Title("Series")!),
            [new, held]
        )
        for container in [held, episode, part, elsewhere, clip] { try await database.save(container) }
        let (console, home) = try await Self.smddbConsole(
            HeldLibrary([series, new, held, episode, part, elsewhere, clip])
        )

        let plan = try await console.planExport(series.id.value, in: "tv", of: home, to: database)
        #expect(plan.node(episode.id)?.namedBy == held.id, "beneath its holder, though the new season named it first")
        #expect(plan.node(part.id)?.namedBy == episode.id, "its tree read once its holder is found")
        #expect(plan.node(elsewhere.id)?.namedBy == new.id)
        #expect(plan.node(clip.id) == nil, "reached through a ref alone, so its tree is not read")
        #expect(plan.written(choosing: plan.differing) == [series.id, new.id])
    }

    /// What the silo refuses, and what cannot be asked of it, comes back in its words: an id smddb does
    /// not have, a container held since the plan was made, a parent gone, a new container or a parent's
    /// edit the validator refuses; a container already named by its parent is made without an edit.
    @Test func smddbRefusalsAreSaidInTheSilosWords() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let series = Self.series(naming: [Self.season12, Self.season13])
        for container in [series, Self.season12, Self.ark, Self.season13] { try await database.save(container) }
        let refusing = Container(id: ContainerID("0000000000000069")!, type: .series, title: Title("Refused")!)
        let held = HeldLibrary([series, Self.season13, refusing])
        let (console, home) = try await Self.smddbConsole(held)

        await #expect(throws: AdminConsole.SettingsRefused.self) {
            try await console.planImport(ContainerID("00000000000000dd")!, into: "tv", of: home, from: database)
        }

        guard
            case .plan(let plan) = try await console.planImport(Self.season12.id, into: "tv", of: home, from: database)
        else {
            Issue.record("Season 12 is planned")
            return
        }
        guard
            case .wouldMake(let dry) = try await console.importContainers(
                plan,
                choosing: [],
                dryRun: true,
                of: home,
                from: database
            )
        else {
            Issue.record("the series names Season 12, so the dry run would make it")
            return
        }
        #expect(dry.writes.count == 1 && !dry.applied)

        // Held since the plan was made: refused with no parent to bring from smddb.
        held.sidecars.withLock {
            $0[Self.season12.id.value] = try! SidecarFile.data(for: Sidecar(container: Self.season12))
        }
        guard
            case .refused(let refused, nil) = try await console.importContainers(
                plan,
                choosing: [],
                dryRun: true,
                of: home,
                from: database
            )
        else {
            Issue.record("a container held since is refused, with nothing to bring first")
            return
        }
        #expect(refused.findings.count == 1)

        // The parent gone: the silo cannot be asked, and says why.
        held.sidecars.withLock { $0[series.id.value] = nil }
        await #expect(throws: AdminConsole.StoreRefused.self) {
            try await console.importContainers(plan, choosing: [], dryRun: true, of: home, from: database)
        }
        held.sidecars.withLock { $0[series.id.value] = try! SidecarFile.data(for: Sidecar(container: series)) }

        // A new container the validator refuses, checked and made at the top of the library.
        var refused2 = try await console.newContainer(
            .movie,
            titled: Title("Refused")!,
            in: "tv",
            at: ContainerDraft.Creating(),
            of: home,
            from: database
        )
        guard case .refused = try await console.check(new: refused2, of: home) else {
            Issue.record("the dry run of making it is refused")
            return
        }
        guard case .refused(let made) = try await console.create(refused2, of: home) else {
            Issue.record("making it is refused, and the draft kept")
            return
        }
        #expect(!made.applied)
        #expect(console.containerDrafts.draft(of: refused2.container, in: "tv", of: home.id) != nil)
        refused2.text = "<nope/>"
        guard case .unreadable = try await console.check(new: refused2, of: home) else {
            Issue.record("a document that is not a container is unreadable")
            return
        }
        await #expect(throws: AdminConsole.StoreRefused.self) { try await console.create(refused2, of: home) }

        // Beneath a parent whose edit the validator refuses: the parent's refusal, nothing made.
        let child = try await console.newContainer(
            .season,
            titled: Title("Season 1")!,
            in: "tv",
            at: ContainerDraft.Creating(parent: refusing.id.value),
            of: home,
            from: database
        )
        guard case .parentRefused = try await console.create(child, of: home) else {
            Issue.record("the parent's edit is refused")
            return
        }
        #expect(held.container(ContainerID(child.container)!) == nil)

        // A container its parent already names is made with no edit of the parent.
        let named = ContainerDraft.new(Self.season12, in: "tv", at: ContainerDraft.Creating(parent: series.id.value))
        held.sidecars.withLock { $0[Self.season12.id.value] = nil }
        let before = held.sidecars.withLock { $0[series.id.value] }
        guard case .created = try await console.create(named, of: home) else {
            Issue.record("Season 12 is made beneath the series that names it")
            return
        }
        #expect(held.sidecars.withLock { $0[series.id.value] } == before, "the series is not edited")
        #expect(
            AdminConsole.naming(Self.season12, in: series, at: ContainerDraft.Creating()) == series,
            "naming a child already named changes nothing"
        )
    }
}

// MARK: - TMDb

extension AdminConsoleTests {
    /// Wikidata's answers as the tests give them: each item by its id, nothing else.
    private struct FakeWikidata: WikidataSource {
        var films: [String: Wikidata.Work] = [:]
        var series: [String: Wikidata.Series] = [:]
        var seasons: [String: Wikidata.Season] = [:]
        var serials: [String: Wikidata.Serial] = [:]
        var collections: [String: Wikidata.Collection] = [:]
        /// Read as episodes, beside the episodes the seasons, serials and series' specials hold.
        var episodes: [String: Wikidata.Work] = [:]

        struct Missing: Error {}

        func search(_ text: String) async throws -> [Wikidata.SearchResult] { [] }
        func film(_ id: String) async throws -> Wikidata.Work { try films[id] ?? { throw Missing() }() }
        func series(_ id: String) async throws -> Wikidata.Series { try series[id] ?? { throw Missing() }() }
        func season(_ id: String) async throws -> Wikidata.Season { try seasons[id] ?? { throw Missing() }() }
        func serial(_ id: String) async throws -> Wikidata.Serial { try serials[id] ?? { throw Missing() }() }
        func collection(_ id: String) async throws -> Wikidata.Collection {
            try collections[id] ?? { throw Missing() }()
        }
        func episodes(_ ids: [String]) async throws -> [Wikidata.Work] {
            let held =
                Array(episodes.values) + series.values.flatMap(\.specials)
                + seasons.values.flatMap { $0.members.flatMap(Self.works) } + serials.values.flatMap(\.parts)
            return ids.compactMap { id in held.first { $0.id == id } }
        }

        private static func works(_ member: Wikidata.Member) -> [Wikidata.Work] {
            switch member {
            case .episode(let work): [work]
            case .serial(let serial): serial.parts
            }
        }

        /// A season held as its series lists it, with its members.
        mutating func add(_ season: Wikidata.Season, to series: String) {
            seasons[season.work.id] = season
            for case .serial(let serial) in season.members { serials[serial.work.id] = serial }
            self.series[series]?.seasons.append(
                Wikidata.Summary(id: season.work.id, ordinal: season.ordinal, title: season.work.title)
            )
        }
    }

    /// TMDb's content as the tests give it: each record's outline by its number, and its images.
    private struct FakeTMDb: TMDbSource {
        var movies: [Int: TMDb.Movie] = [:]
        var series: [Int: TMDb.Series] = [:]
        /// By `series/number`.
        var seasons: [String: TMDb.Season] = [:]
        var collections: [Int: TMDb.Collection] = [:]
        var refusesToken = false
        /// Fails as no answer of TMDb's says, as a dropped connection does.
        var unreachable = false
        var images: [TMDb.Record: TMDb.Images] = [:]
        /// An episode's, by `series/season/episode`, each by its number.
        var episodeImages: [String: TMDb.Images] = [:]

        struct Missing: Error {}

        /// A JPEG's signature and nothing else, as every image TMDb serves here.
        static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00])
        func images(of record: TMDb.Record) async throws -> TMDb.Images { images[record] ?? .init() }
        /// A season's, as `images` holds them under the season's own id.
        func images(ofSeason number: Int, of series: Int) async throws -> TMDb.Images {
            seasons["\(series)/\(number)"].flatMap { images[TMDb.Record(.season, $0.id)] } ?? .init()
        }
        func images(ofEpisode number: Int, inSeason season: Int, of series: Int) async throws -> TMDb.Images {
            episodeImages["\(series)/\(season)/\(number)"] ?? .init()
        }
        func image(at path: String) async throws -> Data { Self.jpeg }

        func authenticate() async throws {
            if refusesToken { throw TMDb.Unavailable.refused }
            if unreachable { throw Missing() }
        }
        func movie(_ id: Int) async throws -> TMDb.Movie {
            if unreachable { throw TMDb.Unavailable.answered(503) }
            return try movies[id] ?? { throw TMDb.Unavailable.answered(404) }()
        }
        func series(_ id: Int) async throws -> TMDb.Series {
            if unreachable { throw TMDb.Unavailable.answered(503) }
            return try series[id] ?? { throw TMDb.Unavailable.answered(404) }()
        }
        func season(_ number: Int, of series: Int) async throws -> TMDb.Season {
            try seasons["\(series)/\(number)"] ?? { throw TMDb.Unavailable.answered(404) }()
        }
        func collection(_ id: Int) async throws -> TMDb.Collection {
            try collections[id] ?? { throw TMDb.Unavailable.answered(404) }()
        }

        /// A season's outline, beneath its series, by TMDb's id for it and its number there, and its
        /// episodes' overviews and where their stills are, by TMDb's id for each.
        mutating func add(
            season id: Int,
            number: Int,
            overview: String? = nil,
            episodes: [Int: String] = [:],
            stills: [Int: TMDb.EpisodeStills] = [:],
            of series: Int
        ) {
            seasons["\(series)/\(number)"] = TMDb.Season(
                id: id,
                number: number,
                name: "Season \(number)",
                overview: overview,
                episodes: episodes,
                stills: stills
            )
            self.series[series, default: TMDb.Series(id: series, name: "")].seasons.append(
                TMDb.SeasonSummary(id: id, number: number, name: "Season \(number)")
            )
        }
    }

    /// Alien, as Wikidata states it.
    private static let alienWork = Wikidata.Work(
        id: "Q103569",
        title: "Alien",
        premiered: CalendarDate(year: 1979, month: 5, day: 25),
        year: 1979,
        refs: [
            ExternalRef(provider: .wikidata, value: "Q103569"), ExternalRef(provider: .imdb, value: "tt0078748"),
            ExternalRef(provider: .tmdb, value: "348"),
        ]
    )

    private static let alienRecord = TMDb.Movie(
        id: 348,
        title: "Alien",
        overview: "In space no one can hear you scream."
    )

    /// An episode as Wikidata states it, by its id, with TMDb's id for it when given.
    private static func episode(_ id: String, _ title: String, aired: String? = nil, tmdb: Int? = nil) -> Wikidata.Work
    {
        Wikidata.Work(
            id: id,
            title: title,
            premiered: aired.flatMap(CalendarDate.init),
            year: aired.flatMap { Int($0.prefix(4)) },
            refs: [ExternalRef(provider: .wikidata, value: id)]
                + (tmdb.map { [ExternalRef(provider: .tmdb, value: String($0))] } ?? [])
        )
    }

    /// A season of episodes as Wikidata states it.
    private static func season(
        _ id: String,
        _ ordinal: Int?,
        _ title: String,
        _ episodes: [Wikidata.Work],
        tmdb: Int? = nil
    ) -> Wikidata.Season {
        Wikidata.Season(
            work: Wikidata.Work(
                id: id,
                title: title,
                refs: [ExternalRef(provider: .wikidata, value: id)]
                    + (tmdb.map { [ExternalRef(provider: .tmdb, value: String($0))] } ?? [])
            ),
            ordinal: ordinal,
            members: episodes.map { .episode($0) }
        )
    }

    /// The console, silo, clone, Wikidata and TMDb a walk is asked of.
    private struct Walking {
        var console: AdminConsole
        var home: AdminConsole.Silo
        var database: any ContainerDatabase
        var wikidata: any WikidataSource
        var tmdb: (any TMDbSource)?
        var library = "tv"

        init(
            console: AdminConsole,
            home: AdminConsole.Silo,
            database: any ContainerDatabase,
            wikidata: any WikidataSource,
            tmdb: (any TMDbSource)?,
            library: String = "tv"
        ) {
            self.console = console
            self.home = home
            self.database = database
            self.wikidata = wikidata
            self.tmdb = tmdb
            self.library = library
        }

        init(
            console: AdminConsole,
            home: AdminConsole.Silo,
            database: any ContainerDatabase,
            _ fakes: Fakes,
            library: String = "tv"
        ) {
            self.init(
                console: console,
                home: home,
                database: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                library: library
            )
        }

        /// Opens a stop: its container read against Wikidata and TMDb.
        func read(_ id: String, in walk: inout ReviewWalk) async throws {
            walk.read(
                try await console.compare(
                    id,
                    in: library,
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb,
                    identified: walk.identified
                )
            )
        }

        /// Opens a stop, ticks what is given, and confirms it.
        func confirm(_ id: String, choosing chosen: Set<String> = [], in walk: inout ReviewWalk) async throws {
            if walk.stops[id]?.comparison == nil, !walk.isNew(id) { try await read(id, in: &walk) }
            walk.stops[id]?.chosen = chosen
            let drafts = try await console.drafts(
                confirming: id,
                in: walk,
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: tmdb
            )
            walk.confirm(id, beneath: try await console.stops(beneath: id, in: walk, of: home), drafts: drafts)
        }

        /// A draft made as the walk rooted at it makes it: every stop confirmed with what it is offered,
        /// and the walk stored.
        func make(_ tree: DraftTree) async throws -> AdminConsole.ReviewWalkStored {
            var walk = ReviewWalk(drafting: tree)
            while let next = walk.next {
                try await confirm(next, choosing: walk.stops[next]?.chosen ?? [], in: &walk)
            }
            return try await console.store(walk, of: home, tmdb: tmdb)
        }

        /// A walk rooted at a held container, its root read, ticked as given, and confirmed.
        func walk(_ id: String, choosing chosen: Set<String> = []) async throws -> ReviewWalk {
            var walk = try await console.startWalk(at: id, in: library, of: home)
            try await confirm(id, choosing: chosen, in: &walk)
            return walk
        }

        /// A stop confirmed with everything beneath it, as the sheet's action does; the stops beneath that
        /// could not be read, left pending.
        @discardableResult
        func confirmBeneath(_ id: String, in walk: inout ReviewWalk) async throws -> [String: any Error] {
            let confirmed = try await console.confirm(
                id,
                withEverythingBeneath: walk,
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: tmdb
            )
            walk = confirmed.walk
            return confirmed.unread
        }

        /// Each new stop the walk drafts confirmed with what it is offered, as each is found.
        func confirmDrafted(in walk: inout ReviewWalk) async throws {
            while let next = walk.order.first(where: { walk.isNew($0) && walk.stops[$0]?.taken == nil }) {
                try await confirm(next, choosing: walk.stops[next]?.chosen ?? [], in: &walk)
            }
        }
    }

    /// The draft a walk is rooted at, or nil when the item is not drafted.
    private static func drafted(_ start: AdminConsole.ReviewWalkStart) -> DraftTree? {
        guard case .walk(let walk) = start else { return nil }
        return walk.drafts[walk.root]
    }

    /// What each entry is by its ids: its own, or, naming an episode's container, that container's.
    private static func ids(_ entries: [Entry], in containers: (ContainerID) -> Container?) -> [[ExternalRef]] {
        entries.map { entry in entry.childContainer.flatMap(containers)?.externalRefs ?? entry.externalRefs }
    }

    /// The edit a walk's store makes of a container.
    private static func edit(of id: String, in plan: ReviewWalk.Plan) -> ContainerDraft? {
        plan.steps.lazy.compactMap { step in
            if case .edit(let draft) = step.kind, draft.container == id { draft } else { nil }
        }
        .first
    }

    /// The token is asked of TMDb: none given, or one TMDb refuses, leaves its actions unavailable, and
    /// says which.
    @Test func tmdbIsUnavailableWithoutAToken() async throws {
        #expect(await AdminConsole.tmdbStanding(token: nil) { _ in FakeTMDb() } == .noToken)
        #expect(await AdminConsole.tmdbStanding(token: "") { _ in FakeTMDb() } == .noToken)
        #expect(TMDb.Unavailable.noToken.reason == "No TMDb token is given in this Mac's settings.")
        #expect(await AdminConsole.tmdbStanding(token: "stale") { _ in FakeTMDb(refusesToken: true) } == .refused)
        #expect(TMDb.Unavailable.refused.reason == "TMDb refused the token in this Mac's settings.")
        #expect(await AdminConsole.tmdbStanding(token: "good") { _ in FakeTMDb() } == nil)
        #expect(await AdminConsole.tmdbStanding(token: "good") { _ in FakeTMDb(unreachable: true) } == .answered(0))
    }

    /// A film, a season beneath a series the library holds, and a season regrouped into serials, each
    /// drafted from Wikidata's item with its facts taken plainly and TMDb's outline attributed, kept on
    /// this Mac, and made through the create route.
    @Test func aContainerIsDraftedFromWikidata() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var doctorWho = Self.series(naming: [Self.season13])
        doctorWho.externalRefs += [
            ExternalRef(provider: .wikidata, value: "Q34316"), ExternalRef(provider: .tmdb, value: "121"),
        ]
        let held = HeldLibrary([doctorWho, Self.season13])
        let (console, home) = try await Self.smddbConsole(held)
        let wikidata = FakeWikidata(films: ["Q103569": Self.alienWork])
        var tmdb = FakeTMDb(movies: [348: Self.alienRecord])
        tmdb.add(season: 3644, number: 14, overview: "Sarah Jane leaves.", of: 121)
        let parts = [
            Self.episode("Q1001", "The Robots of Death: Part One", aired: "1977-01-29"),
            Self.episode("Q1002", "The Robots of Death: Part Two"),
            Self.episode("Q1003", "The Talons of Weng-Chiang: Part One"),
        ]
        var reading = wikidata
        reading.seasons["Q14"] = Self.season("Q14", 14, "Season 14", parts, tmdb: 3644)

        guard
            let film = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.film, "Q103569"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: reading,
                    tmdb: tmdb
                )
            )
        else {
            Issue.record("a film neither smddb nor the library holds is drafted")
            return
        }
        let alien = try #require(film.container(film.top))
        #expect(alien.type == .movie && alien.title == Title("Alien")! && alien.year == 1979)
        #expect(
            alien.externalRefs == [
                ExternalRef(provider: .wikidata, value: "Q103569"), ExternalRef(provider: .imdb, value: "tt0078748"),
                ExternalRef(provider: .tmdb, value: "348"),
            ],
            "Wikidata's own first"
        )
        #expect(alien.outline == "In space no one can hear you scream.", "the outline is TMDb's")
        let attributed = [Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)]
        #expect(film.attributions[film.top] == attributed)
        #expect(try await database.container(alien.id) == nil, "an id the clone has no file for")
        let walking = Walking(console: console, home: home, database: database, wikidata: reading, tmdb: tmdb)
        #expect(try await walking.make(film).refusal == nil, "the film is made")
        #expect(held.sidecar(alien.id)?.attributions == attributed, "made with its outline's attribution")

        // A season of a series the library holds, filed beneath it, its outline read through the series.
        let beneath = ContainerDraft.Creating(parent: doctorWho.id.value)
        let season = try await console.draft(
            of: Wikidata.Summary(id: "Q14", ordinal: 14, title: "Season 14"),
            at: beneath,
            into: "tv",
            from: database,
            wikidata: reading,
            tmdb: tmdb,
            tmdbSeries: "121"
        )
        let fourteen = try #require(season.container(season.top))
        #expect(fourteen.outline == "Sarah Jane leaves.")
        #expect(season.attributions[season.top]?.map(\.value) == ["3644"], "credited to TMDb's season")
        let entries = fourteen.sequences.flatMap(\.items)
        let episodes = entries.compactMap(\.childContainer).compactMap { season.container($0.value) }
        #expect(episodes.map(\.externalRefs) == parts.map { [$0.item] }, "each a container of its own, in order")
        #expect(episodes.map(\.title.rawValue) == parts.map(\.title), "titled as Wikidata titles it")
        #expect(entries.allSatisfy { $0.externalRefs.isEmpty }, "its ids are its own container's")
        #expect(season.episodeTitles["Q1001"] == "The Robots of Death: Part One")
        #expect(season.airDates["Q1001"] == CalendarDate(year: 1977, month: 1, day: 29))
        #expect(try await walking.make(season).refusal == nil, "the season is made beneath the series")
        #expect(held.container(doctorWho.id)?.childContainerIDs.contains(fourteen.id) == true)
        #expect(held.container(fourteen.id)?.sequences.flatMap(\.items).count == 3)

        // The same season regrouped into two serials before it is made.
        held.sidecars.withLock { $0[fourteen.id.value] = nil }
        var regrouped = try await console.draft(
            of: Wikidata.Summary(id: "Q14", ordinal: 14, title: "Season 14"),
            at: beneath,
            into: "tv",
            from: database,
            wikidata: reading,
            tmdb: tmdb,
            tmdbSeries: "121"
        )
        let items = try #require(regrouped.container(regrouped.top)).sequences[0].items.compactMap(\.id)
        let robots = try await database.provisionalID()
        let talons = try await database.provisionalID()
        regrouped.regroup(
            Array(items[0...1]),
            in: regrouped.top,
            into: robots,
            type: .serial,
            typeLabel: "Story",
            title: Title("The Robots of Death")!
        )
        regrouped.regroup(
            [items[2]],
            in: regrouped.top,
            into: talons,
            type: .serial,
            title: Title("The Talons of Weng-Chiang")!
        )
        #expect(try await walking.make(regrouped).refusal == nil, "the regrouped season is made")
        #expect(held.container(ContainerID(regrouped.top)!)?.childContainerIDs == [robots, talons])
        #expect(
            held.container(robots)?.sequences.flatMap(\.items).compactMap(\.childContainer).map {
                held.container($0)?.externalRefs
            } == [[parts[0].item], [parts[1].item]],
            "in Wikidata's order"
        )

        // A series the library holds by its reference is not drafted.
        reading.series["Q34316"] = Wikidata.Series(work: Wikidata.Work(id: "Q34316", title: "Doctor Who"), seasons: [])
        guard
            case .held(let summary) = try await console.startWalk(
                drafting: Wikidata.Item(.series, "Q34316"),
                into: "tv",
                of: home,
                from: database,
                wikidata: reading,
                tmdb: tmdb
            )
        else {
            Issue.record("the series the library holds is said to be held")
            return
        }
        #expect(summary.id == doctorWho.id.value)
    }

    /// With no TMDb token a draft is still read whole from Wikidata: its facts and its references, and
    /// no outline, attribution or artwork.
    @Test func aDraftWithNoTMDbHoldsEveryFactAndNoContent() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (console, home) = try await Self.smddbConsole(HeldLibrary())
        let start = try await console.startWalk(
            drafting: Wikidata.Item(.film, "Q103569"),
            into: "films",
            of: home,
            from: database,
            wikidata: FakeWikidata(films: ["Q103569": Self.alienWork]),
            tmdb: nil
        )
        let film = try #require(Self.drafted(start))
        let alien = try #require(film.container(film.top))
        #expect(alien.title == Title("Alien")! && alien.year == 1979)
        #expect(alien.externalRefs.map(\.provider) == [.wikidata, .imdb, .tmdb])
        #expect(alien.outline == nil && film.attributions.isEmpty)
        #expect(!ReviewWalk(drafting: film).offered(film.top).contains { $0.id.hasPrefix("artwork:") }, "no artwork")
    }

    /// An item smddb holds, by its reference on a container of the item's kind, is imported from smddb;
    /// the same id on a film is another item, and does not stop a series being drafted.
    @Test func aRecordSmddbHoldsIsImportedRatherThanDrafted() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (console, home) = try await Self.smddbConsole(HeldLibrary())
        let wikidata = FakeWikidata(
            series: ["Q34316": Wikidata.Series(work: Wikidata.Work(id: "Q34316", title: "Doctor Who"), seasons: [])]
        )
        let film = Container(
            type: .movie,
            title: Title("The Two Towers")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q34316")]
        )
        try await database.save(film)
        guard
            case .walk = try await console.startWalk(
                drafting: Wikidata.Item(.series, "Q34316"),
                into: "tv",
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: nil
            )
        else {
            Issue.record("a film carrying the same id does not hold the series")
            return
        }

        var series = Self.series(naming: [])
        series.externalRefs.append(ExternalRef(provider: .wikidata, value: "Q34316"))
        try await database.save(series)
        #expect(
            try await console.startWalk(
                drafting: Wikidata.Item(.series, "Q34316"),
                into: "tv",
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: nil
            )
                == .importFromSmddb(series)
        )
    }

    /// A series' specials are the episodes Wikidata files beneath it and in no season, unassigned:
    /// placed by where they aired, into a breakout, or declined, with what each suggestion says; one
    /// left unassigned is not made. TMDb's season 0 is not read.
    @Test func aSeriesSpecialsArePlacedFromThePool() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = HeldLibrary()
        let (console, home) = try await Self.smddbConsole(held)
        var tmdb = FakeTMDb()
        tmdb.add(season: 50, number: 0, overview: "Specials.", of: 900)
        tmdb.add(season: 51, number: 1, overview: "Rose meets the Doctor.", of: 900)
        let first = Self.episode("Q2001", "Rose", aired: "2005-03-26")
        let second = Self.episode("Q2002", "The End of the World", aired: "2005-04-09")
        let christmas = Self.episode("Q3001", "Children in Need", aired: "2005-04-02")
        let sofaOne = Self.episode("Q3002", "Behind the Sofa: Rose")
        let unplaced = Self.episode("Q3003", "A Night Out")
        let sofaTwo = Self.episode("Q3004", "Behind the Sofa: The End of the World")
        let trailer = Self.episode("Q3005", "Series 1 Trailer")
        var wikidata = FakeWikidata()
        wikidata.series["Q900"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q900", title: "Doctor Who", refs: [ExternalRef(provider: .tmdb, value: "900")]),
            seasons: [],
            specials: [christmas, sofaOne, unplaced, sofaTwo, trailer]
        )
        wikidata.add(Self.season("Q51", 1, "Series 1", [first, second], tmdb: 51), to: "Q900")

        guard
            var tree = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q900"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb
                )
            )
        else {
            Issue.record("the series is drafted")
            return
        }
        #expect(
            tree.containers.map(\.type) == [.series, .season, .episode, .episode],
            "TMDb's season 0 is not a season"
        )
        let drafted = try #require(tree.containers.first { $0.type == .season })
        #expect(drafted.outline == "Rose meets the Doctor.")
        #expect(tree.specials.map(\.id) == ["Q3001", "Q3002", "Q3003", "Q3004", "Q3005"])
        #expect(tree.unassigned.count == 5)
        let season = drafted.id.value

        var suggestions = try await console.suggest(for: tree, of: home, from: database)
        #expect(suggestions["Q3001"]?.placement == .entry(in: season, sequence: "episodes", position: 1))
        #expect(suggestions["Q3001"]?.reason == "it aired between Rose and The End of the World")
        #expect(
            suggestions["Q3005"]
                == AdminConsole.SpecialSuggestion(placement: .declined, reason: "its title says it is a trailer")
        )
        #expect(suggestions["Q3002"] == nil && suggestions["Q3003"] == nil)

        tree.place("Q3001", suggestions["Q3001"]?.placement)
        var sofa = Container(
            id: try await database.provisionalID(),
            type: .series,
            title: Title("Behind the Sofa")!,
            listed: false
        )
        sofa.sequences = [Sequence(id: "episodes", items: [])]
        tree.place("Q3002", .breakout(sofa.id.value, from: season, asExtra: true), breakout: sofa)
        tree.place("Q3004", .breakout(sofa.id.value, from: season, asExtra: true))
        tree.place("Q3005", .declined)
        suggestions = try await console.suggest(for: tree, of: home, from: database)
        #expect(suggestions["Q3003"]?.placement == .breakout(sofa.id.value, from: season, asExtra: true))
        #expect(suggestions["Q3003"]?.reason == "the specials either side of it are in Behind the Sofa")
        #expect(tree.making.described.first == "make Behind the Sofa, a series of its own, at the top of the library")

        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        #expect(try await walking.make(tree).refusal == nil, "the series is made with its placed specials")
        let madeSofa = try #require(held.container(sofa.id))
        #expect(!madeSofa.listed)
        #expect(madeSofa.sequences.flatMap(\.items).map(\.externalRefs) == [[sofaOne.item], [sofaTwo.item]])
        let madeSeason = try #require(held.container(ContainerID(season)!))
        #expect(
            Self.ids(madeSeason.sequences.flatMap(\.items), in: held.container) == [
                [first.item], [christmas.item], [second.item],
            ]
        )
        #expect(madeSeason.extras.compactMap(\.reference).map(\.container) == [sofa.id, sofa.id])
        let series = try #require(held.sidecar(ContainerID(tree.top)!))
        #expect(series.declined == [trailer.item])
        let everything = held.sidecars.withLock { Array($0.values) }.map { String(decoding: $0, as: UTF8.self) }
        #expect(!everything.contains { $0.contains(#"value="Q3003""#) }, "the unassigned special is not made")
    }

    /// A special carrying an IMDb id another library's film carries is suggested as the film's
    /// duplicate; taken, the film's item carries the special's Wikidata id and the series refers to it.
    @Test func aSpecialIsSuggestedAsAMoviesDuplicate() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = HeldLibrary()
        var day = Container(
            id: ContainerID("0000000000000081")!,
            type: .movie,
            title: Title("The Day of the Doctor")!,
            externalRefs: [ExternalRef(provider: .imdb, value: "tt2779318")]
        )
        day.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie))])]
        held.file(Sidecar(container: day), in: "films")
        let (console, home) = try await Self.smddbConsole(held)
        var special = Self.episode("Q5000", "The Day of the Doctor", aired: "2013-11-23")
        special.refs.append(ExternalRef(provider: .imdb, value: "tt2779318"))
        let wikidata = FakeWikidata(
            series: [
                "Q901": Wikidata.Series(
                    work: Wikidata.Work(id: "Q901", title: "Doctor Who"),
                    seasons: [],
                    specials: [special]
                )
            ]
        )

        guard
            var tree = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q901"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: nil
                )
            )
        else {
            Issue.record("the series is drafted")
            return
        }
        let suggestions = try await console.suggest(for: tree, of: home, from: database)
        let suggestion = try #require(suggestions["Q5000"])
        #expect(
            suggestion.placement
                == .duplicate(home: day.id.value, item: "feature", library: "films", from: tree.top, asExtra: false)
        )
        #expect(suggestion.reason == "its IMDb id is The Day of the Doctor's, which films holds")
        tree.place("Q5000", suggestion.placement)
        #expect(tree.making.described.last == "add the special's id to feature of \(day.id) in films")
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: nil)
        #expect(try await walking.make(tree).refusal == nil, "the series is made")
        let film = try #require(held.container(day.id))
        #expect(film.sequences[0].items[0].externalRefs.contains(special.item), "the home carries both ids")
        let series = try #require(held.container(ContainerID(tree.top)!))
        #expect(
            series.sequences.flatMap(\.items).compactMap(\.reference) == [
                EntryRef(container: day.id, item: ItemID("feature")!)
            ]
        )
    }

    /// An attributed outline keeps its attribution through a rewording, loses it with the outline, and
    /// loses it alone when the operator says the text is their own; smddb's record taken in is smddb's.
    @Test func anAttributedOutlineIsKeptThroughAnEdit() async throws {
        let outlined = Container(
            id: ContainerID("0000000000000091")!,
            type: .movie,
            title: Title("Alien")!,
            outline: "In space no one can hear you scream."
        )
        let attribution = Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)
        let held = HeldLibrary()
        held.file(Sidecar(container: outlined, attributions: [attribution]), in: "tv")
        let (console, home) = try await Self.smddbConsole(held)

        let opened = try await console.open(container: outlined.id.value, in: "tv", of: home)
        var draft = try ContainerDraft.change(opened.container, sidecar: opened.sidecar)
        #expect(draft.attributions == [attribution] && !draft.isChanged)
        var reworded = outlined
        reworded.outline = "No one can hear you scream in space."
        draft.set(reworded)
        #expect(draft.attributions == [attribution], "a rewording is still derived from it")
        guard case .stored = try await console.store(draft, of: home) else {
            Issue.record("the rewording is stored")
            return
        }
        #expect(held.sidecar(outlined.id)?.container.outline == reworded.outline)
        #expect(held.sidecar(outlined.id)?.attributions == [attribution])

        let again = try await console.open(container: outlined.id.value, in: "tv", of: home)
        var own = try ContainerDraft.change(again.container, sidecar: again.sidecar)
        own.removeAttribution(of: .outline)
        #expect(own.isChanged, "an attribution removed is a change")
        guard case .stored = try await console.store(own, of: home) else {
            Issue.record("the attribution's removal is stored")
            return
        }
        #expect(held.sidecar(outlined.id)?.attributions.isEmpty == true)
        #expect(held.sidecar(outlined.id)?.container.outline == reworded.outline)

        var gone = draft
        var bare = reworded
        bare.outline = nil
        gone.set(bare)
        #expect(gone.attributions.isEmpty, "the outline gone takes its attribution")
        var fromSmddb = draft
        var record = reworded
        record.outline = "smddb's own words"
        record.year = 1975
        fromSmddb.take(record)
        #expect(fromSmddb.value?.year == 1975, "smddb's own fields are taken")
        #expect(fromSmddb.value?.outline == reworded.outline, "and not its outline, over one it never takes")
        #expect(fromSmddb.attributions == [attribution])
        var free = draft
        free.attributions = [Attribution(subject: .outline, provider: .wikidata, value: "Q1", read: .today)]
        free.take(record)
        #expect(free.value?.outline == "smddb's own words", "a CC0 provider's is smddb's to replace")
        #expect(free.attributions.isEmpty, "and smddb's text is not Wikidata's")
        var sameText = draft
        sameText.take(reworded)
        #expect(sameText.attributions == [attribution])
    }

    /// A contribution takes smddb's value, or none, for each field the library attributes, and says which.
    @Test func anAttributedFieldIsLeftOutOfAContribution() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let attribution = Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)
        let alien = Container(
            id: ContainerID("0000000000000092")!,
            type: .movie,
            title: Title("Alien")!,
            outline: "In space no one can hear you scream."
        )
        let held = HeldLibrary()
        held.file(Sidecar(container: alien, attributions: [attribution]), in: "tv")
        let (console, home) = try await Self.smddbConsole(held)

        let plan = try await console.planExport(alien.id.value, in: "tv", of: home, to: database)
        #expect(plan.root.leftOut == [attribution])
        #expect(plan.root.container.outline == nil)
        _ = try await console.export(plan, choosing: [], to: database)
        #expect(try await database.container(alien.id)?.outline == nil, "the clone's file has no outline")

        var record = alien
        record.outline = "smddb's own words"
        try await database.save(record)
        let over = try await console.planExport(alien.id.value, in: "tv", of: home, to: database)
        #expect(over.root.container.outline == "smddb's own words")
        #expect(
            !over.root.difference.contains { $0.kind != .same && $0.text.contains("outline") },
            "no change to the outline"
        )
    }

    /// A collection is drafted with a container for each of its films; a film in a collection the
    /// library holds is filed beneath it.
    @Test func aCollectionIsDraftedAndAFilmFiledBeneathTheOneHeld() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let alienCollection = Container(
            id: ContainerID("00000000000000a1")!,
            type: .collection,
            title: Title("Alien Collection")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q8091")]
        )
        let held = HeldLibrary([alienCollection])
        let (console, home) = try await Self.smddbConsole(held)
        var alien = Self.alienWork
        alien.partOf = ["Q9000", "Q8091"]
        let aliens = Wikidata.Work(id: "Q104814", title: "Aliens", year: 1986)
        let quadrilogyWork = Wikidata.Work(
            id: "Q9000",
            title: "Quadrilogy",
            refs: [ExternalRef(provider: .tmdb, value: "9000")]
        )
        let wikidata = FakeWikidata(
            films: ["Q103569": alien],
            collections: ["Q9000": Wikidata.Collection(work: quadrilogyWork, films: [alien, aliens])]
        )
        var tmdb = FakeTMDb(movies: [348: Self.alienRecord])
        tmdb.collections[9000] = TMDb.Collection(id: 9000, name: "Quadrilogy", overview: "Ripley, four times.")

        guard
            let quadrilogy = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.collection, "Q9000"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb
                )
            )
        else {
            Issue.record("a collection no library holds is drafted")
            return
        }
        #expect(quadrilogy.containers.map(\.type) == [.collection, .movie, .movie])
        let top = try #require(quadrilogy.container(quadrilogy.top))
        #expect(top.childContainerIDs == quadrilogy.containers.dropFirst().map(\.id), "each film in its order")
        #expect(
            quadrilogy.attributions[quadrilogy.top] == [
                Attribution(subject: .outline, provider: .tmdb, value: "9000", read: .today)
            ]
        )
        #expect(quadrilogy.containers.last?.outline == nil, "a film with no TMDb id has no outline")
        #expect(quadrilogy.making.described == ["make Quadrilogy and the 2 beneath it"])

        guard
            let film = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.film, "Q103569"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb
                )
            )
        else {
            Issue.record("the film is drafted")
            return
        }
        #expect(film.creating.parent == alienCollection.id.value, "beneath the collection the library holds")
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        #expect(try await walking.make(film).refusal == nil, "the film is made beneath the collection")
        #expect(held.container(alienCollection.id)?.childContainerIDs == [ContainerID(film.top)!])
    }

    /// Series 1 of Doctor Who as Wikidata states it, each episode with TMDb's id for it but the third,
    /// and the first with its cast and crew; and TMDb's season, with an overview of the first episode
    /// alone.
    private static func seriesOne() -> (FakeWikidata, FakeTMDb, [Wikidata.Work]) {
        var rose = Self.episode("Q6101", "Rose", aired: "2005-03-26", tmdb: 61001)
        rose.directors = [
            Wikidata.Credit(person: "Q6110", name: "Keith Boak", refs: [ExternalRef(provider: .tmdb, value: "6110")])
        ]
        rose.screenwriters = [Wikidata.Credit(person: "Q6111", name: "Russell T Davies")]
        rose.cast = [Wikidata.Credit(person: "Q6112", name: "Billie Piper", character: "Rose Tyler")]
        let world = Self.episode("Q6102", "The End of the World", aired: "2005-04-02", tmdb: 61002)
        let unquiet = Self.episode("Q6103", "The Unquiet Dead", aired: "2005-04-09")
        var wikidata = FakeWikidata()
        wikidata.series["Q906"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q906", title: "Doctor Who", refs: [ExternalRef(provider: .tmdb, value: "906")]),
            seasons: []
        )
        wikidata.add(Self.season("Q6100", 1, "Series 1", [rose, world, unquiet], tmdb: 9061), to: "Q906")
        var tmdb = FakeTMDb()
        tmdb.add(season: 9061, number: 1, episodes: [61001: "Rose meets the Doctor."], of: 906)
        return (wikidata, tmdb, [rose, world, unquiet])
    }

    /// Wikidata lists a person once for each job and each character: drafted, they are one participant
    /// holding each, in the order Wikidata credits them, directing before writing.
    @Test func aPersonIsDraftedOnceWithEachOfTheirRoles() {
        let wikidataID = { (id: String) in ExternalRef(provider: .wikidata, value: id) }
        let matt = Wikidata.Credit(person: "Q28830394", name: "Matt Duffer")
        let levy = Wikidata.Credit(person: "Q323076", name: "Shawn Levy")
        var bridge = Self.episode("Q137049733", "Chapter Seven: The Bridge", aired: "2025-12-25")
        bridge.directors = [matt, levy]
        bridge.screenwriters = [matt]
        bridge.cast = [
            Wikidata.Credit(person: "Q1", name: "Jamie Campbell Bower", character: "Henry Creel"),
            Wikidata.Credit(person: "Q1", name: "Jamie Campbell Bower", character: "Vecna"),
            Wikidata.Credit(person: "Q2", name: "Millie Bobby Brown"),
        ]
        #expect(
            AdminConsole.crew(of: bridge) == [
                Participant(
                    name: "Matt Duffer",
                    roles: ["Director", "Writer"],
                    externalRefs: [wikidataID("Q28830394")]
                ),
                Participant(name: "Shawn Levy", roles: ["Director"], externalRefs: [wikidataID("Q323076")]),
            ]
        )
        #expect(
            AdminConsole.cast(of: bridge) == [
                Participant(
                    name: "Jamie Campbell Bower",
                    roles: ["Henry Creel", "Vecna"],
                    externalRefs: [wikidataID("Q1")]
                ),
                Participant(name: "Millie Bobby Brown", externalRefs: [wikidataID("Q2")]),
            ]
        )
    }

    /// A season drafted from Wikidata holds each of its episodes as a container of its own, in Wikidata's
    /// order, holding its feature: its title, first date, cast and crew Wikidata's, each person known by
    /// their Wikidata id, and its outline TMDb's overview of it in its season, attributed to the episode's
    /// TMDb id. Each is a new stop of a walk from the draft, made with what its stop keeps, its title
    /// whatever is left out.
    @Test func aSeasonsEpisodesAreDraftedAsContainers() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = HeldLibrary()
        let (console, home) = try await Self.smddbConsole(held)
        let (wikidata, tmdb, read) = Self.seriesOne()
        guard
            let tree = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q906"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb
                )
            )
        else {
            Issue.record("the series is drafted")
            return
        }
        let season = try #require(tree.containers.first { $0.type == .season })
        let episodes = season.childContainerIDs.compactMap { tree.container($0.value) }
        #expect(episodes.map(\.type) == [.episode, .episode, .episode])
        #expect(episodes.map(\.title.rawValue) == read.map(\.title), "in Wikidata's order")
        #expect(episodes.map(\.premiered) == read.map(\.premiered))
        #expect(episodes.map(\.externalRefs) == read.map { Special(episode: $0).refs })
        #expect(
            episodes.allSatisfy { $0.year == nil && $0.sequences.flatMap(\.items).map(\.id?.value) == ["episode"] },
            "each holding its episode"
        )
        let rose = episodes[0]
        let wikidataID = { (id: String) in ExternalRef(provider: .wikidata, value: id) }
        #expect(
            rose.cast == [Participant(name: "Billie Piper", roles: ["Rose Tyler"], externalRefs: [wikidataID("Q6112")])]
        )
        #expect(
            rose.crew == [
                Participant(
                    name: "Keith Boak",
                    roles: ["Director"],
                    externalRefs: [wikidataID("Q6110"), ExternalRef(provider: .tmdb, value: "6110")]
                ),
                Participant(name: "Russell T Davies", roles: ["Writer"], externalRefs: [wikidataID("Q6111")]),
            ],
            "its directors, then its writers"
        )
        #expect(rose.outline == "Rose meets the Doctor.")
        #expect(
            tree.attributions[rose.id.value]
                == [Attribution(subject: .outline, provider: .tmdb, value: "61001", read: .today)],
            "credited to TMDb's episode"
        )
        #expect(episodes[1].outline == nil && tree.attributions[episodes[1].id.value] == nil, "TMDb has none of it")
        #expect(episodes[2].outline == nil, "no TMDb id, so read without one")

        var walk = ReviewWalk(drafting: tree)
        #expect(
            walk.offered(rose.id.value).map(\.id)
                == ["outline", "premiered", "cast", "crew", "ref::wikidata:Q6101", "ref::tmdb:61001"]
        )
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        while let next = walk.next {
            var chosen = walk.stops[next]?.chosen ?? []
            if next == rose.id.value { chosen.subtract(["outline", "premiered", "cast"]) }
            try await walking.confirm(next, choosing: chosen, in: &walk)
        }
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(held.container(season.id)?.childContainerIDs == episodes.map(\.id))
        let madeRose = try #require(held.sidecar(rose.id))
        #expect(madeRose.container.title == rose.title, "made with its title whatever is left out")
        #expect(madeRose.container.premiered == nil && madeRose.container.cast.isEmpty)
        #expect(madeRose.container.outline == nil && madeRose.attributions.isEmpty)
        #expect(madeRose.container.crew == rose.crew, "what was kept")
        let madeWorld = try #require(held.container(episodes[1].id))
        #expect(madeWorld.premiered == read[1].premiered && madeWorld.externalRefs == episodes[1].externalRefs)
    }

    /// An episode's `thumb` is offered from TMDb's stills of it, the one its season gives it first, and
    /// credited to TMDb's episode: at a drafted episode's new stop, put once it is made, and at a held
    /// episode's stop when its folder has no thumb. An episode TMDb holds no still of is offered none.
    @Test func anEpisodesStillsAreOfferedAsItsThumb() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (wikidata, tmdb, _) = Self.seriesOne()
        tmdb.add(
            season: 9061,
            number: 1,
            episodes: [61001: "Rose meets the Doctor."],
            stills: [
                61001: TMDb.EpisodeStills(series: 906, season: 1, episode: 1, still: "/rose.jpg"),
                61002: TMDb.EpisodeStills(series: 906, season: 1, episode: 2),
            ],
            of: 906
        )
        tmdb.episodeImages["906/1/1"] = TMDb.Images(
            stills: ["/tardis.jpg", "/rose.jpg"],
            sizes: ["/tardis.jpg": TMDb.Size(width: 1920, height: 1080)]
        )
        let thumb = ReviewWalk.Difference.artwork(
            kind: "thumb",
            path: "/rose.jpg",
            record: TMDb.Record(.episode, 61001),
            offered: ["/rose.jpg", "/tardis.jpg"]
        )

        let drafting = HeldLibrary()
        let (console, home) = try await Self.smddbConsole(drafting)
        let tree = try #require(
            Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q906"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb
                )
            )
        )
        let season = try #require(tree.containers.first { $0.type == .season })
        let episodes = season.childContainerIDs.map(\.value)
        var walk = ReviewWalk(drafting: tree)
        #expect(walk.offered(episodes[0]).filter { $0.id.hasPrefix("artwork:") } == [thumb])
        #expect(walk.size(of: "/tardis.jpg", at: episodes[0]) == TMDb.Size(width: 1920, height: 1080))
        #expect(ReviewWalk.tmdbDefaultFields.contains("artwork:thumb"), "which this Mac's settings may leave unticked")
        #expect(walk.offered(episodes[1]).filter { $0.id.hasPrefix("artwork:") }.isEmpty, "TMDb holds no still of it")
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        while let next = walk.next {
            let chosen = walk.stops[next]?.chosen ?? []
            if next == episodes[0] { #expect(chosen.contains("artwork:thumb"), "ticked to begin with") }
            try await walking.confirm(next, choosing: chosen, in: &walk)
        }
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(
            drafting.sidecar(try #require(ContainerID(episodes[0])))?.attributions.contains(
                Attribution(subject: .artwork("thumb"), provider: .tmdb, value: "61001", read: .today)
            ) == true
        )

        var rose = Container(
            id: ContainerID("00000000000006e1")!,
            type: .episode,
            title: Title("Rose")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q6101")]
        )
        rose.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])]
        var heldSeason = Container(
            id: ContainerID("00000000000006c1")!,
            type: .season,
            title: Title("Series 1")!,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q6100"), ExternalRef(provider: .tmdb, value: "9061"),
            ]
        )
        heldSeason.sequences = [
            Sequence(id: "episodes", items: [.child(Entry.Child(id: ItemID("rose")!, container: rose.id))])
        ]
        var series = Container(
            id: ContainerID("00000000000006a1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q906"), ExternalRef(provider: .tmdb, value: "906")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s1")!, container: heldSeason.id))])
        ]
        let held = HeldLibrary([series, heldSeason, rose])
        let (heldConsole, heldHome) = try await Self.smddbConsole(held)
        func artwork() async throws -> [ReviewWalk.Difference] {
            try await heldConsole.compare(
                rose.id.value,
                in: "tv",
                of: heldHome,
                from: database,
                wikidata: wikidata,
                tmdb: tmdb
            )
            .differences.filter { $0.id.hasPrefix("artwork:") }
        }
        #expect(try await artwork() == [thumb], "a held episode's folder with no thumb")
        let read = try await heldConsole.compare(
            rose.id.value,
            in: "tv",
            of: heldHome,
            from: database,
            wikidata: wikidata,
            tmdb: tmdb
        )
        #expect(read.imageSizes == ["/tardis.jpg": TMDb.Size(width: 1920, height: 1080)])
        held.artwork.withLock { $0[rose.id.value] = ["thumb"] }
        #expect(try await artwork().isEmpty, "its folder holds one")
    }

    /// A held episode is read against Wikidata's item for it and its outline against TMDb's overview of
    /// it in its season: each of its title, first date, cast, and directors and writers that Wikidata has
    /// and it lacks or holds otherwise is offered, crew of another job kept, and an episode carrying no
    /// Wikidata id is read as the one of its season carrying another id it carries. With no TMDb token,
    /// every fact is still offered.
    @Test func aHeldEpisodeIsOfferedEachFieldItsProviderHas() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (wikidata, tmdb, read) = Self.seriesOne()
        var rose = Container(
            id: ContainerID("00000000000006e1")!,
            type: .episode,
            title: Title("Episode 1")!,
            externalRefs: [read[0].item]
        )
        rose.crew = [
            Participant(name: "Phil Collinson", roles: ["Producer"]),
            Participant(
                name: "Russell T Davies",
                roles: ["Producer", "Writer"],
                externalRefs: [ExternalRef(provider: .wikidata, value: "Q6111")]
            ),
        ]
        rose.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])]
        var world = Container(
            id: ContainerID("00000000000006e2")!,
            type: .episode,
            title: Title("The End of the World")!,
            externalRefs: [ExternalRef(provider: .tmdb, value: "61002")]
        )
        world.sequences = rose.sequences
        var lost = Container(
            id: ContainerID("00000000000006e8")!,
            type: .episode,
            title: Title("Lost")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q6199")]
        )
        lost.sequences = rose.sequences
        var stray = Container(
            id: ContainerID("00000000000006e9")!,
            type: .episode,
            title: Title("Stray")!,
            externalRefs: [ExternalRef(provider: .imdb, value: "tt9999999")]
        )
        stray.sequences = rose.sequences
        var season = Container(
            id: ContainerID("00000000000006c1")!,
            type: .season,
            title: Title("Series 1")!,
            year: 2005,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q6100"), ExternalRef(provider: .tmdb, value: "9061"),
            ]
        )
        season.sequences = [
            Sequence(
                id: "episodes",
                items: [
                    .child(Entry.Child(id: ItemID("rose")!, container: rose.id)),
                    .child(Entry.Child(id: ItemID("world")!, container: world.id)),
                    .child(Entry.Child(id: ItemID("lost")!, container: lost.id)),
                    .child(Entry.Child(id: ItemID("stray")!, container: stray.id)),
                ]
            )
        ]
        var series = Container(
            id: ContainerID("00000000000006a1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q906"), ExternalRef(provider: .tmdb, value: "906")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s1")!, container: season.id))])
        ]
        let held = HeldLibrary([series, season, rose, world, lost, stray])
        let (console, home) = try await Self.smddbConsole(held)
        func compare(_ id: ContainerID, tmdb: (any TMDbSource)?) async throws -> ReviewWalk.Comparison {
            try await console.compare(id.value, in: "tv", of: home, from: database, wikidata: wikidata, tmdb: tmdb)
        }

        let compared = try await compare(rose.id, tmdb: tmdb)
        #expect(compared.reading == "Wikidata's item Q6101")
        let crew = AdminConsole.crew(of: read[0]).map(ReviewWalk.Person.init)
        #expect(
            compared.differences == [
                .title("Rose"), .reference(item: nil, ExternalRef(provider: .tmdb, value: "61001")),
                .premiered(read[0].premiered!), .cast(AdminConsole.cast(of: read[0]).map(ReviewWalk.Person.init)),
                .crew(crew), .outline("Rose meets the Doctor.", record: "61001"),
            ]
        )
        let factsAlone = try await compare(rose.id, tmdb: nil)
        #expect(factsAlone.differences == Array(compared.differences.dropLast()), "every fact, and no content")
        #expect(factsAlone.noContent == TMDb.Unavailable.noToken.reason)
        var down = tmdb
        down.unreachable = true
        let unanswered = try await compare(rose.id, tmdb: down)
        #expect(unanswered.differences == factsAlone.differences, "every fact, and no content")
        #expect(unanswered.noContent == TMDb.Unavailable.answered(503).reason)
        await #expect(throws: Wikidata.Unavailable.self, "its own id not Wikidata's") {
            try await compare(lost.id, tmdb: tmdb)
        }
        await #expect(throws: AdminConsole.NoReading.self, "no id of its season's episodes") {
            try await compare(stray.id, tmdb: tmdb)
        }

        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        let walk = try await walking.walk(
            rose.id.value,
            choosing: Set(compared.differences.map(\.id)).subtracting(["cast"])
        )
        let plan = try walk.plan()
        let edit = try #require(Self.edit(of: rose.id.value, in: plan))
        #expect(
            plan.steps.map(\.described) == [
                "edit Episode 1: its title, its outline, its first date, its crew, 1 reference"
            ]
        )
        let taken = try #require(edit.value)
        #expect(taken.title == Title("Rose")! && taken.premiered == read[0].premiered && taken.cast.isEmpty)
        #expect(
            taken.crew == [
                Participant(
                    name: "Keith Boak",
                    roles: ["Director"],
                    externalRefs: [
                        ExternalRef(provider: .wikidata, value: "Q6110"), ExternalRef(provider: .tmdb, value: "6110"),
                    ]
                ),
                Participant(
                    name: "Russell T Davies",
                    roles: ["Writer", "Producer"],
                    externalRefs: [ExternalRef(provider: .wikidata, value: "Q6111")]
                ),
                Participant(name: "Phil Collinson", roles: ["Producer"]),
            ],
            "Wikidata's directors and writers, a writer who also produced keeping that job, and the producer after them"
        )
        #expect(edit.attributions == [Attribution(subject: .outline, provider: .tmdb, value: "61001", read: .today)])
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(held.container(rose.id)?.premiered == read[0].premiered)
        #expect(held.sidecar(rose.id)?.attributions == edit.attributions)
        #expect(
            try await !compare(rose.id, tmdb: tmdb).differences.contains { $0.id == "crew" },
            "a crew whose directors and writers are Wikidata's offers nothing, whatever else its members do"
        )

        let matched = try await compare(world.id, tmdb: tmdb)
        #expect(matched.reading == "through Series 1, Wikidata's item Q6100")
        #expect(
            matched.differences == [.reference(item: nil, read[1].item), .premiered(read[1].premiered!)],
            "Wikidata's id offered, and TMDb having no overview of it, no outline"
        )
    }

    /// Doctor Who's first series as a library holds it: the series and its season, carrying Wikidata's
    /// and TMDb's ids, and the season's first and third episodes, each carrying Wikidata's id and nothing
    /// else, so neither has its first date; its second is missing.
    private static func heldSeriesOne(
        _ read: [Wikidata.Work]
    ) -> (series: Container, season: Container, episodes: [Container]) {
        let episodes = [("00000000000006e1", read[0]), ("00000000000006e3", read[2])].map { id, work in
            var episode = Container(
                id: ContainerID(id)!,
                type: .episode,
                title: Title(work.title)!,
                externalRefs: [work.item]
            )
            episode.sequences = [
                Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])
            ]
            return episode
        }
        var season = Container(
            id: ContainerID("00000000000006c1")!,
            type: .season,
            title: Title("Series 1")!,
            year: 2005,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q6100"), ExternalRef(provider: .tmdb, value: "9061"),
            ]
        )
        season.sequences = [
            Sequence(
                id: "episodes",
                items: episodes.map {
                    .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                }
            )
        ]
        var series = Container(
            id: ContainerID("00000000000006a1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q906"), ExternalRef(provider: .tmdb, value: "906")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s1")!, container: season.id))])
        ]
        return (series, season, episodes)
    }

    /// A missing season chosen at a held series, and its new stop confirmed with everything beneath:
    /// each of its episodes is confirmed and marked confirmed from above, and storing the walk makes the
    /// season, then each episode with its title, first date, cast and crew, and its outline TMDb's.
    @Test func aNewSeasonConfirmedWithEverythingBeneath() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (wikidata, tmdb, read) = Self.seriesOne()
        tmdb.add(
            season: 9061,
            number: 1,
            episodes: [61001: "Rose meets the Doctor.", 61002: "The Earth ends."],
            of: 906
        )
        var (series, _, _) = Self.heldSeriesOne(read)
        series.sequences = [Sequence(id: "seasons", items: [])]
        let held = HeldLibrary([series])
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q6100"])
        let season = try #require(walk.stops[series.id.value]?.children.first)
        #expect(try await walking.confirmBeneath(season, in: &walk).isEmpty)
        let episodes = walk.stops[season]?.children ?? []
        #expect(episodes.count == 3 && walk.next == nil, "every stop confirmed")
        #expect(episodes.allSatisfy(walk.confirmedFromAbove) && !walk.confirmedFromAbove(season))
        walk.opened(episodes[0])
        #expect(!walk.confirmedFromAbove(episodes[0]), "no longer, once opened")

        #expect(
            try walk.plan().steps.map(\.id) == ["edit:\(series.id)", "create:\(season)"],
            "the season made with its episodes beneath it, in the one draft"
        )
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        let made1 = try #require(held.sidecar(ContainerID(episodes[0])!))
        #expect(made1.container.title.rawValue == "Rose" && made1.container.premiered == read[0].premiered)
        #expect(made1.container.cast == AdminConsole.cast(of: read[0]))
        #expect(made1.container.crew == AdminConsole.crew(of: read[0]))
        #expect(made1.container.outline == "Rose meets the Doctor.")
        #expect(made1.attributions == [Attribution(subject: .outline, provider: .tmdb, value: "61001", read: .today)])
        #expect(held.container(ContainerID(episodes[1])!)?.outline == "The Earth ends.")
        #expect(held.container(ContainerID(season)!)?.childContainerIDs.map(\.value) == episodes)
    }

    /// A held season with nothing ticked, at it or at any of its episodes, confirmed with everything
    /// beneath: each episode is confirmed with nothing taken, and storing the walk stores nothing for them.
    /// One that cannot be read is left pending with why, and the rest confirmed.
    @Test func aHeldSeasonConfirmedWithNothingTickedStoresNothing() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (wikidata, tmdb, read) = Self.seriesOne()
        let (series, season, episodes) = Self.heldSeriesOne(read)
        var stray = Container(
            id: ContainerID("00000000000006e9")!,
            type: .episode,
            title: Title("Stray")!,
            externalRefs: [ExternalRef(provider: .imdb, value: "tt9999999")]
        )
        stray.sequences = episodes[0].sequences
        var holding = season
        holding.sequences[0].items.append(.child(Entry.Child(id: ItemID("stray")!, container: stray.id)))
        let held = HeldLibrary([series, holding, stray] + episodes)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)

        var walk = try await console.startWalk(at: season.id.value, in: "tv", of: home)
        try await walking.read(season.id.value, in: &walk)
        let unread = try await walking.confirmBeneath(season.id.value, in: &walk)
        #expect(Array(unread.keys) == [stray.id.value] && unread.values.first is AdminConsole.NoReading)
        #expect(walk.stops[stray.id.value]?.taken == nil, "left pending")
        for episode in episodes {
            #expect(walk.stops[episode.id.value]?.taken == [] && walk.confirmedFromAbove(episode.id.value))
        }
        #expect(walk.stops[season.id.value]?.taken == [] && walk.stops[episodes[0].id.value]?.comparison != nil)
        #expect(try walk.plan().steps.isEmpty, "nothing to store")
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(held.container(episodes[0].id) == episodes[0])
    }

    /// One episode's first date ticked at its own stop, then its held season confirmed with everything
    /// beneath: storing sets that episode's first date, and leaves the other's as the library held it.
    @Test func anEpisodesOwnTicksStandBeneathItsSeason() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (wikidata, tmdb, read) = Self.seriesOne()
        let (series, season, episodes) = Self.heldSeriesOne(read)
        let held = HeldLibrary([series, season] + episodes)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        let (rose, unquiet) = (episodes[0].id, episodes[1].id)

        var walk = try await walking.walk(season.id.value)
        try await walking.confirm(season.id.value, choosing: [], in: &walk)
        try await walking.read(rose.value, in: &walk)
        walk.opened(rose.value)
        walk.choose("premiered", true, at: rose.value)
        #expect(try await walking.confirmBeneath(season.id.value, in: &walk).isEmpty)
        #expect(walk.next == nil)
        #expect(!walk.confirmedFromAbove(rose.value) && walk.confirmedFromAbove(unquiet.value), "opened, so not")
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(held.container(rose)?.premiered == read[0].premiered)
        #expect(held.container(unquiet)?.premiered == nil, "nothing ticked there, as the library held it")
    }

    /// A special placed as a version of an episode, at the episode's stop or at its season's, is an
    /// alternative of the episode's container: storing adds to it a sequence holding the special and an
    /// alternative naming it, and the season's sequences are unchanged.
    @Test func aSpecialAsAVersionIsAnAlternativeOfTheEpisode() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (wikidata, tmdb, read) = Self.seriesOne()
        let edition = Self.episode("Q6190", "Rose: Special Edition")
        let colour = Self.episode("Q6191", "Rose: Recoloured")
        wikidata.series["Q906"]?.specials = [edition, colour]
        let (series, season, episodes) = Self.heldSeriesOne(read)
        let held = HeldLibrary([series, season] + episodes)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        let rose = episodes[0].id.value

        var walk = try await walking.walk(series.id.value)
        #expect(Set(walk.unassigned.map(\.id)) == [edition.id, colour.id])
        try await walking.confirm(season.id.value, in: &walk)
        try await walking.read(rose, in: &walk)
        walk.place(edition.id, .version(of: rose, item: "feature", title: "Special edition"))
        walk.place(colour.id, .version(of: season.id.value, item: "rose", title: "Recoloured"))
        #expect(walk.placements[colour.id]?.container == rose, "the episode's, not the season's")
        try await walking.confirm(season.id.value, in: &walk)
        try await walking.confirm(rose, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)

        let made = try #require(held.container(episodes[0].id))
        #expect(made.sequences.map(\.id) == ["main", "special-edition", "recoloured"])
        #expect(made.sequences[0] == episodes[0].sequences[0], "its feature as it was")
        #expect(made.sequences[1].items.map(\.externalRefs) == [[edition.item]])
        #expect(made.sequences[2].items.map(\.externalRefs) == [[colour.item]])
        #expect(made.alternatives.map(\.title) == ["Special edition", "Recoloured"])
        #expect(held.container(season.id)?.sequences == season.sequences, "the season's unchanged")
    }

    /// A special placed among a held season's episode containers is an episode container of its own
    /// where it was placed, drafted as an episode is, made after the season's edit.
    @Test func aSpecialAmongASeasonsEpisodesIsAnEpisodeContainer() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (wikidata, tmdb, read) = Self.seriesOne()
        var special = Self.episode("Q6195", "Children in Need", aired: "2005-11-18")
        special.cast = [Wikidata.Credit(person: "Q6112", name: "Billie Piper", character: "Rose Tyler")]
        wikidata.series["Q906"]?.specials = [special]
        let (series, season, episodes) = Self.heldSeriesOne(read)
        let held = HeldLibrary([series, season] + episodes)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)

        var walk = try await walking.walk(series.id.value)
        try await walking.read(season.id.value, in: &walk)
        walk.place(special.id, .entry(in: season.id.value, position: 1))
        try await walking.confirm(season.id.value, in: &walk)
        let id = Special(episode: special).containerID
        #expect(walk.stops[season.id.value]?.children == [episodes[0].id, id, episodes[1].id].map(\.value))
        #expect(try walk.plan().steps.isEmpty, "a new stop, which makes nothing until it is confirmed")
        try await walking.confirm(id.value, choosing: walk.stops[id.value]?.chosen ?? [], in: &walk)
        #expect(try walk.plan().steps.map(\.id) == ["edit:\(season.id)", "create:\(id)"])
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)

        let items = try #require(held.container(season.id)?.sequences[0].items)
        #expect(items.map(\.childContainer) == [episodes[0].id, id, episodes[1].id], "where it was placed")
        let made = try #require(held.container(id))
        #expect(made.type == .episode && made.title.rawValue == "Children in Need")
        #expect(made.premiered == special.premiered && made.cast == AdminConsole.cast(of: special))
        #expect(made.externalRefs == Special(episode: special).refs)
        #expect(made.sequences.flatMap(\.items).map(\.id?.value) == ["episode"], "holding its episode")
    }

    /// A series Wikidata gives no season, its episodes its specials, holds each placed in it as an episode
    /// container of its own: a new stop once the series is confirmed, as its children list them, made
    /// as that stop leaves it and not before it is confirmed, and gone when the special is taken back.
    @Test func aSeasonlessSeriesSpecialsPlacedInItAreStopsOfTheWalk() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let parts = (1...4).map { Self.episode("Q620\($0)", "Part \($0)", aired: "2022-05-2\($0)") }
        let ids = parts.map { Special(episode: $0).containerID.value }
        var wikidata = FakeWikidata()
        wikidata.series["Q620"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q620", title: "Obi-Wan Kenobi", year: 2022),
            seasons: [],
            specials: parts
        )
        let held = HeldLibrary([])
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: nil)
        guard
            case .walk(var walk) = try await console.startWalk(
                drafting: Wikidata.Item(.series, "Q620"),
                into: "tv",
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: nil
            )
        else {
            Issue.record("a series neither smddb nor the library holds is walked from a draft")
            return
        }
        let root = walk.root
        for part in [parts[0], parts[2], parts[3]] { walk.place(part.id, at: root, before: nil) }
        walk.place(parts[1].id, at: root, before: DraftChild.special(Special(episode: parts[2])).key)
        func confirm(_ id: String) async throws {
            try await walking.confirm(id, choosing: walk.stops[id]?.chosen ?? [], in: &walk)
        }

        // Kept confirmed by a console that gave them no stops, it is pending again, to be confirmed with them.
        var before = walk
        before.stops[root]?.taken = walk.stops[root]?.chosen
        let file = folder.appending(path: "kept.json")
        try ReviewWalkStore(file: file).save(before, for: home.id)
        let kept = try #require(ReviewWalkStore(file: file).walks(of: home.id).first)
        #expect(kept.next == root && kept.drafts.count == 1 && kept.placements == walk.placements)

        try await confirm(root)
        let children = try #require(walk.stops[root]?.children)
        #expect(Set(children) == Set(ids) && walk.order == [root] + children, "each a stop, beneath the series")
        #expect(ids.allSatisfy { walk.isNew($0) && walk.state(of: $0) == .pending })
        #expect(try walk.plan().steps.map(\.described) == ["make Obi-Wan Kenobi (2022) at the top of the library"])

        // One is taken back, which takes its stop out once the series is confirmed again.
        walk.place(parts[3].id, nil)
        #expect(walk.leaving(confirming: root) == [ids[3]])
        try await confirm(root)
        #expect(walk.stops[ids[3]] == nil && walk.order.count == 4)

        // One is left pending, one holds another special as an extra, and one leaves its date out.
        walk.place(parts[3].id, .extra(of: ids[0], type: EntryType.featurette.rawValue))
        try await confirm(ids[0])
        walk.choose("premiered", false, at: ids[1])
        try await confirm(ids[1])
        #expect(walk.state(of: ids[1]) == .willCreate)
        #expect(try await console.store(walk, of: home, tmdb: nil).refusal == nil)

        let series = try #require(held.container(ContainerID(root)!))
        #expect(series.childContainerIDs.map(\.value) == children.filter { $0 == ids[0] || $0 == ids[1] })
        #expect(series.sequences.flatMap(\.items).allSatisfy { $0.childContainer != nil }, "no entry of its own")
        let one = try #require(held.container(ContainerID(ids[0])!))
        #expect(one.type == .episode && one.premiered == parts[0].premiered)
        #expect(one.extras.flatMap(\.externalRefs) == [parts[3].item])
        let two = try #require(held.container(ContainerID(ids[1])!))
        #expect(two.title.rawValue == "Part 2" && two.premiered == nil, "as its own stop left it")
        #expect(held.container(ContainerID(ids[2])!) == nil, "not confirmed, not made")
    }

    /// Each episode of a season-less series is drafted with TMDb's outline and stills of it, found in
    /// whichever of TMDb's seasons lists it, and stored with them, credited to TMDb. One TMDb does not list
    /// is drafted with Wikidata's facts alone, as every one is when TMDb cannot be reached.
    @Test func aPlacedSpecialsEpisodeHasTmdbsOutlineAndStills() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let parts = (1...3).map { Self.episode("Q620\($0)", "Part \($0)", tmdb: 62000 + $0) }
        let ids = parts.map { Special(episode: $0).containerID.value }
        var wikidata = FakeWikidata()
        wikidata.series["Q620"] = Wikidata.Series(
            work: Wikidata.Work(
                id: "Q620",
                title: "Obi-Wan Kenobi",
                refs: [ExternalRef(provider: .wikidata, value: "Q620"), ExternalRef(provider: .tmdb, value: "620")]
            ),
            seasons: [],
            specials: parts
        )
        var tmdb = FakeTMDb()
        tmdb.add(season: 6200, number: 0, episodes: [62002: "Reva hunts."], of: 620)
        tmdb.add(
            season: 6201,
            number: 1,
            episodes: [62001: "Obi-Wan hides."],
            stills: [62001: TMDb.EpisodeStills(series: 620, season: 1, episode: 1, still: "/one.jpg")],
            of: 620
        )
        // Listed by the series and not to be read, it is passed over.
        tmdb.series[620]?.seasons.insert(TMDb.SeasonSummary(id: 6209, number: -1, name: "Gone"), at: 0)
        tmdb.episodeImages["620/1/1"] = TMDb.Images(stills: ["/other.jpg"])

        func placed(_ tmdb: FakeTMDb, in held: HeldLibrary) async throws -> (Walking, ReviewWalk) {
            let (console, home) = try await Self.smddbConsole(held)
            let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
            let start = try await console.startWalk(
                drafting: Wikidata.Item(.series, "Q620"),
                into: "tv",
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: tmdb
            )
            guard case .walk(var walk) = start else { throw FakeTMDb.Missing() }
            for part in parts { walk.place(part.id, .entry(in: walk.root)) }
            try await walking.confirm(walk.root, choosing: walk.stops[walk.root]?.chosen ?? [], in: &walk)
            return (walking, walk)
        }

        var unreachable = tmdb
        unreachable.unreachable = true
        let (_, bare) = try await placed(unreachable, in: HeldLibrary([]))
        #expect(ids.allSatisfy { bare.isNew($0) && bare.container($0)?.outline == nil })

        let held = HeldLibrary([])
        var (walking, walk) = try await placed(tmdb, in: held)
        #expect(ids.map { walk.container($0)?.outline } == ["Obi-Wan hides.", "Reva hunts.", nil])
        #expect(walk.stops[ids[0]]?.chosen.isSuperset(of: ["outline", "artwork:thumb"]) == true)
        #expect(walk.image(for: "thumb", at: ids[0]) == "/one.jpg", "the still its season gives it leads")
        #expect(walk.image(for: "thumb", at: ids[1]) == nil)

        // Kept as it was when the series is confirmed again.
        walk.choose("outline", false, at: ids[1])
        try await walking.confirm(walk.root, choosing: walk.stops[walk.root]?.chosen ?? [], in: &walk)
        #expect(walk.stops[ids[1]]?.chosen.contains("outline") == false)

        for id in ids { try await walking.confirm(id, choosing: walk.stops[id]?.chosen ?? [], in: &walk) }
        let plan = try walk.plan()
        let credited = plan.steps.flatMap { step -> [[String]] in
            guard case .create(_, _, let attributions) = step.kind else { return [] }
            return attributions.map { [$0.container, $0.value] }
        }
        #expect(credited == [[ids[0], "62001"]], "one left out is not credited")
        #expect(plan.steps.map(\.id).contains("artwork:\(ids[0]):thumb"))
        #expect(try await walking.console.store(walk, of: walking.home, tmdb: tmdb).refusal == nil)
        #expect(ids.map { held.container(ContainerID($0)!)?.outline } == ["Obi-Wan hides.", nil, nil])
        #expect(held.artwork.withLock { $0[ids[0]] } == ["thumb"])
    }

    /// A walk rooted beneath a series reads the content of a special placed there through the series, which
    /// is no stop of it. A special's containers are shown in the stop as storing would make it before any
    /// has a stop, and one placed as a container of its own is made from its stop.
    @Test func aSpecialPlacedBeneathTheSeriesIsReadThroughIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (wikidata, tmdb, read) = Self.seriesOne()
        let special = Self.episode("Q6195", "Children in Need", aired: "2005-11-18", tmdb: 61095)
        let short = Self.episode("Q6196", "Time Crash", aired: "2007-11-16", tmdb: 61096)
        wikidata.series["Q906"]?.specials = [special, short]
        tmdb.add(season: 9060, number: 0, episodes: [61095: "The Doctor changes.", 61096: "Two meet."], of: 906)
        let (series, season, episodes) = Self.heldSeriesOne(read)
        let held = HeldLibrary([series, season] + episodes)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)

        var walk = try await console.startWalk(at: season.id.value, in: "tv", of: home)
        walk.pool(
            try await console.specials(
                of: series.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: wikidata
            )
        )
        try await walking.read(season.id.value, in: &walk)
        let child = "00000000000006f1"
        walk.place(special.id, .entry(in: season.id.value, position: 1))
        walk.place(short.id, .child(of: season.id.value, id: child, type: ContainerType.serial.rawValue))
        let id = Special(episode: special).containerID
        let shown = walk.storedEntries(at: season.id.value)
        #expect(shown.map(\.title).contains("Children in Need") && shown.filter(\.isAdded).allSatisfy(\.isContainer))

        try await walking.confirm(season.id.value, in: &walk)
        #expect(walk.container(id.value)?.outline == "The Doctor changes.")
        #expect(walk.container(child)?.outline == nil && walk.container(child)?.type == .serial)
        for stop in [id.value, child] {
            try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        }
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(held.container(id)?.outline == "The Doctor changes.")
        #expect(held.container(season.id)?.childContainerIDs.contains(ContainerID(child)!) == true)
        #expect(
            held.container(ContainerID(child)!)?.sequences.flatMap(\.items).flatMap(\.externalRefs).isEmpty == false
        )
    }

    /// A special whose container is a stop already, placed elsewhere, takes its stop there once that is
    /// confirmed, with what was chosen at it.
    @Test func aPlacedSpecialMovedTakesItsStopWithIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.stops[series.id.value]?.children.last)
        let season = try #require(contents.first { $0.type == .season }).id.value
        let id = Special(episode: special).containerID.value
        walk.place(special.id, .entry(in: new))
        try await walking.confirm(new, choosing: walk.stops[new]?.chosen ?? [], in: &walk)
        #expect(walk.stops[new]?.children.contains(id) == true)
        let reference = "ref::wikidata:\(special.id)"
        walk.choose(reference, false, at: id)

        walk.place(special.id, .entry(in: season))
        try await walking.confirm(season, in: &walk)
        #expect(walk.stops[season]?.children.contains(id) == true && walk.stops[id]?.parent == season)
        #expect(walk.stops[new]?.children.contains(id) == false)
        #expect(walk.stops[id]?.chosen.contains(reference) == false, "as it was chosen before it moved")
        try await walking.confirm(new, choosing: walk.stops[new]?.chosen ?? [], in: &walk)
        #expect(walk.stops[id] != nil, "no longer the one it left's to take out")
    }

    /// A held serial carrying a Wikidata id is read against Wikidata's item for it: its episode containers
    /// are found by the ids they carry, an episode Wikidata lists that it lacks is missing, and the
    /// outlines TMDb gives its season's episodes are read for the episodes it would draft.
    @Test func aHeldSerialsEpisodesAreReadAgainstItsItem() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (wikidata, tmdb, read) = Self.seriesOne()
        wikidata.serials["Q6200"] = Wikidata.Serial(
            work: Wikidata.Work(id: "Q6200", title: "Arrival"),
            parts: Array(read[0...1])
        )
        tmdb.add(
            season: 9061,
            number: 1,
            episodes: [61001: "Rose meets the Doctor.", 61002: "The Earth ends."],
            of: 906
        )
        var rose = Container(
            id: ContainerID("00000000000006e1")!,
            type: .episode,
            title: Title("Rose")!,
            externalRefs: [read[0].item]
        )
        rose.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])]
        var serial = Container(
            id: ContainerID("00000000000006d1")!,
            type: .serial,
            title: Title("Arrival")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q6200")]
        )
        serial.sequences = [
            Sequence(id: "parts", items: [.child(Entry.Child(id: ItemID("rose")!, container: rose.id))])
        ]
        var season = Container(
            id: ContainerID("00000000000006c1")!,
            type: .season,
            title: Title("Series 1")!,
            year: 2005,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q6100"), ExternalRef(provider: .tmdb, value: "9061"),
            ]
        )
        season.sequences = [
            Sequence(id: "serials", items: [.child(Entry.Child(id: ItemID("arrival")!, container: serial.id))])
        ]
        var series = Container(
            id: ContainerID("00000000000006a1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q906"), ExternalRef(provider: .tmdb, value: "906")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s1")!, container: season.id))])
        ]
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial, rose]))
        let compared = try await console.compare(
            serial.id.value,
            in: "tv",
            of: home,
            from: database,
            wikidata: wikidata,
            tmdb: tmdb
        )
        #expect(compared.reading == "Wikidata's item Q6200")
        #expect(compared.differences == [.episode(read[1], after: read[0].item)])
        #expect(compared.episodeContainers == ["Q6101": rose.id.value])
        #expect(compared.episodeOutlines == ["61001": "Rose meets the Doctor.", "61002": "The Earth ends."])
    }

    /// A held season's episode containers are found by the ids they carry: none is missing or out of
    /// order, each is offered its ids at its own stop, and each is a stop beneath the season once it is
    /// confirmed. A missing episode ticked is drafted as a new stop of its own, its outline TMDb's from
    /// the season's reading, and named after the episode it follows once its stop is confirmed.
    @Test func aHeldSeasonsEpisodesAreStopsBeneathIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (wikidata, tmdb, read) = Self.seriesOne()
        func episode(_ id: String, _ work: Wikidata.Work) -> Container {
            var episode = Container(
                id: ContainerID(id)!,
                type: .episode,
                title: Title(work.title)!,
                externalRefs: [work.item]
            )
            episode.sequences = [
                Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])
            ]
            return episode
        }
        let rose = episode("00000000000006e1", read[0])
        var tmdbWorld = read[1]
        tmdbWorld.refs = [ExternalRef(provider: .tmdb, value: "61002")]
        let unquiet = episode("00000000000006e3", read[2])
        var season = Container(
            id: ContainerID("00000000000006c1")!,
            type: .season,
            title: Title("Series 1")!,
            year: 2005,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q6100"), ExternalRef(provider: .tmdb, value: "9061"),
            ]
        )
        season.sequences = [
            Sequence(
                id: "episodes",
                items: [
                    .child(Entry.Child(id: ItemID("rose")!, container: rose.id)),
                    .child(Entry.Child(id: ItemID("unquiet")!, container: unquiet.id)),
                ]
            )
        ]
        var series = Container(
            id: ContainerID("00000000000006a1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q906"), ExternalRef(provider: .tmdb, value: "906")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s1")!, container: season.id))])
        ]
        let held = HeldLibrary([series, season, rose, unquiet])
        var outlines = tmdb
        outlines.add(
            season: 9061,
            number: 1,
            episodes: [61001: "Rose meets the Doctor.", 61002: "The Earth ends."],
            of: 906
        )
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: outlines)

        let compared = try await console.compare(
            season.id.value,
            in: "tv",
            of: home,
            from: database,
            wikidata: wikidata,
            tmdb: outlines
        )
        #expect(compared.differences == [.episode(read[1], after: read[0].item)], "nothing else of its episodes")
        #expect(compared.episodeContainers == ["Q6101": rose.id.value, "Q6103": unquiet.id.value])
        #expect(compared.heldOnly.isEmpty)

        var walk = try await walking.walk(season.id.value, choosing: ["episode:Q6102"])
        let world = try #require(walk.drafted(episode: "Q6102", at: season.id.value))
        #expect(
            walk.stops[season.id.value]?.children == [rose.id.value, world, unquiet.id.value],
            "in Wikidata's order"
        )
        #expect(walk.stops[rose.id.value]?.type == "episode" && !walk.isNew(rose.id.value))
        #expect(walk.container(world)?.outline == "The Earth ends.", "TMDb's, read with the season")
        #expect(walk.container(world)?.premiered == read[1].premiered)
        try await walking.confirm(world, choosing: walk.stops[world]?.chosen ?? [], in: &walk)
        let plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["edit:\(season.id)", "create:\(world)"])
        #expect(plan.steps.last?.described == "make The End of the World beneath Series 1")
        #expect(try await console.store(walk, of: home, tmdb: outlines).refusal == nil)
        #expect(
            held.container(season.id)?.childContainerIDs.map(\.value) == [rose.id.value, world, unquiet.id.value],
            "named after the episode it follows"
        )
        #expect(
            held.sidecar(ContainerID(world)!)?.attributions
                == [Attribution(subject: .outline, provider: .tmdb, value: "61002", read: .today)]
        )
    }

    /// A season Wikidata lists serials in is drafted as serials beneath it, each holding its parts in
    /// order, each part a container of its own. A special named for what it is is suggested as an extra
    /// of that type.
    @Test func aSeasonOfSerialsIsDraftedAsItsSerials() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (console, home) = try await Self.smddbConsole(HeldLibrary())
        let parts = [
            Self.episode("Q4101", "An Unearthly Child"), Self.episode("Q4102", "The Cave of Skulls"),
            Self.episode("Q4103", "The Dead Planet"),
        ]
        let child = Wikidata.Serial(
            work: Wikidata.Work(id: "Q4110", title: "An Unearthly Child"),
            parts: Array(parts[0...1])
        )
        let daleks = Wikidata.Serial(work: Wikidata.Work(id: "Q4120", title: "The Daleks"), parts: [parts[2]])
        let makingOf = Self.episode("Q4002", "The Making of Doctor Who")
        var wikidata = FakeWikidata()
        wikidata.series["Q902"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q902", title: "Doctor Who"),
            seasons: [],
            specials: [makingOf]
        )
        wikidata.add(
            Wikidata.Season(
                work: Wikidata.Work(id: "Q4100", title: "Season 1"),
                ordinal: 1,
                members: [.serial(child), .serial(daleks)]
            ),
            to: "Q902"
        )

        guard
            let tree = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q902"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: nil
                )
            )
        else {
            Issue.record("the series is drafted")
            return
        }
        #expect(
            tree.containers.map(\.type) == [.series, .season, .serial, .serial, .episode, .episode, .episode],
            "each part a container of its own beneath its serial"
        )
        let season = tree.containers[1]
        #expect(season.sequences.map(\.id) == ["serials"])
        #expect(season.childContainerIDs == [tree.containers[2].id, tree.containers[3].id])
        #expect(tree.containers[2].sequences.map(\.id) == ["parts"])
        #expect(
            Self.ids(tree.containers[2].sequences.flatMap(\.items)) { tree.container($0.value) }
                == [[parts[0].item], [parts[1].item]]
        )

        let suggestions = try await console.suggest(for: tree, of: home, from: database)
        #expect(
            suggestions[makingOf.id]
                == AdminConsole.SpecialSuggestion(
                    placement: .extra(of: tree.top, type: EntryType.behindTheScenes.rawValue),
                    reason: "its title says it is a making-of"
                )
        )
    }

    /// Where smddb's record of the series files a special, by the references its containers share with
    /// the tree's; and a special one of whose other ids another series' episode carries is that one's
    /// duplicate.
    @Test func aSpecialIsSuggestedWhereSmddbFilesItOrAsAnotherRecordsDuplicate() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let filed = Self.episode("Q4201", "Attack of the Graske")
        let interviewed = Self.episode("Q4202", "Meeting the Doctor")
        var shared = Self.episode("Q4203", "Rose: Extended")
        shared.refs.append(ExternalRef(provider: .imdb, value: "tt0001"))
        var record = Container(
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .tvdb, value: "78804")]
        )
        record.extras = [
            .leaf(Entry.Leaf(id: ItemID("meeting")!, type: .interview, externalRefs: [interviewed.item]))
        ]
        var recordSeason = Container(
            type: .season,
            title: Title("Series 1")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q81")]
        )
        recordSeason.sequences = [
            Sequence(
                id: "episodes",
                items: [.leaf(Entry.Leaf(id: ItemID("graske")!, type: .episode, externalRefs: [filed.item]))]
            )
        ]
        try await database.save(record)
        try await database.save(recordSeason)
        var other = Container(id: ContainerID("00000000000000b1")!, type: .series, title: Title("Doctor Who")!)
        other.sequences = [
            Sequence(
                id: "episodes",
                items: [
                    .leaf(
                        Entry.Leaf(
                            id: ItemID("rose")!,
                            type: .episode,
                            title: "Rose",
                            externalRefs: [ExternalRef(provider: .imdb, value: "tt0001")]
                        )
                    )
                ]
            )
        ]
        let (console, home) = try await Self.smddbConsole(HeldLibrary([other]))
        var wikidata = FakeWikidata()
        wikidata.series["Q903"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q903", title: "Doctor Who", refs: [ExternalRef(provider: .tvdb, value: "78804")]),
            seasons: [],
            specials: [filed, interviewed, shared]
        )
        wikidata.add(Self.season("Q81", 1, "Series 1", []), to: "Q903")

        guard
            let tree = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q903"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: nil
                )
            )
        else {
            Issue.record("a series smddb holds by another provider's id alone is drafted")
            return
        }
        let season = try #require(tree.containers.last).id.value
        let suggestions = try await console.suggest(for: tree, of: home, from: database)
        #expect(
            suggestions[filed.id]
                == AdminConsole.SpecialSuggestion(
                    placement: .entry(in: season),
                    reason: "smddb files it in \(recordSeason.displayTitle)",
                    basis: .smddb
                )
        )
        #expect(
            suggestions[interviewed.id]
                == AdminConsole.SpecialSuggestion(
                    placement: .extra(of: tree.top, type: EntryType.interview.rawValue),
                    reason: "smddb files it among \(record.displayTitle)'s extras",
                    basis: .smddb
                )
        )
        #expect(
            suggestions[shared.id]
                == AdminConsole.SpecialSuggestion(
                    placement: .duplicate(
                        home: other.id.value,
                        item: "rose",
                        library: "tv",
                        from: tree.top,
                        asExtra: true
                    ),
                    reason: "its IMDb id is Rose's, which tv holds",
                    basis: .duplicate
                )
        )
    }

    /// A special placed in a breakout the library holds already adds an entry to it, one in a container
    /// of its own is a child, and one as an extra is an extra; all made with the tree.
    @Test func specialsArePlacedInAHeldBreakoutAContainerOfTheirOwnAndTheExtras() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var sofa = Container(id: ContainerID("00000000000000c1")!, type: .series, title: Title("Behind the Sofa")!)
        sofa.sequences = [Sequence(id: "episodes", items: [])]
        let held = HeldLibrary([sofa])
        let (console, home) = try await Self.smddbConsole(held)
        let pilot = Self.episode("Q4301", "New Earth")
        let onTheSofa = Self.episode("Q4401", "Behind the Sofa: New Earth")
        let invasion = Self.episode("Q4402", "The Christmas Invasion")
        let bloopers = Self.episode("Q4403", "Bloopers")
        var wikidata = FakeWikidata()
        wikidata.series["Q904"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q904", title: "Doctor Who"),
            seasons: [],
            specials: [onTheSofa, invasion, bloopers]
        )
        wikidata.add(Self.season("Q91", 2, "Series 2", [pilot]), to: "Q904")
        guard
            var tree = Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.series, "Q904"),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: nil
                )
            )
        else {
            Issue.record("the series is drafted")
            return
        }
        let season = try #require(tree.containers.last).id.value
        let ownID = try await database.provisionalID()
        tree.place(onTheSofa.id, .breakout(sofa.id.value, from: season, asExtra: false))
        tree.place(invasion.id, .child(of: tree.top, id: ownID.value, type: ContainerType.episode.rawValue))
        tree.place(bloopers.id, .extra(of: season, type: EntryType.featurette.rawValue))
        #expect(tree.making.described.last == "add an entry to \(sofa.id) in tv")

        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: nil)
        #expect(try await walking.make(tree).refusal == nil, "the series is made with its placed specials")
        let entryID = ItemID("\(Slug.make(from: onTheSofa.title))-q4401")!
        let madeSofa = try #require(held.container(sofa.id))
        #expect(madeSofa.sequences.flatMap(\.items).map(\.id) == [entryID])
        #expect(madeSofa.sequences.flatMap(\.items).map(\.externalRefs) == [[onTheSofa.item]])
        let madeSeason = try #require(held.container(ContainerID(season)!))
        #expect(
            madeSeason.sequences.flatMap(\.items).compactMap(\.reference) == [
                EntryRef(container: sofa.id, item: entryID)
            ]
        )
        #expect(madeSeason.extras.map(\.externalRefs) == [[bloopers.item]])
        #expect(held.container(ContainerID(tree.top)!)?.childContainerIDs.contains(ownID) == true)
        let own = try #require(held.container(ownID))
        #expect(own.type == .episode && own.title == Title("The Christmas Invasion")!)
        #expect(own.sequences.flatMap(\.items).map(\.externalRefs) == [[invasion.item]])
    }

    /// A walk from a draft the silo refuses stops there and keeps it: what it did not make is still to be
    /// stored, and the refusal is in the silo's words.
    @Test func aDraftTheSiloRefusesIsKeptInItsWalk() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (console, home) = try await Self.smddbConsole(HeldLibrary())
        let wikidata = FakeWikidata(
            films: ["Q103569": Self.alienWork, "Q349": Wikidata.Work(id: "Q349", title: "Refused")]
        )
        let tmdb = FakeTMDb(movies: [348: Self.alienRecord])
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)
        func draft(_ id: String) async throws -> DraftTree? {
            Self.drafted(
                try await console.startWalk(
                    drafting: Wikidata.Item(.film, id),
                    into: "tv",
                    of: home,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb
                )
            )
        }
        guard let alien = try await draft("Q103569"), let refused = try await draft("Q349") else {
            Issue.record("both films are drafted")
            return
        }
        #expect(try await walking.make(alien).refusal == nil, "the silo makes the film")
        let stored = try await walking.make(refused)
        #expect(stored.refusal?.contains("the validator refuses it") == true)
        #expect(stored.stored.isEmpty && stored.rest.map(\.id) == ["create:\(refused.top)"])
        #expect(try stored.walk.plan().steps.map(\.id) == ["create:\(refused.top)"], "still to be stored")
    }

    /// A tree's containers are edited, their attributions pruned with the outline or removed alone, and
    /// one dropped with everything beneath it; the top is not dropped.
    @Test func aTreesContainersAreEditedAndDropped() throws {
        var season = Container(
            id: ContainerID("00000000000000d2")!,
            type: .season,
            title: Title("Season 1")!,
            outline: "The first."
        )
        season.sequences = [Sequence(id: "episodes", items: [])]
        var series = Container(id: ContainerID("00000000000000d1")!, type: .series, title: Title("Doctor Who")!)
        series.outline = "A time traveller."
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("one")!, container: season.id))])
        ]
        let attributed = [Attribution(subject: .outline, provider: .tmdb, value: "1", read: .today)]
        var tree = DraftTree(
            library: "tv",
            item: Wikidata.Item(.series, "Q1"),
            creating: ContainerDraft.Creating(),
            containers: [series, season],
            top: series.id,
            attributions: [series.id: attributed, season.id: attributed]
        )

        var renamed = series
        renamed.title = Title("Doctor Who (Classic)")!
        tree.set(renamed)
        #expect(tree.title == renamed.displayTitle && tree.attributions[series.id.value] == attributed)
        var bare = season
        bare.outline = nil
        tree.set(bare)
        #expect(tree.attributions[season.id.value] == [], "the outline gone takes its attribution")
        tree.removeAttribution(of: .outline, from: series.id.value)
        #expect(tree.attributions[series.id.value] == [])

        let documents = tree.documents
        tree.set(Container(id: ContainerID("00000000000000d9")!, type: .season, title: Title("Elsewhere")!))
        #expect(tree.documents == documents, "a container the tree does not hold is not set")
        let breakout = Container(id: ContainerID("00000000000000d3")!, type: .series, title: Title("Confidential")!)
        tree.place("Q2", .breakout(breakout.id.value, from: season.id.value, asExtra: true), breakout: breakout)
        var retitled = breakout
        retitled.title = Title("Doctor Who Confidential")!
        tree.set(retitled)
        #expect(tree.container(breakout.id.value)?.title == retitled.title)

        tree.drop(series.id.value)
        #expect(tree.containers.count == 2, "the top stays")
        tree.drop(season.id.value)
        #expect(tree.containers.map(\.id) == [series.id])
        #expect(tree.container(series.id.value)?.childContainerIDs == [])
        #expect(tree.attributions[season.id.value] == nil)
    }

    /// A field attributed to a provider whose content is CC0 goes to smddb as it stands, and is not
    /// left out; one attributed to any other provider is.
    @Test func aFieldAttributedToACC0ProviderIsContributed() {
        var alien = Container(
            id: ContainerID("0000000000000093")!,
            type: .movie,
            title: Title("Alien")!,
            outline: "Wikidata's words"
        )
        alien.alternatives = [Alternative(id: "uk", sequence: "main", outline: "TMDb's words")]
        let free = Attribution(subject: .outline, provider: .wikidata, value: "Q103569", read: .today)
        let tmdb = Attribution(subject: .outline(ofAlternative: "uk"), provider: .tmdb, value: "348", read: .today)
        let (contributed, leftOut) = AdminConsole.contributable(
            Sidecar(container: alien, attributions: [free, tmdb]),
            record: nil
        )
        #expect(contributed.outline == "Wikidata's words")
        #expect(contributed.alternatives[0].outline == nil)
        #expect(leftOut == [tmdb])

        let (words, none) = AdminConsole.contributable(
            Sidecar(container: alien, attributions: [.ownWords(.outline)]),
            record: nil
        )
        #expect(words.outline == alien.outline && none.isEmpty, "the operator's words are theirs to give")
    }

    /// An alternative's outline is attributed as the container's is: pruned with it, kept when smddb's
    /// record is taken unless the record has no such alternative, and given smddb's value in a contribution; a draft kept before attributions reads with
    /// none; and a new container's attributions are made with it.
    @Test func anAlternativesOutlineIsAttributedAsTheContainersIs() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = HeldLibrary()
        let (console, home) = try await Self.smddbConsole(held)
        let subject = Attribution.Subject.outline(ofAlternative: "uk")
        let attribution = Attribution(subject: subject, provider: .tmdb, value: "348", read: .today)
        let artwork = Attribution(
            subject: Attribution.Subject(rawValue: "artwork:poster"),
            provider: .tmdb,
            value: "/a.jpg",
            read: .today
        )
        var alien = Container(id: ContainerID("00000000000000f1")!, type: .movie, title: Title("Alien")!)
        alien.alternatives = [Alternative(id: "uk", sequence: "main", outline: "TMDb's words")]
        #expect(ContainerDraft.pruned([attribution, artwork], for: alien) == [attribution, artwork])
        var unoutlined = alien
        unoutlined.alternatives[0].outline = nil
        #expect(ContainerDraft.pruned([attribution, artwork], for: unoutlined) == [artwork])

        var record = alien
        record.alternatives[0].outline = "smddb's words"
        let (contributed, leftOut) = AdminConsole.contributable(
            Sidecar(container: alien, attributions: [attribution]),
            record: record
        )
        #expect(contributed.alternatives[0].outline == "smddb's words" && leftOut == [attribution])

        var draft = try await console.newContainer(
            .movie,
            titled: Title("Alien")!,
            in: "tv",
            at: ContainerDraft.Creating(),
            of: home,
            from: database
        )
        var made = try #require(draft.value)
        made.alternatives = alien.alternatives
        draft.set(made)
        draft.attributions = [attribution]
        var same = draft
        var differing = draft
        same.take(made)
        #expect(same.attributions == [attribution], "smddb's reads the same")
        var smddbs = made
        smddbs.alternatives[0].outline = "smddb's words"
        differing.take(smddbs)
        #expect(differing.value?.alternatives[0].outline == "TMDb's words")
        #expect(differing.attributions == [attribution])
        smddbs.alternatives = []
        differing.take(smddbs)
        #expect(differing.value?.alternatives.isEmpty == true, "the alternative goes with its outline")
        #expect(differing.attributions.isEmpty)

        var kept = try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as! [String: Any]
        kept["attributions"] = nil
        kept["baseAttributions"] = nil
        let old = try JSONDecoder().decode(ContainerDraft.self, from: JSONSerialization.data(withJSONObject: kept))
        #expect(old.id == draft.id && old.text == draft.text && old.attributions.isEmpty)

        guard case .created = try await console.create(draft, of: home) else {
            Issue.record("the film is made")
            return
        }
        #expect(held.sidecar(ContainerID(draft.container)!)?.attributions == [attribution])
    }
}

// MARK: - Differences from Wikidata and TMDb

extension AdminConsoleTests {
    /// A held season, a serial and a breakout read against Wikidata: an episode Wikidata has gained is
    /// offered at its place and taken alone; an extra Wikidata lacks is shown and offered for nothing;
    /// an entry's missing id is listed against it, through the season above a serial and through the
    /// Wikidata ids a breakout's entries carry; regrouped episodes are neither missing nor out of order;
    /// and a series' specials are covered wherever they were filed or declined, a gained one listed as
    /// unassigned. With no TMDb token every fact is still read, and the reading says why no content was.
    @Test func aHeldContainersDifferencesFromWikidataAreTakenOrLeft() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var one = Self.episode("Q1001", "Part One")
        one.refs.append(ExternalRef(provider: .imdb, value: "tt0001001"))
        let two = Self.episode("Q1002", "Part Two")
        let three = Self.episode("Q1003", "Part Three")
        func entry(_ id: String, _ episode: Wikidata.Work) -> Entry {
            .leaf(Entry.Leaf(id: ItemID(id)!, type: .episode, externalRefs: [episode.item]))
        }
        var season = Container(
            id: ContainerID("00000000000000a2")!,
            type: .season,
            title: Title("Season 14")!,
            year: 1976,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q14")]
        )
        season.sequences = [Sequence(id: "episodes", items: [entry("part-one", one), entry("part-three", three)])]
        season.extras = [.leaf(Entry.Leaf(id: ItemID("making-of")!, type: .behindTheScenes, title: "The Making Of"))]
        var series = Container(
            id: ContainerID("00000000000000a1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q34316")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s14")!, container: season.id))])
        ]
        let held = HeldLibrary([series, season])
        let (console, home) = try await Self.smddbConsole(held)
        var wikidata = FakeWikidata()
        wikidata.series["Q34316"] = Wikidata.Series(work: Wikidata.Work(id: "Q34316", title: "Doctor Who"), seasons: [])
        wikidata.add(Self.season("Q14", 14, "Season 14", [one, two, three]), to: "Q34316")

        let compared = try await console.compare(
            season.id.value,
            in: "tv",
            of: home,
            from: database,
            wikidata: wikidata,
            tmdb: nil
        )
        #expect(compared.reading == "Wikidata's item Q14")
        #expect(compared.noContent == TMDb.Unavailable.noToken.reason)
        #expect(compared.differences.contains(.episode(two, after: one.item)))
        #expect(
            compared.differences.contains(
                .reference(item: "part-one", ExternalRef(provider: .imdb, value: "tt0001001"))
            )
        )
        #expect(!compared.differences.contains { if case .order = $0 { true } else { false } })
        #expect(compared.heldOnly == ["making-of: The Making Of"], "shown, and offered for nothing")
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: nil)
        var walk = try await walking.walk(season.id.value, choosing: ["episode:Q1002"])
        let partTwo = try #require(walk.drafted(episode: "Q1002", at: season.id.value))
        #expect(walk.stops[season.id.value]?.children == [partTwo], "the missing episode a stop of its own")
        try await walking.confirmDrafted(in: &walk)
        let plan = try walk.plan()
        let draft = try #require(Self.edit(of: season.id.value, in: plan))
        #expect(
            Self.ids(draft.value?.sequences[0].items ?? []) { walk.container($0.value) }
                == [[one.item], [two.item], [three.item]],
            "named after the episode it follows"
        )
        #expect(
            draft.value?.extras == season.extras && draft.value?.externalRefs == season.externalRefs,
            "nothing else"
        )
        #expect(plan.steps.count == 2, "the season's edit, then the episode made beneath it")
        let stored = try await console.store(walk, of: home, tmdb: nil)
        #expect(stored.refusal == nil && stored.rest.isEmpty)
        #expect(
            Self.ids(held.container(season.id)?.sequences[0].items ?? [], in: held.container)
                == [[one.item], [two.item], [three.item]]
        )
        #expect(held.container(ContainerID(partTwo)!)?.title == Title("Part Two")!)

        // The same season with its episodes regrouped into a serial beneath it, which carries no
        // Wikidata id of its own and is read through the season.
        var serial = Container(id: ContainerID("00000000000000a3")!, type: .serial, title: Title("The Hand of Fear")!)
        serial.sequences = [
            Sequence(id: "parts", items: [entry("part-one", one), entry("part-two", two), entry("part-three", three)])
        ]
        var regrouped = season
        regrouped.sequences = [
            Sequence(id: "stories", items: [.child(Entry.Child(id: ItemID("hand")!, container: serial.id))])
        ]
        regrouped.extras = []
        held.sidecars.withLock {
            $0[regrouped.id.value] = try! SidecarFile.data(for: Sidecar(container: regrouped))
            $0[serial.id.value] = try! SidecarFile.data(for: Sidecar(container: serial))
        }
        func compare(_ id: ContainerID) async throws -> ReviewWalk.Comparison {
            try await console.compare(id.value, in: "tv", of: home, from: database, wikidata: wikidata, tmdb: nil)
        }
        let whole = try await compare(regrouped.id)
        #expect(!whole.differences.contains { if case .episode = $0 { true } else { false } }, "none is missing")
        #expect(!whole.differences.contains { if case .order = $0 { true } else { false } })
        let parts = try await compare(serial.id)
        #expect(parts.reading == "through Season 14, Wikidata's item Q14")
        #expect(parts.differences == [.reference(item: "part-one", ExternalRef(provider: .imdb, value: "tt0001001"))])

        // The series' specials: one in a breakout, one at a film's home, one declined, one gained.
        var sofa = Self.episode("Q3002", "Behind the Sofa: The Hand of Fear")
        sofa.refs += [ExternalRef(provider: .imdb, value: "tt0003002"), ExternalRef(provider: .tvdb, value: "30002")]
        let day = Self.episode("Q3003", "The Day of the Doctor")
        let declinedTrailer = Self.episode("Q3004", "Season 14 Trailer")
        let gained = Self.episode("Q3005", "Season 15 Trailer")
        wikidata.series["Q34316"]?.specials = [sofa, day, declinedTrailer, gained]
        var breakout = Container(
            id: ContainerID("00000000000000a4")!,
            type: .series,
            title: Title("Behind the Sofa")!,
            listed: false
        )
        breakout.sequences = [
            Sequence(
                id: "episodes",
                items: [
                    .leaf(
                        Entry.Leaf(
                            id: ItemID("hand")!,
                            type: .episode,
                            externalRefs: [sofa.item, ExternalRef(provider: .imdb, value: "tt0003002")]
                        )
                    )
                ]
            )
        ]
        var film = Container(id: ContainerID("00000000000000a5")!, type: .movie, title: Title("The Day of the Doctor")!)
        film.sequences = [
            Sequence(
                id: "main",
                items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie, externalRefs: [day.item]))]
            )
        ]
        held.sidecars.withLock { $0[breakout.id.value] = try! SidecarFile.data(for: Sidecar(container: breakout)) }
        held.file(Sidecar(container: film), in: "films")
        held.sidecars.withLock {
            $0[series.id.value] = try! SidecarFile.data(
                for: Sidecar(container: series, declined: [declinedTrailer.item])
            )
        }
        let specials = try await compare(series.id)
        let unassigned = specials.differences.compactMap {
            if case .special(let special) = $0 { special.id } else { nil }
        }
        #expect(unassigned == [gained.id], "a special filed anywhere, or declined, is covered")
        #expect(specials.declined.map(\.id) == [declinedTrailer.id])
        #expect(specials.suggestions[gained.id]?.placement == .declined)
        #expect(!specials.differences.contains { if case .episode = $0 { true } else { false } })

        // The breakout, beneath nothing Wikidata knows, read through the item its entry carries.
        let through = try await compare(breakout.id)
        #expect(through.reading == "through the Wikidata items its entries carry")
        #expect(through.differences == [.reference(item: "hand", ExternalRef(provider: .tvdb, value: "30002"))])
    }

    /// TMDb's poster for a film the library holds is offered for the kind the folder lacks and put with
    /// its attribution; another of the posters TMDb offers is put in its place when the operator chooses
    /// it; and an image of the operator's own put over it carries none.
    @Test func artworkIsTakenFromTMDbWithItsAttribution() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var alien = Container(
            id: ContainerID("00000000000000b1")!,
            type: .movie,
            title: Title("Alien")!,
            year: 1979,
            externalRefs: Self.alienWork.refs
        )
        alien.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie))])]
        let held = HeldLibrary()
        held.file(Sidecar(container: alien), in: "films")
        let (console, home) = try await Self.smddbConsole(held)
        let wikidata = FakeWikidata(films: ["Q103569": Self.alienWork])
        var tmdb = FakeTMDb(movies: [348: TMDb.Movie(id: 348, title: "Alien")])
        tmdb.images[TMDb.Record(.movie, 348)] = TMDb.Images(
            posters: ["/poster.jpg", "/other.jpg"],
            backdrops: ["/backdrop.jpg"]
        )

        let compared = try await console.compare(
            alien.id.value,
            in: "films",
            of: home,
            from: database,
            wikidata: wikidata,
            tmdb: tmdb
        )
        #expect(
            compared.differences == [
                .artwork(
                    kind: "poster",
                    path: "/poster.jpg",
                    record: TMDb.Record(.movie, 348),
                    offered: ["/poster.jpg", "/other.jpg"]
                ),
                .artwork(
                    kind: "fanart",
                    path: "/backdrop.jpg",
                    record: TMDb.Record(.movie, 348),
                    offered: ["/backdrop.jpg"]
                ),
            ]
        )
        let walking = Walking(
            console: console,
            home: home,
            database: database,
            wikidata: wikidata,
            tmdb: tmdb,
            library: "films"
        )
        let id = alien.id.value
        var walk = try await walking.walk(id, choosing: ["artwork:poster"])
        #expect(
            try walk.plan().steps.map(\.described) == ["put TMDb's poster on \(alien.displayTitle), credited to TMDb"],
            "artwork changes no field"
        )
        #expect(walk.image(for: "poster", at: id) == "/poster.jpg", "TMDb's first, until another is chosen")

        walk.choose(image: "/other.jpg", for: "poster", at: id)
        #expect(walk.state(of: id) == .pending, "another image chosen, the stop is pending again")
        walk.choose(image: "/poster.jpg", for: "poster", at: id)
        #expect(walk.image(for: "poster", at: id) == "/poster.jpg", "TMDb's first chosen again")
        walk.choose(image: "/backdrop.jpg", for: "fanart", at: id)
        #expect(walk.stops[id]?.chosen == ["artwork:poster", "artwork:fanart"], "an image chosen ticks its kind")
        walk.choose("artwork:fanart", false, at: id)
        walk.choose(image: "/other.jpg", for: "poster", at: id)
        try await walking.confirm(id, choosing: walk.stops[id]?.chosen ?? [], in: &walk)
        #expect(
            try walk.plan().steps.map(\.kind) == [
                .artwork(kind: "poster", path: "/other.jpg", record: TMDb.Record(.movie, 348), of: id)
            ],
            "the chosen poster is the one put"
        )
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil)
        #expect(
            held.sidecar(alien.id)?.attributions == [
                Attribution(subject: .artwork("poster"), provider: .tmdb, value: "348", read: .today)
            ]
        )

        try await console.putArtwork(FakeTMDb.jpeg, as: "poster", of: alien.id.value, in: "films", on: home)
        #expect(held.sidecar(alien.id)?.attributions.isEmpty == true, "the operator's own image is credited to no one")
    }

    /// An outline and an image kept from TMDb longer than TMDb's terms allow are offered to be read again:
    /// the outline replaced and its attribution dated today, the image put again over the one held; and,
    /// once TMDb no longer has them, offered to be removed with their attributions.
    @Test func contentKeptLongerThanTMDbsTermsAllowIsReadAgainOrRemoved() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var alien = Container(
            id: ContainerID("00000000000000b2")!,
            type: .movie,
            title: Title("Alien")!,
            year: 1979,
            outline: "Old words.",
            externalRefs: Self.alienWork.refs
        )
        alien.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie))])]
        let read = try #require(CalendarDate(year: 2020, month: 1, day: 1))
        let stale = [
            Attribution(subject: .outline, provider: .tmdb, value: "348", read: read),
            Attribution(subject: .artwork("poster"), provider: .tmdb, value: "348", read: read),
        ]
        let held = HeldLibrary()
        held.file(Sidecar(container: alien, attributions: stale), in: "films")
        let (console, home) = try await Self.smddbConsole(held)
        try await console.putArtwork(FakeTMDb.jpeg, as: "poster", of: alien.id.value, in: "films", on: home)
        held.file(Sidecar(container: alien, attributions: stale), in: "films")
        let wikidata = FakeWikidata(films: ["Q103569": Self.alienWork])
        var tmdb = FakeTMDb(movies: [348: Self.alienRecord])
        tmdb.images[TMDb.Record(.movie, 348)] = TMDb.Images(posters: ["/poster.jpg"])
        let walking = Walking(
            console: console,
            home: home,
            database: database,
            wikidata: wikidata,
            tmdb: tmdb,
            library: "films"
        )
        let id = alien.id.value

        let compared = try await console.compare(
            id,
            in: "films",
            of: home,
            from: database,
            wikidata: wikidata,
            tmdb: tmdb
        )
        #expect(
            compared.differences == [
                .staleOutline(Self.alienRecord.overview, record: "348", read: read),
                .staleArtwork(
                    kind: "poster",
                    path: "/poster.jpg",
                    record: TMDb.Record(.movie, 348),
                    offered: ["/poster.jpg"],
                    read: read
                ),
            ]
        )
        let again = try await walking.walk(id, choosing: ["outline", "artwork:poster"])
        let told = Mutex<[AdminConsole.StepProgress]>([])
        held.stepwise.withLock { $0 = true }
        let stored = try await console.store(again, of: home, tmdb: tmdb, pollingEvery: .milliseconds(1)) {
            step in told.withLock { $0.append(step) }
        }
        held.stepwise.withLock { $0 = false }
        #expect(stored.refusal == nil)
        #expect(
            told.withLock { $0 }.map { [$0.done, $0.total] } == [[0, 3], [1, 3], [2, 3], [3, 3]],
            "the image sent and the steps made are one count, which ends full"
        )
        let renewed = try #require(held.sidecar(alien.id))
        #expect(renewed.container.outline == Self.alienRecord.overview)
        #expect(renewed.attributions.allSatisfy { $0.read == .today } && renewed.attributions.count == 2)

        // TMDb no longer has either.
        held.file(Sidecar(container: alien, attributions: stale), in: "films")
        var gone = walking
        gone.tmdb = FakeTMDb(movies: [348: TMDb.Movie(id: 348, title: "Alien")])
        let removing = try await gone.walk(id, choosing: ["outline", "artwork:poster"])
        #expect(
            try removing.plan().steps.map(\.described).contains { $0.hasSuffix("'s poster, which TMDb no longer has") }
        )
        #expect(try await console.store(removing, of: home, tmdb: gone.tmdb).refusal == nil)
        let removed = try #require(held.sidecar(alien.id))
        #expect(removed.container.outline == nil && removed.attributions.isEmpty)
    }

    /// A held season's poster is offered from TMDb's images of the season, read through its series, and
    /// put credited to the season's own id there.
    @Test func aHeldSeasonsArtworkIsOfferedFromTMDbsImagesOfTheSeason() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.tmdb.images[TMDb.Record(.season, 901)] = TMDb.Images(
            posters: ["/one.jpg", "/two.jpg"],
            sizes: ["/two.jpg": TMDb.Size(width: 1000, height: 1500)]
        )
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let season = try #require(seasons.first { $0.title.rawValue == "Season 1" })
        let one = season.id.value

        var walk = try await console.startWalk(at: one, in: "tv", of: home)
        try await walking.read(one, in: &walk)
        #expect(
            walk.differences(of: one).filter { $0.id.hasPrefix("artwork:") } == [
                .artwork(
                    kind: "poster",
                    path: "/one.jpg",
                    record: TMDb.Record(.season, 901),
                    offered: ["/one.jpg", "/two.jpg"]
                )
            ],
            "posters alone, which is all TMDb holds for a season"
        )
        #expect(walk.size(of: "/two.jpg", at: one) == TMDb.Size(width: 1000, height: 1500), "as TMDb says it")
        #expect(walk.size(of: "/one.jpg", at: one) == nil, "TMDb did not say")
        walk.choose(image: "/two.jpg", for: "poster", at: one)
        try await walking.confirm(one, choosing: walk.stops[one]?.chosen ?? [], in: &walk)
        #expect(
            try walk.plan().steps.map(\.kind) == [
                .artwork(kind: "poster", path: "/two.jpg", record: TMDb.Record(.season, 901), of: one)
            ]
        )
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        #expect(
            held.sidecar(season.id)?.attributions == [
                Attribution(subject: .artwork("poster"), provider: .tmdb, value: "901", read: .today)
            ]
        )
    }

    /// A film's and a collection's own fields that Wikidata says otherwise, and the ids it holds that the
    /// film lacks, are offered, and TMDb's outline beside them; taken, they are one edit draft, the
    /// outline attributed to TMDb's record.
    @Test func aFilmsAndACollectionsFieldsAreTakenFromWikidata() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var film = Container(
            id: ContainerID("00000000000000c1")!,
            type: .movie,
            title: Title("Alien (1979 cut)")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q103569")]
        )
        film.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie))])]
        let refs = [ExternalRef(provider: .wikidata, value: "Q8091"), ExternalRef(provider: .tmdb, value: "8091")]
        let collection = Container(
            id: ContainerID("00000000000000c2")!,
            type: .collection,
            title: Title("Alien Films")!,
            externalRefs: refs
        )
        let held = HeldLibrary()
        held.file(Sidecar(container: film), in: "films")
        held.file(Sidecar(container: collection), in: "films")
        let (console, home) = try await Self.smddbConsole(held)
        let wikidata = FakeWikidata(
            films: ["Q103569": Self.alienWork],
            collections: [
                "Q8091": Wikidata.Collection(
                    work: Wikidata.Work(id: "Q8091", title: "Alien Collection", refs: refs),
                    films: []
                )
            ]
        )
        var tmdb = FakeTMDb(movies: [348: Self.alienRecord])
        tmdb.collections[8091] = TMDb.Collection(id: 8091, name: "Alien Collection", overview: "Ripley.")
        func compare(_ id: ContainerID) async throws -> ReviewWalk.Comparison {
            try await console.compare(id.value, in: "films", of: home, from: database, wikidata: wikidata, tmdb: tmdb)
        }

        let compared = try await compare(film.id)
        #expect(compared.reading == "Wikidata's item Q103569")
        let imdb = ExternalRef(provider: .imdb, value: "tt0078748")
        let tmdbRef = ExternalRef(provider: .tmdb, value: "348")
        #expect(
            compared.differences == [
                .title("Alien"), .year(1979), .reference(item: nil, imdb), .reference(item: nil, tmdbRef),
                .outline("In space no one can hear you scream.", record: "348"),
            ]
        )
        let walking = Walking(
            console: console,
            home: home,
            database: database,
            wikidata: wikidata,
            tmdb: tmdb,
            library: "films"
        )
        let walk = try await walking.walk(film.id.value, choosing: ["title", "year", "outline", "ref::imdb:tt0078748"])
        let draft = try #require(Self.edit(of: film.id.value, in: try walk.plan()))
        let taken = try #require(draft.value)
        #expect(taken.title == Title("Alien")! && taken.year == 1979 && taken.outline == Self.alienRecord.overview)
        #expect(taken.externalRefs == film.externalRefs + [imdb], "the id left is not taken")
        #expect(draft.attributions == [Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)])
        #expect(try await console.store(walk, of: home, tmdb: tmdb).refusal == nil, "the edit is stored")
        #expect(held.sidecar(film.id)?.attributions == draft.attributions)

        let set = try await compare(collection.id)
        #expect(set.reading == "Wikidata's item Q8091")
        #expect(set.differences == [.title("Alien Collection"), .outline("Ripley.", record: "8091")])
    }

    /// A container with no Wikidata id anywhere cannot be read; one beneath a series is read against its
    /// specials, its items' order and missing ids taken from Wikidata's; and a missing episode Wikidata
    /// has nothing before goes last.
    @Test func aComparisonSaysWhyItCannotReadAContainer() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var first = Self.episode("Q3101", "The Five Doctors")
        first.refs.append(ExternalRef(provider: .imdb, value: "tt0085213"))
        let second = Self.episode("Q3102", "Dimensions in Time")
        func entry(_ id: String, _ episode: Wikidata.Work) -> Entry {
            .leaf(Entry.Leaf(id: ItemID(id)!, type: .episode, externalRefs: [episode.item]))
        }
        var anniversaries = Container(
            id: ContainerID("00000000000000d5")!,
            type: .serial,
            title: Title("Anniversaries")!
        )
        anniversaries.sequences = [Sequence(id: "parts", items: [entry("dimensions", second), entry("five", first)])]
        var arc = Container(id: ContainerID("00000000000000d3")!, type: .arc, title: Title("The Specials")!)
        arc.sequences = [
            Sequence(
                id: "parts",
                items: [.child(Entry.Child(id: ItemID("anniversaries")!, container: anniversaries.id))]
            )
        ]
        var series = Container(
            id: ContainerID("00000000000000d1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q34316")]
        )
        series.sequences = [
            Sequence(id: "arcs", items: [.child(Entry.Child(id: ItemID("specials")!, container: arc.id))])
        ]
        let orphan = Container(id: ContainerID("00000000000000d6")!, type: .season, title: Title("Season 14")!)
        var nothing = Container(id: ContainerID("00000000000000d7")!, type: .serial, title: Title("Shada")!)
        nothing.sequences = [
            Sequence(
                id: "parts",
                items: [
                    .leaf(
                        Entry.Leaf(
                            id: ItemID("one")!,
                            type: .episode,
                            externalRefs: [ExternalRef(provider: .imdb, value: "tt9999999")]
                        )
                    )
                ]
            )
        ]
        var season = Container(
            id: ContainerID("00000000000000d8")!,
            type: .season,
            title: Title("Season 14")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q14")]
        )
        let robots = Self.episode("Q1001", "The Robots of Death")
        let talons = Self.episode("Q1002", "The Talons of Weng-Chiang")
        season.sequences = [Sequence(id: "episodes", items: [entry("talons", talons)])]
        series.sequences.append(
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s14")!, container: season.id))])
        )
        let held = HeldLibrary([series, arc, anniversaries, orphan, nothing, season])
        let (console, home) = try await Self.smddbConsole(held)
        var wikidata = FakeWikidata()
        wikidata.series["Q34316"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q34316", title: "Doctor Who"),
            seasons: [],
            specials: [first, second]
        )
        wikidata.add(Self.season("Q14", 14, "Season 14", [robots, talons]), to: "Q34316")
        func compare(_ id: ContainerID) async throws -> ReviewWalk.Comparison {
            try await console.compare(id.value, in: "tv", of: home, from: database, wikidata: wikidata, tmdb: nil)
        }

        let reasons = [
            (orphan, "Season 14 carries no Wikidata id, nothing above it does, and none of its items does"),
            (nothing, "Shada carries no Wikidata id, nothing above it does, and none of its items does"),
        ]
        for (container, reason) in reasons {
            let error = await #expect(throws: AdminConsole.NoReading.self) { try await compare(container.id) }
            #expect(error?.reason == reason)
        }

        let compared = try await compare(anniversaries.id)
        #expect(compared.reading == "through Doctor Who, Wikidata's item Q34316")
        let imdb = ExternalRef(provider: .imdb, value: "tt0085213")
        #expect(
            compared.differences == [
                .reference(item: "five", imdb), .order(sequence: "parts", items: ["five", "dimensions"]),
            ]
        )
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: nil)
        let walk = try await walking.walk(anniversaries.id.value, choosing: Set(compared.differences.map(\.id)))
        let taken = try #require(Self.edit(of: anniversaries.id.value, in: try walk.plan())?.value)
        #expect(taken.sequences[0].items.map(\.id?.value) == ["five", "dimensions"])
        #expect(taken.sequences[0].items[0].externalRefs == [first.item, imdb])

        let fourteen = try await compare(season.id)
        #expect(fourteen.differences == [.episode(robots, after: nil)])
        var gained = try await walking.walk(season.id.value, choosing: ["episode:Q1001"])
        try await walking.confirmDrafted(in: &gained)
        let items = try #require(Self.edit(of: season.id.value, in: try gained.plan())?.value).sequences[0].items
        #expect(items.map(\.externalRefs) == [[talons.item], []])
        #expect(
            items.last?.childContainer.flatMap { gained.container($0.value) }?.externalRefs == [robots.item],
            "with nothing before it at Wikidata, a container of its own, last"
        )
    }

    /// A held series read against Wikidata and TMDb says each step as it goes, counting what each step
    /// asks, and lists the specials nothing covers before their suggestions are read; what it ends with
    /// is what it told.
    @Test func aComparisonSaysEachStepAsItGoesWithWhatItHasFound() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let specials = (0..<9).map { Self.episode("Q\(3300 + $0)", "Special \($0 + 1)") }
        var series = Container(
            id: ContainerID("00000000000000f1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q34316"), ExternalRef(provider: .tmdb, value: "121"),
            ]
        )
        series.sequences = [Sequence(id: "seasons", items: [])]
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series]))
        var wikidata = FakeWikidata()
        wikidata.series["Q34316"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q34316", title: "Doctor Who", refs: series.externalRefs),
            seasons: [],
            specials: specials
        )
        wikidata.add(Self.season("Q14", 14, "Season 14", []), to: "Q34316")
        wikidata.add(Self.season("Q15", 15, "Season 15", []), to: "Q34316")
        let tmdb = FakeTMDb(series: [121: TMDb.Series(id: 121, name: "Doctor Who")])
        let told = Mutex<[(AdminConsole.StepProgress, ReviewWalk.Comparison)]>([])
        let compared = try await console.compare(
            series.id.value,
            in: "tv",
            of: home,
            from: database,
            wikidata: wikidata,
            tmdb: tmdb,
            progress: { step, found in told.withLock { $0.append((step, found)) } }
        )
        let steps = told.withLock { $0 }
        var said: [String] = []
        for (step, _) in steps where said.last != step.step { said.append(step.step) }
        #expect(
            said == [
                "Reading Wikidata", "Looking for Wikidata's seasons in the library",
                "Reading TMDb's outline and artwork", "Looking for the series' specials in the library",
                "Suggesting where the specials go",
            ]
        )
        let counted = [
            "Looking for Wikidata's seasons in the library": 2, "Looking for the series' specials in the library": 9,
            "Suggesting where the specials go": 9,
        ]
        for (step, total) in counted {
            let told = steps.filter { $0.0.step == step }.map(\.0)
            #expect(told.map(\.done) == Array(0...total) && told.allSatisfy { $0.total == total }, "\(step)")
        }
        func unassigned(_ comparison: ReviewWalk.Comparison) -> [String] {
            comparison.differences.compactMap { if case .special(let special) = $0 { special.id } else { nil } }
        }
        let suggesting = steps.filter { $0.0.step == "Suggesting where the specials go" }.map(\.1)
        #expect(
            suggesting.allSatisfy { unassigned($0) == specials.map(\.id) && $0.suggestions.isEmpty },
            "listed while their suggestions are read"
        )
        #expect(unassigned(compared) == specials.map(\.id))
        #expect(compared.differences.filter { if case .child = $0 { true } else { false } }.count == 2)
        #expect(compared.noContent == nil, "TMDb answered, with nothing to offer")
    }

    /// A held series' specials nothing covers are taken into every placement, here and in the
    /// containers the library holds, with a declined one placed after all losing its decline; the
    /// series' own fields, its missing id, and a season it lacks are taken with them.
    @Test func aHeldSeriesSpecialsAreTakenIntoEveryPlacement() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let specials = (0..<11).map { Self.episode("Q\(3200 + $0)", "Special \($0 + 1)") }
        let (here, there, extraHere, extraThere, own, duplicateHere, duplicateThere) = (
            specials[0], specials[1], specials[2], specials[3], specials[4], specials[5], specials[6]
        )
        let (newBreakout, heldBreakout, declined, undeclined) = (specials[7], specials[8], specials[9], specials[10])
        var season = Container(
            id: ContainerID("00000000000000e2")!,
            type: .season,
            title: Title("Season 14")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q14")]
        )
        season.sequences = [Sequence(id: "episodes", items: [])]
        var series = Container(
            id: ContainerID("00000000000000e1")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [
                ExternalRef(provider: .wikidata, value: "Q34316"), ExternalRef(provider: .tmdb, value: "121"),
            ]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("s14")!, container: season.id))])
        ]
        var sofa = Container(id: ContainerID("00000000000000e3")!, type: .series, title: Title("Behind the Sofa")!)
        sofa.sequences = [Sequence(id: "episodes", items: [])]
        var film = Container(id: ContainerID("00000000000000e4")!, type: .movie, title: Title("The Five Doctors")!)
        film.sequences = [Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie))])]
        let held = HeldLibrary([season, sofa])
        held.sidecars.withLock {
            $0[series.id.value] = try! SidecarFile.data(for: Sidecar(container: series, declined: [undeclined.item]))
        }
        held.file(Sidecar(container: film), in: "films")
        let (console, home) = try await Self.smddbConsole(held)
        var wikidata = FakeWikidata()
        wikidata.series["Q34316"] = Wikidata.Series(
            work: Wikidata.Work(
                id: "Q34316",
                title: "Doctor Who",
                year: 1963,
                refs: series.externalRefs + [ExternalRef(provider: .tvdb, value: "76107")]
            ),
            seasons: [],
            specials: specials
        )
        wikidata.add(Self.season("Q14", 14, "Season 14", []), to: "Q34316")
        wikidata.add(Self.season("Q15", 15, "Season 15", []), to: "Q34316")
        let tmdb = FakeTMDb(series: [121: TMDb.Series(id: 121, name: "Doctor Who", overview: "A time traveller.")])
        let walking = Walking(console: console, home: home, database: database, wikidata: wikidata, tmdb: tmdb)

        var walk = try await console.startWalk(at: series.id.value, in: "tv", of: home)
        try await walking.read(series.id.value, in: &walk)
        let compared = try #require(walk.stops[series.id.value]?.comparison)
        #expect(walk.declined.map(\.id) == [undeclined.id])
        #expect(walk.unassigned.map(\.id) == specials.dropLast().map(\.id), "beside every stop, not the series' own")
        #expect(compared.differences.contains(.child(Wikidata.Summary(id: "Q15", ordinal: 15, title: "Season 15"))))
        #expect(!compared.differences.contains { $0.id == "child:Q14" }, "the season the library holds")
        let confidential = Container(
            id: try await database.provisionalID(),
            type: .series,
            title: Title("Confidential")!,
            listed: false
        )
        let ownID = try await database.provisionalID()
        let home14 = season.id.value
        let atTheSeries: [String: SpecialPlacement] = [
            here.id: .entry(in: series.id.value),
            extraHere.id: .extra(of: series.id.value, type: EntryType.featurette.rawValue),
            own.id: .child(of: series.id.value, id: ownID.value, type: ContainerType.serial.rawValue),
            duplicateHere.id: .duplicate(
                home: film.id.value,
                item: "feature",
                library: "films",
                from: series.id.value,
                asExtra: true
            ),
            declined.id: .declined,
            undeclined.id: .extra(of: series.id.value, type: EntryType.trailer.rawValue),
        ]
        for (special, placement) in atTheSeries { walk.place(special, placement) }
        walk.place(
            newBreakout.id,
            .breakout(confidential.id.value, from: series.id.value, asExtra: true),
            companion: confidential
        )
        try await walking.confirm(confidential.id.value, in: &walk)
        try await walking.confirm(
            series.id.value,
            choosing: ["year", "outline", "ref::tvdb:76107"],
            in: &walk
        )
        #expect(walk.next == home14)
        let atTheSeason: [String: SpecialPlacement] = [
            there.id: .entry(in: home14),
            extraThere.id: .extra(of: home14, type: EntryType.interview.rawValue),
            duplicateThere.id: .duplicate(
                home: film.id.value,
                item: "feature",
                library: "films",
                from: home14,
                asExtra: false
            ),
            heldBreakout.id: .breakout(sofa.id.value, from: home14, asExtra: false),
        ]
        try await walking.read(home14, in: &walk)
        for (special, placement) in atTheSeason { walk.place(special, placement) }
        try await walking.confirm(home14, in: &walk)
        #expect(walk.unassigned.isEmpty && walk.state(of: home14) == .willEdit)
        for new in [ownID.value, Special(episode: there).containerID.value] {
            try await walking.confirm(new, choosing: walk.stops[new]?.chosen ?? [], in: &walk)
        }

        let plan = try walk.plan()
        #expect(
            plan.steps.map(\.id).filter { !$0.hasPrefix("held:") } == [
                "create:\(confidential.id)", "edit:\(series.id)", "create:\(ownID)", "edit:\(home14)",
                "create:\(Special(episode: there).containerID)",
            ],
            "the companion first, then each stop's edit, each followed by the containers it names"
        )
        #expect(
            plan.steps.filter { $0.id.hasPrefix("held:") }.map(\.described) == [
                "add the special's id to feature of \(film.id) in films",
                "add the special's id to feature of \(film.id) in films",
                "add an entry to \(sofa.id) in tv",
            ]
        )
        #expect(plan.steps.firstIndex { $0.id.hasPrefix("held:") } == 1, "before the edits that refer to them")
        // Named as a walk kept on this Mac recorded them stored: each library, container, item and ref.
        let feature = "held:films/\(film.id)/feature/wikidata:"
        let heldIDs = plan.steps.filter { $0.id.hasPrefix("held:") }.map(\.id)
        #expect(heldIDs == [feature + "Q3205", feature + "Q3206", "held:tv/\(sofa.id)/special-9-q3208/"])
        let draft = try #require(Self.edit(of: series.id.value, in: plan))
        let taken = try #require(draft.value)
        #expect(taken.year == 1963 && taken.outline == "A time traveller.")
        #expect(taken.externalRefs.contains(ExternalRef(provider: .tvdb, value: "76107")))
        #expect(taken.sequences[0].items.map(\.externalRefs) == [[], [here.item], []])
        #expect(taken.sequences[0].items.last?.childContainer == ownID, "naming the container of its own")
        #expect(
            taken.extras.map(\.type) == [.featurette, nil, nil, .trailer],
            "the extra, the duplicate's and the breakout's refs, and the special placed after all"
        )
        #expect(draft.declined == [declined.item], "the decline placed after all goes")

        let stored = try await console.store(walk, of: home, tmdb: tmdb)
        #expect(stored.refusal == nil && stored.stored.count == plan.steps.count)
        #expect(held.container(confidential.id)?.sequences.flatMap(\.items).map(\.externalRefs) == [[newBreakout.item]])
        #expect(held.container(sofa.id)?.sequences.flatMap(\.items).map(\.externalRefs) == [[heldBreakout.item]])
        #expect(held.container(ownID)?.sequences.flatMap(\.items).map(\.externalRefs) == [[own.item]])
        let madeSeason = try #require(held.container(season.id))
        #expect(
            Self.ids(madeSeason.sequences[0].items, in: held.container) == [[there.item], [], []],
            "the special an episode container of its own in the season's run"
        )
        #expect(
            madeSeason.sequences[0].items.compactMap(\.reference).map(\.container) == [film.id, sofa.id],
            "referring to the film's item and the breakout's entry"
        )
        #expect(madeSeason.extras.map(\.type) == [.interview] && madeSeason.extras[0].externalRefs == [extraThere.item])
        #expect(
            held.container(film.id)?.sequences[0].items[0].externalRefs == [duplicateHere.item, duplicateThere.item]
        )
        #expect(held.sidecar(series.id)?.declined == [declined.item])
    }

    // MARK: Walks

    /// Wikidata's and TMDb's answers for a walk, and the series they are about.
    private struct Fakes {
        var wikidata = FakeWikidata()
        var tmdb = FakeTMDb()
        var series = "Q121"

        /// The series' specials, as Wikidata files them beneath it and in no season.
        var specials: [Wikidata.Work] {
            get { wikidata.series[series]?.specials ?? [] }
            set { wikidata.series[series]?.specials = newValue }
        }

        /// Gives an episode, wherever Wikidata holds it, more of the ids it holds for it.
        mutating func give(_ refs: [ExternalRef], to episode: String) {
            func given(_ work: Wikidata.Work) -> Wikidata.Work {
                var work = work
                if work.id == episode { work.refs += refs }
                return work
            }
            for (id, season) in wikidata.seasons {
                wikidata.seasons[id]?.members = season.members.map { member in
                    switch member {
                    case .episode(let work): .episode(given(work))
                    case .serial(let serial):
                        .serial(Wikidata.Serial(work: serial.work, parts: serial.parts.map(given)))
                    }
                }
            }
            for (id, serial) in wikidata.serials { wikidata.serials[id]?.parts = serial.parts.map(given) }
        }
    }

    /// A held series of three seasons, each holding serials, with Wikidata's item for each and TMDb's
    /// records of the series and its seasons, for walks.
    private static func walkedSeries() -> (series: Container, seasons: [Container], serials: [Container], fakes: Fakes)
    {
        let serials = (1...4).map { number in
            var serial = Container(
                id: ContainerID(String(format: "%016x", 0x1b0 + number))!,
                type: .serial,
                title: Title("Serial \(number)")!
            )
            serial.sequences = [
                Sequence(
                    id: "parts",
                    items: [
                        .leaf(
                            Entry.Leaf(
                                id: ItemID("part-one")!,
                                type: .episode,
                                externalRefs: [ExternalRef(provider: .wikidata, value: "Q\(5000 + number)")]
                            )
                        )
                    ]
                )
            ]
            return serial
        }
        // Held in an order their ids do not sort in, which is the order the walk keeps.
        let seasons = [(3, [serials[3]]), (1, [serials[0], serials[1]]), (2, [serials[2]])].map { number, beneath in
            var season = Container(
                id: ContainerID(String(format: "%016x", 0x1a0 + number))!,
                type: .season,
                title: Title("Season \(number)")!,
                externalRefs: [ExternalRef(provider: .wikidata, value: "Q\(900 + number)")]
            )
            season.sequences = [
                Sequence(
                    id: "stories",
                    items: beneath.map {
                        .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                    }
                )
            ]
            return season
        }
        let refs = [ExternalRef(provider: .wikidata, value: "Q121"), ExternalRef(provider: .tmdb, value: "121")]
        var series = Container(
            id: ContainerID("00000000000001a0")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: refs
        )
        series.sequences = [
            Sequence(
                id: "seasons",
                items: seasons.map {
                    .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
                }
            )
        ]
        var fakes = Fakes()
        fakes.wikidata.series["Q121"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q121", title: "Doctor Who", refs: refs),
            seasons: []
        )
        fakes.tmdb.series[121] = TMDb.Series(id: 121, name: "Doctor Who")
        for number in 1...3 {
            let episodes = serials.indices.filter {
                seasons[[1, 2, 0][number - 1]].childContainerIDs.contains(serials[$0].id)
            }
            .map { Self.episode("Q\(5001 + $0)", "Part One") }
            fakes.wikidata.add(
                Self.season("Q\(900 + number)", number, "Season \(number)", episodes, tmdb: 900 + number),
                to: "Q121"
            )
            fakes.tmdb.add(season: 900 + number, number: number, of: 121)
        }
        return (series, [seasons[1], seasons[2], seasons[0]], serials, fakes)
    }

    /// Confirming a series with nothing ticked records it as looked at and queues each season the library
    /// holds beneath it, in the order its children list them, which is Wikidata's rather than its sequence's;
    /// confirming a season queues its serials ahead of the next season, so the walk goes depth first, and
    /// a stop never read queues what is beneath it in its sequence's order.
    @Test func confirmingAStopQueuesTheContainersBeneathItInTheTreesOrder() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, seasons, serials, fakes) = Self.walkedSeries()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + seasons + serials))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await console.startWalk(at: series.id.value, in: "tv", of: home)
        #expect(walk.order == [series.id.value] && walk.state(of: series.id.value) == .pending)
        #expect(walk.series == series.id.value)
        try await walking.confirm(series.id.value, in: &walk)
        #expect(walk.state(of: series.id.value) == .unchanged)
        let held = seasons.map(\.id.value)
        #expect(series.childContainerIDs.map(\.value) == [held[2], held[0], held[1]], "its sequence holds 3, 1, 2")
        #expect(walk.order == [series.id.value] + held, "as its children list them, in Wikidata's order")
        #expect(walk.stops[held[0]]?.title == "Season 1" && walk.stops[held[0]]?.parent == series.id.value)
        #expect(held.allSatisfy { walk.state(of: $0) == .pending && walk.stops[$0]?.comparison == nil })
        #expect(walk.next == held[0], "and none of them read until it is opened")

        try await walking.confirm(held[1], in: &walk)
        #expect(walk.next == held[0])
        try await walking.confirm(held[0], in: &walk)
        #expect(
            walk.order == [series.id.value, held[0]] + serials[0...1].map(\.id.value) + [
                held[1], serials[2].id.value, held[2],
            ]
        )
        #expect(walk.next == serials[0].id.value, "the season's serials before the next season")

        // A stop never read, confirmed as it is, takes nothing and still queues what is beneath it.
        walk.confirm(held[2], beneath: try await console.stops(beneath: held[2], in: walk, of: home))
        #expect(walk.stops[held[2]]?.comparison == nil && walk.state(of: held[2]) == .unchanged)
        #expect(walk.order.last == serials[3].id.value)
        #expect(try walk.plan().steps.isEmpty)
    }

    /// Confirming a stop says it is as it should be, so any change to its choices makes it pending again,
    /// with the choices kept; one that changes nothing leaves it confirmed, and unconfirming it does what
    /// a change would. A change made at a held season to what it hands a serial beneath makes both pending.
    @Test func anyChangeToAConfirmedStopMakesItPendingAgain() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        walk.identify(season.id.value, as: "Q6981")
        walk.read(
            try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let (stop, held) = (season.id.value, serial.id.value)
        let evil = Array(episodes[4..<8].map(\.id))
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        #expect(walk.state(of: stop) == .willEdit, "its Wikidata id taken")

        walk.choose("ref::wikidata:Q6981", true, at: stop)
        #expect(walk.state(of: stop) == .willEdit, "ticked as it was, nothing changes")
        walk.choose("episode:\(evil[0])", true, at: stop)
        #expect(walk.state(of: stop) == .pending && walk.stops[stop]?.chosen.contains("episode:\(evil[0])") == true)
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        walk.unconfirm(stop)
        #expect(walk.state(of: stop) == .pending && walk.stops[stop]?.chosen.contains("episode:\(evil[0])") == true)

        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        walk.group(evil, at: stop, into: "00000000000001d3", type: .serial, title: Title("Planet of Evil")!)
        #expect(walk.state(of: stop) == .pending, "grouped")
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        walk.title(evil, at: stop, as: "Part")
        #expect(walk.state(of: stop) == .pending, "titled")

        walk.ungroup("00000000000001d3", at: stop)
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        walk.read(
            try await console.compare(
                held,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        try await walking.confirm(held, in: &walk)
        #expect(walk.state(of: held) == .unchanged)
        walk.add([evil[1]], toHeld: held, at: stop)
        #expect(walk.state(of: stop) == .pending && walk.state(of: held) == .pending, "handed: both")
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        try await walking.confirm(held, choosing: ["episode:\(evil[1])"], in: &walk)
        try await walking.confirmDrafted(in: &walk)
        #expect(walk.state(of: held) == .willEdit, "naming the episode's own container")
        walk.group([evil[1]], at: stop, into: "00000000000001d4", type: .serial, title: Title("Evil")!)
        #expect(walk.state(of: held) == .pending, "taken back from it to be grouped")
    }

    /// A stop's children are queued, and a new season named in its series, in the order the stop's
    /// children list them, whatever their ids: a season Wikidata puts between two the library holds goes
    /// between them, and a held season's groups follow their first episodes.
    @Test func aStopsChildrenAreInTheOrderItsChildrenListThem() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        let (one, two, three) = (seasons[0], seasons[1], seasons[2])
        series.sequences[0].items = [one, three].map {
            .child(Entry.Child(id: ItemID(Slug.make(from: $0.title.rawValue))!, container: $0.id))
        }
        let library = [series, one, three] + serials.filter { !two.childContainerIDs.contains($0.id) }
        let (console, home) = try await Self.smddbConsole(HeldLibrary(library))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value, choosing: ["child:Q902"])
        let new = try #require(walk.drafts.keys.first)
        #expect(walk.stops[series.id.value]?.children == [one.id.value, new, three.id.value])
        try await walking.confirm(new, choosing: walk.stops[new]?.chosen ?? [], in: &walk)
        let edit = try #require(Self.edit(of: series.id.value, in: try walk.plan())?.value)
        #expect(edit.childContainerIDs.map(\.value) == [one.id.value, new, three.id.value], "named between them")

        let (held, heldSeason, serial, unmatched, episodes) = Self.unmatchedSeason()
        let (zygons, later) = try await Self.smddbConsole(HeldLibrary([held, heldSeason, serial]))
        let walkingUnmatched = Walking(console: zygons, home: later, database: database, unmatched)
        var grouped = try await walkingUnmatched.walk(held.id.value)
        let stop = heldSeason.id.value
        try await walkingUnmatched.confirm(stop, in: &grouped)
        grouped.identify(stop, as: "Q6981")
        grouped.read(
            try await zygons.compare(
                stop,
                in: "tv",
                of: later,
                from: database,
                wikidata: unmatched.wikidata,
                tmdb: unmatched.tmdb,
                identified: grouped.identified
            )
        )
        let (evil, pyramids) = ("00000000000001d3", "00000000000001c0")
        grouped.group(
            episodes[8...].map(\.id),
            at: stop,
            into: pyramids,
            type: .serial,
            title: Title("Pyramids of Mars")!
        )
        grouped.group(episodes[4..<8].map(\.id), at: stop, into: evil, type: .serial, title: Title("Planet of Evil")!)
        try await walkingUnmatched.confirm(stop, choosing: grouped.stops[stop]?.chosen ?? [], in: &grouped)
        #expect(grouped.stops[stop]?.children == [serial.id.value, evil, pyramids], "by their first parts")
    }

    /// A special placed as an entry of a season while the season's stop is open leaves the unassigned,
    /// and is stored in the season's edit carrying its references; the series no longer lists it. A walk
    /// rooted at the season has the series' specials beside it too.
    @Test func aSpecialPlacedAtAStopIsStoredInThatContainersEdit() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        let k9 = Self.episode("Q3501", "K9 and Company")
        fakes.specials = [k9]
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let season = seasons[0].id.value

        var walk = try await walking.walk(series.id.value)
        #expect(walk.unassigned.map(\.id) == [k9.id])
        try await walking.read(season, in: &walk)
        walk.place(k9.id, .entry(in: season, sequence: "stories", position: 1))
        #expect(walk.unassigned.isEmpty && walk.placed(in: season).map(\.id) == [k9.id])
        let made = Special(episode: k9).containerID
        try await walking.confirm(season, in: &walk)
        #expect(walk.state(of: season) == .unchanged, "its container a stop of its own, not confirmed yet")
        try await walking.confirm(made.value, choosing: walk.stops[made.value]?.chosen ?? [], in: &walk)
        #expect(walk.state(of: season) == .willEdit, "a placement is an edit")
        walk.place(k9.id, nil)
        #expect(walk.unassigned.map(\.id) == [k9.id], "and unplaced, it is back")
        #expect(walk.state(of: season) == .pending, "and the season pending again, as any change makes it")
        walk.place(k9.id, .entry(in: season, sequence: "stories", position: 1))
        #expect(Self.edit(of: season, in: try walk.plan()) == nil, "nothing of it stored until confirmed again")
        try await walking.confirm(season, in: &walk)
        #expect(walk.state(of: season) == .willEdit)

        let stored = try await console.store(walk, of: home, tmdb: fakes.tmdb)
        #expect(stored.refusal == nil && stored.stored.map(\.id) == ["edit:\(season)", "create:\(made)"])
        let items = try #require(held.container(seasons[0].id)?.sequences[0].items)
        #expect(items[1].childContainer == made, "an episode container among the serials, where it was placed")
        #expect(held.container(made)?.type == .episode && held.container(made)?.externalRefs == [k9.item])
        let again = try await console.compare(
            series.id.value,
            in: "tv",
            of: home,
            from: database,
            wikidata: fakes.wikidata,
            tmdb: fakes.tmdb
        )
        #expect(!again.differences.contains { if case .special = $0 { true } else { false } }, "no longer unassigned")

        var below = try await console.startWalk(at: season, in: "tv", of: home)
        #expect(below.series == series.id.value)
        let k10 = Self.episode("Q3502", "Dimensions in Time")
        fakes.specials = [k9, k10]
        below.pool(
            try await console.specials(
                of: series.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata
            )
        )
        #expect(below.unassigned.map(\.id) == [k10.id], "the series' specials, read through the series above")
        below.place(k10.id, .declined)
        try await walking.confirm(season, in: &below)
        #expect(try below.plan().steps.map(\.id) == ["decline:\(series.id)"], "the series, no stop, declines it")
        #expect(try await console.store(below, of: home, tmdb: fakes.tmdb).refusal == nil)
        #expect(held.sidecar(series.id)?.declined == [k10.item])
    }

    /// A confirmed season opened again shows its ticks as they were left; one more ticked is kept only
    /// once the season is confirmed again, which replaces its pending change.
    @Test func aConfirmedStopOpenedAgainKeepsWhatWasChosen() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.give(
            [ExternalRef(provider: .imdb, value: "tt0005001"), ExternalRef(provider: .tvdb, value: "5001")],
            to: "Q5001"
        )
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + seasons + serials))
        let walking = Walking(console: console, home: home, database: database, fakes)
        let serial = serials[0].id.value
        let (imdb, tvdb) = ("ref:part-one:imdb:tt0005001", "ref:part-one:tvdb:5001")

        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(seasons[0].id.value, in: &walk)
        try await walking.read(serial, in: &walk)
        #expect(Set(walk.stops[serial]?.comparison?.differences.map(\.id) ?? []) == [imdb, tvdb])
        try await walking.confirm(serial, choosing: [imdb], in: &walk)
        #expect(Self.edit(of: serial, in: try walk.plan())?.value?.sequences[0].items[0].externalRefs.count == 2)

        #expect(walk.stops[serial]?.chosen == [imdb], "opened again, as it was left")
        walk.stops[serial]?.chosen.insert(tvdb)
        #expect(
            Self.edit(of: serial, in: try walk.plan())?.value?.sequences[0].items[0].externalRefs.count == 2,
            "ticked, not yet kept"
        )
        walk.confirm(serial, beneath: try await console.stops(beneath: serial, in: walk, of: home))
        let refs = Self.edit(of: serial, in: try walk.plan())?.value?.sequences[0].items[0].externalRefs
        #expect(refs?.map(\.provider) == [.wikidata, .imdb, .tvdb], "both, in one edit, in the reading's order")
    }

    /// A walk stored with stops it never opened, or opened and never confirmed, stores only what its
    /// confirmed stops took.
    @Test func aWalkStoresOnlyWhatWasConfirmed() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.tmdb.series[121]?.overview = "A time traveller."
        fakes.tmdb.seasons["121/1"]?.overview = "The first."
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let before = held.sidecars.withLock { $0 }

        var walk = try await walking.walk(series.id.value, choosing: ["outline"])
        try await walking.read(seasons[0].id.value, in: &walk)
        walk.stops[seasons[0].id.value]?.chosen = ["outline"]
        #expect(try walk.plan().steps.map(\.id) == ["edit:\(series.id)"])
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let after = held.sidecars.withLock { $0 }
        #expect(after.filter { before[$0.key] != $0.value }.map(\.key) == [series.id.value])
        #expect(held.container(series.id)?.outline == "A time traveller.")
    }

    /// The store lists every edit before it makes any, and the silo refusing the second of three stops it
    /// there: the first is stored, each step is said as the store's record says it, and the walk keeps the
    /// second and third, stored again as a store of their own under a new key.
    @Test func aWalksStoreStopsAtTheFirstRefusal() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.tmdb.series[121]?.overview = "A time traveller."
        fakes.wikidata.seasons["Q901"]?.work.title = "Refused"
        fakes.tmdb.seasons["121/2"]?.overview = "The second."
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let (one, two) = (seasons[0].id.value, seasons[1].id.value)

        var walk = try await walking.walk(series.id.value, choosing: ["outline"])
        try await walking.confirm(one, choosing: ["title"], in: &walk)
        try await walking.confirm(two, choosing: ["outline"], in: &walk)
        let plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["edit:\(series.id)", "edit:\(one)", "edit:\(two)"])
        #expect(
            plan.steps.map(\.described) == [
                "edit Doctor Who: its outline", "edit Season 1: its title", "edit Season 2: its outline",
            ]
        )

        let told = Mutex<[AdminConsole.StepProgress]>([])
        held.stepwise.withLock { $0 = true }
        let stored = try await console.store(walk, of: home, tmdb: fakes.tmdb, pollingEvery: .milliseconds(1)) {
            step in told.withLock { $0.append(step) }
        }
        #expect(stored.stored.map(\.id) == ["edit:\(series.id)"])
        #expect(stored.refusal == "the validator refuses it")
        #expect(
            told.withLock { $0 } == [
                AdminConsole.StepProgress("edit Doctor Who: its outline", done: 0, of: 3),
                AdminConsole.StepProgress("edit Season 1: its title", done: 1, of: 3),
            ],
            "each step said as it is begun, and none past the refusal"
        )
        #expect(stored.rest.map(\.id) == ["edit:\(one)", "edit:\(two)"])
        #expect(try stored.walk.plan().steps.map(\.id) == ["edit:\(one)", "edit:\(two)"], "kept, to be stored again")
        #expect(stored.walk.sending == nil, "and its key freed")
        #expect(held.container(series.id)?.outline == "A time traveller.")
        #expect(held.container(seasons[1].id)?.outline == nil)

        _ = try await console.store(stored.walk, of: home, tmdb: fakes.tmdb, pollingEvery: .milliseconds(1))
        let sent = held.sent.withLock { $0 }
        #expect(sent.count == 2 && sent[1].key != sent[0].key, "stored again under a new key")
        #expect(
            sent[1].steps.compactMap { Self.editing($0)?.container } == [one, two],
            "with the second and third steps alone"
        )
    }

    /// A store whose answer never arrived is asked after under its key, not sent again: each step is
    /// made once.
    @Test func aStoreWhoseAnswerNeverArrivedIsAskedAfter() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.tmdb.series[121]?.overview = "A time traveller."
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let walk = try await walking.walk(series.id.value, choosing: ["outline"])

        held.losing.withLock { $0 = 1 }
        let stored = try await console.store(walk, of: home, tmdb: fakes.tmdb, pollingEvery: .milliseconds(1))
        #expect(stored.refusal == nil && stored.stored.map(\.id) == ["edit:\(series.id)"])
        #expect(held.sent.withLock { $0 }.count == 1, "sent once, and asked after when its answer was lost")
        #expect(held.container(series.id)?.outline == "A time traveller.")
    }

    /// A walk kept while its store is under way, opened again, asks after the store under the key kept
    /// with it, says its step as the silo's record does, and does not send it again.
    @Test func aWalkKeptWhileItsStoreIsUnderWayAsksAfterIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.tmdb.series[121]?.overview = "A time traveller."
        fakes.tmdb.seasons["121/1"]?.overview = "The first."
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let one = seasons[0].id.value
        var walk = try await walking.walk(series.id.value, choosing: ["outline"])
        try await walking.confirm(one, choosing: ["outline"], in: &walk)

        // The silo takes the store, and then no answer of its arrives until the console gives up.
        held.stepwise.withLock { $0 = true }
        held.losing.withLock { $0 = 6 }
        await #expect(throws: URLError.self) {
            try await console.store(walk, of: home, tmdb: fakes.tmdb, pollingEvery: .milliseconds(1))
        }
        let kept = try #require(console.reviewWalks.walk(rootedAt: series.id.value, in: "tv", of: home.id))
        let key = try #require(kept.sending?.first?.key)
        #expect(held.sent.withLock { $0 }.map(\.key) == [key], "kept under the key it was sent with")

        let told = Mutex<[AdminConsole.StepProgress]>([])
        let stored = try await console.store(kept, of: home, tmdb: fakes.tmdb, pollingEvery: .milliseconds(1)) {
            step in told.withLock { $0.append(step) }
        }
        #expect(stored.refusal == nil && stored.walk.sending == nil)
        #expect(held.sent.withLock { $0 }.map(\.key) == [key], "and not sent again")
        #expect(
            told.withLock { $0 } == [
                AdminConsole.StepProgress("edit Season 1: its outline", done: 1, of: 2),
                AdminConsole.StepProgress("Stored", done: 2, of: 2),
            ],
            "said as the record says it, and then that it is stored"
        )
        #expect(held.container(seasons[0].id)?.outline == "The first.")
    }

    /// A special placed as the duplicate of an item a confirmed stop holds is made in that stop's own
    /// edit, beside what the stop took, so the store makes one edit of it and refuses neither.
    @Test func anEditOfAConfirmedStopIsPartOfThatStopsEdit() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        let omnibus = Self.episode("Q3601", "Serial 1: Omnibus")
        fakes.specials = [omnibus]
        fakes.give([ExternalRef(provider: .imdb, value: "tt0005001")], to: "Q5001")
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let (season, serial) = (seasons[0].id.value, serials[0].id.value)

        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season, in: &walk)
        try await walking.confirm(serial, choosing: ["ref:part-one:imdb:tt0005001"], in: &walk)
        try await walking.read(season, in: &walk)
        walk.place(
            omnibus.id,
            .duplicate(home: serial, item: "part-one", library: "tv", from: season, asExtra: true)
        )
        #expect(walk.state(of: season) == .pending, "placed there, the season is pending again")
        try await walking.confirm(season, in: &walk)
        let plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["edit:\(season)", "edit:\(serial)"], "no edit of the serial of its own")
        let refs = Self.edit(of: serial, in: plan)?.value?.sequences[0].items[0].externalRefs
        #expect(
            refs == [
                ExternalRef(provider: .wikidata, value: "Q5001"), ExternalRef(provider: .imdb, value: "tt0005001"),
                omnibus.item,
            ]
        )

        let stored = try await console.store(walk, of: home, tmdb: fakes.tmdb)
        #expect(stored.refusal == nil)
        #expect(held.container(serials[0].id)?.sequences[0].items[0].externalRefs == refs)
        #expect(held.container(seasons[0].id)?.extras.compactMap(\.reference).map(\.item.value) == ["part-one"])
    }

    // MARK: Alternatives and companions

    /// The walked series with its first season's first serial, The Daleks, holding four episodes and an
    /// alternate broadcast order, Wikidata's titles for them, and the specials given.
    private static func daleks(
        _ specials: [Wikidata.Work]
    ) -> (series: Container, held: [Container], serial: Container, parts: [Wikidata.Work], fakes: Fakes) {
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        let parts = ["The Dead Planet", "The Survivors", "The Escape", "The Ambush"].enumerated().map { index, title in
            Self.episode("Q\(5101 + index)", title)
        }
        func entry(_ index: Int) -> Entry {
            .leaf(Entry.Leaf(id: ItemID("part-\(index + 1)")!, type: .episode, externalRefs: [parts[index].item]))
        }
        var serial = serials[0]
        serial.title = Title("The Daleks")!
        serial.sequences = [
            Sequence(id: "parts", items: parts.indices.map(entry)),
            Sequence(id: "broadcast", items: [.ref(EntryRef(item: ItemID("part-1")!))]),
        ]
        serial.alternatives = [Alternative(id: "broadcast", sequence: "broadcast", title: "As broadcast")]
        fakes.wikidata.seasons["Q901"]?.members = parts.map { .episode($0) }
        fakes.specials = specials
        return (series, seasons + [serial] + serials.dropFirst(), serial, parts, fakes)
    }

    /// Walks to the serial: the series confirmed, and its seasons until the serial is a stop, which is
    /// read.
    private func walkToTheSerial(
        _ walking: Walking,
        _ series: Container,
        _ serial: Container
    ) async throws -> ReviewWalk {
        var walk = try await walking.walk(series.id.value)
        for season in walk.order.dropFirst() where walk.stops[serial.id.value] == nil {
            try await walking.confirm(season, in: &walk)
        }
        try await walking.read(serial.id.value, in: &walk)
        return walk
    }

    /// A special placed as a new edition of a serial is a sequence holding it alone, named by an
    /// alternative with the title given; one placed in the serial's alternate sequence goes at its
    /// position; and the serial's other sequences are unchanged.
    @Test func aSpecialPlacedAsANewEditionIsASequenceOfItsOwn() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let omnibus = Self.episode("Q3701", "The Daleks: Omnibus")
        let trailer = Self.episode("Q3702", "The Daleks: Trailer")
        let (series, contents, serial, _, fakes) = Self.daleks([omnibus, trailer])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        walk.place(omnibus.id, .edition(of: serial.id.value, title: "Omnibus"))
        walk.place(trailer.id, .entry(in: serial.id.value, sequence: "broadcast", position: 1))
        #expect(walk.placed(in: serial.id.value).count == 2)
        try await walking.confirm(serial.id.value, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)

        let made = try #require(held.container(serial.id))
        #expect(made.sequences.map(\.id) == ["parts", "broadcast", "omnibus"])
        #expect(made.sequences[0] == serial.sequences[0], "the parts are as they were")
        #expect(made.sequences[2].items.map(\.externalRefs) == [[omnibus.item]])
        #expect(made.sequences[1].items.map(\.externalRefs) == [[], [trailer.item]], "at its position")
        #expect(
            made.alternatives == [
                Alternative(id: "broadcast", sequence: "broadcast", title: "As broadcast"),
                Alternative(id: "omnibus", sequence: "omnibus", title: "Omnibus"),
            ]
        )
    }

    /// A special placed as a version of the first of a serial's four episodes is a sequence holding it
    /// first and referring to the other three, named by an alternative; the serial still holds one entry
    /// for each episode.
    @Test func aSpecialPlacedAsAVersionOfAnEpisodeRefersToTheRest() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let enhanced = Self.episode("Q3711", "The Dead Planet (Special Edition)")
        let (series, contents, serial, _, fakes) = Self.daleks([enhanced])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        walk.place(enhanced.id, .version(of: serial.id.value, item: "part-1", title: "Special edition"))
        try await walking.confirm(serial.id.value, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)

        let made = try #require(held.container(serial.id))
        let version = try #require(made.sequences.last)
        #expect(version.id == "special-edition")
        #expect(version.items.first?.externalRefs == [enhanced.item])
        #expect(version.items.dropFirst().map(\.reference?.item.value) == ["part-2", "part-3", "part-4"])
        #expect(
            made.alternatives.last
                == Alternative(id: "special-edition", sequence: "special-edition", title: "Special edition")
        )
        #expect(made.itemIDs.count == 5, "one entry for each episode, and the special's")
    }

    /// A stop shows the alternatives storing would leave its container with, before it is confirmed: those
    /// it holds, then those its placed specials make, each by its title and what it plays; and storing
    /// makes them as shown.
    @Test func aStopShowsTheAlternativesItsPlacedSpecialsMake() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pilot = Self.episode("Q3741", "The Dead Planet (Unaired Pilot)")
        let colour = Self.episode("Q3742", "The Daleks in Colour")
        let (series, contents, serial, _, fakes) = Self.daleks([pilot, colour])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        let broadcast = ReviewWalk.StopAlternative(
            id: "broadcast",
            title: "As broadcast",
            plays: ["The Dead Planet"],
            isPlaced: false
        )
        #expect(walk.alternatives(at: id) == [broadcast])
        walk.place(pilot.id, .version(of: id, item: "part-1", title: "Pilot"))
        walk.place(colour.id, .edition(of: id, title: "In colour"))
        #expect(walk.title(ofItem: "part-1", at: id) == "The Dead Planet")
        let shown = walk.alternatives(at: id)
        #expect(
            shown == [
                broadcast,
                ReviewWalk.StopAlternative(
                    id: "pilot",
                    title: "Pilot",
                    plays: ["The Dead Planet (Unaired Pilot)", "The Survivors", "The Escape", "The Ambush"],
                    isPlaced: true
                ),
                ReviewWalk.StopAlternative(
                    id: "in-colour",
                    title: "In colour",
                    plays: ["The Daleks in Colour"],
                    isPlaced: true
                ),
            ],
            "shown while the stop is pending"
        )

        try await walking.confirm(id, in: &walk)
        #expect(walk.alternatives(at: id) == shown, "and the same once it is confirmed")
        let steps = try walk.plan().steps.map(\.described)
        #expect(steps.contains("edit The Daleks: 2 entries, 2 alternatives"), "\(steps)")
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(serial.id))
        #expect(made.alternatives.map(\.id) == shown.map(\.id))
        #expect(made.alternatives.map(\.title) == shown.map(\.title))
    }

    /// A special whose title names a serial beside "Omnibus", and one whose title names an episode beside
    /// "Special Edition", are suggested, once the serial is read, as a new edition of it and as a version
    /// of the episode.
    @Test func anOmnibusAndASpecialEditionAreSuggestedAsAlternatives() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let omnibus = Self.episode("Q3721", "The Daleks: Omnibus")
        let movie = Self.episode("Q3722", "The Daleks: The Movie")
        let enhanced = Self.episode("Q3723", "The Survivors (Special Edition)")
        let elsewhere = Self.episode("Q3724", "The Daleks in Colour")
        let (series, contents, serial, parts, fakes) = Self.daleks([omnibus, movie, enhanced, elsewhere])
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        let walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        #expect(
            walk.suggestions[omnibus.id]
                == AdminConsole.SpecialSuggestion(
                    placement: .edition(of: id, title: "Omnibus"),
                    reason: "its title names The Daleks as an omnibus",
                    basis: .alternative
                )
        )
        #expect(
            walk.suggestions[enhanced.id]
                == AdminConsole.SpecialSuggestion(
                    placement: .version(of: id, item: "part-2", title: "Special edition"),
                    reason: "its title names The Survivors as another version of it",
                    basis: .alternative
                )
        )
        #expect(walk.suggestions[elsewhere.id] == nil && walk.suggestions[movie.id] == nil, "named, but no omnibus")
        #expect(walk.suggestions[omnibus.id]?.placement.flatMap(walk.home) == id, "suggested at the serial")

        // A draft's specials are suggested the same way, against its containers.
        var tree = DraftTree(
            library: "tv",
            item: Wikidata.Item(.series, "Q121"),
            creating: ContainerDraft.Creating(),
            containers: [serial],
            top: serial.id,
            episodeTitles: Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0.title) }),
            specials: [Special(episode: omnibus), Special(episode: enhanced), Special(episode: movie)]
        )
        let suggestions = try await console.suggest(for: tree, of: home, from: database)
        #expect(suggestions[omnibus.id]?.placement == .edition(of: id, title: "Omnibus"))
        #expect(suggestions[enhanced.id]?.placement == .version(of: id, item: "part-2", title: "Special edition"))
        for special in [omnibus, enhanced] { tree.place(special.id, suggestions[special.id]?.placement) }
        tree.place(movie.id, .version(of: id, item: "no-such-part", title: "Lost"))
        let made = try #require(tree.making.documents.first)
        #expect(made.sequences.map(\.id) == ["parts", "broadcast", "omnibus", "special-edition"])
        #expect(
            made.alternatives.map(\.title) == ["As broadcast", "Omnibus", "Special edition"],
            "and none for no item"
        )
    }

    /// A special placed in a listed series the library holds is an entry of that series, referred to
    /// from the season's extras, and the series stays listed; the walked series is no companion.
    @Test func aSpecialIsPlacedInACompanionSeriesTheLibraryHolds() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let concert = Self.episode("Q3731", "Doctor Who at the Proms 2008")
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.specials = [concert]
        var proms = Container(id: ContainerID("00000000000001c1")!, type: .series, title: Title("At the Proms")!)
        proms.sequences = [Sequence(id: "concerts", items: [])]
        let held = HeldLibrary([series, proms] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let season = seasons[0].id.value

        let companions = try await console.companionSeries(in: "tv", besides: series.id.value, of: home)
        #expect(companions.map(\.id) == [proms.id.value] && companions[0].listed)
        var walk = try await walking.walk(series.id.value)
        try await walking.read(season, in: &walk)
        walk.place(concert.id, .breakout(proms.id.value, from: season, asExtra: true))
        try await walking.confirm(season, in: &walk)
        let plan = try walk.plan()
        #expect(
            plan.steps.map(\.id).first?.hasPrefix("held:tv/\(proms.id)") == true,
            "before the edit that refers to it"
        )
        let read = held.sidecars.withLock { $0[proms.id.value] }.map(Self.digest)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let edit = try #require(Self.editing(held.sent.withLock { $0 }.first?.steps.first))
        #expect(edit.container == proms.id.value && edit.basedOn == read, "an edit on the base the list read")

        let filed = try #require(held.container(proms.id))
        #expect(filed.listed && filed.sequences[0].items.map(\.externalRefs) == [[concert.item]])
        let entry = try #require(filed.sequences[0].items.first?.id)
        #expect(held.container(seasons[0].id)?.extras == [.ref(EntryRef(container: proms.id, item: entry))])
    }

    /// A special placed in a new companion series the operator titles and lists makes the series listed,
    /// holding the special's entry, before the edit that refers to it.
    @Test func aNewCompanionSeriesIsCreatedListedWhenTheOperatorSays() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let concert = Self.episode("Q3741", "Doctor Who at the Proms 2010")
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.specials = [concert]
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let season = seasons[0].id.value
        var proms = Container(id: try await database.provisionalID(), type: .series, title: Title("At the Proms")!)
        proms.sequences = [Sequence(id: "concerts", items: [])]
        #expect(!Container(id: proms.id, type: .series, title: proms.title, listed: false).listed)

        var walk = try await walking.walk(series.id.value)
        try await walking.read(season, in: &walk)
        walk.place(concert.id, .breakout(proms.id.value, from: season, asExtra: false), companion: proms)
        try await walking.confirm(season, in: &walk)
        try await walking.confirm(proms.id.value, in: &walk)
        let plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["create:\(proms.id)", "edit:\(season)"])
        #expect(plan.steps[0].described == "make At the Proms, a series of its own, at the top of the library")
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)

        let made = try #require(held.container(proms.id))
        #expect(made.listed && made.sequences[0].items.map(\.externalRefs) == [[concert.item]])
        #expect(held.container(seasons[0].id)?.sequences[0].items.last?.reference?.container == proms.id)
    }

    /// A companion series of the operator's own added to a walk is a stop of its own with no parent, after
    /// the root's tree: specials are placed in it and containers added beneath it as at any new stop, and
    /// it is made at the top of the library, first, once confirmed. Until then storing makes nothing of it,
    /// nor of what refers to it; taken out of the walk, what was placed in it is unassigned again.
    @Test func aCompanionSeriesIsAStopOfItsOwn() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let concert = Self.episode("Q3751", "Doctor Who at the Proms 2013")
        let prom = Self.episode("Q3752", "Prom 2013: Behind the Scenes")
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.specials = [concert, prom]
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let season = seasons[0].id.value
        var proms = Container(
            id: try await database.provisionalID(),
            type: .series,
            title: Title("At the Proms")!,
            listed: true
        )
        proms.sequences = [Sequence(id: "episodes", items: [])]
        let id = proms.id.value

        var walk = try await walking.walk(series.id.value)
        let rooted = walk.order
        let film = Container(id: try await database.provisionalID(), type: .movie, title: Title("Not a Series")!)
        let added = (walk.addCompanion(proms), walk.addCompanion(proms), walk.addCompanion(film))
        #expect(added.0 && !added.1, "an id the walk has, refused")
        #expect(!added.2, "a companion is a series")
        #expect(walk.order == rooted + [id] && walk.companionStops == [id])
        #expect(walk.stops[id]?.parent == nil && walk.isNew(id) && walk.state(of: id) == .pending)
        #expect(walk.companion(id)?.listed == true && walk.companion(season) == nil)

        try await walking.read(season, in: &walk)
        walk.place(concert.id, .breakout(id, from: season, asExtra: true))
        try await walking.confirm(season, in: &walk)
        let waiting = try walk.plan()
        #expect(!waiting.made.contains(id), "not confirmed, it is not made")
        #expect(
            Self.edit(of: season, in: waiting)?.value?.extras.isEmpty ?? true,
            "nor the reference to it"
        )

        walk.place(prom.id, .entry(in: id))
        let collection = try await database.provisionalID()
        let beneath = walk.addContainer(collection, type: .collection, title: Title("Proms")!, beneath: id)
        #expect(beneath)
        try await walking.confirm(id, in: &walk)
        #expect(walk.stops[id]?.children == [collection.value] && walk.order.suffix(2) == [id, collection.value])
        try await walking.confirm(collection.value, in: &walk)
        #expect(walk.state(of: id) == .willCreate && walk.state(of: collection.value) == .willCreate)

        let plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["create:\(id)", "edit:\(season)"], "the companion first")
        #expect(
            plan.steps[0].described
                == "make At the Proms, a series of its own, and the 1 beneath it, at the top of the library"
        )
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(proms.id))
        #expect(made.listed)
        #expect(
            made.sequences[0].items.map(\.externalRefs) == [[], [prom.item], [concert.item]],
            "the container beneath it, its own entry, then the one placed in it from the season"
        )
        #expect(made.sequences[0].items[0].childContainer == collection)
        #expect(held.container(collection) != nil)
        #expect(held.container(seasons[0].id)?.extras.compactMap(\.reference).map(\.container) == [proms.id])

        walk.dropCompanion(season)
        #expect(walk.companionStops == [id], "only a companion is taken out")
        walk.dropCompanion(id)
        #expect(walk.companionStops.isEmpty && !walk.order.contains(id))
        #expect(walk.stops[id] == nil && walk.stops[collection.value] == nil && walk.drafts.isEmpty)
        #expect(walk.placements.isEmpty, "the special placed in it, and the one placed in it from the season")
        #expect(walk.state(of: season) == .pending)
    }

    /// A walk kept before companion series were stops reads each new companion it made as a stop of its
    /// own, confirmed, so storing it makes what it would have made.
    @Test func aWalkKeptBeforeCompanionsWereStopsReadsThemAsStops() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "walks.json")
        var proms = Container(id: ContainerID("00000000000001d1")!, type: .series, title: Title("At the Proms")!)
        proms.sequences = [Sequence(id: "concerts", items: [])]
        let walk = ReviewWalk(
            library: "tv",
            root: ReviewWalk.Stop(id: "00000000000001d0", title: "Doctor Who", type: "series")
        )
        var kept = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(walk)) as? [String: Any]
        )
        kept["companions"] = [proms.id.value: String(decoding: ContainerFile.data(for: proms), as: UTF8.self)]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["home": [kept]]).write(to: file)

        let read = try #require(ReviewWalkStore(file: file).walks(of: "home").first)
        #expect(read.companionStops == [proms.id.value] && read.companion(proms.id.value) == proms)
        #expect(read.stops[proms.id.value]?.taken == [] && read.order == [walk.root, proms.id.value])
        #expect(try read.plan().made == [proms.id.value])
    }

    /// A new stop is ticked with everything it is offered but the fields this Mac's settings leave
    /// unticked: a film's outline and its other providers' ids left unticked keep it its Wikidata id, and a
    /// season made beneath a drafted series takes the walk's defaults as they are when it is made.
    @Test func aNewStopIsTickedAsThisMacsDefaultsSay() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (console, home) = try await Self.smddbConsole(HeldLibrary([]))
        var (_, _, fakes, _, _) = Self.missingSeason()
        fakes.wikidata.films["Q103569"] = Self.alienWork
        fakes.tmdb.movies[348] = Self.alienRecord
        let walking = Walking(console: console, home: home, database: database, fakes)

        guard
            case .walk(let film) = try await console.startWalk(
                drafting: Wikidata.Item(.film, "Q103569"),
                into: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                unticked: ["outline", "references"]
            )
        else {
            Issue.record("the film is walked from a draft")
            return
        }
        let offered = film.offered(film.root).map(\.id)
        #expect(offered.contains("outline") && offered.contains { $0.hasPrefix("ref::tmdb:") })
        let chosen = try #require(film.stops[film.root]?.chosen)
        #expect(!chosen.contains("outline") && !chosen.contains { $0.hasPrefix("ref::tmdb:") })
        #expect(chosen.contains("ref::wikidata:Q103569"), "the id the library knows it by is never left unticked")
        #expect(film.unticked == ["outline", "references"])

        guard
            case .walk(var series) = try await console.startWalk(
                drafting: Wikidata.Item(.series, "Q121"),
                into: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb
            )
        else {
            Issue.record("the series is walked from a draft")
            return
        }
        series.unticked = ["references"]
        try await walking.confirm(series.root, choosing: series.stops[series.root]?.chosen ?? [], in: &series)
        let season = try #require(series.stops[series.root]?.children.first)
        #expect(series.offered(season).map(\.id).contains { $0.hasPrefix("ref::tmdb:") })
        #expect(
            series.stops[season]?.chosen.map { $0.hasPrefix("ref::tmdb:") } == [false],
            "made since the defaults changed, it keeps its Wikidata id alone"
        )
    }

    /// An item the library does not hold is walked from a draft of it: the draft's top is the root, a
    /// new stop with nothing above it in the walk, and a series' specials sit beside every stop. Storing
    /// makes it once confirmed, at the top of the library with what is beneath it confirmed, declining
    /// what was declined; a film in a collection the library holds is named in it first. The walk is
    /// kept, and found again by its item.
    @Test func aRecordTheLibraryLacksIsWalkedFromADraft() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let alienCollection = Container(
            id: ContainerID("00000000000000a1")!,
            type: .collection,
            title: Title("Alien Collection")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q8091")]
        )
        let held = HeldLibrary([alienCollection])
        let (console, home) = try await Self.smddbConsole(held)
        var (_, _, fakes, _, special) = Self.missingSeason()
        var alien = Self.alienWork
        alien.partOf = ["Q8091"]
        fakes.wikidata.films["Q103569"] = alien
        fakes.tmdb.movies[348] = Self.alienRecord
        let walking = Walking(console: console, home: home, database: database, fakes)
        let record = Wikidata.Item(.series, "Q121")

        guard
            case .walk(var walk) = try await console.startWalk(
                drafting: record,
                into: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb
            )
        else {
            Issue.record("a series neither smddb nor the library holds is walked from a draft")
            return
        }
        let root = walk.root
        // Every season is drafted, and those the operator unticks at the root are left out of the walk.
        let drafted = try #require(walk.container(root)).sequences[0].items
        #expect(drafted.count > 1)
        for entry in drafted {
            guard let child = entry.childContainer, let item = entry.id,
                walk.container(child.value)?.externalRefs.contains(ExternalRef(provider: .wikidata, value: "Q904"))
                    == false
            else { continue }
            walk.shape(root) { $0.include(item, in: root, false) }
        }
        #expect(walk.drafting && walk.isNew(root) && walk.series == root && walk.stops[root]?.parent == nil)
        #expect(walk.order == [root] && walk.state(of: root) == .pending)
        #expect(walk.specials.map(\.id) == [special.id], "its specials beside every stop")
        try console.reviewWalks.save(walk, for: home.id)
        #expect(console.reviewWalks.walk(drafting: record, in: "tv", of: home.id)?.id == walk.id)
        #expect(console.reviewWalks.walk(drafting: Wikidata.Item(.series, "Q122"), in: "tv", of: home.id) == nil)

        #expect(try walk.plan().steps.isEmpty, "not confirmed, it makes nothing")
        walk.place(special.id, .declined)
        try await walking.confirm(root, choosing: walk.stops[root]?.chosen ?? [], in: &walk)
        let season = try #require(walk.stops[root]?.children.first)
        #expect(walk.order == [root, season] && walk.isNew(season))
        var plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["create:\(root)", "decline:\(root)"])
        #expect(plan.steps[0].described == "make Doctor Who at the top of the library", "the season not confirmed")
        try await walking.confirm(season, choosing: walk.stops[season]?.chosen ?? [], in: &walk)
        plan = try walk.plan()
        #expect(plan.steps[0].described == "make Doctor Who and the 1 beneath it at the top of the library")
        #expect(walk.state(of: root) == .willCreate && walk.state(of: season) == .willCreate)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let series = try #require(ContainerID(root))
        #expect(held.container(series)?.childContainerIDs == [ContainerID(season)!])
        #expect(held.sidecar(series)?.declined == [special.item])
        let decline = try #require(Self.editing(held.sent.withLock { $0 }.last?.steps.last))
        #expect(decline.container == root && decline.basedOn.isEmpty, "on what the store made of it")

        guard
            case .walk(var film) = try await console.startWalk(
                drafting: Wikidata.Item(.film, "Q103569"),
                into: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb
            )
        else {
            Issue.record("the film is walked from a draft")
            return
        }
        #expect(film.stops[film.root]?.parent == alienCollection.id.value && film.series == nil)
        try await walking.confirm(film.root, choosing: film.stops[film.root]?.chosen ?? [], in: &film)
        plan = try film.plan()
        #expect(plan.steps.map(\.id) == ["name:\(film.root)", "create:\(film.root)"])
        #expect(
            plan.steps.map(\.described) == [
                "name Alien (1979) in the collection that holds it", "make Alien (1979) beneath that collection",
            ]
        )
        #expect(try await console.store(film, of: home, tmdb: fakes.tmdb).refusal == nil)
        #expect(held.container(alienCollection.id)?.childContainerIDs == [ContainerID(film.root)!])
    }

    /// A walk from a draft starts as a draft does: an item the library holds is walked as it is held,
    /// and one smddb holds is imported instead. A drafted series' specials are suggested as a draft's
    /// are; a walk rooted at no drafted series is suggested nothing.
    @Test func aWalkFromADraftStartsAndSuggestsAsADraftDoes() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var doctorWho = Self.series(naming: [])
        doctorWho.externalRefs.append(ExternalRef(provider: .wikidata, value: "Q121"))
        let (console, home) = try await Self.smddbConsole(HeldLibrary([doctorWho]))
        let first = Self.episode("Q2001", "Rose", aired: "2005-03-26")
        let second = Self.episode("Q2002", "The End of the World", aired: "2005-04-09")
        let christmas = Self.episode("Q3001", "Children in Need", aired: "2005-04-02")
        var wikidata = FakeWikidata()
        for id in ["Q121", "Q900"] {
            wikidata.series[id] = Wikidata.Series(
                work: Wikidata.Work(id: id, title: "Doctor Who"),
                seasons: [],
                specials: [christmas]
            )
        }
        wikidata.add(Self.season("Q51", 1, "Series 1", [first, second]), to: "Q900")
        func start(_ id: String) async throws -> AdminConsole.ReviewWalkStart {
            try await console.startWalk(
                drafting: Wikidata.Item(.series, id),
                into: "tv",
                of: home,
                from: database,
                wikidata: wikidata,
                tmdb: nil
            )
        }

        guard case .held(let summary) = try await start("Q121") else {
            Issue.record("a series the library holds is walked as it is held")
            return
        }
        #expect(summary.id == doctorWho.id.value)

        guard case .walk(let walk) = try await start("Q900") else {
            Issue.record("a series neither smddb nor the library holds is walked from a draft")
            return
        }
        let season = try #require(walk.drafts[walk.root]?.containers.first { $0.type == .season }).id.value
        let suggested = try await console.suggest(in: walk, of: home, from: database)
        #expect(suggested.suggestions["Q3001"]?.placement == .entry(in: season, sequence: "episodes", position: 1))
        #expect(suggested.suggestions["Q3001"]?.reason == "it aired between Rose and The End of the World")
        let held = ReviewWalk(
            library: "tv",
            root: ReviewWalk.Stop(id: doctorWho.id.value, title: "Doctor Who", type: "series")
        )
        #expect(try await console.suggest(in: held, of: home, from: database) == held)

        var series = Self.series(naming: [])
        series.externalRefs.append(ExternalRef(provider: .wikidata, value: "Q900"))
        try await database.save(series)
        #expect(try await start("Q900") == .importFromSmddb(series))
    }

    // MARK: New containers in a walk

    /// The walked series with a fourth season TMDb has and the library lacks, of four episodes, and one
    /// special.
    private static func missingSeason() -> (
        series: Container, held: [Container], fakes: Fakes, episodes: [Wikidata.Work], special: Wikidata.Work
    ) {
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        let episodes = (1...4).map { Self.episode("Q\(5400 + $0)", "The Smugglers \($0)") }
        var four = Self.season("Q904", 4, "Season 4", episodes, tmdb: 904)
        four.work.year = 1966
        fakes.wikidata.add(four, to: "Q121")
        fakes.tmdb.add(season: 904, number: 4, of: 121)
        let special = Self.episode("Q3801", "A Christmas Message")
        fakes.specials = [special]
        return (series, seasons + serials, fakes, episodes, special)
    }

    /// A missing season chosen at a held series' stop joins the walk, once the stop is confirmed, as a
    /// new stop beneath the series with Wikidata's year and references chosen; never reached, it makes
    /// nothing.
    @Test func aMissingSeasonChosenInAWalkIsANewStop() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, _) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        let walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.stops[series.id.value]?.children.last)
        #expect(walk.isNew(new) && walk.drafts.keys.sorted() == [new])
        #expect(walk.order.last == new && walk.stops[new]?.parent == series.id.value)
        #expect(walk.stops[new]?.title == "Season 4" && walk.state(of: new) == .pending)
        let offered = walk.offered(new)
        #expect(
            offered == [
                .year(1966), .reference(item: nil, ExternalRef(provider: .wikidata, value: "Q904")),
                .reference(item: nil, ExternalRef(provider: .tmdb, value: "904")),
            ]
        )
        #expect(walk.stops[new]?.chosen == Set(offered.map(\.id)), "everything Wikidata has for it, chosen")
        #expect(try walk.plan().steps.isEmpty, "never reached, it makes nothing")
        let again = try await console.drafts(
            confirming: series.id.value,
            in: walk,
            of: home,
            from: database,
            wikidata: fakes.wikidata,
            tmdb: fakes.tmdb
        )
        #expect(again.isEmpty, "drafted once")
    }

    /// A new stop is offered the artwork TMDb holds for its record, chosen to begin with, and chosen from as
    /// a held stop's is; storing puts it once the container is made, credited to the record.
    @Test func aNewStopsArtworkIsOfferedAndPutOnceItIsMade() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, contents, fakes, _, _) = Self.missingSeason()
        fakes.tmdb.images[TMDb.Record(.season, 904)] = TMDb.Images(
            posters: ["/one.jpg", "/two.jpg"],
            sizes: ["/two.jpg": TMDb.Size(width: 1000, height: 1500)]
        )
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.stops[series.id.value]?.children.last)
        let poster = ReviewWalk.Difference.artwork(
            kind: "poster",
            path: "/one.jpg",
            record: TMDb.Record(.season, 904),
            offered: ["/one.jpg", "/two.jpg"]
        )
        #expect(walk.offered(new).filter { $0.id.hasPrefix("artwork:") } == [poster], "posters alone, as TMDb holds")
        #expect(walk.stops[new]?.chosen.contains("artwork:poster") == true, "chosen to begin with")
        #expect(walk.image(for: "poster", at: new) == "/one.jpg")
        walk.choose(image: "/two.jpg", for: "poster", at: new)
        #expect(walk.image(for: "poster", at: new) == "/two.jpg")
        #expect(walk.size(of: "/two.jpg", at: new) == TMDb.Size(width: 1000, height: 1500), "as its draft read it")

        try await walking.confirm(new, choosing: walk.stops[new]?.chosen ?? [], in: &walk)
        let kinds = try walk.plan().steps.map(\.kind)
        #expect(
            kinds.last == .artwork(kind: "poster", path: "/two.jpg", record: TMDb.Record(.season, 904), of: new),
            "the last step, once the season is made"
        )
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        #expect(
            held.sidecar(try #require(ContainerID(new)))?.attributions.contains(
                Attribution(subject: .artwork("poster"), provider: .tmdb, value: "904", read: .today)
            ) == true
        )
    }

    /// A series' seasons are among its children, held and missing alike, and are moved there: a held one by
    /// its entry in the series' sequence, and a missing one, which no sequence names until it is drafted
    /// and made, by its place among the stops beneath, where it is named when it is made.
    @Test func aSeriesSeasonsAreMovedAmongItsChildren() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, _) = Self.missingSeason()
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let stop = series.id.value
        let seasons = series.childContainerIDs.map(\.value)
        try #require(seasons.count == 3)

        var walk = try await console.startWalk(at: stop, in: "tv", of: home)
        try await walking.read(stop, in: &walk)
        walk.stops[stop]?.chosen = ["child:Q904"]
        let keys = { walk.sequence(at: stop).map(\.key) }
        let byEntry = seasons.map { "child:\($0)" }
        #expect(keys().filter { $0 != "child:Q904" } == byEntry, "held ones as its sequence holds them")
        #expect(keys().contains("child:Q904"), "a missing one listed too, to be ticked and moved")
        let missingFirst = walk.arrange("child:Q904", at: stop, before: byEntry[0])
        let lastLast = walk.arrange(byEntry[1], at: stop, before: nil)
        #expect(missingFirst && lastLast)
        #expect(keys() == ["child:Q904", byEntry[0], byEntry[2], byEntry[1]])

        try await walking.confirm(stop, choosing: ["child:Q904"], in: &walk)
        let new = try #require(walk.drafts.keys.first)
        #expect(walk.stops[stop]?.children == [new, seasons[0], seasons[2], seasons[1]], "the walk takes them so")
        #expect(Array(walk.order.prefix(2)) == [stop, new])
        try await walking.confirm(new, choosing: walk.stops[new]?.chosen ?? [], in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(series.id))
        #expect(made.childContainerIDs.map(\.value) == [new, seasons[0], seasons[2], seasons[1]])
    }

    /// A series holding a season that carries no Wikidata id, with one serial of Wikidata's three beneath
    /// it: two of its parts carry Wikidata's ids, and two only TheTVDB's, which Wikidata holds for them.
    private static func unmatchedSeason() -> (
        series: Container, season: Container, serial: Container, fakes: Fakes, episodes: [Wikidata.Work]
    ) {
        let zygons = (1...4).map { number in
            var episode = Self.episode("Q\(6100 + number)", "Terror of the Zygons (\(number))")
            episode.refs.append(ExternalRef(provider: .tvdb, value: String(77100 + number)))
            return episode
        }
        let evil =
            (1...4).map { Self.episode("Q\(6200 + $0)", "Planet of Evil (\($0))") }
            + (1...2).map { Self.episode("Q\(6300 + $0)", "Pyramids of Mars (\($0))") }
        var serial = Container(
            id: ContainerID("00000000000001d2")!,
            type: .serial,
            title: Title("Terror of the Zygons")!
        )
        serial.sequences = [
            Sequence(
                id: "parts",
                items: zygons.enumerated().map { index, episode in
                    // The first two by their Wikidata ids, the others by the TVDB ids Wikidata holds for them.
                    let ref = index < 2 ? episode.item : episode.ref(.tvdb)!
                    return .leaf(Entry.Leaf(id: ItemID("part-\(index + 1)")!, type: .episode, externalRefs: [ref]))
                }
            )
        ]
        var season = Container(id: ContainerID("00000000000001d1")!, type: .season, title: Title("Season 13")!)
        season.sequences = [
            Sequence(id: "stories", items: [.child(Entry.Child(id: ItemID("zygons")!, container: serial.id))])
        ]
        var series = Container(
            id: ContainerID("00000000000001d0")!,
            type: .series,
            title: Title("Doctor Who")!,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q121")]
        )
        series.sequences = [
            Sequence(id: "seasons", items: [.child(Entry.Child(id: ItemID("season-13")!, container: season.id))])
        ]
        var fakes = Fakes()
        fakes.wikidata.series["Q121"] = Wikidata.Series(
            work: Wikidata.Work(id: "Q121", title: "Doctor Who", refs: series.externalRefs),
            seasons: []
        )
        fakes.wikidata.add(Self.season("Q6981", 13, "Season 13", zygons + evil), to: "Q121")
        fakes.wikidata.add(Self.season("Q6982", 14, "Season 14", []), to: "Q121")
        return (series, season, serial, fakes, zygons + evil)
    }

    /// A season carrying no Wikidata id matches nothing at Wikidata: its series shows the season it is
    /// suggested to be as held, offering it as missing nowhere, and its own stop says it is unmatched,
    /// with the series' seasons and the suggested one, until the operator says which it is. Then it and
    /// what is beneath it are read as that season: its id offered, chosen, and the parts beneath matched
    /// by their other ids.
    @Test func aSeasonCarryingNoWikidataIdMatchesNothingUntilSaid() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        let thirteen = Wikidata.Summary(id: "Q6981", ordinal: 13, title: "Season 13")
        let fourteen = Wikidata.Summary(id: "Q6982", ordinal: 14, title: "Season 14")

        var walk = try await walking.walk(series.id.value)
        let children = try #require(walk.stops[series.id.value]?.comparison?.differences).filter {
            if case .reference = $0 { false } else { true }
        }
        #expect(children == [.heldChild(thirteen, container: season.id.value, suggested: true), .child(fourteen)])
        try await walking.read(season.id.value, in: &walk)
        #expect(
            walk.stops[season.id.value]?.comparison?.differences
                == [.unmatchedSeason(series: "Q121", seasons: [thirteen, fourteen], suggested: "Q6981")]
        )
        try await walking.confirm(season.id.value, in: &walk)
        await #expect(throws: AdminConsole.NoReading.self) { try await walking.read(serial.id.value, in: &walk) }

        func seasons() -> [ReviewWalk.Difference] {
            walk.differences(of: series.id.value).filter { if case .reference = $0 { false } else { true } }
        }
        walk.identify(season.id.value, as: "Q6982")
        #expect(
            seasons() == [.child(thirteen), .heldChild(fourteen, container: season.id.value, suggested: false)],
            "said to be another, the one suggested is missing again"
        )
        walk.identify(season.id.value, as: "Q6981")
        #expect(seasons() == [.heldChild(thirteen, container: season.id.value, suggested: false), .child(fourteen)])
        #expect(walk.stops[season.id.value]?.comparison == nil && walk.stops[season.id.value]?.taken == nil)
        #expect(walk.stops[season.id.value]?.chosen == ["ref::wikidata:Q6981"])
        func compare(_ id: ContainerID) async throws -> ReviewWalk.Comparison {
            try await console.compare(
                id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: nil,
                identified: walk.identified
            )
        }
        let compared = try await compare(season.id)
        #expect(compared.differences.first == .reference(item: nil, ExternalRef(provider: .wikidata, value: "Q6981")))
        let missing = compared.differences.compactMap { if case .episode(let episode, _) = $0 { episode } else { nil } }
        #expect(missing == Array(episodes[4...]), "the parts beneath it held, by Wikidata's ids or their others")
        walk.read(compared)
        let beneath = try await compare(serial.id)
        #expect(beneath.reading == "through Season 13, Wikidata's item Q6981")
        #expect(
            beneath.differences == [
                .reference(item: "part-1", episodes[0].ref(.tvdb)!),
                .reference(item: "part-2", episodes[1].ref(.tvdb)!),
                .reference(item: "part-3", episodes[2].item), .reference(item: "part-4", episodes[3].item),
            ],
            "each part offered the ids Wikidata holds for it that it lacks"
        )
        #expect(beneath.heldOnly.isEmpty)
        try await walking.confirm(season.id.value, choosing: walk.stops[season.id.value]?.chosen ?? [], in: &walk)
        let edit = try #require(Self.edit(of: season.id.value, in: try walk.plan()))
        #expect(edit.value?.externalRefs == [ExternalRef(provider: .wikidata, value: "Q6981")])

        walk.identify(season.id.value, as: nil)
        #expect(walk.identified.isEmpty && walk.stops[season.id.value]?.chosen == [])
    }

    /// The episodes a held season lacks that Wikidata titles as one story's parts are suggested as a group, and
    /// grouped they are taken as one: a container made beneath the season holding them, named where the
    /// first of them would have gone, and what Wikidata puts after them following it. An episode taken out of
    /// a group, or a group ungrouped, is ticked again as the group was.
    @Test func aHeldSeasonsMissingEpisodesGroupedAreMadeAContainerBeneathIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        walk.identify(season.id.value, as: "Q6981")
        walk.read(
            try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let stop = season.id.value
        let (evil, pyramids) = (Array(episodes[4..<8].map(\.id)), Array(episodes[8...].map(\.id)))
        #expect(
            walk.suggestedGroups(at: stop) == [
                SuggestedEpisodes(title: "Planet of Evil", episodes: evil, parts: [1, 2, 3, 4]),
                SuggestedEpisodes(title: "Pyramids of Mars", episodes: pyramids, parts: [1, 2]),
            ]
        )
        walk.stops[stop]?.title = "Planet of Evil"
        #expect(walk.suggestedGroups(at: stop).map(\.title) == ["Pyramids of Mars"], "its own story's parts, no group")
        #expect(
            walk.suggestedRenaming(at: stop)
                == SuggestedEpisodes(title: "Planet of Evil", episodes: evil, parts: [1, 2, 3, 4]),
            "titled by their numbers instead"
        )
        walk.title(evil, at: stop, as: "Part")
        #expect(walk.titles == Dictionary(uniqueKeysWithValues: evil.enumerated().map { ($1, "Part \($0 + 1)") }))
        #expect(walk.suggestedRenaming(at: stop) == nil && walk.title(of: episodes[4]) == "Part 1")
        #expect(walk.suggestedGroups(at: stop).map(\.title) == ["Pyramids of Mars"])
        walk.stops[stop]?.title = "Season 13"

        let group = "00000000000001d3"
        walk.stops[stop]?.chosen.formUnion(["episode:\(evil[0])", "episode:\(pyramids[0])"])
        walk.group(evil.reversed(), at: stop, into: group, type: .serial, title: Title("Planet of Evil")!)
        #expect(walk.stops[stop]?.groups.map(\.episodes) == [evil], "in Wikidata's order")
        #expect(walk.stops[stop]?.chosen == ["ref::wikidata:Q6981", "group:\(group)", "episode:\(pyramids[0])"])
        #expect(walk.suggestedGroups(at: stop).map(\.title) == ["Pyramids of Mars"])
        var fromUnticked = walk
        fromUnticked.group([pyramids[1]], at: stop, into: "00000000000001d4", type: .serial, title: Title("Pyramids")!)
        #expect(
            fromUnticked.stops[stop]?.chosen.contains("group:00000000000001d4") == true,
            "ticked, none of it ticked"
        )

        walk.add([pyramids[1]], toGroup: group, at: stop)
        walk.remove(pyramids[0], fromGroup: group, at: stop)
        walk.remove(evil[0], fromGroup: group, at: stop)
        #expect(walk.stops[stop]?.groups.map(\.episodes) == [Array(evil.dropFirst()) + [pyramids[1]]])
        #expect(walk.stops[stop]?.chosen.contains("episode:\(evil[0])") == true, "ticked as the group was")
        walk.ungroup(group, at: stop)
        #expect(walk.stops[stop]?.groups.isEmpty == true)
        #expect(walk.stops[stop]?.chosen.isSuperset(of: (evil + pyramids).map { "episode:\($0)" }) == true)

        walk.group(evil, at: stop, into: group, type: .serial, title: Title("Planet of Evil")!)
        walk.stops[stop]?.chosen.remove("episode:\(pyramids[1])")
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        let unmade = try walk.plan()
        #expect(walk.state(of: group) == .pending && !unmade.made.contains(group), "not made until confirmed")
        #expect(Self.edit(of: stop, in: unmade)?.value?.childContainerIDs.map(\.value) == [serial.id.value])
        try await walking.confirm(group, choosing: walk.stops[group]?.chosen ?? [], in: &walk)
        #expect(walk.state(of: group) == .willCreate && walk.state(of: stop) == .willEdit)
        try await walking.confirmDrafted(in: &walk)
        let gained = try #require(walk.drafted(episode: pyramids[0], at: stop))
        let plan = try walk.plan()
        let edit = try #require(Self.edit(of: stop, in: plan)?.value)
        #expect(
            edit.sequences.first?.items.compactMap(\.childContainer?.value) == [serial.id.value, group, gained],
            "the group where its first part would have gone, and the episode Wikidata puts after it following it"
        )
        let made = plan.steps.compactMap { step -> [Container]? in
            if case .create(let containers, let parent, _) = step.kind, parent == stop { containers } else { nil }
        }
        #expect(made.map { $0.first?.id.value } == [group, gained] && made.first?.first?.type == .serial)
        let parts = Array((made.first ?? []).dropFirst())
        #expect(made.first?.first?.childContainerIDs == parts.map(\.id), "made with its parts beneath it")
        #expect(parts.map(\.externalRefs) == evil.map { [ExternalRef(provider: .wikidata, value: $0)] })
        #expect(parts.map(\.title.rawValue) == (1...4).map { "Part \($0)" }, "as titled")
    }

    /// A group a held season takes is a new stop beneath it once the season is confirmed: specials placed
    /// there are made with it, it is named where its first part would have gone, and it is drafted again
    /// when its parts change, and leaves the walk when it is ungrouped.
    @Test func aHeldSeasonsGroupsAreNewStopsBeneathItOnceConfirmed() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        walk.identify(season.id.value, as: "Q6981")
        walk.read(
            try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let (stop, group) = (season.id.value, "00000000000001d3")
        let (evil, pyramids) = (Array(episodes[4..<8].map(\.id)), Array(episodes[8...].map(\.id)))
        walk.group(evil, at: stop, into: group, type: .serial, title: Title("Planet of Evil")!)
        walk.stops[stop]?.chosen.insert("episode:\(pyramids[0])")
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        let gained = try #require(walk.drafted(episode: pyramids[0], at: stop))
        #expect(walk.stops[stop]?.children == [serial.id.value, group, gained])
        #expect(walk.isNew(group) && walk.stops[group]?.title == "Planet of Evil" && walk.next == serial.id.value)
        let refs = { (ids: [String]) in ids.map { [ExternalRef(provider: .wikidata, value: $0)] } }
        let parts = { Self.ids(walk.container(group)?.sequences.first?.items ?? []) { walk.container($0.value) } }
        #expect(parts() == refs(evil), "its parts containers of their own")

        let special = Special(episode: Self.episode("Q9100", "The Making of Planet of Evil"))
        walk.specials.append(special)
        walk.place(special.id, .extra(of: group, type: "featurette"))
        try await walking.confirm(group, in: &walk)
        try await walking.confirmDrafted(in: &walk)
        let plan = try walk.plan()
        let edit = try #require(Self.edit(of: stop, in: plan)?.value)
        #expect(
            edit.sequences.first?.items.compactMap(\.childContainer?.value) == [serial.id.value, group, gained],
            "named where its first part would have gone"
        )
        let made = plan.steps.compactMap { step -> [Container]? in
            if case .create(let containers, let parent, _) = step.kind, parent == stop { containers } else { nil }
        }
        #expect(made.map { $0.first?.id.value } == [group, gained], "made once, from its draft")
        #expect(made.first?.dropFirst().map(\.externalRefs) == refs(evil))
        #expect(
            made.first?.first?.extras.map(\.externalRefs) == [[special.episode.item]],
            "with the special placed there"
        )

        let drafted = walk.drafts[group]?.id
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        #expect(walk.drafts[group]?.id == drafted, "not drafted again while its parts are the same")
        walk.remove(evil[3], fromGroup: group, at: stop)
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        #expect(parts() == refs(Array(evil.prefix(3))))
        #expect(walk.placements[special.id] == nil, "drafted again, what was placed in it unassigned")

        walk.ungroup(group, at: stop)
        #expect(walk.leaving(confirming: stop) == [group])
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        let ungrouped = evil.compactMap { walk.drafted(episode: $0, at: stop) }
        #expect(walk.stops[group] == nil && ungrouped.count == evil.count)
        #expect(
            walk.stops[stop]?.children == [serial.id.value] + ungrouped + [gained],
            "its parts each a stop of its own again, ticked as the group was, in Wikidata's order"
        )
    }

    /// A container held beneath a held season is among its children, at the place of the first episode it
    /// holds, and the season's missing episodes may be put into it, taken out of it again, or grouped
    /// instead; put there, they are its own missing episodes, ticked at its stop and added in its edit.
    @Test func aHeldSeasonsMissingEpisodesAreAddedToAContainerHeldBeneathIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        walk.identify(season.id.value, as: "Q6981")
        walk.read(
            try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let (stop, held) = (season.id.value, serial.id.value)
        #expect(
            walk.heldChildren(at: stop) == [
                ReviewWalk.HeldChild(id: held, title: "Terror of the Zygons", type: .serial, position: 1)
            ],
            "placed by the first part it holds, found by its Wikidata id"
        )
        let (evil, pyramids) = (Array(episodes[4..<8].map(\.id)), Array(episodes[8...].map(\.id)))
        walk.stops[stop]?.chosen.formUnion((evil + pyramids).map { "episode:\($0)" })

        walk.add([evil[1], evil[0]], toHeld: held, at: stop)
        #expect(walk.stops[stop]?.intoHeld == [held: [evil[0], evil[1]]], "in Wikidata's order")
        #expect(walk.stops[stop]?.chosen.contains("episode:\(evil[0])") == false, "taken there, not here")
        #expect(walk.suggestedGroups(at: stop).map(\.episodes) == [Array(evil[2...]), pyramids])
        walk.add([evil[2]], toHeld: "00000000000009ff", at: stop)
        #expect(walk.stops[stop]?.intoHeld == [held: [evil[0], evil[1]]], "nothing added to a container not held here")

        walk.group([evil[1]], at: stop, into: "00000000000001d3", type: .serial, title: Title("Evil")!)
        #expect(walk.stops[stop]?.intoHeld == [held: [evil[0]]], "grouped instead")
        walk.add([evil[1]], toGroup: "00000000000001d3", at: stop)
        walk.add([evil[1]], toHeld: held, at: stop)
        #expect(walk.stops[stop]?.groups.isEmpty == true, "the group it left, emptied, is gone")
        walk.remove(evil[0], fromHeld: held, at: stop)
        walk.remove(evil[2], fromHeld: held, at: stop)
        #expect(walk.stops[stop]?.chosen.contains("episode:\(evil[0])") == true, "ticked again here")
        walk.add([evil[0]], toHeld: held, at: stop)

        walk.stops[stop]?.chosen.subtract((evil[2...] + pyramids).map { "episode:\($0)" })
        walk.stops[stop]?.chosen.insert("episode:\(evil[2])")
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        let ticks = { (ids: [String]) in Set(ids.map { "episode:\($0)" }) }
        #expect(walk.missingEpisodes(at: held).map(\.id) == [evil[0], evil[1]], "the serial's own now")
        #expect(walk.stops[held]?.chosen == ticks([evil[0], evil[1]]), "ticked there to begin with")
        #expect(walk.differences(of: stop).count == walk.stops[stop]?.comparison?.differences.count)
        #expect(walk.state(of: stop) == .willEdit)
        var keptBefore = walk
        keptBefore.stops[stop]?.comparison?.heldChildren = nil
        #expect(
            keptBefore.heldChildren(at: stop) == [
                ReviewWalk.HeldChild(id: held, title: "Terror of the Zygons", type: .serial)
            ],
            "a reading kept before they were read: the held stops found beneath it"
        )

        let gained = try #require(walk.drafted(episode: evil[2], at: stop))
        try await walking.confirm(gained, choosing: walk.stops[gained]?.chosen ?? [], in: &walk)
        var plan = try walk.plan()
        #expect(Self.edit(of: held, in: plan) == nil, "nothing added to the serial until its stop is confirmed")
        let edit = try #require(Self.edit(of: stop, in: plan)?.value)
        #expect(
            edit.sequences.first?.items.compactMap(\.childContainer?.value) == [held, gained],
            "neither added to the season, and the episode Wikidata puts after them following the serial"
        )

        walk.remove(evil[1], fromHeld: held, at: stop)
        #expect(walk.stops[held]?.chosen == ticks([evil[0]]), "taken out, no longer ticked there")
        walk.add([evil[1]], toHeld: held, at: stop)
        #expect(walk.stops[held]?.chosen == ticks([evil[0], evil[1]]), "ticked there, the serial's stop found already")
        walk.read(
            try await console.compare(
                held,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        #expect(walk.missingEpisodes(at: held).map(\.id) == [evil[0], evil[1]], "read again, still its own")
        try await walking.confirm(held, choosing: ticks([evil[0], evil[1]]), in: &walk)
        let handed = [evil[0], evil[1]].compactMap { walk.drafted(episode: $0, at: held) }
        #expect(handed.count == 2, "each a new stop beneath the serial")
        for id in handed { try await walking.confirm(id, choosing: walk.stops[id]?.chosen ?? [], in: &walk) }
        plan = try walk.plan()
        #expect(!plan.steps.contains { if case .held = $0.kind { true } else { false } })
        let serialEdit = try #require(Self.edit(of: held, in: plan)?.value)
        #expect(
            serialEdit.sequences.first?.items.suffix(2).compactMap(\.childContainer?.value) == handed,
            "in the serial's own edit, after the parts it holds"
        )
        try await walking.confirm(held, choosing: ticks([evil[1]]), in: &walk)
        let unticked = try #require(Self.edit(of: held, in: try walk.plan())?.value)
        #expect(
            unticked.sequences.first?.items.last?.childContainer?.value == walk.drafted(episode: evil[1], at: held),
            "one unticked at the serial is added nowhere"
        )
        #expect(walk.drafted(episode: evil[0], at: held) == nil, "and leaves the walk")
        #expect(unticked.sequences.first?.items.count == serial.sequences.first.map { $0.items.count + 1 })
    }

    /// A special is suggested here only on what ties it to the container: its title naming the container,
    /// an entry of it, the story an entry is a part of, or a container beneath it; or smddb filing it
    /// there. Suggested here on when it aired alone, it is not.
    @Test func aSpecialIsSuggestedHereOnlyWhenItsTitleTiesItThere() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, _) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        let titles = [
            "The Making of Terror of the Zygons", "Season 13 Trailer", "Doctor Who Confidential",
            "Doctor Who at the Proms",
        ]
        for (index, title) in titles.enumerated() {
            let special = Special(episode: Self.episode("Q\(9000 + index)", title))
            walk.specials.append(special)
            walk.suggestions[special.id] = AdminConsole.SpecialSuggestion(
                placement: .extra(of: season.id.value, type: "featurette"),
                reason: "aired among its episodes",
                basis: index == 3 ? .smddb : .aired
            )
        }
        #expect(walk.specials.map { walk.isSuggested($0, here: season.id.value) } == [true, true, false, true])
        #expect(!walk.isSuggested(walk.specials[0], here: series.id.value), "suggested for the season, not here")

        // Beneath it, the serial's parts are named by the story Wikidata titles them parts of.
        walk.identify(season.id.value, as: "Q6981")
        try await walking.confirm(season.id.value, in: &walk)
        walk.read(
            try await console.compare(
                serial.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        walk.stops[serial.id.value]?.title = "The Zygon Story"
        walk.suggestions[walk.specials[0].id]?.placement = .extra(of: serial.id.value, type: "featurette")
        #expect(walk.isSuggested(walk.specials[0], here: serial.id.value))
    }

    /// A season carrying no Wikidata id is suggested to be the season of Wikidata's its title names, or the
    /// one its title numbers; nothing suggesting one, none is suggested.
    @Test func anUnmatchedSeasonIsSuggestedByItsTitleOrItsNumber() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, season, serial, fakes, _) = Self.unmatchedSeason()
        for (title, suggested) in [("season 14", "Q6982"), ("Series 13", "Q6981"), ("Season Thirteen", nil)] {
            season.title = Title(title)!
            let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
            let compared = try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb
            )
            guard case .unmatchedSeason(_, _, let said) = compared.differences.first else {
                Issue.record("\(title) matched")
                continue
            }
            #expect(said == suggested, "\(title)")
        }
    }

    /// A stop confirmed twice at once drafts each missing season it chose once.
    @Test func aStopConfirmedTwiceAtOnceDraftsItsSeasonsOnce() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, _) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await console.startWalk(at: series.id.value, in: "tv", of: home)
        try await walking.read(series.id.value, in: &walk)
        walk.stops[series.id.value]?.chosen = ["child:Q904"]
        let first = try await console.drafts(
            confirming: series.id.value,
            in: walk,
            of: home,
            from: database,
            wikidata: fakes.wikidata,
            tmdb: fakes.tmdb
        )
        let second = try await console.drafts(
            confirming: series.id.value,
            in: walk,
            of: home,
            from: database,
            wikidata: fakes.wikidata,
            tmdb: fakes.tmdb
        )
        let beneath = try await console.stops(beneath: series.id.value, in: walk, of: home)
        walk.confirm(series.id.value, beneath: beneath, drafts: first)
        walk.confirm(series.id.value, beneath: beneath, drafts: second)
        #expect(walk.drafts.count == 1 && walk.stops.values.filter { $0.title == "Season 4" }.count == 1)
    }

    /// A special placed as an entry of a new season is created with it, in its own sidecar, after the
    /// series' edit that names the season; a field left out is left out.
    @Test func aSpecialPlacedInANewSeasonIsCreatedWithIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, episodes, special) = Self.missingSeason()
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        walk.place(special.id, .entry(in: new, sequence: "episodes", position: 1))
        #expect(walk.placed(in: new).map(\.id) == [special.id])
        try await walking.confirm(new, choosing: ["ref::wikidata:Q904"], in: &walk)
        try await walking.confirmDrafted(in: &walk)
        let plan = try walk.plan()
        #expect(plan.steps.map(\.id) == ["edit:\(series.id)", "create:\(new)"])
        #expect(
            plan.steps[1].described == "make Season 4 and the \(episodes.count + 1) beneath it beneath Doctor Who",
            "its episodes and the special, each a container"
        )
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)

        let made = try #require(held.container(ContainerID(new)!))
        #expect(
            Self.ids(made.sequences[0].items, in: held.container) == [[episodes[0].item], [special.item]]
                + episodes.dropFirst().map { [$0.item] }
        )
        #expect(made.year == nil, "the year left out")
        #expect(held.container(series.id)?.childContainerIDs.last?.value == new, "named by the series")
    }

    /// A new stop shows the alternatives its placed specials make before it is confirmed, as creating it
    /// makes them.
    @Test func aNewStopShowsTheAlternativesItsPlacedSpecialsMake() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        #expect(walk.alternatives(at: new).isEmpty)
        walk.place(special.id, .edition(of: new, title: "Extended"))
        let shown = walk.alternatives(at: new)
        #expect(shown.map(\.title) == ["Extended"], "shown while the new stop is pending")
        #expect(shown.map(\.plays) == [[special.title]])
        #expect(shown.map(\.isPlaced) == [true])

        try await walking.confirm(new, choosing: ["ref::wikidata:Q904"], in: &walk)
        #expect(walk.alternatives(at: new) == shown, "and the same once it is confirmed")
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(ContainerID(new)!))
        #expect(made.alternatives.map(\.id) == shown.map(\.id))
        #expect(made.alternatives.map(\.title) == shown.map(\.title))
    }

    /// An alternative drafted by cloning a serial's sequence plays what it does, by reference, until it is
    /// edited: a special in place of an item, another inserted, an item dropped, two moved; a special
    /// replaced, unassigned elsewhere, or in a discarded alternative is unassigned again; each change
    /// makes the stop pending; and storing makes the alternative as it was left.
    @Test func anAlternativeDraftedFromASequenceIsEditedAndStoredAsLeft() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pilot = Self.episode("Q3761", "The Dead Planet (Unaired Pilot)")
        let coda = Self.episode("Q3762", "A Pilot Coda")
        let stray = Self.episode("Q3763", "A Stray Trailer")
        let colour = Self.episode("Q3764", "The Daleks in Colour")
        let (series, contents, serial, _, fakes) = Self.daleks([pilot, coda, stray, colour])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        try await walking.confirm(id, in: &walk)
        let cloned = walk.cloneSequence(0, of: id, titled: "Pilot")
        let draft = try #require(cloned)
        #expect(walk.state(of: id) == .pending, "cloning makes the stop pending")
        #expect(
            walk.alternatives(draftedAt: id).first?.entries
                == ["part-1", "part-2", "part-3", "part-4"].map {
                    .item($0)
                }
        )
        #expect(
            walk.alternatives(at: id).last?.plays == ["The Dead Planet", "The Survivors", "The Escape", "The Ambush"]
        )

        walk.replace(0, in: draft, with: stray.id, of: id)
        walk.replace(0, in: draft, with: pilot.id, of: id)
        #expect(walk.placements[stray.id] == nil, "the special it replaced is unassigned")
        walk.insert(coda.id, into: draft, at: 4, of: id)
        walk.removeEntry(2, from: draft, of: id)
        walk.moveEntries([2], to: 1, in: draft, of: id)
        walk.retitle(draft, to: "The pilot", of: id)
        walk.insert(pilot.id, into: draft, at: 2, of: id)
        walk.insert(pilot.id, into: draft, at: 0, of: id)
        #expect(walk.alternatives(draftedAt: id).first?.entries.first == .special(pilot.id), "moved, and back")
        #expect(walk.placements[pilot.id] == .alternative(of: id, draft: draft))
        #expect(walk.title(of: .special(pilot.id), at: id) == pilot.title)
        #expect(walk.title(of: .item("part-2"), at: id) == "The Survivors")
        #expect(
            walk.alternatives(at: id).last
                == ReviewWalk.StopAlternative(
                    id: "the-pilot",
                    title: "The pilot",
                    plays: ["The Dead Planet (Unaired Pilot)", "The Ambush", "The Survivors", "A Pilot Coda"],
                    isPlaced: true
                )
        )

        // A special moved elsewhere leaves the alternative; one in a discarded alternative is unassigned.
        walk.insert(stray.id, into: draft, at: 0, of: id)
        walk.place(stray.id, .extra(of: id, type: "trailer"))
        #expect(walk.alternatives(draftedAt: id).first?.entries.contains(.special(stray.id)) == false)
        let colourDraft = walk.draftAlternative(at: id, titled: "In colour", playing: colour.id)
        walk.discard(colourDraft, of: id)
        #expect(walk.placements[colour.id] == nil && walk.alternatives(draftedAt: id).count == 1)
        walk.place(stray.id, nil)
        // A clone of a sequence that refers to the serial's items plays them, and one left empty is not
        // made.
        let broadcast = walk.cloneSequence(1, of: id, titled: "Empty")
        #expect(walk.alternatives(draftedAt: id).last?.entries == [.item("part-1")])
        walk.removeEntry(0, from: try #require(broadcast), of: id)

        try await walking.confirm(id, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(serial.id))
        #expect(made.alternatives.last == Alternative(id: "the-pilot", sequence: "the-pilot", title: "The pilot"))
        #expect(!made.sequences.contains { $0.id == "empty" }, "the empty one is not made")
        let sequence = try #require(made.sequences.last)
        #expect(sequence.items.map(\.externalRefs) == [[pilot.item], [], [], [coda.item]])
        #expect(sequence.items.map(\.reference?.item.value) == [nil, "part-4", "part-2", nil])
    }

    /// A drafted alternative cloned plays what it does, its specials included: each an entry of the first
    /// alternative that plays it, and referred to from the clone. Taken out of the first, a special is
    /// placed in the clone; taken out of both, or placed elsewhere, out of every one.
    @Test func aDraftedAlternativeClonedSharesItsSpecials() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pilot = Self.episode("Q3781", "The Dead Planet (Unaired Pilot)")
        let coda = Self.episode("Q3782", "A Pilot Coda")
        let (series, contents, serial, _, fakes) = Self.daleks([pilot, coda])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        walk.place(pilot.id, .version(of: id, item: "part-1", title: "Pilot"))
        let first = try #require(walk.alternatives(draftedAt: id).first?.id)
        walk.insert(coda.id, into: first, at: 4, of: id)
        let cloned = walk.cloneDraft(first, of: id, titled: "Pilot, short")
        let clone = try #require(cloned)
        #expect(walk.cloneDraft("no-such-draft", of: id, titled: "Nothing") == nil)
        walk.removeEntry(2, from: clone, of: id)
        #expect(walk.alternatives(draftedAt: id).last?.entries.contains(.special(pilot.id)) == true)

        // Taken out of the first, the coda is the clone's; taken out of the clone too, it is unassigned.
        walk.removeEntry(4, from: first, of: id)
        #expect(walk.placements[coda.id] == .alternative(of: id, draft: clone))
        let copy = walk
        walk.discard(clone, of: id)
        #expect(walk.placements[coda.id] == nil)
        walk = copy
        var elsewhere = copy
        elsewhere.place(pilot.id, .extra(of: id, type: "featurette"))
        #expect(elsewhere.alternatives(draftedAt: id).allSatisfy { !$0.entries.contains(.special(pilot.id)) })

        try await walking.confirm(id, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(serial.id))
        #expect(made.alternatives.suffix(2).map(\.title) == ["Pilot", "Pilot, short"])
        let pilotItem = try #require(made.sequences[made.sequences.count - 2].items.first?.id)
        let short = try #require(made.sequences.last)
        #expect(short.items.first?.reference?.item == pilotItem, "the clone refers to the first's entry")
        #expect(short.items.map(\.reference?.item.value) == [pilotItem.value, "part-2", "part-4", nil])
        #expect(short.items.last?.externalRefs == [coda.item], "the coda's entry is the clone's")
    }

    /// A held stop's sequences renamed are renamed when the walk is stored, with the alternatives and the
    /// placed specials naming them; a name another sequence has is refused; and the stop is pending again.
    @Test func aHeldStopsSequencesAreRenamedWhenStored() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let trailer = Self.episode("Q3791", "The Daleks: Trailer")
        let (series, contents, serial, _, fakes) = Self.daleks([trailer])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        walk.place(trailer.id, .entry(in: id, sequence: "parts", position: 1))
        try await walking.confirm(id, in: &walk)
        let primary = walk.renameSequence(0, at: id, to: "Episodes")
        #expect(primary)
        #expect(walk.state(of: id) == .pending)
        #expect(walk.sequenceName(0, at: id) == "episodes")
        #expect(walk.placements[trailer.id] == .entry(in: id, sequence: "episodes", position: 1))
        let taken = walk.renameSequence(1, at: id, to: "episodes")
        #expect(!taken, "the primary sequence has it")
        let missing = walk.renameSequence(5, at: id, to: "spare")
        #expect(!missing, "no such sequence")
        let alternate = walk.renameSequence(1, at: id, to: "As broadcast")
        #expect(alternate)
        #expect(walk.sequenceName(1, at: id) == "as-broadcast")

        try await walking.confirm(id, in: &walk)
        #expect(try walk.plan().steps.first { $0.id == "edit:\(id)" }?.described.contains("a sequence's name") == true)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(serial.id))
        #expect(made.sequences.map(\.id) == ["episodes", "as-broadcast"])
        #expect(made.alternatives == [Alternative(id: "broadcast", sequence: "as-broadcast", title: "As broadcast")])
        #expect(made.sequences[0].items[1].externalRefs == [trailer.item], "placed in it, renamed")
    }

    /// A held stop's entries are listed as storing will leave them, a special placed there among them,
    /// and moved: the order is kept with the walk and gives the stop's edit its primary sequence, and an
    /// entry the order does not name, as a special placed after it was given, keeps its place. Undone,
    /// the entries are listed as they were.
    @Test func aHeldStopsEntriesMovedAreStoredInTheirNewOrder() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let trailer = Self.episode("Q3791", "The Daleks: Trailer")
        let teaser = Self.episode("Q3792", "The Daleks: Teaser")
        let (series, contents, serial, _, fakes) = Self.daleks([trailer, teaser])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        let entries = try #require(walk.container(id)?.sequences.first?.items)
        let parts = entries.compactMap(\.id)
        try #require(parts.count > 2)
        let keys = parts.map { "item:\($0.value)" }
        walk.place(trailer.id, .entry(in: id, sequence: "parts", position: 1))
        let listed = walk.storedEntries(at: id)
        #expect(listed.map(\.id) == [keys[0], "wikidata:Q3791"] + keys.dropFirst())
        #expect(listed[1].isAdded && listed[1].title == "The Daleks: Trailer" && !listed[0].isAdded)
        try await walking.confirm(id, in: &walk)

        let first = walk.arrange(keys[0], at: id, before: nil)
        #expect(first)
        #expect(walk.state(of: id) == .pending)
        #expect(walk.storedEntries(at: id).map(\.id) == ["wikidata:Q3791"] + keys.dropFirst() + [keys[0]])
        var back = walk
        let backFirst = back.arrange(keys[0], at: id, before: "wikidata:Q3791")
        #expect(backFirst && back.storedEntries(at: id).map(\.id) == [keys[0], "wikidata:Q3791"] + keys.dropFirst())
        let nowhere = walk.arrange("item:nothing", at: id, before: nil)
        let unmoved = walk.arrange(keys[0], at: id, before: nil)
        let beforeNothing = walk.arrange(keys[1], at: id, before: "item:nothing")
        #expect(!nowhere && !unmoved && !beforeNothing)
        walk.place(teaser.id, .entry(in: id, sequence: "parts", position: 0))
        #expect(
            walk.storedEntries(at: id).map(\.id) == ["wikidata:Q3792", "wikidata:Q3791"] + keys.dropFirst() + [keys[0]]
        )

        let file = folder.appendingPathComponent("walks.json")
        try ReviewWalkStore(file: file).save(walk, for: "silo")
        walk = try #require(ReviewWalkStore(file: file).walk(rootedAt: walk.root, in: walk.library, of: "silo"))
        #expect(walk.arrangedEntries[id]?.last == keys[0], "kept with the walk")
        var undone = walk
        undone.unarrange(id)
        #expect(
            undone.storedEntries(at: id).map(\.id) == ["wikidata:Q3792", keys[0], "wikidata:Q3791"] + keys.dropFirst()
        )

        try await walking.confirm(id, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(serial.id)?.sequences.first?.items)
        #expect(made.prefix(2).map(\.externalRefs) == [[teaser.item], [trailer.item]])
        #expect(made.dropFirst(2).compactMap(\.id) == Array(parts.dropFirst()) + [parts[0]])

        // An entry new to it carrying no Wikidata item goes by its id, and a reference by what it refers to.
        let added = Entry.leaf(Entry.Leaf(id: ItemID("extra-1")!, type: .episode))
        #expect(AdminConsole.key(of: added, held: []) == "item:extra-1")
        #expect(AdminConsole.key(of: .ref(EntryRef(item: parts[0])), held: []) == "ref::\(parts[0].value)")
    }

    /// A container added beneath a held stop is a new stop, ticked there: confirmed with it, it is made
    /// beneath the held one, named last in its primary sequence, whose id its own goes by. Unticked, it
    /// leaves the walk once the held stop is confirmed. One added beneath a new stop is a container of its
    /// draft. An id the walk has already is refused.
    @Test func aContainerAddedBeneathAStopIsMadeBeneathIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, serial, _, fakes) = Self.daleks([])
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walkToTheSerial(walking, series, serial)
        let id = serial.id.value
        try await walking.confirm(id, in: &walk)
        let extras = ContainerID("00000000000001f1")!
        let added = walk.addContainer(extras, type: .collection, title: Title("Extras")!, beneath: id)
        #expect(added)
        #expect(walk.isNew(extras.value) && walk.state(of: id) == .pending)
        #expect(walk.addedContainers(at: id) == [extras.value])
        #expect(walk.container(extras.value)?.sequences.map(\.id) == [walk.sequenceName(0, at: id)])
        let again = walk.addContainer(extras, type: .collection, title: Title("Extras")!, beneath: id)
        #expect(!again, "the walk has it")
        let spare = ContainerID("00000000000001f2")!
        walk.addContainer(spare, type: .collection, title: Title("Spare")!, beneath: id)
        walk.stops[id]?.chosen.remove("group:\(spare.value)")
        #expect(
            walk.sequence(at: id).suffix(2) == [.added(extras.value), .added(spare.value)],
            "listed last, unticked or not"
        )
        let dropped = ContainerID("00000000000001f4")!
        walk.addContainer(dropped, type: .collection, title: Title("Dropped")!, beneath: id)
        walk.dropContainer(dropped.value)
        #expect(walk.stops[dropped.value] == nil && walk.drafts[dropped.value] == nil, "removed at once")
        #expect(walk.stops[id]?.children.contains(dropped.value) == false)
        #expect(walk.stops[id]?.chosen.contains("group:\(dropped.value)") == false)
        let moved = walk.arrange("child:\(spare.value)", at: id, before: "child:\(extras.value)")
        #expect(moved)
        #expect(walk.sequence(at: id).suffix(2) == [.added(spare.value), .added(extras.value)])
        #expect(walk.stops[id]?.children.suffix(2) == [spare.value, extras.value], "the walk's order too")
        walk.unarrange(id)

        try await walking.confirm(id, choosing: walk.stops[id]?.chosen ?? [], in: &walk)
        #expect(walk.stops[spare.value] == nil && walk.drafts[spare.value] == nil, "unticked, it leaves")
        #expect(walk.addedContainers(at: id) == [extras.value])
        let inIt = ContainerID("00000000000001f3")!
        let beneathNew = walk.addContainer(inIt, type: .serial, title: Title("Inside")!, beneath: extras.value)
        #expect(beneathNew)
        #expect(walk.drafts[extras.value]?.container(inIt.value) != nil, "in the new stop's draft")
        try await walking.confirm(extras.value, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(extras))
        #expect(made.title.rawValue == "Extras" && made.type == .collection)
        #expect(held.container(serial.id)?.sequences.first?.items.last?.childContainer == extras)
    }

    /// A container added to a drafted alternative of a held stop is a new stop beneath it, ticked there,
    /// and made beneath it when the walk is stored, named in the alternative's sequence alone. One added
    /// to an alternative of a new stop is a container of its draft, a stop once the new one is confirmed,
    /// and made with it. Taken out of the alternative, it leaves the walk.
    @Test func aContainerAddedToAStopsDraftedAlternativeIsMadeInItAlone() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, _) = Self.missingSeason()
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let stop = series.id.value
        let new = try #require(walk.drafts.keys.first)
        let heldDraft = walk.draftAlternative(at: stop, titled: "Omnibus")
        let omnibus = ContainerID("00000000000001f4")!
        let atHeld = walk.addContainer(
            omnibus,
            type: .collection,
            title: Title("Omnibus")!,
            toAlternative: heldDraft,
            of: stop
        )
        #expect(atHeld && walk.isNew(omnibus.value) && walk.addedContainers(at: stop) == [omnibus.value])
        #expect(!walk.sequence(at: stop).contains(.added(omnibus.value)), "not listed in the primary sequence")
        let spare = ContainerID("00000000000001f5")!
        walk.addContainer(spare, type: .collection, title: Title("Spare")!, toAlternative: heldDraft, of: stop)
        walk.removeEntry(1, from: heldDraft, of: stop)
        #expect(walk.stops[spare.value] == nil && walk.drafts[spare.value] == nil, "out of the alternative, gone")

        let newDraft = walk.draftAlternative(at: new, titled: "Extended")
        let extras = ContainerID("00000000000001f6")!
        let atNew = walk.addContainer(
            extras,
            type: .collection,
            title: Title("Extras")!,
            toAlternative: newDraft,
            of: new
        )
        #expect(atNew && walk.drafts[new]?.container(extras.value) != nil)
        let spareNew = ContainerID("00000000000001f7")!
        walk.addContainer(spareNew, type: .collection, title: Title("Spare")!, toAlternative: newDraft, of: new)
        walk.removeEntry(1, from: newDraft, of: new)
        #expect(walk.drafts[new]?.container(spareNew.value) == nil, "out of the new stop's draft")
        let entries = try #require(walk.container(new)?.sequences.first?.items)
        walk.move(try #require(entries.first?.id), at: new, before: nil)
        #expect(walk.drafts[new]?.container(extras.value) != nil, "kept as the new stop is shaped again")

        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        try await walking.confirm(omnibus.value, in: &walk)
        try await walking.confirm(new, choosing: ["ref::wikidata:Q904"], in: &walk)
        #expect(walk.stops[extras.value] != nil, "a stop once the new one is confirmed")
        try await walking.confirm(extras.value, in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)

        let madeSeries = try #require(held.container(series.id))
        #expect(held.container(omnibus) != nil)
        #expect(!madeSeries.sequences[0].items.contains { $0.childContainer == omnibus })
        let omnibusSequence = madeSeries.sequences.first { $0.id == madeSeries.alternatives.last?.sequence }
        #expect(omnibusSequence?.items.map(\.childContainer) == [omnibus])
        let madeSeason = try #require(held.container(ContainerID(new)!))
        #expect(held.container(extras) != nil)
        #expect(madeSeason.sequences.dropFirst().first?.items.first?.childContainer == extras)
    }

    /// A held stop's children list what it holds already among what storing adds, in the order storing
    /// leaves them, an unticked child in its place to be ticked there, and are moved there as it is.
    @Test func aHeldStopsChildrenAreListedInTheOrderStoringLeavesThem() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        walk.identify(season.id.value, as: "Q6981")
        walk.read(
            try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let (stop, held) = (season.id.value, serial.id.value)
        let (evil, pyramids) = (Array(episodes[4..<8].map(\.id)), Array(episodes[8...].map(\.id)))
        walk.stops[stop]?.chosen.formUnion(evil.map { "episode:\($0)" })
        walk.group(pyramids, at: stop, into: "00000000000001d3", type: .serial, title: Title("Pyramids")!)
        walk.stops[stop]?.chosen.remove("episode:\(evil[1])")
        let keys = { (children: [HeldStopChild]) in children.map(\.key) }
        let listed = ["child:\(held)"] + evil.map { "wikidata:\($0)" } + ["child:00000000000001d3"]
        #expect(keys(walk.sequence(at: stop)) == listed, "the unticked episode and the group in their places")
        let heldChild = try #require(walk.heldChildren(at: stop).first)
        #expect(walk.sequence(at: stop).first == .held(heldChild))

        let moved = walk.arrange("child:00000000000001d3", at: stop, before: "child:\(held)")
        #expect(moved)
        #expect(keys(walk.sequence(at: stop)) == [listed.last!] + listed.dropLast())
        walk.stops[stop]?.chosen.insert("episode:\(evil[1])")
        #expect(keys(walk.sequence(at: stop)) == [listed.last!] + listed.dropLast(), "ticked where it was")

        // At the serial's own stop, the parts it holds are listed before the missing parts put into it;
        // the rest are left out, so the stops beneath the season are the group and the serial.
        walk.add([evil[0]], toHeld: held, at: stop)
        walk.stops[stop]?.chosen.subtract(evil.dropFirst().map { "episode:\($0)" })
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        walk.read(
            try await console.compare(
                held,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let items = try #require(walk.container(held)?.sequences.first?.items)
        let parts = items.compactMap(\.id)
        let serialListed = walk.sequence(at: held)
        #expect(keys(serialListed) == parts.map { "item:\($0.value)" } + ["wikidata:\(evil[0])"])
        let holding = serialListed.dropLast().allSatisfy { child in
            if case .entry(let entry) = child { !entry.isAdded } else { false }
        }
        #expect(holding, "what it holds, shown as held")
        #expect(serialListed.last.map { if case .episode = $0 { true } else { false } } == true)

        // The group, moved before its stop was drafted, is named where it was moved once it is made.
        try await walking.confirm("00000000000001d3", in: &walk)
        let edit = try #require(Self.edit(of: stop, in: try walk.plan())?.value)
        #expect(edit.sequences.first?.items.first?.childContainer?.value == "00000000000001d3")
        #expect(keys(walk.sequence(at: stop)).first == "child:00000000000001d3")

        // The walk takes the stops beneath in that order, and again as soon as they are moved.
        let group = "00000000000001d3"
        #expect(walk.stops[stop]?.children == [group, held])
        #expect(walk.order.firstIndex(of: group)! < walk.order.firstIndex(of: held)!)
        walk.arrange("child:\(held)", at: stop, before: "child:\(group)")
        #expect(walk.stops[stop]?.children == [held, group])
        walk.unarrange(stop)
        #expect(walk.stops[stop]?.children == [held, group], "as storing would leave them unmoved")
        walk.arrange("child:\(group)", at: stop, before: nil)
        walk.arrange("child:\(group)", at: stop, before: "child:\(held)")
        #expect(walk.stops[stop]?.children == [group, held])
    }

    /// A group made of a held stop's missing episodes has its primary sequence go by the stop's, as the
    /// stop's is renamed; renamed beneath, the stop's sequence and each container's beneath it the walk
    /// knows are renamed, a held one not yet read as its edit is made.
    @Test func aStopsPrimarySequenceIsRenamedBeneathItAndGivenToItsGroups() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, season, serial, fakes, episodes) = Self.unmatchedSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series, season, serial]))
        let walking = Walking(console: console, home: home, database: database, fakes)
        var walk = try await walking.walk(series.id.value)
        try await walking.confirm(season.id.value, in: &walk)
        walk.identify(season.id.value, as: "Q6981")
        walk.read(
            try await console.compare(
                season.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        let (stop, group) = (season.id.value, "00000000000001d3")
        let renamed = walk.renameSequence(0, at: stop, to: "Serials")
        #expect(renamed)
        walk.group(
            Array(episodes[4..<8].map(\.id)),
            at: stop,
            into: group,
            type: .serial,
            title: Title("Planet of Evil")!
        )
        try await walking.confirm(stop, choosing: walk.stops[stop]?.chosen ?? [], in: &walk)
        #expect(walk.container(group)?.sequences.first?.id == "serials", "the group's goes by the stop's")

        #expect(walk.containers(beneath: stop) == [serial.id.value, group])
        #expect(walk.container(serial.id.value) == nil, "the held serial not read yet")
        let beneath = walk.renameSequence(0, at: stop, to: "Chapters", beneath: true)
        #expect(beneath)
        #expect(
            [stop, serial.id.value, group].map { walk.sequenceName(0, at: $0) } == ["chapters", "chapters", "chapters"]
        )
        #expect(walk.state(of: serial.id.value) == .pending)

        walk.read(
            try await console.compare(
                serial.id.value,
                in: "tv",
                of: home,
                from: database,
                wikidata: fakes.wikidata,
                tmdb: fakes.tmdb,
                identified: walk.identified
            )
        )
        try await walking.confirm(serial.id.value, in: &walk)
        let plan = try walk.plan()
        #expect(Self.edit(of: serial.id.value, in: plan)?.value?.sequences.first?.id == "chapters")
    }

    /// Entries regrouped into a new container make its primary sequence go by the id of the container's
    /// they were made out of; a draft's container renamed beneath renames the containers beneath it.
    @Test func aRegroupedContainersPrimarySequenceIsItsParentsAndRenamedBeneathIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, _) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        let walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        var tree = try #require(walk.drafts[new])
        let drafted = try #require(tree.container(new))
        let items = drafted.sequences[0].items.compactMap(\.id)
        let primary = tree.container(new)?.sequences.first?.id
        let serial = try await database.provisionalID()
        tree.regroup(items, in: new, into: serial, type: .serial, title: Title("The Smugglers")!)
        #expect(tree.container(serial.value)?.sequences.first?.id == primary)

        let renamed = tree.renameSequence(0, of: new, to: "Broadcast", beneath: true)
        #expect(renamed)
        #expect(tree.container(new)?.sequences.first?.id == "broadcast")
        #expect(tree.container(serial.value)?.sequences.first?.id == "broadcast")
        let refused = tree.renameSequence(4, of: new, to: "Spare", beneath: true)
        #expect(!refused)
    }

    /// A new stop's sequence renamed is shaped in its draft, the specials placed in it with it.
    @Test func aNewStopsSequenceIsRenamedInItsDraft() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        let old = try #require(walk.sequenceName(0, at: new))
        walk.place(special.id, .entry(in: new, sequence: old, position: 1))
        let newPrimary = walk.renameSequence(0, at: new, to: "Broadcast order")
        #expect(newPrimary)
        let newMissing = walk.renameSequence(3, at: new, to: "Spare")
        #expect(!newMissing)
        #expect(walk.container(new)?.sequences.first?.id == "broadcast-order")
        #expect(walk.placements[special.id] == .entry(in: new, sequence: "broadcast-order", position: 1))
        #expect(walk.sequenceName(9, at: new) == nil)

        try await walking.confirm(new, choosing: ["ref::wikidata:Q904"], in: &walk)
        try await walking.confirmDrafted(in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(ContainerID(new)!))
        #expect(made.sequences.first?.id == "broadcast-order")
        #expect(
            made.sequences.first.map { Self.ids(Array($0.items.dropFirst().prefix(1)), in: held.container) }
                == [[special.item]]
        )
    }

    /// A new stop's entry moved is stored where it was moved to, and a special placed after it is
    /// stored after it still.
    @Test func aNewStopsEntryMovedIsStoredWhereItWasMovedWithWhatFollowedIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        let entries = try #require(walk.container(new)?.sequences.first?.items)
        let items = entries.compactMap(\.id)
        try #require(items.count > 1)
        walk.place(special.id, .entry(in: new, position: 1))
        let moved = walk.move(items[0], at: new, before: nil)
        #expect(moved)
        #expect(walk.container(new)?.sequences.first?.items.compactMap(\.id) == Array(items[1...]) + [items[0]])
        #expect(walk.placements[special.id] == .entry(in: new, position: items.count), "after the entry still")
        let unmoved = walk.move(items[0], at: new, before: nil)
        #expect(!unmoved, "last already")
        #expect(walk.storedEntries(at: new).isEmpty, "moved in its draft instead")

        try await walking.confirm(new, choosing: ["ref::wikidata:Q904"], in: &walk)
        try await walking.confirmDrafted(in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(ContainerID(new)!)?.sequences.first?.items)
        #expect(made.compactMap(\.id).filter(items.contains) == Array(items[1...]) + [items[0]])
        #expect(Self.ids(made.suffix(1), in: held.container) == [[special.item]])
    }

    /// A special dropped among a stop's children is placed in its primary sequence before the child it was
    /// dropped on, or last: in a held stop listed there, moved as the operator would move it; in a new stop
    /// and a draft from Wikidata, at that position of its draft.
    @Test func aSpecialDroppedAmongAStopsChildrenIsPlacedBeforeTheChild() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pilot = Self.episode("Q3771", "The Dead Planet (Unaired Pilot)")
        let colour = Self.episode("Q3772", "The Daleks in Colour")
        let (series, contents, serial, _, fakes) = Self.daleks([pilot, colour])
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)
        let stop = serial.id.value
        var walk = try await walkToTheSerial(walking, series, serial)
        let held = walk.sequence(at: stop).map(\.key)
        try #require(held.count == 4)

        walk.place(pilot.id, at: stop, before: held[2])
        let placed = walk.sequence(at: stop).map(\.key)
        let added = placed.first { !held.contains($0) }
        let pilotKey = try #require(added)
        let expected: [String] = Array(held[..<2]) + [pilotKey] + Array(held[2...])
        #expect(placed == expected)
        #expect(walk.placements[pilot.id] == .entry(in: stop))
        walk.place(colour.id, at: stop, before: nil)
        let both = walk.sequence(at: stop).map(\.key)
        #expect(both.count == 6)
        #expect(Array(both.dropLast()) == expected, "last")
        #expect(walk.placements[colour.id] == .entry(in: stop))
        walk.place(pilot.id, at: stop, before: held[0])
        #expect(walk.sequence(at: stop).map(\.key).prefix(2) == [pilotKey, held[0]], "placed here already, moved")

        // In a new stop, and in a draft from Wikidata, at the position of the entry dropped on.
        let (newSeries, newContents, newFakes, _, special) = Self.missingSeason()
        let (newConsole, newHome) = try await Self.smddbConsole(HeldLibrary([newSeries] + newContents))
        let newWalking = Walking(console: newConsole, home: newHome, database: database, newFakes)
        var newWalk = try await newWalking.walk(newSeries.id.value, choosing: ["child:Q904"])
        let new = try #require(newWalk.drafts.keys.first)
        let entries = newWalk.container(new)?.sequences.first?.items ?? []
        let items = entries.compactMap(\.id)
        try #require(items.count > 2)
        newWalk.place(special.id, at: new, before: items[2].value)
        #expect(newWalk.placements[special.id] == .entry(in: new, position: 2))
        // Listed in its place among the entries, an entry moved before it going before the one after it.
        let specialKey = "special:\(special.id)"
        let listed = DraftTree.children(
            of: newWalk.container(new),
            placements: newWalk.placements,
            specials: newWalk.specials
        )
        let listedKeys = listed.map(\.key)
        let expectedKeys: [String] = items[..<2].map(\.value) + [specialKey] + items[2...].map(\.value)
        #expect(listedKeys == expectedKeys)
        let container = newWalk.container(new)
        #expect(DraftTree.entry(before: specialKey, in: container, placements: newWalk.placements) == items[2])
        #expect(DraftTree.entry(before: items[1].value, in: container, placements: newWalk.placements) == items[1])
        #expect(DraftTree.entry(before: nil, in: container, placements: newWalk.placements) == nil)
        newWalk.place("Q4242", at: new, before: specialKey)
        #expect(newWalk.placements["Q4242"] == .entry(in: new, position: 2), "before the special, at its place")
        newWalk.place(special.id, at: new, before: nil)
        #expect(newWalk.placements[special.id] == .entry(in: new))
        let last = DraftTree.children(of: container, placements: newWalk.placements, specials: newWalk.specials)
        #expect(last.last == .special(Special(episode: special)))
        #expect(DraftTree.entry(before: specialKey, in: container, placements: newWalk.placements) == nil)

        // A container holding nothing yet lists the special placed in it alone; one placed elsewhere is not.
        let empty = Container(id: ContainerID("00000000000005f1")!, type: .episode, title: Title("The Five Doctors")!)
        let alone = DraftTree.children(
            of: empty,
            placements: [special.id: .entry(in: empty.id.value), "Q4242": .extra(of: empty.id.value, type: "trailer")],
            specials: [Special(episode: special)]
        )
        #expect(alone == [.special(Special(episode: special))])
        #expect(DraftTree.children(of: nil, placements: [:], specials: [Special(episode: special)]).isEmpty)
        #expect(DraftChild.special("part-1") == nil)

        var tree = try #require(newWalk.drafts[new])
        tree.place(special.id, in: new, before: items[1].value)
        #expect(tree.placements[special.id] == .entry(in: new, position: 1))
    }

    /// A walk kept with a special as another version of an item, or of a container, is read with each
    /// drafted as an alternative the special is placed in.
    @Test func versionsKeptBeforeAlternativesWereDraftedAreReadAsDrafts() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pilot = Self.episode("Q3771", "The Dead Planet (Unaired Pilot)")
        let colour = Self.episode("Q3772", "The Daleks in Colour")
        let (series, contents, serial, _, fakes) = Self.daleks([pilot, colour])
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)
        let id = serial.id.value

        var walk = try await walkToTheSerial(walking, series, serial)
        walk.placements[pilot.id] = .version(of: id, item: "part-1", title: "Pilot")
        walk.placements[colour.id] = .edition(of: id, title: "In colour")
        let file = folder.appendingPathComponent("walks.json")
        try ReviewWalkStore(file: file).save(walk, for: "silo")
        let read = try #require(ReviewWalkStore(file: file).walk(rootedAt: walk.root, in: walk.library, of: "silo"))
        let drafts = read.alternatives(draftedAt: id)
        #expect(drafts.map(\.title) == ["Pilot", "In colour"])
        #expect(drafts.first?.entries == [.special(pilot.id), .item("part-2"), .item("part-3"), .item("part-4")])
        #expect(drafts.last?.entries == [.special(colour.id)])
        #expect(read.placements[pilot.id] == .alternative(of: id, draft: drafts[0].id))
    }

    /// A new stop leaving the walk takes the alternatives drafted for it.
    @Test func aNewStopsDraftedAlternativesLeaveWithIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        walk.draftAlternative(at: new, titled: "Extended", playing: special.id)
        #expect(walk.unassigned.isEmpty)
        walk.stops[series.id.value]?.chosen.remove("child:Q904")
        try await walking.confirm(series.id.value, in: &walk)
        #expect(walk.draftedAlternatives.isEmpty && walk.unassigned.map(\.id) == [special.id])
    }

    /// A new season's episodes regrouped into two serials make each serial a new stop beneath it, made
    /// with it in one creation, a special placed in one held in its sidecar.
    @Test func aNewSeasonsSerialsAreStopsBeneathIt() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, contents, fakes, _, special) = Self.missingSeason()
        let concert = Self.episode("Q3802", "Doctor Who at the Proms")
        fakes.specials.append(concert)
        let held = HeldLibrary([series] + contents)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        let drafted = try #require(walk.container(new))
        let items = drafted.sequences[0].items.compactMap(\.id)
        let (first, second) = (try await database.provisionalID(), try await database.provisionalID())
        var proms = Container(id: try await database.provisionalID(), type: .series, title: Title("At the Proms")!)
        proms.sequences = [Sequence(id: "concerts", items: [])]
        walk.shape(new) {
            $0.regroup(Array(items[0...1]), in: new, into: first, type: .serial, title: Title("Part A")!)
        }
        walk.shape(new) {
            $0.regroup(Array(items[2...3]), in: new, into: second, type: .serial, title: Title("Part B")!)
        }
        try await walking.confirm(new, in: &walk)
        #expect(walk.stops[new]?.children == [first.value, second.value])
        #expect([first, second].allSatisfy { walk.isNew($0.value) && walk.state(of: $0.value) == .pending })
        try await walking.confirm(second.value, in: &walk)
        walk.place(special.id, .extra(of: second.value, type: EntryType.featurette.rawValue))
        #expect(walk.state(of: second.value) == .pending, "placed there after it was confirmed, pending again")
        try await walking.confirm(second.value, in: &walk)
        walk.place(concert.id, .breakout(proms.id.value, from: first.value, asExtra: true), companion: proms)
        try await walking.confirm(first.value, in: &walk)
        try await walking.confirm(proms.id.value, in: &walk)
        #expect([first, second].allSatisfy { walk.state(of: $0.value) == .willCreate })
        #expect(walk.state(of: new) == .willCreate)

        var unconfirmed = walk
        unconfirmed.unconfirm(first.value)
        let without = try unconfirmed.plan()
        #expect(!without.made.contains(first.value) && without.made.contains(second.value), "a serial not confirmed")
        #expect(unconfirmed.state(of: first.value) == .pending)
        unconfirmed.unconfirm(new)
        #expect(unconfirmed.state(of: second.value) == .waiting(on: new), "waiting on the season above it")

        // The serials' parts, each a stop of its own, confirmed too, so the serials are made holding them.
        try await walking.confirmDrafted(in: &walk)
        let plan = try walk.plan()
        let beneath = (walk.drafts[new]?.containers.count ?? 0) - 1
        #expect(plan.steps.map(\.id) == ["create:\(proms.id)", "edit:\(series.id)", "create:\(new)"])
        #expect(plan.steps.last?.described == "make Season 4 and the \(beneath) beneath it beneath Doctor Who")
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        #expect(held.container(first)?.sequences[0].items.count == 2)
        #expect(held.container(second)?.extras.map(\.externalRefs) == [[special.item]])
        #expect(held.container(proms.id)?.sequences[0].items.map(\.externalRefs) == [[concert.item]])
        #expect(held.container(first)?.extras.compactMap(\.reference).map(\.container) == [proms.id])
    }

    /// A missing season chosen earlier and unchosen takes its new stop, and its serials' stops, out of the
    /// walk once the series is confirmed again, which says which first; a special placed in one is
    /// unassigned again.
    @Test func unchoosingAMissingSeasonRemovesItsStops() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        let drafted = try #require(walk.container(new))
        let items = drafted.sequences[0].items.compactMap(\.id)
        let serial = try await database.provisionalID()
        walk.shape(new) { $0.regroup(items, in: new, into: serial, type: .serial, title: Title("The Smugglers")!) }
        try await walking.confirm(new, in: &walk)
        walk.place(special.id, .entry(in: serial.value))
        #expect(walk.unassigned.isEmpty)

        walk.stops[series.id.value]?.chosen.remove("child:Q904")
        #expect(walk.leaving(confirming: series.id.value) == [new], "said before it goes")
        try await walking.confirm(series.id.value, in: &walk)
        #expect(walk.drafts.isEmpty && walk.stops[new] == nil && walk.stops[serial.value] == nil)
        #expect(!walk.order.contains(new) && walk.unassigned.map(\.id) == [special.id])
    }

    /// A season drafted from Wikidata whose episodes Wikidata titles as the parts of stories: by default three of
    /// Terror of the Zygons, two of Planet of Evil, and one standing alone.
    private static func storiedSeason(
        _ titles: [String] = [
            "Terror of the Zygons (1)", "Terror of the Zygons (2)", "Terror of the Zygons (3)", "Planet of Evil (1)",
            "Planet of Evil (2)", "Pyramids of Mars",
        ]
    ) -> (DraftTree, season: String, items: [ItemID]) {
        let items = titles.indices.map { ItemID("e\($0 + 1)")! }
        var season = Container(id: ContainerID("00000000000001e1")!, type: .season, title: Title("Season 13")!)
        season.sequences = [
            Sequence(
                id: "episodes",
                items: items.enumerated().map { index, item in
                    .leaf(
                        Entry.Leaf(
                            id: item,
                            type: .episode,
                            externalRefs: [ExternalRef(provider: .wikidata, value: "Q\(6100 + index)")]
                        )
                    )
                }
            )
        ]
        let tree = DraftTree(
            library: "tv",
            item: Wikidata.Item(.series, "Q121"),
            creating: ContainerDraft.Creating(),
            containers: [season],
            top: season.id,
            episodeTitles: Dictionary(uniqueKeysWithValues: titles.enumerated().map { ("Q\(6100 + $0)", $1) })
        )
        return (tree, season.id.value, items)
    }

    /// The storied season drafted as a draft now drafts one, each episode a container of its own beneath
    /// it, carrying Wikidata's title and id.
    private static func storiedSeasonOfContainers() -> (DraftTree, season: String, items: [ItemID], episodes: [String])
    {
        let (leaves, season, items) = storiedSeason()
        var held = leaves.containers[0]
        var episodes: [Container] = []
        for (index, item) in items.enumerated() {
            let ref = "Q\(6100 + index)"
            let id = ContainerID(String(format: "00000000000002%02x", index))!
            var episode = Container(
                id: id,
                type: .episode,
                title: Title(leaves.episodeTitles[ref]!)!,
                externalRefs: [ExternalRef(provider: .wikidata, value: ref)]
            )
            episode.sequences = [
                Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .episode))])
            ]
            episodes.append(episode)
            held.sequences[0].items[index] = .child(Entry.Child(id: item, container: id))
        }
        let tree = DraftTree(
            library: "tv",
            item: Wikidata.Item(.series, "Q121"),
            creating: ContainerDraft.Creating(),
            containers: [held] + episodes,
            top: held.id,
            episodeTitles: leaves.episodeTitles
        )
        return (tree, season, items, episodes.map(\.id.value))
    }

    /// A season's episodes held as containers of their own are its entries and no groups: suggested as
    /// serials by Wikidata's titles, grouped into one with their containers, titled by their part numbers
    /// there, and ungrouped back into the season, their titles kept.
    @Test func aSeasonsEpisodeContainersAreItsEntriesAndNoGroups() throws {
        var (tree, season, items, episodes) = Self.storiedSeasonOfContainers()
        #expect(tree.groups(in: season).isEmpty, "an episode is no group")
        let first = try #require(tree.container(season)?.sequences[0].items.first)
        #expect(tree.episode(of: first)?.id.value == episodes[0])
        #expect(
            tree.suggestedGroups(in: season) == [
                SuggestedGroup(title: "Terror of the Zygons", items: Array(items[0...2]), parts: [1, 2, 3]),
                SuggestedGroup(title: "Planet of Evil", items: Array(items[3...4]), parts: [1, 2]),
            ]
        )

        let zygons = ContainerID("00000000000001e5")!
        tree.regroup(
            Array(items[0...2]),
            in: season,
            into: zygons,
            type: .serial,
            title: Title("Terror of the Zygons")!
        )
        #expect(tree.groups(in: season).map(\.id) == [zygons])
        #expect(tree.parent(of: episodes[0]) == zygons.value && tree.isMade(episodes[0]))
        let renaming = try #require(tree.suggestedRenaming(in: zygons.value))
        #expect(renaming.items == Array(items[0...2]))
        tree.title(renaming.items, in: zygons.value, as: "Part")
        #expect(episodes[0...2].map { tree.container($0)?.title.rawValue } == ["Part 1", "Part 2", "Part 3"])
        #expect(tree.suggestedRenaming(in: zygons.value) == nil, "titled by the operator, Wikidata's no longer stand")

        tree.ungroup(zygons.value)
        #expect(tree.groups(in: season).isEmpty && tree.container(zygons.value) == nil)
        #expect(tree.container(season)?.sequences[0].items.compactMap(\.id) == items)
        #expect(tree.container(episodes[0])?.title.rawValue == "Part 1", "ungrouped, an episode keeps its title")
        #expect(tree.suggestedGroups(in: season).map(\.title) == ["Planet of Evil"])
    }

    /// Runs of a draft's episodes Wikidata titles as `Story (1)`, `Story (2)` and on are suggested as groups
    /// titled by the story; an episode alone, or a title with no part number, is suggested as none.
    @Test func serialsAreSuggestedFromWikidatasTitlesForTheirParts() {
        let (tree, season, items) = Self.storiedSeason()
        #expect(
            tree.suggestedGroups(in: season) == [
                SuggestedGroup(title: "Terror of the Zygons", items: Array(items[0...2]), parts: [1, 2, 3]),
                SuggestedGroup(title: "Planet of Evil", items: Array(items[3...4]), parts: [1, 2]),
            ]
        )
        #expect(DraftTree.story(of: "The Five Doctors") == nil && DraftTree.story(of: "(1)") == nil)
        #expect(DraftTree.story(of: "Dimensions in Time (2)") == "Dimensions in Time")
    }

    /// A group made of a story's parts is not suggested as a group of them again: its parts are
    /// suggested to be titled by their numbers, as `Part 1` and on, and once titled are suggested as
    /// nothing. A group of every part of a story, titled otherwise, is its parts too.
    @Test func aGroupsOwnPartsAreSuggestedToBeTitledByNumberRatherThanGroupedAgain() throws {
        var (tree, season, items) = Self.storiedSeason()
        let zygons = ContainerID("00000000000001e2")!
        let evil = ContainerID("00000000000001e3")!
        tree.regroup(
            Array(items[0...2]),
            in: season,
            into: zygons,
            type: .serial,
            title: Title("Terror of the Zygons")!
        )
        tree.regroup(Array(items[3...4]), in: season, into: evil, type: .serial, title: Title("Evil")!)
        #expect(tree.suggestedGroups(in: zygons.value).isEmpty && tree.suggestedGroups(in: evil.value).isEmpty)
        #expect(tree.suggestedRenaming(in: zygons.value)?.items == Array(items[0...2]))
        #expect(tree.suggestedRenaming(in: evil.value)?.items == Array(items[3...4]))
        #expect(tree.suggestedRenaming(in: season) == nil)

        tree.title(Array(items[0...2]), in: zygons.value, as: "Part")
        #expect(tree.container(zygons.value)?.sequences[0].items.map(\.title) == ["Part 1", "Part 2", "Part 3"])
        #expect(tree.suggestedRenaming(in: zygons.value) == nil, "titled, suggested as nothing")
        #expect(DraftTree.part(of: "Planet of Evil (2)") == 2 && DraftTree.part(of: "Planet of Evil (+2)") == nil)
    }

    /// A draft's entries are moved one at a time, a group as the entry naming it, each before another or
    /// last; the specials placed among them keep after the entries they followed, and one placed first
    /// stays first. An entry is moved only within its container, and to nowhere it is already.
    @Test func aDraftsEntriesAndGroupsAreMovedWithTheSpecialsAfterThem() throws {
        var (tree, season, items) = Self.storiedSeason()
        let zygons = ContainerID("00000000000001e5")!
        tree.regroup(Array(items[0...2]), in: season, into: zygons, type: .serial, title: Title("Zygons")!)
        let group = try #require(tree.container(season)?.sequences[0].items.first?.id)
        tree.placements = ["Q1": .entry(in: season, position: 1), "Q2": .entry(in: season, position: 0)]

        let pyramidsFirst = tree.move(items[5], in: season, before: group)
        #expect(pyramidsFirst)
        #expect(tree.container(season)?.sequences[0].items.compactMap(\.id) == [items[5], group, items[3], items[4]])
        #expect(tree.placements == ["Q1": .entry(in: season, position: 2), "Q2": .entry(in: season, position: 0)])
        let groupLast = tree.move(group, in: season, before: nil)
        #expect(groupLast)
        #expect(tree.container(season)?.sequences[0].items.compactMap(\.id) == [items[5], items[3], items[4], group])
        #expect(tree.placements["Q1"] == .entry(in: season, position: 4), "after the group still")

        let intoAnother = tree.move(items[0], in: season, before: nil)
        let ontoItself = tree.move(items[3], in: season, before: items[3])
        let beforeTheNext = tree.move(items[3], in: season, before: items[4])
        #expect(!intoAnother && !ontoItself && !beforeTheNext)
        let unknown = tree.move(items[3], in: season, before: ItemID("nowhere")!)
        #expect(!unknown)
        #expect(tree.container(zygons.value)?.sequences[0].items.compactMap(\.id) == Array(items[0...2]))
    }

    /// A container added to a draft holds nothing, is named last in its container's primary sequence and
    /// goes by its id, and is made with the draft; entries added to it are a group's. An id the draft has
    /// already is refused.
    @Test func aContainerAddedToADraftIsAnEmptyGroupMadeWithIt() throws {
        var (tree, season, items) = Self.storiedSeason()
        let extras = ContainerID("00000000000001e6")!
        let added = tree.addContainer(
            extras,
            type: .serial,
            typeLabel: "Story",
            title: Title("Extras")!,
            beneath: season
        )
        #expect(added)
        #expect(tree.container(season)?.sequences[0].items.last?.childContainer == extras)
        #expect(tree.groups(in: season).map(\.id) == [extras])
        #expect(tree.container(extras.value)?.sequences.map(\.id) == ["episodes"])
        #expect(tree.container(extras.value)?.sequences[0].items.isEmpty == true)
        #expect(tree.container(extras.value)?.typeLabel == "Story")
        let again = tree.addContainer(extras, type: .serial, title: Title("Again")!, beneath: season)
        let nowhere = tree.addContainer(
            ContainerID("00000000000001e7")!,
            type: .serial,
            title: Title("X")!,
            beneath: "nowhere"
        )
        #expect(!again && !nowhere)

        var empty = tree
        empty.ungroup(extras.value)
        #expect(empty.groups(in: season).isEmpty && empty.container(season)?.sequences[0].items.count == items.count)
        tree.add([items[5]], to: extras.value)
        #expect(tree.container(extras.value)?.sequences[0].items.compactMap(\.id) == [items[5]])
        let making = tree.making
        #expect(making.documents.contains { $0.id == extras })
    }

    /// A container added to a drafted alternative is beneath the container the alternative is of, and
    /// made with it, named in the alternative's sequence alone: a clone of the alternative refers to it
    /// there. Taken out of every alternative playing it, it leaves the draft.
    @Test func aContainerAddedToADraftedAlternativeIsNamedInItAlone() throws {
        var (tree, season, items) = Self.storiedSeason()
        let draft = tree.draftAlternative(at: season, titled: "Extended")
        let extras = ContainerID("00000000000001e8")!
        let added = tree.addContainer(
            extras,
            type: .collection,
            title: Title("Extras")!,
            toAlternative: draft,
            of: season
        )
        #expect(added)
        let again = tree.addContainer(
            extras,
            type: .collection,
            title: Title("Extras")!,
            toAlternative: draft,
            of: season
        )
        let noDraft = tree.addContainer(
            ContainerID("00000000000001e9")!,
            type: .collection,
            title: Title("X")!,
            toAlternative: "nothing",
            of: season
        )
        #expect(!again && !noDraft && tree.container("00000000000001e9") == nil)
        #expect(tree.parent(of: extras.value) == season && tree.isMade(extras.value))
        #expect(tree.groups(in: season).isEmpty, "named in none of the season's own sequences")
        #expect(tree.title(of: .container(extras.value), at: season) == "Extras")
        #expect(tree.container(extras.value)?.sequences.map(\.id) == ["episodes"])
        let cloned = tree.cloneDraft(draft, of: season, titled: "Also extended")
        let clone = try #require(cloned)

        let made = tree.making
        #expect(made.documents.contains { $0.id == extras })
        let madeSeason = try #require(made.documents.first { $0.id.value == season })
        #expect(madeSeason.sequences[0].items.count == items.count)
        let sequences = madeSeason.sequences.dropFirst()
        #expect(sequences.first?.items.first?.childContainer == extras)
        #expect(sequences.last?.items.first?.reference?.item == sequences.first?.items.first?.id, "the clone refers")

        tree.removeEntry(0, from: draft, of: season)
        #expect(tree.container(extras.value) != nil, "the clone plays it still")
        tree.discard(clone, of: season)
        #expect(tree.container(extras.value) == nil && !tree.isMade(extras.value))
    }

    /// A part Wikidata names by another title than the rest of its story's, numbered after the part before
    /// it, is one of the story's parts: suggested with them, titled by the story most of them name, and
    /// titled by its number with them once they are grouped. A story whose numbers start again is a story
    /// of its own.
    @Test func aPartTitledOtherwiseButNumberedOnIsOneOfItsStorysParts() throws {
        var (tree, season, items) = Self.storiedSeason(
            ["Invasion (1)"] + (2...6).map { "Invasion of the Dinosaurs (\($0))" } + [
                "Death to the Daleks (1)", "Death to the Daleks (2)",
            ]
        )
        #expect(
            tree.suggestedGroups(in: season) == [
                SuggestedGroup(title: "Invasion of the Dinosaurs", items: Array(items[0...5]), parts: Array(1...6)),
                SuggestedGroup(title: "Death to the Daleks", items: Array(items[6...7]), parts: [1, 2]),
            ]
        )
        let serial = ContainerID("00000000000001e4")!
        tree.regroup(
            Array(items[0...5]),
            in: season,
            into: serial,
            type: .serial,
            title: Title("Invasion of the Dinosaurs")!
        )
        #expect(tree.suggestedRenaming(in: serial.value)?.parts == Array(1...6))
        tree.title(Array(items[0...5]), in: serial.value, as: "Part")
        #expect(tree.container(serial.value)?.sequences[0].items.map(\.title) == (1...6).map { "Part \($0)" })
    }

    /// A group made of a draft's entries gains selected entries in the container's order, keeps what
    /// the operator gave it, gives up an entry beside itself, and, ungrouped, puts its entries back in its
    /// place and unassigns the specials placed in it; one left with nothing is ungrouped.
    @Test func aDraftsGroupIsAddedToTakenFromAndUngrouped() throws {
        var (tree, season, items) = Self.storiedSeason()
        let serial = ContainerID("00000000000001e2")!
        tree.regroup(Array(items[1...2]), in: season, into: serial, type: .serial, title: Title("Zygons")!)
        var named = try #require(tree.container(serial.value))
        named.outline = "The Zygons beneath Loch Ness."
        tree.set(named)
        #expect(tree.groups(in: season).map(\.id) == [serial] && tree.parent(of: serial.value) == season)

        tree.add([items[0]], to: serial.value)
        let added = try #require(tree.container(serial.value))
        #expect(added.sequences[0].items.compactMap(\.id) == Array(items[0...2]), "in the season's order")
        #expect(added.outline == "The Zygons beneath Loch Ness.", "what it was given kept")
        #expect(tree.container(season)?.sequences[0].items.first?.childContainer == serial, "at the first one's place")

        tree.remove(items[0], from: serial.value)
        #expect(tree.container(season)?.sequences[0].items.first?.id == items[0], "before it, as its first")
        tree.remove(items[2], from: serial.value)
        #expect(tree.container(season)?.sequences[0].items.dropFirst(2).first?.id == items[2], "after it")

        tree.specials = [Special(episode: Self.episode("Q3801", "A Christmas Message"))]
        tree.place("Q3801", .extra(of: serial.value, type: EntryType.featurette.rawValue))
        tree.ungroup(serial.value)
        #expect(tree.container(season)?.sequences[0].items.compactMap(\.id) == items)
        #expect(tree.container(serial.value) == nil && tree.placements.isEmpty)

        let alone = ContainerID("00000000000001e3")!
        tree.regroup([items[5]], in: season, into: alone, type: .serial, title: Title("Pyramids of Mars")!)
        tree.remove(items[5], from: alone.value)
        #expect(tree.container(alone.value) == nil && tree.container(season)?.sequences[0].items.last?.id == items[5])
    }

    /// A draft's entries are all made to begin with; one unticked is left out of what making it makes,
    /// a group with everything in it, and grouped, an entry is made with its group.
    @Test func aDraftsEntryUntickedIsLeftOutOfWhatIsMade() throws {
        var (tree, season, items) = Self.storiedSeason()
        let serial = ContainerID("00000000000001e2")!
        tree.regroup(Array(items[0...2]), in: season, into: serial, type: .serial, title: Title("Zygons")!)
        let entry = try #require(tree.container(season)?.sequences[0].items.first?.id)
        #expect(tree.making.documents.map(\.id.value) == [season, serial.value], "everything, to begin with")

        tree.include(items[3], in: season, false)
        tree.include(entry, in: season, false)
        #expect(tree.isLeftOut(items[3], in: season) && !tree.isMade(serial.value))
        let made = tree.making.documents
        #expect(made.map(\.id.value) == [season], "the group left out with everything in it")
        #expect(made.first?.sequences[0].items.compactMap(\.id) == Array(items[4...5]))

        tree.include(entry, in: season, true)
        let pair = ContainerID("00000000000001e3")!
        tree.regroup(Array(items[3...4]), in: season, into: pair, type: .serial, title: Title("Planet of Evil")!)
        #expect(!tree.isLeftOut(items[3], in: season), "grouped, it is made with its group")
        #expect(tree.making.documents.map(\.id.value) == [season, serial.value, pair.value])
        #expect(tree.making.documents.last?.sequences[0].items.compactMap(\.id) == Array(items[3...4]))
    }

    /// A group unticked in a new stop's draft takes its stop out of the walk, unassigning the specials
    /// placed in it, and ticked again it is a stop once the new stop is confirmed again.
    @Test func aGroupLeftOutOfANewStopLeavesTheWalkUntilTickedAgain() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        let items = try #require(walk.container(new)).sequences[0].items.compactMap(\.id)
        let serial = try await database.provisionalID()
        walk.shape(new) { $0.regroup(items, in: new, into: serial, type: .serial, title: Title("The Smugglers")!) }
        try await walking.confirm(new, in: &walk)
        walk.place(special.id, .entry(in: serial.value))
        let entry = try #require(walk.container(new)?.sequences[0].items.first?.id)

        walk.shape(new) { $0.include(entry, in: new, false) }
        #expect(walk.stops[serial.value] == nil && walk.stops[new]?.children == [])
        #expect(walk.unassigned.map(\.id) == [special.id])
        try await walking.confirm(new, in: &walk)
        #expect(walk.stops[new]?.children == [], "left out, no stop when confirmed again")

        walk.shape(new) { $0.include(entry, in: new, true) }
        try await walking.confirm(new, in: &walk)
        #expect(walk.stops[new]?.children == [serial.value])
    }

    /// A group ungrouped in a new stop's draft takes its stop out of the walk, and the specials placed
    /// in it are unassigned again.
    @Test func aGroupUngroupedInANewStopLeavesTheWalk() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (series, contents, fakes, _, special) = Self.missingSeason()
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + contents))
        let walking = Walking(console: console, home: home, database: database, fakes)

        var walk = try await walking.walk(series.id.value, choosing: ["child:Q904"])
        let new = try #require(walk.drafts.keys.first)
        let items = try #require(walk.container(new)).sequences[0].items.compactMap(\.id)
        let serial = try await database.provisionalID()
        walk.shape(new) { $0.regroup(items, in: new, into: serial, type: .serial, title: Title("The Smugglers")!) }
        try await walking.confirm(new, in: &walk)
        walk.place(special.id, .entry(in: serial.value))
        #expect(walk.stops[new]?.children == [serial.value])

        walk.shape(new) { $0.ungroup(serial.value) }
        #expect(walk.stops[serial.value] == nil && walk.stops[new]?.children == [])
        #expect(walk.unassigned.map(\.id) == [special.id])
    }

    // MARK: Walks kept on this Mac

    /// A walk with two confirmed stops, ticks and a placed special, kept in a file and read back by
    /// another store, as a relaunched console reads it, is the same walk, and stores the same.
    @Test func aWalkIsKeptOnThisMacAndResumed() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        let k9 = Self.episode("Q3901", "K9 and Company")
        fakes.specials = [k9]
        fakes.tmdb.series[121]?.overview = "A time traveller."
        let (console, home) = try await Self.smddbConsole(HeldLibrary([series] + seasons + serials))
        let walking = Walking(console: console, home: home, database: database, fakes)
        let season = seasons[0].id.value

        var walk = try await walking.walk(series.id.value, choosing: ["outline"])
        try await walking.read(season, in: &walk)
        walk.place(k9.id, .entry(in: season, sequence: "stories", position: 0))
        try await walking.confirm(season, in: &walk)
        try await walking.read(serials[0].id.value, in: &walk)
        walk.stops[serials[0].id.value]?.chosen = ["something ticked"]

        let file = folder.appending(path: "tmdb-walks.json")
        try ReviewWalkStore(file: file).save(walk, for: home.id)
        let resumed = try #require(ReviewWalkStore(file: file).walk(rootedAt: series.id.value, in: "tv", of: home.id))
        #expect(resumed == walk, "its stops, states, ticks and placements, as they were")
        #expect(resumed.order.map(resumed.state) == walk.order.map(walk.state))
        func said(_ plan: ReviewWalk.Plan) -> [String] {
            plan.steps.map { step in if case .edit(let draft) = step.kind { draft.text } else { step.described } }
        }
        #expect(try said(resumed.plan()) == said(walk.plan()), "and stores the same")
        #expect(ReviewWalkStore(file: file).walk(rootedAt: season, in: "tv", of: home.id) == nil, "kept by its root")

        var again = ReviewWalk(
            library: "tv",
            root: ReviewWalk.Stop(id: series.id.value, title: "Doctor Who", type: "series")
        )
        again.edited = walk.edited.addingTimeInterval(1)
        try ReviewWalkStore(file: file).save(again, for: home.id)
        #expect(ReviewWalkStore(file: file).walks(of: home.id).map(\.id) == [again.id], "one walk for each root")
    }

    /// A discarded walk is gone from this Mac, and opening its root's differences starts a new walk.
    @Test func aDiscardedWalkIsGone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "walks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "tmdb-walks.json")
        let walk = ReviewWalk(
            library: "tv",
            root: ReviewWalk.Stop(id: "00000000000001a0", title: "Doctor Who", type: "series")
        )
        let store = ReviewWalkStore(file: file)
        try store.save(walk, for: "home")
        #expect(ReviewWalkStore(file: file).walks(of: "home").map(\.id) == [walk.id])
        try store.remove(walk.id, of: "home")
        #expect(store.walk(rootedAt: walk.root, in: "tv", of: "home") == nil)
        #expect(ReviewWalkStore(file: file).walks(of: "home").isEmpty, "and off this Mac")
        try store.save(walk, for: "home")
        try store.removeAll(of: "home")
        #expect(ReviewWalkStore(file: file).walks(of: "home").isEmpty, "a forgotten silo's walks go with it")
    }

    /// A stop's sidecar changed in the library after the stop was read: its edit is refused as a stale
    /// edit is, the store stops there and says so, and the stop is pending again, to be read and confirmed
    /// again; stored again, the change behind the walk is kept.
    @Test func aStopWhoseSidecarChangedIsReadAgain() async throws {
        let (database, folder) = Self.clone()
        defer { try? FileManager.default.removeItem(at: folder) }
        var (series, seasons, serials, fakes) = Self.walkedSeries()
        fakes.tmdb.series[121]?.overview = "A time traveller."
        fakes.tmdb.seasons["121/1"]?.overview = "The first."
        fakes.tmdb.seasons["121/2"]?.overview = "The second."
        let held = HeldLibrary([series] + seasons + serials)
        let (console, home) = try await Self.smddbConsole(held)
        let walking = Walking(console: console, home: home, database: database, fakes)
        let (one, two) = (seasons[0].id.value, seasons[1].id.value)

        var walk = try await walking.walk(series.id.value, choosing: ["outline"])
        try await walking.confirm(one, choosing: ["outline"], in: &walk)
        try await walking.confirm(two, choosing: ["outline"], in: &walk)
        var behind = seasons[0]
        behind.year = 1963
        held.sidecars.withLock { $0[one] = try! SidecarFile.data(for: Sidecar(container: behind)) }

        let stored = try await console.store(walk, of: home, tmdb: fakes.tmdb)
        #expect(stored.stored.isEmpty, "refused before any of it is made")
        #expect(held.container(series.id)?.outline == nil)
        #expect(stored.refusal == "Season 1 changed in the library after the walk read it, so it is read again")
        #expect(
            stored.stale == one && stored.rest.map(\.id) == ["edit:\(series.id)", "edit:\(one)", "edit:\(two)"]
        )
        walk = stored.walk
        #expect(walk.stops[one]?.comparison == nil && walk.state(of: one) == .pending)
        #expect(walk.stops[one]?.chosen == ["outline"], "its ticks kept for when it is confirmed again")
        #expect(
            try walk.plan().steps.map(\.id) == ["edit:\(series.id)", "edit:\(two)"],
            "nothing of it stored until then"
        )

        try await walking.confirm(one, choosing: ["outline"], in: &walk)
        #expect(try await console.store(walk, of: home, tmdb: fakes.tmdb).refusal == nil)
        let made = try #require(held.container(seasons[0].id))
        #expect(made.outline == "The first." && made.year == 1963, "the change behind the walk kept")
        #expect(held.container(seasons[1].id)?.outline == "The second.")
    }
}
