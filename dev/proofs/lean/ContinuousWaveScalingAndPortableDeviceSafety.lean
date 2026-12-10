/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Arithmetic & Lipschitz-Continuity Proof for
ContinuousWaveScalingAndPortableDevice (`REQ-DELC-68`):
  - Proves over ALL `H >= 64` (MiB) and ALL `P >= 1` (P-cores) that:
    1. `memHoles H` and `holes H P` are strictly bounded in `[2, 64]` and
       monotonic non-decreasing in both `H` and `P` (zero 16-hole server cap,
       zero `65536`/`24576`/`12288` step cliffs).
    2. `baseGamma H` is strictly bounded in `[3, 63]`, monotonic in `H`, and
       satisfies 1-Lipschitz per GiB (`baseGamma (H + 1024) <= baseGamma H + 1`),
       eliminating the 4.4x cliff at 24 GiB (`31 vs 7`).
    3. Thermal back-off `thermalGamma` preserves `3 <= thermalGamma <= baseGamma <= 63`.
    4. Scale-invariant auxiliary scratch floor stays bounded in `[32, 128]` for
       all `H >= 64`.
-/

namespace Kontinuum.ContinuousWaveScalingAndPortableDevice

def minN (a b : Nat) : Nat := if a ≤ b then a else b
def maxN (a b : Nat) : Nat := if a ≤ b then b else a

def clampNat (lo hi x : Nat) : Nat :=
  maxN lo (minN hi x)

def memHoles (h : Nat) : Nat :=
  clampNat 2 64 (2 + h / 4096)

def deriveHoles (h p : Nat) : Nat :=
  maxN 2 (minN (maxN 1 p) (memHoles h))

def baseGamma (h : Nat) : Nat :=
  clampNat 3 63 (3 + h / 1024)

def thermalGamma (h ewma base : Nat) : Nat :=
  let bg := baseGamma h
  if base > 0 ∧ ewma > maxN 200000 (4 * base) then maxN 3 (bg / 4)
  else if base > 0 ∧ ewma > maxN 120000 (3 * base) then maxN 3 (bg / 2)
  else bg

def auxScratchMin (h : Nat) : Nat :=
  minN 128 (maxN 32 (h / 64))

private theorem clampNat_bounds (lo hi x : Nat) (hle : lo ≤ hi) :
    lo ≤ clampNat lo hi x ∧ clampNat lo hi x ≤ hi := by
  unfold clampNat maxN minN
  repeat (first | split | omega)

private theorem clampNat_mono (lo hi x y : Nat) (hxy : x ≤ y) :
    clampNat lo hi x ≤ clampNat lo hi y := by
  unfold clampNat maxN minN
  repeat (first | split | omega)

/-- Theorem 1: `memHoles` is bounded in `[2, 64]` and monotonic in `H`. -/
theorem mem_holes_bounded_and_monotonic (h1 h2 : Nat) (hle : h1 ≤ h2) :
    2 ≤ memHoles h1 ∧ memHoles h1 ≤ 64 ∧ memHoles h1 ≤ memHoles h2 := by
  have hb := clampNat_bounds 2 64 (2 + h1 / 4096) (by decide)
  have hdiv : h1 / 4096 ≤ h2 / 4096 := Nat.div_le_div_right hle
  have hm := clampNat_mono 2 64 (2 + h1 / 4096) (2 + h2 / 4096) (by omega)
  exact ⟨hb.1, hb.2, hm⟩

/-- Theorem 2: `deriveHoles` is bounded in `[2, 64]` and monotonic in both `H` and `P`. -/
theorem holes_bounded_and_monotonic (h1 h2 p1 p2 : Nat) (hh : h1 ≤ h2) (hp : p1 ≤ p2) :
    2 ≤ deriveHoles h1 p1 ∧ deriveHoles h1 p1 ≤ 64 ∧ deriveHoles h1 p1 ≤ deriveHoles h2 p2 := by
  have hmh := mem_holes_bounded_and_monotonic h1 h2 hh
  have hmh2 := mem_holes_bounded_and_monotonic h2 h2 (Nat.le_refl h2)
  unfold deriveHoles maxN minN
  repeat (first | split | omega)

/-- Theorem 3: `baseGamma` is bounded in `[3, 63]`, monotonic in `H`, and satisfies
    1-Lipschitz per GiB (`baseGamma (h + 1024) <= baseGamma h + 1`), ruling out
    any 4.4x cliff at 24 GiB. -/
theorem base_gamma_bounded_monotonic_lipschitz (h1 h2 : Nat) (hle : h1 ≤ h2) :
    3 ≤ baseGamma h1 ∧
    baseGamma h1 ≤ 63 ∧
    baseGamma h1 ≤ baseGamma h2 ∧
    baseGamma (h1 + 1024) ≤ baseGamma h1 + 1 := by
  have hb := clampNat_bounds 3 63 (3 + h1 / 1024) (by decide)
  have hdiv : h1 / 1024 ≤ h2 / 1024 := Nat.div_le_div_right hle
  have hm := clampNat_mono 3 63 (3 + h1 / 1024) (3 + h2 / 1024) (by omega)
  have hstep : (h1 + 1024) / 1024 = h1 / 1024 + 1 := by omega
  have hlip : baseGamma (h1 + 1024) ≤ baseGamma h1 + 1 := by
    unfold baseGamma clampNat maxN minN
    rw [hstep]
    repeat (first | split | omega)
  exact ⟨hb.1, hb.2, hm, hlip⟩

/-- Theorem 4: Thermal back-off preserves `3 <= thermalGamma <= baseGamma <= 63`. -/
theorem thermal_gamma_bounded (h ewma base : Nat) :
    3 ≤ thermalGamma h ewma base ∧
    thermalGamma h ewma base ≤ baseGamma h ∧
    baseGamma h ≤ 63 := by
  have hb := clampNat_bounds 3 63 (3 + h / 1024) (by decide)
  have hbg3 : 3 ≤ baseGamma h := hb.1
  have hbg63 : baseGamma h ≤ 63 := hb.2
  unfold thermalGamma maxN
  dsimp only
  repeat (first | split | omega)

/-- Theorem 5: Scale-invariant auxiliary scratch floor is bounded in `[32, 128]`
    for all host RAM sizes `h`. -/
theorem aux_scratch_min_bounded (h : Nat) :
    32 ≤ auxScratchMin h ∧ auxScratchMin h ≤ 128 := by
  unfold auxScratchMin minN maxN
  repeat (first | split | omega)

end Kontinuum.ContinuousWaveScalingAndPortableDevice
