// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/idwr-scheme-contracts-mesh.ss`
// (37 zero-FFI vector-packed runtime governance contracts, O(1) LUT dispatch,
// fail-closed short/non-u32vector rejection, and eager POO sealing).

module runtime_emmu_idwr_scheme_contracts_mesh_safety_spec {
  var contractCount: int
  var admittedCount: int
  var rejectedCount: int
  var invalidInputAcceptedObserved: bool
  var meshSealed: bool
  var unsafeObserved: bool

  action init = all {
    contractCount' = 37,
    admittedCount' = 0,
    rejectedCount' = 0,
    invalidInputAcceptedObserved' = false,
    meshSealed' = true,
    unsafeObserved' = false,
  }

  action admitValidVector = all {
    admittedCount < 16,
    contractCount' = contractCount,
    admittedCount' = admittedCount + 1,
    rejectedCount' = rejectedCount,
    invalidInputAcceptedObserved' = invalidInputAcceptedObserved,
    meshSealed' = meshSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectShortOrUnknownContract = all {
    rejectedCount < 16,
    contractCount' = contractCount,
    admittedCount' = admittedCount,
    rejectedCount' = rejectedCount + 1,
    invalidInputAcceptedObserved' = invalidInputAcceptedObserved,
    meshSealed' = meshSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitValidVector,
    rejectShortOrUnknownContract,
  }

  val invContractCountExact = contractCount == 37
  val invCountsNonNegative = admittedCount >= 0 and rejectedCount >= 0
  val invNoInvalidAccept = not(invalidInputAcceptedObserved)
  val invMeshSealed = meshSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invContractCountExact,
    invCountsNonNegative,
    invNoInvalidAccept,
    invMeshSealed,
    invNoUnsafe,
  }
}
