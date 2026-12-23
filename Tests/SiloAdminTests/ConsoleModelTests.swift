// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import Foundation
@testable import SiloAdminKit
import SiloDiscovery
import SmdKit
import SmdSidecar
import Synchronization
import Testing
@testable import SiloAdmin

/// The window's model against a silo-shaped stub. The kit's suite pins the flows; this one
/// pins the hand-offs between the sheets and the model — the order SwiftUI actually runs them
/// in, which the engine never sees. Serial because the handler is one static seam.
@MainActor
@Suite(.serialized)
struct ConsoleModelTests {
    private final class Stub: URLProtocol, @unchecked Sendable {
        static let handler = Mutex<@Sendable (URLRequest) -> (Int, Data)?>({ _ in nil })

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let (status, data) = Self.handler.withLock({ $0(request) }),
                let url = request.url,
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: status,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private nonisolated static func serverInfo(bootstrap: Bool) -> Data {
        Data(#"{"id":"s1","name":"Fresh Silo","bootstrap":\#(bootstrap)}"#.utf8)
    }

    /// The setup sheet's confirm dismisses before it hands over — and dismissing a sheet bound
    /// by item clears `prepared` on the spot. The confirm has to play the pair anyway: when the
    /// model read the setup back from `prepared`, it found nothing, sent nothing and said
    /// nothing, and the next Set Up minted a different passkey over an unstaged silo.
    @Test func confirmingAfterTheSheetDismissesStillSetsUp() async throws {
        let store = InMemoryPasskeyStore()
        let wire = Mutex<[String]>([])
        Stub.handler.withLock {
            $0 = { request in
                switch request.url?.path {
                case "/v1/server":
                    return (200, Self.serverInfo(bootstrap: true))
                case "/v1/setup":
                    wire.withLock { $0.append("stage") }
                    return (202, Data(#"{"id":"s1","name":"Fresh Silo","confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
                case "/v1/setup/confirm":
                    wire.withLock { $0.append("confirm") }
                    return (201, Self.serverInfo(bootstrap: false))
                default:
                    return nil
                }
            }
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        let model = ConsoleModel(
            console: AdminConsole(
                registry: SiloRegistry(),
                passkeys: store,
                session: URLSession(configuration: configuration),
                browse: { [DiscoveredSilo(name: "Fresh Silo", host: "fresh.local", port: 8080)] }
            )
        )

        await model.refresh()
        let silo = try #require(model.silos.first { $0.id == "s1" })
        await model.prepareSetup(for: silo)
        let prepared = try #require(model.prepared, "Set Up opens the sheet")
        guard case .minted(let shown) = prepared.presentation else {
            Issue.record("a fresh attempt mints and shows the passkey")
            return
        }

        // The sheet's confirm, in its order: dismiss, then hand over.
        model.prepared = nil
        await model.runSetup(prepared, name: "")

        #expect(wire.withLock { $0 } == ["stage", "confirm"], "the confirm plays the pair")
        #expect(store.passkey(for: "s1") == shown, "the passkey the sheet showed is the one kept")
        #expect(model.silos.first { $0.id == "s1" }?.classification == .withAccess)
        #expect(model.refusal == nil)
    }

    /// The Rulesets section keeps itself current as the rest of the console does: a version stored
    /// elsewhere arrives at the next refresh, without the operator asking for it.
    @Test func theRulesetsSectionKeepsItselfCurrent() async throws {
        let store = InMemoryPasskeyStore()
        store.store("held", for: "s1")
        let standard = Mutex(3)
        Stub.handler.withLock {
            $0 = { request in
                let head = standard.withLock { $0 }
                let versions = (1...head).map { #"{"version":\#($0),"branch":"standard","presentations":0}"# }.joined(
                    separator: ","
                )
                switch request.url?.path {
                case "/v1/server": return (200, Self.serverInfo(bootstrap: false))
                case "/v1/operator": return (200, Data(#"{"phase":"active"}"#.utf8))
                case "/v1/rulesets":
                    return (
                        200,
                        Data(
                            #"[{"name":"household","version":\#(head),"standard":\#(head),"versions":[\#(versions)]}]"#
                                .utf8
                        )
                    )
                case "/v1/rulesets/household/branches":
                    return (200, Data(#"[{"name":"standard","head":\#(head),"closed":false}]"#.utf8))
                case "/v1/rulesets/household":
                    let version = request.url?.query?.split(separator: "=").last.flatMap { Int($0) } ?? head
                    return (
                        200,
                        Data(
                            #"{"name":"household","version":\#(version),"branch":"standard","document":"<ruleset/>"}"#
                                .utf8
                        )
                    )
                default: return nil
                }
            }
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        let model = ConsoleModel(
            console: AdminConsole(
                registry: SiloRegistry(),
                passkeys: store,
                session: URLSession(configuration: configuration),
                browse: { [DiscoveredSilo(name: "Fresh Silo", host: "fresh.local", port: 8080)] }
            )
        )

        await model.refresh()
        let silo = try #require(model.silos.first { $0.id == "s1" })
        model.selected = [silo.id]
        model.section = .rulesets
        await model.loadRulesets(for: silo)
        await model.open(ruleset: "household", of: silo)
        #expect(model.opened[silo.id]?.document.version == 3, "opened at the standard's head")

        standard.withLock { $0 = 4 }
        await model.refresh()
        #expect(model.rulesets[silo.id]?.first?.standard == 4, "the list takes the version stored elsewhere")
        #expect(
            model.opened[silo.id]?.summary.versions?.map(\.version) == [1, 2, 3, 4],
            "and so do the open ruleset's versions"
        )
        #expect(model.opened[silo.id]?.document.version == 3, "while the version the operator chose stays chosen")
    }

    /// A silo with access whose `household` standard is at `head`, answering checks, impacts, stores,
    /// promotions and library standards as the silo would, and counting the checks it is asked.
    /// The changing silo's state: its standard's head, and how many checks it has been asked.
    private final class SiloState: Sendable {
        let head: Mutex<Int>
        let checks = Mutex(0)
        let roots = Mutex(["/srv/media"])

        init(head: Int) { self.head = Mutex(head) }
    }

    private nonisolated static func body(of request: URLRequest) -> String {
        request.httpBodyStream.map { stream -> String in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else { break }
                data.append(buffer, count: read)
            }
            return String(decoding: data, as: UTF8.self)
        } ?? String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    }

    private nonisolated static func changingSilo(_ state: SiloState) -> @Sendable (URLRequest) -> (Int, Data)? {
        { request in
            let current = state.head.withLock { $0 }
            let body = Self.body(of: request)
            let commentary =
                #"<ruleset format=\"1\" name=\"household\">\n<audio id=\"commentary\"><encode codec=\"aac\" bitrate=\"160k\"/></audio>\n</ruleset>"#
            switch (request.httpMethod ?? "GET", request.url?.path ?? "") {
            case (_, "/v1/server"): return (200, Self.serverInfo(bootstrap: false))
            case (_, "/v1/operator"): return (200, Data(#"{"phase":"active"}"#.utf8))
            case ("POST", "/v1/rulesets/household/check"):
                state.checks.withLock { $0 += 1 }
                if body.contains("subtitle.forcd") {
                    return (400, Data(#"{"detail":"subtitle.forcd is not a fact a rule can test"}"#.utf8))
                }
                return (200, Data(#"{"name":"household","rules":[],"outputs":[{"container":"mkv"}]}"#.utf8))
            case ("POST", "/v1/rulesets/household/impact"):
                let one =
                    #"{"recipe":"r%d","outcome":"outOfDate","madeBy":{"ruleset":{"name":"household","version":3},"layers":[]},"checkedAgainst":{"ruleset":{"name":"household"},"layers":[]},"changes":[{"kind":"audio","index":2,"was":{"encode":{"_0":{"codec":"aac","bitrate":"160k","filters":[],"options":{}}}},"now":{"encode":{"_0":{"codec":"aac","bitrate":"96k","filters":[],"options":{}}}}}],"sources":[]}"#
                return (200, Data(("[" + (1...12).map { String(format: one, $0) }.joined(separator: ",") + "]").utf8))
            case ("PUT", "/v1/rulesets/household"):
                if body.contains(#""basedOn":"#) && !body.contains(#""basedOn":\#(current)"#) {
                    return (409, Data(#"{"detail":"household's standard is at household@\#(current)"}"#.utf8))
                }
                return (
                    201,
                    Data(
                        #"{"name":"household","version":\#(current + 1),"branch":"standard","document":"<stored/>"}"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets"):
                let later = (3...max(3, current)).map { #"{"version":\#($0),"branch":"standard","presentations":0}"# }
                    .joined(separator: ",")
                return (
                    200,
                    Data(
                        #"[{"name":"household","version":\#(current),"standard":\#(current),"versions":[{"version":1,"branch":"standard","presentations":41},{"version":2,"branch":"trial","parent":1,"presentations":0},\#(later)]}]"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets/household/branches"):
                return (
                    200,
                    Data(
                        #"[{"name":"standard","head":\#(current),"closed":false},{"name":"trial","base":1,"head":2,"upToDateWith":1,"closed":false}]"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets/household"):
                let version = request.url?.query?.split(separator: "=").last.flatMap { Int($0) } ?? current
                return (
                    200,
                    Data(
                        #"{"name":"household","version":\#(version),"branch":"\#(version == 2 ? "trial" : "standard")","document":"\#(commentary)"}"#
                            .utf8
                    )
                )
            case (_, "/v1/rulesets/household/branches/trial/impact"): return (200, Data("[]".utf8))
            case ("POST", "/v1/rulesets/household/branches/trial/promote"):
                return (
                    409,
                    Data(
                        #"{"detail":"household's branch trial has not taken in household@\#(current) from the standard"}"#
                            .utf8
                    )
                )
            case ("PUT", "/v1/libraries/films/ruleset"):
                return (
                    200,
                    Data(
                        #"{"id":"films","ruleset":"household","containers":1,"presentations":41,"available":true}"#.utf8
                    )
                )
            case ("GET", "/v1/libraries/films/containers"):
                return (
                    200,
                    Data(
                        #"[{"id":"alien","library":"films","type":"movie","title":"Alien","displayTitle":"Alien (1997)","year":1997,"listed":true}]"#
                            .utf8
                    )
                )
            case ("GET", "/v1/libraries"):
                return (200, Data(#"[{"id":"films","containers":1,"presentations":41,"available":false}]"#.utf8))
            case ("GET", "/v1/libraries/films/scan"):
                return (
                    200,
                    Data(
                        #"{"walkedAt":"2026-10-19T09:30:00Z","available":false,"report":{"read":0,"unchanged":0,"removed":0,"findings":[{"severity":"error","text":"not applied: its folder does not exist"}]}}"#
                            .utf8
                    )
                )
            case (_, "/v1/settings"):
                let roots = state.roots.withLock { $0 }.map { #""\#($0)""# }.joined(separator: ",")
                return (
                    200,
                    Data(
                        #"{"editable":{"name":"Home Silo","embeddedNode":false,"advertise":true,"libraries":[{"id":"films","path":"/srv/media/films"}]},"readOnly":{"serverID":"s1","host":"0.0.0.0","port":8742,"libraryRoots":[\#(roots)],"stateDirectory":"/var/lib/silo"}}"#
                            .utf8
                    )
                )
            case ("POST", "/v1/libraries"):
                return (
                    403,
                    Data(
                        #"{"detail":"this silo's silo.json names no library roots, so nothing can be added over the network"}"#
                            .utf8
                    )
                )
            default: return nil
            }
        }
    }

    private func changingModel(
        _ state: SiloState,
        drafts: DraftStore = DraftStore()
    ) async throws -> (ConsoleModel, AdminConsole.Silo) {
        let store = InMemoryPasskeyStore()
        store.store("held", for: "s1")
        Stub.handler.withLock { $0 = Self.changingSilo(state) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        let model = ConsoleModel(
            console: AdminConsole(
                registry: SiloRegistry(),
                drafts: drafts,
                passkeys: store,
                session: URLSession(configuration: configuration),
                browse: { [DiscoveredSilo(name: "Fresh Silo", host: "fresh.local", port: 8080)] }
            ),
            checkDelay: .milliseconds(50)
        )
        await model.refresh()
        let silo = try #require(model.silos.first { $0.id == "s1" })
        model.selected = [silo.id]
        model.section = .rulesets
        await model.loadRulesets(for: silo)
        await model.open(ruleset: "household", of: silo)
        return (model, silo)
    }

    @Test func aDraftIsCheckedAsItIsTypedAndOutlivesItsSection() async throws {
        let state = SiloState(head: 3)
        let (model, silo) = try await changingModel(state)
        let opened = try #require(model.opened[silo.id])
        model.startDraft(.change(opened.document), for: silo)
        await model.settleCheck(for: silo)
        guard case .reading? = model.draftCheck(of: silo) else {
            Issue.record("a fresh draft is read")
            return
        }

        let base = try #require(model.draft(of: silo)).text
        model.editDraft(base + "<subtitle><when fact=\"subtitle.forc", for: silo)
        model.editDraft(base + #"<subtitle><when fact="subtitle.forcd" is="true"/><copy/></subtitle>"#, for: silo)
        await model.settleCheck(for: silo)
        #expect(
            model.draftCheck(of: silo) == .refused("subtitle.forcd is not a fact a rule can test"),
            "the reading gives way to the silo's refusal"
        )
        #expect(state.checks.withLock { $0 } == 2, "the first draft, then only the text the typing stopped on")

        model.section = .pending
        model.section = .rulesets
        await model.refresh()
        #expect(
            model.draft(of: silo)?.text.contains("subtitle.forcd") == true,
            "the draft outlives its section closing and refreshing"
        )
    }

    @Test func aDraftIsKeptOnThisMacListedUnderItsBranchAndMarkedBehind() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let state = SiloState(head: 3)
        let (model, silo) = try await changingModel(state, drafts: DraftStore(file: file))
        model.startDraft(.change(try #require(model.opened[silo.id]).document), for: silo)
        let base = try #require(model.draft(of: silo)).text
        model.editDraft(base + "<!-- left overnight -->", for: silo)
        await model.settleCheck(for: silo)
        model.closeDraft(for: silo)
        #expect(model.draft(of: silo) == nil && model.drafts[silo.id]?.count == 1, "closed, and still listed")

        // The app quits; another starts over the same file.
        let (again, sameSilo) = try await changingModel(state, drafts: DraftStore(file: file))
        let kept = try #require(again.drafts[sameSilo.id]?.first)
        #expect(
            kept.text.hasSuffix("<!-- left overnight -->") && kept.base == 3 && kept.branch == "standard",
            "with the edit, under the standard"
        )
        #expect(!kept.isBehind(in: again.rulesets[sameSilo.id] ?? []))

        state.head.withLock { $0 = 4 }
        await again.loadRulesets(for: sameSilo)
        #expect(
            kept.isBehind(in: again.rulesets[sameSilo.id] ?? []),
            "version 4 stored from another Mac: the draft is behind"
        )
        again.openDraft(kept.id, for: sameSilo)
        await again.rebaseOnHead(for: sameSilo)
        #expect(
            again.draft(of: sameSilo)?.base == 4 && again.draft(of: sameSilo)?.text == kept.text,
            "re-based on the head, its text as it was"
        )
        #expect(again.drafts[sameSilo.id]?.count == 1, "the same draft, not a second")
    }

    @Test func aReviewShowsTheChangeAndImpactAndALandedVersionKeepsTheDraft() async throws {
        let state = SiloState(head: 3)
        let (model, silo) = try await changingModel(state)
        var draft = Draft.change(try #require(model.opened[silo.id]).document)
        draft.text = draft.text.replacingOccurrences(of: #"bitrate="160k""#, with: #"bitrate="96k""#)
        model.startDraft(draft, for: silo)
        await model.settleCheck(for: silo)

        await model.beginReview(for: silo)
        let review = try #require(model.review)
        #expect(
            review.draft.difference.filter { $0.kind != .same }.map(\.kind) == [.removed, .added],
            "the one line that changed"
        )
        #expect(review.impact.count == 12, "the twelve with a commentary, each with its encode before and after")
        #expect(review.impact.allSatisfy { $0.changes.first?.was != $0.changes.first?.now })

        state.head.withLock { $0 = 4 }
        await model.store(to: .baseBranch)
        #expect(model.review?.landed?.version == 4, "version 4 is shown")
        #expect(model.draft(of: silo)?.base == 3, "and the draft is kept")

        model.rebase(on: try #require(model.review?.landed), for: silo)
        #expect(model.draft(of: silo)?.base == 4 && model.review == nil, "re-based on 4")
        await model.beginReview(for: silo)
        await model.store(to: .baseBranch)
        #expect(model.draft(of: silo) == nil && model.drafts[silo.id]?.isEmpty == true, "stored, the draft ends")
        #expect(model.opened[silo.id]?.document.version == 5, "and the new version is shown")
    }

    @Test func aRefusedPromotionLeadsToADraftTakingTheStandardIn() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 9))
        await model.beginPromotion(of: "trial", of: "household", on: silo)
        await model.promote()
        let refused = try #require(model.promotion?.refused)
        #expect(refused.notTakenIn.last?.version == 9, "the refusal names version 9")
        #expect(refused.base?.version == 1)

        await model.takeIn(9, on: try #require(model.promotion))
        let draft = try #require(model.draft(of: silo))
        #expect(
            draft.base == 2 && draft.baseBranch == "trial" && draft.upToDateWith == 9,
            "on the branch, from its head, taking 9 in"
        )
    }

    @Test func anUnavailableLibraryIsShownWithItsLastWalk() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 3))
        await model.loadLibraries(for: silo)
        #expect(model.libraries[silo.id]?.first?.available == false)
        #expect(
            model.lastWalks[silo.id]?["films"]?.walkedAt == ISO8601DateFormatter().date(from: "2026-10-19T09:30:00Z"),
            "with when it was last walked"
        )
    }

    /// The Libraries section, like the Rulesets one, is read again at each refresh while it is open:
    /// the walks move on by themselves, and nobody asks for one. Each library's containers are read
    /// with it, since the section shows each library with its tree beneath it.
    @Test func theLibrariesSectionKeepsItselfCurrent() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 3))
        #expect(model.lastWalks[silo.id] == nil, "nothing read while the section is closed")
        model.section = .libraries
        await model.refresh()
        #expect(model.libraries[silo.id]?.first?.available == false)
        #expect(model.lastWalks[silo.id]?["films"] != nil, "the walks are read at the refresh")
        #expect(model.libraryRoots(of: silo) == ["/srv/media"], "and so are the settings the libraries are drawn from")
        #expect(
            model.containerRoots[silo.id]?["films"]?.map(\.displayTitle) == ["Alien (1997)"],
            "and the containers at the top of each library"
        )
    }

    /// A Pending Actions section the operator opens stays open: for the next model, as for the next
    /// launch, and for that library and section alone.
    @Test func aPendingSectionLeftOpenIsOpenAtTheNextLaunch() async throws {
        let key = ConsoleModel.openPendingSectionsKey
        let kept = UserDefaults.standard.stringArray(forKey: key)
        defer { UserDefaults.standard.set(kept, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)

        let (model, silo) = try await changingModel(SiloState(head: 3))
        #expect(!model.isPendingSectionOpen("Disk", of: "films", on: silo.id), "closed until it is opened")
        model.setPendingSection("Disk", of: "films", on: silo.id, open: true)
        model.setPendingSection("Rules", of: "films", on: silo.id, open: true)
        model.setPendingSection("Rules", of: "films", on: silo.id, open: false)

        let (again, same) = try await changingModel(SiloState(head: 3))
        #expect(again.isPendingSectionOpen("Disk", of: "films", on: same.id))
        #expect(!again.isPendingSectionOpen("Rules", of: "films", on: same.id), "closed again, it is kept closed")
        #expect(!again.isPendingSectionOpen("Disk", of: "tv", on: same.id), "another library's is its own")
    }

    /// A missing container as a library's attention lists it, in the group of `group`.
    private nonisolated static func missingEntry(_ id: String, _ reason: String, in group: String) -> String {
        #"{"kind":"missing","group":"\#(group)","container":"\#(id)","path":"\#(id)/container.smd","missing":{"reason":"\#(reason)","since":"2026-12-22T10:00:00Z","path":"\#(id)/container.smd"}}"#
    }

    /// Pending Actions is read when its section opens: each library counted, its attention read on a
    /// page at a time; a season missing with its episodes is one entry, forgotten whole once the
    /// operator confirms forgetting all four, and the library read again after.
    @Test func pendingActionsAreCountedPagedAndAMissingGroupForgottenWhole() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 3))
        let season = "00000000000000a1"
        let episodes = ["00000000000000a2", "00000000000000a3", "00000000000000a4"]
        let forgotten = Mutex<[String]>([])
        let others = Self.changingSilo(SiloState(head: 3))
        Stub.handler.withLock {
            $0 = { request in
                let url = request.url
                let query = url?.query ?? ""
                switch (request.httpMethod ?? "GET", url?.path ?? "") {
                case ("GET", "/v1/libraries/films/out-of-date"):
                    return (200, Data(#"{"presentations":[],"pending":12,"placedWithoutJob":0}"#.utf8))
                case ("GET", "/v1/libraries/films/attention"):
                    guard forgotten.withLock({ $0.isEmpty }) else {
                        return (
                            200,
                            Data(
                                #"{"available":true,"counts":{"missing":{"gone":0,"unreached":0},"findings":[],"outOfDate":0,"pending":12},"entries":[]}"#
                                    .utf8
                            )
                        )
                    }
                    let counts = #"{"missing":{"gone":1,"unreached":3},"findings":[],"outOfDate":0,"pending":12}"#
                    let page =
                        query.contains("next=")
                        ? episodes[1...].map { Self.missingEntry($0, "unreached", in: season) }
                        : [
                            Self.missingEntry(season, "gone", in: season),
                            Self.missingEntry(episodes[0], "unreached", in: season),
                        ]
                    let next = query.contains("next=") ? "" : #","next":"more""#
                    return (
                        200,
                        Data(
                            #"{"available":true,"counts":\#(counts),"entries":[\#(page.joined(separator: ","))]\#(next)}"#
                                .utf8
                        )
                    )
                case ("GET", "/v1/libraries/films/digests"):
                    let titled =
                        [(season, "Season 1", nil)] + episodes.enumerated().map { ($1, "Part \($0 + 1)", season) }
                    let containers = titled.map { id, title, parent in
                        let parent = parent.map { #","parent":"\#($0)""# } ?? ""
                        return #"{"id":"\#(id)","displayTitle":"\#(title)"\#(parent),"digest":"d","omitted":[]}"#
                    }
                    return (200, Data(#"{"containers":[\#(containers.joined(separator: ","))]}"#.utf8))
                case ("DELETE", let path) where path.hasPrefix("/v1/libraries/films/missing/"):
                    forgotten.withLock { $0.append(String(path.split(separator: "/").last ?? "")) }
                    return (204, Data())
                default: return others(request)
                }
            }
        }

        #expect(model.pendingActions[silo.id] == nil, "nothing read while the section is closed")
        model.section = .pending
        await model.refresh()
        let films = try #require(model.pendingActions[silo.id]?.first)
        #expect(films.library == "films")
        #expect(films.pending.outOfDate.pending == 12, "twelve still to be checked")
        #expect(films.disk == 4 && films.count == 4, "counted beside the library before its entries are read")
        #expect(films.entries.count == 2 && films.next == "more")

        await model.loadMoreAttention(of: "films", on: silo)
        let read = try #require(model.pendingActions[silo.id]?.first)
        #expect(read.entries.count == 4 && read.next == nil, "the next page, as the operator scrolls")
        await model.refresh()
        #expect(
            model.pendingActions[silo.id]?.first?.entries.count == 4,
            "read again at the refresh, unchanged, it keeps the pages scrolled through"
        )
        let groups = AdminConsole.diskGroups(of: read.entries)
        #expect(groups.count == 1, "the season and its episodes, one entry")
        let names = groups[0].items.compactMap(\.container).map { read.pending.titles[$0] ?? $0 }
        #expect(names == ["Season 1", "Part 1", "Part 2", "Part 3"])
        #expect(
            ContainerDetail.forgetMessage(names).contains("the 3 missing beneath it: Part 1, Part 2, Part 3"),
            "the confirmation names all four"
        )

        await model.forgetMissingGroup(season, in: "films", on: silo)
        #expect(forgotten.withLock { $0 } == [season], "the season alone is asked, and those beneath it go with it")
        #expect(model.pendingActions[silo.id]?.first?.disk == 0, "and the library is read again")
    }

    /// smddb's record is taken for a library's containers one after another: one the silo refuses, and one
    /// with a draft kept on this Mac, stay the library's and those after them are still taken; stopped, it
    /// finishes the one under way and takes no other.
    @Test func smddbsRecordsAreTakenOneAfterAnotherPastARefusalAndAKeptDraft() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "smddb-clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ids = ["00000000000000b1", "00000000000000b2", "00000000000000b3", "00000000000000b4"]
        let held = try ids.map { Container(id: try #require(ContainerID($0)), type: .movie, title: Title("Film")!) }
        for var record in held {
            record.year = 1979
            try await LocalRepository(root: folder).save(record)
        }
        let sidecars = Dictionary(
            uniqueKeysWithValues: try held.map { ($0.id.value, try SidecarFile.data(for: Sidecar(container: $0))) }
        )
        let (model, silo) = try await changingModel(SiloState(head: 3))
        let keptClone = UserDefaults.standard.object(forKey: ConsoleModel.smddbFolderKey)
        defer { UserDefaults.standard.set(keptClone, forKey: ConsoleModel.smddbFolderKey) }

        let put = Mutex<[String]>([])
        let others = Self.changingSilo(SiloState(head: 3))
        let base = "/v1/libraries/films/containers/"
        Stub.handler.withLock {
            $0 = { request in
                guard let path = request.url?.path, path.hasPrefix(base) else { return others(request) }
                let rest = path.dropFirst(base.count).split(separator: "/").map(String.init)
                guard let id = rest.first, let sidecar = sidecars[id] else { return (404, Data()) }
                if rest.count == 2 { return (200, sidecar) }
                guard request.httpMethod == "PUT" else { return (200, Self.reading(id, "Film")) }
                put.withLock { $0.append(id) }
                let refused = id == ids[0]
                let findings = refused ? #"{"severity":"error","text":"item part1 has presentations"}"# : ""
                return (
                    refused ? 422 : 200,
                    Data(#"{"applied":\#(!refused),"sidecar":"","digest":"","findings":[\#(findings)]}"#.utf8)
                )
            }
        }
        await model.chooseClone(folder)
        #expect(model.smddbProblem == nil)
        let drafted = ConsoleModel.ContainerKey(silo: silo.id, library: "films", container: ids[1])
        await model.open(drafted)
        model.editContainer(drafted)
        await model.settleContainerCheck(for: silo)
        put.withLock { $0 = [] }

        var last = TakingAll()
        await model.takeAllSmddbRecords(ids, in: "films", on: silo) { last = $0 }
        #expect(last.failure == nil)
        #expect(last.outcomes[ids[0]] == .kept("item part1 has presentations"))
        guard case .kept(let reason)? = last.outcomes[ids[1]] else {
            Issue.record("a container with a draft is not taken")
            return
        }
        #expect(reason.contains("draft"))
        #expect(last.outcomes[ids[2]] == .taken && last.outcomes[ids[3]] == .taken, "the rest go on")
        #expect(last.taken == 2)
        #expect(put.withLock { $0 } == [ids[0], ids[2], ids[3]], "in order, the drafted one never sent")

        put.withLock { $0 = [] }
        var stopped = TakingAll()
        await Task {
            await model.takeAllSmddbRecords([ids[2], ids[3]], in: "films", on: silo) {
                stopped = $0
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.value
        #expect(stopped.outcomes == [ids[2]: .taken], "stopped, it takes no other")
        #expect(put.withLock { $0 } == [ids[2]])
    }

    /// A container's summary as a list gives it, and its own reading, for `renamingSilo`.
    private nonisolated static func summary(_ id: String, _ title: String, parent: String? = nil) -> String {
        let parent = parent.map { #","parent":"\#($0)""# } ?? ""
        return
            #"{"id":"\#(id)","library":"films","type":"series","title":"\#(title)","displayTitle":"\#(title)","listed":true\#(parent)}"#
    }

    private nonisolated static func reading(
        _ id: String,
        _ title: String,
        parent: String? = nil,
        children: [String] = []
    ) -> Data {
        let fields =
            #""alternatives":[],"features":[],"sequences":[],"extras":[],"externalRefs":[],"children":[\#(children.joined(separator: ","))]"#
        let container = summary(id, title, parent: parent).dropLast() + "," + fields + "}"
        return Data(
            #"{"library":"films","path":"\#(id)","digest":"\#(title)","artwork":[],"container":\#(container)}"#.utf8
        )
    }

    /// An episode renamed in the editor is shown by its new name beneath its season as soon as it is stored,
    /// and a container at the library's top in the library, with neither list read again.
    @Test func aStoredNameIsShownInTheTreeAtOnce() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 3))
        let (season, episode) = ("00000000000000a1", "00000000000000a2")
        let held = Mutex([season: "Season 1", episode: "Part 1"])
        let lists = Mutex(0)
        let landed = Mutex(false)
        let stores = Mutex(0)
        let others = Self.changingSilo(SiloState(head: 3))
        Stub.handler.withLock {
            $0 = { request in
                let names = held.withLock { $0 }
                let (path, base) = (request.url?.path ?? "", "/v1/libraries/films/containers")
                switch (request.httpMethod ?? "GET", path) {
                case ("GET", base):
                    lists.withLock { $0 += 1 }
                    return (200, Data("[\(Self.summary(season, names[season]!))]".utf8))
                case ("GET", "\(base)/\(season)"):
                    lists.withLock { $0 += 1 }
                    let child = Self.summary(episode, names[episode]!, parent: season)
                    return (200, Self.reading(season, names[season]!, children: [child]))
                case ("GET", "\(base)/\(episode)"):
                    return (200, Self.reading(episode, names[episode]!, parent: season))
                case ("GET", _) where path.hasSuffix("/smd"):
                    let id = path.contains(season) ? season : episode
                    return (
                        200,
                        Data(
                            #"<container format="1" id="\#(id)" type="series"><title>\#(names[id]!)</title></container>"#
                                .utf8
                        )
                    )
                case ("PUT", "\(base)/\(episode)"):
                    let stored = !Self.body(of: request).contains("dryRun")
                    if stored { stores.withLock { $0 += 1 } }
                    if stored, landed.withLock({ $0 }) { return (409, Data(#"{"detail":"it has moved on"}"#.utf8)) }
                    if stored { held.withLock { $0[episode] = "The Pilot" } }
                    return (200, Data(#"{"applied":\#(stored),"sidecar":"","digest":"","findings":[]}"#.utf8))
                default: return others(request)
                }
            }
        }
        await model.loadLibraries(for: silo)
        await model.loadContainers(for: silo)
        func key(_ id: String) -> ConsoleModel.ContainerKey { .init(silo: silo.id, library: "films", container: id) }
        await model.open(key(season))
        await model.open(key(episode))
        let shown = { model.containers[key(season)]?.container.container.children.map(\.displayTitle) }
        #expect(shown() == ["Part 1"])
        let read = lists.withLock { $0 }

        model.editContainer(key(episode))
        let text = try #require(model.containerDraft(of: silo)).text
        model.editContainerDraft(text.replacingOccurrences(of: "Part 1", with: "The Pilot"), for: silo)
        await model.beginContainerReview(for: silo)
        #expect(model.containerReview?.isStoring == false)
        async let first: Void = model.storeContainer()
        async let second: Void = model.storeContainer()
        _ = await (first, second)
        #expect(stores.withLock { $0 } == 1, "Store pressed again while it is storing stores once")
        #expect(model.containerReview == nil && model.containerDraft(of: silo) == nil, "stored, the draft ends")
        #expect(shown() == ["The Pilot"])
        #expect(model.containers[key(season)]?.container.container.children.first?.hasChildren == false)
        #expect(lists.withLock { $0 } == read, "with neither list read again")

        held.withLock { $0[season] = "Series One" }
        await model.open(key(season))
        #expect(model.containerRoots[silo.id]?["films"]?.map(\.displayTitle) == ["Series One"])

        // Changed elsewhere, each is shown as it is found.
        held.withLock { $0[episode] = "Pilot" }
        await model.openAgain(in: "films", of: silo)
        #expect(shown() == ["Pilot"])
        model.editContainer(key(episode))
        held.withLock { $0[episode] = "Landed" }
        landed.withLock { $0 = true }
        await model.beginContainerReview(for: silo)
        await model.storeContainer()
        #expect(model.containerReview?.isStoring == false, "refused, it can be stored again")
        #expect(model.containerReview?.landed != nil && shown() == ["Landed"], "an edit that landed first")
        held.withLock { $0[episode] = "Latest" }
        await model.rebaseContainerDraftOnLatest(for: silo)
        #expect(shown() == ["Latest"])
    }

    /// A stored walk is done with: looking at it keeps it no more, and Done closes it and leaves no copy
    /// on this Mac. Kept for its pending stops, it is there to be resumed.
    @Test func aStoredWalkIsClosedAndNotKept() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 1))
        let walk = ReviewWalk(library: "films", root: ReviewWalk.Stop(id: "01", title: "Andor", type: "series"))
        let kept: () -> [UUID] = { model.console.reviewWalks.walks(of: silo.id).map(\.id) }

        model.walking = ConsoleModel.Walking(silo: silo, walk: walk, open: walk.root)
        model.keepWalk()
        #expect(kept() == [walk.id])
        model.finishWalk()
        #expect(model.walking != nil && kept() == [walk.id], "nothing is stored yet, so there is nothing to finish")

        try model.console.reviewWalks.remove(walk.id, of: silo.id)
        model.walking?.stored = AdminConsole.ReviewWalkStored(walk: walk, stored: [], refusal: nil, rest: [])
        model.walking?.plan = ReviewWalk.Plan(steps: [])
        model.keepWalk()
        #expect(kept().isEmpty, "stored, it is not kept again")
        let stored = model.walking
        model.finishWalk()
        #expect(model.walking == nil && kept().isEmpty)

        model.walking = stored
        model.keepPending()
        #expect(model.walking == nil && kept() == [walk.id])
    }

    @Test func withTheRootsEmptiedTheConsoleSaysSoAndShowsTheRefusal() async throws {
        let state = SiloState(head: 3)
        let (model, silo) = try await changingModel(state)
        await model.loadSettings(for: silo)
        #expect(model.libraryRoots(of: silo) == ["/srv/media"])
        state.roots.withLock { $0 = [] }
        await model.loadSettings(for: silo)
        #expect(model.libraryRoots(of: silo) == [], "no roots, so nothing to offer")
        let refused = await model.addLibrary(id: "shows", folder: "Shows", within: "/srv/media", on: silo)
        #expect(refused == "this silo's silo.json names no library roots, so nothing can be added over the network")
    }

    @Test func aLibrarysStandardShowsWhatTheSiloAnswered() async throws {
        let (model, silo) = try await changingModel(SiloState(head: 3))
        await model.loadLibraries(for: silo)
        #expect(model.libraries[silo.id]?.first?.ruleset == nil)
        await model.setStandard("household", of: "films", on: silo)
        #expect(model.libraries[silo.id]?.first?.ruleset == "household")
    }
}
#endif
