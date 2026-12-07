-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0118:
--   Pressure-Resumable Resident Dual-Substrate Silicon Bank
--   (`csrc/include/kont_emmu_resumable_silicon_bank.h`).
--
-- Verified with `lean -DwarningAsError=true` (zero imports, zero `sorry`).

namespace Kontinuum.EmmuResumableSiliconBank

def MAX_SLOTS : Nat := 64
def MAX_PARKED : Nat := 256
def MAX_TTL_MS : Nat := 600000
def MIN_AVAIL_FLOOR_MIB : Nat := 2048
def MAX_TENANT_U32 : Nat := 4294967295

def validTenant (t : Nat) : Bool :=
  decide (1 ≤ t ∧ t ≤ MAX_TENANT_U32)

def bankConservationOk (active opening idle empty maxSlots opened closed : Nat) : Bool :=
  decide (1 ≤ maxSlots ∧ maxSlots ≤ MAX_SLOTS ∧
          active + opening + idle + empty = maxSlots ∧
          opened = active + idle + closed)

def effFloor (minFloor : Nat) : Nat :=
  if minFloor < MIN_AVAIL_FLOOR_MIB then MIN_AVAIL_FLOOR_MIB else minFloor

def pressureEvictTarget (osPress availMib minFloor trigMib idle : Nat) : Nat :=
  let fl := effFloor minFloor
  if osPress ≥ 2 ∨ availMib < fl then idle
  else if osPress = 1 ∨ availMib < trigMib then (idle + 1) / 2
  else 0

inductive ResidencyAction where
  | steadyFull
  | migrateCold
  | steadyTiered
  | restoreFull
  | suspendHost
  deriving DecidableEq

def planResidency (audit fwQ : Bool) (osPress availMib minFloor trigMib : Nat)
                  (coldActive autoReq : Bool) (nExp nHot minHot banks : Nat) : ResidencyAction :=
  let fl := effFloor minFloor
  if audit || fwQ then
    if coldActive then ResidencyAction.restoreFull else ResidencyAction.steadyFull
  else if osPress ≥ 2 ∨ availMib < fl then
    ResidencyAction.suspendHost
  else if coldActive then
    ResidencyAction.steadyTiered
  else if (osPress ≥ 1 ∨ availMib < trigMib ∨ autoReq) ∧
          nExp > 1 ∧ minHot ≥ 1 ∧ nHot ≥ minHot ∧ nHot < nExp ∧ banks ≥ 2 then
    ResidencyAction.migrateCold
  else
    ResidencyAction.steadyFull

inductive WaveAction where
  | execAccel
  | execQuarantine
  | parkPressure
  | rejectTenant
  | rejectCapacity
  deriving DecidableEq

def planWaveAction (tenant : Nat) (audit fwQ : Bool)
                   (osPress availMib minFloor trigMib : Nat)
                   (coldActive autoReq : Bool) (nExp nHot minHot banks : Nat)
                   (parked maxParked : Nat) : WaveAction × Nat :=
  if !validTenant tenant then
    (WaveAction.rejectTenant, 0)
  else
    let ra := planResidency audit fwQ osPress availMib minFloor trigMib
                            coldActive autoReq nExp nHot minHot banks
    match ra with
    | ResidencyAction.suspendHost =>
        let cap := if maxParked > MAX_PARKED then MAX_PARKED else maxParked
        if cap > 0 ∧ parked < cap then (WaveAction.parkPressure, 0)
        else (WaveAction.rejectCapacity, 0)
    | _ =>
        if audit || fwQ then (WaveAction.execQuarantine, 1)
        else (WaveAction.execAccel, 1)

inductive ResumeDecision where
  | execAccel
  | execQuarantine
  | stayParked
  | rejectTenant
  | rejectState
  | rejectExpired
  deriving DecidableEq

structure ResumePlan where
  decision : ResumeDecision
  effAudit : Bool
  allowEscape : Bool
  pinnedLeases : Nat
  deriving DecidableEq

def planResume (caller owner : Nat) (isParked : Bool)
               (createdMs nowMs ttlMs : Nat)
               (audit liveFwQ : Bool)
               (osPress availMib minFloor trigMib : Nat)
               (coldActive autoReq : Bool) (nExp nHot minHot banks : Nat) : ResumePlan :=
  if !validTenant caller || !validTenant owner || caller != owner then
    { decision := ResumeDecision.rejectTenant, effAudit := true, allowEscape := false, pinnedLeases := 0 }
  else if !isParked then
    { decision := ResumeDecision.rejectState, effAudit := true, allowEscape := false, pinnedLeases := 0 }
  else
    let cttl := if ttlMs > MAX_TTL_MS then MAX_TTL_MS else ttlMs
    if nowMs < createdMs ∨ nowMs - createdMs > cttl then
      { decision := ResumeDecision.rejectExpired, effAudit := true, allowEscape := false, pinnedLeases := 0 }
    else
      let ra := planResidency audit liveFwQ osPress availMib minFloor trigMib
                              coldActive autoReq nExp nHot minHot banks
      match ra with
      | ResidencyAction.suspendHost =>
          { decision := ResumeDecision.stayParked, effAudit := false, allowEscape := false, pinnedLeases := 0 }
      | _ =>
          if audit || liveFwQ then
            { decision := ResumeDecision.execQuarantine, effAudit := true, allowEscape := false, pinnedLeases := 1 }
          else
            { decision := ResumeDecision.execAccel, effAudit := false, allowEscape := true, pinnedLeases := 1 }

-- Theorem 1: Zero tenant is always invalid.
theorem zero_tenant_invalid : validTenant 0 = false := by decide

-- Theorem 2: Overflow u32 tenant (2^32) is always invalid.
theorem overflow_tenant_invalid : validTenant (MAX_TENANT_U32 + 1) = false := by decide

-- Theorem 3: Bank conservation guarantees zero handle leaks (`opened = active + idle + closed`).
theorem bank_conservation_zero_leaks
    (a o i e m op cl : Nat)
    (h : bankConservationOk a o i e m op cl = true) :
    op = a + i + cl ∧ a + o + i + e = m ∧ m ≤ MAX_SLOTS := by
  simp [bankConservationOk] at h
  omega

-- Theorem 4: Release transition (`active -> idle`) preserves bank conservation.
theorem release_preserves_conservation
    (a o i e m op cl : Nat) (ha : a ≥ 1)
    (h : bankConservationOk a o i e m op cl = true) :
    bankConservationOk (a - 1) o (i + 1) e m op cl = true := by
  simp [bankConservationOk] at h ⊢
  omega

-- Theorem 5: Idle eviction transition (`idle -> empty, closed + 1`) preserves bank conservation.
theorem evict_idle_preserves_conservation
    (a o i e m op cl : Nat) (hi : i ≥ 1)
    (h : bankConservationOk a o i e m op cl = true) :
    bankConservationOk a o (i - 1) (e + 1) m op (cl + 1) = true := by
  simp [bankConservationOk] at h ⊢
  omega

-- Theorem 6: Pressure-reactive eviction NEVER exceeds `idle` (never touches active/opening).
theorem pressure_evict_never_exceeds_idle
    (osPress availMib minFloor trigMib idle : Nat) :
    pressureEvictTarget osPress availMib minFloor trigMib idle ≤ idle := by
  unfold pressureEvictTarget
  dsimp only
  split
  · exact Nat.le_refl idle
  · split
    · omega
    · exact Nat.zero_le idle

-- Theorem 7: Critical OS pressure (`osPress >= 2`) drains ALL idle slots.
theorem critical_pressure_drains_all_idle
    (osPress availMib minFloor trigMib idle : Nat) (hp : osPress ≥ 2) :
    pressureEvictTarget osPress availMib minFloor trigMib idle = idle := by
  unfold pressureEvictTarget
  have hc : osPress ≥ 2 ∨ availMib < effFloor minFloor := Or.inl hp
  simp [hc]

-- Theorem 8: Headroom below desktop floor drains ALL idle slots.
theorem low_headroom_drains_all_idle
    (osPress availMib minFloor trigMib idle : Nat) (hl : availMib < effFloor minFloor) :
    pressureEvictTarget osPress availMib minFloor trigMib idle = idle := by
  unfold pressureEvictTarget
  have hc : osPress ≥ 2 ∨ availMib < effFloor minFloor := Or.inr hl
  simp [hc]

-- Theorem 9: Wave auto-park under pressure requires ZERO pinned leases (`pinned = 0`).
theorem park_pressure_zero_pinned_leases
    (t : Nat) (audit fwQ : Bool) (op av mf tr : Nat)
    (ca ar : Bool) (ne nh mhf bk pk mp : Nat)
    (h : (planWaveAction t audit fwQ op av mf tr ca ar ne nh mhf bk pk mp).1 = WaveAction.parkPressure) :
    (planWaveAction t audit fwQ op av mf tr ca ar ne nh mhf bk pk mp).2 = 0 := by
  unfold planWaveAction at h ⊢
  cases hv : validTenant t
  · simp [hv] at h
  · cases hra : planResidency audit fwQ op av mf tr ca ar ne nh mhf bk
    · cases audit <;> cases fwQ <;> simp [hv, hra] at h
    · cases audit <;> cases fwQ <;> simp [hv, hra] at h
    · cases audit <;> cases fwQ <;> simp [hv, hra] at h
    · cases audit <;> cases fwQ <;> simp [hv, hra] at h
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      split <;> (split <;> rfl)

-- Theorem 10: Invalid tenant is rejected fail-closed with 0 pinned leases.
theorem invalid_tenant_wave_rejected
    (t : Nat) (ht : validTenant t = false)
    (audit fwQ : Bool) (op av mf tr : Nat)
    (ca ar : Bool) (ne nh mhf bk pk mp : Nat) :
    planWaveAction t audit fwQ op av mf tr ca ar ne nh mhf bk pk mp = (WaveAction.rejectTenant, 0) := by
  unfold planWaveAction
  simp [ht]

-- Theorem 11: Cross-tenant resume attempt is always rejected with 0 pinned leases and escape disabled.
theorem cross_tenant_resume_rejected
    (caller owner : Nat) (hne : caller ≠ owner)
    (isPk : Bool) (cr nw ttl : Nat) (au fw : Bool)
    (op av mf tr : Nat) (ca ar : Bool) (ne nh mhf bk : Nat) :
    (planResume caller owner isPk cr nw ttl au fw op av mf tr ca ar ne nh mhf bk).decision
      = ResumeDecision.rejectTenant ∧
    (planResume caller owner isPk cr nw ttl au fw op av mf tr ca ar ne nh mhf bk).pinnedLeases = 0 := by
  unfold planResume
  have hneq : (caller != owner) = true := by simp [hne]
  simp [hneq]

-- Theorem 12: Non-parked (double-resume / already-expired) checkpoint is rejected fail-closed.
theorem non_parked_resume_rejected
    (t : Nat) (ht : validTenant t = true)
    (cr nw ttl : Nat) (au fw : Bool)
    (op av mf tr : Nat) (ca ar : Bool) (ne nh mhf bk : Nat) :
    (planResume t t false cr nw ttl au fw op av mf tr ca ar ne nh mhf bk).decision
      = ResumeDecision.rejectState := by
  unfold planResume
  simp [ht]

-- Theorem 13: Expired checkpoint (`now - created > clamped_ttl`) is rejected with 0 pinned leases.
theorem expired_resume_rejected
    (t : Nat) (ht : validTenant t = true)
    (cr nw ttl : Nat) (hexp : nw < cr ∨ nw - cr > (if ttl > MAX_TTL_MS then MAX_TTL_MS else ttl))
    (au fw : Bool) (op av mf tr : Nat) (ca ar : Bool) (ne nh mhf bk : Nat) :
    (planResume t t true cr nw ttl au fw op av mf tr ca ar ne nh mhf bk).decision
      = ResumeDecision.rejectExpired ∧
    (planResume t t true cr nw ttl au fw op av mf tr ca ar ne nh mhf bk).pinnedLeases = 0 := by
  unfold planResume
  simp [ht, hexp]

-- Theorem 14: Live Causal Firewall tripped while parked ALWAYS blocks accelerated resume
-- and enforces `effAudit = true` and `allowEscape = false`.
theorem firewall_tripped_while_parked_forces_quarantine_resume
    (t : Nat) (ht : validTenant t = true)
    (cr nw ttl : Nat) (hfresh : nw ≥ cr ∧ nw - cr ≤ (if ttl > MAX_TTL_MS then MAX_TTL_MS else ttl))
    (au : Bool) (op av mf tr : Nat) (ca ar : Bool) (ne nh mhf bk : Nat) :
    let rp := planResume t t true cr nw ttl au true op av mf tr ca ar ne nh mhf bk
    rp.decision = ResumeDecision.execQuarantine ∧
    rp.effAudit = true ∧
    rp.allowEscape = false := by
  unfold planResume planResidency
  have hnotexp : ¬(nw < cr ∨ nw - cr > (if ttl > MAX_TTL_MS then MAX_TTL_MS else ttl)) := by omega
  cases ca <;> simp [ht, hnotexp]

end Kontinuum.EmmuResumableSiliconBank
