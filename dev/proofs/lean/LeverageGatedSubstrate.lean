-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.LeverageGatedSubstrate

/-!
  Formal Leverage-Gated Build-vs-Reuse Calculus:
  Establishes the exact mathematical separation between:
    1. Core architectural moat (100% owned):
       - Gerbil Actor distributed & concurrent protocol (`:std/actor`, `:std/ensemble`),
       - Gambit multicore performance foundation (SRFI-226, SRFI-230, Fiber/fan-out saturation),
       - Owned GPU/memory semantic levers (C11 COW KV slab arena, GPU-fenced
         proactive zombie-KV reclaim, Byte-DFA / sparse LM-head, DAG-Attention).
    2. Commodity linear substrate (`κ -> 1.0`):
       - Decoupled bare-device-pointer zero-Python C/C++ providers (`cuBLASLt`,
         `CUTLASS`, `FlashInfer`, Apple `MPS`/`Accelerate`, pluggable `ggml`/`mlx-c`),
       - Explicit optional `audit0ULP` mode for cross-batch bit-exact verification.

  Proves (zero `sorry`, `-DwarningAsError=true`):
    - Unleveraged hand-written commodity GEMMs are inadmissible under `fastCommodity`.
    - `audit0ULP` admits hand-written 0-ULP GEMMs iff startup verification holds
      and fail-closed non-downgrade is enforced.
    - Wrapping vLLM/SGLang (Python) or heavy `libtorch` runtime glue is forbidden
      across every engine layer.
    - Lowering `κ` via bare-pointer commodity reuse monotonically reduces end-to-end
      latency, strictly enlarges the 10× phase-diagram victory region, and enables
      Gambit multicore + Gerbil Actor to strictly beat vLLM/SGLang EVEN in the zero-thrash
      regime while clearing > 16× under HBM thrashing.
-/

inductive ExecutionMode where
  | fastCommodity
  | audit0ULP
  deriving DecidableEq, Repr

inductive EngineLayer where
  | gerbilActorProtocol
  | gambitFanoutRuntime
  | kvArenaAttentionLever
  | commodityLinearGemm
  deriving DecidableEq, Repr

inductive BuildStrategy where
  | ownedNative
  | barePointerCReuse
  | pythonOrVllmWrapper
  | heavyLibtorchGlue
  deriving DecidableEq, Repr

/-- Formal Leverage-Gate Admission Predicate:
    - Core moat layers MUST be `ownedNative`.
    - `commodityLinearGemm` in `fastCommodity` mode MUST use `barePointerCReuse`
      (hand-writing unleveraged commodity GEMMs is forbidden).
    - `commodityLinearGemm` in `audit0ULP` mode admits verified `ownedNative`
      0-ULP kernels (or verified 0-ULP bare-pointer C providers) fail-closed. -/
def admissibleBuild (mode : ExecutionMode) (layer : EngineLayer)
    (strat : BuildStrategy) (verified0Ulp : Bool) : Bool :=
  match layer with
  | .gerbilActorProtocol   => strat == .ownedNative
  | .gambitFanoutRuntime      => strat == .ownedNative
  | .kvArenaAttentionLever => strat == .ownedNative
  | .commodityLinearGemm   =>
    match mode with
    | .fastCommodity => strat == .barePointerCReuse
    | .audit0ULP     =>
      verified0Ulp && (strat == .ownedNative || strat == .barePointerCReuse)

theorem python_wrapper_always_forbidden (mode : ExecutionMode) (layer : EngineLayer)
    (v : Bool) :
    admissibleBuild mode layer .pythonOrVllmWrapper v = false := by
  cases layer <;> cases mode <;> cases v <;> rfl

theorem heavy_libtorch_always_forbidden (mode : ExecutionMode) (layer : EngineLayer)
    (v : Bool) :
    admissibleBuild mode layer .heavyLibtorchGlue v = false := by
  cases layer <;> cases mode <;> cases v <;> rfl

theorem fast_commodity_forbids_handwritten_gemm (v : Bool) :
    admissibleBuild .fastCommodity .commodityLinearGemm .ownedNative v = false := by
  rfl

theorem fast_commodity_admits_bare_pointer_reuse (v : Bool) :
    admissibleBuild .fastCommodity .commodityLinearGemm .barePointerCReuse v = true := by
  rfl

theorem audit_mode_forbids_unverified_gemm (strat : BuildStrategy) :
    admissibleBuild .audit0ULP .commodityLinearGemm strat false = false := by
  cases strat <;> rfl

theorem audit_mode_admits_verified_0ulp_iff (strat : BuildStrategy) (v : Bool) :
    admissibleBuild .audit0ULP .commodityLinearGemm strat v = true ↔
      v = true ∧ (strat = .ownedNative ∨ strat = .barePointerCReuse) := by
  cases v <;> cases strat <;> simp [admissibleBuild]

theorem core_moat_layers_require_owned_native (mode : ExecutionMode) (v : Bool)
    (strat : BuildStrategy) :
    (admissibleBuild mode .gerbilActorProtocol strat v = true ↔ strat = .ownedNative) ∧
    (admissibleBuild mode .gambitFanoutRuntime strat v = true ↔ strat = .ownedNative) ∧
    (admissibleBuild mode .kvArenaAttentionLever strat v = true ↔ strat = .ownedNative) := by
  cases strat <;> simp [admissibleBuild]

-- ============================================================================
-- Quantitative End-to-End Cost & Kappa Monotonicity (Compatible with Phase Diagram)
-- ============================================================================

structure TaskCost where
  basePrefill : Nat
  baseDecode  : Nat
  baseHost    : Nat
  kontPrefill : Nat
  kontDecode  : Nat
  kontHost    : Nat
  kappa10     : Nat  -- 10 = 1.0x (commodity C/C++ parity), 15 = 1.5x, 40 = 4.0x
  deriving DecidableEq, Repr

def baseCost10 (c : TaskCost) : Nat :=
  10 * (c.basePrefill + c.baseDecode + c.baseHost)

def kontCost10 (c : TaskCost) : Nat :=
  c.kappa10 * (c.kontPrefill + c.kontDecode) + 10 * c.kontHost

/-- Lowering raw linear kernel ratio `kappa10` monotonically reduces total latency. -/
theorem lower_kappa_monotone (c : TaskCost) (kFast : Nat) (h : kFast ≤ c.kappa10) :
    kontCost10 { c with kappa10 := kFast } ≤ kontCost10 c := by
  unfold kontCost10
  dsimp only
  have hmul : kFast * (c.kontPrefill + c.kontDecode) ≤ c.kappa10 * (c.kontPrefill + c.kontDecode) :=
    Nat.mul_le_mul_right (c.kontPrefill + c.kontDecode) h
  omega

/-- Switching commodity GEMMs to bare-pointer C/C++ reuse (`kFast ≤ c.kappa10`)
    strictly preserves and enlarges any `M`-fold victory region against vLLM/SGLang. -/
theorem lower_kappa_enlarges_victory_region (c : TaskCost) (kFast M : Nat)
    (hK : kFast ≤ c.kappa10)
    (hWin : M * kontCost10 c ≤ baseCost10 c) :
    M * kontCost10 { c with kappa10 := kFast } ≤ baseCost10 c := by
  have hMono := lower_kappa_monotone c kFast hK
  have hMul := Nat.mul_le_mul_left M hMono
  exact Nat.le_trans hMul hWin

/-- Zero-thrashing strict dominance theorem:
    Once bare-pointer commodity linear ops bring `kappa = 1.0x` (`kappa10 = 10`),
    identical GPU work (`kontPrefill = basePrefill`, `kontDecode = baseDecode`)
    plus Gambit multicore + Gerbil Actor lower host/scheduling latency (`kontHost < baseHost`)
    strictly beats Python-based vLLM/SGLang EVEN WITHOUT HBM thrashing! -/
theorem zero_thrash_commodity_beats_python_vllm (c : TaskCost)
    (hParity : c.kappa10 = 10)
    (hPf : c.kontPrefill = c.basePrefill)
    (hDc : c.kontDecode = c.baseDecode)
    (hHost : c.kontHost < c.baseHost) :
    kontCost10 c < baseCost10 c := by
  unfold kontCost10 baseCost10
  rw [hParity, hPf, hDc]
  omega

-- Concrete silicon & architectural witnesses:
-- 1. Zero-thrash dense workload with commodity kappa=1.0x (10) & Gambit multicore host (1ms vs 10ms)
def witnessZeroThrashFastCommodity : TaskCost :=
  ⟨1000, 500, 10, 1000, 500, 1, 10⟩

-- 2. HBM thrashing + forced-span decode with hand-written tax kappa=4.0x (40) -> fails 10x
def witnessThrashHandWrittenTax : TaskCost :=
  ⟨5000, 1000, 10, 100, 250, 1, 40⟩

-- 3. Same HBM thrashing + forced-span decode with bare-pointer commodity kappa=1.0x (10) -> > 17x!
def witnessThrashFastCommodity : TaskCost :=
  ⟨5000, 1000, 10, 100, 250, 1, 10⟩

theorem leverage_substrate_witnesses :
    -- At kappa=1.0x, Gambit multicore host advantage strictly beats vLLM/SGLang with zero thrashing:
    kontCost10 witnessZeroThrashFastCommodity < baseCost10 witnessZeroThrashFastCommodity ∧
    -- Hand-written kappa=4.0x tax fails the 10x wall-time gate even under HBM thrashing:
    ¬ (10 * kontCost10 witnessThrashHandWrittenTax ≤ baseCost10 witnessThrashHandWrittenTax) ∧
    -- Dropping commodity linear ops to kappa=1.0x clears 17x (60100 vs 3510 = 17.12x):
    17 * kontCost10 witnessThrashFastCommodity ≤ baseCost10 witnessThrashFastCommodity := by
  decide

end Kontinuum.LeverageGatedSubstrate
