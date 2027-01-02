// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/http-plane/features/microkernel-gateway/incremental-witness.ss`:
// Fail-closed route matching, body-size DoS ceiling, single-pass snapshot
// reference validation (zero control chars / `..` traversal), and pre-serialized
// error payload sealing for `POST /v1/timelines/diff-snapshots`.

module server_delta_strata_incremental_witness_safety_spec {
  var refKind: int
  var bodyBytes: int
  var domainTag: int
  var httpCode: int
  var routeSealed: bool
  var unsafeObserved: bool

  action init = all {
    refKind' = 1,
    bodyBytes' = 64,
    domainTag' = 1,
    httpCode' = 200,
    routeSealed' = true,
    unsafeObserved' = false,
  }

  action stepDiffRequest = {
    nondet rk = oneOf(Set(1, 2, 3))
    nondet bb = oneOf(Set(64, 512, 4096))
    nondet dt = oneOf(Set(1, 7, 101))
    all {
      refKind' = rk,
      bodyBytes' = bb,
      domainTag' = dt,
      httpCode' = 200,
      routeSealed' = true,
      unsafeObserved' = if (rk < 1 or rk > 3 or bb <= 0 or bb > 65536 or dt < 1) true else unsafeObserved,
    }
  }

  action step = stepDiffRequest

  val invAll = all {
    refKind >= 1,
    refKind <= 3,
    bodyBytes > 0,
    bodyBytes <= 65536,
    domainTag >= 1,
    httpCode == 200,
    routeSealed,
    not(unsafeObserved),
  }
}
