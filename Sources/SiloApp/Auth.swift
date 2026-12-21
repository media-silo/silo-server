// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import BasicContainers
import Foundation
import HTTPAPIs
import HTTPTypes
import SiloKit
import SiloStore
import Wire
import WireMVC

/// The operator's bearer, checked against the stored credential's hash — which a confirmed setup
/// or a reset file landed — and nothing else. No credential is bootstrap, and no operator routes
/// work, which is the safe way round for a server that is otherwise open on a LAN.
@Singleton
package struct OperatorToken: Sendable {
    private let credential: OperatorCredential

    @Inject
    package init(credential: OperatorCredential) {
        self.credential = credential
    }

    package func accepts(_ header: String?) -> Bool {
        guard let header, header.hasPrefix("Bearer ") else { return false }
        let bearer = String(header.dropFirst("Bearer ".count))
        guard !bearer.isEmpty else { return false }
        return credential.acceptsHash(NodeStore.hash(bearer))
    }
}

/// Who a request behind the ingest gate came from, as the gate found it. The gate binds it for the
/// operation it lets through, which is how an operation limits a node to what is its own — the copies
/// it holds — without a parameter OpenAPI would have to declare.
package enum Bearer: Sendable, Equatable {
    case `operator`
    case node(String)

    @TaskLocal package static var current: Bearer?

    /// Whether this bearer may act on what `node` holds: the operator on anything, a node on its own.
    package func mayActFor(node holder: String) -> Bool {
        switch self {
        case .operator: true
        case .node(let id): id == holder
        }
    }
}

/// Refused because a node's token asked to act on what is not its own. Answered 403.
package struct NotYours: Error, CustomStringConvertible {
    package var description: String
}

package enum RouteMiddleware {
    package static let requireOperator = FactoryKey()
    package static let requireNode = FactoryKey()
    package static let requireIngest = FactoryKey()
    package static let confirmSetup = FactoryKey()
    package static let verifyAccess = FactoryKey()
}

/// The setup confirm's bearer is the staged passkey — an input, not a gate, and one the typed
/// operation cannot declare: OpenAPI reserves `Authorization` out of `Input`, so the header is
/// read here instead. A matching bearer spends the stage and the operation runs on to answer
/// the server as it now is; a miss answers 401, and nothing staged answers 404, both without
/// the operation ever running.
@Factory(RouteMiddleware.confirmSetup)
@MiddlewareFactory
package struct ConfirmSetup<
    Ctx: HTTPServerCapability.RequestContext & ~Copyable,
    Reader: AsyncReader & ~Copyable,
    Sender: HTTPResponseSender & ~Copyable
>: Middleware
where Reader.ReadElement == UInt8, Reader.FinalElement == HTTPFields?, Sender.Writer: ~Copyable {
    @Inject let service: ServerService

    package typealias Input = RequestResponseMiddlewareBox<Ctx, Reader, Sender>
    package typealias NextInput = Input

    package func intercept<Return: ~Copyable>(
        input: consuming Input,
        next: (consuming NextInput) async throws -> Return
    ) async throws -> Return {
        guard input.isPending else { return try await next(input) }
        let header = input.peekedRequest.headerFields[.authorization]
        let bearer = header.flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst("Bearer ".count)) : nil }
        let refusal: HTTPResponse.Status?
        do {
            try service.confirmSetup(bearer: bearer)
            refusal = nil
        } catch is NothingStaged {
            refusal = .notFound
        } catch is ConfirmRefused {
            refusal = .unauthorized
        }
        guard let refusal else { return try await next(input) }
        return try await next(
            input.responding { sender in
                try await sender.sendAndFinish(HTTPResponse(status: refusal))
            }
        )
    }
}

/// Answers 401 for a request without the operator's token or that of an approved node granted
/// `encode`. Seeing a node's token is its heartbeat. The node named in a request body is trusted to be the token's; on a
/// household network that is enough, and the operator's token is what the embedded node and the
/// operator's own tooling use.
@Factory(RouteMiddleware.requireNode)
@MiddlewareFactory
package struct RequireNode<
    Ctx: HTTPServerCapability.RequestContext & ~Copyable,
    Reader: AsyncReader & ~Copyable,
    Sender: HTTPResponseSender & ~Copyable
>: Middleware
where Reader.ReadElement == UInt8, Reader.FinalElement == HTTPFields?, Sender.Writer: ~Copyable {
    @Inject let token: OperatorToken
    @Inject let nodes: NodeService

    package typealias Input = RequestResponseMiddlewareBox<Ctx, Reader, Sender>
    package typealias NextInput = Input

    package func intercept<Return: ~Copyable>(
        input: consuming Input,
        next: (consuming NextInput) async throws -> Return
    ) async throws -> Return {
        let header = input.peekedRequest.headerFields[.authorization]
        var authorised = token.accepts(header)
        if !authorised, let header, header.hasPrefix("Bearer ") {
            authorised = nodes.authenticate(bearer: String(header.dropFirst("Bearer ".count)), for: .encode) != nil
        }
        guard input.isPending, !authorised else { return try await next(input) }
        return try await next(
            input.responding { sender in
                try await sender.sendAndFinish(HTTPResponse(status: .unauthorized))
            }
        )
    }
}

/// Answers 401 for a request without the operator's token or that of an approved node granted
/// `ingest`: the producer's routes. The bearer it admits is bound to `Bearer.current` for the
/// operation, so a node is held to the copies it holds.
@Factory(RouteMiddleware.requireIngest)
@MiddlewareFactory
package struct RequireIngest<
    Ctx: HTTPServerCapability.RequestContext & ~Copyable,
    Reader: AsyncReader & ~Copyable,
    Sender: HTTPResponseSender & ~Copyable
>: Middleware
where Reader.ReadElement == UInt8, Reader.FinalElement == HTTPFields?, Sender.Writer: ~Copyable {
    @Inject let token: OperatorToken
    @Inject let nodes: NodeService

    package typealias Input = RequestResponseMiddlewareBox<Ctx, Reader, Sender>
    package typealias NextInput = Input

    package func intercept<Return: ~Copyable>(
        input: consuming Input,
        next: (consuming NextInput) async throws -> Return
    ) async throws -> Return {
        guard input.isPending else { return try await next(input) }
        let header = input.peekedRequest.headerFields[.authorization]
        let bearer: Bearer?
        if token.accepts(header) {
            bearer = .operator
        } else if let header, header.hasPrefix("Bearer "),
            let node = nodes.authenticate(bearer: String(header.dropFirst("Bearer ".count)), for: .ingest)
        {
            bearer = .node(node.id)
        } else {
            bearer = nil
        }
        guard let bearer else {
            return try await next(
                input.responding { sender in
                    try await sender.sendAndFinish(HTTPResponse(status: .unauthorized))
                }
            )
        }
        // `withValue` returns only a copyable result and its closure cannot consume a captured box,
        // so the box goes in and the response comes out through optionals the closure takes from.
        var held: Input? = consume input
        var response: Return?
        try await Bearer.$current.withValue(bearer) { response = try await next(held.take()!) }
        return response.take()!
    }
}

/// Answers 401 for a request without the operator's bearer token, and lets the rest through.
/// Applied to a controller, it covers every operation the controller holds, which is how the
/// document's operator-only operations are grouped: by controller.
@Factory(RouteMiddleware.requireOperator)
@MiddlewareFactory
package struct RequireOperator<
    Ctx: HTTPServerCapability.RequestContext & ~Copyable,
    Reader: AsyncReader & ~Copyable,
    Sender: HTTPResponseSender & ~Copyable
>: Middleware
where Reader.ReadElement == UInt8, Reader.FinalElement == HTTPFields?, Sender.Writer: ~Copyable {
    @Inject let token: OperatorToken

    package typealias Input = RequestResponseMiddlewareBox<Ctx, Reader, Sender>
    package typealias NextInput = Input

    package func intercept<Return: ~Copyable>(
        input: consuming Input,
        next: (consuming NextInput) async throws -> Return
    ) async throws -> Return {
        let authorised = token.accepts(input.peekedRequest.headerFields[.authorization])
        guard input.isPending, !authorised else { return try await next(input) }
        return try await next(
            input.responding { sender in
                try await sender.sendAndFinish(HTTPResponse(status: .unauthorized))
            }
        )
    }
}

/// The verify route's gate, wider than the operator's by exactly one secret — the live staged
/// passkey, which a stager reaching for `GET /v1/operator` is asking after. An accepted
/// operator bearer runs on to the typed answer; a live staged passkey is answered here with
/// `pending` and its deadline, rendered as raw bytes because a middleware holds no generated
/// schemas; anything else is 401 with an empty body, so the refusal says nothing. Only this
/// route answers the pending bearer — every other operator route keeps `requireOperator`.
@Factory(RouteMiddleware.verifyAccess)
@MiddlewareFactory
package struct VerifyAccess<
    Ctx: HTTPServerCapability.RequestContext & ~Copyable,
    Reader: AsyncReader & ~Copyable,
    Sender: HTTPResponseSender & ~Copyable
>: Middleware
where Reader.ReadElement == UInt8, Reader.FinalElement == HTTPFields?, Sender.Writer: ~Copyable {
    @Inject let token: OperatorToken
    @Inject let service: ServerService

    package typealias Input = RequestResponseMiddlewareBox<Ctx, Reader, Sender>
    package typealias NextInput = Input

    package func intercept<Return: ~Copyable>(
        input: consuming Input,
        next: (consuming NextInput) async throws -> Return
    ) async throws -> Return {
        guard input.isPending else { return try await next(input) }
        let header = input.peekedRequest.headerFields[.authorization]
        if token.accepts(header) { return try await next(input) }
        let bearer = header.flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst("Bearer ".count)) : nil }
        let pending: (body: String, status: HTTPResponse.Status)?
        do {
            _ = try service.pendingConfirmBy(bearer: bearer)
            pending = nil
        } catch let stage as PendingStage {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            pending = (#"{"phase":"pending","confirmBy":""# + formatter.string(from: stage.confirmBy) + #""}"#, .ok)
        } catch {
            pending = nil
        }
        return try await next(
            input.responding { sender in
                if let pending {
                    var body = UniqueArray<UInt8>(copying: Array(pending.body.utf8))
                    try await sender.sendAndFinish(
                        HTTPResponse(
                            status: pending.status,
                            headerFields: [.contentType: "application/json", .contentLength: String(body.count)]
                        ),
                        buffer: &body
                    )
                } else {
                    try await sender.sendAndFinish(HTTPResponse(status: .unauthorized))
                }
            }
        )
    }
}
