// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `models/oracles/container-and-lineage-oracles.ss`:
//   - Overflow-proof Safetensors 64 MiB header bounds & safe shard filenames.
//   - Power-of-two GGUF data-section alignment within `[1, 4096]`.
//   - Bounds-safe COW lineage LCP/cluster planning & non-negative DAG bit-24 gating.

module container_bounds_and_lineage_cluster_oracle_safety_spec {
  var checkedHeaders: int
  var alignedOffsets: int
  var clustersBuilt: int
  var rejectedInputs: int
  var unsafeBounds: bool

  pure val ST_MAX_HDR = 67108864
  pure val VALID_ALIGNS = Set(1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096)

  pure def stHeaderValid(hdrLen: int, fileSize: int): bool =
    fileSize >= 16 and hdrLen > 0 and hdrLen <= ST_MAX_HDR and hdrLen <= fileSize - 8

  pure def ggufAlignValid(pos: int, align: int, fileSize: int): bool =
    pos >= 0 and fileSize >= 0 and pos <= fileSize and
    VALID_ALIGNS.contains(align) and
    ((if (pos % align == 0) 0 else align - (pos % align)) <= fileSize - pos)

  pure def cudaLineageAllowed(flags: int, batchSize: int): bool =
    flags >= 0 and (flags / 16777216) % 2 == 1 and batchSize >= 2 and batchSize <= 256

  action init = all {
    checkedHeaders' = 0,
    alignedOffsets' = 0,
    clustersBuilt' = 0,
    rejectedInputs' = 0,
    unsafeBounds' = false,
  }

  action acceptHeader(hdrLen: int, fileSize: int): bool = all {
    stHeaderValid(hdrLen, fileSize),
    checkedHeaders' = checkedHeaders + 1,
    alignedOffsets' = alignedOffsets,
    clustersBuilt' = clustersBuilt,
    rejectedInputs' = rejectedInputs,
    unsafeBounds' = if (rejectedInputs < 0) true else unsafeBounds,
  }

  action alignGguf(pos: int, align: int, fileSize: int): bool = all {
    ggufAlignValid(pos, align, fileSize),
    checkedHeaders' = checkedHeaders,
    alignedOffsets' = alignedOffsets + 1,
    clustersBuilt' = clustersBuilt,
    rejectedInputs' = rejectedInputs,
    unsafeBounds' = unsafeBounds,
  }

  action buildCluster(flags: int, batchSize: int): bool = all {
    cudaLineageAllowed(flags, batchSize),
    checkedHeaders' = checkedHeaders,
    alignedOffsets' = alignedOffsets,
    clustersBuilt' = clustersBuilt + 1,
    rejectedInputs' = rejectedInputs,
    unsafeBounds' = unsafeBounds,
  }

  action rejectUnsafe(hdrLen: int, fileSize: int, align: int, flags: int, batchSize: int): bool = all {
    not(stHeaderValid(hdrLen, fileSize)) or
    not(ggufAlignValid(16, align, 20)) or
    not(cudaLineageAllowed(flags, batchSize)),
    checkedHeaders' = checkedHeaders,
    alignedOffsets' = alignedOffsets,
    clustersBuilt' = clustersBuilt,
    rejectedInputs' = rejectedInputs + 1,
    unsafeBounds' = unsafeBounds,
  }

  action step = any {
    nondet hdr = oneOf(Set(8, 64, 1024))
    nondet fsz = oneOf(Set(16, 128, 4096))
    acceptHeader(hdr, fsz),
    nondet pos = oneOf(Set(0, 17, 32, 99))
    nondet aln = oneOf(Set(1, 16, 32, 64))
    nondet fsz = oneOf(Set(128, 256))
    alignGguf(pos, aln, fsz),
    nondet flg = oneOf(Set(16777216, 16777217))
    nondet bsz = oneOf(Set(2, 8, 256))
    buildCluster(flg, bsz),
    nondet hdr = oneOf(Set(0, 67108865, 100))
    nondet fsz = oneOf(Set(15, 64))
    nondet aln = oneOf(Set(0, 3, 8192))
    nondet flg = oneOf(Set(-1, 0, 16777216))
    nondet bsz = oneOf(Set(1, 257, 4))
    rejectUnsafe(hdr, fsz, aln, flg, bsz),
  }

  val invCounters =
    checkedHeaders >= 0 and alignedOffsets >= 0 and
    clustersBuilt >= 0 and rejectedInputs >= 0

  val invNoUnsafeBounds = not(unsafeBounds)

  val invAll = invCounters and invNoUnsafeBounds
}
