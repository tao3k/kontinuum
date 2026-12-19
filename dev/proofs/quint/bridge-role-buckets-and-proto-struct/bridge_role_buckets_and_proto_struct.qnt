// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Pure-Integer Quint State Machine for ADR-0149 (REQ-JPROTO-36..40):
//   Models dynamic POO protocol-bridge role-bucket composition, fail-closed
//   validation (reserved default bucket 0, duplicates, prefix overlap, path
//   cross-bucket conflicts), single-probe O(1) classification disjointness,
//   multi-hop parent immutability, <800L module split invariants, and
//   single-source define-proto-struct field-count parity.

module bridge_role_buckets_and_proto_struct {
  // Bucket IDs: 0 = reserved default ('protocol), 1 = handoff, 2 = quorum,
  // 3 = reconcile, 4..7 = dynamic child overlay buckets.
  pure val DEFAULT_BUCKET: int = 0
  pure val BASE_BUCKETS: Set[int] = Set(1, 2, 3)
  pure val CANDIDATE_BUCKETS: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7)

  // Abstract prefix classes: 1..7 are mutually prefix-free; 11 overlaps 1,
  // 22 overlaps 2, 0 denotes invalid empty prefix.
  pure val CANDIDATE_PREFIXES: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7, 11, 22)
  pure val CANDIDATE_PATHS: Set[int] = Set(10, 11, 12, 20, 21, 30, 31, 40, 41, 50, 60, 70)

  pure val LOC_CEILING: int = 800
  pure val CANONICAL_JSONS: int = 58

  pure def prefixesOverlap(a: int, b: int): bool =
    a == b or
    (a == 1 and b == 11) or (a == 11 and b == 1) or
    (a == 2 and b == 22) or (a == 22 and b == 2)

  // Parent prototype state (immutable after init)
  var parentBuckets: int -> int     // bucketId -> prefixClass
  var parentPathClass: int -> int   // pathId -> bucketId (0 = protocol)
  var parentRouteCount: int

  // Active composed child overlay state
  var childBuckets: int -> int
  var childPathClass: int -> int
  var childBucketCounts: int -> int
  var childPrimaryCount: int
  var childFallbackCount: int
  var childOverlayDepth: int

  // Rejection counters for adversarial probes
  var rejectedReserved: int
  var rejectedDuplicate: int
  var rejectedEmptyPrefix: int
  var rejectedOverlap: int
  var rejectedPathConflict: int

  // Single-source define-proto-struct field tracking (concurrency=12, mem=8, spec=25)
  var structFields: int
  var contractSlots: int
  var lowerArgs: int

  // Modular split budget tracking
  var indexLoc: int
  var protoLoc: int
  var maxResidencyLoc: int
  var maxServerLoc: int
  var manifestCallsInProto: int
  var manifestFilesOnDisk: int

  action init = all {
    parentBuckets' = Map(1 -> 1, 2 -> 2, 3 -> 3),
    parentPathClass' = Map(10 -> 1, 20 -> 2, 30 -> 3, 70 -> 0),
    parentRouteCount' = 19,
    childBuckets' = Map(1 -> 1, 2 -> 2, 3 -> 3),
    childPathClass' = Map(10 -> 1, 20 -> 2, 30 -> 3, 70 -> 0),
    childBucketCounts' = Map(1 -> 1, 2 -> 1, 3 -> 1),
    childPrimaryCount' = 3,
    childFallbackCount' = 1,
    childOverlayDepth' = 3,
    rejectedReserved' = 0,
    rejectedDuplicate' = 0,
    rejectedEmptyPrefix' = 0,
    rejectedOverlap' = 0,
    rejectedPathConflict' = 0,
    structFields' = 45,
    contractSlots' = 45,
    lowerArgs' = 45,
    indexLoc' = 730,
    protoLoc' = 637,
    maxResidencyLoc' = 764,
    maxServerLoc' = 797,
    manifestCallsInProto' = 16,
    manifestFilesOnDisk' = 16,
  }

  action unchangedMeta = all {
    parentBuckets' = parentBuckets,
    parentPathClass' = parentPathClass,
    parentRouteCount' = parentRouteCount,
    structFields' = structFields,
    contractSlots' = contractSlots,
    lowerArgs' = lowerArgs,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    maxResidencyLoc' = maxResidencyLoc,
    maxServerLoc' = maxServerLoc,
    manifestCallsInProto' = manifestCallsInProto,
    manifestFilesOnDisk' = manifestFilesOnDisk,
  }

  action unchangedChild = all {
    childBuckets' = childBuckets,
    childPathClass' = childPathClass,
    childBucketCounts' = childBucketCounts,
    childPrimaryCount' = childPrimaryCount,
    childFallbackCount' = childFallbackCount,
    childOverlayDepth' = childOverlayDepth,
  }

  // Attempt to register a new child overlay role bucket (fail-closed)
  action extendBucket(bid: int, pfx: int): bool = all {
    unchangedMeta,
    if (bid == DEFAULT_BUCKET) all {
      unchangedChild,
      rejectedReserved' = rejectedReserved + 1,
      rejectedDuplicate' = rejectedDuplicate,
      rejectedEmptyPrefix' = rejectedEmptyPrefix,
      rejectedOverlap' = rejectedOverlap,
      rejectedPathConflict' = rejectedPathConflict,
    } else if (pfx == 0) all {
      unchangedChild,
      rejectedReserved' = rejectedReserved,
      rejectedDuplicate' = rejectedDuplicate,
      rejectedEmptyPrefix' = rejectedEmptyPrefix + 1,
      rejectedOverlap' = rejectedOverlap,
      rejectedPathConflict' = rejectedPathConflict,
    } else if (bid.in(childBuckets.keys())) all {
      unchangedChild,
      rejectedReserved' = rejectedReserved,
      rejectedDuplicate' = rejectedDuplicate + 1,
      rejectedEmptyPrefix' = rejectedEmptyPrefix,
      rejectedOverlap' = rejectedOverlap,
      rejectedPathConflict' = rejectedPathConflict,
    } else if (childBuckets.keys().exists(k => prefixesOverlap(childBuckets.get(k), pfx))) all {
      unchangedChild,
      rejectedReserved' = rejectedReserved,
      rejectedDuplicate' = rejectedDuplicate,
      rejectedEmptyPrefix' = rejectedEmptyPrefix,
      rejectedOverlap' = rejectedOverlap + 1,
      rejectedPathConflict' = rejectedPathConflict,
    } else all {
      childBuckets' = childBuckets.put(bid, pfx),
      childPathClass' = childPathClass,
      childBucketCounts' = childBucketCounts.put(bid, 0),
      childPrimaryCount' = childPrimaryCount,
      childFallbackCount' = childFallbackCount,
      childOverlayDepth' = childOverlayDepth + 1,
      rejectedReserved' = rejectedReserved,
      rejectedDuplicate' = rejectedDuplicate,
      rejectedEmptyPrefix' = rejectedEmptyPrefix,
      rejectedOverlap' = rejectedOverlap,
      rejectedPathConflict' = rejectedPathConflict,
    }
  }

  // Attempt to insert a route path into a declared bucket (or default 0)
  action addRoute(path: int, bid: int, isPrimary: bool): bool = all {
    unchangedMeta,
    bid == DEFAULT_BUCKET or bid.in(childBuckets.keys()),
    if (path.in(childPathClass.keys())) (
      if (childPathClass.get(path) != bid) all {
        unchangedChild,
        rejectedReserved' = rejectedReserved,
        rejectedDuplicate' = rejectedDuplicate,
        rejectedEmptyPrefix' = rejectedEmptyPrefix,
        rejectedOverlap' = rejectedOverlap,
        rejectedPathConflict' = rejectedPathConflict + 1,
      } else all {
        // Idempotent re-registration on identical bucket (e.g. GET+POST same path)
        childBuckets' = childBuckets,
        childPathClass' = childPathClass,
        childBucketCounts' =
          if (bid == DEFAULT_BUCKET) childBucketCounts
          else childBucketCounts.put(bid, childBucketCounts.get(bid) + 1),
        childPrimaryCount' = if (isPrimary) childPrimaryCount + 1 else childPrimaryCount,
        childFallbackCount' = if (isPrimary) childFallbackCount else childFallbackCount + 1,
        childOverlayDepth' = childOverlayDepth,
        rejectedReserved' = rejectedReserved,
        rejectedDuplicate' = rejectedDuplicate,
        rejectedEmptyPrefix' = rejectedEmptyPrefix,
        rejectedOverlap' = rejectedOverlap,
        rejectedPathConflict' = rejectedPathConflict,
      }
    ) else all {
      childBuckets' = childBuckets,
      childPathClass' = childPathClass.put(path, bid),
      childBucketCounts' =
        if (bid == DEFAULT_BUCKET) childBucketCounts
        else childBucketCounts.put(bid, childBucketCounts.get(bid) + 1),
      childPrimaryCount' = if (isPrimary) childPrimaryCount + 1 else childPrimaryCount,
      childFallbackCount' = if (isPrimary) childFallbackCount else childFallbackCount + 1,
      childOverlayDepth' = childOverlayDepth,
      rejectedReserved' = rejectedReserved,
      rejectedDuplicate' = rejectedDuplicate,
      rejectedEmptyPrefix' = rejectedEmptyPrefix,
      rejectedOverlap' = rejectedOverlap,
      rejectedPathConflict' = rejectedPathConflict,
    }
  }

  // Single-source define-proto-struct adds a field simultaneously to all 3 projections
  action addProtoStructField = all {
    parentBuckets' = parentBuckets,
    parentPathClass' = parentPathClass,
    parentRouteCount' = parentRouteCount,
    unchangedChild,
    rejectedReserved' = rejectedReserved,
    rejectedDuplicate' = rejectedDuplicate,
    rejectedEmptyPrefix' = rejectedEmptyPrefix,
    rejectedOverlap' = rejectedOverlap,
    rejectedPathConflict' = rejectedPathConflict,
    structFields' = if (structFields < 128) structFields + 1 else structFields,
    contractSlots' = if (structFields < 128) contractSlots + 1 else contractSlots,
    lowerArgs' = if (structFields < 128) lowerArgs + 1 else lowerArgs,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    maxResidencyLoc' = maxResidencyLoc,
    maxServerLoc' = maxServerLoc,
    manifestCallsInProto' = manifestCallsInProto,
    manifestFilesOnDisk' = manifestFilesOnDisk,
  }

  action step = any {
    nondet bid = CANDIDATE_BUCKETS.oneOf()
    nondet pfx = CANDIDATE_PREFIXES.oneOf()
    extendBucket(bid, pfx),
    nondet path = CANDIDATE_PATHS.oneOf()
    nondet bid = CANDIDATE_BUCKETS.oneOf()
    nondet isPrim = Set(true, false).oneOf()
    addRoute(path, bid, isPrim),
    addProtoStructField,
  }

  // ── 10 Safety Invariants ──

  val invReservedNeverDeclared: bool =
    not(DEFAULT_BUCKET.in(childBuckets.keys()))

  val invNonEmptyPrefixes: bool =
    childBuckets.keys().forall(k => childBuckets.get(k) != 0)

  val invMutuallyPrefixFree: bool =
    childBuckets.keys().forall(a =>
      childBuckets.keys().forall(b =>
        a != b implies not(prefixesOverlap(childBuckets.get(a), childBuckets.get(b)))
      )
    )

  val invParentBucketsImmutable: bool =
    parentBuckets == Map(1 -> 1, 2 -> 2, 3 -> 3) and
    parentPathClass == Map(10 -> 1, 20 -> 2, 30 -> 3, 70 -> 0) and
    parentRouteCount == 19

  val invChildExtendsParentLosslessly: bool =
    parentBuckets.keys().forall(k =>
      k.in(childBuckets.keys()) and childBuckets.get(k) == parentBuckets.get(k)
    ) and
    parentPathClass.keys().forall(p =>
      p.in(childPathClass.keys()) and childPathClass.get(p) == parentPathClass.get(p)
    )

  val invSingleProbeDisjointness: bool =
    childPathClass.keys().forall(p =>
      CANDIDATE_BUCKETS.filter(b => childPathClass.get(p) == b).size() == 1
    )

  val invPathClassesWellFormed: bool =
    childPathClass.keys().forall(p =>
      childPathClass.get(p) == DEFAULT_BUCKET or
      childPathClass.get(p).in(childBuckets.keys())
    )

  val invBucketCountKeysMatch: bool =
    childBucketCounts.keys() == childBuckets.keys() and
    childBucketCounts.keys().forall(k => childBucketCounts.get(k) >= 0) and
    childBucketCounts.keys().fold(0, (acc, k) => acc + childBucketCounts.get(k))
      <= childPrimaryCount + childFallbackCount

  val invProtoStructZeroDrift: bool =
    structFields == contractSlots and contractSlots == lowerArgs and structFields >= 45

  val invModularityAndManifestScanParity: bool =
    indexLoc < LOC_CEILING and
    protoLoc < LOC_CEILING and
    maxResidencyLoc < LOC_CEILING and
    maxServerLoc < LOC_CEILING and
    manifestCallsInProto == manifestFilesOnDisk and
    childOverlayDepth >= 3 and
    rejectedReserved >= 0 and rejectedDuplicate >= 0 and
    rejectedEmptyPrefix >= 0 and rejectedOverlap >= 0 and
    rejectedPathConflict >= 0

  val invAll: bool = all {
    invReservedNeverDeclared,
    invNonEmptyPrefixes,
    invMutuallyPrefixFree,
    invParentBucketsImmutable,
    invChildExtendsParentLosslessly,
    invSingleProbeDisjointness,
    invPathClassesWellFormed,
    invBucketCountKeysMatch,
    invProtoStructZeroDrift,
    invModularityAndManifestScanParity,
  }
}
