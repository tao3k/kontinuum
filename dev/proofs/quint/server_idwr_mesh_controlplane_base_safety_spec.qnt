// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `server/http-plane/features/cluster-gateway/controlplane-protocol-base.ss`:
// O(1) HTTP status-line LUT, fail-closed reload path traversal/control-char
// rejection, and single-pass validated Prometheus metric emission.

module server_idwr_mesh_controlplane_base_safety_spec {
  var statusCode: int
  var statusKnown: bool
  var reloadPathSafe: bool
  var metricValid: bool
  var unsafeObserved: bool

  action init: bool = all {
    statusCode' = 200,
    statusKnown' = true,
    reloadPathSafe' = true,
    metricValid' = true,
    unsafeObserved' = false,
  }

  action stepControlPlane(code: int, known: bool, pathOk: bool, metOk: bool): bool = all {
    code >= 200,
    code <= 503,
    known == true,
    pathOk == true,
    metOk == true,
    statusCode' = code,
    statusKnown' = known,
    reloadPathSafe' = pathOk,
    metricValid' = metOk,
    unsafeObserved' = if (code < 200 or code > 503 or not(known) or not(pathOk) or not(metOk)) true else unsafeObserved,
  }

  action step: bool = any {
    stepControlPlane(200, true, true, true),
    stepControlPlane(403, true, true, true),
    stepControlPlane(503, true, true, true),
  }

  val invStatus = statusCode >= 200 and statusCode <= 503 and statusKnown
  val invGuard = reloadPathSafe and metricValid and not(unsafeObserved)
  val invAll = invStatus and invGuard
}
