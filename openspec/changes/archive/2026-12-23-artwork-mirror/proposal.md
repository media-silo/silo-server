<!-- SPDX-License-Identifier: Apache-2.0 -->
<!-- Copyright (c) 2026 the media-silo project authors -->

# Artwork is served from the silo's own copy

## Why
A library on drives that spin down when idle kept a request for a poster or a thumbnail waiting
seconds while they spun up, for an image read in milliseconds once they had. Artwork is small
beside the media, so the silo keeps a full-size copy of all of it on its own disk and serves that.
A copy is named for what the library's file is, so it never answers for a file changed since. No
proposal document: the change adds no route and moves no contract.

## What Changes
- The artwork route serves the silo's copy of the library's file as it is now, made at the first
  request when there is none.
- A background pass, at start and every five minutes, copies what the libraries hold ahead of any
  request, and removes copies of files changed or gone, of containers no longer indexed and of
  libraries no longer served; an unavailable library keeps its copies.
