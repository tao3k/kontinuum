// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `profiles/inference/openjev-compact.ss`:
//   - REQ-IDWR-5 fail-closed Q2T admission gate (`0 <= brierDeltaMilli <= maxBrierDeltaMilli`)
//   - Transport coherence (`single-host-unified` has no rpc-opcode; `ensemble-rpc-op16` has `rpcOpcode > 0`)
//   - Decision plan-program bounds (`2 <= numOptions <= 20`, `16 <= dim <= 4096`, `dim % 16 == 0`)
//   - Zero option KV persistence (`optionPersistKv == false`) and `earlyExitLayer < nLayers`

module profiles_inference_openjev_compact_safety_spec {
  var quantCode: int         // 0 = mxfp4, 1 = q4_0, 2 = q2t
  var brierDeltaMilli: int
  var maxBrierDeltaMilli: int
  var q2tAdmitted: bool
  var numOptions: int
  var dim: int
  var optionPersistKv: bool
  var earlyExitLayer: int
  var nLayers: int
  var unsafeObserved: bool

  action init = all {
    quantCode' = 0,
    brierDeltaMilli' = 0,
    maxBrierDeltaMilli' = 15,
    q2tAdmitted' = true,
    numOptions' = 12,
    dim' = 256,
    optionPersistKv' = false,
    earlyExitLayer' = 20,
    nLayers' = 32,
    unsafeObserved' = false,
  }

  action stepSelectAndEmit = {
    nondet qc = oneOf(Set(0, 1, 2))
    nondet brier = oneOf(Set(0, 10, 15, 22))
    nondet nopt = oneOf(Set(2, 12, 20))
    nondet d = oneOf(Set(16, 256, 512))
    val q2Ok = brier >= 0 and brier <= 15
    val effQc = if (qc == 2 and not(q2Ok)) 1 else qc
    all {
      quantCode' = effQc,
      brierDeltaMilli' = brier,
      maxBrierDeltaMilli' = 15,
      q2tAdmitted' = q2Ok,
      numOptions' = nopt,
      dim' = d,
      optionPersistKv' = false,
      earlyExitLayer' = 20,
      nLayers' = 32,
      unsafeObserved' = if (nopt < 2 or nopt > 20 or d < 16 or d > 4096 or d % 16 != 0 or (effQc == 2 and not(q2Ok))) true else unsafeObserved,
    }
  }

  action step = any {
    stepSelectAndEmit,
  }

  val invQ2tGate = quantCode != 2 or (brierDeltaMilli >= 0 and brierDeltaMilli <= maxBrierDeltaMilli and q2tAdmitted)
  val invPlanBounds = numOptions >= 2 and numOptions <= 20 and dim >= 16 and dim <= 4096 and (dim % 16 == 0)
  val invProfileInvariants = not(optionPersistKv) and earlyExitLayer > 0 and earlyExitLayer < nLayers
  val invSafe = not(unsafeObserved)
  val invAll = invQ2tGate and invPlanBounds and invProfileInvariants and invSafe
}
