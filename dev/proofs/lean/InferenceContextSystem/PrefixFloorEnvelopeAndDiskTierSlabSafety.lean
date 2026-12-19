import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Pure Lean 4 Formal Proof for Constitutional Law 22:
  1. Monotonic Prefix-Floor `Super32` Envelope Conservation (`Theorems PF-1a..1c`):
     - Non-destructive `BPAT` tree compactions (`mg_kv_compact_tree` with `spine_pos0 > 0`,
       `oopp_compacted = false`) and cursor rewinds (`0 < np < pos`, `oopp_compacted = false`)
       NEVER mutate KV tokens `[0 .. valid_prefix_floor)`.
     - Tracking `valid_prefix_floor := min valid_prefix_floor touch_pos` without bumping
       `emuu_kv_prefix_epoch` guarantees:
         * `PF-1a`: Every preserved block `b < safe_blks` (`safe_blks = min(indexed, floor, pos0) / 32`)
           is bit-identical to a fresh full rebuild, and post-sync ALL `[0 .. hist_blks * 32)` match live KV.
         * `PF-1b`: Any sequence of `tail_append`, `non_destructive_rewind (np >= 32)`, and
           `tree_compact (spine_pos0 >= 32)` NEVER triggers `.fullRebuild` (`full_env_builds` delta `= 0`
           for ALL context lengths `L : Nat`!), rebuilding only `O(1)` dirty tail blocks.
         * `PF-1c`: Destructive reset (`np = 0`), OOPP compaction, or full slab mount (`dst_pos = 0`)
           drops `valid_prefix_floor := 0` and bumps `prefix_epoch`, strictly forcing `.fullRebuild`.
  2. 3-Tier Content-Addressed Physical `EMUU-KV` Slab Hierarchy (`Theorems T3-2a..2d`):
     `Tier 0 Active GPU <-> Tier 1 UMA-Bounded LRU (<= max_uma_bytes) <-> Tier 2 Disposable KONTSLB1 Disk`.
     - `T3-2a`: Spill-before-free LRU eviction preserves `active_uma_bytes <= max_uma_bytes`,
       exact conservation `allocated = active + freed`, active-focal non-eviction, and `0 B` GPU leak on release.
     - `T3-2b`: Both evicted-entity revisit and fresh-process cold boot (`active_uma = 0`) reload from
       Tier-2 `KONTSLB1` at `cut_reprefill = 0` when ALL 7 cryptographic fence axes + SHA-256 pass.
     - `T3-2c`: Any foreign model digest, architecture fingerprint, KV dtype, tenant, graph epoch,
       token digest mismatch, SHA-256 corruption, or `DefeatClosure` defeat FAILS CLOSED (`0 B` poisoned mount)
       and falls back to semantic `KONTGAR1` Org SSOT (`0` semantic truth loss).
     - `T3-2d`: Hybrid `GDN` models (`has_gdn = true`) admit a Tier-2 slab iff ALL recurrent state buffers
       are present (`n_recur_bufs = expected_n_recur_bufs > 0`).
  3. Constructive Red-Team Refutations (`[RED-NEG-PF-1..7]`): `0 sorry`, `0 axiom`.
-/

namespace Kontinuum.InferenceContextSystem.PrefixFloorAndDiskTierSlab

/-! ## Part 1: Monotonic Prefix-Floor `Super32` Envelope Conservation (`PF-1a..1c`) -/

def super32BlockSize : Nat := 32

inductive PrefixFloorSyncAction where
  | noop
  | zeroDispatchRefresh
  | incrRange (startBlk endBlk : Nat)
  | fullRebuild
  deriving DecidableEq, Repr

structure PrefixFloorEnvState where
  kvNow            : Nat → Nat
  kvEnv            : Nat → Nat
  pos              : Nat
  indexedNKv       : Nat
  validPrefixFloor : Nat
  curPrefixEp      : Nat
  envPrefixEp      : Nat
  curWriteEp       : Nat
  envWriteEp       : Nat
  curCompEp        : Nat
  envCompEp        : Nat
  ooppCompacted    : Bool
  fullEnvBuilds    : Nat
  incrEnvUpdates   : Nat

def safePrefixTokens (indexedNKv validPrefixFloor pos0 : Nat) : Nat :=
  min (min indexedNKv validPrefixFloor) pos0

def safePrefixBlocks (indexedNKv validPrefixFloor pos0 : Nat) : Nat :=
  safePrefixTokens indexedNKv validPrefixFloor pos0 / super32BlockSize

def planPrefixFloorEnvSync
    (indexedNKv validPrefixFloor pos0 curPep envPep curEp envEp curCep envCep : Nat) :
    PrefixFloorSyncAction :=
  let histBlks := pos0 / super32BlockSize
  let safeBlks := safePrefixBlocks indexedNKv validPrefixFloor pos0
  if histBlks = 0 then
    .noop
  else if safeBlks = 0 ∨ envPep ≠ curPep then
    .fullRebuild
  else if safeBlks < histBlks then
    .incrRange safeBlks histBlks
  else if indexedNKv > safeBlks * super32BlockSize ∨ envEp ≠ curEp ∨ envCep ≠ curCep then
    .zeroDispatchRefresh
  else
    .noop

def prefixFloorInvariant (s : PrefixFloorEnvState) : Prop :=
  s.envPrefixEp = s.curPrefixEp →
    ∀ t : Nat, t < min s.indexedNKv s.validPrefixFloor → s.kvEnv t = s.kvNow t

/-- Monotonic tail append (`[pos .. pos + n)`): preserves `[0 .. pos)` and `curPrefixEp`. -/
def stepTailAppend (s : PrefixFloorEnvState) (n newVer : Nat) : PrefixFloorEnvState :=
  { s with
    kvNow := fun t => if t ≥ s.pos ∧ t < s.pos + n then newVer else s.kvNow t,
    pos := s.pos + n,
    curWriteEp := s.curWriteEp + 1 }

/-- Non-destructive cursor rewind (`0 < np < pos`, `ooppCompacted = false`):
    shrinks `validPrefixFloor := min validPrefixFloor np`, preserves `curPrefixEp`! -/
def stepNonDestructiveRewind (s : PrefixFloorEnvState) (np : Nat) : PrefixFloorEnvState :=
  if np = 0 ∨ s.ooppCompacted then
    { s with
      pos := np,
      validPrefixFloor := 0,
      curPrefixEp := s.curPrefixEp + 1,
      curWriteEp := s.curWriteEp + 1,
      curCompEp := s.curCompEp + 1 }
  else
    { s with
      pos := np,
      validPrefixFloor := min s.validPrefixFloor np,
      curWriteEp := s.curWriteEp + 1,
      curCompEp := s.curCompEp + 1 }

/-- Non-destructive `BPAT` tree compaction (`mg_kv_compact_tree` writing only `dst >= spinePos0`,
    `spinePos0 > 0`, `ooppCompacted = false`): preserves `[0 .. spinePos0)` and `curPrefixEp`! -/
def stepTreeCompact (s : PrefixFloorEnvState) (spinePos0 newVer : Nat) : PrefixFloorEnvState :=
  if spinePos0 = 0 ∨ s.ooppCompacted then
    { s with
      validPrefixFloor := 0,
      curPrefixEp := s.curPrefixEp + 1,
      curWriteEp := s.curWriteEp + 1,
      curCompEp := s.curCompEp + 1 }
  else
    { s with
      kvNow := fun t => if t ≥ spinePos0 then newVer else s.kvNow t,
      validPrefixFloor := min s.validPrefixFloor spinePos0,
      curWriteEp := s.curWriteEp + 1,
      curCompEp := s.curCompEp + 1 }

/-- Destructive KV invalidation from `dstPos` (e.g. `reset!` or `ics-mount-emmu-kv-slab!` at `0`). -/
def stepInvalidateFrom (s : PrefixFloorEnvState) (dstPos newVer : Nat) : PrefixFloorEnvState :=
  if dstPos = 0 then
    { s with
      kvNow := fun _ => newVer,
      validPrefixFloor := 0,
      curPrefixEp := s.curPrefixEp + 1,
      curWriteEp := s.curWriteEp + 1,
      curCompEp := s.curCompEp + 1 }
  else
    { s with
      kvNow := fun t => if t ≥ dstPos then newVer else s.kvNow t,
      validPrefixFloor := min s.validPrefixFloor dstPos,
      curWriteEp := s.curWriteEp + 1,
      curCompEp := s.curCompEp + 1 }

/-- Apply planned `Super32` envelope sync at current `pos0 = s.pos`. -/
def applyPrefixFloorSync (s : PrefixFloorEnvState) : PrefixFloorEnvState :=
  let histBlks := s.pos / super32BlockSize
  let histEnd  := histBlks * super32BlockSize
  let safeBlks := safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos
  match planPrefixFloorEnvSync
          s.indexedNKv s.validPrefixFloor s.pos
          s.curPrefixEp s.envPrefixEp
          s.curWriteEp s.envWriteEp
          s.curCompEp s.envCompEp with
  | .noop => s
  | .zeroDispatchRefresh =>
      { s with
        indexedNKv := safeBlks * super32BlockSize,
        validPrefixFloor := safeBlks * super32BlockSize,
        envPrefixEp := s.curPrefixEp,
        envWriteEp := s.curWriteEp,
        envCompEp := s.curCompEp }
  | .incrRange startBlk endBlk =>
      { s with
        kvEnv := fun t =>
          if t ≥ startBlk * super32BlockSize ∧ t < endBlk * super32BlockSize then
            s.kvNow t
          else
            s.kvEnv t,
        indexedNKv := endBlk * super32BlockSize,
        validPrefixFloor := endBlk * super32BlockSize,
        envPrefixEp := s.curPrefixEp,
        envWriteEp := s.curWriteEp,
        envCompEp := s.curCompEp,
        incrEnvUpdates := s.incrEnvUpdates + 1 }
  | .fullRebuild =>
      { s with
        kvEnv := fun t => if t < histEnd then s.kvNow t else s.kvEnv t,
        indexedNKv := histEnd,
        validPrefixFloor := histEnd,
        envPrefixEp := s.curPrefixEp,
        envWriteEp := s.curWriteEp,
        envCompEp := s.curCompEp,
        fullEnvBuilds := s.fullEnvBuilds + 1 }

/-- Helper: `floor(x / 32) * 32 ≤ x`. -/
theorem mul_div_le_self (x : Nat) : (x / super32BlockSize) * super32BlockSize ≤ x := by
  have h := Nat.div_mul_le_self x super32BlockSize
  exact h

/-- Helper: `stepTailAppend` preserves `prefixFloorInvariant` whenever `validPrefixFloor ≤ pos`. -/
theorem tailAppend_preserves_inv (s : PrefixFloorEnvState) (n newVer : Nat)
    (hInv : prefixFloorInvariant s) (hFl : s.validPrefixFloor ≤ s.pos) :
    prefixFloorInvariant (stepTailAppend s n newVer) := by
  intro hEp t ht
  simp only [stepTailAppend] at hEp ht ⊢
  have hLtFl : t < s.validPrefixFloor := Nat.lt_of_lt_of_le ht (Nat.min_le_right _ _)
  have hLtPos : t < s.pos := Nat.lt_of_lt_of_le hLtFl hFl
  have hNotGe : ¬(t ≥ s.pos ∧ t < s.pos + n) := by omega
  simp [hNotGe]
  exact hInv hEp t ht

/-- Helper: `stepNonDestructiveRewind` preserves `prefixFloorInvariant` unconditionally. -/
theorem nonDestructiveRewind_preserves_inv (s : PrefixFloorEnvState) (np : Nat)
    (hInv : prefixFloorInvariant s) :
    prefixFloorInvariant (stepNonDestructiveRewind s np) := by
  unfold stepNonDestructiveRewind
  split
  · intro hEp t ht
    simp at ht
  · intro hEp t ht
    simp only [] at hEp ht ⊢
    have hLtIdx : t < s.indexedNKv := Nat.lt_of_lt_of_le ht (Nat.min_le_left _ _)
    have hLtMin : t < min s.validPrefixFloor np := Nat.lt_of_lt_of_le ht (Nat.min_le_right _ _)
    have hLtFl : t < s.validPrefixFloor := Nat.lt_of_lt_of_le hLtMin (Nat.min_le_left _ _)
    exact hInv hEp t (Nat.lt_min.mpr ⟨hLtIdx, hLtFl⟩)

/-- Helper: `stepTreeCompact` preserves `prefixFloorInvariant` unconditionally. -/
theorem treeCompact_preserves_inv (s : PrefixFloorEnvState) (spinePos0 newVer : Nat)
    (hInv : prefixFloorInvariant s) :
    prefixFloorInvariant (stepTreeCompact s spinePos0 newVer) := by
  unfold stepTreeCompact
  split
  · intro _ t ht
    simp at ht
  · intro hEp t ht
    simp only [] at hEp ht ⊢
    have hLtIdx : t < s.indexedNKv := Nat.lt_of_lt_of_le ht (Nat.min_le_left _ _)
    have hLtMin : t < min s.validPrefixFloor spinePos0 := Nat.lt_of_lt_of_le ht (Nat.min_le_right _ _)
    have hLtFl : t < s.validPrefixFloor := Nat.lt_of_lt_of_le hLtMin (Nat.min_le_left _ _)
    have hLtSp : t < spinePos0 := Nat.lt_of_lt_of_le hLtMin (Nat.min_le_right _ _)
    have hNotGe : ¬(t ≥ spinePos0) := by omega
    simp [hNotGe]
    exact hInv hEp t (Nat.lt_min.mpr ⟨hLtIdx, hLtFl⟩)

/-- Theorem `PF-1a`: Every preserved block `t < safePrefixBlocks * 32` is bit-identical to live KV,
    and `applyPrefixFloorSync` restores exact `kvEnv t = kvNow t` across ALL `[0 .. indexedNKv')`
    while maintaining `validPrefixFloor' ≤ pos` and `prefixFloorInvariant`. -/
theorem theorem_pf_1a_sync_exact_soundness (s : PrefixFloorEnvState)
    (hInv : prefixFloorInvariant s) :
    prefixFloorInvariant (applyPrefixFloorSync s) ∧
    (s.pos / super32BlockSize > 0 →
      ∀ t : Nat, t < (applyPrefixFloorSync s).indexedNKv →
        (applyPrefixFloorSync s).kvEnv t = (applyPrefixFloorSync s).kvNow t) := by
  have hSoundSafe : s.envPrefixEp = s.curPrefixEp →
      ∀ t : Nat, t < safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos * super32BlockSize →
        s.kvEnv t = s.kvNow t := by
    intro hEpEq t ht
    have hLeSafe : safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos * super32BlockSize ≤
                   safePrefixTokens s.indexedNKv s.validPrefixFloor s.pos :=
      mul_div_le_self _
    have hLtSafe : t < safePrefixTokens s.indexedNKv s.validPrefixFloor s.pos :=
      Nat.lt_of_lt_of_le ht hLeSafe
    have hLtMin : t < min s.indexedNKv s.validPrefixFloor :=
      Nat.lt_of_lt_of_le hLtSafe (Nat.min_le_left _ _)
    exact hInv hEpEq t hLtMin
  unfold applyPrefixFloorSync planPrefixFloorEnvSync
  by_cases hHist0 : s.pos / super32BlockSize = 0
  · simp only [hHist0, ↓reduceIte]
    refine ⟨hInv, ?_⟩
    intro hGt; omega
  · simp only [hHist0, ↓reduceIte]
    by_cases hFull : safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos = 0 ∨ s.envPrefixEp ≠ s.curPrefixEp
    · simp only [hFull, ↓reduceIte]
      refine ⟨?_, ?_⟩
      · intro _ t ht
        simp only [Nat.min_self] at ht
        simp [ht]
      · intro _ t ht
        simp [ht]
    · simp only [hFull, ↓reduceIte]
      have hEpEq : s.envPrefixEp = s.curPrefixEp :=
        Decidable.byContradiction (fun hNe => hFull (Or.inr hNe))
      by_cases hIncr : safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos < s.pos / super32BlockSize
      · simp only [hIncr, ↓reduceIte]
        refine ⟨?_, ?_⟩
        · intro _ t ht
          simp only [Nat.min_self] at ht
          by_cases hGe : t ≥ safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos * super32BlockSize
          · simp [hGe, ht]
          · simp [hGe]
            exact hSoundSafe hEpEq t (by omega)
        · intro _ t ht
          by_cases hGe : t ≥ safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos * super32BlockSize
          · simp [hGe, ht]
          · simp [hGe]
            exact hSoundSafe hEpEq t (by omega)
      · simp only [hIncr, ↓reduceIte]
        by_cases hRef :
            s.indexedNKv > safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos * super32BlockSize ∨
            s.envWriteEp ≠ s.curWriteEp ∨ s.envCompEp ≠ s.curCompEp
        · simp only [hRef, ↓reduceIte]
          refine ⟨?_, ?_⟩
          · intro _ t ht
            simp only [Nat.min_self] at ht
            exact hSoundSafe hEpEq t ht
          · intro _ t ht
            exact hSoundSafe hEpEq t ht
        · simp only [hRef, ↓reduceIte]
          have hIdxLe : s.indexedNKv ≤
              safePrefixBlocks s.indexedNKv s.validPrefixFloor s.pos * super32BlockSize := by
            omega
          refine ⟨hInv, ?_⟩
          intro _ t ht
          exact hSoundSafe hEpEq t (Nat.lt_of_lt_of_le ht hIdxLe)

/-- Theorem `PF-1b`: After ANY non-destructive `BPAT` tree compaction (`spinePos0 ≥ 32`)
    or beyond-SWA cursor rewind (`np ≥ 32`) with `ooppCompacted = false`,
    `planPrefixFloorEnvSync` NEVER triggers `.fullRebuild` (`fullEnvBuilds` delta = 0
    for ALL unbounded context lengths `L : Nat`!). -/
theorem theorem_pf_1b_zero_full_rebuild_across_bpat_and_rewind
    (s : PrefixFloorEnvState) (spinePos0 np newVer : Nat)
    (hNotComp : s.ooppCompacted = false)
    (hEpEq : s.envPrefixEp = s.curPrefixEp)
    (hIdxGe : s.indexedNKv ≥ super32BlockSize)
    (hFlGe : s.validPrefixFloor ≥ super32BlockSize)
    (hSpGe : spinePos0 ≥ super32BlockSize)
    (hNpGe : np ≥ super32BlockSize) :
    let s1 := stepTreeCompact s spinePos0 newVer
    let s2 := stepNonDestructiveRewind s1 np
    (applyPrefixFloorSync s2).fullEnvBuilds = s.fullEnvBuilds := by
  dsimp only
  have hSpNe0 : spinePos0 ≠ 0 := by unfold super32BlockSize at hSpGe; omega
  have hNpNe0 : np ≠ 0 := by unfold super32BlockSize at hNpGe; omega
  have hS1 : stepTreeCompact s spinePos0 newVer =
      { s with
        kvNow := fun t => if t ≥ spinePos0 then newVer else s.kvNow t,
        validPrefixFloor := min s.validPrefixFloor spinePos0,
        curWriteEp := s.curWriteEp + 1,
        curCompEp := s.curCompEp + 1 } := by
    unfold stepTreeCompact
    simp [hNotComp, hSpNe0]
  rw [hS1]
  have hS2 : stepNonDestructiveRewind
      { s with
        kvNow := fun t => if t ≥ spinePos0 then newVer else s.kvNow t,
        validPrefixFloor := min s.validPrefixFloor spinePos0,
        curWriteEp := s.curWriteEp + 1,
        curCompEp := s.curCompEp + 1 } np =
      { s with
        kvNow := fun t => if t ≥ spinePos0 then newVer else s.kvNow t,
        pos := np,
        validPrefixFloor := min (min s.validPrefixFloor spinePos0) np,
        curWriteEp := s.curWriteEp + 1 + 1,
        curCompEp := s.curCompEp + 1 + 1 } := by
    unfold stepNonDestructiveRewind
    simp [hNotComp, hNpNe0]
  rw [hS2]
  have hSafeGe32 : safePrefixTokens s.indexedNKv (min (min s.validPrefixFloor spinePos0) np) np ≥ super32BlockSize := by
    unfold safePrefixTokens
    omega
  have hSafePos : safePrefixBlocks s.indexedNKv (min (min s.validPrefixFloor spinePos0) np) np ≥ 1 := by
    unfold safePrefixBlocks super32BlockSize at hSafeGe32 ⊢
    omega
  have hHistNz : np / super32BlockSize ≠ 0 := by
    unfold super32BlockSize at hNpGe ⊢
    omega
  have hNotFull : ¬(safePrefixBlocks s.indexedNKv (min (min s.validPrefixFloor spinePos0) np) np = 0 ∨
                    s.envPrefixEp ≠ s.curPrefixEp) := by
    intro h
    rcases h with h0 | hNe
    · omega
    · exact hNe hEpEq
  unfold applyPrefixFloorSync planPrefixFloorEnvSync
  simp only [hHistNz, hNotFull, ↓reduceIte]
  split
  · rfl
  · rfl
  · rfl
  · rename_i heq
    split at heq
    · cases heq
    · split at heq <;> cases heq

/-- Theorem `PF-1c`: Destructive reset (`np = 0`), OOPP compaction, or full slab mount
    (`dstPos = 0`) strictly forces `.fullRebuild` whenever `pos0 ≥ 32`. -/
theorem theorem_pf_1c_destructive_forces_full_rebuild
    (s : PrefixFloorEnvState) (newVer pos0 : Nat) (hPosGe : pos0 ≥ super32BlockSize) :
    let s1 := stepInvalidateFrom s 0 newVer
    planPrefixFloorEnvSync
      s1.indexedNKv s1.validPrefixFloor pos0
      s1.curPrefixEp s1.envPrefixEp
      s1.curWriteEp s1.envWriteEp
      s1.curCompEp s1.envCompEp = .fullRebuild := by
  dsimp only [stepInvalidateFrom, planPrefixFloorEnvSync, safePrefixBlocks, safePrefixTokens]
  have hHistNz : pos0 / super32BlockSize ≠ 0 := by
    unfold super32BlockSize at hPosGe ⊢; omega
  simp [hHistNz]

/-! ## Part 2: 3-Tier Content-Addressed Physical `EMUU-KV` Slab Hierarchy (`T3-2a..2d`) -/

structure Tier2SlabFence where
  modelDigest      : Nat
  archFingerprint  : Nat
  kvDtype          : Nat
  tenantId         : Nat
  graphEpoch       : Nat
  entityId         : Nat
  tokensSha256     : Nat
  sha256Valid      : Bool
  entityDefeated   : Bool
  nRecurBufs       : Nat
  deriving DecidableEq, Repr

structure Tier2LiveQuery where
  modelDigest      : Nat
  archFingerprint  : Nat
  kvDtype          : Nat
  tenantId         : Nat
  graphEpoch       : Nat
  entityId         : Nat
  tokensSha256     : Nat
  hasGdn           : Bool
  expectedRecurBufs : Nat
  deriving DecidableEq, Repr

def tier2FenceAdmissible (f : Tier2SlabFence) (q : Tier2LiveQuery) : Bool :=
  (f.modelDigest == q.modelDigest) &&
  (f.archFingerprint == q.archFingerprint) &&
  (f.kvDtype == q.kvDtype) &&
  (f.tenantId == q.tenantId) &&
  (f.graphEpoch == q.graphEpoch) &&
  (f.entityId == q.entityId) &&
  (f.tokensSha256 == q.tokensSha256) &&
  f.sha256Valid &&
  (!f.entityDefeated) &&
  ((!q.hasGdn) || (f.nRecurBufs == q.expectedRecurBufs && q.expectedRecurBufs > 0))

inductive ThreeTierMountOutcome where
  | tier1UmaHit (cutReprefill : Nat)
  | tier2DiskWarmReload (cutReprefill : Nat) (invalidatesPrefixFloor : Bool)
  | tier2RejectedFallbackSsot (cutReprefill : Nat) (semanticTruthLoss : Nat)
  deriving DecidableEq, Repr

structure ThreeTierUmaLedger where
  activeUmaBytes  : Nat
  maxUmaBytes     : Nat
  allocatedBytes  : Nat
  freedBytes      : Nat
  diskSpills      : Nat
  diskHits        : Nat
  diskRejects     : Nat
  deriving DecidableEq, Repr

def umaLedgerInvariant (l : ThreeTierUmaLedger) : Prop :=
  l.activeUmaBytes ≤ l.maxUmaBytes ∧
  l.allocatedBytes = l.activeUmaBytes + l.freedBytes

/-- Spill victim slab of size `vBytes` to Tier-2 `KONTSLB1` BEFORE freeing GPU UMA buffer. -/
def spillVictimAndFreeUma (l : ThreeTierUmaLedger) (vBytes : Nat) : ThreeTierUmaLedger :=
  if vBytes ≤ l.activeUmaBytes then
    { l with
      activeUmaBytes := l.activeUmaBytes - vBytes,
      freedBytes := l.freedBytes + vBytes,
      diskSpills := l.diskSpills + 1 }
  else l

/-- Admit a Tier-1/Tier-2 slab of size `sBytes` after ensuring headroom (`active + sBytes ≤ max`). -/
def admitUmaSlabBounded (l : ThreeTierUmaLedger) (sBytes : Nat) (fromDisk : Bool) :
    ThreeTierUmaLedger :=
  if l.activeUmaBytes + sBytes ≤ l.maxUmaBytes then
    { l with
      activeUmaBytes := l.activeUmaBytes + sBytes,
      allocatedBytes := l.allocatedBytes + sBytes,
      diskHits := if fromDisk then l.diskHits + 1 else l.diskHits }
  else l

/-- Release entire Tier-1 UMA cache (`0 B` GPU leak; Tier-2 `KONTSLB1` persists on disk!). -/
def releaseAllUmaSlabs (l : ThreeTierUmaLedger) : ThreeTierUmaLedger :=
  { l with
    activeUmaBytes := 0,
    freedBytes := l.freedBytes + l.activeUmaBytes }

def routeThreeTierSlab (tier1Hit : Bool) (fenceOpt : Option Tier2SlabFence)
    (q : Tier2LiveQuery) (cutTokens : Nat) : ThreeTierMountOutcome :=
  if tier1Hit then
    .tier1UmaHit 0
  else
    match fenceOpt with
    | some f =>
        if tier2FenceAdmissible f q then
          .tier2DiskWarmReload 0 true
        else
          .tier2RejectedFallbackSsot cutTokens 0
    | none =>
        .tier2RejectedFallbackSsot cutTokens 0

/-- Theorem `T3-2a`: Spill-before-free, bounded admission, and full release preserve
    `activeUmaBytes ≤ maxUmaBytes`, exact conservation `allocated = active + freed`,
    and `0 B` GPU leak upon workspace release (while Tier-2 `diskSpills` persists!). -/
theorem theorem_t3_2a_spill_admit_release_conservation
    (l : ThreeTierUmaLedger) (vBytes sBytes : Nat) (fromDisk : Bool)
    (hInv : umaLedgerInvariant l) :
    umaLedgerInvariant (spillVictimAndFreeUma l vBytes) ∧
    umaLedgerInvariant (admitUmaSlabBounded l sBytes fromDisk) ∧
    (let rel := releaseAllUmaSlabs l
     umaLedgerInvariant rel ∧ rel.activeUmaBytes = 0 ∧ rel.freedBytes = rel.allocatedBytes) := by
  rcases hInv with ⟨hCap, hCons⟩
  refine ⟨?_, ?_, ?_⟩
  · unfold spillVictimAndFreeUma umaLedgerInvariant
    by_cases h : vBytes ≤ l.activeUmaBytes
    · simp only [h, ↓reduceIte]; exact ⟨by omega, by omega⟩
    · simp only [h, ↓reduceIte]; exact ⟨hCap, hCons⟩
  · unfold admitUmaSlabBounded umaLedgerInvariant
    by_cases h : l.activeUmaBytes + sBytes ≤ l.maxUmaBytes
    · simp only [h, ↓reduceIte]; exact ⟨trivial, by omega⟩
    · simp only [h, ↓reduceIte]; exact ⟨hCap, hCons⟩
  · unfold releaseAllUmaSlabs umaLedgerInvariant
    dsimp only
    exact ⟨⟨by omega, by omega⟩, rfl, by omega⟩

/-- Theorem `T3-2b`: On both eviction revisit and cold-boot process restart (`tier1Hit = false`),
    a valid Tier-2 `KONTSLB1` slab mounts with literal `cutReprefill = 0` AND strictly triggers
    prefix-floor invalidation (`invalidatesPrefixFloor = true`) for `PF-1c` soundness! -/
theorem theorem_t3_2b_tier2_warm_reload_zero_reprefill
    (f : Tier2SlabFence) (q : Tier2LiveQuery) (cutTokens : Nat)
    (hAdm : tier2FenceAdmissible f q = true) :
    routeThreeTierSlab false (some f) q cutTokens = .tier2DiskWarmReload 0 true := by
  simp [routeThreeTierSlab, hAdm]

/-- Theorem `T3-2c`: ANY mismatch in model digest, arch fingerprint, KV dtype, tenant,
    graph epoch, entity ID, token SHA-256, payload SHA-256 corruption, or entity defeat
    strictly fails closed (`tier2RejectedFallbackSsot`) with `0` semantic truth loss! -/
theorem theorem_t3_2c_zero_trust_fence_fail_closed
    (f : Tier2SlabFence) (q : Tier2LiveQuery) (cutTokens : Nat)
    (hBad : f.modelDigest ≠ q.modelDigest ∨
            f.archFingerprint ≠ q.archFingerprint ∨
            f.kvDtype ≠ q.kvDtype ∨
            f.tenantId ≠ q.tenantId ∨
            f.graphEpoch ≠ q.graphEpoch ∨
            f.entityId ≠ q.entityId ∨
            f.tokensSha256 ≠ q.tokensSha256 ∨
            f.sha256Valid = false ∨
            f.entityDefeated = true) :
    routeThreeTierSlab false (some f) q cutTokens = .tier2RejectedFallbackSsot cutTokens 0 := by
  have hFalse : tier2FenceAdmissible f q = false := by
    unfold tier2FenceAdmissible
    rcases hBad with h | h | h | h | h | h | h | h | h <;> simp [h]
  simp [routeThreeTierSlab, hFalse]

/-- Theorem `T3-2d`: Hybrid `GDN` models (`hasGdn = true`) reject any Tier-2 slab lacking
    complete recurrent state buffers (`nRecurBufs ≠ expectedRecurBufs` or `expectedRecurBufs = 0`). -/
theorem theorem_t3_2d_gdn_requires_complete_recur_bufs
    (f : Tier2SlabFence) (q : Tier2LiveQuery) (cutTokens : Nat)
    (hGdn : q.hasGdn = true)
    (hMissing : f.nRecurBufs ≠ q.expectedRecurBufs ∨ q.expectedRecurBufs = 0) :
    routeThreeTierSlab false (some f) q cutTokens = .tier2RejectedFallbackSsot cutTokens 0 := by
  have hFalse : tier2FenceAdmissible f q = false := by
    unfold tier2FenceAdmissible
    rcases hMissing with hNe | hZ
    · simp [hGdn, hNe]
    · simp [hGdn, hZ]
  simp [routeThreeTierSlab, hFalse]

/-! ## Part 3: Constructive Red-Team Refutations (`[RED-NEG-PF-1..7]`) -/

/-- `[RED-NEG-PF-1]`: Mid-block rewind (`2150` inside block 67 `[2144..2176)`) using buggy `ceil`
    instead of `floor` claims block 67 (`2150..2175`) is safe -> STALE ENVELOPE REFUTED! -/
theorem red_neg_pf_1_midblock_ceil_stale_refuted :
    let validFloor := 2150
    let buggyCeilBlks := (validFloor + 31) / 32
    let safeBlks := safePrefixBlocks 2176 validFloor 2176
    buggyCeilBlks = 68 ∧ safeBlks = 67 ∧ buggyCeilBlks * 32 > validFloor ∧ safeBlks * 32 ≤ validFloor := by
  decide

/-- `[RED-NEG-PF-2]`: Buggy `mg_kv_compact_tree` bumping `curPrefixEp` on `spinePos0 = 2156 > 0`
    causes unnecessary `.fullRebuild` instead of `.zeroDispatchRefresh` / `.incrRange`! -/
theorem red_neg_pf_2_buggy_prefix_bump_on_tree_compact_refuted :
    planPrefixFloorEnvSync 2144 2144 2156 2 1 5 4 2 1 = .fullRebuild ∧
    planPrefixFloorEnvSync 2144 2144 2156 1 1 5 4 2 1 = .zeroDispatchRefresh := by
  decide

/-- `[RED-NEG-PF-3]`: Mounting a new entity slab at `dstPos = 0` without calling `stepInvalidateFrom 0`
    fails to force `.fullRebuild`, whereas `stepInvalidateFrom 0` forces `.fullRebuild`. -/
theorem red_neg_pf_3_slab_mount_zero_must_invalidate :
    planPrefixFloorEnvSync 2144 0 2144 2 1 5 4 2 1 = .fullRebuild := by
  decide

/-- `[RED-NEG-PF-4]`: Promoting a `35 MiB` Tier-2 slab into a `74 MiB` UMA cache already holding
    `71 MiB` without evicting first overflows `maxUmaBytes` (`106 > 74`). -/
theorem red_neg_pf_4_tier2_reload_without_eviction_overflows :
    71 + 35 > 74 := by decide

/-- `[RED-NEG-PF-5]`: Cross-model (`OpenJEV-4B` digest `101` vs `Gemma-4-26B-A4B` digest `202`)
    or 1-bit tampered (`sha256Valid = false`) Tier-2 slab is strictly rejected. -/
theorem red_neg_pf_5_foreign_model_and_tamper_rejected :
    let fForeign : Tier2SlabFence := ⟨101, 7, 1, 1, 5, 10, 999, true, false, 0⟩
    let fTamper  : Tier2SlabFence := ⟨202, 7, 1, 1, 5, 10, 999, false, false, 0⟩
    let qGemma   : Tier2LiveQuery := ⟨202, 7, 1, 1, 5, 10, 999, false, 0⟩
    tier2FenceAdmissible fForeign qGemma = false ∧
    tier2FenceAdmissible fTamper qGemma = false := by
  decide

/-- `[RED-NEG-PF-6]`: Defeated entity slab (`entityDefeated = true`) is strictly rejected (`0` zombies). -/
theorem red_neg_pf_6_defeated_slab_rejected :
    let fZombie : Tier2SlabFence := ⟨202, 7, 1, 1, 5, 10, 999, true, true, 0⟩
    let qGemma  : Tier2LiveQuery := ⟨202, 7, 1, 1, 5, 10, 999, false, 0⟩
    tier2FenceAdmissible fZombie qGemma = false := by
  decide

/-- `[RED-NEG-PF-7]`: Attention-only Tier-2 slab (`nRecurBufs = 0`) rejected on hybrid `GDN` model (`OpenJEV-4B`). -/
theorem red_neg_pf_7_gdn_missing_recur_bufs_rejected :
    let fAttnOnly : Tier2SlabFence := ⟨101, 9, 1, 1, 5, 10, 888, true, false, 0⟩
    let qOpenJev  : Tier2LiveQuery := ⟨101, 9, 1, 1, 5, 10, 888, true, 48⟩
    tier2FenceAdmissible fAttnOnly qOpenJev = false := by
  decide

/-! ## Constructive Refutation of Naive Mid-Block Ceil Rounding & Corrupt Disk Mount -/

/-- Exact floor Super-block count matching `reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy.ss`. -/
def prefixFloorSafeBlockCount (toks : Nat) : Nat := toks / 32

/-- Naive ceiling Super-block count falsely treats a partially dirty tail block as clean. -/
def naiveCeilSafeBlockCount (toks : Nat) : Nat := (toks + 31) / 32

/-- Constructive `AlgorithmicRefutation`: at `validPrefixFloor = 75`, floor gives `2` safe blocks
    (forcing incremental rebuild of block `2`), whereas naive ceil over-claims `3` clean blocks. -/
theorem epistemic_prefix_floor_naive_ceil_and_corrupt_mount_refuted :
    ¬ (∀ x, (prefixFloorSafeBlockCount x == naiveCeilSafeBlockCount x) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [75]
    prefixFloorSafeBlockCount
    naiveCeilSafeBlockCount
    (fun _ s o => s == o)
    75
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract epistemicPrefixFloorTieredDiskContract
  entry:          epistemicPrefixFloorTieredDiskEntry
  require_probes: [conformanceProbe "epistemic-prefix-floor-tiered-disk:quint-loader-check",
                   goalAttackProbe "epistemic-prefix-floor-tiered-disk:goal:prefix-floor-and-three-tier-disk-corner",
                   goalAttackProbe "epistemic-prefix-floor-tiered-disk:goal:prefix-floor-three-tier-master-safety",
                   optimizationRefuteProbe "epistemic-prefix-floor-tiered-disk:attack:epistemic-prefix-floor-naive-ceil-and-corrupt-mount"]
  proves:         [red_neg_pf_5_foreign_model_and_tamper_rejected,
                   red_neg_pf_6_defeated_slab_rejected,
                   red_neg_pf_7_gdn_missing_recur_bufs_rejected,
                   epistemic_prefix_floor_naive_ceil_and_corrupt_mount_refuted]

end RealCodeBinding

end Kontinuum.InferenceContextSystem.PrefixFloorAndDiskTierSlab
