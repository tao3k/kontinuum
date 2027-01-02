/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Phase 73 (`ADR-0120`, `REQ-CART-2`, `REQ-CART-3`, `REQ-CART-6`):
    1. Exact Low-Rank Chunked-WY Factorization equivalence over arbitrary non-commutative
       finite matrices `Mat m n := Fin m -> Fin n -> Int`:
         `(g * I + U * W_A) * S + (U * W_B) = g * S + U * (W_A * S + W_B)`.
    2. Dual-Regime storage & mount FLOPs crossover (`L <= 85` storage, `L <= 63` FLOPs
       at Qwen4 `dk = dv = 128`).
    3. Anti-forgery verified-identity guard (blocking crafted `token_count = 0, A != I`).
    4. Multi-layer `3:1` hybrid stack (GDN + GQA AST Spine) Lipschitz coupling drift
       envelope & bundle completeness/isolation gates.

  Verified with `/opt/homebrew/bin/lean -DwarningAsError=true` (core Lean 4, fully machine-checked).
-/

namespace Kontinuum.GdnCartridgeLowRankAndCouplingSafety

def u32Mod : Nat := 4294967296
def maxBps : Nat := 10000

abbrev Mat (m n : Nat) := Fin m → Fin n → Int

def finSum : (n : Nat) → (Fin n → Int) → Int
  | 0, _ => 0
  | n + 1, f => finSum n (fun i => f i.castSucc) + f (Fin.last n)

private theorem finSum_zero (n : Nat) : finSum n (fun _ => 0) = 0 := by
  induction n with
  | zero => rfl
  | succ k ih => simp [finSum, ih]

private theorem finSum_congr {n : Nat} {f g : Fin n → Int} (h : ∀ i, f i = g i) :
    finSum n f = finSum n g := by
  induction n with
  | zero => rfl
  | succ k ih =>
    simp [finSum, ih (fun i => h i.castSucc), h (Fin.last k)]

private theorem finSum_add (n : Nat) (f g : Fin n → Int) :
    finSum n (fun i => f i + g i) = finSum n f + finSum n g := by
  induction n with
  | zero => rfl
  | succ k ih =>
    simp only [finSum, ih]; omega

private theorem finSum_mul_left (n : Nat) (c : Int) (f : Fin n → Int) :
    c * finSum n f = finSum n (fun i => c * f i) := by
  induction n with
  | zero => simp [finSum]
  | succ k ih => simp only [finSum, Int.mul_add, ih]

private theorem finSum_mul_right (n : Nat) (f : Fin n → Int) (c : Int) :
    finSum n f * c = finSum n (fun i => f i * c) := by
  induction n with
  | zero => simp [finSum]
  | succ k ih => simp only [finSum, Int.add_mul, ih]

private theorem finSum_comm (m n : Nat) (f : Fin m → Fin n → Int) :
    finSum m (fun i => finSum n (fun j => f i j)) =
      finSum n (fun j => finSum m (fun i => f i j)) := by
  induction m with
  | zero => simp [finSum, finSum_zero]
  | succ k ih =>
    simp only [finSum, ih]
    rw [← finSum_add]

private theorem finSum_delta_left {n : Nat} (i : Fin n) (f : Fin n → Int) :
    finSum n (fun k => (if i = k then (1 : Int) else 0) * f k) = f i := by
  induction n with
  | zero => exact Fin.elim0 i
  | succ m ih =>
    refine Fin.lastCases ?_ ?_ i
    · simp only [finSum, ite_true, Int.one_mul]
      have hZ : finSum m (fun k => (if Fin.last m = k.castSucc then (1 : Int) else 0) * f k.castSucc) = 0 := by
        calc finSum m (fun k => (if Fin.last m = k.castSucc then (1 : Int) else 0) * f k.castSucc)
            = finSum m (fun _ => 0) := by
                apply finSum_congr; intro k
                have hNe : Fin.last m ≠ k.castSucc := by
                  intro heq; have hv := congrArg (fun x : Fin (m + 1) => x.val) heq; simp at hv; omega
                simp [hNe]
          _ = 0 := finSum_zero m
      rw [hZ, Int.zero_add]
    · intro j
      simp only [finSum]
      have hNe : j.castSucc ≠ Fin.last m := by
        intro heq; have hv := congrArg (fun x : Fin (m + 1) => x.val) heq; simp at hv; omega
      have hRec : finSum m (fun k => (if j.castSucc = k.castSucc then (1 : Int) else 0) * f k.castSucc) =
          f j.castSucc := by
        have hEq : (fun k : Fin m => (if j.castSucc = k.castSucc then (1 : Int) else 0) * f k.castSucc) =
            (fun k : Fin m => (if j = k then (1 : Int) else 0) * f k.castSucc) := by
          funext k
          by_cases hjk : j = k
          · subst hjk; simp
          · have hcn : j.castSucc ≠ k.castSucc := by
              intro hc; apply hjk; exact Fin.ext (congrArg (fun x : Fin (m + 1) => x.val) hc)
            simp [hjk, hcn]
        rw [hEq]
        exact ih j (fun k => f k.castSucc)
      simp [hNe, hRec]

def matZero (m n : Nat) : Mat m n := fun _ _ => 0
def matId (n : Nat) : Mat n n := fun i j => if i = j then 1 else 0
def matScale {m n : Nat} (g : Int) (A : Mat m n) : Mat m n := fun i j => g * A i j
def matAdd {m n : Nat} (A B : Mat m n) : Mat m n := fun i j => A i j + B i j
def matMul {m k n : Nat} (A : Mat m k) (B : Mat k n) : Mat m n :=
  fun i j => finSum k (fun p => A i p * B p j)

private theorem matMul_add_left {m k n : Nat} (A : Mat m k) (B C : Mat k n) :
    matMul A (matAdd B C) = matAdd (matMul A B) (matMul A C) := by
  funext i j; simp only [matMul, matAdd]
  calc finSum k (fun p => A i p * (B p j + C p j))
      = finSum k (fun p => A i p * B p j + A i p * C p j) := by
          apply finSum_congr; intro p; exact Int.mul_add _ _ _
    _ = finSum k (fun p => A i p * B p j) + finSum k (fun p => A i p * C p j) := finSum_add k _ _

private theorem matMul_add_right {m k n : Nat} (A B : Mat m k) (C : Mat k n) :
    matMul (matAdd A B) C = matAdd (matMul A C) (matMul B C) := by
  funext i j; simp only [matMul, matAdd]
  calc finSum k (fun p => (A i p + B i p) * C p j)
      = finSum k (fun p => A i p * C p j + B i p * C p j) := by
          apply finSum_congr; intro p; exact Int.add_mul _ _ _
    _ = finSum k (fun p => A i p * C p j) + finSum k (fun p => B i p * C p j) := finSum_add k _ _

private theorem matMul_assoc {m k l n : Nat} (A : Mat m k) (B : Mat k l) (C : Mat l n) :
    matMul (matMul A B) C = matMul A (matMul B C) := by
  funext i j; simp only [matMul]
  calc finSum l (fun q => finSum k (fun p => A i p * B p q) * C q j)
      = finSum l (fun q => finSum k (fun p => (A i p * B p q) * C q j)) := by
          apply finSum_congr; intro q; exact finSum_mul_right k _ _
    _ = finSum k (fun p => finSum l (fun q => (A i p * B p q) * C q j)) := finSum_comm l k _
    _ = finSum k (fun p => finSum l (fun q => A i p * (B p q * C q j))) := by
          apply finSum_congr; intro p; apply finSum_congr; intro q; exact Int.mul_assoc _ _ _
    _ = finSum k (fun p => A i p * finSum l (fun q => B p q * C q j)) := by
          apply finSum_congr; intro p; exact (finSum_mul_left l _ _).symm

/-! ## Section 1: Exact Low-Rank Chunked-WY Factorization (6 Public Theorems) -/

def wyExpandA {dk r : Nat} (g : Int) (U : Mat dk r) (WA : Mat r dk) : Mat dk dk :=
  matAdd (matScale g (matId dk)) (matMul U WA)

def wyExpandB {dk r dv : Nat} (U : Mat dk r) (WB : Mat r dv) : Mat dk dv :=
  matMul U WB

def wyApply {dk r dv : Nat} (g : Int) (U : Mat dk r) (WA : Mat r dk) (WB : Mat r dv)
    (S : Mat dk dv) : Mat dk dv :=
  matAdd (matScale g S) (matMul U (matAdd (matMul WA S) WB))

theorem wy_scale_id_mul {m n : Nat} (g : Int) (S : Mat m n) :
    matMul (matScale g (matId m)) S = matScale g S := by
  funext i j
  simp only [matMul, matScale, matId]
  calc finSum m (fun p => g * (if i = p then (1 : Int) else 0) * S p j)
      = finSum m (fun p => g * ((if i = p then (1 : Int) else 0) * S p j)) := by
          apply finSum_congr; intro p; exact Int.mul_assoc _ _ _
    _ = g * finSum m (fun p => (if i = p then (1 : Int) else 0) * S p j) :=
          (finSum_mul_left m g _).symm
    _ = g * S i j := by rw [finSum_delta_left i (fun p => S p j)]

theorem wy_expand_apply_equiv {dk r dv : Nat} (g : Int)
    (U : Mat dk r) (WA : Mat r dk) (WB : Mat r dv) (S : Mat dk dv) :
    matAdd (matMul (wyExpandA g U WA) S) (wyExpandB U WB) = wyApply g U WA WB S := by
  unfold wyExpandA wyExpandB wyApply
  rw [matMul_add_right, wy_scale_id_mul, matMul_assoc, matMul_add_left]
  funext i j; simp only [matAdd]; omega

theorem wy_hard_reset_zero_g {dk r dv : Nat}
    (U : Mat dk r) (WA : Mat r dk) (WB : Mat r dv) (S : Mat dk dv) :
    wyApply 0 U WA WB S = matMul U (matAdd (matMul WA S) WB) := by
  unfold wyApply
  funext i j; simp [matAdd, matScale]

theorem wy_zero_rank_is_scaled_state {dk dv : Nat} (g : Int)
    (U : Mat dk 0) (WA : Mat 0 dk) (WB : Mat 0 dv) (S : Mat dk dv) :
    wyApply g U WA WB S = matScale g S := by
  unfold wyApply
  funext i j; simp [matAdd, matMul, finSum]

theorem wy_unit_g_zero_rank_is_id {dk dv : Nat}
    (U : Mat dk 0) (WA : Mat 0 dk) (WB : Mat 0 dv) (S : Mat dk dv) :
    wyApply 1 U WA WB S = S := by
  rw [wy_zero_rank_is_scaled_state]
  funext i j; simp [matScale]

theorem wy_extract_B_at_zero_state {dk r dv : Nat} (g : Int)
    (U : Mat dk r) (WA : Mat r dk) (WB : Mat r dv) :
    wyApply g U WA WB (matZero dk dv) = matMul U WB := by
  unfold wyApply
  have hZ : matMul WA (matZero dk dv) = matZero r dv := by
    funext i j; simp [matMul, matZero, finSum_zero]
  have hAddZ : matAdd (matZero r dv) WB = WB := by
    funext i j; simp [matAdd, matZero]
  rw [hZ, hAddZ]
  funext i j; simp [matAdd, matScale, matZero]

/-! ## Section 2: Dual-Regime Storage & Mount FLOPs Crossover (6 Public Theorems) -/

inductive CartRepr where
  | lowrankWy
  | denseAffine
  deriving DecidableEq

def wyFloats (seqLen dk dv : Nat) : Nat :=
  1 + seqLen * (2 * dk + dv)

def denseFloats (dk dv : Nat) : Nat :=
  dk * (dk + dv)

def selectRepr (seqLen dk dv : Nat) : CartRepr :=
  if seqLen > 0 ∧ wyFloats seqLen dk dv < denseFloats dk dv then
    CartRepr.lowrankWy
  else
    CartRepr.denseAffine

def wyApplyFlops (seqLen dk dv : Nat) : Nat :=
  2 * seqLen * dk * dv

def denseApplyFlops (dk dv : Nat) : Nat :=
  dk * dk * dv

theorem wy_storage_iff_below_dense (seqLen dk dv : Nat) :
    selectRepr seqLen dk dv = CartRepr.lowrankWy ↔
      seqLen > 0 ∧ wyFloats seqLen dk dv < denseFloats dk dv := by
  unfold selectRepr
  split
  · rename_i h; constructor <;> intro _ <;> first | exact h | rfl
  · rename_i h; constructor
    · intro hc; cases hc
    · intro hp; exact False.elim (h hp)

theorem wy_zero_len_selects_dense (dk dv : Nat) :
    selectRepr 0 dk dv = CartRepr.denseAffine := by
  simp [selectRepr]

theorem wy_qwen4_128_short_16_five_x :
    wyFloats 16 128 128 * 5 < denseFloats 128 128 := by
  decide

theorem wy_qwen4_128_exact_storage_boundary :
    selectRepr 85 128 128 = CartRepr.lowrankWy ∧
    selectRepr 86 128 128 = CartRepr.denseAffine := by
  decide

theorem wy_flops_strictly_smaller (seqLen dk dv : Nat)
    (hDk : dk > 0) (hDv : dv > 0) (hCross : 2 * seqLen < dk) :
    wyApplyFlops seqLen dk dv < denseApplyFlops dk dv := by
  unfold wyApplyFlops denseApplyFlops
  have h1 : 2 * seqLen * dk < dk * dk := Nat.mul_lt_mul_of_pos_right hCross hDk
  exact Nat.mul_lt_mul_of_pos_right h1 hDv

theorem wy_qwen4_128_flop_boundary :
    wyApplyFlops 63 128 128 < denseApplyFlops 128 128 ∧
    wyApplyFlops 64 128 128 = denseApplyFlops 128 128 := by
  decide

/-! ## Section 3: Anti-Forgery Verified Identity & WY Security (4 Public Theorems) -/

def allowIdentityFastPath (tokens : Nat) (lineageEmpty exactOpsIsId : Bool) : Bool :=
  decide (tokens = 0) && lineageEmpty && exactOpsIsId

def wyVerifyCode (storedSeal actualSeal : String)
    (dom expDom : Nat) (pSeal expSeal : String) : Nat :=
  if storedSeal ≠ actualSeal then 422
  else if dom ≠ expDom ∨ pSeal ≠ expSeal then 403
  else 200

theorem verified_identity_requires_exact_ops
    (tokens : Nat) (lineageEmpty exactOpsIsId : Bool)
    (hFast : allowIdentityFastPath tokens lineageEmpty exactOpsIsId = true) :
    tokens = 0 ∧ lineageEmpty = true ∧ exactOpsIsId = true := by
  unfold allowIdentityFastPath at hFast
  simp [Bool.and_eq_true] at hFast
  exact ⟨hFast.1.1, hFast.1.2, hFast.2⟩

theorem forged_zero_token_rejected (lineageEmpty : Bool) :
    allowIdentityFastPath 0 lineageEmpty false = false := by
  simp [allowIdentityFastPath]

theorem wy_u32_collision_blocked (cSeal pSeal : String) (d k : Nat) (hk : k ≥ 1) :
    wyVerifyCode cSeal cSeal d (d + k * u32Mod) pSeal pSeal = 403 := by
  unfold wyVerifyCode u32Mod
  simp
  omega

theorem wy_tamper_rejected_422
    (s1 s2 p1 p2 : String) (d1 d2 : Nat) (hNe : s1 ≠ s2) :
    wyVerifyCode s1 s2 d1 d2 p1 p2 = 422 := by
  unfold wyVerifyCode
  split
  · rfl
  · contradiction

/-! ## Section 4: Multi-Layer 3:1 Hybrid Coupling Envelope & Bundle Gates (8 Public Theorems) -/

inductive CouplingMode where
  | exactSingleLayer
  | weakCouplingDirect
  | reanchorRequired
  deriving DecidableEq

def driftStep (cur base gain : Nat) : Nat :=
  min maxBps (cur + base + (cur * gain) / maxBps)

def iterateDrift : Nat → Nat → Nat → Nat → Nat
  | 0, cur, _, _ => cur
  | k + 1, cur, base, gain => iterateDrift k (driftStep cur base gain) base gain

def computeCouplingDrift (nLayers base gain : Nat) : Nat :=
  if nLayers ≤ 1 then 0
  else iterateDrift (nLayers - 1) 0 base gain

def couplingDecision (nLayers base gain tauBps : Nat) : CouplingMode :=
  if nLayers ≤ 1 then CouplingMode.exactSingleLayer
  else if computeCouplingDrift nLayers base gain ≤ tauBps then CouplingMode.weakCouplingDirect
  else CouplingMode.reanchorRequired

def bundleCode (gotGdn expGdn gotGqa expGqa : Nat) (allSealed allTenantOk : Bool) : Nat :=
  if gotGdn ≠ expGdn ∨ gotGqa ≠ expGqa ∨ not allSealed then 422
  else if not allTenantOk then 403
  else 200

private theorem iterateDrift_capped (k cur base gain : Nat) (hCur : cur ≤ maxBps) :
    iterateDrift k cur base gain ≤ maxBps := by
  induction k generalizing cur with
  | zero => exact hCur
  | succ m ih =>
    apply ih
    unfold driftStep maxBps
    omega

private theorem iterateDrift_mono_cur (k c1 c2 base gain : Nat) (hLe : c1 ≤ c2) :
    iterateDrift k c1 base gain ≤ iterateDrift k c2 base gain := by
  induction k generalizing c1 c2 with
  | zero => exact hLe
  | succ m ih =>
    apply ih
    unfold driftStep
    have hDiv : (c1 * gain) / maxBps ≤ (c2 * gain) / maxBps :=
      Nat.div_le_div_right (Nat.mul_le_mul_right gain hLe)
    omega

theorem single_layer_zero_drift (base gain : Nat) :
    computeCouplingDrift 1 base gain = 0 := by
  simp [computeCouplingDrift]

theorem coupling_drift_capped (nLayers base gain : Nat) :
    computeCouplingDrift nLayers base gain ≤ maxBps := by
  unfold computeCouplingDrift
  split
  · unfold maxBps; omega
  · exact iterateDrift_capped _ 0 base gain (by unfold maxBps; omega)

theorem coupling_drift_step_monotone_cur (c1 c2 base gain : Nat) (hLe : c1 ≤ c2) :
    driftStep c1 base gain ≤ driftStep c2 base gain := by
  unfold driftStep
  have hDiv : (c1 * gain) / maxBps ≤ (c2 * gain) / maxBps :=
    Nat.div_le_div_right (Nat.mul_le_mul_right gain hLe)
  omega

theorem coupling_drift_step_monotone_base (c b1 b2 gain : Nat) (hLe : b1 ≤ b2) :
    driftStep c b1 gain ≤ driftStep c b2 gain := by
  unfold driftStep; omega

theorem coupling_drift_monotone_layers (n1 n2 base gain : Nat) (hLe : n1 ≤ n2) :
    computeCouplingDrift n1 base gain ≤ computeCouplingDrift n2 base gain := by
  unfold computeCouplingDrift
  split
  · omega
  · rename_i hN1
    have hN2 : ¬ (n2 ≤ 1) := by omega
    split
    · omega
    · have hSub : n1 - 1 ≤ n2 - 1 := by omega
      obtain ⟨d, hd⟩ := Nat.exists_eq_add_of_le hSub
      rw [hd]
      have hShift : ∀ (a b init : Nat),
          iterateDrift (a + b) init base gain =
            iterateDrift a (iterateDrift b init base gain) base gain := by
        intro a b
        induction b with
        | zero => intro init; simp [iterateDrift]
        | succ k ih =>
          intro init
          have heq : a + (k + 1) = (a + k) + 1 := by omega
          rw [heq, iterateDrift, ih, iterateDrift]
      rw [hShift]
      exact iterateDrift_mono_cur (n1 - 1) 0 (iterateDrift d 0 base gain) base gain (Nat.zero_le _)

theorem coupling_policy_single_layer_exact (base gain tauBps : Nat) :
    couplingDecision 1 base gain tauBps = CouplingMode.exactSingleLayer := by
  simp [couplingDecision]

theorem coupling_policy_exceeds_tau_reanchors (nLayers base gain tauBps : Nat)
    (hMulti : nLayers ≥ 2)
    (hOver : computeCouplingDrift nLayers base gain > tauBps) :
    couplingDecision nLayers base gain tauBps = CouplingMode.reanchorRequired := by
  unfold couplingDecision
  split
  · omega
  · split
    · omega
    · rfl

theorem bundle_rejects_partial_or_mixed_tenant
    (gotGdn expGdn gotGqa expGqa : Nat) (allSealed allTenantOk : Bool) :
    (gotGdn ≠ expGdn → bundleCode gotGdn expGdn gotGqa expGqa allSealed allTenantOk = 422) ∧
    (gotGqa ≠ expGqa → bundleCode gotGdn expGdn gotGqa expGqa allSealed allTenantOk = 422) ∧
    (allSealed = false → bundleCode gotGdn expGdn gotGqa expGqa allSealed allTenantOk = 422) ∧
    (gotGdn = expGdn → gotGqa = expGqa → allSealed = true → allTenantOk = false →
      bundleCode gotGdn expGdn gotGqa expGqa allSealed allTenantOk = 403) := by
  unfold bundleCode
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro h; split
    · rfl
    · omega
  · intro h; split
    · rfl
    · omega
  · intro h; subst h; simp
  · intro h1 h2 h3 h4; subst h1; subst h2; subst h3; subst h4; simp

end Kontinuum.GdnCartridgeLowRankAndCouplingSafety
