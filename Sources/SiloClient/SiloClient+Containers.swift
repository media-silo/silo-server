// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation

// MARK: - Containers

extension SiloClient {
    /// A container the library's walk no longer reaches, kept by the silo as it was last read until a
    /// walk reaches it again or the operator forgets it. `Attention.md`.
    public struct Missing: Hashable, Sendable, Codable {
        /// `gone` where its own sidecar went; `unreached` where it went with a container above it, or
        /// nothing names it.
        public var reason: String
        /// When a walk first missed it.
        public var since: Date
        /// Its sidecar, relative to the library root, as it was last read.
        public var path: String

        public init(reason: String, since: Date, path: String) {
            self.reason = reason
            self.since = since
            self.path = path
        }
    }

    /// A container as a summary: what a library's list of its containers, and a container's children,
    /// say of each.
    public struct ContainerSummary: Hashable, Sendable, Codable, Identifiable {
        public var id: String
        public var library: String
        public var type: String
        public var title: String
        public var displayTitle: String
        public var year: Int?
        public var typeLabel: String?
        public var outline: String?
        public var listed: Bool
        public var parent: String?
        /// Whether the library holds any container beneath this one; nil from a silo that does not say.
        public var hasChildren: Bool?
        /// Why and since when the walk no longer reaches it, when it does not.
        public var missing: Missing?

        /// Says what a later reading of the container itself says of it.
        public mutating func take(_ container: Container) {
            type = container.type
            title = container.title
            displayTitle = container.displayTitle
            year = container.year
            typeLabel = container.typeLabel
            outline = container.outline
            listed = container.listed
            hasChildren = !container.children.isEmpty
            missing = container.missing
        }
    }

    /// A container as a library's sidecar says it, with that library's presentations of each item.
    public struct Container: Hashable, Sendable, Codable, Identifiable {
        public struct Alternative: Hashable, Sendable, Codable {
            public var id: String
            public var sequence: String
            public var title: String?
            public var outline: String?
        }

        public struct Participant: Hashable, Sendable, Codable {
            public var name: String
            public var roles: [String]
        }

        public struct Feature: Hashable, Sendable, Codable {
            public var id: String
            public var type: String
            public var title: String?
            public var participants: [Participant]
        }

        public struct ExternalRef: Hashable, Sendable, Codable {
            public var provider: String
            public var value: String

            public init(provider: String, value: String) {
                self.provider = provider
                self.value = value
            }
        }

        /// Whose an attributed field or artwork kind is: the subject, as `outline`,
        /// `alternative/<id>/outline` or `artwork/<kind>`, the provider, the reference there, and the
        /// day, `yyyy-mm-dd`, it was read from the provider.
        public struct Attribution: Hashable, Sendable, Codable {
            public var subject: String
            public var provider: String
            public var value: String
            public var read: String

            public init(subject: String, provider: String, value: String, read: String) {
                self.subject = subject
                self.provider = provider
                self.value = value
                self.read = read
            }
        }

        /// One presentation of an item in the library: the name it is shown under, its profile and
        /// alternative, and its file beside the sidecar.
        public struct Presentation: Hashable, Sendable, Codable, Identifiable {
            public var id: String
            public var alternative: String?
            public var profile: String?
            public var displayName: String?
            public var file: String
        }

        public struct Item: Hashable, Sendable, Codable {
            public var id: String?
            public var type: String?
            public var title: String?
            public var outline: String?
            public var optional: Bool
            /// The child container the item is, when it is one.
            public var container: String?
            public var externalRefs: [ExternalRef]
            public var presentations: [Presentation]
        }

        public struct Sequence: Hashable, Sendable, Codable {
            public var id: String?
            public var exploded: String
            public var items: [Item]
        }

        public var id: String
        public var library: String
        public var type: String
        public var title: String
        public var displayTitle: String
        public var year: Int?
        public var typeLabel: String?
        public var outline: String?
        public var listed: Bool
        public var parent: String?
        public var defaultAlternative: String?
        public var alternatives: [Alternative]
        public var features: [Feature]
        public var sequences: [Sequence]
        public var extrasAnchor: String?
        public var extras: [Item]
        public var children: [ContainerSummary]
        public var externalRefs: [ExternalRef]
        /// None from a silo that records none.
        public var attributions: [Attribution]
        /// Why and since when the walk no longer reaches it, when it does not.
        public var missing: Missing?

        private enum CodingKeys: String, CodingKey {
            case id, library, type, title, displayTitle, year, typeLabel, outline, listed, parent
            case defaultAlternative, alternatives, features, sequences, extrasAnchor, extras, children
            case externalRefs, attributions, missing
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            library = try container.decode(String.self, forKey: .library)
            type = try container.decode(String.self, forKey: .type)
            title = try container.decode(String.self, forKey: .title)
            displayTitle = try container.decode(String.self, forKey: .displayTitle)
            year = try container.decodeIfPresent(Int.self, forKey: .year)
            typeLabel = try container.decodeIfPresent(String.self, forKey: .typeLabel)
            outline = try container.decodeIfPresent(String.self, forKey: .outline)
            listed = try container.decode(Bool.self, forKey: .listed)
            parent = try container.decodeIfPresent(String.self, forKey: .parent)
            defaultAlternative = try container.decodeIfPresent(String.self, forKey: .defaultAlternative)
            alternatives = try container.decode([Alternative].self, forKey: .alternatives)
            features = try container.decode([Feature].self, forKey: .features)
            sequences = try container.decode([Sequence].self, forKey: .sequences)
            extrasAnchor = try container.decodeIfPresent(String.self, forKey: .extrasAnchor)
            extras = try container.decode([Item].self, forKey: .extras)
            children = try container.decode([ContainerSummary].self, forKey: .children)
            externalRefs = try container.decode([ExternalRef].self, forKey: .externalRefs)
            attributions = try container.decodeIfPresent([Attribution].self, forKey: .attributions) ?? []
            missing = try container.decodeIfPresent(Missing.self, forKey: .missing)
        }
    }

    /// A container in one library: the library, its sidecar's path in it, the digest an edit names as
    /// its base, the artwork kinds its folder holds, and the container as the sidecar says it.
    public struct LibraryContainer: Hashable, Sendable, Codable {
        public var library: String
        public var path: String
        public var digest: String
        public var artwork: [String]
        public var container: Container
        /// The references the library's sidecar declines; none from a silo that records none.
        public var declined: [Container.ExternalRef]
        /// Why and since when the walk no longer reaches it, when it does not: then it is read as it was
        /// last read, and nothing is written to it.
        public var missing: Missing?

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            library = try container.decode(String.self, forKey: .library)
            path = try container.decode(String.self, forKey: .path)
            digest = try container.decode(String.self, forKey: .digest)
            artwork = try container.decode([String].self, forKey: .artwork)
            self.container = try container.decode(Container.self, forKey: .container)
            declined = try container.decodeIfPresent([Container.ExternalRef].self, forKey: .declined) ?? []
            missing = try container.decodeIfPresent(Missing.self, forKey: .missing)
        }
    }

    /// What an edit wrote, or would write: the sidecar's bytes as text, their digest, and what the
    /// silo found in them.
    public struct ContainerEditResult: Hashable, Sendable, Codable {
        public var applied: Bool
        public var sidecar: String
        public var digest: String
        public var findings: [LastWalk.Finding]
        /// The folders the edit moved, or would move; none from a silo that moves none.
        public var moves: [FolderMove]

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            applied = try container.decode(Bool.self, forKey: .applied)
            sidecar = try container.decode(String.self, forKey: .sidecar)
            digest = try container.decode(String.self, forKey: .digest)
            findings = try container.decode([LastWalk.Finding].self, forKey: .findings)
            moves = try container.decodeIfPresent([FolderMove].self, forKey: .moves) ?? []
        }

        public init(
            applied: Bool,
            sidecar: String,
            digest: String,
            findings: [LastWalk.Finding],
            moves: [FolderMove] = []
        ) {
            self.applied = applied
            self.sidecar = sidecar
            self.digest = digest
            self.findings = findings
            self.moves = moves
        }
    }

    /// A folder renamed, or to be renamed, by its path in the library before and after.
    public struct FolderMove: Hashable, Sendable, Codable {
        public var from: String
        public var to: String

        public init(from: String, to: String) {
            self.from = from
            self.to = to
        }
    }

    /// What laying a library out again did, or would do: the moves, and any rename that failed.
    public struct LayoutResult: Hashable, Sendable, Codable {
        public var applied: Bool
        public var moves: [FolderMove]
        public var findings: [LastWalk.Finding]
    }

    private struct LayoutRequest: Codable {
        var dryRun: Bool?
    }

    /// Renames every folder in the library not named as the layout names its container, or with
    /// `dryRun` answers the moves it would make and moves nothing.
    public func layOut(_ library: String, dryRun: Bool) async throws -> LayoutResult {
        try await send("POST", "/v1/libraries/\(library)/layout", body: LayoutRequest(dryRun: dryRun ? true : nil))
    }

    /// The artwork kinds a container's folder may hold, in the order the silo lists them.
    public static let artworkKinds = ["poster", "fanart", "banner", "logo", "thumb"]

    /// Forgets a container the library's walk no longer reaches, with the containers missing beneath it
    /// because it is. Refused with `status(409, _)` for one the walk reached. Operator only.
    public func forgetMissing(_ container: String, in library: String) async throws {
        let (data, status) = try await request(
            "DELETE",
            "/v1/libraries/\(library)/missing/\(container)",
            body: Nothing?.none
        )
        guard (200..<300).contains(status) else {
            throw SiloClientError.status(status, String(decoding: data, as: UTF8.self))
        }
    }

    /// The containers at the top of a library, listed or not.
    public func containers(in library: String) async throws -> [ContainerSummary] {
        try await send("GET", "/v1/libraries/\(library)/containers")
    }

    /// Every container a library of the silo holds that carries a provider's reference, itself or
    /// through one of its items.
    public func lookup(provider: String, value: String) async throws -> [ContainerSummary] {
        var path = URLComponents()
        path.path = "/v1/lookup"
        path.queryItems = [URLQueryItem(name: "provider", value: provider), URLQueryItem(name: "value", value: value)]
        return try await send("GET", path.string ?? "")
    }

    public func container(_ id: String, in library: String) async throws -> LibraryContainer {
        try await send("GET", "/v1/libraries/\(library)/containers/\(id)")
    }

    /// The library's sidecar for a container, as its bytes.
    public func sidecar(of id: String, in library: String) async throws -> Data {
        let (data, status) = try await request(
            "GET",
            "/v1/libraries/\(library)/containers/\(id)/smd",
            data: nil,
            contentType: nil
        )
        guard (200..<300).contains(status) else {
            throw SiloClientError.status(status, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    private struct ContainerEdit: Codable {
        var document: String
        var basedOn: String
        var dryRun: Bool?
        var attributions: [Container.Attribution]?
        var declined: [Container.ExternalRef]?
    }

    /// A feature declared on a container: what a binding's feature map names it by, and what it is.
    public struct DeclaredFeature: Hashable, Sendable, Codable {
        public var id: String
        public var type: String
        public var title: String?
    }

    private struct NewFeature: Encodable {
        var type: String
        var title: String?
    }

    /// Declares a commentary or an isolated score on a container the library holds; one it has of the
    /// same type and title is answered as it is.
    public func declareFeature(
        _ type: String,
        title: String?,
        on container: String,
        in library: String
    ) async throws -> DeclaredFeature {
        try await send(
            "POST",
            "/v1/libraries/\(library)/containers/\(container)/features",
            body: NewFeature(type: type, title: title)
        )
    }

    /// Sets a container's own fields in a library's sidecar from its repository document, onto the
    /// sidecar whose digest is `basedOn`. Refused with `status(409, _)`, naming the digest the library
    /// holds, when that is no longer it, and with `status(422, _)` carrying the result and its findings
    /// when they refuse it. `attributions`, those of the container's own fields, and `declined`
    /// replace the sidecar's when given and leave them as they stand when nil. Operator only.
    public func edit(
        container id: String,
        in library: String,
        document: String,
        basedOn: String,
        attributions: [Container.Attribution]? = nil,
        declined: [Container.ExternalRef]? = nil,
        dryRun: Bool = false
    ) async throws -> ContainerEditResult {
        try await send(
            "PUT",
            "/v1/libraries/\(library)/containers/\(id)",
            body: ContainerEdit(
                document: document,
                basedOn: basedOn,
                dryRun: dryRun ? true : nil,
                attributions: attributions,
                declined: declined
            )
        )
    }

    /// A sidecar a create wrote, or would write: its path relative to the library, and whether it is
    /// new rather than an update of one there.
    public struct SidecarWrite: Hashable, Sendable, Codable {
        public var path: String
        public var creates: Bool
    }

    /// What making containers in a library wrote, or would write, and what the silo found.
    public struct ContainerCreateResult: Hashable, Sendable, Codable {
        public var applied: Bool
        public var writes: [SidecarWrite]
        public var findings: [LastWalk.Finding]
    }

    /// An attribution of a new container's own field, naming the container in the request it
    /// belongs to.
    public struct CreateAttribution: Hashable, Sendable, Codable {
        public var container: String
        public var subject: String
        public var provider: String
        public var value: String
        /// The day, `yyyy-mm-dd`, the field was read from the provider.
        public var read: String

        public init(container: String, subject: String, provider: String, value: String, read: String) {
            self.container = container
            self.subject = subject
            self.provider = provider
            self.value = value
            self.read = read
        }
    }

    private struct ContainerCreate: Codable {
        var documents: [String]
        var parent: String?
        var dryRun: Bool?
        var attributions: [CreateAttribution]?
    }

    /// Makes a tree of containers in a library with no file, from their repository documents, beneath
    /// `parent`, a container the library holds, or at its top. Refused with `status(422, _)` carrying
    /// the result and its findings when they refuse it, `status(400, _)` when the documents cannot be
    /// read or are not one tree, and `status(404, _)` for a parent the library does not hold. Operator
    /// only.
    public func create(
        containers documents: [String],
        parent: String?,
        in library: String,
        attributions: [CreateAttribution] = [],
        dryRun: Bool = false
    ) async throws -> ContainerCreateResult {
        try await send(
            "POST",
            "/v1/libraries/\(library)/containers",
            body: ContainerCreate(
                documents: documents,
                parent: parent,
                dryRun: dryRun ? true : nil,
                attributions: attributions.isEmpty ? nil : attributions
            )
        )
    }

    /// Where a kind of a container's artwork is served, openly.
    public func artworkURL(_ kind: String, of id: String, in library: String) -> URL {
        URL(string: "/v1/libraries/\(library)/containers/\(id)/artwork/\(kind)", relativeTo: baseURL)!.absoluteURL
    }

    /// What the silo answered a put of artwork with.
    public struct ArtworkPut: Hashable, Sendable, Codable {
        public var kind: String
        public var format: String
    }

    /// Whose an image put as artwork is: the provider, the reference there, and the day, `yyyy-mm-dd`,
    /// the image was read from the provider.
    public struct ArtworkAttribution: Hashable, Sendable {
        public var provider: String
        public var value: String
        public var read: String

        public init(provider: String, value: String, read: String) {
            self.provider = provider
            self.value = value
            self.read = read
        }
    }

    /// Puts an image as a kind of a container's artwork, attributed to `provider` and the reference
    /// `value` there, read on `read`, or with none, which removes any the kind had. Refused with `status(415, _)` for
    /// anything not a JPEG or a PNG by its bytes, and `status(413, _)` for an image over 25 MB.
    /// Operator only.
    public func putArtwork(
        _ image: Data,
        as kind: String,
        of id: String,
        in library: String,
        attributedTo attribution: ArtworkAttribution? = nil
    ) async throws -> ArtworkPut {
        var path = URLComponents()
        path.path = "/v1/libraries/\(library)/containers/\(id)/artwork/\(kind)"
        if let attribution {
            path.queryItems = [
                URLQueryItem(name: "provider", value: attribution.provider),
                URLQueryItem(name: "value", value: attribution.value),
                URLQueryItem(name: "read", value: attribution.read),
            ]
        }
        let (data, status) = try await request(
            "PUT",
            path.string ?? "",
            data: image,
            contentType: "application/octet-stream"
        )
        guard (200..<300).contains(status) else {
            throw SiloClientError.status(status, String(decoding: data, as: UTF8.self))
        }
        return try Self.decoder.decode(ArtworkPut.self, from: data)
    }

    /// Removes a kind of a container's artwork. Operator only.
    public func removeArtwork(_ kind: String, of id: String, in library: String) async throws {
        let (data, status) = try await request(
            "DELETE",
            "/v1/libraries/\(library)/containers/\(id)/artwork/\(kind)",
            data: nil,
            contentType: nil
        )
        guard (200..<300).contains(status) else {
            throw SiloClientError.status(status, String(decoding: data, as: UTF8.self))
        }
    }
}
