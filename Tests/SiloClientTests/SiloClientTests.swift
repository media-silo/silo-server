// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloClient
import SiloKit
import Synchronization
import Testing

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The onboarding calls over a stubbed wire: each test hands the protocol a handler and pins what
/// the client sent — method, path, bearer — against what it decoded. Serial because the handler is
/// one static seam.
@Suite(.serialized)
struct SiloClientTests {
    /// The one URLProtocol the suite routes through; `handler` is the current test's answer.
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

    private static func client(
        token: String? = nil,
        answering handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)?
    ) -> SiloClient {
        Stub.handler.withLock { $0 = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return SiloClient(
            baseURL: URL(string: "http://silo.local:8080")!,
            token: token,
            session: URLSession(configuration: configuration)
        )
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

    @Test func theServerRouteAnswersOpenly() async throws {
        let seen = Mutex<(String, String, String?)?>(nil)
        let client = Self.client { request in
            seen.withLock {
                $0 = (
                    request.httpMethod ?? "", request.url?.path ?? "",
                    request.value(forHTTPHeaderField: "Authorization")
                )
            }
            return (200, Data(#"{"id":"s1","name":"Silo on attic","bootstrap":true}"#.utf8))
        }

        let server = try await client.server()

        #expect(server == SiloClient.ServerInfo(id: "s1", name: "Silo on attic", bootstrap: true))
        let (method, path, authorization) = try #require(seen.withLock { $0 })
        #expect(method == "GET")
        #expect(path == "/v1/server")
        #expect(authorization == nil, "the route is open: no bearer, even unconfigured")
    }

    /// A summary takes what a later reading of its container says, and is otherwise the container it was.
    @Test func aSummaryTakesALaterReading() throws {
        let pilot =
            #"{"id":"e1","library":"tv","type":"episode","title":"Part 1","displayTitle":"Part 1","outline":"Old.","listed":true,"parent":"s1"}"#
        var summary = try SiloClient.decoder.decode(SiloClient.ContainerSummary.self, from: Data(pilot.utf8))
        let reading =
            #"{"id":"e1","library":"tv","type":"serial","title":"The Pilot","displayTitle":"The Pilot (2022)","year":2022,"typeLabel":"Story","listed":false,"parent":"s1","alternatives":[],"features":[],"sequences":[],"extras":[],"externalRefs":[],"children":[\#(pilot)]}"#
        summary.take(try SiloClient.decoder.decode(SiloClient.Container.self, from: Data(reading.utf8)))
        #expect(summary.id == "e1" && summary.library == "tv" && summary.parent == "s1")
        #expect(summary.title == "The Pilot" && summary.displayTitle == "The Pilot (2022)" && summary.year == 2022)
        #expect(summary.type == "serial" && summary.typeLabel == "Story" && summary.outline == nil)
        #expect(!summary.listed && summary.hasChildren == true)
    }

    @Test func theVerifyProbeSendsTheToken() async throws {
        let seen = Mutex<(String, String, String?)?>(nil)
        let client = Self.client(token: "horse-battery") { request in
            seen.withLock {
                $0 = (
                    request.httpMethod ?? "", request.url?.path ?? "",
                    request.value(forHTTPHeaderField: "Authorization")
                )
            }
            return (200, Data(#"{"phase":"active"}"#.utf8))
        }

        let status = try await client.verifyAccess()

        #expect(status == .active)
        let (method, path, authorization) = try #require(seen.withLock { $0 })
        #expect(method == "GET")
        #expect(path == "/v1/operator")
        #expect(authorization == "Bearer horse-battery")
    }

    @Test func aPendingVerifyCarriesTheStagesWindow() async throws {
        let client = Self.client(token: "horse-battery") { _ in
            (200, Data(#"{"phase":"pending","confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
        }

        let status = try await client.verifyAccess()

        guard case .pending(let confirmBy) = status else {
            Issue.record("a staged passkey's probe answered \(status)")
            return
        }
        #expect(confirmBy.timeIntervalSince1970 == 1_790_244_600, "the stage's deadline, decoded")
    }

    @Test func aRefusedVerifyArrivesAsAStatus() async throws {
        let client = Self.client(token: "stale") { _ in (401, Data()) }

        do {
            _ = try await client.verifyAccess()
            Issue.record("verifying with a refused token")
        } catch SiloClientError.status(401, _) {}
    }

    @Test func stagingReadsItsDeadlineOffTheWire() async throws {
        let sent = Mutex<Data?>(nil)
        let client = Self.client { request in
            sent.withLock { $0 = Self.body(of: request) }
            return (202, Data(#"{"id":"s1","name":"Living Room Silo","confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
        }

        let stage = try await client.setup(name: "Living Room Silo", passkey: "horse-battery")

        #expect(stage.id == "s1")
        #expect(stage.name == "Living Room Silo")
        #expect(stage.confirmBy.timeIntervalSince1970 == 1_790_244_600, "the iso8601 deadline, decoded")
        let staged = try #require(sent.withLock { $0 })
        let body = try JSONSerialization.jsonObject(with: staged) as? [String: String]
        #expect(body?["passkey"] == "horse-battery")
        #expect(body?["name"] == "Living Room Silo")
    }

    @Test func aFeatureIsDeclaredOnItsContainer() async throws {
        let seen = Mutex<(request: URLRequest, body: Data?)?>(nil)
        let client = Self.client(token: "producer") { request in
            seen.withLock { $0 = (request, Self.body(of: request)) }
            return (201, Data(#"{"id":"commentary1","type":"commentary","title":"Cast & Crew"}"#.utf8))
        }

        let feature = try await client.declareFeature("commentary", title: "Cast & Crew", on: "e1", in: "tv")

        #expect(feature.id == "commentary1" && feature.type == "commentary" && feature.title == "Cast & Crew")
        let sent = try #require(seen.withLock { $0 })
        #expect(sent.request.httpMethod == "POST")
        #expect(sent.request.url?.path == "/v1/libraries/tv/containers/e1/features")
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer producer")
        let body = try JSONSerialization.jsonObject(with: try #require(sent.body)) as? [String: String]
        #expect(body == ["type": "commentary", "title": "Cast & Crew"])
    }

    @Test func aStagedSetupRefusesWithTheStandingStagesWindow() async throws {
        let client = Self.client { _ in
            (409, Data(#"{"confirmBy":"2026-09-24T10:10:00Z"}"#.utf8))
        }

        do {
            _ = try await client.setup(passkey: "interloper")
            Issue.record("a second stage inside the window")
        } catch SiloClientError.conflict(let confirmBy) {
            #expect(confirmBy.timeIntervalSince1970 == 1_790_244_600, "the refusal carries the standing stage's window")
        }
    }

    @Test func aConfiguredServerAnswersGone() async throws {
        let client = Self.client { _ in (410, Data()) }

        do {
            _ = try await client.setup(passkey: "too-late")
            Issue.record("staging on a configured server")
        } catch SiloClientError.status(410, _) {}
    }

    @Test func aConfirmSpendsTheStagedPasskeyAsBearer() async throws {
        let seen = Mutex<(String, String, String?)?>(nil)
        let client = Self.client { request in
            seen.withLock {
                $0 = (
                    request.httpMethod ?? "", request.url?.path ?? "",
                    request.value(forHTTPHeaderField: "Authorization")
                )
            }
            return (201, Data(#"{"id":"s1","name":"Living Room Silo","bootstrap":false}"#.utf8))
        }

        let server = try await client.confirmSetup(bearer: "horse-battery")

        #expect(server == SiloClient.ServerInfo(id: "s1", name: "Living Room Silo", bootstrap: false))
        let (method, path, authorization) = try #require(seen.withLock { $0 })
        #expect(method == "POST")
        #expect(path == "/v1/setup/confirm")
        #expect(authorization == "Bearer horse-battery", "the passkey, not the client's token, is the bearer")
    }

    @Test func aConfirmWithNothingStagedIsNotFound() async throws {
        let client = Self.client { _ in (404, Data()) }

        do {
            _ = try await client.confirmSetup(bearer: "horse-battery")
            Issue.record("confirming with nothing staged")
        } catch SiloClientError.status(404, _) {}
    }

    @Test func aJobIsMadeFromARecipeAndAClaimCarriesItsSegments() async throws {
        let seen = Mutex<[(String, String, Data?)]>([])
        let job = Job(id: "j1", createdAt: Date(timeIntervalSince1970: 0), recipe: "r1", requirements: ["flac"])
        let copy = FileRef(
            holder: "ripper",
            url: URL(string: "http://ripper.local:8743/files/t.mkv")!,
            secret: "s3cret"
        )
        let claim = Claim(
            job: job,
            recipe: nil,
            segments: [ClaimedSegment(source: "s1", copy: copy, start: 1497.6, end: 2995.2)],
            chapters: [OutputChapter(start: 0, end: 1497.6, title: "Opening")],
            titles: [TrackTitle(kind: .audio, index: 1), TrackTitle(kind: .audio, index: 2, title: "Commentary")]
        )
        let client = Self.client(token: "secret") { request in
            seen.withLock { $0.append((request.httpMethod ?? "", request.url?.path ?? "", Self.body(of: request))) }
            switch request.url?.path {
            case "/v1/jobs": return (201, try SiloClient.encoder.encode(job))
            case "/v1/jobs/claim" where seen.withLock({ $0.count }) == 2: return (200, Data("{}".utf8))
            default: return (200, try SiloClient.encoder.encode(claim))
            }
        }

        #expect(try await client.createJob(recipe: "r1") == job)
        #expect(try await client.claim(node: "box", capabilities: ["flac"]) == nil, "no job, no claim")
        #expect(try await client.claim(node: "box", capabilities: ["flac"]) == claim)
        let sent = seen.withLock { $0 }
        #expect(sent[0].0 == "POST" && sent[0].1 == "/v1/jobs")
        #expect(sent[0].2.map { String(decoding: $0, as: UTF8.self) } == #"{"recipe":"r1"}"#)
    }
}
