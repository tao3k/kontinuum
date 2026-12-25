/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Lean 4 Machine-Checked Safety Proofs for:
     - REQ-EMMU-82: Closed-Loop Convergence-Novelty Pyramidal Schedule Synthesis
     - REQ-EMMU-83: Shared-Gate Adaptive Token Compaction, Warmup-Safe
                    Non-Spine Router-Mass & Disjoint Compact-Bucket Energy Layout

   Verified with `lean -DwarningAsError=true` (zero sorry, zero warnings). -/

import LeanPoo.Object.CodeContractSyntax
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.EmmuConvPyramidGateCompact

def bpsScale : Nat := 10000
def minRetentionBps : Nat := 2500
def maxShGateTauBps : Nat := 5000
def minWarmupMassBps : Nat := 8000

def b4Base : Nat := 0
def b4Cap  : Nat := 1536
def b3Base : Nat := 1536
def b3Cap  : Nat := 512
def b2Base : Nat := 2048
def b2Cap  : Nat := 512
def totalEnergySlots : Nat := 2560

def ceilDiv (num den : Nat) : Nat := (num + den - 1) / den

def roundUpCapped (val q cap : Nat) : Nat :=
  let q' := if q = 0 then 1 else q
  let rem := val % q'
  let up := if rem = 0 then val else val + (q' - rem)
  if up > cap then cap else up

def protectedFloor (B sink tail spine : Nat) : Nat :=
  let pinned := sink + tail + spine
  let rfloor := ceilDiv (B * minRetentionBps) bpsScale
  let pf := max pinned rfloor
  min pf B

def layerTokenCand (B effTarget protFloor prev totalPrunable seenPrunable quantum : Nat) : Nat :=
  let dropTotal := B - effTarget
  let dropL := (dropTotal * seenPrunable) / totalPrunable
  let raw := B - dropL
  let ru := roundUpCapped raw quantum B
  let c1 := max ru effTarget
  let c2 := max c1 protFloor
  min c2 prev

def evalExecShared (auditExact activeSh isSpine isWarmup convBypassed shGateTauBps shGateBps : Nat) : Nat :=
  if auditExact = 0 ∧ activeSh ≠ 0 ∧ isSpine = 0 ∧ isWarmup = 0 ∧
     (convBypassed ≠ 0 ∨ (shGateTauBps > 0 ∧ shGateBps < shGateTauBps)) then
    0
  else
    1

def evalWarmupMass (auditExact isSpine isWarmup warmupMassBps : Nat) : Nat :=
  if auditExact ≠ 0 ∨ isSpine ≠ 0 ∨ isWarmup = 0 ∨ warmupMassBps = 0 ∨ warmupMassBps ≥ bpsScale then
    bpsScale
  else
    warmupMassBps

def evalWarmupKFloor (auditExact isSpine isWarmup topK warmupMassBps warmupKFloor : Nat) : Nat :=
  if auditExact ≠ 0 ∨ isSpine ≠ 0 ∨ isWarmup = 0 ∨ warmupMassBps = 0 ∨ warmupMassBps ≥ bpsScale then
    topK
  else
    warmupKFloor

def energySlot (bkt g : Nat) : Option Nat :=
  if bkt = 4 ∧ g < b4Cap then some (b4Base + g)
  else if bkt = 3 ∧ g < b3Cap then some (b3Base + g)
  else if bkt = 2 ∧ g < b2Cap then some (b2Base + g)
  else none

-- 1. Protected floor never exceeds batch size B.
theorem protected_floor_le_batch (B sink tail spine : Nat) :
    protectedFloor B sink tail spine ≤ B := by
  unfold protectedFloor
  dsimp only
  omega

-- 2. Protected floor always covers sink + local_tail + spine when within B.
theorem protected_floor_ge_pinned (B sink tail spine : Nat)
    (hpin : sink + tail + spine ≤ B) :
    sink + tail + spine ≤ protectedFloor B sink tail spine := by
  unfold protectedFloor
  dsimp only
  omega

-- 3. Protected floor always satisfies the >= 25% ADR-0097 retention floor.
theorem protected_floor_ge_quarter (B sink tail spine : Nat) (hB : B > 0) :
    ceilDiv (B * minRetentionBps) bpsScale ≤ protectedFloor B sink tail spine := by
  unfold protectedFloor ceilDiv minRetentionBps bpsScale
  dsimp only
  omega

-- 4. Round-up helper stays bounded in [min(val, cap) .. cap].
theorem round_up_capped_le (val q cap : Nat) :
    roundUpCapped val q cap ≤ cap := by
  unfold roundUpCapped
  dsimp only
  repeat (first | split | omega)

-- 5. Round-up helper never drops below val when val <= cap.
theorem round_up_capped_ge (val q cap : Nat) (hvc : val ≤ cap) :
    val ≤ roundUpCapped val q cap := by
  unfold roundUpCapped
  dsimp only
  repeat (first | split | omega)

-- 6. Pyramidal layer step is strictly monotonic non-increasing (<= prev).
theorem pyramid_step_monotone (B effTarget protFloor prev totalP seenP q : Nat) :
    layerTokenCand B effTarget protFloor prev totalP seenP q ≤ prev := by
  unfold layerTokenCand
  dsimp only
  omega

-- 7. Pyramidal layer step never violates protectedFloor when prev >= protectedFloor.
theorem pyramid_step_ge_floor (B effTarget protFloor prev totalP seenP q : Nat)
    (hprev : protFloor ≤ prev) :
    protFloor ≤ layerTokenCand B effTarget protFloor prev totalP seenP q := by
  unfold layerTokenCand
  dsimp only
  omega

-- 8. Pyramidal layer step never violates effTarget when prev >= effTarget.
theorem pyramid_step_ge_target (B effTarget protFloor prev totalP seenP q : Nat)
    (hprev : effTarget ≤ prev) :
    effTarget ≤ layerTokenCand B effTarget protFloor prev totalP seenP q := by
  unfold layerTokenCand
  dsimp only
  omega

-- 9. REQ-EMMU-83 Spine Immunity: AST Spine tokens ALWAYS execute Shared Expert.
theorem sh_gate_spine_immune (auditExact activeSh isWarmup convBypassed tau gateBps : Nat) :
    evalExecShared auditExact activeSh 1 isWarmup convBypassed tau gateBps = 1 := by
  unfold evalExecShared
  simp

-- 10. REQ-EMMU-83 Audit-Exact Lock: Audit mode ALWAYS executes Shared Expert.
theorem sh_gate_audit_lock (activeSh isSpine isWarmup convBypassed tau gateBps : Nat) :
    evalExecShared 1 activeSh isSpine isWarmup convBypassed tau gateBps = 1 := by
  unfold evalExecShared
  simp

-- 11. REQ-EMMU-83 Warmup Immunity: Warmup layers ALWAYS execute Shared Expert.
theorem sh_gate_warmup_immune (auditExact activeSh isSpine convBypassed tau gateBps : Nat) :
    evalExecShared auditExact activeSh isSpine 1 convBypassed tau gateBps = 1 := by
  unfold evalExecShared
  simp

-- 12. REQ-EMMU-83 Gate Threshold Monotonicity: High-gate active non-Spine tokens execute Shared.
theorem sh_gate_above_tau_executes (auditExact activeSh isSpine isWarmup tau gateBps : Nat)
    (hge : gateBps ≥ tau) :
    evalExecShared auditExact activeSh isSpine isWarmup 0 tau gateBps = 1 := by
  unfold evalExecShared
  split
  · omega
  · rfl

-- 13. REQ-EMMU-83 Low-Gate Compaction Activation: Active non-Spine non-warmup tokens below tau skip Shared.
theorem sh_gate_below_tau_skips (tau gateBps : Nat) (htau : tau > 0) (hlt : gateBps < tau) :
    evalExecShared 0 1 0 0 0 tau gateBps = 0 := by
  unfold evalExecShared
  split
  · rfl
  · omega

-- 14. REQ-EMMU-83 Warmup Router-Mass Spine Immunity: Spine tokens ALWAYS keep 10000 bps and full topK.
theorem warmup_mass_spine_exact (auditExact isWarmup topK wMass wFloor : Nat) :
    evalWarmupMass auditExact 1 isWarmup wMass = bpsScale ∧
    evalWarmupKFloor auditExact 1 isWarmup topK wMass wFloor = topK := by
  unfold evalWarmupMass evalWarmupKFloor
  simp

-- 15. REQ-EMMU-83 Warmup Router-Mass Audit-Exact Lock.
theorem warmup_mass_audit_exact (isSpine isWarmup topK wMass wFloor : Nat) :
    evalWarmupMass 1 isSpine isWarmup wMass = bpsScale ∧
    evalWarmupKFloor 1 isSpine isWarmup topK wMass wFloor = topK := by
  unfold evalWarmupMass evalWarmupKFloor
  simp

-- 16. REQ-EMMU-83 Warmup Non-Spine Bounds: Valid warmup mass stays in [8000..10000] and floor >= 4.
theorem warmup_non_spine_bounds (topK wMass wFloor : Nat)
    (hmLo : wMass ≥ minWarmupMassBps) (hmHi : wMass ≤ bpsScale)
    (hfLo : wFloor ≥ 4) (hfHi : wFloor ≤ topK) :
    evalWarmupMass 0 0 1 wMass ≥ minWarmupMassBps ∧
    evalWarmupMass 0 0 1 wMass ≤ bpsScale ∧
    evalWarmupKFloor 0 0 1 topK wMass wFloor ≥ 4 ∧
    evalWarmupKFloor 0 0 1 topK wMass wFloor ≤ topK := by
  unfold evalWarmupMass evalWarmupKFloor minWarmupMassBps bpsScale at *
  refine ⟨?_, ?_, ?_, ?_⟩ <;> (split <;> omega)

-- 17. REQ-EMMU-83 Disjoint Compact-Bucket Energy Slot Bounds (< 2560).
theorem energy_slot_in_bounds (bkt g s : Nat) (h : energySlot bkt g = some s) :
    s < totalEnergySlots := by
  unfold energySlot b4Base b4Cap b3Base b3Cap b2Base b2Cap totalEnergySlots at *
  repeat (first | split at h | cases h | omega)

-- 18. REQ-EMMU-83 Strict Zero Cross-Bucket Aliasing across b4, b3, b2.
theorem energy_slot_disjoint (b1 b2 g1 g2 s : Nat)
    (h1 : energySlot b1 g1 = some s) (h2 : energySlot b2 g2 = some s) :
    b1 = b2 ∧ g1 = g2 := by
  unfold energySlot b4Base b4Cap b3Base b3Cap b2Base b2Cap at *
  split at h1 <;> (try split at h1) <;> (try split at h1) <;>
    split at h2 <;> (try split at h2) <;> (try split at h2) <;>
    simp only [Option.some.injEq, reduceCtorEq] at h1 h2 <;> omega

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdOpsFusionSyntaxSafetyEntry
  proves: [
    protected_floor_le_batch,
    protected_floor_ge_pinned,
    protected_floor_ge_quarter,
    round_up_capped_le,
    energy_slot_disjoint
  ]

end Kontinuum.EmmuConvPyramidGateCompact
