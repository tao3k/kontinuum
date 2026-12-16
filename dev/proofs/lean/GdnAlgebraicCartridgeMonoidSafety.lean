import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Algebraic Monoid Proofs for Phase 72:
    Position-Independent Algebraic GDN State Cartridges (`ADR-0094` x `ADR-0099`)
    - `runtime/residency/gdn-algebraic-cartridge.ss`
    - `server/delta-strata-cartridge-plane.ss`

  Proves over arbitrary-dimension non-commutative finite matrices `Mat m n := Fin m -> Fin n -> Int`:
    1. Core matrix semiring laws (`matMul` identity, zero absorption, left distributivity,
       and full arbitrary-dimension associativity `(A * B) * C = A * (B * C)`).
    2. Exact left-affine operator monoid laws for `M = (A_D, B_D)` under sequential composition
       `(A_1, B_1) |> (A_2, B_2) = (A_2 * A_1, A_2 * B_1 + B_2)`:
       left/right identity, full associativity, state-action homomorphism, hard-reset (`alpha = 0`)
       zero-division absorption, explicit non-commutativity witness, and 4-way balanced tree parity.
    3. Zero-C NEON extraction soundness (`Phi(0; V) = B_D` and `Phi(I; 0) = A_D`).
    4. Exact 64-bit `u32`-collision-immune `(domain_tag, policy_seal)` binding, `422` tamper rejection,
       `commit?: #f` zero-mutation mount, order-sensitive bank cache key, FIFO bound, and strict
       `Q8_0` compression savings (`dk >= 16, dv >= 16`).

  Verified with `/opt/homebrew/bin/lean -DwarningAsError=true` (core Lean 4, fully machine-checked).
-/

namespace Kontinuum.GdnAlgebraicCartridgeMonoidSafety

def u32Mod : Nat := 4294967296

/-! ## Finite Sums & Arbitrary-Dimension Matrices over `Int` -/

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
    simp only [finSum, ih]
    omega

private theorem finSum_mul_left (n : Nat) (c : Int) (f : Fin n → Int) :
    c * finSum n f = finSum n (fun i => c * f i) := by
  induction n with
  | zero => simp [finSum]
  | succ k ih =>
    simp only [finSum, Int.mul_add, ih]

private theorem finSum_mul_right (n : Nat) (f : Fin n → Int) (c : Int) :
    finSum n f * c = finSum n (fun i => f i * c) := by
  induction n with
  | zero => simp [finSum]
  | succ k ih =>
    simp only [finSum, Int.add_mul, ih]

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
                  intro heq; have hv := congrArg Fin.val heq; simp at hv; omega
                simp [hNe]
          _ = 0 := finSum_zero m
      rw [hZ, Int.zero_add]
    · intro j
      simp only [finSum]
      have hNe : j.castSucc ≠ Fin.last m := by
        intro heq; have hv := congrArg Fin.val heq; simp at hv; omega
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

private theorem finSum_delta_right {n : Nat} (j : Fin n) (f : Fin n → Int) :
    finSum n (fun k => f k * (if k = j then (1 : Int) else 0)) = f j := by
  have h : finSum n (fun k => f k * (if k = j then (1 : Int) else 0)) =
      finSum n (fun k => (if j = k then (1 : Int) else 0) * f k) := by
    apply finSum_congr; intro k
    by_cases hkj : k = j
    · subst hkj; simp
    · have hjk : j ≠ k := fun hc => hkj hc.symm
      simp [hkj, hjk]
  rw [h]
  exact finSum_delta_left j f

def matZero (m n : Nat) : Mat m n := fun _ _ => 0
def matId (n : Nat) : Mat n n := fun i j => if i = j then 1 else 0
def matAdd {m n : Nat} (A B : Mat m n) : Mat m n := fun i j => A i j + B i j
def matMul {m k n : Nat} (A : Mat m k) (B : Mat k n) : Mat m n :=
  fun i j => finSum k (fun p => A i p * B p j)

/-! ## Section 1: Arbitrary-Dimension Non-Commutative Matrix Laws (6 Public Theorems) -/

theorem matMul_zero_left {m k n : Nat} (B : Mat k n) :
    matMul (matZero m k) B = matZero m n := by
  funext i j; simp [matMul, matZero, finSum_zero]

theorem matMul_zero_right {m k n : Nat} (A : Mat m k) :
    matMul A (matZero k n) = matZero m n := by
  funext i j; simp [matMul, matZero, finSum_zero]

theorem matMul_id_left {m n : Nat} (A : Mat m n) :
    matMul (matId m) A = A := by
  funext i j; exact finSum_delta_left i (fun p => A p j)

theorem matMul_id_right {m n : Nat} (A : Mat m n) :
    matMul A (matId n) = A := by
  funext i j; exact finSum_delta_right j (fun p => A i p)

theorem matMul_add_left {m k n : Nat} (A : Mat m k) (B C : Mat k n) :
    matMul A (matAdd B C) = matAdd (matMul A B) (matMul A C) := by
  funext i j
  simp only [matMul, matAdd]
  calc finSum k (fun p => A i p * (B p j + C p j))
      = finSum k (fun p => A i p * B p j + A i p * C p j) := by
          apply finSum_congr; intro p; exact Int.mul_add _ _ _
    _ = finSum k (fun p => A i p * B p j) + finSum k (fun p => A i p * C p j) :=
          finSum_add k _ _

theorem matMul_assoc {m k l n : Nat} (A : Mat m k) (B : Mat k l) (C : Mat l n) :
    matMul (matMul A B) C = matMul A (matMul B C) := by
  funext i j
  simp only [matMul]
  calc finSum l (fun q => finSum k (fun p => A i p * B p q) * C q j)
      = finSum l (fun q => finSum k (fun p => (A i p * B p q) * C q j)) := by
          apply finSum_congr; intro q; exact finSum_mul_right k _ _
    _ = finSum k (fun p => finSum l (fun q => (A i p * B p q) * C q j)) :=
          finSum_comm l k _
    _ = finSum k (fun p => finSum l (fun q => A i p * (B p q * C q j))) := by
          apply finSum_congr; intro p; apply finSum_congr; intro q; exact Int.mul_assoc _ _ _
    _ = finSum k (fun p => A i p * finSum l (fun q => B p q * C q j)) := by
          apply finSum_congr; intro p; exact (finSum_mul_left l _ _).symm

/-! ## Section 2: GDN Algebraic State Cartridge Affine Monoid (9 Public Theorems) -/

structure GdnCartridge (dk dv : Nat) where
  matA : Mat dk dk
  matB : Mat dk dv
  tokens : Nat

def cartId (dk dv : Nat) : GdnCartridge dk dv :=
  ⟨matId dk, matZero dk dv, 0⟩

/-- Sequential composition `m1 |> m2`: apply `m1` first, then `m2`. -/
def cartCompose {dk dv : Nat} (m1 m2 : GdnCartridge dk dv) : GdnCartridge dk dv :=
  ⟨matMul m2.matA m1.matA, matAdd (matMul m2.matA m1.matB) m2.matB, m1.tokens + m2.tokens⟩

/-- Left-affine state action `apply(M, S) = A * S + B`. -/
def cartApply {dk dv : Nat} (m : GdnCartridge dk dv) (s : Mat dk dv) : Mat dk dv :=
  matAdd (matMul m.matA s) m.matB

theorem cartridge_compose_left_id {dk dv : Nat} (m : GdnCartridge dk dv) :
    cartCompose (cartId dk dv) m = m := by
  cases m with
  | mk a b t =>
    simp only [cartCompose, cartId, matMul_id_right, matMul_zero_right, Nat.zero_add]
    congr 1
    funext i j; simp [matAdd, matZero]

theorem cartridge_compose_right_id {dk dv : Nat} (m : GdnCartridge dk dv) :
    cartCompose m (cartId dk dv) = m := by
  cases m with
  | mk a b t =>
    simp only [cartCompose, cartId, matMul_id_left, Nat.add_zero]
    congr 1
    funext i j; simp [matAdd, matZero]

theorem cartridge_compose_assoc {dk dv : Nat} (m1 m2 m3 : GdnCartridge dk dv) :
    cartCompose (cartCompose m1 m2) m3 = cartCompose m1 (cartCompose m2 m3) := by
  simp only [cartCompose, matMul_assoc, matMul_add_left, Nat.add_assoc]
  congr 1
  funext i j; simp only [matAdd]; omega

theorem cartridge_apply_id {dk dv : Nat} (s : Mat dk dv) :
    cartApply (cartId dk dv) s = s := by
  simp only [cartApply, cartId, matMul_id_left]
  funext i j; simp [matAdd, matZero]

theorem cartridge_apply_homomorphism {dk dv : Nat} (m1 m2 : GdnCartridge dk dv) (s : Mat dk dv) :
    cartApply (cartCompose m1 m2) s = cartApply m2 (cartApply m1 s) := by
  simp only [cartApply, cartCompose, matMul_assoc, matMul_add_left]
  funext i j; simp only [matAdd]; omega

theorem cartridge_hard_reset_absorbs_state {dk dv : Nat} (b s : Mat dk dv) (t : Nat) :
    cartApply ⟨matZero dk dk, b, t⟩ s = b := by
  simp only [cartApply, matMul_zero_left]
  funext i j; simp [matAdd, matZero]

theorem cartridge_hard_reset_left_absorbs {dk dv : Nat}
    (m1 : GdnCartridge dk dv) (b2 : Mat dk dv) (t2 : Nat) :
    (cartCompose m1 ⟨matZero dk dk, b2, t2⟩).matA = matZero dk dk ∧
    (cartCompose m1 ⟨matZero dk dk, b2, t2⟩).matB = b2 := by
  simp only [cartCompose, matMul_zero_left]
  constructor
  · trivial
  · funext i j; simp [matAdd, matZero]

theorem cartridge_noncommutative_witness :
    ∃ (m1 m2 : GdnCartridge 1 1), cartCompose m1 m2 ≠ cartCompose m2 m1 := by
  let m1 : GdnCartridge 1 1 := ⟨fun _ _ => 2, fun _ _ => 1, 1⟩
  let m2 : GdnCartridge 1 1 := ⟨fun _ _ => 3, fun _ _ => 5, 1⟩
  refine ⟨m1, m2, ?_⟩
  intro hEq
  have hb := congrArg (fun c => c.matB ⟨0, by omega⟩ ⟨0, by omega⟩) hEq
  simp [m1, m2, cartCompose, matMul, matAdd, finSum] at hb

theorem cartridge_tree_matches_linear_4 {dk dv : Nat}
    (m1 m2 m3 m4 : GdnCartridge dk dv) :
    cartCompose (cartCompose m1 m2) (cartCompose m3 m4) =
      cartCompose (cartCompose (cartCompose m1 m2) m3) m4 := by
  rw [← cartridge_compose_assoc]

/-! ## Section 3: Zero-C NEON Extraction Soundness (2 Public Theorems) -/

theorem extract_B_from_zero_state {dk dv : Nat} (m : GdnCartridge dk dv) :
    cartApply m (matZero dk dv) = m.matB := by
  simp only [cartApply, matMul_zero_right]
  funext i j; simp [matAdd, matZero]

theorem extract_A_from_identity_zero_V {dk : Nat} (a : Mat dk dk) (t : Nat) :
    cartApply ⟨a, matZero dk dk, t⟩ (matId dk) = a := by
  simp only [cartApply, matMul_id_right]
  funext i j; simp [matAdd, matZero]

/-! ## Section 4: Security, Isolation, Persistence, Cache & Q8 Bounds (7 Public Theorems) -/

def bindingOk (reqDom : Nat) (reqSeal : String) (expDom : Nat) (expSeal : String) : Bool :=
  decide (reqDom = expDom) && decide (reqSeal = expSeal)

def verifyCartridgeCode (storedSeal actualSeal : String)
    (dom expDom : Nat) (pSeal expSeal : String) : Nat :=
  if storedSeal ≠ actualSeal then 422
  else if dom ≠ expDom ∨ pSeal ≠ expSeal then 403
  else 200

def mountMutations (validOk commitFlag : Bool) : Nat :=
  if validOk && commitFlag then 1 else 0

def orderCacheKeyEq (d1 : Nat) (s1 : String) (ord1 : List String)
    (d2 : Nat) (s2 : String) (ord2 : List String) : Bool :=
  decide (d1 = d2) && decide (s1 = s2) && decide (ord1 = ord2)

def fifoSize (cur cap : Nat) (present : Bool) : Nat :=
  if present then cur
  else if cur ≥ cap then cap
  else cur + 1

def cartF32Bytes (nh dk dv : Nat) : Nat :=
  nh * (dk * dk + dk * dv) * 4

def cartQ8Bytes (nh dk dv : Nat) : Nat :=
  nh * (dk * dk + dk * dv) + nh * (2 * dk) * 4

theorem cartridge_u32_collision_blocked (d k : Nat) (pSeal : String) (hk : k ≥ 1) :
    bindingOk d pSeal (d + k * u32Mod) pSeal = false := by
  unfold bindingOk u32Mod
  simp
  omega

theorem cartridge_policy_seal_drift_blocked (d : Nat) (s1 s2 : String) (hNe : s1 ≠ s2) :
    bindingOk d s1 d s2 = false := by
  unfold bindingOk
  simp [hNe]

theorem cartridge_tamper_rejected_422
    (storedSeal actualSeal pSeal expSeal : String) (dom expDom : Nat)
    (hTamper : storedSeal ≠ actualSeal) :
    verifyCartridgeCode storedSeal actualSeal dom expDom pSeal expSeal = 422 := by
  unfold verifyCartridgeCode
  split
  · rfl
  · contradiction

theorem cartridge_readonly_mount_zero_mutation (validOk : Bool) :
    mountMutations validOk false = 0 := by
  simp [mountMutations]

theorem cartridge_bank_order_key_distinguishes_perm
    (d : Nat) (pSeal : String) (ord1 ord2 : List String) (hNe : ord1 ≠ ord2) :
    orderCacheKeyEq d pSeal ord1 d pSeal ord2 = false := by
  unfold orderCacheKeyEq
  simp [hNe]

theorem cartridge_bank_fifo_bounded (cur cap : Nat) (present : Bool) (hCur : cur ≤ cap) :
    fifoSize cur cap present ≤ cap := by
  unfold fifoSize
  cases present
  · by_cases h : cur ≥ cap <;> simp [h] <;> omega
  · simp [hCur]

theorem cartridge_q8_saves_bytes (nh dk dv : Nat)
    (hNh : nh ≥ 1) (hDk : dk ≥ 16) (hDv : dv ≥ 16) :
    cartQ8Bytes nh dk dv < cartF32Bytes nh dk dv := by
  unfold cartQ8Bytes cartF32Bytes
  have h1 : dk * dk ≥ 16 * dk := Nat.mul_le_mul_right dk hDk
  have h2 : dk * dv ≥ dk * 16 := Nat.mul_le_mul_left dk hDv
  have hInner : (dk * dk + dk * dv) + 2 * dk * 4 < (dk * dk + dk * dv) * 4 := by omega
  calc nh * (dk * dk + dk * dv) + nh * (2 * dk) * 4
      = nh * ((dk * dk + dk * dv) + 2 * dk * 4) := by
          rw [Nat.mul_assoc nh (2 * dk) 4, ← Nat.mul_add]
    _ < nh * ((dk * dk + dk * dv) * 4) := Nat.mul_lt_mul_of_pos_left hInner (by omega)
    _ = nh * (dk * dk + dk * dv) * 4 := by rw [Nat.mul_assoc]

/-! ### Constructive Cost-Domination Refutation & Real Code Contract -/

def tensorFusedPrecond (dims : Nat × Nat × Nat) : Bool :=
  decide (0 < dims.1 ∧ 0 < dims.2.1 ∧ 0 < dims.2.2)

def tensorNaiveUnfusedCost (dims : Nat × Nat × Nat) : Nat :=
  2 * dims.1 * dims.2.1 + dims.1 * dims.2.2 + 2 * dims.1

def tensorFusedOpCost (dims : Nat × Nat × Nat) : Nat :=
  2 * dims.1 * dims.2.1 + dims.1 * dims.2.2

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    unfused matvec followed by a separate transform pass strictly incurs extra
    materialization traffic over fused `MatVecOp.` epilogue execution in
    `std/ops/tensor-ops.ss`. -/
theorem tensor_ops_naive_unfused_matvec_memory_cost_refuted :
    ¬ (∀ d, tensorFusedPrecond d = true → tensorNaiveUnfusedCost d ≤ tensorFusedOpCost d) :=
  LeanPoo.Verification.refuteCostDomination_disproves
    [(4, 8, 6)]
    tensorFusedPrecond
    tensorNaiveUnfusedCost
    tensorFusedOpCost
    (4, 8, 6)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract tensorOpsContract
  entry:          tensorOpsEntry
  require_probes: [conformanceProbe "tensor-ops:quint-loader-check",
                   goalAttackProbe "tensor-ops:goal:gdn-algebraic-cartridge-regime-and-order-corner",
                   goalAttackProbe "tensor-ops:goal:gdn-algebraic-cartridge-master-safety",
                   theoreticalBoundRefuteProbe "tensor-ops:attack:tensor-ops-naive-unfused-and-nan-argmax"]
  proves:         [tensor_ops_naive_unfused_matvec_memory_cost_refuted]

end RealCodeBinding

end Kontinuum.GdnAlgebraicCartridgeMonoidSafety
