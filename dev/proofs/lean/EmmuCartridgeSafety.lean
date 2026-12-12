-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Lean 4 Formalization for EMMU Tier-3 Zero-Copy Epistemic
-- Cartridge & ARM64 NEON Stratified Head Codec (`REQ-EMMU-8..9`).
-- Zero `sorry`, zero custom axioms, zero external imports.

namespace Kontinuum.EmmuCartridgeSafety

structure CartridgeHeader where
  magicOk         : Bool
  crcOk           : Bool
  cartridgeDomain : Nat
  spineMatched    : Bool
  conv1dSeamValid : Bool
  cowHeadCount    : Nat
  parentHashOk    : Bool
  payloadBytes    : Nat
  deriving Repr, DecidableEq

/-- Exact admission predicate matching C11 `kont_emmu_cartridge_restore_admitted`. -/
def cartridgeRestoreAdmitted (h : CartridgeHeader) (reqDomain : Nat) : Bool :=
  h.magicOk &&
  h.crcOk &&
  decide (reqDomain > 0) &&
  decide (h.cartridgeDomain = reqDomain) &&
  h.spineMatched &&
  h.conv1dSeamValid &&
  (decide (h.cowHeadCount = 0) || h.parentHashOk)

/-- Theorem 1 (Tenant Isolation & Integrity Soundness):
    Any admitted cartridge restore mathematically guarantees valid magic,
    intact CRC32C, exact non-zero Weaver tenant match, H_spine match, and
    valid causal conv1d (k=4) seam. -/
theorem cartridge_restore_certifies_integrity_and_tenant
    (h : CartridgeHeader) (reqDomain : Nat)
    (hadm : cartridgeRestoreAdmitted h reqDomain = true) :
    h.magicOk = true ∧ h.crcOk = true ∧ reqDomain > 0 ∧
    h.cartridgeDomain = reqDomain ∧ h.spineMatched = true ∧
    h.conv1dSeamValid = true := by
  simp only [cartridgeRestoreAdmitted, Bool.and_eq_true, decide_eq_true_eq] at hadm
  obtain ⟨⟨⟨⟨⟨⟨hmag, hcrc⟩, hpos⟩, hdom⟩, hsp⟩, hseam⟩, _⟩ := hadm
  exact ⟨hmag, hcrc, hpos, hdom, hsp, hseam⟩

/-- Theorem 2 (CoW Parent Binding Safety):
    Whenever a cartridge contains >= 1 CoW parent-shared head (`cowHeadCount > 0`),
    an admitted restore MUST have verified `parentHashOk = true`. -/
theorem cow_cartridge_requires_parent_hash
    (h : CartridgeHeader) (reqDomain : Nat)
    (hadm : cartridgeRestoreAdmitted h reqDomain = true)
    (hcow : h.cowHeadCount > 0) :
    h.parentHashOk = true := by
  simp only [cartridgeRestoreAdmitted, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at hadm
  obtain ⟨_, hparent⟩ := hadm
  cases hparent with
  | inl hzero => omega
  | inr hok => exact hok

/-- Theorem 3 (Cross-Tenant Fail-Closed Rejection):
    If `h.cartridgeDomain ≠ reqDomain`, restore is ALWAYS rejected (`false`). -/
theorem cross_tenant_cartridge_always_rejected
    (h : CartridgeHeader) (reqDomain : Nat)
    (hne : h.cartridgeDomain ≠ reqDomain) :
    cartridgeRestoreAdmitted h reqDomain = false := by
  unfold cartridgeRestoreAdmitted
  have hdec : decide (h.cartridgeDomain = reqDomain) = false :=
    decide_eq_false hne
  simp [hdec]

/-- Theorem 4 (Corrupt Payload Fail-Closed Rejection):
    If `h.crcOk = false`, restore is ALWAYS rejected regardless of tenant or spine. -/
theorem corrupt_crc_always_rejected
    (h : CartridgeHeader) (reqDomain : Nat)
    (hbad : h.crcOk = false) :
    cartridgeRestoreAdmitted h reqDomain = false := by
  simp [cartridgeRestoreAdmitted, hbad]

/-- Theorem 5 (4 KiB Page Alignment Monotonicity):
    Rounding any header/section size up to a 4,096-byte page boundary is always
    >= the unaligned size and strictly divisible by 4,096 (safe for mmap). -/
def align4096 (n : Nat) : Nat := ((n + 4095) / 4096) * 4096

theorem align4096_ge_and_divisible (n : Nat) :
    align4096 n ≥ n ∧ align4096 n % 4096 = 0 := by
  unfold align4096
  constructor
  · omega
  · exact Nat.mul_mod_left ((n + 4095) / 4096) 4096

/-- Theorem 6 (NEON Codec Output Capacity Guard):
    Any admitted NEON pack operation guarantees `requiredBytes <= outCap`
    so zero out-of-bounds writes can occur for arbitrary head counts. -/
def neonPackAdmitted (requiredBytes outCap : Nat) (parentReadOnly : Bool) : Bool :=
  parentReadOnly && decide (requiredBytes ≤ outCap)

theorem neon_pack_never_overflows
    (req cap : Nat) (ro : Bool)
    (h : neonPackAdmitted req cap ro = true) :
    ro = true ∧ req ≤ cap := by
  simp only [neonPackAdmitted, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h

#guard cartridgeRestoreAdmitted ⟨true, true, 77, true, true, 394, true, 14600192⟩ 77 == true
#guard cartridgeRestoreAdmitted ⟨true, false, 77, true, true, 0, false, 14600192⟩ 77 == false
#guard cartridgeRestoreAdmitted ⟨true, true, 77, true, true, 394, false, 14600192⟩ 77 == false
#guard cartridgeRestoreAdmitted ⟨true, true, 77, true, true, 0, false, 14600192⟩ 99 == false

end Kontinuum.EmmuCartridgeSafety
