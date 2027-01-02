/-
  Dyadic AMX Router Projection Alignment and Batched Certified Super32
  Pre-Submit Envelope-Sync Epoch Conservation Laws.

  Models two hardware-invariant, model-blind runtime properties:
    1. Dyadic batch-class invariance of AMX router projection admission (B >= 5),
       eliminating b-cls=8 tape-cache poisoning between B=5..7 and B=8 while
       keeping narrow batches B <= 4 on the zero-overhead scalar/B1 path.
    2. Batched Certified Super32 short-context pre-submit envelope-sync gating
       (B >= 2 && pos0 + B < 1024 -> zero synchronous pipeline drains) paired
       with strict epoch conservation (stale epochs are never stamped valid
       while skipped, guaranteeing a clean full rebuild once pos0 + B >= 1024).
-/

namespace ShannonEntropyBpat.DyadicRouterAndBatchedSuper32EnvSyncLaw

/-! ### Section 1: Dyadic Batch-Class Alignment for AMX Router Projection -/

def dyadicBatchClass (B : Nat) : Nat :=
  if B ≤ 1 then 1
  else if B ≤ 2 then 2
  else if B ≤ 4 then 4
  else if B ≤ 8 then 8
  else if B ≤ 16 then 16
  else if B ≤ 32 then 32
  else B

def routerProjAmxAdmissible (B H : Nat) : Bool :=
  (B ≥ 5) && (H > 0) && (H % 32 == 0)

theorem dyadic_ge5_iff (B : Nat) :
    (B ≥ 5) ↔ (dyadicBatchClass B ≥ 8) := by
  unfold dyadicBatchClass
  by_cases h1 : B ≤ 1
  · simp [h1]; omega
  · by_cases h2 : B ≤ 2
    · simp [h1, h2]; omega
    · by_cases h4 : B ≤ 4
      · simp [h1, h2, h4]; omega
      · by_cases h8 : B ≤ 8
        · simp [h1, h2, h4, h8]; omega
        · by_cases h16 : B ≤ 16
          · simp [h1, h2, h4, h8, h16]; omega
          · by_cases h32 : B ≤ 32
            · simp [h1, h2, h4, h8, h16, h32]; omega
            · simp [h1, h2, h4, h8, h16, h32]; omega

theorem router_proj_amx_dyadic_class_invariant (B1 B2 H : Nat)
    (hcls : dyadicBatchClass B1 = dyadicBatchClass B2) :
    routerProjAmxAdmissible B1 H = routerProjAmxAdmissible B2 H := by
  unfold routerProjAmxAdmissible
  have hiff : (B1 ≥ 5) ↔ (B2 ≥ 5) := by
    rw [dyadic_ge5_iff B1, dyadic_ge5_iff B2, hcls]
  by_cases h1 : B1 ≥ 5
  · have h2 : B2 ≥ 5 := hiff.mp h1
    simp [h1, h2]
  · have h2 : ¬(B2 ≥ 5) := fun h => h1 (hiff.mpr h)
    simp [h1, h2]

theorem router_proj_amx_excludes_narrow_batches (B H : Nat) (hB : B ≤ 4) :
    routerProjAmxAdmissible B H = false := by
  unfold routerProjAmxAdmissible
  have : ¬(B ≥ 5) := by omega
  simp [this]

theorem router_proj_amx_admits_full_bcls8 (B H : Nat)
    (hlo : 5 ≤ B) (hH : H > 0) (hm : H % 32 = 0) :
    routerProjAmxAdmissible B H = true := by
  unfold routerProjAmxAdmissible
  simp [hlo, hH, hm]

theorem router_proj_amx_rejects_unaligned_h (B H : Nat) (hm : H % 32 ≠ 0) :
    routerProjAmxAdmissible B H = false := by
  unfold routerProjAmxAdmissible
  simp [hm]

theorem router_proj_amx_rejects_zero_h (B : Nat) :
    routerProjAmxAdmissible B 0 = false := by
  unfold routerProjAmxAdmissible
  simp

/-! ### Section 2: Batched Certified Super32 Pre-Submit Env-Sync & Epoch Conservation -/

def batchedSuper32SeqAdmissible (B pos0 sinkBlocks localBlocks : Nat) : Bool :=
  let histBlks := pos0 / 32
  let minBlks := sinkBlocks + localBlocks + 2
  if B ≤ 1 then
    histBlks > minBlks
  else
    (pos0 + B ≥ 1024) && (histBlks > minBlks)

def batchedEnvSyncAdmissible
    (usesEnv : Bool) (nl histEnd B pos0 sinkBlocks localBlocks : Nat)
    (envPolicyOk : Bool) : Bool :=
  usesEnv && (nl > 0) && (histEnd > 0) && envPolicyOk &&
  batchedSuper32SeqAdmissible B pos0 sinkBlocks localBlocks

theorem batched_env_sync_blocks_short_batched_drain
    (usesEnv envPolicyOk : Bool) (nl histEnd B pos0 sinkBlocks localBlocks : Nat)
    (hB : B ≥ 2) (hshort : pos0 + B < 1024) :
    batchedEnvSyncAdmissible usesEnv nl histEnd B pos0 sinkBlocks localBlocks envPolicyOk = false := by
  unfold batchedEnvSyncAdmissible batchedSuper32SeqAdmissible
  have h1 : ¬(B ≤ 1) := by omega
  have h2 : ¬(pos0 + B ≥ 1024) := by omega
  simp [h1, h2]

theorem batched_env_sync_preserves_b1_linear
    (nl histEnd pos0 sinkBlocks localBlocks : Nat)
    (hnl : nl > 0) (hhe : histEnd > 0)
    (hblks : pos0 / 32 > sinkBlocks + localBlocks + 2) :
    batchedEnvSyncAdmissible true nl histEnd 1 pos0 sinkBlocks localBlocks true = true := by
  unfold batchedEnvSyncAdmissible batchedSuper32SeqAdmissible
  simp [hnl, hhe, hblks]

theorem batched_env_sync_admits_long_batched
    (nl histEnd B pos0 sinkBlocks localBlocks : Nat)
    (hnl : nl > 0) (hhe : histEnd > 0)
    (hB : B ≥ 2) (hlong : pos0 + B ≥ 1024)
    (hblks : pos0 / 32 > sinkBlocks + localBlocks + 2) :
    batchedEnvSyncAdmissible true nl histEnd B pos0 sinkBlocks localBlocks true = true := by
  unfold batchedEnvSyncAdmissible batchedSuper32SeqAdmissible
  have h1 : ¬(B ≤ 1) := by omega
  simp [hnl, hhe, h1, hlong, hblks]

theorem batched_env_sync_fail_closed_disabled
    (nl histEnd B pos0 sinkBlocks localBlocks : Nat) (envPolicyOk : Bool) :
    batchedEnvSyncAdmissible false nl histEnd B pos0 sinkBlocks localBlocks envPolicyOk = false := by
  unfold batchedEnvSyncAdmissible
  simp

theorem batched_env_sync_fail_closed_zero_layers
    (usesEnv envPolicyOk : Bool) (histEnd B pos0 sinkBlocks localBlocks : Nat) :
    batchedEnvSyncAdmissible usesEnv 0 histEnd B pos0 sinkBlocks localBlocks envPolicyOk = false := by
  unfold batchedEnvSyncAdmissible
  simp

structure EnvEpochState where
  indexedKV : Nat
  envEp : Nat
  envCep : Nat
  envPep : Nat
  deriving DecidableEq

def stepEnvEpochOnSkip (st : EnvEpochState) : EnvEpochState := st

theorem epoch_mismatch_preserved_across_skip
    (st : EnvEpochState) (curEp curCep curPep : Nat)
    (hmis : st.envEp ≠ curEp ∨ st.envCep ≠ curCep ∨ st.envPep ≠ curPep) :
    let st' := stepEnvEpochOnSkip st
    st'.envEp ≠ curEp ∨ st'.envCep ≠ curCep ∨ st'.envPep ≠ curPep := by
  exact hmis

theorem indexed_kv_preserved_across_skip (st : EnvEpochState) :
    (stepEnvEpochOnSkip st).indexedKV = st.indexedKV := rfl

end ShannonEntropyBpat.DyadicRouterAndBatchedSuper32EnvSyncLaw
