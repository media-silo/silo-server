// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Logging
import OpenAPIRuntime  // swiftlint:disable:this unused_import
import SiloAPI
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar
import Wire
import WireMVC
import WireOpenAPI

/// Declares a feature on a container a library holds, and changes nothing else it says. A disc is
/// what tells that an entry has a commentary, so whoever ingests it can say so without the operator's
/// edit, which could change anything. `DeclaredFeatures.md`.
enum FeatureDeclaration {
    /// The feature of this type and title, made when the container has none, and whether it was: so a
    /// declaration sent again is answered with the one the first made. A second of a type is told
    /// from the first by its title.
    static func declare(
        _ type: FeatureType,
        title: String?,
        on id: ContainerID,
        in library: LibraryConfig,
        libraries: Libraries,
        index: Index
    ) async throws -> (feature: Feature, created: Bool) {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = trimmed.isEmpty ? nil : trimmed
        // Read and written in one turn, so no edit comes between them and the ids stay distinct.
        let declared = try await libraries.exclusively(library) {
            guard let row = try index.container(id, in: library.id),
                let held = try? Data(
                    contentsOf: library.root.appendingPathComponent("\(row.folder)/\(SidecarFile.fileName)")
                )
            else { throw NoSuchContainer() }
            var container = try SidecarFile.sidecar(from: held).container
            if let same = container.features.first(where: { $0.type == type && $0.title == title }) {
                return (feature: same, created: false)
            }
            let feature = Feature(id: freeID(for: type, among: container.features), type: type, title: title)
            container.features.append(feature)
            let request = ContainerEditor.Request(
                id: id,
                container: container,
                basedOn: IndexedContainer.digest(of: held)
            )
            let outcome = try ContainerEditor.edit(request, in: library, dryRun: false, index: index)
            // A folder renamed by hand is put right by any edit, and is read where it is in this turn.
            if let moved = outcome.toFollow { libraries.follow(moved, in: library) }
            return (feature: feature, created: true)
        }
        if declared.created { libraries.containerEdited() }
        return declared
    }

    /// `commentary1`, or the first after it that no feature has.
    private static func freeID(for type: FeatureType, among features: [Feature]) -> String {
        let taken = Set(features.map(\.id))
        let stem = type == .isolatedMusic ? "music" : type.rawValue
        var number = 1
        while taken.contains("\(stem)\(number)") { number += 1 }
        return "\(stem)\(number)"
    }
}

/// What a producer may add to a container: a feature. Behind the ingest gate; every other change to a
/// container is the operator's.
@Singleton
@OpenAPIController(spec: "SiloAPI")
@Middleware(RouteMiddleware.requireIngest)
package struct FeatureIngestController {
    private let libraries: Libraries
    private let index: Index
    private let logger = Logger(label: "silo.libraries")

    @Inject
    package init(libraries: Libraries, index: Index) {
        self.libraries = libraries
        self.index = index
    }

    /// Raw, because which success it answers — 201 for a feature made, 200 for the one the container
    /// has — is decided by the sidecar.
    @RawOperation
    package func declareFeature(
        _ input: Operations.declareFeature.Input
    ) async throws -> Operations.declareFeature.Output {
        let body =
            switch input.body {
            case .json(let body): body
            }
        guard let library = libraries.library(input.path.library), let id = ContainerID(input.path.id) else {
            return .notFound(.init())
        }
        do {
            let (feature, created) = try await FeatureDeclaration.declare(
                FeatureType(rawValue: body._type.rawValue),
                title: body.title,
                on: id,
                in: library,
                libraries: libraries,
                index: index
            )
            if created { logger.info("declared \(feature.id) on \(id) in \(library.id)") }
            let rendered = Components.Schemas.DeclaredFeature(
                id: feature.id,
                _type: feature.type.rawValue,
                title: feature.title
            )
            return created ? .created(.init(body: .json(rendered))) : .ok(.init(body: .json(rendered)))
        } catch is NoSuchContainer {
            return .notFound(.init())
        } catch let refused as EditRefused {
            return .unprocessableContent(.init(body: .json(Mapping.editResult(refused.outcome))))
        }
    }
}
