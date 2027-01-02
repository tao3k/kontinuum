-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Safety Proofs for Single-Machine Low-Memory Floor Residency Guard &
-- Safe Dual-Track Model Co-Residency (`REQ-DELC-26`, `RT-64 .. RT-69`).
-- Pure constructive Lean 4 (`-DwarningAsError=true`, 0 `sorry`, 0 `axiom`).

namespace Kontinuum.SingleMachineDualTrackResidencySafety

inductive Pressure where
  | nominal
  | warn
  | critical
  deriving DecidableEq, Repr

inductive TrackState where
  | unmounted
  | active
  | hibernating
  | hibernated
  | rehydrating
  deriving DecidableEq, Repr

structure MachineGuardState where
  totalRam      : Nat
  osReserve     : Nat
  effFloor      : Nat
  auxCap        : Nat
  maxPinned     : Nat
  closed        : Bool
  priMib        : Nat
  priPinned     : Nat
  auxMib        : Nat
  auxPinned     : Nat
  auxState      : TrackState
  auxBorrows    : Nat
  liveAvail     : Nat
  pressure      : Pressure
  deriving DecidableEq, Repr

-- Live OS headroom predicate matching `live-available-ram-admit?`.
def liveRamAdmit (need avail osRsv : Nat) (p : Pressure) : Bool :=
  (p != Pressure.critical) && (0 < need) && (0 < osRsv) && (osRsv < avail) && (need + osRsv <= avail)

-- Conservative single-machine host availability (`RT-66a`).
def conservativeHostAvail (hostAvail totalRam procUnified : Nat) : Nat :=
  Nat.min hostAvail (totalRam - procUnified)

-- Worst-case pressure combining process watermark, OS VM pressure, and OS reserve floor (`RT-66a`).
def combinePressure (procLvl : Nat) (hostPres : Pressure) (realAvail osRsv : Nat) : Pressure :=
  if procLvl >= 3 || hostPres == Pressure.critical || realAvail < osRsv then
    Pressure.critical
  else if procLvl == 2 || hostPres == Pressure.warn then
    Pressure.warn
  else
    Pressure.nominal

-- Fail-closed OS probe result (`RT-66b`).
def probeHostHeadroom (probeOk : Bool) (rawAvail : Nat) (rawPres : Pressure) : Nat × Pressure :=
  if probeOk && rawAvail > 0 then (rawAvail, rawPres) else (0, Pressure.critical)

-- Dual-track aux admission gate (`RT-64`).
def admitAuxAllowed (s : MachineGuardState) (needMib needPin : Nat) : Bool :=
  (!s.closed) &&
  (s.auxState == TrackState.unmounted) &&
  (s.pressure == Pressure.nominal) &&
  (needMib > 0) &&
  (needMib <= s.auxCap) &&
  (s.priMib + needMib <= s.effFloor) &&
  (s.priPinned + needPin <= s.maxPinned) &&
  liveRamAdmit needMib s.liveAvail s.osReserve s.pressure

-- Wave borrow acquisition gate (`RT-65`, `RT-67b`, `RT-68a`).
def acquireAuxBorrowAllowed (s : MachineGuardState) : Bool :=
  (!s.closed) && (s.auxState == TrackState.active)

-- Causal-IR Metal operator admission gate (`RT-65`).
def cirMetalOpAllowed (memGovAdmit : Bool) (s : MachineGuardState) : Bool :=
  memGovAdmit && acquireAuxBorrowAllowed s

-- Two-phase hibernation preparation gate (`RT-67`, `RT-68a`).
def prepareHibernateAllowed (s : MachineGuardState) : Bool :=
  (!s.closed) && (s.auxState == TrackState.active) && (s.auxBorrows == 0)

-- Phase-2 hibernation credit: zero phantom credit if physical actuator fails or governor closes (`RT-67a`).
def finishHibernateCredit (closedAfter actuatorOk : Bool) (auxMib : Nat) : Nat :=
  if (!closedAfter) && actuatorOk then auxMib else 0

def finishHibernateState (closedAfter actuatorOk : Bool) : TrackState :=
  if (!closedAfter) && actuatorOk then TrackState.hibernated else TrackState.active

-- Two-phase nominal-only rehydration commit (`RT-68b`).
def commitRehydrateOk (closedAfter actuatorOk : Bool) (pres : Pressure)
    (rehyMib curPin spPin maxPin freeFloor liveAvail osRsv : Nat) : Bool :=
  (!closedAfter) && actuatorOk && (pres == Pressure.nominal) &&
  (curPin + spPin <= maxPin) && (rehyMib <= freeFloor) &&
  liveRamAdmit rehyMib liveAvail osRsv pres

-- VSync slice continuation gate for chat generation (`RT-69`).
def chatSliceContinue (closed hibernated : Bool) (memGovAdmit : Bool) : Bool :=
  (!closed) && (!hibernated) && memGovAdmit

-- =========================================================================
-- Theorems (16 constructive theorems, 0 sorry, 0 axiom)
-- =========================================================================

-- T1 (RT-64): Admitting aux track strictly preserves single-machine memory floor.
theorem rt64_aux_admit_preserves_floor (s : MachineGuardState) (m p : Nat)
    (h : admitAuxAllowed s m p = true) :
    s.priMib + m <= s.effFloor := by
  unfold admitAuxAllowed at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.1.1.2

-- T2 (RT-64): Admitting aux track strictly preserves OS desktop headroom reserve.
theorem rt64_aux_admit_preserves_os_reserve (s : MachineGuardState) (m p : Nat)
    (h : admitAuxAllowed s m p = true) :
    m + s.osReserve <= s.liveAvail := by
  unfold admitAuxAllowed liveRamAdmit at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.2.2

-- T3 (RT-64): Admitting aux track strictly respects anti-pinning-deadlock cap and aux cap.
theorem rt64_aux_admit_respects_pin_and_aux_cap (s : MachineGuardState) (m p : Nat)
    (h : admitAuxAllowed s m p = true) :
    m <= s.auxCap ∧ s.priPinned + p <= s.maxPinned := by
  unfold admitAuxAllowed at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.2, h.1.2⟩

-- T4 (RT-64): Aux admission is impossible under warn or critical OS pressure.
theorem rt64_aux_denied_on_non_nominal (s : MachineGuardState) (m p : Nat)
    (hp : s.pressure ≠ Pressure.nominal) :
    admitAuxAllowed s m p = false := by
  unfold admitAuxAllowed
  have hbeq : (s.pressure == Pressure.nominal) = false := beq_false_of_ne hp
  simp [hbeq]

-- T5 (RT-65): Causal-IR Metal operator NEVER executes on a hibernated aux track.
theorem rt65_cir_blocks_hibernated (memOk : Bool) (s : MachineGuardState)
    (h : s.auxState = TrackState.hibernated) :
    cirMetalOpAllowed memOk s = false := by
  unfold cirMetalOpAllowed acquireAuxBorrowAllowed
  simp [h]

-- T6 (RT-65): Causal-IR Metal operator NEVER executes when MemoryGovernor rejects admission.
theorem rt65_cir_blocks_critical_memgov (s : MachineGuardState) :
    cirMetalOpAllowed false s = false := by
  unfold cirMetalOpAllowed
  rfl

-- T7 (RT-66a): Conservative single-machine available RAM NEVER overestimates real host RAM.
theorem rt66a_conservative_avail_never_exceeds_host (hostAvail totalRam procUnified : Nat) :
    conservativeHostAvail hostAvail totalRam procUnified <= hostAvail := by
  unfold conservativeHostAvail
  exact Nat.min_le_left _ _

-- T8 (RT-66a): Conservative available RAM ALSO respects process unified footprint bound.
theorem rt66a_conservative_avail_respects_proc (hostAvail totalRam procUnified : Nat) :
    conservativeHostAvail hostAvail totalRam procUnified <= totalRam - procUnified := by
  unfold conservativeHostAvail
  exact Nat.min_le_right _ _

-- T9 (RT-66a): Whenever real host available RAM falls below OS reserve, combined pressure is critical.
theorem rt66a_below_os_reserve_forces_critical (procLvl : Nat) (hp : Pressure) (realAvail osRsv : Nat)
    (h : realAvail < osRsv) :
    combinePressure procLvl hp realAvail osRsv = Pressure.critical := by
  unfold combinePressure
  have hlt : decide (realAvail < osRsv) = true := decide_eq_true h
  simp [hlt]

-- T10 (RT-66b): OS probe failure fails closed to (0, critical), never 50% nominal.
theorem rt66b_probe_failure_fails_closed (rawAvail : Nat) (rawPres : Pressure) :
    probeHostHeadroom false rawAvail rawPres = (0, Pressure.critical) := by
  unfold probeHostHeadroom
  rfl

-- T11 (RT-67a): Failed physical hibernation actuator credits strictly 0 MiB (zero phantom reclaim).
theorem rt67a_failed_actuator_zero_credit (closedAfter : Bool) (auxMib : Nat) :
    finishHibernateCredit closedAfter false auxMib = 0 := by
  unfold finishHibernateCredit
  simp

-- T12 (RT-67a): Failed physical hibernation actuator rolls state back to active (no dangling hibernated flag).
theorem rt67a_failed_actuator_rolls_back (closedAfter : Bool) :
    finishHibernateState closedAfter false = TrackState.active := by
  unfold finishHibernateState
  simp

-- T13 (RT-67b): Closed governor permanently blocks aux admission and wave borrows.
theorem rt67b_closed_latches_all_ops (s : MachineGuardState) (m p : Nat)
    (hc : s.closed = true) :
    admitAuxAllowed s m p = false ∧ acquireAuxBorrowAllowed s = false ∧ prepareHibernateAllowed s = false := by
  unfold admitAuxAllowed acquireAuxBorrowAllowed prepareHibernateAllowed
  simp [hc]

-- T14 (RT-68a): Physical hibernation NEVER starts while in-flight wave borrows are non-zero (zero UAF).
theorem rt68a_no_hibernate_with_inflight_borrows (s : MachineGuardState)
    (hb : s.auxBorrows > 0) :
    prepareHibernateAllowed s = false := by
  unfold prepareHibernateAllowed
  have hne : (s.auxBorrows == 0) = false := by
    cases h : s.auxBorrows with
    | zero => omega
    | succ _ => rfl
  simp [hne]

-- T15 (RT-68b): Rehydration NEVER commits under failed actuator or non-nominal pressure.
theorem rt68b_rehydrate_requires_nominal_and_actuator (closedAfter actuatorOk : Bool) (pres : Pressure)
    (r c sp mp ff la rsv : Nat)
    (h : commitRehydrateOk closedAfter actuatorOk pres r c sp mp ff la rsv = true) :
    closedAfter = false ∧ actuatorOk = true ∧ pres = Pressure.nominal ∧ r + rsv <= la := by
  unfold commitRehydrateOk liveRamAdmit at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1, h.1.1.1.1.2, h.1.1.1.2, h.2.2⟩

-- T16 (RT-69): Chat VSync slice loop halts immediately upon hibernation, closure, or critical pressure.
theorem rt69_chat_slice_halts_on_hibernate_or_pressure (closed hib memOk : Bool)
    (h : closed = true ∨ hib = true ∨ memOk = false) :
    chatSliceContinue closed hib memOk = false := by
  unfold chatSliceContinue
  rcases h with rfl | rfl | rfl <;> simp

end Kontinuum.SingleMachineDualTrackResidencySafety
