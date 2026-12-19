/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unified Delimited-Continuation & Atomic Epoch Header Formalization
  (`ContinuationEpochHeaderSafety.lean`):

  Mechanizes the complete integrated invariants across:
    1. Single-word 60-bit unboxed inline atomic continuation header
       `state:2 | mode:1 | dirty:1 | gen:12 | epoch:44` (exact Gambit 64-bit
       non-negative fixnum fit `< 2^60`, bit-16 epoch parity with C6
       `strata-pack-word`, zero extra heap box allocation).
    2. ABA-freedom across `PENDING -> CLONING -> PENDING` via monotonic 12-bit
       `gen` and zero-TOCTOU async bi-temporal invalidation (`dirty` bit checked
       in the same hardware CAS as `PENDING -> RESUMED`, plus refutation of
       split `checkDirty(); casState()`).
    3. NEW `C5 x C6` Tri-Domain Parked-Continuation QSBR Reclamation:
       refutes dual-epoch QSBR (`cpuSafe > retireEp ∧ gpuFence > retireEp`)
       when a CPU thread suspends a continuation holding epoch `e` and crosses
       a safepoint (parked-continuation UAF!), then proves soundness & liveness
       of adding `∀ k ∈ parked, k.epoch > retireEp`.
    4. Partial clone failure LIFO rollback refcount conservation (arbitrary
       failure index `i`) and clone-before-promote `oneShot` preservation.
    5. Compile-time 4-mode static prompt specialization lattice (`absent`,
       `tailOnce`, `linearOnce`, `multi`) — structural induction soundness.
    6. Compile-time static `Frame Demand Descriptor` AST extractor — structural
       induction soundness + forced `opaque = true` widening on indirect/foreign
       calls + refutation of optimistic extraction.
    7. Per-branch exact surgical `p_min`, `<think>` buffered `toolCommitFloor`
       escalation (`sse = 0` blocked!), and `C3 x C8` QSA 4-token block demotion.
    8. Nested `fast-abort` inside multi-shot resumed continuation — refutes
       undelimited `with-catch` (`call/cc` time-travel) and verifies delimited
       prompt-scoped `abort`.

  Zero-import standalone Lean 4 suite (auto-discovered by FunFlow DAG,
  verified with `-DwarningAsError=true`, zero `sorry`, zero custom axioms).
-/

namespace Kontinuum.Continuation.EpochHeader

/-! ### 1. Exact 60-Bit Packed Atomic Continuation Header Word -/

def GAMBIT_FIXNUM_POS_BOUND : Nat := 2 ^ 60   -- #x1000000000000000
def EPOCH_44_BOUND : Nat := 2 ^ 44            -- #x100000000000
def GEN_12_BOUND : Nat := 2 ^ 12              -- 4096

def STATE_PENDING : Nat := 0
def STATE_RESUMED : Nat := 1
def STATE_ABORTED : Nat := 2
def STATE_CLONING : Nat := 3

def MODE_ONE_SHOT : Nat := 0
def MODE_MULTI_SHOT : Nat := 1

/-- Single-word 60-bit continuation header:
    `bits [0..1] = state`, `bit [2] = mode`, `bit [3] = dirty`,
    `bits [4..15] = gen`, `bits [16..59] = epoch` (bit-16 aligned with C6 strata word!). -/
def packContWord (state mode dirty gen epoch : Nat) : Nat :=
  (state % 4)
    + 4 * (mode % 2)
    + 8 * (dirty % 2)
    + 16 * (gen % GEN_12_BOUND)
    + 65536 * (epoch % EPOCH_44_BOUND)

def unpackState (w : Nat) : Nat := w % 4
def unpackMode  (w : Nat) : Nat := (w / 4) % 2
def unpackDirty (w : Nat) : Nat := (w / 8) % 2
def unpackGen   (w : Nat) : Nat := (w / 16) % GEN_12_BOUND
def unpackEpoch (w : Nat) : Nat := (w / 65536) % EPOCH_44_BOUND

/-- C6 Scheme `moe-strata-cache.ss` residency word (`tier:2 | pins:14 | epoch:44`). -/
def packStrataWord (tier pins epoch : Nat) : Nat :=
  (tier % 4) + 4 * (pins % 16384) + 65536 * (epoch % EPOCH_44_BOUND)

def unpackStrataEpoch (w : Nat) : Nat := (w / 65536) % EPOCH_44_BOUND

/-- Theorem 1 (60-Bit Fit, Exact 5-Field Bijection & C6 Epoch Alignment):
    Every valid `(state, mode, dirty, gen, epoch)` packs strictly below `2^60`
    (zero bignum boxing in Gambit 64-bit), round-trips all 5 fields losslessly,
    shares the exact bit-16 `epoch` slot with `C6` `strata-pack-word`, and does
    not wrap at the legacy 16-bit `65536` boundary. -/
theorem cont_word_60bit_fit_and_bijection
    (state mode dirty gen epoch : Nat)
    (hs : state < 4) (hm : mode < 2) (hd : dirty < 2)
    (hg : gen < GEN_12_BOUND) (he : epoch < EPOCH_44_BOUND)
    (tier pins : Nat) :
    let w := packContWord state mode dirty gen epoch
    w < GAMBIT_FIXNUM_POS_BOUND ∧
    unpackState w = state ∧
    unpackMode w = mode ∧
    unpackDirty w = dirty ∧
    unpackGen w = gen ∧
    unpackEpoch w = epoch ∧
    unpackEpoch w = unpackStrataEpoch (packStrataWord tier pins epoch) ∧
    unpackEpoch (packContWord 0 0 0 0 65536) = 65536 ∧
    (65536 % 65536 = 0) := by
  simp only [GEN_12_BOUND, EPOCH_44_BOUND] at hg he
  simp only [packContWord, unpackState, unpackMode, unpackDirty, unpackGen, unpackEpoch,
             packStrataWord, unpackStrataEpoch, GAMBIT_FIXNUM_POS_BOUND, EPOCH_44_BOUND,
             GEN_12_BOUND]
  refine ⟨by omega, by omega, by omega, by omega, by omega, by omega, by omega, by decide, by decide⟩

/-! ### 2. ABA-Freedom & Zero-TOCTOU Atomic Dirty Check -/

/-- Atomic CAS resume: succeeds iff `cur` equals expected `PENDING` with `dirty = 0`. -/
def atomicClaimResume (cur : Nat) : Option Nat :=
  if unpackState cur = STATE_PENDING ∧ unpackDirty cur = 0 then
    some (packContWord STATE_RESUMED (unpackMode cur) 0 (unpackGen cur) (unpackEpoch cur))
  else
    none

/-- Atomic async invalidation: marks `dirty = 1` and increments `gen` while `PENDING`. -/
def atomicMarkDirty (cur : Nat) : Option Nat :=
  if unpackState cur = STATE_PENDING then
    some (packContWord STATE_PENDING (unpackMode cur) 1 ((unpackGen cur + 1) % GEN_12_BOUND) (unpackEpoch cur))
  else
    none

/-- Atomic clone unlock (`CLONING -> PENDING`, `mode = MULTI_SHOT`, `gen + 1`). -/
def cloneUnlockWord (modeAfter dirty gen epoch : Nat) : Nat :=
  packContWord STATE_PENDING modeAfter dirty ((gen + 1) % GEN_12_BOUND) epoch

/-- Buggy split check-then-CAS state where `dirty` lives in a separate cell from `state`. -/
structure SplitGuard where
  state : Nat
  dirty : Bool
  deriving DecidableEq

/-- Theorem 2 (ABA-Freedom & Zero-TOCTOU Async Invalidation + Split-Cell Refutation):
    1. Any clone cycle `PENDING(gen) -> CLONING -> PENDING(gen+1)` produces a strictly
       distinct 60-bit word, preventing ABA on a stale `expected` header.
    2. After `atomicMarkDirty` succeeds on a `PENDING` word, `atomicClaimResume`
       is unconditionally rejected (`none`).
    3. Every successful `atomicClaimResume` establishes `dirty = 0` at linearization.
    4. Refutation: separating `dirty` from `state` allows Thread A to observe
       `dirty = false`, Thread B to mark `dirty = true`, and Thread A's `state` CAS
       to STILL commit `RESUMED` on an invalidated continuation! -/
theorem cont_word_gen_aba_freedom_and_zero_toctou
    (mode dirty gen epoch : Nat) :
    let w0 := packContWord STATE_PENDING mode dirty gen epoch
    let wPromoted := cloneUnlockWord MODE_MULTI_SHOT dirty gen epoch
    w0 ≠ wPromoted ∧
    (∀ w1, atomicMarkDirty w0 = some w1 → atomicClaimResume w1 = none) ∧
    (∀ cur next, atomicClaimResume cur = some next →
      unpackState cur = STATE_PENDING ∧ unpackDirty cur = 0 ∧ unpackState next = STATE_RESUMED) ∧
    (∃ s0 sMid sBad : SplitGuard,
      s0.dirty = false ∧
      sMid = { s0 with dirty := true } ∧
      sMid.state = STATE_PENDING ∧
      sBad = { sMid with state := STATE_RESUMED } ∧
      sBad.dirty = true ∧ sBad.state = STATE_RESUMED) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro heq
    have hgen : unpackGen (packContWord STATE_PENDING mode dirty gen epoch) =
                unpackGen (cloneUnlockWord MODE_MULTI_SHOT dirty gen epoch) := congrArg unpackGen heq
    simp only [cloneUnlockWord, packContWord, unpackGen, GEN_12_BOUND, EPOCH_44_BOUND,
               STATE_PENDING, MODE_MULTI_SHOT] at hgen
    omega
  · intro w1 hmark
    have hst : unpackState (packContWord STATE_PENDING mode dirty gen epoch) = STATE_PENDING := by
      simp only [packContWord, unpackState, STATE_PENDING]; omega
    simp only [atomicMarkDirty, hst, ↓reduceIte, Option.some.injEq] at hmark
    subst hmark
    have hd1 : unpackDirty (packContWord STATE_PENDING
        (unpackMode (packContWord STATE_PENDING mode dirty gen epoch))
        1
        ((unpackGen (packContWord STATE_PENDING mode dirty gen epoch) + 1) % GEN_12_BOUND)
        (unpackEpoch (packContWord STATE_PENDING mode dirty gen epoch))) = 1 := by
      simp only [packContWord, unpackDirty, STATE_PENDING]; omega
    simp only [atomicClaimResume, hd1]
    simp
  · intro cur next hres
    simp only [atomicClaimResume] at hres
    split at hres
    · rename_i hcond
      cases hres
      refine ⟨hcond.1, hcond.2, ?_⟩
      simp only [packContWord, unpackState, STATE_RESUMED]
      omega
    · cases hres
  · exact ⟨⟨STATE_PENDING, false⟩, ⟨STATE_PENDING, true⟩, ⟨STATE_RESUMED, true⟩,
           rfl, rfl, rfl, rfl, rfl, rfl⟩

/-! ### 3. NEW `C5 × C6` Discovery: Tri-Domain Parked-Continuation QSBR Safety -/

structure ParkedCont where
  id     : Nat
  state  : Nat   -- STATE_PENDING | STATE_RESUMED | STATE_ABORTED | STATE_CLONING
  epoch  : Nat   -- 44-bit pinned QSBR epoch inside the 60-bit header
  deriving DecidableEq

def isLiveParked (k : ParkedCont) : Bool :=
  k.state == STATE_PENDING || k.state == STATE_CLONING

/-- Legacy C6 dual-epoch gate (CPU thread safepoint + GPU fence ONLY). -/
def dualEpochReclaimable (retireEp cpuSafeEp gpuFenceEp : Nat) : Prop :=
  cpuSafeEp > retireEp ∧ gpuFenceEp > retireEp

/-- Unified C5×C6 tri-domain gate (adds all live parked continuations!). -/
def triDomainReclaimable (retireEp cpuSafeEp gpuFenceEp : Nat) (parked : List ParkedCont) : Prop :=
  cpuSafeEp > retireEp ∧
  gpuFenceEp > retireEp ∧
  ∀ k, k ∈ parked → isLiveParked k = true → k.epoch > retireEp

/-- A reader (CPU, GPU, or resumed parked continuation) reading a slot retired at `retireEp`
    suffers Use-After-Free if it holds `pinnedEp ≤ retireEp` when reclamation executes. -/
def hasParkedUaf (retireEp : Nat) (parked : List ParkedCont) : Prop :=
  ∃ k, k ∈ parked ∧ isLiveParked k = true ∧ k.epoch ≤ retireEp

/-- Theorem 3 (Refutation of Dual-Epoch QSBR Under Parked Continuations + Tri-Domain Soundness & Liveness):
    1. **Refutation**: A CPU thread captures a slab at `epoch = 1`, parks continuation `k`
       (`state = PENDING, epoch = 1`), and crosses a Gambit safepoint (`cpuSafe = 2`); GPU
       completes (`gpuFence = 2`). Legacy dual-epoch QSBR admits reclaiming a slot retired
       at `retireEp = 1`, causing real `hasParkedUaf` when `k` later resumes on another core!
    2. **Unbounded Soundness**: For ANY list of parked continuations `parked`,
       `triDomainReclaimable` strictly implies `¬ hasParkedUaf`.
    3. **Liveness**: Once every parked continuation with `epoch ≤ retireEp` settles to
       `RESUMED` or `ABORTED`, `triDomainReclaimable` holds whenever dual-epoch holds. -/
theorem tri_domain_qsbr_parked_continuation_safety :
    (∃ (retireEp cpuSafe gpuFence : Nat) (parked : List ParkedCont),
      dualEpochReclaimable retireEp cpuSafe gpuFence ∧
      hasParkedUaf retireEp parked) ∧
    (∀ (retireEp cpuSafe gpuFence : Nat) (parked : List ParkedCont),
      triDomainReclaimable retireEp cpuSafe gpuFence parked →
      ¬ hasParkedUaf retireEp parked) ∧
    (∀ (retireEp cpuSafe gpuFence : Nat) (parked : List ParkedCont),
      dualEpochReclaimable retireEp cpuSafe gpuFence →
      (∀ k, k ∈ parked → k.epoch ≤ retireEp →
        k.state = STATE_RESUMED ∨ k.state = STATE_ABORTED) →
      triDomainReclaimable retireEp cpuSafe gpuFence parked) := by
  refine ⟨?_, ?_, ?_⟩
  · refine ⟨1, 2, 2, [⟨1, STATE_PENDING, 1⟩], ⟨by omega, by omega⟩, ?_⟩
    exact ⟨⟨1, STATE_PENDING, 1⟩, by simp, rfl, by decide⟩
  · intro retireEp cpuSafe gpuFence parked ⟨_, _, hall⟩ ⟨k, hmem, hlive, hle⟩
    have hgt := hall k hmem hlive
    omega
  · intro retireEp cpuSafe gpuFence parked ⟨hcpu, hgpu⟩ hsettled
    refine ⟨hcpu, hgpu, ?_⟩
    intro k hmem hlive
    by_cases hgt : k.epoch > retireEp
    · exact hgt
    · have hle : k.epoch ≤ retireEp := by omega
      rcases hsettled k hmem hle with hres | hab
      · simp [isLiveParked, hres, STATE_PENDING, STATE_CLONING, STATE_RESUMED] at hlive
      · simp [isLiveParked, hab, STATE_PENDING, STATE_CLONING, STATE_ABORTED] at hlive

/-! ### 4. Partial Clone Failure LIFO Rollback & Clone-Before-Promote -/

def incHandle (rc : Nat → Nat) (h : Nat) : Nat → Nat :=
  fun x => if x = h then rc x + 1 else rc x

def decHandle (rc : Nat → Nat) (h : Nat) : Nat → Nat :=
  fun x => if x = h then rc x - 1 else rc x

def cloneListRc (rc : Nat → Nat) : List Nat → (Nat → Nat)
  | [] => rc
  | h :: hs => cloneListRc (incHandle rc h) hs

def dropListRc (rc : Nat → Nat) : List Nat → (Nat → Nat)
  | [] => rc
  | h :: hs => dropListRc (decHandle rc h) hs

private theorem drop_dec_inc (rc : Nat → Nat) (h : Nat) :
    decHandle (incHandle rc h) h = rc := by
  funext x
  simp only [incHandle, decHandle]
  split <;> omega

private theorem dropListRc_append (rc : Nat → Nat) (xs ys : List Nat) :
    dropListRc rc (xs ++ ys) = dropListRc (dropListRc rc xs) ys := by
  induction xs generalizing rc with
  | nil => rfl
  | cons a as ih => simp only [List.cons_append, dropListRc, ih]

/-- Exact LIFO rollback of an arbitrary cloned prefix restores every handle's refcount. -/
theorem drop_reverse_clone_eq_id (rc : Nat → Nat) (cloned : List Nat) :
    dropListRc (cloneListRc rc cloned) cloned.reverse = rc := by
  induction cloned generalizing rc with
  | nil => rfl
  | cons h hs ih =>
    simp only [cloneListRc, List.reverse_cons, dropListRc_append, ih, dropListRc, drop_dec_inc]

/-- Models `clone-effect-k!` ordering: clone resources FIRST, promote mode ONLY on success. -/
def cloneBeforePromote (initMode : Nat) (rc : Nat → Nat) (rs : List Nat) (failIdx : Option Nat) :
    Nat × (Nat → Nat) × Bool :=
  match failIdx with
  | none => (MODE_MULTI_SHOT, cloneListRc rc rs, true)
  | some i =>
    let prefixCloned := rs.take i
    let rolledBack := dropListRc (cloneListRc rc prefixCloned) prefixCloned.reverse
    (initMode, rolledBack, false)

/-- Theorem 4 (Partial Clone Failure Conservation & Mode Preservation):
    For ANY handle list `rs`, ANY initial refcount map `rc`, and ANY failure point `i`,
    LIFO rollback restores `∀ h, rc' h = rc h` identically AND keeps `mode = MODE_ONE_SHOT`
    (fixing the promote-before-clone bug). -/
theorem partial_clone_lifo_rollback_and_mode_preservation
    (rc : Nat → Nat) (rs : List Nat) (i : Nat) :
    let res := cloneBeforePromote MODE_ONE_SHOT rc rs (some i)
    res.1 = MODE_ONE_SHOT ∧ (∀ h, res.2.1 h = rc h) ∧ res.2.2 = false := by
  simp [cloneBeforePromote, drop_reverse_clone_eq_id]

/-! ### 5. Static 4-Mode Prompt Specialization Lattice Soundness (Compiler Pass C) -/

inductive KUse where
  | absent      -- Mode 1: abort-only (0 calls to k)
  | tailOnce    -- Mode 0: tail-resumptive (<= 1 call, strictly tail position)
  | linearOnce  -- Mode 2: one-shot (<= 1 call, possibly non-tail)
  | multi       -- Mode 3: multi-shot (> 1 call, loop, or closure escape)
  deriving DecidableEq

/-- Branch join (`if c t e`): takes upper bound across mutually exclusive paths. -/
def KUse.join : KUse → KUse → KUse
  | .absent, x => x
  | x, .absent => x
  | .tailOnce, .tailOnce => .tailOnce
  | .tailOnce, .linearOnce => .linearOnce
  | .linearOnce, .tailOnce => .linearOnce
  | .linearOnce, .linearOnce => .linearOnce
  | .multi, _ => .multi
  | _, .multi => .multi

/-- Sequential composition (`e1; e2` or `let x = e1 in e2`): BOTH execute; `e1` is non-tail. -/
def KUse.seq : KUse → KUse → KUse
  | .absent, x => x
  | .tailOnce, .absent => .linearOnce
  | .linearOnce, .absent => .linearOnce
  | _, _ => .multi

/-- Non-tail context demotion (`f (e)` where `e` is not in tail position). -/
def KUse.nonTail : KUse → KUse
  | .absent => .absent
  | .tailOnce => .linearOnce
  | .linearOnce => .linearOnce
  | .multi => .multi

/-- Loop or escaping closure context: any occurrence of `k` becomes `multi`. -/
def KUse.repeatOrEscape : KUse → KUse
  | .absent => .absent
  | _ => .multi

/-- Core handler-clause AST mirrored directly by `runtime/concurrency/prompt-compiler.ss`. -/
inductive HandlerExpr where
  | pureVal : HandlerExpr
  | kRef    : HandlerExpr                              -- bare value escape of `k`
  | kCall   : HandlerExpr → HandlerExpr                -- `(k arg)`
  | seq     : HandlerExpr → HandlerExpr → HandlerExpr  -- `(begin e1 e2)`
  | ite     : HandlerExpr → HandlerExpr → HandlerExpr → HandlerExpr
  | loop    : HandlerExpr → HandlerExpr                -- repeated body (`letrec`/named `let`)
  | lam     : HandlerExpr → HandlerExpr                -- escaping closure capturing `k`
  | shadow  : HandlerExpr → HandlerExpr                -- inner binding shadows `k`
  deriving DecidableEq

def classifyK (inTail : Bool) : HandlerExpr → KUse
  | .pureVal => .absent
  | .kRef => .multi
  | .kCall arg =>
    let uArg := (classifyK false arg).nonTail
    let uSelf := if inTail then .tailOnce else .linearOnce
    KUse.seq uArg uSelf
  | .seq e1 e2 =>
    KUse.seq (classifyK false e1).nonTail (classifyK inTail e2)
  | .ite c t e =>
    KUse.seq (classifyK false c).nonTail (KUse.join (classifyK inTail t) (classifyK inTail e))
  | .loop body => (classifyK false body).repeatOrEscape
  | .lam body => (classifyK false body).repeatOrEscape
  | .shadow _ => .absent

/-- Worst-case dynamic `(maxCalls, allCallsInTail)` across arbitrary branch/loop traces
    (bounded loop fuel `n` for arbitrary `n : Nat`). -/
def maxKCalls (fuel : Nat) : HandlerExpr → Nat
  | .pureVal => 0
  | .kRef => 2  -- escaping `k` may be invoked arbitrarily many times
  | .kCall arg => maxKCalls fuel arg + 1
  | .seq e1 e2 => maxKCalls fuel e1 + maxKCalls fuel e2
  | .ite c t e => maxKCalls fuel c + max (maxKCalls fuel t) (maxKCalls fuel e)
  | .loop body => fuel * maxKCalls fuel body
  | .lam body => 2 * maxKCalls fuel body
  | .shadow _ => 0

def allKCallsTail (inTail : Bool) : HandlerExpr → Bool
  | .pureVal => true
  | .kRef => false
  | .kCall arg => inTail && (maxKCalls 1 arg == 0)
  | .seq e1 e2 => (maxKCalls 1 e1 == 0) && allKCallsTail inTail e2
  | .ite c t e => (maxKCalls 1 c == 0) && allKCallsTail inTail t && allKCallsTail inTail e
  | .loop body => maxKCalls 1 body == 0
  | .lam body => maxKCalls 1 body == 0
  | .shadow _ => true

def KUse.sound (u : KUse) (inTail : Bool) (e : HandlerExpr) : Prop :=
  match u with
  | .absent => ∀ fuel, maxKCalls fuel e = 0
  | .tailOnce => (∀ fuel, maxKCalls fuel e ≤ 1) ∧ allKCallsTail inTail e = true
  | .linearOnce => ∀ fuel, maxKCalls fuel e ≤ 1
  | .multi => True

private theorem sound_nonTail {u : KUse} {e : HandlerExpr}
    (h : u.sound false e) : u.nonTail.sound false e := by
  cases u with
  | absent => exact h
  | tailOnce => exact h.1
  | linearOnce => exact h
  | multi => trivial

private theorem absent_allKCallsTail (e : HandlerExpr) (inTail : Bool)
    (h : maxKCalls 1 e = 0) : allKCallsTail inTail e = true := by
  induction e generalizing inTail with
  | pureVal => rfl
  | kRef => simp [maxKCalls] at h
  | kCall _ => simp [maxKCalls] at h
  | seq a b _ ihb =>
    simp only [maxKCalls] at h
    have ha : maxKCalls 1 a = 0 := by omega
    have hb : maxKCalls 1 b = 0 := by omega
    simp [allKCallsTail, ha, ihb inTail hb]
  | ite c t e _ iht ihe =>
    simp only [maxKCalls] at h
    have hc : maxKCalls 1 c = 0 := by omega
    have ht : maxKCalls 1 t = 0 := by omega
    have he : maxKCalls 1 e = 0 := by omega
    simp [allKCallsTail, hc, iht inTail ht, ihe inTail he]
  | loop b =>
    simp only [maxKCalls] at h
    have hb : maxKCalls 1 b = 0 := by omega
    simp [allKCallsTail, hb]
  | lam b =>
    simp only [maxKCalls] at h
    have hb : maxKCalls 1 b = 0 := by omega
    simp [allKCallsTail, hb]
  | shadow _ => rfl

/-- Theorem 5 (Static 4-Mode Prompt Specialization Soundness — Structural Induction):
    For ALL handler ASTs `e`, ALL tail contexts `inTail`, and ALL loop trip counts `fuel`:
      - `classifyK inTail e = .absent`     ⇒ `maxKCalls fuel e = 0` (safe zero-capture abort)
      - `classifyK inTail e = .tailOnce`   ⇒ `maxKCalls fuel e ≤ 1 ∧ allKCallsTail = true` (safe Koka tail call)
      - `classifyK inTail e = .linearOnce` ⇒ `maxKCalls fuel e ≤ 1` (safe native one-shot). -/
theorem static_prompt_mode_lattice_sound (inTail : Bool) (e : HandlerExpr) :
    (classifyK inTail e).sound inTail e := by
  induction e generalizing inTail with
  | pureVal => intro _; rfl
  | kRef => trivial
  | kCall arg ih =>
    have harg := sound_nonTail (ih false)
    cases hu : (classifyK false arg).nonTail <;> rw [hu] at harg <;>
    cases inTail <;> simp only [classifyK, hu, KUse.seq, KUse.sound, maxKCalls, allKCallsTail] <;>
    try trivial
    · intro fuel; have := harg fuel; omega
    · exact ⟨fun fuel => by have := harg fuel; omega, by simp [harg 1]⟩
  | seq e1 e2 ih1 ih2 =>
    have h1 := sound_nonTail (ih1 false)
    have h2 := ih2 inTail
    cases u1 : (classifyK false e1).nonTail <;> rw [u1] at h1 <;>
    cases u2 : classifyK inTail e2 <;> rw [u2] at h2 <;>
    simp only [classifyK, u1, u2, KUse.seq, KUse.sound, maxKCalls, allKCallsTail] <;>
    try trivial
    · intro fuel; have := h1 fuel; have := h2 fuel; omega
    · exact ⟨fun fuel => by have := h1 fuel; have := h2.1 fuel; omega,
             by simp [h1 1, h2.2]⟩
    · intro fuel; have := h1 fuel; have := h2 fuel; omega
    · intro fuel; have := h1.1 fuel; have := h2 fuel; omega
    · intro fuel; have := h1 fuel; have := h2 fuel; omega
  | ite c t e ihc iht ihe =>
    have hc := sound_nonTail (ihc false)
    have ht := iht inTail
    have he := ihe inTail
    cases uc : (classifyK false c).nonTail <;> rw [uc] at hc <;>
    cases ut : classifyK inTail t <;> rw [ut] at ht <;>
    cases ue : classifyK inTail e <;> rw [ue] at he <;>
    simp only [classifyK, uc, ut, ue, KUse.join, KUse.seq, KUse.sound, maxKCalls, allKCallsTail] <;>
    try trivial
    · intro f; have := hc f; have := ht f; have := he f; omega
    · exact ⟨fun f => by have := hc f; have := ht f; have := he.1 f; omega,
             by simp [hc 1, absent_allKCallsTail t inTail (ht 1), he.2]⟩
    · intro f; have := hc f; have := ht f; have := he f; omega
    · exact ⟨fun f => by have := hc f; have := ht.1 f; have := he f; omega,
             by simp [hc 1, ht.2, absent_allKCallsTail e inTail (he 1)]⟩
    · exact ⟨fun f => by have := hc f; have := ht.1 f; have := he.1 f; omega,
             by simp [hc 1, ht.2, he.2]⟩
    · intro f; have := hc f; have := ht.1 f; have := he f; omega
    · intro f; have := hc f; have := ht f; have := he f; omega
    · intro f; have := hc f; have := ht f; have := he.1 f; omega
    · intro f; have := hc f; have := ht f; have := he f; omega
    · intro f; have := hc.1 f; have := ht f; have := he f; omega
    · intro f; have := hc f; have := ht f; have := he f; omega
  | loop body ih =>
    have hb := ih false
    cases u : classifyK false body <;> rw [u] at hb <;>
    simp only [classifyK, u, KUse.repeatOrEscape, KUse.sound, maxKCalls] <;>
    try trivial
    intro f; rw [hb f, Nat.mul_zero]
  | lam body ih =>
    have hb := ih false
    cases u : classifyK false body <;> rw [u] at hb <;>
    simp only [classifyK, u, KUse.repeatOrEscape, KUse.sound, maxKCalls] <;>
    try trivial
    intro f; rw [hb f]
  | shadow _ => intro _; rfl

/-! ### 6. Sound Static `Frame Demand Descriptor` AST Extractor -/

inductive FrameExpr where
  | lit       : FrameExpr
  | readFact  : Nat → FrameExpr
  | pureCall  : Nat → List FrameExpr → FrameExpr   -- callee ID + args
  | indirect  : List FrameExpr → FrameExpr         -- higher-order / foreign / FFI call
  | seq       : FrameExpr → FrameExpr → FrameExpr
  | branch    : FrameExpr → FrameExpr → FrameExpr

structure StaticDemand where
  reads    : List Nat
  isOpaque : Bool
  deriving DecidableEq

def StaticDemand.merge (a b : StaticDemand) : StaticDemand :=
  ⟨a.reads ++ b.reads, a.isOpaque || b.isOpaque⟩

mutual
  def extractDemand (isPure : Nat → Bool) : FrameExpr → StaticDemand
    | .lit => ⟨[], false⟩
    | .readFact f => ⟨[f], false⟩
    | .pureCall fn args =>
      let argD := extractDemandList isPure args
      if isPure fn then argD else ⟨argD.reads, true⟩
    | .indirect args =>
      ⟨(extractDemandList isPure args).reads, true⟩
    | .seq e1 e2 => (extractDemand isPure e1).merge (extractDemand isPure e2)
    | .branch e1 e2 => (extractDemand isPure e1).merge (extractDemand isPure e2)

  def extractDemandList (isPure : Nat → Bool) : List FrameExpr → StaticDemand
    | [] => ⟨[], false⟩
    | e :: es => (extractDemand isPure e).merge (extractDemandList isPure es)
end

/- Dynamic reads oracle: pure callees read nothing extra; unknown/indirect may read arbitrary `hidden`. -/
mutual
  def dynReads (isPure : Nat → Bool) (hidden : List Nat) : FrameExpr → List Nat
    | .lit => []
    | .readFact f => [f]
    | .pureCall fn args =>
      (if isPure fn then [] else hidden) ++ dynReadsList isPure hidden args
    | .indirect args => hidden ++ dynReadsList isPure hidden args
    | .seq e1 e2 => dynReads isPure hidden e1 ++ dynReads isPure hidden e2
    | .branch e1 e2 => dynReads isPure hidden e1 ++ dynReads isPure hidden e2

  def dynReadsList (isPure : Nat → Bool) (hidden : List Nat) : List FrameExpr → List Nat
    | [] => []
    | e :: es => dynReads isPure hidden e ++ dynReadsList isPure hidden es
end

mutual
  private theorem extract_sound_aux (isPure : Nat → Bool) (hidden : List Nat) (e : FrameExpr) :
      (extractDemand isPure e).isOpaque = false →
      ∀ r, r ∈ dynReads isPure hidden e → r ∈ (extractDemand isPure e).reads := by
    cases e with
    | lit => intro _ r hr; cases hr
    | readFact f => intro _ r hr; exact hr
    | pureCall fn args =>
      intro hop r hr
      simp only [extractDemand] at hop ⊢
      cases hp : isPure fn <;> simp only [hp, Bool.false_eq_true, ↓reduceIte] at hop ⊢
      · cases hop
      · simp only [dynReads, hp, ↓reduceIte, List.nil_append] at hr
        exact extract_list_sound_aux isPure hidden args hop r hr
    | indirect args =>
      intro hop; simp [extractDemand] at hop
    | seq e1 e2 =>
      intro hop r hr
      simp only [extractDemand, StaticDemand.merge, Bool.or_eq_false_iff] at hop ⊢
      simp only [dynReads, List.mem_append] at hr ⊢
      rcases hr with h1 | h2
      · exact Or.inl (extract_sound_aux isPure hidden e1 hop.1 r h1)
      · exact Or.inr (extract_sound_aux isPure hidden e2 hop.2 r h2)
    | branch e1 e2 =>
      intro hop r hr
      simp only [extractDemand, StaticDemand.merge, Bool.or_eq_false_iff] at hop ⊢
      simp only [dynReads, List.mem_append] at hr ⊢
      rcases hr with h1 | h2
      · exact Or.inl (extract_sound_aux isPure hidden e1 hop.1 r h1)
      · exact Or.inr (extract_sound_aux isPure hidden e2 hop.2 r h2)

  private theorem extract_list_sound_aux (isPure : Nat → Bool) (hidden : List Nat)
      (es : List FrameExpr) :
      (extractDemandList isPure es).isOpaque = false →
      ∀ r, r ∈ dynReadsList isPure hidden es → r ∈ (extractDemandList isPure es).reads := by
    cases es with
    | nil => intro _ r hr; cases hr
    | cons e rest =>
      intro hop r hr
      simp only [extractDemandList, StaticDemand.merge, Bool.or_eq_false_iff] at hop ⊢
      simp only [dynReadsList, List.mem_append] at hr ⊢
      rcases hr with h1 | h2
      · exact Or.inl (extract_sound_aux isPure hidden e hop.1 r h1)
      · exact Or.inr (extract_list_sound_aux isPure hidden rest hop.2 r h2)
end

/-- Theorem 6 (Sound Static Frame Demand Descriptor & Forced Indirect Widening):
    For ANY pure-callee whitelist `isPure`, ANY adversarial `hidden` dynamic read list,
    and ANY expression `e`: whenever `extractDemand` reports `isOpaque = false`, every
    dynamic read is captured in `reads`; and any indirect call forces `isOpaque = true`. -/
theorem static_frame_demand_sound_and_indirect_widening
    (isPure : Nat → Bool) (hidden : List Nat) (e : FrameExpr) (args : List FrameExpr) :
    ((extractDemand isPure e).isOpaque = false →
      ∀ r, r ∈ dynReads isPure hidden e → r ∈ (extractDemand isPure e).reads) ∧
    (extractDemand isPure (.indirect args)).isOpaque = true := by
  exact ⟨extract_sound_aux isPure hidden e, rfl⟩

/-! ### 7. Per-Branch Surgical `p_min`, Buffered `<think>` Tool Floor & QSA Demotion -/

def minOpt (a b : Option Nat) : Option Nat :=
  match a, b with
  | none, x => x
  | x, none => x
  | some x, some y => some (Nat.min x y)

def tracePMin (retracted : List Nat) : List (Nat × Nat) → Option Nat
  | [] => none
  | (f, pos) :: rest =>
    let tailMin := tracePMin retracted rest
    if retracted.contains f then minOpt (some pos) tailMin else tailMin

def computeBranchPMin (isOpaque : Bool) (retracted : List Nat) (trace : List (Nat × Nat)) : Option Nat :=
  if retracted.isEmpty then none
  else if isOpaque then some 0
  else tracePMin retracted trace

inductive RewindVerdict where
  | immune
  | escalateUnresolved
  | budgetExhausted
  | rewindTo (pMin qsaBlocks qsaTail : Nat)
  deriving DecidableEq

def decideBranchRewind (isOpaque : Bool) (retracted : List Nat) (trace : List (Nat × Nat))
    (sseFlushed toolFloor rewindsUsed maxRewinds : Nat) : RewindVerdict :=
  match computeBranchPMin isOpaque retracted trace with
  | none => .immune
  | some p =>
    let floor := Nat.max sseFlushed toolFloor
    if p < floor then .escalateUnresolved
    else if rewindsUsed ≥ maxRewinds then .budgetExhausted
    else .rewindTo p (p / 4) (p % 4)

private theorem tracePMin_le (retracted : List Nat) (trace : List (Nat × Nat))
    (f pos : Nat) (hmem : (f, pos) ∈ trace) (hret : retracted.contains f = true) :
    ∃ p, tracePMin retracted trace = some p ∧ p ≤ pos := by
  induction trace with
  | nil => cases hmem
  | cons hd tl ih =>
    rcases hd with ⟨hf, hp⟩
    simp only [List.mem_cons] at hmem
    simp only [tracePMin]
    rcases hmem with heq | htl
    · cases heq
      simp only [hret, ↓reduceIte]
      cases htm : tracePMin retracted tl with
      | none => exact ⟨pos, rfl, Nat.le_refl _⟩
      | some q => exact ⟨Nat.min pos q, rfl, Nat.min_le_left _ _⟩
    · rcases ih htl with ⟨p, hpm, hle⟩
      rw [hpm]
      split
      · exact ⟨Nat.min hp p, rfl, Nat.le_trans (Nat.min_le_right _ _) hle⟩
      · exact ⟨p, rfl, hle⟩

/-- Theorem 7 (Exact Surgical `p_min`, Buffered `<think>` Tool-Floor Escalation & QSA Demotion):
    1. Every retracted `(f, pos)` in `trace` satisfies `p_min ≤ pos` (never leaves a dirty token!).
    2. Even when `sseFlushed = 0` (still buffered inside `<think>`), a committed external tool
       at `toolFloor = 4` forces `p_min = 2` to `.escalateUnresolved` (never replays tool write!).
    3. Every admitted `.rewindTo p qsaBlocks qsaTail` preserves exact `4 * qsaBlocks + qsaTail = p`,
       `qsaTail < 4`, and `∀ b, 4*b + 3 < p ↔ b < qsaBlocks` (no straddling QSA block leak!). -/
theorem surgical_pmin_barrier_and_qsa_rewind
    (retracted : List Nat) (trace : List (Nat × Nat)) :
    (∀ f pos, (f, pos) ∈ trace → retracted.contains f = true →
      ∃ p, tracePMin retracted trace = some p ∧ p ≤ pos) ∧
    decideBranchRewind false [7] [(7, 2)] 0 4 0 3 = .escalateUnresolved ∧
    (∀ isOpaque sse tool ru mr p qb qt,
      decideBranchRewind isOpaque retracted trace sse tool ru mr = .rewindTo p qb qt →
      p ≥ Nat.max sse tool ∧ ru < mr ∧ 4 * qb + qt = p ∧ qt < 4 ∧
      (∀ b, 4 * b + 3 < p ↔ b < qb)) := by
  refine ⟨tracePMin_le retracted trace, by decide, ?_⟩
  intro isOpaque sse tool ru mr p qb qt hdec
  simp only [decideBranchRewind] at hdec
  cases hpm : computeBranchPMin isOpaque retracted trace with
  | none => simp [hpm] at hdec
  | some p0 =>
    simp only [hpm] at hdec
    split at hdec
    · cases hdec
    · split at hdec
      · cases hdec
      · cases hdec
        refine ⟨by omega, by omega, by omega, by omega, fun b => by omega⟩

/-! ### 8. Nested `fast-abort` Inside Resumed Multi-Shot Continuation (Time-Travel Refutation) -/

/-- `with-catch` captures the original `captureFrameId` via undelimited `call/cc`;
    delimited `abort-to-control-prompt` resolves the *current* live prompt `liveFrameId`. -/
def targetFrameWithCatch (captureFrameId _liveFrameId : Nat) : Nat := captureFrameId
def targetFrameDelimitedAbort (_captureFrameId liveFrameId : Nat) : Nat := liveFrameId

/-- Theorem 8 (Nested `fast-abort` `with-catch` Time-Travel Refutation vs Delimited Safety):
    When a continuation captured inside prompt instantiation `1` is cloned and resumed under
    a new live prompt instantiation `2`, undelimited `with-catch` jumps back to the dead
    frame `1 ≠ 2` (time-travel!), whereas delimited `abort-to-control-prompt` routes every
    instantiation `live` strictly to `live`. -/
theorem nested_fast_abort_delimited_vs_with_catch_refutation (cap live : Nat) :
    (targetFrameWithCatch 1 2 = 1 ∧ targetFrameWithCatch 1 2 ≠ 2) ∧
    targetFrameDelimitedAbort cap live = live := by
  exact ⟨⟨rfl, by decide⟩, rfl⟩

/-! ### 9. Linearizable Bounded Retraction Log & Fail-Closed Overflow Soundness (`C8`) -/

inductive ConsecDesc : Nat → List (Nat × List Nat) → Prop where
  | nil  (k : Nat) : ConsecDesc k []
  | cons {k : Nat} {ks : List Nat} {rest : List (Nat × List Nat)} :
      k > 0 → ConsecDesc (k - 1) rest → ConsecDesc k ((k, ks) :: rest)

def publishRetractLog (cap curKt : Nat) (log : List (Nat × List Nat)) (ks : List Nat) :
    List (Nat × List Nat) := ((curKt + 1, ks) :: log).take cap

def scanRetractLogSince (sinceKt : Nat) : List (Nat × List Nat) → List Nat
  | [] => []
  | (ekt, ks) :: rest => if ekt ≤ sinceKt then [] else ks ++ scanRetractLogSince sinceKt rest

def queryRetractLogSince (curKt sinceKt : Nat) (log : List (Nat × List Nat)) : Bool × List Nat :=
  (curKt - sinceKt > log.length, scanRetractLogSince sinceKt log)

private theorem consecDesc_take {k : Nat} {xs : List (Nat × List Nat)} (h : ConsecDesc k xs) :
    ∀ n, ConsecDesc k (xs.take n) := by
  induction h with
  | nil k => intro n; simpa using ConsecDesc.nil k
  | cons hk _ ih => intro n; cases n with | zero => exact ConsecDesc.nil _ | succ m => exact ConsecDesc.cons hk (ih m)

private theorem consecDesc_kt_le {k ekt : Nat} {ks : List Nat} {xs : List (Nat × List Nat)}
    (h : ConsecDesc k xs) (hm : (ekt, ks) ∈ xs) : ekt ≤ k := by
  induction h with
  | nil _ => cases hm
  | cons _ _ ih =>
      rcases List.mem_cons.mp hm with heq | ht
      · cases heq; exact Nat.le_refl _
      · have := ih ht; omega

private theorem mem_scanRetractLogSince {k sinceKt ekt f : Nat} {ks : List Nat}
    {xs : List (Nat × List Nat)} (h : ConsecDesc k xs)
    (hm : (ekt, ks) ∈ xs) (hgt : sinceKt < ekt) (hf : f ∈ ks) :
    f ∈ scanRetractLogSince sinceKt xs := by
  induction h with
  | nil _ => cases hm
  | @cons k0 _ _ _ hr ih =>
      rcases List.mem_cons.mp hm with heq | ht
      · cases heq; simp [scanRetractLogSince, Nat.not_le.mpr hgt, hf]
      · have hle := consecDesc_kt_le hr ht
        simp [scanRetractLogSince, show ¬ (k0 ≤ sinceKt) by omega, ih ht]

private theorem mem_take_of_consecDesc {k sinceKt ekt : Nat} {ks : List Nat}
    {xs : List (Nat × List Nat)} (h : ConsecDesc k xs)
    (hm : (ekt, ks) ∈ xs) (hgt : sinceKt < ekt) :
    ∀ n, k - sinceKt ≤ n → (ekt, ks) ∈ xs.take n := by
  induction h with
  | nil _ => cases hm
  | cons hk hr ih =>
      intro n hn; cases n with
      | zero => have := consecDesc_kt_le (ConsecDesc.cons hk hr) hm; omega
      | succ m =>
          rcases List.mem_cons.mp hm with heq | ht
          · cases heq; simp
          · have := consecDesc_kt_le hr ht; exact List.mem_cons_of_mem _ (ih ht m (by omega))

/-- Theorem 9 (Bounded Linearizable Retraction Log Soundness & Out-of-Order Refutation):
    Preserves `ConsecDesc (curKt+1)` & `length ≤ cap`; non-overflow returns 100% of retracted
    facts in `(sinceKt, curKt]` from unbounded `hist`; refutes out-of-order early-stop skip. -/
theorem bounded_retract_log_linearizable_overflow_sound
    (cap curKt sinceKt : Nat) (hist : List (Nat × List Nat)) (ksNew : List Nat)
    (hHist : ConsecDesc curKt hist) :
    (ConsecDesc (curKt + 1) (publishRetractLog cap curKt (hist.take cap) ksNew) ∧
     (publishRetractLog cap curKt (hist.take cap) ksNew).length ≤ cap) ∧
    ((queryRetractLogSince curKt sinceKt (hist.take cap)).1 = false →
      ∀ ekt ks f, (ekt, ks) ∈ hist → sinceKt < ekt → f ∈ ks →
        f ∈ (queryRetractLogSince curKt sinceKt (hist.take cap)).2) ∧
    (scanRetractLogSince 1 [(1, [10]), (2, [20])] = [] ∧
     scanRetractLogSince 1 [(2, [20]), (1, [10])] = [20]) := by
  refine ⟨⟨consecDesc_take (ConsecDesc.cons (by omega) (by simpa using consecDesc_take hHist cap)) cap,
           by simp only [publishRetractLog, List.length_take]; omega⟩, ?_, by decide⟩
  intro hNoOv ekt ks f hm hgt hf
  simp only [queryRetractLogSince, decide_eq_false_iff_not, gt_iff_lt, Nat.not_lt] at hNoOv ⊢
  have hleCap : curKt - sinceKt ≤ cap := by
    have hlen : (hist.take cap).length ≤ cap := by simp only [List.length_take]; omega
    omega
  exact mem_scanRetractLogSince (consecDesc_take hHist cap) (mem_take_of_consecDesc hHist hm hgt cap hleCap) hgt hf

end Kontinuum.Continuation.EpochHeader
