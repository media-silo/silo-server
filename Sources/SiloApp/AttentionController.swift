// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import OpenAPIRuntime  // swiftlint:disable:this unused_import
import SiloAPI
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar
import Wire
import WireMVC
import WireOpenAPI

/// What a library needs, counted and paged. Its findings name paths inside the library, as its last
/// walk's do, so this is the operator's alone. `Attention.md`.
@Singleton
@OpenAPIController(spec: "SiloAPI")
@Middleware(RouteMiddleware.requireOperator)
package struct AttentionController {
    private let libraries: Libraries
    private let index: Index
    private let checks: CheckService

    @Inject
    package init(libraries: Libraries, index: Index, checks: CheckService) {
        self.libraries = libraries
        self.index = index
        self.checks = checks
    }

    @Operation
    @ErrorResponse(NoSuchLibrary.self, .notFound)
    @ErrorResponse(
        BadCursor.self,
        .badRequest,
        { _ in Components.Schemas.Problem(detail: "a cursor this silo did not give") }
    )
    package func libraryAttention(
        @Path library: String,
        @Query kind: Components.Parameters.AttentionKind?,
        @Query limit: Components.Parameters.Limit?,
        @Query next: Components.Parameters.Next?
    ) async throws -> Components.Schemas.Attention {
        guard let config = libraries.library(library) else { throw NoSuchLibrary() }
        let after = try Paging.key(next, as: Attention.Key.self)
        let missing = try index.missing(in: library)
        let applied = libraries.lastAppliedWalk(of: library)
        let findings = applied?.report.findings ?? []
        let report = try checks.report(library: library)

        let all = Attention.entries(missing: missing, findings: findings, parents: try index.parents(in: library))
        let chosen = kind.map { kind in all.filter { $0.kind == kind.rawValue } } ?? all
        let page = try Paging.page(chosen, by: \.key, after: after, limit: Paging.limit(limit))

        return Components.Schemas.Attention(
            // As the library listing finds it now; the findings are the last applied walk's either way.
            available: libraries.availability(of: config),
            walkedAt: applied?.walkedAt,
            counts: Components.Schemas.AttentionCounts(
                missing: .init(
                    gone: missing.count { $0.reason == MissingReason.gone.rawValue },
                    unreached: missing.count { $0.reason == MissingReason.unreached.rawValue }
                ),
                findings: Attention.findingCounts(findings).map {
                    .init(kind: $0.kind, severity: $0.severity == .error ? .error : .warning, count: $0.count)
                },
                outOfDate: report.outOfDate.count,
                pending: report.pending
            ),
            entries: page.items.map(Self.entry),
            next: page.next
        )
    }

    private static func entry(_ entry: Attention.Entry) -> Components.Schemas.AttentionEntry {
        Components.Schemas.AttentionEntry(
            kind: Components.Schemas.AttentionEntry.kindPayload(rawValue: entry.kind) ?? .invalid,
            group: entry.group,
            container: entry.container,
            path: entry.path,
            severity: entry.severity.map { $0 == .error ? .error : .warning },
            text: entry.text,
            missing: entry.missing.map(Mapping.missing)
        )
    }
}

/// Each container a library holds, with the digest of its own document as smddb would hold it: what a
/// client compares with smddb's records without reading the library's sidecars. Open, as the other
/// read routes are. `Attention.md`.
@Singleton
@OpenAPIController(spec: "SiloAPI")
package struct DigestController {
    private let libraries: Libraries
    private let index: Index

    @Inject
    package init(libraries: Libraries, index: Index) {
        self.libraries = libraries
        self.index = index
    }

    @Operation
    @ErrorResponse(NoSuchLibrary.self, .notFound)
    @ErrorResponse(
        BadCursor.self,
        .badRequest,
        { _ in Components.Schemas.Problem(detail: "a cursor this silo did not give") }
    )
    package func libraryDigests(
        @Path library: String,
        @Query limit: Components.Parameters.Limit?,
        @Query next: Components.Parameters.Next?
    ) async throws -> Components.Schemas.Digests {
        guard libraries.library(library) != nil else { throw NoSuchLibrary() }
        let after = try Paging.key(next, as: String.self)
        let limit = Paging.limit(limit)
        // One more than the page, to know whether there is a page after it.
        let documents = try index.documents(in: library, after: after, limit: limit + 1)
        let page = documents.prefix(limit)
        let containers = page.compactMap { row -> Components.Schemas.ContainerDigest? in
            guard let sidecar = try? SidecarFile.sidecar(from: row.document) else { return nil }
            let digest = ContainerDigest.digest(of: sidecar)
            return Components.Schemas.ContainerDigest(id: row.id, digest: digest.digest, omitted: digest.omitted)
        }
        return Components.Schemas.Digests(
            containers: containers,
            next: documents.count > limit ? try page.last.map { try Paging.cursor($0.id) } : nil
        )
    }
}

/// A container's own document as smddb would hold it, and its digest. `Attention.md`.
package enum ContainerDigest {
    /// The SHA-256, in lowercase hex, of the sidecar's container as SmdKit's `ContainerFile` writes
    /// it, without each field the sidecar attributes to a provider whose content is not CC0, which
    /// smddb never takes; and the subjects of the fields left out, in order.
    package static func digest(of sidecar: Sidecar) -> (digest: String, omitted: [String]) {
        var container = sidecar.container
        var omitted: Set<String> = []
        for attribution in sidecar.attributions where !attribution.provider.releasesContentAsCC0 {
            if attribution.subject == .outline {
                container.outline = nil
                omitted.insert(attribution.subject.rawValue)
            } else if let alternative = attribution.subject.alternative,
                let index = container.alternatives.firstIndex(where: { $0.id == alternative })
            {
                container.alternatives[index].outline = nil
                omitted.insert(attribution.subject.rawValue)
            }
        }
        return (IndexedContainer.digest(of: ContainerFile.data(for: container)), omitted.sorted())
    }
}
