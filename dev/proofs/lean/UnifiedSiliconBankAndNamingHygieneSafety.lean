/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Algebraic & Patch-Composition Proof for UnifiedSiliconBankAndNamingHygiene
(`REQ-DELC-71`). Built directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`).

Strict Division of Labor:
  - Lean 4 (this file): UNBOUNDED continuous 1-Lipschitz silicon-bank memory floor
    and max-slot scaling over all host RAM sizes `H : Nat` (eliminating 2048 MiB
    edge-device deadlock and 64-slot server cap), exact 4-state slot conservation
    `active + opening + idle + empty = cap`, monotonic drain fence, and Star-Root
    pre-encoded token prefix invariance.
  - Quint + Apalache BMC (`unified_silicon_bank_and_naming_hygiene_spec.qnt`):
    BOUNDED concurrent CAS acquire/evict/open-fail/drain/release interleavings
    and tenant isolation checks.
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.UnifiedSiliconBankAndNamingHygiene

open LeanPoo.Proof

private theorem composeAll_cons_apply {Slot : Type} [DecidableEq Slot] {SlotType : Slot → Type}
    (p : Patch Slot SlotType) (rest : List (Patch Slot SlotType))
    (o : ∀ s : Slot, SlotType s) :
    (Patch.composeAll (p :: rest)).apply o = (Patch.composeAll rest).apply (p.apply o) := by
  have ha := congrArg ProofObject.state
    (append_composeAll (⟨o, []⟩ : ProofObject Slot SlotType) (p :: rest))
  have hb := congrArg ProofObject.state
    (append_composeAll (append (⟨o, []⟩ : ProofObject Slot SlotType) p) rest)
  simpa [append] using ha.trans hb.symm

def minN (a b : Nat) : Nat := if a ≤ b then a else b
def maxN (a b : Nat) : Nat := if a ≤ b then b else a

/-! ### Part 1: Continuous 1-Lipschitz Silicon Bank Floor & Slot Scaling -/

/-- Continuous memory floor in MiB: `min(4096, H / 8)`.
    Never exceeds `H / 8` (zero small-device deadlock) and smoothly reaches
    `2048 MiB` at 16 GiB and `4096 MiB` at 32+ GiB. -/
def siliconFloorMib (hostMib : Nat) : Nat :=
  minN 4096 (hostMib / 8)

/-- Continuous slot ceiling: `clamp(2 + H / 1024, 2, 256)`. -/
def siliconMaxSlots (hostMib : Nat) : Nat :=
  minN 256 (maxN 2 (2 + hostMib / 1024))

/-- Theorem 1: `siliconFloorMib` is strictly bounded (`<= 4096` and `<= hostMib / 8`),
    monotone, and 1-Lipschitz per MiB across all `hostMib : Nat` (zero 2048 MiB cliff). -/
theorem silicon_floor_continuous_1_lipschitz (hostMib : Nat) :
    siliconFloorMib hostMib ≤ 4096 ∧
    siliconFloorMib hostMib ≤ hostMib / 8 ∧
    siliconFloorMib hostMib ≤ siliconFloorMib (hostMib + 1) ∧
    siliconFloorMib (hostMib + 1) ≤ siliconFloorMib hostMib + 1 := by
  have hdiv : hostMib / 8 ≤ (hostMib + 1) / 8 ∧ (hostMib + 1) / 8 ≤ hostMib / 8 + 1 := by omega
  refine ⟨?_, ?_, ?_, ?_⟩
  · dsimp [siliconFloorMib, minN]; split <;> omega
  · dsimp [siliconFloorMib, minN]; split <;> omega
  · dsimp [siliconFloorMib, minN]; split <;> split <;> omega
  · dsimp [siliconFloorMib, minN]; split <;> split <;> omega

/-- Theorem 2: `siliconMaxSlots` stays within `[2, 256]`, is monotone, and is
    1-Lipschitz per GiB (`+1024 MiB`) across all `hostMib : Nat`. -/
theorem silicon_max_slots_continuous_1_lipschitz (hostMib : Nat) :
    2 ≤ siliconMaxSlots hostMib ∧
    siliconMaxSlots hostMib ≤ 256 ∧
    siliconMaxSlots hostMib ≤ siliconMaxSlots (hostMib + 1024) ∧
    siliconMaxSlots (hostMib + 1024) ≤ siliconMaxSlots hostMib + 1 := by
  have hdiv : (hostMib + 1024) / 1024 = hostMib / 1024 + 1 := by omega
  have hge1 : maxN 2 (2 + hostMib / 1024) = 2 + hostMib / 1024 := by
    dsimp [maxN]; split <;> omega
  have hge2 : maxN 2 (2 + (hostMib + 1024) / 1024) = 2 + (hostMib / 1024 + 1) := by
    rw [hdiv]; dsimp [maxN]; split <;> omega
  refine ⟨?_, ?_, ?_, ?_⟩
  · dsimp [siliconMaxSlots]; rw [hge1]; dsimp [minN]; split <;> omega
  · dsimp [siliconMaxSlots]; rw [hge1]; dsimp [minN]; split <;> omega
  · dsimp [siliconMaxSlots]; rw [hge1, hge2]; dsimp [minN]; split <;> split <;> omega
  · dsimp [siliconMaxSlots]; rw [hge1, hge2]; dsimp [minN]; split <;> split <;> omega

/-! ### Part 2: Exact 4-State Slot Conservation Over Unbounded Operation Traces -/

structure BankCounts where
  active  : Nat
  opening : Nat
  idle    : Nat
  empty   : Nat
  cap     : Nat
  deriving DecidableEq, Repr

inductive BankOp where
  | hitIdle
  | openEmpty
  | evictIdleOpen
  | commitOpen
  | abortOpen
  | releaseActive
  | drainIdle
  deriving DecidableEq, Repr

def applyBankOp (b : BankCounts) (op : BankOp) : BankCounts :=
  match op with
  | .hitIdle =>
    if b.idle > 0 then { b with idle := b.idle - 1, active := b.active + 1 } else b
  | .openEmpty =>
    if b.empty > 0 then { b with empty := b.empty - 1, opening := b.opening + 1 } else b
  | .evictIdleOpen =>
    if b.idle > 0 then { b with idle := b.idle - 1, opening := b.opening + 1 } else b
  | .commitOpen =>
    if b.opening > 0 then { b with opening := b.opening - 1, active := b.active + 1 } else b
  | .abortOpen =>
    if b.opening > 0 then { b with opening := b.opening - 1, empty := b.empty + 1 } else b
  | .releaseActive =>
    if b.active > 0 then { b with active := b.active - 1, idle := b.idle + 1 } else b
  | .drainIdle =>
    if b.idle > 0 then { b with idle := b.idle - 1, empty := b.empty + 1 } else b

def bankConserved (b : BankCounts) : Prop :=
  b.active + b.opening + b.idle + b.empty = b.cap

/-- Theorem 3: For any unbounded sequence of silicon-bank slot transitions,
    `active + opening + idle + empty = cap` holds identically. -/
theorem silicon_slot_conservation_unbounded (ops : List BankOp) :
    ∀ b : BankCounts, bankConserved b → bankConserved (ops.foldl applyBankOp b) := by
  induction ops with
  | nil =>
    intro b hb; exact hb
  | cons op rest ih =>
    intro b hb
    apply ih
    dsimp [bankConserved] at hb ⊢
    cases op with
    | hitIdle =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega
    | openEmpty =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega
    | evictIdleOpen =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega
    | commitOpen =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega
    | abortOpen =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega
    | releaseActive =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega
    | drainIdle =>
      dsimp [applyBankOp]; split <;> (try dsimp) <;> omega

/-! ### Part 3: Monotonic Drain Fence via `LeanPoo.Proof.Patch` -/

inductive DrainSlot where
  | draining
  | activeLeases
  | statelessLockCount
  deriving DecidableEq, Repr

abbrev DrainSlotType : DrainSlot → Type
  | .draining           => Bool
  | .activeLeases       => Nat
  | .statelessLockCount => Nat

abbrev DrainState := ∀ s : DrainSlot, DrainSlotType s
abbrev DrainPatch := Patch DrainSlot DrainSlotType

def bankAcquirePatch : DrainPatch where
  apply o s :=
    match s with
    | .draining           => o .draining
    | .activeLeases       => if o .draining then o .activeLeases else o .activeLeases + 1
    | .statelessLockCount => o .statelessLockCount
  touched := [.activeLeases]
  frame := by intro o s hnot; cases s <;> simp at hnot ⊢
  obligations := []

def bankReleasePatch : DrainPatch where
  apply o s :=
    match s with
    | .draining           => o .draining
    | .activeLeases       => o .activeLeases - 1
    | .statelessLockCount => o .statelessLockCount
  touched := [.activeLeases]
  frame := by intro o s hnot; cases s <;> simp at hnot ⊢
  obligations := []

def bankDrainPatch : DrainPatch where
  apply o s :=
    match s with
    | .draining           => true
    | .activeLeases       => o .activeLeases
    | .statelessLockCount => o .statelessLockCount
  touched := [.draining]
  frame := by intro o s hnot; cases s <;> simp at hnot ⊢
  obligations := []

def isBankPatch (p : DrainPatch) : Prop :=
  p = bankAcquirePatch ∨ p = bankReleasePatch ∨ p = bankDrainPatch

/-- Theorem 4: Once `draining = true`, no unbounded sequence of bank patches can
    un-drain the bank or increase `activeLeases`, and stateless counters stay lock-free. -/
theorem silicon_bank_drain_blocks_new_active (ps : List DrainPatch)
    (hsteps : ∀ p ∈ ps, isBankPatch p) :
    ∀ o : DrainState, o .draining = true → o .statelessLockCount = 0 →
      (Patch.composeAll ps).apply o .draining = true ∧
      (Patch.composeAll ps).apply o .activeLeases ≤ o .activeLeases ∧
      (Patch.composeAll ps).apply o .statelessLockCount = 0 := by
  induction ps with
  | nil =>
    intro o hd hl
    exact ⟨hd, Nat.le_refl _, hl⟩
  | cons p rest ih =>
    intro o hd hl
    have hp : isBankPatch p := hsteps p (by simp)
    have hrest : ∀ q ∈ rest, isBankPatch q := fun q hq => hsteps q (by simp [hq])
    rw [composeAll_cons_apply]
    have h1 : p.apply o .draining = true ∧
              p.apply o .activeLeases ≤ o .activeLeases ∧
              p.apply o .statelessLockCount = 0 := by
      rcases hp with rfl | rfl | rfl
      · simp [bankAcquirePatch, hd, hl]
      · simp [bankReleasePatch, hd, hl]
      · simp [bankDrainPatch, hl]
    have hih := ih hrest (p.apply o) h1.1 h1.2.2
    exact ⟨hih.1, Nat.le_trans hih.2.1 h1.2.1, hih.2.2⟩

/-! ### Part 4: Star-Root Pre-Encoded Token Prefix Exactness -/

/-- Theorem 5: Pre-encoding the static Star-Root system prompt once and appending
    per-turn dynamic delta tokens preserves exact prefix identity for arbitrary
    token lists (eliminating redundant double tokenization per request). -/
theorem star_root_token_prefix_idempotent (rootToks deltaToks : List Nat) :
    (rootToks ++ deltaToks).take rootToks.length = rootToks ∧
    (rootToks ++ deltaToks).drop rootToks.length = deltaToks := by
  constructor
  · simp
  · simp

end Kontinuum.UnifiedSiliconBankAndNamingHygiene
