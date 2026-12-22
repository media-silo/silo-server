// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import Logging
import SiloApp
import SiloStore
import Wire

/// The bindings the controllers ask for and nothing else provides: the index, the libraries, each
/// walked before the first request, and the stores.
package enum ApplicationWiring {
    @Provides
    package static func index(config: SiloConfig) throws -> Index {
        try FileManager.default.createDirectory(at: config.stateDirectory, withIntermediateDirectories: true)
        return try Index(
            at: config.stateDirectory.appendingPathComponent("index.sqlite"),
            missing: MissingStore(file: config.stateDirectory.appendingPathComponent("missing.json"))
        )
    }

    /// Every library walked before the first request is answered. One whose folder is missing is
    /// unavailable, and the boot goes on without it.
    @Provides
    package static func libraries(
        config: SiloConfig,
        settings: SettingsStore,
        index: Index,
        checks: CheckSignal,
        deleted: DeletedStore
    ) throws -> Libraries {
        let libraries = Libraries(config: config, settings: settings, index: index, checks: checks, deleted: deleted)
        try libraries.walkAtBoot()
        return libraries
    }

    @Provides
    package static func rulesets(config: SiloConfig) throws -> RulesetStore {
        try RulesetStore(folder: config.stateDirectory.appendingPathComponent("rulesets", isDirectory: true))
    }

    @Provides
    package static func jobs(config: SiloConfig) throws -> JobStore {
        try JobStore(folder: config.stateDirectory.appendingPathComponent("jobs", isDirectory: true))
    }

    @Provides
    package static func sources(config: SiloConfig) throws -> SourceStore {
        try SourceStore(folder: config.stateDirectory.appendingPathComponent("sources", isDirectory: true))
    }

    @Provides
    package static func bindings(config: SiloConfig) throws -> BindingStore {
        try BindingStore(folder: config.stateDirectory.appendingPathComponent("bindings", isDirectory: true))
    }

    @Provides
    package static func recipes(config: SiloConfig) throws -> RecipeStore {
        try RecipeStore(folder: config.stateDirectory.appendingPathComponent("recipes", isDirectory: true))
    }

    @Provides
    package static func checks(config: SiloConfig) throws -> CheckStore {
        try CheckStore(folder: config.stateDirectory.appendingPathComponent("checks", isDirectory: true))
    }

    @Provides
    package static func bindingRules(config: SiloConfig) throws -> BindingRulesStore {
        try BindingRulesStore(folder: config.stateDirectory.appendingPathComponent("binding-rules", isDirectory: true))
    }

    @Provides
    package static func storeRecords(config: SiloConfig) throws -> StoreRecords {
        try StoreRecords(folder: config.stateDirectory.appendingPathComponent("stores", isDirectory: true))
    }

    @Provides
    package static func blobs(config: SiloConfig) throws -> BlobStore {
        try BlobStore(folder: config.stateDirectory.appendingPathComponent("blobs", isDirectory: true))
    }

    /// What the silo deleted in the last thirty days, so that a delete sent again is answered as made.
    @Provides
    package static func deleted(config: SiloConfig) throws -> DeletedStore {
        try DeletedStore(file: config.stateDirectory.appendingPathComponent("deleted.json"))
    }

    @Provides
    package static func nodes(config: SiloConfig) throws -> NodeStore {
        try NodeStore(folder: config.stateDirectory.appendingPathComponent("nodes", isDirectory: true))
    }

    /// The ServerID `silo.json` holds, minted there at the first boot.
    @Provides
    package static func identity(config: SiloConfig) -> ServerIdentity {
        ServerIdentity(id: config.serverID)
    }

    /// Boot is the one place a reset can happen: the operator's `operator-credential.reset` —
    /// the filesystem's deliberate act, not a network route's — is processed here, its effect
    /// logged loudly, its file gone before the first request. A rotated credential still means
    /// a credential, so a reset never returns the silo to bootstrap.
    @Provides
    package static func operatorCredential(config: SiloConfig) throws -> OperatorCredential {
        let credential = OperatorCredential(
            file: config.stateDirectory.appendingPathComponent("operator-credential.json")
        )
        let reset = try processOperatorCredentialReset(
            from: config.stateDirectory.appendingPathComponent("operator-credential.reset"),
            into: credential
        )
        switch reset {
        case .rotated:
            Logger(label: "silo.credential").warning(
                "operator credential rotated from operator-credential.reset; the file is gone"
            )
        case .ignored:
            Logger(label: "silo.credential").warning(
                "operator-credential.reset was empty — removed, the credential is unchanged"
            )
        case nil:
            break
        }
        return credential
    }
}
