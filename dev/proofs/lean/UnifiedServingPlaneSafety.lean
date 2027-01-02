/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Pure Core Lean 4 Formal Safety Proofs for ADR-0126 (`REQ-SERV-1..5`):
    Unified Multi-Island Serving Plane, Fail-Closed u32 Tenant Seal (`F12`),
    Dominant UMA Inline/Async Head Governor + 1-Round Surgical CEGAR (`ADR-0114`)
    with `REQ-EMMU-80..81` Context-Ceiling Co-Governance, Native EMMU Cache &
    DRed Feedback Gate (`REQ-IDWR-73..74`), 8-Thread Single-Winner Concurrent
    Resume CAS Race (`F15`), and 3-Island Prefix-Disjoint HTTP/SSE Gateway (`F14`).

  30 public theorems, 0 private lemmas, zero external imports.
-/

namespace Kontinuum.UnifiedServingPlane

def u32Max : Nat := 4294967295
def u32Mod : Nat := 4294967296
def spawnOverheadUsDefault : Nat := 1500
def minAvailFloorMib : Nat := 2048
def maxSpanTokens : Nat := 262144
def minRetentionBps : Nat := 2500
def minRouterMassBps : Nat := 5000
def maxCbfPhysMb : Nat := 512
def maxCbfMtlMb : Nat := 512
def minDarwinHeadroomMb : Nat := 4096

/-- `REQ-SERV-1`: Strictly positive 32-bit unsigned tenant seal (no fallback). -/
def validTenantU32 (d : Nat) : Bool :=
  decide (1 ≤ d ∧ d ≤ u32Max)

def authTenantHTTP (owner req : Nat) : Nat :=
  if validTenantU32 owner && validTenantU32 req && owner == req then 200 else 403

/-- `REQ-SERV-2`: Dominant UMA inline-vs-async Q6_K head dispatch governor (`ADR-0114`). -/
def inlineCostUs (gpuUs lmhUs : Nat) : Nat := gpuUs + lmhUs
def asyncCostUs (gpuUs lmhUs spawnUs : Nat) : Nat := max gpuUs lmhUs + spawnUs

inductive HeadMode | inline | asyncOverlap deriving DecidableEq

def selectHeadMode (gpuUs lmhUs spawnUs : Nat) (auditExact : Bool) : HeadMode :=
  if !auditExact && asyncCostUs gpuUs lmhUs spawnUs < inlineCostUs gpuUs lmhUs then
    HeadMode.asyncOverlap
  else
    HeadMode.inline

def chosenHeadCostUs (gpuUs lmhUs spawnUs : Nat) (auditExact : Bool) : Nat :=
  match selectHeadMode gpuUs lmhUs spawnUs auditExact with
  | HeadMode.inline => inlineCostUs gpuUs lmhUs
  | HeadMode.asyncOverlap => asyncCostUs gpuUs lmhUs spawnUs

structure CegarPlan where
  rounds : Nat
  effDirty : Nat
  effClean : Nat
  requireQ4kLock : Bool

def planCegar (nReqs dirty : Nat) (auditExact : Bool) : CegarPlan :=
  let ed := if auditExact then nReqs else min dirty nReqs
  { rounds := if ed > 0 then 1 else 0
    effDirty := ed
    effClean := nReqs - ed
    requireQ4kLock := decide (ed > 0) }

def ctxGovernorAdmit (ctxTokens availMib retentionBps routerMassBps : Nat) : Bool :=
  decide (1 ≤ ctxTokens ∧ ctxTokens ≤ maxSpanTokens ∧
          availMib ≥ minAvailFloorMib ∧
          retentionBps ≥ minRetentionBps ∧ retentionBps ≤ 10000 ∧
          routerMassBps ≥ minRouterMassBps ∧ routerMassBps ≤ 10000)

/-- `REQ-SERV-3`: Native EMMU Cache & closed-loop feedback admission gate (`REQ-IDWR-73..74`). -/
structure CacheGateInput where
  ownerTenant : Nat
  reqTenant : Nat
  nativeOnly : Bool
  planesDisjoint : Bool
  packRestoreSyscalls : Nat
  rollbackRestoreSyscalls : Nat
  modelReloads : Nat
  auxRouterRamMb : Nat
  peakPhysMb : Nat
  peakMtlMb : Nat
  darwinHeadroomMb : Nat
  retractedAfterCompact : Nat
  nanInfCount : Nat

def evalCacheGate (g : CacheGateInput) : Nat :=
  if authTenantHTTP g.ownerTenant g.reqTenant != 200 then 403
  else if !g.nativeOnly || !g.planesDisjoint then 422
  else if g.packRestoreSyscalls != 0 || g.rollbackRestoreSyscalls != 0 || g.modelReloads != 0 then 422
  else if g.auxRouterRamMb != 0 || g.retractedAfterCompact != 0 || g.nanInfCount != 0 then 422
  else if g.peakPhysMb == 0 || g.peakPhysMb > maxCbfPhysMb ||
          g.peakMtlMb == 0 || g.peakMtlMb > maxCbfMtlMb ||
          g.darwinHeadroomMb < minDarwinHeadroomMb then 429
  else 200

/-- `REQ-SERV-4`: Concurrent Actor-Fanout single-winner wave claim & conservation. -/
inductive WaveState | suspended | resuming | committed | aborted | expired deriving DecidableEq

structure WaveLedger where
  issued : Nat
  suspended : Nat
  resuming : Nat
  committed : Nat
  aborted : Nat
  expired : Nat
  activePins : Nat
  leakedK : Nat

def ledgerConserved (l : WaveLedger) : Prop :=
  l.suspended + l.resuming + l.committed + l.aborted + l.expired = l.issued ∧
  l.activePins ≤ l.suspended + l.resuming ∧
  l.leakedK = 0

def claimStep (st : WaveState) : WaveState × Nat :=
  match st with
  | WaveState.suspended => (WaveState.resuming, 200)
  | s => (s, 409)

def raceBurst (st : WaveState) : Nat → WaveState × Nat × Nat
  | 0 => (st, 0, 0)
  | n + 1 =>
    let (st1, code) := claimStep st
    let (st2, w, r) := raceBurst st1 n
    if code == 200 then (st2, w + 1, r) else (st2, w, r + 1)

/-- `REQ-SERV-5`: 3-island route priority & disjointness model. -/
inductive ServingIsland | islandMicrokernel | islandEmmu | islandIdwr | unmatched
  deriving DecidableEq

inductive RouteKind
  | rServing | rMicroAsync | rMicroCore | rCart | rWave | rTrap | rLook
  | rEmmuWave | rEmmuStream
  | rHealth | rModels | rIdwrTel | rIdwrEmmu | rOpenaiChat
  | rOther
  deriving DecidableEq

def classifyIsland : RouteKind → ServingIsland
  | RouteKind.rServing => ServingIsland.islandMicrokernel
  | RouteKind.rMicroAsync => ServingIsland.islandMicrokernel
  | RouteKind.rMicroCore => ServingIsland.islandMicrokernel
  | RouteKind.rCart => ServingIsland.islandMicrokernel
  | RouteKind.rWave => ServingIsland.islandMicrokernel
  | RouteKind.rTrap => ServingIsland.islandMicrokernel
  | RouteKind.rLook => ServingIsland.islandMicrokernel
  | RouteKind.rEmmuWave => ServingIsland.islandEmmu
  | RouteKind.rEmmuStream => ServingIsland.islandEmmu
  | RouteKind.rHealth => ServingIsland.islandIdwr
  | RouteKind.rModels => ServingIsland.islandIdwr
  | RouteKind.rIdwrTel => ServingIsland.islandIdwr
  | RouteKind.rIdwrEmmu => ServingIsland.islandIdwr
  | RouteKind.rOpenaiChat => ServingIsland.islandIdwr
  | RouteKind.rOther => ServingIsland.unmatched

def dispatchMicroOrder (isAsync isMicro : Bool) : Nat :=
  if isAsync then 1 else if isMicro then 2 else 0

-- ==================== 30 Public Theorems ====================

/-- T01: Zero tenant is strictly rejected (`F12` no fail-open fallback). -/
theorem tenant_zero_rejected : validTenantU32 0 = false := by
  decide

/-- T02: `2^32` high-word zero alias is strictly rejected (`F12`). -/
theorem tenant_u32_mod_rejected : validTenantU32 u32Mod = false := by
  decide

/-- T03: `2^32 + 42` high-word collision probe is strictly rejected (`F12`). -/
theorem tenant_u32_collision_42_rejected :
    authTenantHTTP 42 (u32Mod + 42) = 403 := by
  decide

/-- T04: Valid `u32` tenant embedding modulo `2^32` is strictly injective. -/
theorem valid_tenant_u32_injective (a b : Nat)
    (ha : validTenantU32 a = true) (hb : validTenantU32 b = true)
    (hmod : a % u32Mod = b % u32Mod) : a = b := by
  have ha' : 1 ≤ a ∧ a ≤ u32Max := of_decide_eq_true ha
  have hb' : 1 ≤ b ∧ b ≤ u32Max := of_decide_eq_true hb
  have ham : a % u32Mod = a := Nat.mod_eq_of_lt (by unfold u32Max u32Mod at *; omega)
  have hbm : b % u32Mod = b := Nat.mod_eq_of_lt (by unfold u32Max u32Mod at *; omega)
  omega

/-- T05: Any high-word tenant `>= 2^32` fails validation. -/
theorem tenant_ge_u32_mod_invalid (d : Nat) (hd : d ≥ u32Mod) :
    validTenantU32 d = false := by
  unfold validTenantU32
  apply decide_eq_false
  unfold u32Max u32Mod at *
  omega

/-- T06: Exact valid owner match yields HTTP `200`. -/
theorem auth_valid_owner_ok (d : Nat) (hd : validTenantU32 d = true) :
    authTenantHTTP d d = 200 := by
  simp [authTenantHTTP, hd]

/-- T07: Distinct tenants always yield HTTP `403`. -/
theorem auth_distinct_tenants_403 (a b : Nat) (hne : a ≠ b) :
    authTenantHTTP a b = 403 := by
  unfold authTenantHTTP
  have hbeq : (a == b) = false := beq_false_of_ne hne
  simp [hbeq]

/-- T08: `authTenantHTTP` always rejects `req = 0` regardless of owner (zero default fallback). -/
theorem auth_zero_req_never_200 (owner : Nat) :
    authTenantHTTP owner 0 = 403 := by
  simp [authTenantHTTP, tenant_zero_rejected]

/-- T09: `ADR-0114` Audit-Exact mode strictly locks `HeadMode.inline`. -/
theorem head_audit_exact_locks_inline (gpuUs lmhUs spawnUs : Nat) :
    selectHeadMode gpuUs lmhUs spawnUs true = HeadMode.inline := by
  simp [selectHeadMode]

/-- T10: Audit-Exact chosen cost equals exact inline latency. -/
theorem head_audit_exact_cost_inline (gpuUs lmhUs spawnUs : Nat) :
    chosenHeadCostUs gpuUs lmhUs spawnUs true = inlineCostUs gpuUs lmhUs := by
  simp [chosenHeadCostUs, selectHeadMode]

/-- T11: Nominal UMA head governor strictly dominates fixed inline (`chosen <= inline`). -/
theorem head_nominal_dominates_inline (gpuUs lmhUs spawnUs : Nat) :
    chosenHeadCostUs gpuUs lmhUs spawnUs false ≤ inlineCostUs gpuUs lmhUs := by
  unfold chosenHeadCostUs selectHeadMode
  by_cases h : asyncCostUs gpuUs lmhUs spawnUs < inlineCostUs gpuUs lmhUs
  · simp [h]; omega
  · simp [h]

/-- T12: Nominal UMA head governor strictly dominates fixed async (`chosen <= async`). -/
theorem head_nominal_dominates_async (gpuUs lmhUs spawnUs : Nat) :
    chosenHeadCostUs gpuUs lmhUs spawnUs false ≤ asyncCostUs gpuUs lmhUs spawnUs := by
  unfold chosenHeadCostUs selectHeadMode
  by_cases h : asyncCostUs gpuUs lmhUs spawnUs < inlineCostUs gpuUs lmhUs
  · simp [h]
  · simp [h]; omega

/-- T13: Combined optimality: `chosen <= min(inline, async)` in nominal mode. -/
theorem head_nominal_le_min (gpuUs lmhUs spawnUs : Nat) :
    chosenHeadCostUs gpuUs lmhUs spawnUs false ≤
      min (inlineCostUs gpuUs lmhUs) (asyncCostUs gpuUs lmhUs spawnUs) := by
  exact Nat.le_min.mpr ⟨head_nominal_dominates_inline gpuUs lmhUs spawnUs,
                        head_nominal_dominates_async gpuUs lmhUs spawnUs⟩

/-- T14: Small subspace witness (`gpu=3910, lmh=150, spawn=1500`) selects `inline` (`4060 us`). -/
theorem head_small_subspace_selects_inline :
    selectHeadMode 3910 150 spawnOverheadUsDefault false = HeadMode.inline ∧
    chosenHeadCostUs 3910 150 spawnOverheadUsDefault false = 4060 := by
  decide

/-- T15: Wide subspace witness (`gpu=3910, lmh=3200, spawn=1500`) selects `asyncOverlap` (`5410 us`). -/
theorem head_wide_subspace_selects_async :
    selectHeadMode 3910 3200 spawnOverheadUsDefault false = HeadMode.asyncOverlap ∧
    chosenHeadCostUs 3910 3200 spawnOverheadUsDefault false = 5410 := by
  decide

/-- T16: Async beats inline iff `spawnUs < min(gpuUs, lmhUs)` in nominal mode. -/
theorem head_async_crossover_iff (gpuUs lmhUs spawnUs : Nat) :
    asyncCostUs gpuUs lmhUs spawnUs < inlineCostUs gpuUs lmhUs ↔
      spawnUs < min gpuUs lmhUs := by
  unfold asyncCostUs inlineCostUs
  omega

/-- T17: Surgical CEGAR terminates in strictly `<= 1` round. -/
theorem cegar_rounds_le_one (nReqs dirty : Nat) (auditExact : Bool) :
    (planCegar nReqs dirty auditExact).rounds ≤ 1 := by
  simp only [planCegar]
  by_cases h : (if auditExact = true then nReqs else min dirty nReqs) > 0 <;> simp [h]

/-- T18: Surgical CEGAR preserves exact conservation `effDirty + effClean == nReqs`. -/
theorem cegar_dirty_clean_conservation (nReqs dirty : Nat) (auditExact : Bool) :
    (planCegar nReqs dirty auditExact).effDirty +
    (planCegar nReqs dirty auditExact).effClean = nReqs := by
  unfold planCegar
  dsimp only
  cases auditExact <;> simp <;> omega

/-- T19: Under `auditExact = true` with `nReqs > 0`, all slots escalate (`clean = 0`, `rounds = 1`). -/
theorem cegar_audit_exact_full_lock (nReqs dirty : Nat) (hn : nReqs > 0) :
    (planCegar nReqs dirty true).effDirty = nReqs ∧
    (planCegar nReqs dirty true).effClean = 0 ∧
    (planCegar nReqs dirty true).rounds = 1 ∧
    (planCegar nReqs dirty true).requireQ4kLock = true := by
  unfold planCegar
  simp [hn]

/-- T20: Nominal zero-dirty fast path runs `0` surgical rounds and freezes all slots. -/
theorem cegar_zero_dirty_zero_rounds (nReqs : Nat) :
    (planCegar nReqs 0 false).rounds = 0 ∧
    (planCegar nReqs 0 false).effClean = nReqs ∧
    (planCegar nReqs 0 false).requireQ4kLock = false := by
  unfold planCegar
  simp

/-- T21: `REQ-EMMU-80..81` context governor rejects spans beyond `262,144` tokens. -/
theorem ctx_governor_rejects_overspan (ctx avail ret mass : Nat) (h : ctx > maxSpanTokens) :
    ctxGovernorAdmit ctx avail ret mass = false := by
  simp only [ctxGovernorAdmit, decide_eq_false_iff_not]
  omega

/-- T22: `REQ-EMMU-80..81` context governor rejects RAM below `2,048 MiB`. -/
theorem ctx_governor_rejects_low_ram (ctx avail ret mass : Nat) (h : avail < minAvailFloorMib) :
    ctxGovernorAdmit ctx avail ret mass = false := by
  simp only [ctxGovernorAdmit, decide_eq_false_iff_not]
  omega

/-- T23: Native EMMU Cache gate rejects invalid/mismatched tenant with HTTP `403`. -/
theorem cache_gate_rejects_bad_tenant (g : CacheGateInput)
    (h : authTenantHTTP g.ownerTenant g.reqTenant ≠ 200) :
    evalCacheGate g = 403 := by
  unfold evalCacheGate
  have hne : (authTenantHTTP g.ownerTenant g.reqTenant != 200) = true := bne_iff_ne.mpr h
  simp [hne]

/-- T24: Native EMMU Cache gate rejects any non-zero restore/rollback syscall or reload (`422`). -/
theorem cache_gate_rejects_syscall_or_reload (g : CacheGateInput)
    (ht : authTenantHTTP g.ownerTenant g.reqTenant = 200)
    (hn : g.nativeOnly = true) (hp : g.planesDisjoint = true)
    (hs : g.packRestoreSyscalls ≠ 0 ∨ g.rollbackRestoreSyscalls ≠ 0 ∨ g.modelReloads ≠ 0) :
    evalCacheGate g = 422 := by
  unfold evalCacheGate
  simp only [ht, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte, hn, hp, Bool.not_true,
             Bool.or_self]
  rcases hs with h1 | h2 | h3
  · simp [bne_iff_ne.mpr h1]
  · simp [bne_iff_ne.mpr h2]
  · simp [bne_iff_ne.mpr h3]

/-- T25: Native EMMU Cache gate rejects Darwin headroom `< 4096 MiB` (`429`). -/
theorem cache_gate_rejects_low_darwin (g : CacheGateInput)
    (ht : authTenantHTTP g.ownerTenant g.reqTenant = 200)
    (hn : g.nativeOnly = true) (hp : g.planesDisjoint = true)
    (hs1 : g.packRestoreSyscalls = 0) (hs2 : g.rollbackRestoreSyscalls = 0)
    (hs3 : g.modelReloads = 0) (ha : g.auxRouterRamMb = 0)
    (hr : g.retractedAfterCompact = 0) (hf : g.nanInfCount = 0)
    (hd : g.darwinHeadroomMb < minDarwinHeadroomMb) :
    evalCacheGate g = 429 := by
  unfold evalCacheGate
  simp [ht, hn, hp, hs1, hs2, hs3, ha, hr, hf, hd]

/-- T26: Non-suspended wave accepts zero winners under any `n`-worker burst (`0` wins, `n` `409`s). -/
theorem race_burst_non_suspended (st : WaveState) (hne : st ≠ WaveState.suspended) (n : Nat) :
    raceBurst st n = (st, 0, n) := by
  induction n with
  | zero => rfl
  | succ k ih =>
    unfold raceBurst
    cases st with
    | suspended => exact absurd rfl hne
    | resuming => simp [claimStep, ih]
    | committed => simp [claimStep, ih]
    | aborted => simp [claimStep, ih]
    | expired => simp [claimStep, ih]

/-- T27: For ANY `n >= 1` concurrent workers racing a suspended wave, EXACTLY `1` wins (`200`) and `n - 1` get `409`. -/
theorem race_burst_exact_single_winner (n : Nat) (hn : n ≥ 1) :
    raceBurst WaveState.suspended n = (WaveState.resuming, 1, n - 1) := by
  cases n with
  | zero => omega
  | succ k =>
    unfold raceBurst claimStep
    have hrest := race_burst_non_suspended WaveState.resuming (by decide) k
    simp [hrest]

/-- T28: Concrete 8-thread Actor-Fanout spin-barrier race yields `(resuming, 1, 7)`. -/
theorem race_burst_8_threads_1_win_7_reject :
    raceBurst WaveState.suspended 8 = (WaveState.resuming, 1, 7) := by
  decide

/-- T29: Wave ledger conservation holds through claim (`suspended -> resuming`) and commit/abort. -/
theorem ledger_claim_and_commit_conserved (l : WaveLedger) (hc : ledgerConserved l)
    (hs : l.suspended ≥ 1) (dropPin : Bool) :
    let l1 : WaveLedger := { l with suspended := l.suspended - 1, resuming := l.resuming + 1 }
    let l2 : WaveLedger :=
      { l1 with
        resuming := l1.resuming - 1
        committed := l1.committed + 1
        activePins := if dropPin then l1.activePins - 1 else min l1.activePins (l1.suspended + (l1.resuming - 1)) }
    ledgerConserved l1 ∧ ledgerConserved l2 := by
  rcases hc with ⟨hsum, hpin, hleak⟩
  dsimp only [ledgerConserved]
  constructor
  · exact ⟨by omega, by omega, hleak⟩
  · refine ⟨by omega, ?_, hleak⟩
    cases dropPin <;> simp <;> omega

/-- T30: `/v1/microkernel/async/*` is never shadowed by `/v1/microkernel/*`, and the 3 islands are distinct. -/
theorem multi_island_dispatch_priority_and_disjoint :
    dispatchMicroOrder true true = 1 ∧
    dispatchMicroOrder false true = 2 ∧
    classifyIsland RouteKind.rMicroAsync ≠ classifyIsland RouteKind.rEmmuWave ∧
    classifyIsland RouteKind.rEmmuWave ≠ classifyIsland RouteKind.rOpenaiChat ∧
    classifyIsland RouteKind.rMicroAsync ≠ classifyIsland RouteKind.rOpenaiChat := by
  decide

end Kontinuum.UnifiedServingPlane
