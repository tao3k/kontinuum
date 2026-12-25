// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `compiler/extension-registry/types.ss`:
//   - Closed O(1) device capability codes `{1=amx, 2=metal, 3=cuda}`
//   - Valid batch interval `1 <= minBatch <= batchSize <= maxBatch`
//   - Single-pass O(N) unique `ext-id` indexing (`uniqueExtIds == manifestCount`)
//   - Deterministic-mode & Quint-verified fail-closed admissibility gate

module compiler_extension_registry_types_safety_spec {
  var manifestCount: int
  var uniqueExtIds: int
  var deviceCode: int       // 1 = amx, 2 = metal, 3 = cuda
  var minBatch: int
  var maxBatch: int
  var batchSize: int
  var detRequired: bool
  var detSupported: bool
  var quintVerified: bool
  var admitted: bool
  var unsafeObserved: bool

  action init = all {
    manifestCount' = 2,
    uniqueExtIds' = 2,
    deviceCode' = 1,
    minBatch' = 1,
    maxBatch' = 8,
    batchSize' = 4,
    detRequired' = false,
    detSupported' = true,
    quintVerified' = true,
    admitted' = true,
    unsafeObserved' = false,
  }

  action stepSelectRegime = {
    nondet mc = oneOf(Set(2, 3, 4))
    nondet dev = oneOf(Set(1, 2, 3))
    nondet b = oneOf(Set(1, 4, 8))
    nondet detReq = oneOf(Set(false, true))
    nondet detSup = oneOf(Set(false, true))
    nondet qv = oneOf(Set(false, true))
    val adm = qv and (b >= 1 and b <= 8) and (not(detReq) or detSup)
    all {
      manifestCount' = mc,
      uniqueExtIds' = mc,
      deviceCode' = dev,
      minBatch' = 1,
      maxBatch' = 8,
      batchSize' = b,
      detRequired' = detReq,
      detSupported' = detSup,
      quintVerified' = qv,
      admitted' = adm,
      unsafeObserved' = if (dev < 1 or dev > 3 or mc <= 0 or (adm and (not(qv) or (detReq and not(detSup))))) true else unsafeObserved,
    }
  }

  action step = any {
    stepSelectRegime,
  }

  val invDeviceClosed = deviceCode >= 1 and deviceCode <= 3
  val invUniqueIds = uniqueExtIds == manifestCount and manifestCount > 0
  val invBatchBounds = minBatch >= 1 and minBatch <= maxBatch and batchSize >= minBatch and batchSize <= maxBatch
  val invAdmissibleGate = not(admitted) or (quintVerified and (not(detRequired) or detSupported))
  val invSafe = not(unsafeObserved)
  val invAll = invDeviceClosed and invUniqueIds and invBatchBounds and invAdmissibleGate and invSafe
}
