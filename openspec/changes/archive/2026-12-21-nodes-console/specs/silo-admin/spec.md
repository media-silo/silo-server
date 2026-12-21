<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

## ADDED Requirements

### Requirement: The console lists a silo's nodes, and approves and revokes them
A with-access silo's detail SHALL have a Nodes section listing every node the silo knows, those
waiting on the operator first and then by name, each with its name, its platform, its state, what it
is granted, what it asks for beyond that, and when it was last seen. A node SHALL be waiting on the
operator when it is pending, or approved and asking for a permission it is not granted. A waiting
node, and a revoked one, SHALL be offered Approve, which grants what it asks for. A pending node
SHALL be offered Turn Down and an approved one Revoke, each of which revokes the node, so a request
turned down is one the node cannot use until the operator approves it. Both SHALL be asked with the passkey this Mac holds, and the list SHALL be read again after each, and
at the console's cadence while the silo is selected, so that a node that registers elsewhere arrives
without the operator asking. The section's title SHALL count the nodes waiting on the operator as
last read, so a request is noticed without opening the section.

#### Scenario: a producer's request is granted
- **WHEN** a silo knows a pending node asking for `ingest` and an approved node granted `encode`, and
  the operator approves the pending node
- **THEN** the pending node is listed first, waiting, asking for `ingest`, and the section's title
  counts one; the approval is sent for that node with the held passkey, and once the list is read
  again it is granted `ingest` and nothing is waiting

#### Scenario: a request turned down
- **WHEN** the operator turns down a pending node's request
- **THEN** the revoke is sent for that node with the held passkey, and once the list is read again
  the node is revoked, no longer waiting, and offered Approve

Pinned by: `Tests/SiloAdminKitTests/AdminConsoleTests.swift` (`aSilosNodesAreListedAndDecidedFromTheConsole`).
