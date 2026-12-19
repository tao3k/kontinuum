import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Challenge C7 (Bi-Temporal Causality x Incremental Lattice ASCENT x CALM):
  Unbounded Machine-Checked Semantic Proofs (`BiTemporalIncrementalLatticeAscent.lean`):
    1. Bi-Temporal Snapshot Semantics (`validTime × knowledgeTime`):
       - Audit immutability: future knowledge (`knownAt > kt`) never mutates past queries.
       - Refutation of single-clock stores on late-arriving retroactive retractions.
    2. Unbounded Kleene Least Fixed Point (`lfp T U`) over Arbitrary Universe `0 .. U-1`:
       - Monotonicity, ascending chain, pigeonhole convergence (`T (lfp T U) = lfp T U`
         in `<= U` steps!), and leastness (`∀ P, T P ⊆ P → lfp T U ⊆ P`).
    3. Refutation of Naive Support-Counting Incremental Delete:
       - Aggressive 3-node cycle (`0 -> 1 -> 2 -> 0`): retracting external seed `0`
         leaves ALL 3 nodes with `support == 1` (phantom self-supporting cycle!).
    4. Exact DRed (Delete-Rederive-Insert) Incremental ≡ Batch Squeeze Theorem:
       - For ALL arbitrary finite graphs (including arbitrary cycles!), over-deleting
         retraction-dependent tuples so `keep ⊆ lfp T' U` and re-iterating `T'` yields
         the EXACT same relation as full batch recomputation from `⊥`!
    5. Bounded Lattice Datalog (Demand 4-Lattice + Choice-Receipt 3-Lattice) &
       Refutation of Unstratified Negation (Non-Terminating Oscillation).
    6. CALM Theorem (Consistency As Logical Monotonicity):
       - Exact soundness of early continuation wakeup / `</think>` closure for monotone
         queries (with distinct-issuer `2-of-3` quorum proof).
       - Refutation #1: duplicate vote replay without issuer dedup (`LangGraph #9106`).
       - Refutation #2: premature commit on stratified negation (`ascent-live.ss`
         `pic_eligible` / `not(invalidated)`) before `frontier_closed = true`.
       - Necessity converse: every non-monotone query admits a falsifying extension.

  Zero-import standalone Lean 4 suite (auto-discovered by FunFlow DAG,
  verified with `-DwarningAsError=true`, zero `sorry`, zero custom axioms).
-/

namespace Kontinuum.Challenge.C7BiTemporalAscent

/-! ### 1. Bi-Temporal Relation Log (`validTime × knowledgeTime`) & Audit Immutability -/

structure BiTempEvent where
  fact      : Nat
  validFrom : Nat
  validTo   : Nat       -- inclusive valid interval [validFrom, validTo]
  knownAt   : Nat       -- monotonic transaction / knowledge clock
  isRetract : Bool      -- false = assert, true = retract
  deriving DecidableEq

def BiTempEvent.appliesAt (e : BiTempEvent) (f vt kt : Nat) : Bool :=
  decide (e.fact = f) &&
  decide (e.validFrom ≤ vt) &&
  decide (vt ≤ e.validTo) &&
  decide (e.knownAt ≤ kt)

/-- Fold append-only log in log order: latest applicable event at `(vt, kt)` determines truth. -/
def activeAt (log : List BiTempEvent) (vt kt f : Nat) : Bool :=
  log.foldl (fun cur e => if e.appliesAt f vt kt then !e.isRetract else cur) false

/-- Theorem 1 (Bi-Temporal Audit Immutability + Single-Clock Late-Arrival Refutation):
      1. Appending ANY event with `e.knownAt > kt` leaves `activeAt` bit-identical for EVERY
         fact `f` and EVERY `vt` (exact historical audit replay!).
      2. Refutation of single-clock (`vt`-only) stores: when fact `7` is asserted for `vt ∈ [0,5]`
         at `kt = 1` and retroactively retracted for `vt ∈ [0,5]` at `kt = 10`, querying
         `(vt=2, kt=5)` MUST return `true` while `(vt=2, kt=10)` MUST return `false`! -/
theorem bitemporal_audit_immutability_and_late_retraction :
    (∀ (log : List BiTempEvent) (e : BiTempEvent) (vt kt f : Nat),
      kt < e.knownAt →
      activeAt (log ++ [e]) vt kt f = activeAt log vt kt f) ∧
    (let log : List BiTempEvent := [⟨7, 0, 5, 1, false⟩, ⟨7, 0, 5, 10, true⟩]
     activeAt log 2 5 7 = true ∧ activeAt log 2 10 7 = false ∧
     activeAt log 2 5 7 ≠ activeAt log 2 10 7) := by
  constructor
  · intro log e vt kt f hgt
    unfold activeAt
    rw [List.foldl_append, List.foldl_cons, List.foldl_nil]
    have hna : e.appliesAt f vt kt = false := by
      unfold BiTempEvent.appliesAt
      have hle : ¬ (e.knownAt ≤ kt) := by omega
      simp [hle]
    simp [hna]
  · decide

/-! ### 2. Unbounded Kleene Least Fixed Point Over Arbitrary Finite Universe `0 .. U-1` -/

abbrev Rel := Nat → Bool

def relSub (U : Nat) (r1 r2 : Rel) : Prop :=
  ∀ x < U, r1 x = true → r2 x = true

def relEq (U : Nat) (r1 r2 : Rel) : Prop :=
  ∀ x < U, r1 x = r2 x

def relBot : Rel := fun _ => false

def isMonoOp (U : Nat) (T : Rel → Rel) : Prop :=
  ∀ r1 r2, relSub U r1 r2 → relSub U (T r1) (T r2)

def iterOp (T : Rel → Rel) : Nat → Rel → Rel
  | 0, s => s
  | n + 1, s => T (iterOp T n s)

def countTrue : Nat → Rel → Nat
  | 0, _ => 0
  | n + 1, r => (if r n then 1 else 0) + countTrue n r

private theorem countTrue_le (U : Nat) (r : Rel) : countTrue U r ≤ U := by
  induction U with
  | zero => simp [countTrue]
  | succ n ih =>
    unfold countTrue
    split <;> omega

private theorem countTrue_mono {U : Nat} {r1 r2 : Rel} (h : relSub U r1 r2) :
    countTrue U r1 ≤ countTrue U r2 := by
  induction U with
  | zero => simp [countTrue]
  | succ n ih =>
    have hprev : relSub n r1 r2 := fun x hx => h x (by omega)
    have ih' := ih hprev
    have hn : r1 n = true → r2 n = true := h n (by omega)
    unfold countTrue
    cases h1 : r1 n <;> cases h2 : r2 n
    · simp; omega
    · simp; omega
    · exfalso; have := hn h1; rw [h2] at this; contradiction
    · simp; omega

private theorem countTrue_strict_of_sub_ne {U : Nat} {r1 r2 : Rel}
    (hsub : relSub U r1 r2) (x : Nat) (hx : x < U)
    (h1 : r1 x = false) (h2 : r2 x = true) :
    countTrue U r1 < countTrue U r2 := by
  induction U with
  | zero => omega
  | succ n ih =>
    have hprev : relSub n r1 r2 := fun y hy => hsub y (by omega)
    by_cases hxn : x = n
    · subst hxn
      have hle := countTrue_mono hprev
      simp [countTrue, h1, h2]; omega
    · have hlt := ih hprev (by omega)
      have hn : r1 n = true → r2 n = true := hsub n (by omega)
      unfold countTrue
      cases hr1 : r1 n <;> cases hr2 : r2 n
      · simp; omega
      · simp; omega
      · exfalso; have := hn hr1; rw [hr2] at this; contradiction
      · simp; omega

private theorem relEq_of_sub_both {U : Nat} {r1 r2 : Rel}
    (h1 : relSub U r1 r2) (h2 : relSub U r2 r1) : relEq U r1 r2 := by
  intro x hx
  cases ha : r1 x <;> cases hb : r2 x
  · rfl
  · exfalso; have := h2 x hx hb; rw [ha] at this; contradiction
  · exfalso; have := h1 x hx ha; rw [hb] at this; contradiction
  · rfl

private theorem iterOp_mono {U : Nat} {T : Rel → Rel} (hM : isMonoOp U T)
    (n : Nat) {r1 r2 : Rel} (hsub : relSub U r1 r2) :
    relSub U (iterOp T n r1) (iterOp T n r2) := by
  induction n with
  | zero => exact hsub
  | succ k ih => exact hM _ _ ih

private theorem iterOp_bot_asc {U : Nat} {T : Rel → Rel} (hM : isMonoOp U T) (n : Nat) :
    relSub U (iterOp T n relBot) (iterOp T (n + 1) relBot) := by
  induction n with
  | zero =>
    intro x _ hx; simp [iterOp, relBot] at hx
  | succ k ih => exact hM _ _ ih

private theorem iterOp_stable_after_fix {U : Nat} {T : Rel → Rel} (hM : isMonoOp U T)
    (k : Nat) (s : Rel) (hfix : relEq U (T s) s) :
    relEq U (iterOp T k s) s := by
  induction k with
  | zero => intro x _; rfl
  | succ m ih =>
    have hs1 : relSub U (iterOp T m s) s := fun x hx ht => (ih x hx) ▸ ht
    have hs2 : relSub U s (iterOp T m s) := fun x hx ht => (ih x hx).symm ▸ ht
    have ht1 : relSub U (T (iterOp T m s)) (T s) := hM _ _ hs1
    have ht2 : relSub U (T s) (T (iterOp T m s)) := hM _ _ hs2
    intro x hx
    have heq := relEq_of_sub_both ht1 ht2 x hx
    exact Eq.trans heq (hfix x hx)

private theorem iterOp_add (T : Rel → Rel) (a b : Nat) (s : Rel) :
    iterOp T (a + b) s = iterOp T a (iterOp T b s) := by
  induction a with
  | zero => simp [iterOp]
  | succ m ih =>
    have : m + 1 + b = (m + b) + 1 := by omega
    rw [this, iterOp, iterOp, ih]

private theorem exists_fix_le_U {U : Nat} {T : Rel → Rel} (hM : isMonoOp U T) :
    ∀ m, (∀ k < m, ¬ relEq U (iterOp T (k + 1) relBot) (iterOp T k relBot)) →
      m ≤ countTrue U (iterOp T m relBot) := by
  intro m
  induction m with
  | zero => intro _; omega
  | succ j ih =>
    intro hne
    have hprev : j ≤ countTrue U (iterOp T j relBot) :=
      ih (fun k hk => hne k (by omega))
    have hnotj : ¬ relEq U (iterOp T (j + 1) relBot) (iterOp T j relBot) :=
      hne j (by omega)
    have hasc : relSub U (iterOp T j relBot) (iterOp T (j + 1) relBot) :=
      iterOp_bot_asc hM j
    -- Extract a witness `x < U` where `iterOp T j = false` and `iterOp T (j+1) = true`:
    have hex : ∃ x < U, iterOp T j relBot x = false ∧ iterOp T (j + 1) relBot x = true := by
      have hfind : ∀ n ≤ U, (∃ x < n, iterOp T j relBot x ≠ iterOp T (j + 1) relBot x) ∨
          (∀ x < n, iterOp T j relBot x = iterOp T (j + 1) relBot x) := by
        intro n _
        induction n with
        | zero => exact Or.inr (fun _ hx => by omega)
        | succ t iht =>
          cases iht (by omega) with
          | inl hw =>
            rcases hw with ⟨x, hx, hdiff⟩
            exact Or.inl ⟨x, by omega, hdiff⟩
          | inr hall =>
            by_cases ht : iterOp T j relBot t = iterOp T (j + 1) relBot t
            · exact Or.inr (fun x hx => if hxt : x = t then hxt ▸ ht else hall x (by omega))
            · exact Or.inl ⟨t, by omega, ht⟩
      cases hfind U (Nat.le_refl U) with
      | inr hall =>
        exfalso; exact hnotj (fun x hx => (hall x hx).symm)
      | inl hw =>
        rcases hw with ⟨x, hx, hdiff⟩
        cases h1 : iterOp T j relBot x <;> cases h2 : iterOp T (j + 1) relBot x
        · exact absurd (Eq.trans h1 h2.symm) hdiff
        · exact ⟨x, hx, h1, h2⟩
        · exfalso; have := hasc x hx h1; rw [h2] at this; contradiction
        · exact absurd (Eq.trans h1 h2.symm) hdiff
    rcases hex with ⟨x, hx, h1, h2⟩
    have hlt := countTrue_strict_of_sub_ne hasc x hx h1 h2
    omega

/-- Least fixed point computed in `U` iterations over arbitrary finite universe `0 .. U-1`. -/
def lfp (T : Rel → Rel) (U : Nat) : Rel := iterOp T U relBot

/-- Theorem 2 (Unbounded Kleene Fixed-Point Convergence & Leastness):
    For EVERY finite universe size `U : Nat` and EVERY monotone operator `T`:
      1. `T (lfp T U) = lfp T U` on `0 .. U-1` (exact pigeonhole convergence in `<= U` steps!).
      2. For EVERY pre-fixed point `P` (`T P ⊆ P`), `lfp T U ⊆ P` (true leastness!). -/
theorem kleene_lfp_convergent_and_least (U : Nat) (T : Rel → Rel) (hM : isMonoOp U T) :
    relEq U (T (lfp T U)) (lfp T U) ∧
    (∀ P : Rel, relSub U (T P) P → relSub U (lfp T U) P) := by
  constructor
  · -- By pigeonhole, some `k <= U` must satisfy `iterOp T (k+1) ⊥ = iterOp T k ⊥`.
    have hex : ∃ k ≤ U, relEq U (iterOp T (k + 1) relBot) (iterOp T k relBot) := by
      have hsearch : ∀ n, (∃ k < n, relEq U (iterOp T (k + 1) relBot) (iterOp T k relBot)) ∨
          (∀ k < n, ¬ relEq U (iterOp T (k + 1) relBot) (iterOp T k relBot)) := by
        intro n
        induction n with
        | zero => exact Or.inr (fun _ hk => by omega)
        | succ t iht =>
          cases iht with
          | inl hw => rcases hw with ⟨k, hk, heq⟩; exact Or.inl ⟨k, by omega, heq⟩
          | inr hall =>
            by_cases ht : relEq U (iterOp T (t + 1) relBot) (iterOp T t relBot)
            · exact Or.inl ⟨t, by omega, ht⟩
            · exact Or.inr (fun k hk => if hkt : k = t then hkt ▸ ht else hall k (by omega))
      cases hsearch (U + 1) with
      | inl hw => rcases hw with ⟨k, hk, heq⟩; exact ⟨k, by omega, heq⟩
      | inr hall =>
        exfalso
        have hge := exists_fix_le_U hM (U + 1) hall
        have hle := countTrue_le U (iterOp T (U + 1) relBot)
        omega
    rcases hex with ⟨k, hk, hfix⟩
    have hstab : relEq U (iterOp T (U - k) (iterOp T k relBot)) (iterOp T k relBot) :=
      iterOp_stable_after_fix hM (U - k) (iterOp T k relBot) hfix
    have hsplit : U - k + k = U := by omega
    have hlfp : relEq U (lfp T U) (iterOp T k relBot) := by
      intro x hx
      have heqOp : lfp T U = iterOp T (U - k) (iterOp T k relBot) := by
        unfold lfp; rw [← iterOp_add, hsplit]
      rw [heqOp]
      exact hstab x hx
    have h1 : relSub U (lfp T U) (iterOp T k relBot) := fun x hx ht => (hlfp x hx) ▸ ht
    have h2 : relSub U (iterOp T k relBot) (lfp T U) := fun x hx ht => (hlfp x hx).symm ▸ ht
    have ht := relEq_of_sub_both (hM _ _ h1) (hM _ _ h2)
    intro x hx
    exact Eq.trans (ht x hx) (Eq.trans (hfix x hx) (hlfp x hx).symm)
  · intro P hpre
    have hgo : ∀ n, relSub U (iterOp T n relBot) P := by
      intro n
      induction n with
      | zero => intro x _ hx; simp [iterOp, relBot] at hx
      | succ m ih =>
        intro x hx ht
        exact hpre x hx (hM _ _ ih x hx ht)
    exact hgo U

/-! ### 3. 3-Node Self-Supporting Cycle Refutation vs. Exact DRed Squeeze Theorem -/

/-- 3-node directed cycle `0 -> 1 -> 2 -> 0` reachability operator with external seed `hasSeed`. -/
def cycle3Op (hasSeed : Bool) (r : Rel) : Rel := fun x =>
  match x with
  | 0 => hasSeed || r 2
  | 1 => r 0
  | 2 => r 1
  | _ => false

/-- Support count of each node in `cycle3Op false` when starting from all-reachable `[T, T, T]`. -/
def cycle3SupportAfterSeedRetract (r : Rel) (x : Nat) : Nat :=
  match x with
  | 0 => if r 2 then 1 else 0
  | 1 => if r 0 then 1 else 0
  | 2 => if r 1 then 1 else 0
  | _ => 0

/-- Theorem 3 (Refutation of Naive Support-Counting Delete on a 3-Node Cycle):
    With `seed 0 = true`, `lfp = {0, 1, 2}`. After retracting `seed 0` (`hasSeed = false`):
      - True batch `lfp (cycle3Op false) 3` is EMPTY (`false` on 0, 1, 2)!
      - Yet naive reference-counting delete sees `support >= 1` for EVERY node (`0←2, 1←0, 2←1`),
        retaining a PHANTOM self-supporting cycle (`true ≠ false` on all 3 nodes!). -/
theorem refute_naive_refcount_delete_3node_cycle :
    let prev : Rel := fun x => decide (x < 3)
    -- Before retract: all 3 reachable under true lfp
    lfp (cycle3Op true) 3 0 = true ∧
    lfp (cycle3Op true) 3 1 = true ∧
    lfp (cycle3Op true) 3 2 = true ∧
    -- After retract: true batch lfp is EMPTY
    lfp (cycle3Op false) 3 0 = false ∧
    lfp (cycle3Op false) 3 1 = false ∧
    lfp (cycle3Op false) 3 2 = false ∧
    -- Naive refcount delete STILL sees support == 1 on ALL 3 nodes (phantom cycle!):
    cycle3SupportAfterSeedRetract prev 0 = 1 ∧
    cycle3SupportAfterSeedRetract prev 1 = 1 ∧
    cycle3SupportAfterSeedRetract prev 2 = 1 := by
  decide

/-- DRed incremental maintenance: after over-deleting retraction-dependent tuples leaving
    `keep`, re-iterate updated monotone operator `T'` to convergence (`U` steps). -/
def dredMaintain (T' : Rel → Rel) (U : Nat) (keep : Rel) : Rel :=
  iterOp T' U keep

/-- Theorem 4 (Exact DRed `incremental ≡ batch` Squeeze Theorem — Arbitrary Cyclic Graphs!):
    For EVERY universe size `U`, EVERY monotone updated operator `T'`, and EVERY surviving
    over-deleted seed set `keep` that retains only tuples provably inside `lfp T' U`:
      `dredMaintain T' U keep` is POINTWISE IDENTICAL (`=`) to full batch `lfp T' U`!
    (Works on arbitrary directed graphs with arbitrary cycles, never leaving phantom cycles!) -/
theorem dred_incremental_eq_batch_exact
    (U : Nat) (T' : Rel → Rel) (hM : isMonoOp U T') (keep : Rel)
    (hSafeOverDel : relSub U keep (lfp T' U)) :
    relEq U (dredMaintain T' U keep) (lfp T' U) := by
  have hfix : relEq U (T' (lfp T' U)) (lfp T' U) := (kleene_lfp_convergent_and_least U T' hM).1
  have hlo : relSub U (lfp T' U) (dredMaintain T' U keep) := by
    unfold lfp dredMaintain
    exact iterOp_mono hM U (fun _ _ hx => by simp [relBot] at hx)
  have hhi : relSub U (dredMaintain T' U keep) (lfp T' U) := by
    unfold dredMaintain
    have h1 := iterOp_mono hM U hSafeOverDel
    have hstab := iterOp_stable_after_fix hM U (lfp T' U) hfix
    intro x hx ht
    exact (hstab x hx) ▸ (h1 x hx ht)
  exact relEq_of_sub_both hhi hlo

/-! ### 4. Lattice Datalog (4-Element Demand Lattice & Non-Monotone Oscillation Refutation) -/

/-- Exact 4-element continuation demand lattice (`continuation-demand-summary.org` §2). -/
inductive DemandLat where
  | unreachable
  | coveredOnly
  | escapeOnly
  | both
  deriving DecidableEq

def DemandLat.join : DemandLat → DemandLat → DemandLat
  | .unreachable, y => y
  | x, .unreachable => x
  | .coveredOnly, .coveredOnly => .coveredOnly
  | .escapeOnly, .escapeOnly => .escapeOnly
  | _, _ => .both

/-- Exact 4-element choice-receipt lattice (`ContinuationChoiceElimination.lean`). -/
inductive ReceiptLat where
  | undecided
  | forcedYes
  | forcedNo
  | contradiction
  deriving DecidableEq

def ReceiptLat.join : ReceiptLat → ReceiptLat → ReceiptLat
  | .undecided, y => y
  | x, .undecided => x
  | .forcedYes, .forcedYes => .forcedYes
  | .forcedNo, .forcedNo => .forcedNo
  | _, _ => .contradiction

/-- Theorem 5 (Join-Semilattice Laws + Unstratified Negation Non-Termination Refutation):
      1. Both `DemandLat.join` and `ReceiptLat.join` are commutative, associative, and
         idempotent (guaranteeing order-independent parallel Actor-Fanout ASCENT merging!).
      2. Refutation: unstratified negation `negOp r x := !(r x)` has NO fixed point on any
         non-empty universe (`U >= 1`) and oscillates forever! -/
theorem lattices_aci_and_unstratified_negation_refutation :
    (∀ a b : DemandLat, a.join b = b.join a) ∧
    (∀ a b c : DemandLat, (a.join b).join c = a.join (b.join c)) ∧
    (∀ a : DemandLat, a.join a = a) ∧
    (∀ a b : ReceiptLat, a.join b = b.join a) ∧
    (∀ a b c : ReceiptLat, (a.join b).join c = a.join (b.join c)) ∧
    (∀ a : ReceiptLat, a.join a = a) ∧
    (∀ r : Rel, ¬ relEq 1 (fun x => !(r x)) r) := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro a b; cases a <;> cases b <;> rfl
  · intro a b c; cases a <;> cases b <;> cases c <;> rfl
  · intro a; cases a <;> rfl
  · intro a b; cases a <;> cases b <;> rfl
  · intro a b c; cases a <;> cases b <;> cases c <;> rfl
  · intro a; cases a <;> rfl
  · intro r heq
    have h0 := heq 0 (by omega)
    cases hr : r 0 <;> simp [hr] at h0

/-! ### 5. CALM Theorem: Monotone Early Wake / `</think>` Closure vs. Stratified Negation -/

def isMonotoneQuery (Q : List Nat → Bool) : Prop :=
  ∀ e1 e2, (∀ x ∈ e1, x ∈ e2) → Q e1 = true → Q e2 = true

def distinctCount : List Nat → Nat
  | [] => 0
  | x :: xs => (if xs.contains x then 0 else 1) + distinctCount xs

/-- Safe 2-of-3 quorum query over distinct tool issuers (`graph-kv-architecture-goal.org` #1). -/
def quorum2Of3 (issuers : List Nat) : Bool :=
  decide (distinctCount issuers ≥ 2)

/-- Buggy duplicate-sensitive quorum query (forgets issuer deduplication!). -/
def buggyQuorumRawLen (issuers : List Nat) : Bool :=
  decide (issuers.length ≥ 2)

/-- Stratified negation query mirroring `compiler/c4-graph-kv/ascent-live.ss:79` `pic_eligible`:
    true iff node has NO `coupled` edge (id 1) and NO `invalidated` edge (id 2). -/
def picEligibleQuery (flags : List Nat) : Bool :=
  !(flags.contains 1) && !(flags.contains 2)

private theorem distinctCount_mono :
    ∀ (e1 e2 : List Nat), (∀ x ∈ e1, x ∈ e2) → distinctCount e1 ≤ distinctCount e2
  | [], _, _ => by simp [distinctCount]
  | x :: xs, e2, hsub => by
    have : distinctCount (x :: xs) = (if xs.contains x then 0 else 1) + distinctCount xs := rfl
    rw [this]
    split
    · have ih := distinctCount_mono xs e2 (fun y hy => hsub y (by simp [hy]))
      omega
    · rename_i hnc
      have hnx : x ∉ xs := fun hm => hnc (List.contains_iff_mem.mpr hm)
      have hx2 : x ∈ e2 := hsub x (by simp)
      have hxs : ∀ y ∈ xs, y ∈ e2.filter (fun z => z != x) := by
        intro y hy
        have hne : y ≠ x := fun heq => hnx (heq ▸ hy)
        exact List.mem_filter.mpr ⟨hsub y (by simp [hy]), bne_iff_ne.mpr hne⟩
      have hrec := distinctCount_mono xs (e2.filter (fun z => z != x)) hxs
      have hdrop : ∀ (ys : List Nat), x ∈ ys →
          distinctCount (ys.filter (fun z => z != x)) + 1 ≤ distinctCount ys := by
        intro ys
        induction ys with
        | nil => intro h; simp at h
        | cons a rest ih =>
          intro hm
          simp only [List.mem_cons] at hm
          by_cases hax : a = x
          · subst hax
            simp only [List.filter_cons, bne_self_eq_false, Bool.false_eq_true, ↓reduceIte]
            have hdef : distinctCount (a :: rest) = (if rest.contains a then 0 else 1) + distinctCount rest := rfl
            rw [hdef]
            split
            · rename_i hmem
              have := ih (List.contains_iff_mem.mp hmem)
              omega
            · have hsame : rest.filter (fun z => z != a) = rest := by
                apply List.filter_eq_self.mpr
                intro z hz
                apply bne_iff_ne.mpr
                intro hza
                subst hza
                rename_i hnm
                exact hnm (List.contains_iff_mem.mpr hz)
              rw [hsame]; omega
          · have hne : (a != x) = true := bne_iff_ne.mpr hax
            have hrest : x ∈ rest := hm.elim (fun h => absurd h.symm hax) id
            have ih' := ih hrest
            simp only [List.filter_cons, hne, ↓reduceIte]
            have hd1 : distinctCount (a :: rest.filter (fun z => z != x)) =
                (if (rest.filter (fun z => z != x)).contains a then 0 else 1) +
                distinctCount (rest.filter (fun z => z != x)) := rfl
            have hd2 : distinctCount (a :: rest) =
                (if rest.contains a then 0 else 1) + distinctCount rest := rfl
            rw [hd1, hd2]
            split <;> split
            · omega
            · rename_i hc1 hc2
              exfalso
              have hm1 := List.contains_iff_mem.mp hc1
              exact hc2 (List.contains_iff_mem.mpr (List.mem_filter.mp hm1).1)
            · rename_i hc1 hc2
              exfalso
              have hm2 := List.contains_iff_mem.mp hc2
              exact hc1 (List.contains_iff_mem.mpr (List.mem_filter.mpr ⟨hm2, hne⟩))
            · omega
      have hd := hdrop e2 hx2
      omega

/-- Theorem 6 (CALM Early-Wake Soundness, Necessity & Stratified-Negation Refutation):
      1. Positive: `quorum2Of3` is strictly monotone (`isMonotoneQuery quorum2Of3`) — safe
         to wake continuation `k` as soon as 2 distinct issuers approve, BEFORE slow tool 3!
      2. Refutation #1 (`LangGraph #9106` replay): `[0, 0]` tricks `buggyQuorumRawLen` into
         `true`, while `quorum2Of3 [0, 0] = false` (only 1 distinct issuer!).
      3. Refutation #2 (`ascent-live.ss` `pic_eligible` / `not(contradicted)`): `picEligibleQuery`
         is NOT monotone (`[] ⊆ [1]`, yet `true` flips to `false`!) — Plane B MUST wait for
         `frontier_closed = true` before early `</think>` closure on any negated condition!
      4. Converse: ANY non-monotone query `Q` admits a falsifying extension `e1 ⊆ e2`! -/
theorem calm_early_wake_soundness_and_refutations :
    isMonotoneQuery quorum2Of3 ∧
    (buggyQuorumRawLen [0, 0] = true ∧ quorum2Of3 [0, 0] = false) ∧
    (quorum2Of3 [0, 2] = true ∧ quorum2Of3 [0, 2, 1] = true) ∧
    (¬ isMonotoneQuery picEligibleQuery) ∧
    (∀ Q, ¬ isMonotoneQuery Q → ∃ e1 e2, (∀ x ∈ e1, x ∈ e2) ∧ Q e1 = true ∧ Q e2 = false) := by
  refine ⟨?_, by decide, by decide, ?_, ?_⟩
  · intro e1 e2 hsub hq
    unfold quorum2Of3 at hq ⊢
    simp only [decide_eq_true_eq] at hq ⊢
    exact Nat.le_trans hq (distinctCount_mono e1 e2 hsub)
  · intro hm
    have h := hm [] [1] (fun _ hx => by simp at hx) (by decide)
    have hf : picEligibleQuery [1] = false := by decide
    rw [hf] at h; contradiction
  · intro Q hnm
    unfold isMonotoneQuery at hnm
    by_cases hex : ∃ e1 e2, (∀ x ∈ e1, x ∈ e2) ∧ Q e1 = true ∧ Q e2 = false
    · exact hex
    · exfalso
      apply hnm
      intro e1 e2 hsub h1
      cases h2 : Q e2 with
      | true => rfl
      | false => exact absurd ⟨e1, e2, hsub, h1, h2⟩ hex

/-! ### Constructive Optimization Refutation & Real Code Contract -/

def thinkDeductionVerifiedClose (cfg : Bool × Bool × Bool) : Bool :=
  cfg.1 && cfg.2.1 && cfg.2.2

def thinkDeductionNaiveClose (_cfg : Bool × Bool × Bool) : Bool :=
  true

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    a naive early `</think>` closure policy that bypasses certified fact projection,
    open-frontier CALM guarding under contradictions, or strict net-gain gating
    violates `reasoning/temporal-causality/think-deduction.ss`. -/
theorem think_deduction_naive_early_close_and_uncertified_refuted :
    ¬ (∀ cfg, (thinkDeductionVerifiedClose cfg == thinkDeductionNaiveClose cfg) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [(false, false, false)]
    thinkDeductionVerifiedClose
    thinkDeductionNaiveClose
    (fun _ s o => s == o)
    (false, false, false)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract thinkDeductionContract
  entry:          thinkDeductionEntry
  require_probes: [conformanceProbe "think-deduction:quint-loader-check",
                   goalAttackProbe "think-deduction:goal:bitemporal-rewind-saga-corner",
                   goalAttackProbe "think-deduction:goal:bitemporal-rewind-saga-master-safety",
                   optimizationRefuteProbe "think-deduction:attack:think-deduction-naive-early-close-and-uncertified"]
  proves:         [think_deduction_naive_early_close_and_uncertified_refuted,
                   calm_early_wake_soundness_and_refutations]

end RealCodeBinding

end Kontinuum.Challenge.C7BiTemporalAscent
