import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 24 — Direct-to-Live 1-CB Zero-Duplicate-Snapshot Mount &
Bounded Top-K Multi-Branch `Org/GQL` Causal Diamond Fan-Out GPU-Zero Pool
Formal Safety Proof (`DirectLiveFusedMountAndCausalFanoutPoolSafety.lean`).

Proves unbounded safety theorems (`0 sorry`, `0 axiom`) for:
  * `DL-1a..1e`: Reusable workspace-owned Shared staging buffer conservation,
    offset-`meta_len` single-`memcpy` fail-closed CPU pre-validation,
    Direct-to-Live 1-CB Zero-Duplicate-Snapshot mount (`0 B` extra Private
    snapshot alloc, `1 CB` blit, `PF-1c` invalidation, `GDN` completeness),
    Dual-Target 1-CB fused mount (`stage -> {Live, Tier-1}` in `1 CB`), and
    post-decode dirty live GDN/SWA remount safety.
  * `CF-2a..2f`: Bounded Top-K multi-branch `Org/GQL` causal diamond fan-out
    pool admission (`speculative_gpu_bytes = 0`, `active_host <= max_host`),
    surgical per-entity `DRed` defeat preserving non-defeated diamond siblings,
    `graph_epoch` fencing, 7-axis commit-time re-verification (`fg_disk_io = 0`
    on any diamond branch hit), and zero-leak GPU + host teardown.
  * `[RED-NEG-DL-1..7]`: Seven constructive red-team refutations.
-/

namespace Kontinuum.InferenceContextSystem.DirectLiveCausalFanout

/-! ## 1. Core Domain Structures -/

structure SevenAxisId where
  modelDigest     : Nat
  archFp          : Nat
  kvDtype         : Nat
  tenantId        : Nat
  graphEpoch      : Nat
  entityId        : Nat
  tokensSha       : Nat
  hasGdn          : Bool
  recurBufCount   : Nat
  deriving DecidableEq, Repr

structure Emkv2StagingLayout where
  rawLen          : Nat
  metaLen         : Nat
  payloadBytes    : Nat
  headerValid     : Bool
  tokensMatch     : Bool
  shapesMatch     : Bool
  gdnComplete     : Bool
  deriving DecidableEq, Repr

def emkv2CpuAdmissible (l : Emkv2StagingLayout) : Bool :=
  l.headerValid && l.tokensMatch && l.shapesMatch && l.gdnComplete &&
  decide (l.metaLen + l.payloadBytes = l.rawLen) &&
  decide (0 < l.payloadBytes)

inductive MountStrategy where
  | directLiveZeroDup
  | dualTargetFused1Cb
  | rejectFailClosed
  deriving DecidableEq, Repr

structure MountPlan where
  strategy             : MountStrategy
  commandBuffersUsed   : Nat
  extraPrivateGpuBytes : Nat
  pf1cInvalidated      : Bool
  gdnRestored          : Bool
  deriving DecidableEq, Repr

structure FanoutPoolEntry where
  entityId      : Nat
  identity      : SevenAxisId
  hostBytes     : Nat
  diskBacked    : Bool
  verifiedCpu   : Bool
  deriving DecidableEq, Repr

structure Law24Workspace where
  activeUmaBytes         : Nat
  maxUmaBytes            : Nat
  stageCapBytes          : Nat
  maxStageBytes          : Nat
  allocatedGpuBytes      : Nat
  freedGpuBytes          : Nat
  speculativeGpuBytes    : Nat
  activePrefetchHostBytes : Nat
  maxPrefetchHostBytes   : Nat
  maxFanoutK             : Nat
  liveEpoch              : Nat
  liveMountedEntity      : Option Nat
  liveDirtyAfterDecode   : Bool
  pf1cValid              : Bool
  liveStateSound         : Bool
  pool                   : List FanoutPoolEntry
  defeated               : List Nat
  deriving DecidableEq, Repr

def poolHostSum : List FanoutPoolEntry → Nat
  | []      => 0
  | e :: es => e.hostBytes + poolHostSum es

def workspaceSafe (ws : Law24Workspace) : Prop :=
  ws.activeUmaBytes ≤ ws.maxUmaBytes ∧
  ws.stageCapBytes ≤ ws.maxStageBytes ∧
  ws.allocatedGpuBytes = ws.activeUmaBytes + ws.stageCapBytes + ws.freedGpuBytes ∧
  ws.speculativeGpuBytes = 0 ∧
  ws.activePrefetchHostBytes = poolHostSum ws.pool ∧
  ws.activePrefetchHostBytes ≤ ws.maxPrefetchHostBytes ∧
  ws.pool.length ≤ ws.maxFanoutK ∧
  ws.pf1cValid = true ∧
  ws.liveStateSound = true

/-! ## 2. Reusable Shared Staging Buffer & Direct-to-Live 1-CB Mount (`DL-1a..1e`) -/

def ensureReusableStage (ws : Law24Workspace) (needBytes : Nat) : Option Law24Workspace :=
  if needBytes ≤ ws.stageCapBytes then
    some ws
  else if needBytes ≤ ws.maxStageBytes then
    some { ws with
      stageCapBytes     := needBytes,
      allocatedGpuBytes := ws.allocatedGpuBytes + needBytes,
      freedGpuBytes     := ws.freedGpuBytes + ws.stageCapBytes }
  else
    none

def chooseMountPlan
    (layout : Emkv2StagingLayout)
    (diskBacked : Bool)
    (retainTier1 : Bool)
    (activeUma slabBytes maxUma : Nat) : MountPlan :=
  if !emkv2CpuAdmissible layout then
    { strategy := .rejectFailClosed, commandBuffersUsed := 0,
      extraPrivateGpuBytes := 0, pf1cInvalidated := false, gdnRestored := false }
  else if retainTier1 && decide (activeUma + slabBytes ≤ maxUma) then
    { strategy := .dualTargetFused1Cb, commandBuffersUsed := 1,
      extraPrivateGpuBytes := slabBytes, pf1cInvalidated := true, gdnRestored := true }
  else if diskBacked then
    { strategy := .directLiveZeroDup, commandBuffersUsed := 1,
      extraPrivateGpuBytes := 0, pf1cInvalidated := true, gdnRestored := true }
  else
    { strategy := .rejectFailClosed, commandBuffersUsed := 0,
      extraPrivateGpuBytes := 0, pf1cInvalidated := false, gdnRestored := false }

def canReuseLiveWithoutRemount
    (ws : Law24Workspace) (targetEntity : Nat) : Bool :=
  match ws.liveMountedEntity with
  | some eid => decide (eid = targetEntity) && !ws.liveDirtyAfterDecode
  | none     => false

theorem dl1a_reusable_stage_conserves_gpu_and_avoids_realloc
    (ws : Law24Workspace) (need : Nat) (hSafe : workspaceSafe ws)
    (ws' : Law24Workspace) (hEq : ensureReusableStage ws need = some ws') :
    workspaceSafe ws' ∧
    need ≤ ws'.stageCapBytes ∧
    (need ≤ ws.stageCapBytes → ws'.allocatedGpuBytes = ws.allocatedGpuBytes) := by
  rcases hSafe with ⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩
  unfold ensureReusableStage at hEq
  split at hEq
  · injection hEq with h
    subst h
    exact ⟨⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩, ‹_›, fun _ => rfl⟩
  · split at hEq
    · injection hEq with h
      subst h
      refine ⟨⟨hUma, ‹_›, ?_, hSpec, hSum, hHost, hLen, hPf, hSnd⟩, Nat.le_refl _, ?_⟩
      · dsimp only; omega
      · intro hLe; contradiction
    · cases hEq

theorem dl1b_offset_metalen_single_memcpy_contiguous_and_fail_closed
    (l : Emkv2StagingLayout) (diskBacked retain : Bool)
    (act slab maxU : Nat) :
    (emkv2CpuAdmissible l = true →
      l.metaLen + l.payloadBytes = l.rawLen ∧ l.metaLen < l.rawLen) ∧
    (emkv2CpuAdmissible l = false →
      (chooseMountPlan l diskBacked retain act slab maxU).strategy = .rejectFailClosed ∧
      (chooseMountPlan l diskBacked retain act slab maxU).commandBuffersUsed = 0 ∧
      (chooseMountPlan l diskBacked retain act slab maxU).extraPrivateGpuBytes = 0) := by
  constructor
  · intro hAdm
    unfold emkv2CpuAdmissible at hAdm
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
    omega
  · intro hBad
    unfold chooseMountPlan
    simp [hBad]

theorem dl1c_direct_live_zero_dup_single_cb_zero_private_alloc
    (l : Emkv2StagingLayout) (act slab maxU : Nat)
    (hAdm : emkv2CpuAdmissible l = true)
    (hDisk : True) :
    let p := chooseMountPlan l true false act slab maxU
    p.strategy = .directLiveZeroDup ∧
    p.commandBuffersUsed = 1 ∧
    p.extraPrivateGpuBytes = 0 ∧
    p.pf1cInvalidated = true ∧
    p.gdnRestored = true := by
  have _ := hDisk
  dsimp only [chooseMountPlan]
  simp [hAdm]

theorem dl1d_dual_target_fused_single_cb_fits_uma
    (l : Emkv2StagingLayout) (diskBacked : Bool) (act slab maxU : Nat)
    (hAdm : emkv2CpuAdmissible l = true)
    (hFit : act + slab ≤ maxU) :
    let p := chooseMountPlan l diskBacked true act slab maxU
    p.strategy = .dualTargetFused1Cb ∧
    p.commandBuffersUsed = 1 ∧
    p.extraPrivateGpuBytes = slab ∧
    act + p.extraPrivateGpuBytes ≤ maxU ∧
    p.pf1cInvalidated = true ∧
    p.gdnRestored = true := by
  dsimp only [chooseMountPlan]
  simp [hAdm, hFit]

theorem dl1e_dirty_live_gdn_forbids_silent_reuse
    (ws : Law24Workspace) (eid : Nat)
    (hDirty : ws.liveDirtyAfterDecode = true) :
    canReuseLiveWithoutRemount ws eid = false := by
  unfold canReuseLiveWithoutRemount
  cases ws.liveMountedEntity with
  | none => rfl
  | some m => simp [hDirty]

/-! ## 3. Bounded Top-K Multi-Branch `Org/GQL` Causal Diamond Fan-Out Pool (`CF-2a..2f`) -/

def entryMatchesLive (e : FanoutPoolEntry) (live : SevenAxisId) (defeated : List Nat) : Bool :=
  decide (e.identity = live) &&
  decide (e.entityId = live.entityId) &&
  e.verifiedCpu &&
  e.diskBacked &&
  !(defeated.contains e.entityId)

def admitFanoutBranch
    (ws : Law24Workspace) (cand : FanoutPoolEntry) : Law24Workspace :=
  if ws.defeated.contains cand.entityId then ws
  else if ws.pool.any (fun e => decide (e.entityId = cand.entityId)) then ws
  else if ws.pool.length < ws.maxFanoutK &&
          ws.activePrefetchHostBytes + cand.hostBytes ≤ ws.maxPrefetchHostBytes &&
          cand.verifiedCpu && cand.diskBacked &&
          cand.identity.graphEpoch = ws.liveEpoch then
    { ws with
      pool := ws.pool ++ [cand],
      activePrefetchHostBytes := ws.activePrefetchHostBytes + cand.hostBytes,
      speculativeGpuBytes := 0 }
  else
    ws

def surgicalDefeatEntity (ws : Law24Workspace) (eid : Nat) : Law24Workspace :=
  let kept := ws.pool.filter (fun e => decide (e.entityId ≠ eid))
  { ws with
    defeated := if ws.defeated.contains eid then ws.defeated else eid :: ws.defeated,
    pool := kept,
    activePrefetchHostBytes := poolHostSum kept }

def bumpGraphEpochFence (ws : Law24Workspace) : Law24Workspace :=
  { ws with
    liveEpoch := ws.liveEpoch + 1,
    pool := [],
    activePrefetchHostBytes := 0 }

def promoteFanoutDirectLive
    (ws : Law24Workspace)
    (live : SevenAxisId)
    (layout : Emkv2StagingLayout) : Option (Law24Workspace × Nat) :=
  match ws.pool.find? (fun e => decide (e.entityId = live.entityId)) with
  | none => none
  | some hit =>
      if entryMatchesLive hit live ws.defeated &&
         decide (hit.identity.graphEpoch = ws.liveEpoch) &&
         emkv2CpuAdmissible layout then
        match ensureReusableStage ws layout.rawLen with
        | none => none
        | some wsStg =>
            let kept := wsStg.pool.filter (fun e => decide (e.entityId ≠ hit.entityId))
            some ({ wsStg with
              pool := kept,
              activePrefetchHostBytes := poolHostSum kept,
              liveMountedEntity := some hit.entityId,
              liveDirtyAfterDecode := false,
              pf1cValid := true,
              liveStateSound := true }, 0) -- 0 foreground disk read bytes!
      else
        none

def releaseLaw24Workspace (ws : Law24Workspace) : Law24Workspace :=
  { ws with
    activeUmaBytes := 0,
    stageCapBytes := 0,
    freedGpuBytes := ws.freedGpuBytes + ws.activeUmaBytes + ws.stageCapBytes,
    speculativeGpuBytes := 0,
    pool := [],
    activePrefetchHostBytes := 0,
    liveMountedEntity := none,
    liveDirtyAfterDecode := false }

private theorem poolHostSum_append (xs ys : List FanoutPoolEntry) :
    poolHostSum (xs ++ ys) = poolHostSum xs + poolHostSum ys := by
  induction xs with
  | nil => simp [poolHostSum]
  | cons x xt ih =>
      simp only [List.cons_append, poolHostSum, ih]
      omega

private theorem poolHostSum_filter_le (p : FanoutPoolEntry → Bool) (xs : List FanoutPoolEntry) :
    poolHostSum (xs.filter p) ≤ poolHostSum xs := by
  induction xs with
  | nil => simp [poolHostSum]
  | cons x xt ih =>
      simp only [List.filter_cons, poolHostSum]
      cases h : p x
      · simp only [Bool.false_eq_true, ↓reduceIte]; omega
      · simp only [↓reduceIte, poolHostSum]; omega

theorem cf2a_2b_admit_fanout_preserves_safe_and_gpu_zero
    (ws : Law24Workspace) (cand : FanoutPoolEntry)
    (hSafe : workspaceSafe ws) :
    workspaceSafe (admitFanoutBranch ws cand) ∧
    (admitFanoutBranch ws cand).speculativeGpuBytes = 0 := by
  rcases hSafe with ⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩
  unfold admitFanoutBranch
  split
  · exact ⟨⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩, hSpec⟩
  · split
    · exact ⟨⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩, hSpec⟩
    · split
      · rename_i hCond
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
        rcases hCond with ⟨⟨⟨⟨hK, hBud⟩, _⟩, _⟩, _⟩
        refine ⟨⟨hUma, hStg, hCons, rfl, ?_, ?_, ?_, hPf, hSnd⟩, rfl⟩
        · rw [poolHostSum_append]; simp [poolHostSum, hSum]
        · omega
        · simp; omega
      · exact ⟨⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩, hSpec⟩

theorem cf2c_surgical_defeat_evicts_target_and_preserves_diamond_sibling
    (ws : Law24Workspace) (badId sibId : Nat)
    (hSafe : workspaceSafe ws)
    (hNeq : sibId ≠ badId)
    (sib : FanoutPoolEntry)
    (hSibIn : sib ∈ ws.pool)
    (hSibId : sib.entityId = sibId) :
    let ws' := surgicalDefeatEntity ws badId
    workspaceSafe ws' ∧
    (∀ e ∈ ws'.pool, e.entityId ≠ badId) ∧
    sib ∈ ws'.pool := by
  rcases hSafe with ⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩
  dsimp only [surgicalDefeatEntity, workspaceSafe]
  have hFiltSum : poolHostSum (ws.pool.filter (fun e => decide (e.entityId ≠ badId))) ≤ poolHostSum ws.pool :=
    poolHostSum_filter_le _ _
  have hFiltLen : (ws.pool.filter (fun e => decide (e.entityId ≠ badId))).length ≤ ws.pool.length :=
    List.length_filter_le _ _
  refine ⟨⟨hUma, hStg, hCons, hSpec, rfl, ?_, ?_, hPf, hSnd⟩, ?_, ?_⟩
  · omega
  · omega
  · intro e he
    rw [List.mem_filter] at he
    simpa using he.2
  · rw [List.mem_filter]
    exact ⟨hSibIn, by simp [hSibId, hNeq]⟩

theorem cf2d_epoch_bump_fences_all_prior_entries
    (ws : Law24Workspace) (hSafe : workspaceSafe ws) :
    let ws' := bumpGraphEpochFence ws
    workspaceSafe ws' ∧
    ws'.liveEpoch = ws.liveEpoch + 1 ∧
    ws'.pool = [] ∧
    ws'.activePrefetchHostBytes = 0 := by
  rcases hSafe with ⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩
  dsimp only [bumpGraphEpochFence]
  refine ⟨⟨hUma, hStg, hCons, hSpec, rfl, Nat.zero_le _, Nat.zero_le _, hPf, hSnd⟩, rfl, rfl, rfl⟩

theorem cf2e_promote_direct_live_zero_fg_disk_and_conserves_gpu
    (ws : Law24Workspace) (live : SevenAxisId) (layout : Emkv2StagingLayout)
    (hSafe : workspaceSafe ws)
    (ws' : Law24Workspace) (fgDiskBytes : Nat)
    (hProm : promoteFanoutDirectLive ws live layout = some (ws', fgDiskBytes)) :
    workspaceSafe ws' ∧
    fgDiskBytes = 0 ∧
    ws'.liveDirtyAfterDecode = false ∧
    ws'.pf1cValid = true ∧
    ws'.liveStateSound = true := by
  unfold promoteFanoutDirectLive at hProm
  cases hFind : ws.pool.find? (fun e => decide (e.entityId = live.entityId)) with
  | none => simp [hFind] at hProm
  | some hit =>
      simp only [hFind] at hProm
      split at hProm
      · cases hStg : ensureReusableStage ws layout.rawLen with
        | none => simp [hStg] at hProm
        | some wsStg =>
            simp only [hStg] at hProm
            injection hProm with hPair
            have hWs : ws' = { wsStg with
              pool := wsStg.pool.filter (fun e => decide (e.entityId ≠ hit.entityId)),
              activePrefetchHostBytes := poolHostSum (wsStg.pool.filter (fun e => decide (e.entityId ≠ hit.entityId))),
              liveMountedEntity := some hit.entityId,
              liveDirtyAfterDecode := false,
              pf1cValid := true,
              liveStateSound := true } := congrArg Prod.fst hPair.symm
            have hFg : fgDiskBytes = 0 := congrArg Prod.snd hPair.symm
            have hStgSafe := (dl1a_reusable_stage_conserves_gpu_and_avoids_realloc ws layout.rawLen hSafe wsStg hStg).1
            rcases hStgSafe with ⟨hUma, hSC, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩
            subst hWs
            subst hFg
            have hFsum := poolHostSum_filter_le (fun e => decide (e.entityId ≠ hit.entityId)) wsStg.pool
            have hFlen := List.length_filter_le (fun e => decide (e.entityId ≠ hit.entityId)) wsStg.pool
            refine ⟨⟨hUma, hSC, hCons, hSpec, rfl, ?_, ?_, rfl, rfl⟩, rfl, rfl, rfl, rfl⟩
            · dsimp only; omega
            · dsimp only; omega
      · cases hProm

theorem cf2f_release_zero_gpu_and_host_leak
    (ws : Law24Workspace) (hSafe : workspaceSafe ws) :
    let ws' := releaseLaw24Workspace ws
    workspaceSafe ws' ∧
    ws'.activeUmaBytes = 0 ∧
    ws'.stageCapBytes = 0 ∧
    ws'.activePrefetchHostBytes = 0 ∧
    ws'.allocatedGpuBytes = ws'.freedGpuBytes := by
  rcases hSafe with ⟨hUma, hStg, hCons, hSpec, hSum, hHost, hLen, hPf, hSnd⟩
  dsimp only [releaseLaw24Workspace, workspaceSafe]
  refine ⟨⟨Nat.zero_le _, Nat.zero_le _, ?_, rfl, rfl, Nat.zero_le _, Nat.zero_le _, hPf, hSnd⟩,
          rfl, rfl, rfl, ?_⟩
  · omega
  · omega

/-! ## 4. Seven Constructive Red-Team Refutations (`[RED-NEG-DL-1..7]`) -/

/-- `[RED-NEG-DL-1]` Direct-to-Live zero-duplicate mount without disk backing is rejected fail-closed. -/
theorem red_neg_dl1_direct_live_without_disk_backing_rejected
    (l : Emkv2StagingLayout) (act slab maxU : Nat) :
    (chooseMountPlan l false false act slab maxU).strategy = .rejectFailClosed := by
  unfold chooseMountPlan
  cases emkv2CpuAdmissible l <;> rfl

/-- `[RED-NEG-DL-2]` Skipping `PF-1c` invalidation breaks `workspaceSafe`. -/
theorem red_neg_dl2_skipping_pf1c_violates_safe (ws : Law24Workspace) :
    ¬ workspaceSafe { ws with pf1cValid := false } := by
  intro h; exact Bool.noConfusion h.2.2.2.2.2.2.2.1

/-- `[RED-NEG-DL-3]` Reusing dirty live GDN/SWA state after decode is forbidden. -/
theorem red_neg_dl3_dirty_live_gdn_cannot_reuse_silently
    (ws : Law24Workspace) (eid : Nat) :
    canReuseLiveWithoutRemount { ws with liveMountedEntity := some eid, liveDirtyAfterDecode := true } eid = false := by
  simp [canReuseLiveWithoutRemount]

/-- `[RED-NEG-DL-4]` Speculative GPU allocation or host budget overflow breaks `workspaceSafe`. -/
theorem red_neg_dl4_speculative_gpu_or_host_overflow_violates_safe (ws : Law24Workspace) :
    ¬ workspaceSafe { ws with speculativeGpuBytes := 1 } ∧
    ¬ workspaceSafe { ws with activePrefetchHostBytes := ws.maxPrefetchHostBytes + 1 } := by
  constructor
  · intro h; have hSpec := h.2.2.2.1; dsimp only at hSpec; omega
  · intro h; have hHost := h.2.2.2.2.2.1; dsimp only at hHost; omega

/-- `[RED-NEG-DL-5]` Defeated branch in causal diamond can NEVER be promoted (zero zombie). -/
theorem red_neg_dl5_defeated_branch_never_promoted
    (ws : Law24Workspace) (live : SevenAxisId) (layout : Emkv2StagingLayout)
    (hDef : ws.defeated.contains live.entityId = true) :
    promoteFanoutDirectLive ws live layout = none := by
  unfold promoteFanoutDirectLive
  cases hFind : ws.pool.find? (fun e => decide (e.entityId = live.entityId)) with
  | none => rfl
  | some hit =>
      have hId : hit.entityId = live.entityId := by
        have hP := List.find?_some hFind
        exact of_decide_eq_true hP
      have hMem : live.entityId ∈ ws.defeated := List.contains_iff_mem.mp hDef
      simp [entryMatchesLive, hId, hMem]

/-- `[RED-NEG-DL-6]` Stale `graph_epoch` or foreign tenant entry can NEVER be promoted. -/
theorem red_neg_dl6_stale_epoch_or_foreign_tenant_never_promoted
    (ws : Law24Workspace) (hit : FanoutPoolEntry) (live : SevenAxisId)
    (hBad : hit.identity.graphEpoch ≠ ws.liveEpoch ∨ hit.identity.tenantId ≠ live.tenantId) :
    (entryMatchesLive hit live ws.defeated && decide (hit.identity.graphEpoch = ws.liveEpoch)) = false := by
  cases hBad with
  | inl hEp => simp [hEp]
  | inr hTn =>
      have hNe : hit.identity ≠ live := fun h => hTn (congrArg SevenAxisId.tenantId h)
      unfold entryMatchesLive
      simp [hNe]

/-- `[RED-NEG-DL-7]` Leaking reusable Shared staging buffer on teardown breaks GPU conservation. -/
theorem red_neg_dl7_leaked_staging_buffer_violates_conservation
    (ws : Law24Workspace) (hPos : 0 < ws.stageCapBytes)
    (hSafe : workspaceSafe ws) :
    let leaked := { ws with activeUmaBytes := 0, freedGpuBytes := ws.freedGpuBytes + ws.activeUmaBytes }
    leaked.allocatedGpuBytes ≠ leaked.freedGpuBytes := by
  rcases hSafe with ⟨_, _, hCons, _, _, _, _, _, _⟩
  dsimp only
  omega

/-! ### Constructive Optimization Refutation & Real Code Contract -/

def directLiveVerifiedAdmit (cfg : Bool × Bool) : Bool :=
  cfg.1 && !cfg.2

def directLiveNaiveAdmit (_cfg : Bool × Bool) : Bool :=
  true

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    a naive mount/reuse policy that permits direct-live mount without disk backing
    (`diskBacked = false`) or silent reuse while live state is dirty (`liveDirty = true`)
    violates the verified Constitutional Law policy in
    `epistemic-direct-mount-fanout-policy.ss`. -/
theorem direct_live_mount_naive_unbacked_and_dirty_reuse_refuted :
    ¬ (∀ cfg, (directLiveVerifiedAdmit cfg == directLiveNaiveAdmit cfg) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [(false, true)]
    directLiveVerifiedAdmit
    directLiveNaiveAdmit
    (fun _ s o => s == o)
    (false, true)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract epistemicDirectMountFanoutContract
  entry:          epistemicDirectMountFanoutEntry
  require_probes: [conformanceProbe "epistemic-direct-mount-fanout:quint-loader-check",
                   goalAttackProbe "epistemic-direct-mount-fanout:goal:direct-live-fused-mount-and-fanout-corner",
                   goalAttackProbe "epistemic-direct-mount-fanout:goal:direct-live-fused-mount-master-safety",
                   optimizationRefuteProbe "epistemic-direct-mount-fanout:attack:epistemic-direct-mount-naive-unbacked-and-dirty-reuse"]
  proves:         [direct_live_mount_naive_unbacked_and_dirty_reuse_refuted]

end RealCodeBinding

end Kontinuum.InferenceContextSystem.DirectLiveCausalFanout
