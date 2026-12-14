/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Namespace: tao3k/kontinuum/proofs/lean/cluster-traffic-governance-sync-safety
Feature: Machine-checked safety proofs for native std/sync cluster traffic
  governance, lossless bounded FIFO token-bucket fairness with shared overflow
  fallback, zero token burn on priority load-shedding, epoch-fenced Bresenham
  canary scheduling, and fail-closed admin reload guards.

Complete machine-checked proofs with zero external imports and zero unproven
obligations.
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace ClusterTrafficGovernanceSyncSafety

/-- Fixed-point milli-token unit representing one full request token. -/
def tokenUnitMilli : Nat := 1000

/-- Maximum allowed Bresenham canary weight percentage. -/
def canaryWeightPercentMax : Nat := 100

/-- Request priority class aligned with K8s GIE InferenceObjective semantics. -/
inductive TrafficPriority where
  | critical
  | standard
  | sheddable
  deriving DecidableEq, Repr

/-- Red-Team Model A: Legacy arbitrary hash-order eviction on table saturation. -/
def legacyEvictFirst (buckets : List (Nat × Nat)) (maxBuckets : Nat) : List (Nat × Nat) :=
  if buckets.length >= maxBuckets then buckets.tail else buckets

/-- Red-Team Counterexample A: Legacy eviction drops an actively throttled
    tenant (0 milli-tokens) to admit a synthetic key, resetting the throttled
    tenant back to full burst on its next request (rate-limit bypass). -/
theorem legacyArbitraryEviction_resetsThrottledTenant :
    let throttledTid : Nat := 7
    let saturated : List (Nat × Nat) := [(throttledTid, 0), (8, 500)]
    let afterEvict := legacyEvictFirst saturated 2
    ¬ (∃ tok, (throttledTid, tok) ∈ afterEvict) := by
  dsimp only
  intro ⟨tok, hMem⟩
  simp [legacyEvictFirst] at hMem

/-- Red-Team Model B: Legacy admission deducts a tenant token before checking
    sheddable overload, burning tokens on 503 rejections. -/
def legacyAdmitDeductFirst (tokensMilli : Nat) (isSheddable overloaded : Bool) : Nat × Bool :=
  if tokensMilli < tokenUnitMilli then
    (tokensMilli, false)
  else
    let afterDeduct := tokensMilli - tokenUnitMilli
    if isSheddable && overloaded then (afterDeduct, false) else (afterDeduct, true)

/-- Red-Team Counterexample B: A tenant with 1 token sending a sheddable request
    during overload gets 503 AND loses its token, starving its immediately
    following critical request into 429 rejection. -/
theorem legacySheddableBurn_starvesCritical :
    let stepOne := legacyAdmitDeductFirst tokenUnitMilli true true
    let stepTwo := legacyAdmitDeductFirst stepOne.1 false true
    stepOne.2 = false ∧ stepTwo.2 = false := by
  decide

/-- Red-Team Model C: Legacy split-lock canary step applies a stale weight to an
    accumulator that was concurrently reset by a weight-zero update. -/
def legacyStaleBresenhamStep (accAfterReset staleWeight : Nat) : Nat :=
  let nxt := accAfterReset + staleWeight
  if nxt >= canaryWeightPercentMax then nxt - canaryWeightPercentMax else nxt

/-- Red-Team Counterexample C: Concurrent set-canary to weight 0 resets acc to 0,
    yet a concurrent stale apply-canary step pollutes acc to 60. -/
theorem legacyStaleCanaryStep_corruptsNewEpoch :
    legacyStaleBresenhamStep 0 60 ≠ 0 := by
  decide

/-- Exact integer Bresenham accumulator transition. -/
def bresenhamNextAcc (acc weight : Nat) : Nat :=
  let nxt := acc + weight
  if nxt >= canaryWeightPercentMax then nxt - canaryWeightPercentMax else nxt

theorem bresenhamStep_preservesBound (acc weight : Nat)
    (hAcc : acc < canaryWeightPercentMax) (hWeight : weight <= canaryWeightPercentMax) :
    bresenhamNextAcc acc weight < canaryWeightPercentMax := by
  unfold bresenhamNextAcc canaryWeightPercentMax at *
  dsimp only
  split <;> omega

/-- Reclaim at most one oldest FIFO entry ONLY if it is already fully refilled
    (`tok >= burstMilli`), guaranteeing zero eviction of actively throttled tenants. -/
def reclaimOldestFull (burstMilli : Nat) : List (Nat × Nat) → List (Nat × Nat)
  | [] => []
  | (tid, tok) :: rest =>
      if tok >= burstMilli then rest
      else (tid, tok) :: reclaimOldestFull burstMilli rest

theorem reclaimOldestFull_length_le (burstMilli : Nat) (xs : List (Nat × Nat)) :
    (reclaimOldestFull burstMilli xs).length <= xs.length := by
  induction xs with
  | nil => simp [reclaimOldestFull]
  | cons hd tl ih =>
      rcases hd with ⟨tid, tok⟩
      simp only [reclaimOldestFull]
      split
      · simp
      · simp only [List.length_cons]
        omega

theorem reclaimOldestFull_preservesBound (burstMilli : Nat) (xs : List (Nat × Nat))
    (hAll : ∀ p ∈ xs, p.2 <= burstMilli) :
    ∀ p ∈ reclaimOldestFull burstMilli xs, p.2 <= burstMilli := by
  induction xs with
  | nil => intro p hp; simp [reclaimOldestFull] at hp
  | cons hd tl ih =>
      rcases hd with ⟨tid, tok⟩
      intro p hp
      simp only [reclaimOldestFull] at hp
      split at hp
      · exact hAll p (List.mem_cons_of_mem _ hp)
      · rcases List.mem_cons.mp hp with rfl | hMem
        · exact hAll (tid, tok) (List.mem_cons_self ..)
        · exact ih (fun q hq => hAll q (List.mem_cons_of_mem _ hq)) p hMem

theorem reclaimOldestFull_preservesThrottled (burstMilli tid tok : Nat) (xs : List (Nat × Nat))
    (hMem : (tid, tok) ∈ xs) (hThrot : tok < burstMilli) :
    (tid, tok) ∈ reclaimOldestFull burstMilli xs := by
  induction xs with
  | nil => cases hMem
  | cons hd tl ih =>
      rcases hd with ⟨k, v⟩
      simp only [reclaimOldestFull]
      rcases List.mem_cons.mp hMem with hEq | hTail
      · cases hEq
        have hNotFull : ¬ (tok >= burstMilli) := by omega
        simp [hNotFull]
      · split
        · exact hTail
        · exact List.mem_cons_of_mem _ (ih hTail)

/-- Update an existing tenant's milli-token balance in place without changing length. -/
def updateBucket (tid newTok : Nat) : List (Nat × Nat) → List (Nat × Nat)
  | [] => []
  | (k, v) :: rest =>
      if k = tid then (k, newTok) :: rest
      else (k, v) :: updateBucket tid newTok rest

theorem updateBucket_length (tid newTok : Nat) (xs : List (Nat × Nat)) :
    (updateBucket tid newTok xs).length = xs.length := by
  induction xs with
  | nil => rfl
  | cons hd tl ih =>
      rcases hd with ⟨k, v⟩
      simp only [updateBucket]
      split <;> simp [ih]

theorem updateBucket_preservesBound (tid newTok burstMilli : Nat) (xs : List (Nat × Nat))
    (hNew : newTok <= burstMilli) (hAll : ∀ p ∈ xs, p.2 <= burstMilli) :
    ∀ p ∈ updateBucket tid newTok xs, p.2 <= burstMilli := by
  induction xs with
  | nil => intro p hp; simp [updateBucket] at hp
  | cons hd tl ih =>
      rcases hd with ⟨k, v⟩
      intro p hp
      simp only [updateBucket] at hp
      split at hp
      · rcases List.mem_cons.mp hp with rfl | hTail
        · exact hNew
        · exact hAll p (List.mem_cons_of_mem _ hTail)
      · rcases List.mem_cons.mp hp with rfl | hTail
        · exact hAll (k, v) (List.mem_cons_self ..)
        · exact ih (fun q hq => hAll q (List.mem_cons_of_mem _ hq)) p hTail

theorem updateBucket_preservesOther (tid other newTok tok : Nat) (xs : List (Nat × Nat))
    (hNe : other ≠ tid) (hMem : (other, tok) ∈ xs) :
    (other, tok) ∈ updateBucket tid newTok xs := by
  induction xs with
  | nil => cases hMem
  | cons hd tl ih =>
      rcases hd with ⟨k, v⟩
      simp only [updateBucket]
      rcases List.mem_cons.mp hMem with hEq | hTail
      · cases hEq
        have hNotEq : ¬ (other = tid) := hNe
        simp [hNotEq]
      · split
        · exact List.mem_cons_of_mem _ hTail
        · exact List.mem_cons_of_mem _ (ih hTail)

/-- Lookup a tenant's milli-token balance. -/
def lookupBucket (tid : Nat) : List (Nat × Nat) → Option Nat
  | [] => none
  | (k, v) :: rest => if k = tid then some v else lookupBucket tid rest

/-- Clamp all bucket balances after a burst-reduction reload. -/
def clampBuckets (newBurst : Nat) : List (Nat × Nat) → List (Nat × Nat)
  | [] => []
  | (k, v) :: rest => (k, min v newBurst) :: clampBuckets newBurst rest

theorem clampBuckets_length (newBurst : Nat) (xs : List (Nat × Nat)) :
    (clampBuckets newBurst xs).length = xs.length := by
  induction xs with
  | nil => rfl
  | cons hd tl ih =>
      rcases hd with ⟨k, v⟩
      simp [clampBuckets, ih]

theorem clampBuckets_bound (newBurst : Nat) (xs : List (Nat × Nat)) :
    ∀ p ∈ clampBuckets newBurst xs, p.2 <= newBurst := by
  induction xs with
  | nil => intro p hp; simp [clampBuckets] at hp
  | cons hd tl ih =>
      rcases hd with ⟨k, v⟩
      intro p hp
      simp only [clampBuckets] at hp
      rcases List.mem_cons.mp hp with rfl | hTail
      · exact Nat.min_le_right v newBurst
      · exact ih p hTail

/-- Blue-Team State Model for Cluster Traffic Governance. -/
structure TrafficGovState where
  maxBuckets : Nat
  burstMilli : Nat
  shedLimit : Nat
  inflight : Nat
  buckets : List (Nat × Nat)
  overflowMilli : Nat
  protoEpoch : Nat
  canaryEpoch : Nat
  canaryTargetActive : Bool
  canaryWeight : Nat
  canaryAcc : Nat
  staleAborts : Nat
  overflowHits : Nat
  shedCount : Nat
  rateLimitCount : Nat
  firewallRejects : Nat
  deriving Repr

/-- Core Safety Invariant across all concurrent governance transitions. -/
def GovInv (s : TrafficGovState) : Prop :=
  s.maxBuckets > 0 ∧
  s.burstMilli >= tokenUnitMilli ∧
  s.buckets.length <= s.maxBuckets ∧
  s.overflowMilli <= s.burstMilli ∧
  (∀ p ∈ s.buckets, p.2 <= s.burstMilli) ∧
  s.canaryWeight <= canaryWeightPercentMax ∧
  s.canaryAcc < canaryWeightPercentMax ∧
  (s.canaryTargetActive = false → s.canaryWeight = 0)

/-- Initial governance state. -/
def initGovState (maxBuckets burstMilli shedLimit : Nat) : TrafficGovState :=
  { maxBuckets := maxBuckets
    burstMilli := burstMilli
    shedLimit := shedLimit
    inflight := 0
    buckets := []
    overflowMilli := burstMilli
    protoEpoch := 1
    canaryEpoch := 1
    canaryTargetActive := false
    canaryWeight := 0
    canaryAcc := 0
    staleAborts := 0
    overflowHits := 0
    shedCount := 0
    rateLimitCount := 0
    firewallRejects := 0 }

theorem initGovState_satisfiesInv (maxBuckets burstMilli shedLimit : Nat)
    (hMax : maxBuckets > 0) (hBurst : burstMilli >= tokenUnitMilli) :
    GovInv (initGovState maxBuckets burstMilli shedLimit) := by
  refine ⟨hMax, hBurst, ?_, Nat.le_refl _, ?_, ?_, ?_, ?_⟩
  · simp [initGovState]
  · intro p hp; simp [initGovState] at hp
  · simp [initGovState, canaryWeightPercentMax]
  · simp [initGovState, canaryWeightPercentMax]
  · intro _; rfl

/-- Atomic actions on the converged traffic governance state machine. -/
inductive GovAction where
  | enterInflight
  | leaveInflight
  | admitTenant (tid : Nat) (prio : TrafficPriority) (refillMilli : Nat)
  | setCanary (targetActive : Bool) (weight : Nat) (targetSafe : Bool)
  | stepCanary (observedEpoch : Nat)
  | reloadProto (newBurstMilli newShedLimit newWeight : Nat)
      (pathSafe headersSafe resetBuckets : Bool)
  deriving Repr

/-- Conditional lossless reclamation when the bucket table is at capacity. -/
def maybeReclaimBuckets (maxBuckets burstMilli : Nat) (xs : List (Nat × Nat)) : List (Nat × Nat) :=
  if xs.length >= maxBuckets then reclaimOldestFull burstMilli xs else xs

theorem maybeReclaimBuckets_length_le (maxBuckets burstMilli : Nat) (xs : List (Nat × Nat))
    (hLen : xs.length <= maxBuckets) :
    (maybeReclaimBuckets maxBuckets burstMilli xs).length <= maxBuckets := by
  unfold maybeReclaimBuckets
  split
  · exact Nat.le_trans (reclaimOldestFull_length_le burstMilli xs) hLen
  · exact hLen

theorem maybeReclaimBuckets_preservesBound (maxBuckets burstMilli : Nat) (xs : List (Nat × Nat))
    (hAll : ∀ p ∈ xs, p.2 <= burstMilli) :
    ∀ p ∈ maybeReclaimBuckets maxBuckets burstMilli xs, p.2 <= burstMilli := by
  unfold maybeReclaimBuckets
  split
  · exact reclaimOldestFull_preservesBound burstMilli xs hAll
  · exact hAll

theorem maybeReclaimBuckets_preservesThrottled (maxBuckets burstMilli tid tok : Nat)
    (xs : List (Nat × Nat)) (hMem : (tid, tok) ∈ xs) (hThrot : tok < burstMilli) :
    (tid, tok) ∈ maybeReclaimBuckets maxBuckets burstMilli xs := by
  unfold maybeReclaimBuckets
  split
  · exact reclaimOldestFull_preservesThrottled burstMilli tid tok xs hMem hThrot
  · exact hMem

/-- Exact transition function preserving GovInv. -/
def applyGovAction (s : TrafficGovState) (act : GovAction) : TrafficGovState :=
  match act with
  | .enterInflight =>
      { s with inflight := s.inflight + 1 }
  | .leaveInflight =>
      { s with inflight := s.inflight - 1 }
  | .admitTenant tid prio refillMilli =>
      let wouldShed : Bool := (prio == TrafficPriority.sheddable) && (s.inflight >= s.shedLimit)
      match lookupBucket tid s.buckets with
      | some cur =>
          let refilled := min s.burstMilli (cur + refillMilli)
          if refilled < tokenUnitMilli then
            { s with
              buckets := updateBucket tid refilled s.buckets
              rateLimitCount := s.rateLimitCount + 1 }
          else if wouldShed then
            -- Zero token burn on priority load-shed: preserve refilled balance!
            { s with
              buckets := updateBucket tid refilled s.buckets
              shedCount := s.shedCount + 1 }
          else
            { s with
              buckets := updateBucket tid (refilled - tokenUnitMilli) s.buckets }
      | none =>
          -- New tenant: try lossless reclamation of oldest full bucket if at capacity.
          let cleaned := maybeReclaimBuckets s.maxBuckets s.burstMilli s.buckets
          if cleaned.length < s.maxBuckets then
            if wouldShed then
              -- Do not burn a token on 503; insert at full burst.
              { s with
                buckets := cleaned ++ [(tid, s.burstMilli)]
                shedCount := s.shedCount + 1 }
            else
              { s with
                buckets := cleaned ++ [(tid, s.burstMilli - tokenUnitMilli)] }
          else
            -- Saturated with actively throttled tenants: NEVER evict a throttled tenant;
            -- charge dedicated shared overflow bucket instead.
            let ovRefilled := min s.burstMilli (s.overflowMilli + refillMilli)
            if ovRefilled < tokenUnitMilli then
              { s with
                buckets := cleaned
                overflowMilli := ovRefilled
                overflowHits := s.overflowHits + 1
                rateLimitCount := s.rateLimitCount + 1 }
            else if wouldShed then
              { s with
                buckets := cleaned
                overflowMilli := ovRefilled
                overflowHits := s.overflowHits + 1
                shedCount := s.shedCount + 1 }
            else
              { s with
                buckets := cleaned
                overflowMilli := ovRefilled - tokenUnitMilli
                overflowHits := s.overflowHits + 1 }
  | .setCanary targetActive weight targetSafe =>
      if (!targetSafe) || (weight > canaryWeightPercentMax) || (weight > 0 && !targetActive) then
        { s with firewallRejects := s.firewallRejects + 1 }
      else
        { s with
          canaryEpoch := s.canaryEpoch + 1
          canaryTargetActive := targetActive
          canaryWeight := if targetActive then weight else 0
          canaryAcc := 0 }
  | .stepCanary observedEpoch =>
      if observedEpoch != s.canaryEpoch then
        { s with staleAborts := s.staleAborts + 1 }
      else
        { s with canaryAcc := bresenhamNextAcc s.canaryAcc s.canaryWeight }
  | .reloadProto newBurstMilli newShedLimit newWeight pathSafe headersSafe resetBuckets =>
      if (!pathSafe) || (!headersSafe) || (newBurstMilli < tokenUnitMilli) ||
         (newWeight > canaryWeightPercentMax) then
        { s with firewallRejects := s.firewallRejects + 1 }
      else
        let effWeight := if s.canaryTargetActive then newWeight else 0
        let weightChanged := effWeight != s.canaryWeight
        let nextBuckets := if resetBuckets then [] else clampBuckets newBurstMilli s.buckets
        let nextOverflow := if resetBuckets then newBurstMilli else min s.overflowMilli newBurstMilli
        { s with
          burstMilli := newBurstMilli
          shedLimit := newShedLimit
          buckets := nextBuckets
          overflowMilli := nextOverflow
          protoEpoch := s.protoEpoch + 1
          canaryEpoch := if weightChanged then s.canaryEpoch + 1 else s.canaryEpoch
          canaryWeight := effWeight
          canaryAcc := if weightChanged then 0 else s.canaryAcc }

/-- Helper lemma: appending one bounded bucket preserves bucket bound. -/
theorem appendBucket_preservesBound (burstMilli tid tok : Nat) (xs : List (Nat × Nat))
    (hAll : ∀ p ∈ xs, p.2 <= burstMilli) (hTok : tok <= burstMilli) :
    ∀ p ∈ xs ++ [(tid, tok)], p.2 <= burstMilli := by
  intro p hp
  rcases List.mem_append.mp hp with hL | hR
  · exact hAll p hL
  · simp only [List.mem_singleton] at hR
    rw [hR]
    exact hTok

/-- Inductive preservation theorem: every single action preserves GovInv. -/
theorem applyGovAction_preservesInv (s : TrafficGovState) (act : GovAction)
    (hInv : GovInv s) : GovInv (applyGovAction s act) := by
  rcases hInv with ⟨hMax, hBurst, hLen, hOv, hAll, hW, hAcc, hTgt⟩
  cases act with
  | enterInflight =>
      exact ⟨hMax, hBurst, hLen, hOv, hAll, hW, hAcc, hTgt⟩
  | leaveInflight =>
      exact ⟨hMax, hBurst, hLen, hOv, hAll, hW, hAcc, hTgt⟩
  | admitTenant tid prio refillMilli =>
      dsimp only [applyGovAction]
      cases hLook : lookupBucket tid s.buckets with
      | some cur =>
          dsimp only
          split
          · refine ⟨hMax, hBurst, ?_, hOv, ?_, hW, hAcc, hTgt⟩
            · rw [updateBucket_length]; exact hLen
            · exact updateBucket_preservesBound tid _ s.burstMilli s.buckets (Nat.min_le_left _ _) hAll
          · split
            · refine ⟨hMax, hBurst, ?_, hOv, ?_, hW, hAcc, hTgt⟩
              · rw [updateBucket_length]; exact hLen
              · exact updateBucket_preservesBound tid _ s.burstMilli s.buckets (Nat.min_le_left _ _) hAll
            · refine ⟨hMax, hBurst, ?_, hOv, ?_, hW, hAcc, hTgt⟩
              · rw [updateBucket_length]; exact hLen
              · have hSub : min s.burstMilli (cur + refillMilli) - tokenUnitMilli <= s.burstMilli :=
                  Nat.le_trans (Nat.sub_le _ _) (Nat.min_le_left _ _)
                exact updateBucket_preservesBound tid _ s.burstMilli s.buckets hSub hAll
      | none =>
          dsimp only
          have hCleanLen := maybeReclaimBuckets_length_le s.maxBuckets s.burstMilli s.buckets hLen
          have hCleanAll := maybeReclaimBuckets_preservesBound s.maxBuckets s.burstMilli s.buckets hAll
          split
          · rename_i hLt
            split
            · refine ⟨hMax, hBurst, ?_, hOv, ?_, hW, hAcc, hTgt⟩
              · simp only [List.length_append, List.length_singleton]; omega
              · exact appendBucket_preservesBound s.burstMilli tid s.burstMilli _ hCleanAll (Nat.le_refl _)
            · refine ⟨hMax, hBurst, ?_, hOv, ?_, hW, hAcc, hTgt⟩
              · simp only [List.length_append, List.length_singleton]; omega
              · exact appendBucket_preservesBound s.burstMilli tid (s.burstMilli - tokenUnitMilli) _ hCleanAll (Nat.sub_le _ _)
          · split
            · exact ⟨hMax, hBurst, hCleanLen, Nat.min_le_left _ _, hCleanAll, hW, hAcc, hTgt⟩
            · split
              · exact ⟨hMax, hBurst, hCleanLen, Nat.min_le_left _ _, hCleanAll, hW, hAcc, hTgt⟩
              · have hOvSub : min s.burstMilli (s.overflowMilli + refillMilli) - tokenUnitMilli <= s.burstMilli :=
                  Nat.le_trans (Nat.sub_le _ _) (Nat.min_le_left _ _)
                exact ⟨hMax, hBurst, hCleanLen, hOvSub, hCleanAll, hW, hAcc, hTgt⟩
  | setCanary targetActive weight targetSafe =>
      dsimp only [applyGovAction]
      split
      · exact ⟨hMax, hBurst, hLen, hOv, hAll, hW, hAcc, hTgt⟩
      · rename_i hNotBad
        have hWLe : weight <= canaryWeightPercentMax := by
          by_cases h : weight <= canaryWeightPercentMax
          · exact h
          · exfalso
            apply hNotBad
            have hDec : decide (weight > canaryWeightPercentMax) = true := decide_eq_true (by omega)
            simp [hDec]
        refine ⟨hMax, hBurst, hLen, hOv, hAll, ?_, ?_, ?_⟩
        · cases targetActive <;> simp [canaryWeightPercentMax] at hWLe ⊢ <;> omega
        · simp [canaryWeightPercentMax]
        · intro hFalse; dsimp only at hFalse ⊢; rw [hFalse]; rfl
  | stepCanary observedEpoch =>
      dsimp only [applyGovAction]
      split
      · exact ⟨hMax, hBurst, hLen, hOv, hAll, hW, hAcc, hTgt⟩
      · exact ⟨hMax, hBurst, hLen, hOv, hAll, hW, bresenhamStep_preservesBound s.canaryAcc s.canaryWeight hAcc hW, hTgt⟩
  | reloadProto newBurstMilli newShedLimit newWeight pathSafe headersSafe resetBuckets =>
      dsimp only [applyGovAction]
      split
      · exact ⟨hMax, hBurst, hLen, hOv, hAll, hW, hAcc, hTgt⟩
      · rename_i hNotBad
        have hNewBurst : newBurstMilli >= tokenUnitMilli := by
          by_cases h : newBurstMilli >= tokenUnitMilli
          · exact h
          · exfalso
            apply hNotBad
            have hDec : decide (newBurstMilli < tokenUnitMilli) = true := decide_eq_true (by omega)
            simp [hDec]
        have hNewW : newWeight <= canaryWeightPercentMax := by
          by_cases h : newWeight <= canaryWeightPercentMax
          · exact h
          · exfalso
            apply hNotBad
            have hDec : decide (newWeight > canaryWeightPercentMax) = true := decide_eq_true (by omega)
            simp [hDec]
        refine ⟨hMax, hNewBurst, ?_, ?_, ?_, ?_, ?_, ?_⟩
        · cases resetBuckets
          · simp [clampBuckets_length, hLen]
          · simp
        · cases resetBuckets
          · exact Nat.min_le_right s.overflowMilli newBurstMilli
          · exact Nat.le_refl newBurstMilli
        · cases resetBuckets
          · exact clampBuckets_bound newBurstMilli s.buckets
          · intro p hp; simp at hp
        · cases s.canaryTargetActive <;> simp [canaryWeightPercentMax] at hNewW ⊢ <;> omega
        · dsimp only
          by_cases hWc : ((if s.canaryTargetActive = true then newWeight else 0) != s.canaryWeight) = true
          · simp [hWc, canaryWeightPercentMax]
          · simp [hWc]; exact hAcc
        · intro hFalse; dsimp only at hFalse ⊢; rw [hFalse]; rfl

/-- Multi-step trace execution. -/
def applyGovTrace (s : TrafficGovState) (trace : List GovAction) : TrafficGovState :=
  trace.foldl applyGovAction s

theorem govTrace_preservesInv (s : TrafficGovState) (trace : List GovAction)
    (hInv : GovInv s) : GovInv (applyGovTrace s trace) := by
  induction trace generalizing s with
  | nil => exact hInv
  | cons act rest ih =>
      exact ih (applyGovAction s act) (applyGovAction_preservesInv s act hInv)

theorem reachableGovState_satisfiesInv (maxBuckets burstMilli shedLimit : Nat)
    (hMax : maxBuckets > 0) (hBurst : burstMilli >= tokenUnitMilli)
    (trace : List GovAction) :
    GovInv (applyGovTrace (initGovState maxBuckets burstMilli shedLimit) trace) :=
  govTrace_preservesInv _ trace (initGovState_satisfiesInv maxBuckets burstMilli shedLimit hMax hBurst)

/-- Key Blue-Team Theorem A (Zero Rate-Limit Bypass):
    An actively throttled tenant (`tok < burstMilli`) is NEVER evicted when
    another tenant arrives, even when the table is at maximum capacity. -/
theorem throttledTenant_neverEvictedByNewTenant
    (s : TrafficGovState) (victimTid attackerTid tok refillMilli : Nat) (prio : TrafficPriority)
    (hNe : victimTid ≠ attackerTid)
    (hMem : (victimTid, tok) ∈ s.buckets)
    (hThrot : tok < s.burstMilli) :
    (victimTid, tok) ∈ (applyGovAction s (GovAction.admitTenant attackerTid prio refillMilli)).buckets := by
  dsimp only [applyGovAction]
  cases hLook : lookupBucket attackerTid s.buckets with
  | some cur =>
      dsimp only
      split
      · exact updateBucket_preservesOther attackerTid victimTid _ tok s.buckets hNe hMem
      · split
        · exact updateBucket_preservesOther attackerTid victimTid _ tok s.buckets hNe hMem
        · exact updateBucket_preservesOther attackerTid victimTid _ tok s.buckets hNe hMem
  | none =>
      dsimp only
      have hCleanMem := maybeReclaimBuckets_preservesThrottled s.maxBuckets s.burstMilli victimTid tok s.buckets hMem hThrot
      split
      · split
        · exact List.mem_append_left _ hCleanMem
        · exact List.mem_append_left _ hCleanMem
      · split
        · exact hCleanMem
        · split
          · exact hCleanMem
          · exact hCleanMem

/-- Key Blue-Team Theorem B (Zero Token Burn on 503 Priority Load-Shed):
    When an already-tracked tenant sends a sheddable request while the cluster
    is at or above `shedLimit` and the tenant has at least `tokenUnitMilli`,
    its token balance is NOT deducted (preserving tokens for critical traffic). -/
theorem sheddableReject_preservesTenantTokens
    (s : TrafficGovState) (tid cur refillMilli : Nat)
    (hLook : lookupBucket tid s.buckets = some cur)
    (hOver : s.inflight >= s.shedLimit)
    (hHasTok : min s.burstMilli (cur + refillMilli) >= tokenUnitMilli) :
    (applyGovAction s (GovAction.admitTenant tid TrafficPriority.sheddable refillMilli)).buckets =
      updateBucket tid (min s.burstMilli (cur + refillMilli)) s.buckets := by
  dsimp only [applyGovAction]
  rw [hLook]
  have hNotLt : ¬ (min s.burstMilli (cur + refillMilli) < tokenUnitMilli) := by omega
  simp [hNotLt, hOver]

/-- Key Blue-Team Theorem C (Epoch-Fenced Canary Accumulator Integrity):
    A stale canary step from an older epoch NEVER mutates `canaryAcc`. -/
theorem staleCanaryStep_neverMutatesAccumulator
    (s : TrafficGovState) (obsEpoch : Nat) (hStale : obsEpoch ≠ s.canaryEpoch) :
    (applyGovAction s (GovAction.stepCanary obsEpoch)).canaryAcc = s.canaryAcc := by
  dsimp only [applyGovAction]
  have hNe : (obsEpoch != s.canaryEpoch) = true := by
    simp [bne_iff_ne, hStale]
  simp [hNe]

/-- Key Blue-Team Theorem D (Fail-Closed Admin Reload Firewall):
    An unsafe reload path or unsafe header NEVER advances `protoEpoch`. -/
theorem unsafeReload_neverAdvancesProtoEpoch
    (s : TrafficGovState) (nb ns nw : Nat) (pathSafe headersSafe resetB : Bool)
    (hUnsafe : pathSafe = false ∨ headersSafe = false) :
    (applyGovAction s (GovAction.reloadProto nb ns nw pathSafe headersSafe resetB)).protoEpoch = s.protoEpoch := by
  dsimp only [applyGovAction]
  rcases hUnsafe with rfl | rfl <;> simp

/-- Key Blue-Team Theorem E (Monotonic Epochs):
    Both `protoEpoch` and `canaryEpoch` are monotonically non-decreasing. -/
theorem epochs_monotonic (s : TrafficGovState) (act : GovAction) :
    s.protoEpoch <= (applyGovAction s act).protoEpoch ∧
    s.canaryEpoch <= (applyGovAction s act).canaryEpoch := by
  cases act with
  | enterInflight => exact ⟨Nat.le_refl _, Nat.le_refl _⟩
  | leaveInflight => exact ⟨Nat.le_refl _, Nat.le_refl _⟩
  | admitTenant tid prio refillMilli =>
      dsimp only [applyGovAction]
      cases lookupBucket tid s.buckets <;> dsimp only <;>
        repeat (first | split | exact ⟨Nat.le_refl _, Nat.le_refl _⟩)
  | setCanary targetActive weight targetSafe =>
      dsimp only [applyGovAction]
      split
      · exact ⟨Nat.le_refl _, Nat.le_refl _⟩
      · exact ⟨Nat.le_refl _, Nat.le_succ _⟩
  | stepCanary observedEpoch =>
      dsimp only [applyGovAction]
      split <;> exact ⟨Nat.le_refl _, Nat.le_refl _⟩
  | reloadProto newBurstMilli newShedLimit newWeight pathSafe headersSafe resetBuckets =>
      dsimp only [applyGovAction]
      split
      · exact ⟨Nat.le_refl _, Nat.le_refl _⟩
      · refine ⟨Nat.le_succ _, ?_⟩
        dsimp only
        by_cases hWc : ((if s.canaryTargetActive = true then newWeight else 0) != s.canaryWeight) = true
        · simp [hWc]
        · simp [hWc]

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:          Kontinuum.LiveRefutationReceipts.clusterTrafficGovernanceSyncEntry
  require_probes: [LeanPoo.Object.CodeContractSyntax.boundaryKillProbe "cluster-traffic-governance:canary-weight-clamp-and-lossless-reclaim",
                   LeanPoo.Object.CodeContractSyntax.concurrencyKillProbe "cluster-traffic-governance:concurrent-proto-clamp-vs-admit-and-snapshot"]
  proves:         [bresenhamStep_preservesBound, throttledTenant_neverEvictedByNewTenant, sheddableReject_preservesTenantTokens, staleCanaryStep_neverMutatesAccumulator, epochs_monotonic]

end ClusterTrafficGovernanceSyncSafety
