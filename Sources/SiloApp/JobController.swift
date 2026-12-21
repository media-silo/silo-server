// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import OpenAPIRuntime  // swiftlint:disable:this unused_import
import SiloAPI
import SiloKit
import Wire
import WireMVC
import WireOpenAPI

/// Jobs, read: anyone on the network may watch the queue.
@Singleton
@OpenAPIController(spec: "SiloAPI")
package struct JobController {
    private let service: JobService

    @Inject
    package init(service: JobService) {
        self.service = service
    }

    @Operation
    package func listJobs(@Query state: Components.Schemas.JobState?) async throws -> [Components.Schemas.Job] {
        try Mapping.transcode(try service.all(state: state.flatMap { JobState(rawValue: $0.rawValue) }))
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    package func getJob(@Path id: String) async throws -> Components.Schemas.Job {
        try Mapping.transcode(try service.job(id))
    }
}

/// Jobs, changed by a producer: made from resolved recipes, cancelled, retried and placed. Behind the
/// ingest gate. A trial is the operator's alone, since trials try the operator's rulesets.
@Singleton
@OpenAPIController(spec: "SiloAPI")
@Middleware(RouteMiddleware.requireIngest)
package struct JobIngestController {
    private let service: JobService

    @Inject
    package init(service: JobService) {
        self.service = service
    }

    /// Raw, because which success it answers — 201 for a job made, 200 for the recipe's job found —
    /// is decided by the service.
    @RawOperation
    package func createJob(_ input: Operations.createJob.Input) async throws -> Operations.createJob.Output {
        let body =
            switch input.body {
            case .json(let body): body
            }
        let trial = body.trial ?? false
        if trial, Bearer.current != .operator {
            return .forbidden(.init(body: .json(Components.Schemas.Problem(detail: "only the operator makes a trial"))))
        }
        do {
            let (job, created) = try service.make(from: body.recipe, trial: trial)
            let rendered: Components.Schemas.Job = try Mapping.transcode(job)
            return created ? .created(.init(body: .json(rendered))) : .ok(.init(body: .json(rendered)))
        } catch is NoSuchRecipe {
            return .notFound(.init())
        } catch let committed as CommittedRecipe {
            return .conflict(.init(body: .json(Components.Schemas.Problem(detail: committed.reason))))
        } catch let unrunnable as Unrunnable {
            return .conflict(.init(body: .json(Components.Schemas.Problem(detail: unrunnable.reason))))
        }
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    @ErrorResponse(WrongState.self, .conflict, { Components.Schemas.Problem(detail: $0.description) })
    package func cancelJob(@Path id: String) async throws -> Components.Schemas.Job {
        try Mapping.transcode(try service.cancel(id))
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    @ErrorResponse(WrongState.self, .conflict, { Components.Schemas.Problem(detail: $0.description) })
    package func retryJob(@Path id: String) async throws -> Components.Schemas.Job {
        try Mapping.transcode(try service.retry(id))
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    @ErrorResponse(NoSuchLibrary.self, .notFound)
    @ErrorResponse(WrongState.self, .conflict, { Components.Schemas.Problem(detail: $0.description) })
    @ErrorResponse(PlacementRefusedError.self, .conflict, { Components.Schemas.Problem(detail: $0.reason) })
    @ErrorResponse(TrialNeverPlaced.self, .conflict, { Components.Schemas.Problem(detail: $0.description) })
    @ErrorResponse(
        PlacementFetchError.self,
        .badGateway,
        { Components.Schemas.Problem(detail: $0.localizedDescription) }
    )
    package func placeJob(@Path id: String) async throws -> Components.Schemas.Job {
        try Mapping.transcode(try await service.place(id))
    }
}

/// The node's four: claim, report, complete, fail. Behind the node gate, which the operator's
/// token also passes, so the embedded node and the operator's tooling need nothing more.
@Singleton
@OpenAPIController(spec: "SiloAPI")
@Middleware(RouteMiddleware.requireNode)
package struct JobNodeController {
    private let service: JobService

    @Inject
    package init(service: JobService) {
        self.service = service
    }

    @Operation
    package func claimJob(@JSONBody body: Components.Schemas.ClaimRequest) async throws -> Components.Schemas.ClaimReply
    {
        guard let claim = try await service.claim(node: body.node, capabilities: Set(body.capabilities)) else {
            return Components.Schemas.ClaimReply()
        }
        return try Mapping.transcode(claim)
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    package func reportProgress(
        @Path id: String,
        @JSONBody body: Components.Schemas.Progress
    ) async throws -> Components.Schemas.ProgressReply {
        let progress: JobProgress = try Mapping.transcode(body)
        let state = try await service.report(id, progress: progress)
        return Components.Schemas.ProgressReply(
            state: Components.Schemas.JobState(rawValue: state.rawValue) ?? .pending
        )
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    @ErrorResponse(WrongState.self, .conflict, { Components.Schemas.Problem(detail: $0.description) })
    package func completeJob(
        @Path id: String,
        @JSONBody body: Components.Schemas.CompleteRequest
    ) async throws -> Components.Schemas.Job {
        let output: FileRef = try Mapping.transcode(body.output)
        let result: EncodeResult = try Mapping.transcode(body.result)
        return try Mapping.transcode(try await service.complete(id, output: output, result: result))
    }

    @Operation
    @ErrorResponse(NoSuchJob.self, .notFound)
    @ErrorResponse(WrongState.self, .conflict, { Components.Schemas.Problem(detail: $0.description) })
    package func failJob(
        @Path id: String,
        @JSONBody body: Components.Schemas.FailRequest
    ) async throws -> Components.Schemas.Job {
        try Mapping.transcode(try await service.fail(id, reason: body.reason))
    }
}
