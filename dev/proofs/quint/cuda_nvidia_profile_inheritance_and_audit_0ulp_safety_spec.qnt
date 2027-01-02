// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for NVIDIA CUDA SM89/SM90 POO profile inheritance,
// hardware descriptor invariants, and Audit0ULP overlay safety
// (`profiles/platforms/cuda-nvidia.ss`).

module cuda_nvidia_profile_inheritance_and_audit_0ulp_safety_spec {
  var smCode : int
  var ramMib : int
  var sramBytes : int
  var ssmRingMib : int
  var ssmPoolMib : int
  var audit0UlpOverlay : bool
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    (smCode == 89 or smCode == 90) and
    ramMib >= 24576 and
    sramBytes == 49152 and
    ssmRingMib >= 0 and
    ssmRingMib <= ssmPoolMib

  action init = all {
    smCode' = 89,
    ramMib' = 24576,
    sramBytes' = 49152,
    ssmRingMib' = 512,
    ssmPoolMib' = 3072,
    audit0UlpOverlay' = false,
    unsafeObserved' = false,
  }

  action cudaProfileStep = {
    nondet sm = oneOf(Set(89, 90))
    nondet ov = oneOf(Set(false, true))
    val ram = if (sm == 89) 24576 else 81920
    val pool = if (sm == 89) 3072 else 16384
    val ring = if (sm == 89) 512 else 2048
    all {
      smCode' = sm,
      ramMib' = ram,
      sramBytes' = 49152,
      ssmRingMib' = ring,
      ssmPoolMib' = pool,
      audit0UlpOverlay' = ov,
      unsafeObserved' = if ((sm != 89 and sm != 90) or ram < 24576 or ring > pool) true else unsafeObserved,
    }
  }

  action step = cudaProfileStep
}
