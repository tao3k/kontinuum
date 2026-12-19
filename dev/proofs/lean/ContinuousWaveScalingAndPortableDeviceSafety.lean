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

import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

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

/-! ## Code-Bound LeanPoo Contract for `kernel/tile-lang/geometry-mma.ss` -/

def isPow2Nat (n : Nat) : Bool :=
  n > 0 && (n &&& (n - 1)) == 0

def mmaWarpGridGate (warpsN warps streams : Nat) (split : Bool) : Bool :=
  (streams == 1 || streams == 2) &&
  isPow2Nat warpsN &&
  warps > 0 && warps ≤ 32 &&
  (!split || (warps % 2 == 0 && isPow2Nat (warps / 2)))

theorem mma_warp_grid_pow2_and_register_stream_bounds :
    mmaWarpGridGate 4 4 1 false = true ∧
    mmaWarpGridGate 4 8 2 true = true ∧
    mmaWarpGridGate 3 3 1 false = false ∧
    mmaWarpGridGate 4 9 2 true = false ∧
    mmaWarpGridGate 4 33 1 false = false ∧
    mmaWarpGridGate 4 4 3 false = false := by
  decide

private def buggyMmaGridStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 4, false) => [("admitGrid", (1, 8, false))]
  | (1, 8, false) => [("buggy_admit_non_pow2_warps_odd_split_or_oob_cell", (1, 33, true))]
  | _ => []

private def buggyMmaGridSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 4, false))
    [(0, 4, false), (1, 8, false), (1, 33, true)]
    buggyMmaGridStep

theorem backward_search_refutes_non_pow2_warp_or_odd_split_bypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyMmaGridSys [(1, 33, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (0, 4, false)
          , steps := [("admitGrid", (1, 8, false)),
                      ("buggy_admit_non_pow2_warps_odd_split_or_oob_cell", (1, 33, true))] },
          by native_decide, rfl⟩

private def fixedMmaGridStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 4, false) => [("admitGrid", (1, 8, false))]
  | (1, 8, false) => [("rejectGrid", (1, 8, false))]
  | _ => []

private def fixedMmaGridSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 4, false))
    [(0, 4, false), (1, 8, false), (1, 33, true)]
    fixedMmaGridStep

theorem backward_search_fixed_mma_warp_grid_exhausts :
    (LeanPoo.Verification.backwardSearch fixedMmaGridSys [(1, 33, true)] 6 32).isRefuted = false :=
  rfl

private def exportedMmaGridAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyMmaGridSys [(1, 33, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("stage", Lean.Json.num s.1),
           ("maxWarps", Lean.Json.num s.2.1),
           ("unsafePartition", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedMmaGridAttackJson).isOk == true
#guard (exportedMmaGridAttackJson.splitOn "buggy_admit_non_pow2_warps_odd_split_or_oob_cell").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  tileMmaWarpGridAndRegisterStreamSafetyEntry
  proves: [mem_holes_bounded_and_monotonic,
           holes_bounded_and_monotonic,
           base_gamma_bounded_monotonic_lipschitz,
           mma_warp_grid_pow2_and_register_stream_bounds,
           backward_search_refutes_non_pow2_warp_or_odd_split_bypass,
           backward_search_fixed_mma_warp_grid_exhausts]

end Kontinuum.ContinuousWaveScalingAndPortableDevice
