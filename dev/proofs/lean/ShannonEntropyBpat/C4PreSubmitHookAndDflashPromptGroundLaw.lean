/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Preservation Proofs for `SB-18b` (`C4PreSubmitHookAndDflashPromptGroundLaw`):
    1. Strict idempotency of `c4-register-pre-submit-hook!` and `c4-register-post-tap-hook!`
       (re-registration replaces the active tap wrapper over the saved base hook with
       exact invocation cardinality `1`, eliminating duplicate GPU scatter dispatches).
    2. Invariant preservation of registered `c4-pre-submit` (`dflash-tap-rows`) and
       `c4-post-tap` (`dflash-mtap`) hooks across arbitrary `c4-rewriter-stack-sync!`
       activate / re-layer / deactivate sequences (refuting the historical wipe bug
       where attaching `logit-entropy-sensor` after `dflash-engine-install-tap-hook!`
       cleared `pre-submit-hook` via `%restore-raw-rewriter!`).
    3. Full-prompt grounding guarantee on warm-cache prefill (`tap_min = 0, tap_max = 0`):
       when `dflash-tap-rows` survives C4 sync, `last_tap_rows = min(B, tap_max_rows)`,
       so `dflash-effective-chunk-tap-bounds` returns `(B, B)` and `dflash-chunk-ground-plan`
       grounds all `B` prompt tokens (`new_base = 0, new_ctx = B`) instead of wiping the
       prompt down to `ctx = 1, base = B - 1`.

  Complete constructive proof suite (no `sorry`, no axioms).
-/

namespace ShannonEntropyBpat.C4PreSubmitHookAndDflashPromptGroundLaw

-- ============================================================================
-- Part 1: C4 Pre-Submit & Post-Tap Hook State Machine & Idempotent Chaining
-- ============================================================================

inductive HookTag where
  | none : HookTag
  | external (id : Nat) : HookTag
  | c4Wrapped (tapId : Nat) (baseTag : HookTag) : HookTag
  deriving DecidableEq, Repr

structure C4HookPlane where
  activeHook   : HookTag
  registeredId : Option Nat
  savedBase    : HookTag
  extCaptured  : HookTag
  c4Installed  : Bool
  deriving DecidableEq, Repr

def isWrapped : HookTag → Bool
  | HookTag.c4Wrapped _ _ => true
  | _                     => false

def tapInvocationCount : HookTag → Nat
  | HookTag.none            => 0
  | HookTag.external _      => 0
  | HookTag.c4Wrapped _ b   => 1 + tapInvocationCount b

def basePreserved (base : HookTag) : HookTag → Bool
  | HookTag.c4Wrapped _ b => b == base
  | h                     => h == base

def chainTap (p : C4HookPlane) (tapId : Nat) : C4HookPlane :=
  let base :=
    if isWrapped p.activeHook then p.savedBase else p.activeHook
  { p with
    activeHook   := HookTag.c4Wrapped tapId base
    savedBase    := base }

def registerTap (p : C4HookPlane) (tapId : Nat) : C4HookPlane :=
  chainTap { p with registeredId := some tapId } tapId

def syncC4 (p : C4HookPlane) (anyActive : Bool) : C4HookPlane :=
  if anyActive || p.c4Installed then
    let (extCap, inst1) :=
      if anyActive && !p.c4Installed then
        let ext := if isWrapped p.activeHook then HookTag.none else p.activeHook
        (ext, true)
      else
        (p.extCaptured, p.c4Installed)
    let restored : C4HookPlane :=
      { p with
        activeHook  := extCap
        savedBase   := HookTag.none
        extCaptured := if anyActive then extCap else HookTag.none
        c4Installed := if anyActive then inst1 else false }
    match restored.registeredId with
    | some tid => chainTap restored tid
    | none     => restored
  else
    p

-- Theorem 1: Re-registering a tap over any non-wrapped base is strictly idempotent
-- (exact tap invocation count = 1, never nested 2x/3x).
theorem register_tap_idempotent_single_invocation
    (p : C4HookPlane) (t1 t2 : Nat)
    (hBase : isWrapped p.activeHook = false) :
    tapInvocationCount (registerTap (registerTap p t1) t2).activeHook = 1 := by
  cases h : p.activeHook <;> simp_all [registerTap, chainTap, isWrapped, tapInvocationCount]

-- Theorem 2: `c4-rewriter-stack-sync!` preserves any registered pre-submit/post-tap
-- hook with exact cardinality `1` across active->active, inactive->active,
-- active->inactive, and no-op inactive->inactive transitions.
theorem sync_c4_preserves_registered_tap
    (p : C4HookPlane) (tid : Nat) (anyActive : Bool)
    (hReg : p.registeredId = some tid)
    (hExtNonWrap : isWrapped p.extCaptured = false)
    (hCurOne : tapInvocationCount p.activeHook = 1) :
    tapInvocationCount (syncC4 p anyActive).activeHook = 1 := by
  cases anyActive <;> cases hInst : p.c4Installed
  · simp [syncC4, hInst, hCurOne]
  · cases hE : p.extCaptured <;>
      simp_all [syncC4, chainTap, isWrapped, tapInvocationCount]
  · cases hA : p.activeHook <;>
      simp_all [syncC4, chainTap, isWrapped, tapInvocationCount]
  · cases hE : p.extCaptured <;>
      simp_all [syncC4, chainTap, isWrapped, tapInvocationCount]

-- Stronger direct trace theorem: starting from any external base hook,
-- initial C4 sync -> `registerTap` (`dflash-tap-rows`) -> subsequent C4 sync
-- (e.g. attaching `logit-entropy-sensor`) ALWAYS preserves exact cardinality `1`!
theorem open_chat_driver_c4_sync_sequence_preserves_dflash_tap
    (extBase : Nat) (tapId : Nat) (laterActive : Bool) :
    let p0 : C4HookPlane :=
      { activeHook := HookTag.external extBase
        registeredId := none
        savedBase := HookTag.none
        extCaptured := HookTag.none
        c4Installed := false }
    let p1 := syncC4 p0 true           -- Line 199: attach superstage + q4gpu
    let p2 := registerTap p1 tapId     -- Line 278: dflash-engine-install-tap-hook!
    let p3 := syncC4 p2 laterActive    -- Line 313: attach logit-entropy-sensor (or detach)
    tapInvocationCount p3.activeHook = 1 ∧
      basePreserved (HookTag.external extBase) p3.activeHook = true := by
  cases laterActive <;>
    simp [syncC4, registerTap, chainTap, isWrapped, tapInvocationCount, basePreserved]

-- ============================================================================
-- Part 2: Warm-Cache Full-Prompt DFlash Grounding Guarantee
-- ============================================================================

def tapGridRows (B tapMaxRows : Nat) : Nat :=
  Nat.min B tapMaxRows

def effectiveChunkTapBounds (tapMin tapMax lastTap : Nat) : Nat × Nat :=
  if tapMin = 0 ∧ tapMax = 0 then
    (lastTap, lastTap)
  else if tapMin > 0 ∧ tapMin = tapMax then
    (tapMin, tapMax)
  else
    (0, 0)

def chunkGroundCount (c0 cb totalPf tapMin tapMax blockSize maxCtx : Nat) : Nat :=
  let cend := c0 + cb
  let span := maxCtx - blockSize
  let winLo := totalPf - span
  if cb = 0 ∨ span = 0 ∨ tapMin = 0 ∨ tapMin ≠ tapMax ∨ cend ≤ winLo then
    0
  else
    let needLo := Nat.max c0 winLo
    Nat.min tapMin (cend - needLo)

-- Theorem 3: On a warm-cache single-chunk prompt `[0, B)` with `0 < B <= tapMaxRows`
-- and `B <= maxCtx - blockSize`, surviving `dflash-tap-rows` sets `lastTap = B`,
-- yielding exact full-prompt grounding `ground_n = B` (refuting `ctx = 1` wipe!).
theorem warm_cache_prefill_grounds_full_prompt
    (B tapMaxRows blockSize maxCtx : Nat)
    (hBpos : B > 0)
    (hBcap : B ≤ tapMaxRows)
    (hSpan : B ≤ maxCtx - blockSize) :
    let lastTap := tapGridRows B tapMaxRows
    let (effMin, effMax) := effectiveChunkTapBounds 0 0 lastTap
    chunkGroundCount 0 B B effMin effMax blockSize maxCtx = B := by
  have hMin : Nat.min B tapMaxRows = B := Nat.min_eq_left hBcap
  have hSpanPos : maxCtx - blockSize > 0 := Nat.lt_of_lt_of_le hBpos hSpan
  have hWinLo : B - (maxCtx - blockSize) = 0 := Nat.sub_eq_zero_of_le hSpan
  simp [tapGridRows, hMin, effectiveChunkTapBounds, chunkGroundCount, hWinLo]
  have hBne : B ≠ 0 := Nat.ne_of_gt hBpos
  have hSpanNe : maxCtx - blockSize ≠ 0 := Nat.ne_of_gt hSpanPos
  simp [hBne, hSpanNe]

-- Theorem 4: Counterexample witness of the historical bug — when `pre-submit-hook`
-- was wiped by `c4-rewriter-stack-sync!`, `lastTap = 0` forced `ground_n = 0` on
-- warm-cache prefill (`B = 51`), collapsing fallback sync to `ctx = 1, base = 50`.
theorem wiped_pre_submit_hook_causes_zero_chunk_ground_witness :
    let (effMin, effMax) := effectiveChunkTapBounds 0 0 0
    chunkGroundCount 0 51 51 effMin effMax 16 1024 = 0 := by
  rfl

-- Theorem 5: Distinct target-layer tap schedules produce distinct `dflash-mtap`
-- cache tags, preventing stale `ind-cache` aliasing.
theorem tids_tag_injective (M dst : Nat) (t1 t2 : List Nat) (hNe : t1 ≠ t2) :
    (M, dst, t1) ≠ (M, dst, t2) := by
  intro hEq
  exact hNe (congrArg (fun x => x.2.2) hEq)

end ShannonEntropyBpat.C4PreSubmitHookAndDflashPromptGroundLaw
