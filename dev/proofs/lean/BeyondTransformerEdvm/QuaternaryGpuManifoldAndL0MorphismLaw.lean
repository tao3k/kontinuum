import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Live GPU Quaternary State Manifold `Σ_c^(4)`,
Hybrid-SSM `<think>` Clean Turn-Boundary Compaction, `SGPT`/`SI-Plasticity`
GPU Tile Mounting, and Epoch-Fenced `L0` Epistemic Morphism Short-Circuit
(`dev/proofs/lean/BeyondTransformerEdvm/QuaternaryGpuManifoldAndL0MorphismLaw.lean`).

Covers four mechanized invariants (`QGM-1 .. QGM-4`) plus constructive
refutation of stale-epoch `L0` zombie short-circuiting via
`LeanPoo.Verification.AlgorithmicRefutation.refuteOptimization_disproves`.
Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.QuaternaryGpuManifoldAndL0MorphismLaw

open LeanPoo.Verification

/-! ## `QGM-1`: `SGPT` Gramian Zero-Fault Fast-Path & `DRed` Zero-Zombie Gate -/

/-- Exact `SGPT` dispatch mode mirrored by `mg_sgpt_gramian_outward_fault_gate`:
    `0` = certified `O(1)` SRAM fast-path (`0` KV page-fault workgroups),
    `1` = outward `Super32` interval scan with `DRed` liveness & `Zone-0` pin. -/
def sgptFaultDispatchMode (gramRes vMax deltaTol : Nat) : Nat :=
  if gramRes * vMax <= deltaTol then 0 else 1

/-- Per-page admission predicate executed inside `mg_sgpt_gramian_outward_fault_gate`. -/
def sgptPageAdmissible
    (isZone0 dredLive : Bool)
    (pageEpoch queryRectEpoch outCnt faultCap : Nat)
    (exceedsTau : Bool) : Bool :=
  dredLive && (pageEpoch == queryRectEpoch) && (isZone0 || exceedsTau) && (outCnt < faultCap)

/-- `QGM-1a`: Certified Cauchy-Schwarz Gramian residual launches `0` KV fault workgroups. -/
theorem sgpt_gramian_fastpath_zero_kv_faults
    (gramRes vMax deltaTol : Nat)
    (hCert : gramRes * vMax <= deltaTol) :
    sgptFaultDispatchMode gramRes vMax deltaTol = 0 := by
  unfold sgptFaultDispatchMode
  simp [hCert]

/-- `QGM-1b`: Any `DRed`-defeated page (`dredLive = false`) is NEVER admitted. -/
theorem sgpt_dred_zombie_never_admitted
    (isZone0 : Bool) (pageEpoch queryRectEpoch outCnt faultCap : Nat) (exceedsTau : Bool) :
    sgptPageAdmissible isZone0 false pageEpoch queryRectEpoch outCnt faultCap exceedsTau = false := by
  simp [sgptPageAdmissible]

/-- `QGM-1c`: Any page whose rectification epoch diverges from `queryRectEpoch` is NEVER admitted. -/
theorem sgpt_stale_epoch_never_admitted
    (isZone0 dredLive : Bool) (pageEpoch queryRectEpoch outCnt faultCap : Nat) (exceedsTau : Bool)
    (hNe : pageEpoch ≠ queryRectEpoch) :
    sgptPageAdmissible isZone0 dredLive pageEpoch queryRectEpoch outCnt faultCap exceedsTau = false := by
  unfold sgptPageAdmissible
  have hBeq : (pageEpoch == queryRectEpoch) = false := beq_false_of_ne hNe
  simp [hBeq]

/-- `QGM-1d`: A live `Zone-0` anchor at the current epoch within `faultCap` is ALWAYS retained. -/
theorem sgpt_zone0_live_always_admitted
    (epoch outCnt faultCap : Nat) (exceedsTau : Bool)
    (hCap : outCnt < faultCap) :
    sgptPageAdmissible true true epoch epoch outCnt faultCap exceedsTau = true := by
  unfold sgptPageAdmissible
  have hLt : decide (outCnt < faultCap) = true := decide_eq_true hCap
  simp [hLt]

/-! ## `QGM-2`: Cone-Isolated `SI-Plasticity` & Quiescent `LeanPoo` Commit Gate -/

/-- Exact fail-closed quiescent `SkillCartridge` commit gate mirroring
    `quaternary-quiescent-plasticity-commit-admissible?`. -/
def plasticityQuiescentCommitGate
    (quiescent ascentOk baseUntouched : Bool)
    (riskMnats tauCertMnats deltaNormSq trustRadiusSq closePendingMask fullOblMask : Nat) : Bool :=
  quiescent &&
  ascentOk &&
  baseUntouched &&
  (riskMnats <= tauCertMnats) &&
  (deltaNormSq <= trustRadiusSq) &&
  (closePendingMask == fullOblMask)

/-- `QGM-2a`: Non-quiescent execution epochs are strictly barred from mutating durable weights. -/
theorem plasticity_commit_rejects_non_quiescent
    (ascentOk baseUntouched : Bool)
    (risk tau dsq rsq cm fm : Nat) :
    plasticityQuiescentCommitGate false ascentOk baseUntouched risk tau dsq rsq cm fm = false := by
  simp [plasticityQuiescentCommitGate]

/-- `QGM-2b`: Any branch whose shared base weights were mutated is strictly barred from commit. -/
theorem plasticity_commit_requires_immutable_base
    (quiescent ascentOk : Bool)
    (risk tau dsq rsq cm fm : Nat) :
    plasticityQuiescentCommitGate quiescent ascentOk false risk tau dsq rsq cm fm = false := by
  simp [plasticityQuiescentCommitGate]

/-- `QGM-2c`: Risk exceeding `tauCertMnats` is strictly rejected (fail-closed). -/
theorem plasticity_commit_rejects_risk_excess
    (quiescent ascentOk baseUntouched : Bool)
    (risk tau dsq rsq cm fm : Nat)
    (hRisk : tau < risk) :
    plasticityQuiescentCommitGate quiescent ascentOk baseUntouched risk tau dsq rsq cm fm = false := by
  unfold plasticityQuiescentCommitGate
  have hLe : decide (risk <= tau) = false := decide_eq_false (Nat.not_le.mpr hRisk)
  simp [hLe]

/-- `QGM-2d`: Incomplete `LeanPoo` `closePending64` recertification mask is strictly rejected. -/
theorem plasticity_commit_rejects_incomplete_leanpoo_mask
    (quiescent ascentOk baseUntouched : Bool)
    (risk tau dsq rsq cm fm : Nat)
    (hMask : cm ≠ fm) :
    plasticityQuiescentCommitGate quiescent ascentOk baseUntouched risk tau dsq rsq cm fm = false := by
  unfold plasticityQuiescentCommitGate
  have hBeq : (cm == fm) = false := beq_false_of_ne hMask
  simp [hBeq]

/-! ## `QGM-3`: Hybrid-SSM `<think>` Clean Turn-Boundary Compaction Plan -/

/-- Packed Hybrid-SSM `<think>` compaction plan:
    - Returns `0` (fail-closed reject) if no `<think>` span exists, pre-`<think>` slot is invalid,
      or `thinkStart < unifiedFloor`.
    - Otherwise returns `1 + 2 * bodyLen`, encoding `(admitted = 1, replayedBody = bodyLen)`
      with structurally `reprefillPromptTokens = 0` and `retainedThinkTokens = 0`. -/
def cotTurnCompactionPlan
    (hasThinkSpan slotValid : Bool)
    (thinkStart unifiedFloor bodyLen : Nat) : Nat :=
  if hasThinkSpan && slotValid && (unifiedFloor <= thinkStart) then
    1 + 2 * bodyLen
  else
    0

/-- `QGM-3a`: Restoring below the unified irreversible floor (`SSE`/`tool`) is fail-closed rejected. -/
theorem cot_compaction_rejects_floor_violation
    (hasThinkSpan slotValid : Bool) (thinkStart unifiedFloor bodyLen : Nat)
    (hViol : thinkStart < unifiedFloor) :
    cotTurnCompactionPlan hasThinkSpan slotValid thinkStart unifiedFloor bodyLen = 0 := by
  unfold cotTurnCompactionPlan
  have hNotLe : ¬ (unifiedFloor <= thinkStart) := Nat.not_le.mpr hViol
  simp [hNotLe]

/-- `QGM-3b`: Missing or released pre-`<think>` GPU slot is fail-closed rejected. -/
theorem cot_compaction_rejects_invalid_slot
    (hasThinkSpan : Bool) (thinkStart unifiedFloor bodyLen : Nat) :
    cotTurnCompactionPlan hasThinkSpan false thinkStart unifiedFloor bodyLen = 0 := by
  simp [cotTurnCompactionPlan]

/-- `QGM-3c`: Valid pre-`<think>` slot above floor commits compaction with exact `bodyLen` replay
    and structurally `0` historical prompt re-prefill. -/
theorem cot_compaction_exact_body_replay
    (thinkStart unifiedFloor bodyLen : Nat)
    (hFloor : unifiedFloor <= thinkStart) :
    let p := cotTurnCompactionPlan true true thinkStart unifiedFloor bodyLen
    p % 2 = 1 ∧ p / 2 = bodyLen := by
  dsimp [cotTurnCompactionPlan]
  have hDec : decide (unifiedFloor <= thinkStart) = true := decide_eq_true hFloor
  simp [hDec]
  omega

/-! ## `QGM-4`: Dual-Epoch Fenced `L0` Epistemic Morphism Short-Circuit & Refutation -/

/-- Exact fail-closed `L0` short-circuit admissibility predicate:
    guarantees `0` GPU wakeups ONLY for deterministic, uncontaminated, zero-residual,
    low-risk certificates whose BOTH `DRed` and `SI-Plasticity` epochs are fresh. -/
def l0MorphismAdmissible
    (deterministicReq noStopOrBan notContaminated : Bool)
    (entryDredEpoch liveDredEpoch entryPlastEpoch livePlastEpoch residual riskMnats tauCertMnats : Nat) : Bool :=
  deterministicReq &&
  noStopOrBan &&
  notContaminated &&
  (liveDredEpoch <= entryDredEpoch) &&
  (livePlastEpoch <= entryPlastEpoch) &&
  (residual == 0) &&
  (riskMnats <= tauCertMnats)

/-- `QGM-4a`: A `DRed` retraction bump immediately invalidates older `L0` certificates. -/
theorem l0_morphism_stale_dred_rejected
    (det nsb nct : Bool) (ed ld ep lp res risk tau : Nat)
    (hStale : ed < ld) :
    l0MorphismAdmissible det nsb nct ed ld ep lp res risk tau = false := by
  unfold l0MorphismAdmissible
  have hLe : decide (ld <= ed) = false := decide_eq_false (Nat.not_le.mpr hStale)
  simp [hLe]

/-- `QGM-4b`: A quiescent `SI-Plasticity` commit bump immediately invalidates older `L0` entries. -/
theorem l0_morphism_stale_plasticity_rejected
    (det nsb nct : Bool) (ed ld ep lp res risk tau : Nat)
    (hStale : ep < lp) :
    l0MorphismAdmissible det nsb nct ed ld ep lp res risk tau = false := by
  unfold l0MorphismAdmissible
  have hLe : decide (lp <= ep) = false := decide_eq_false (Nat.not_le.mpr hStale)
  simp [hLe]

/-- `QGM-4c`: Non-zero self-check residual is strictly barred from `L0` short-circuiting. -/
theorem l0_morphism_nonzero_residual_rejected
    (det nsb nct : Bool) (ed ld ep lp res risk tau : Nat)
    (hRes : res ≠ 0) :
    l0MorphismAdmissible det nsb nct ed ld ep lp res risk tau = false := by
  unfold l0MorphismAdmissible
  have hBeq : (res == 0) = false := beq_false_of_ne hRes
  simp [hBeq]

/-- Constructive algorithmic refutation of a broken `L0` TLB that forgets to check
    `plasticityEpoch` after a `SkillCartridge` consolidation bump. -/
structure L0EpochAuditCase where
  entryDred  : Nat
  liveDred   : Nat
  entryPlast : Nat
  livePlast  : Nat
  deriving DecidableEq, Repr

def safeL0Admit (x : L0EpochAuditCase) : Bool :=
  l0MorphismAdmissible true true true x.entryDred x.liveDred x.entryPlast x.livePlast 0 0 105

def brokenUnfencedL0Admit (x : L0EpochAuditCase) : Bool :=
  l0MorphismAdmissible true true true x.entryDred x.liveDred x.livePlast x.livePlast 0 0 105

private def witnessStalePlasticityCase : L0EpochAuditCase :=
  { entryDred := 2, liveDred := 2, entryPlast := 1, livePlast := 2 }

theorem l0_morphism_stale_plasticity_zombie_refuted :
    ¬ (∀ x : L0EpochAuditCase,
        decide (brokenUnfencedL0Admit x = safeL0Admit x) = true) :=
  refuteOptimization_disproves
    [witnessStalePlasticityCase]
    safeL0Admit
    brokenUnfencedL0Admit
    (fun _ safe cand => decide (cand = safe))
    witnessStalePlasticityCase
    (by decide)

end BeyondTransformerEdvm.QuaternaryGpuManifoldAndL0MorphismLaw
