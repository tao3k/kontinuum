-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Unbounded Lean 4 Refinement Proof for Online Multi-Branch Tree Orchestration:
--   1. Lock-free first-accept CAS (`0 -> 1`) single-winner cancellation trigger
--   2. Monotonic token savings and private COW slab reclamation on sibling cancel
--   3. Concurrency-safe guarded `kont_radix_release` preserving peer radix pins
--   4. Exact prefix refcount conservation and zero-slab-leak quiescence (`liveCowSlabs = 0`)
--   5. Counterexample proving an unguarded `kont_radix_release` violates peer safety.
--
-- Mirrors:
--   - server/http-gateway/tree-orchestrator.ss (`execute-tree-generate!`)
--   - server/http-gateway/scheduler-loop.ss (`sweep-expired-sessions!`)
--   - csrc/kontinuum_scheduler.c (`kont_radix_release`)

namespace Kontinuum.TreeCancelRadix

/-- Lock-free 2-state CAS gate for first-accept sibling cancellation (`cancel-triggered`). -/
inductive CancelGate where
  | openGate
  | triggered
  deriving DecidableEq, Repr

/-- Result of attempting `atomic-fxbox-cas! cancel-triggered 0 1`. -/
structure CasOutcome where
  nextGate : CancelGate
  won : Bool
  deriving DecidableEq, Repr

def attemptCancelCas (g : CancelGate) : CasOutcome :=
  match g with
  | .openGate  => { nextGate := .triggered, won := true }
  | .triggered => { nextGate := .triggered, won := false }

/-- Theorem 1: At most one concurrent branch wins the lock-free first-accept CAS gate. -/
theorem first_accept_cas_unique_winner (g : CancelGate) :
    let r1 := attemptCancelCas g
    let r2 := attemptCancelCas r1.nextGate
    r2.won = false ∧ (r1.won = true → g = .openGate ∧ r1.nextGate = .triggered) := by
  cases g <;> simp [attemptCancelCas]

/-- Per-branch token and private COW slab accounting. -/
structure BranchBudget where
  maxTokens : Nat
  genTokens : Nat
  cancelled : Bool
  activePrivateSlabs : Nat
  hBound : genTokens ≤ maxTokens

def tokensSaved (b : BranchBudget) : Nat :=
  if b.cancelled then b.maxTokens - b.genTokens else 0

/-- Theorem 2: Early-cancelled branches yield non-negative token savings,
    never exceed requested budget, and strictly save tokens whenever stopped mid-stream. -/
theorem early_cancel_bounds_tokens_and_saves (b : BranchBudget) :
    b.genTokens + tokensSaved b ≤ b.maxTokens ∧
    (b.cancelled = true → b.genTokens < b.maxTokens → 0 < tokensSaved b) := by
  constructor
  · have hb := b.hBound
    cases hc : b.cancelled
    · simp [tokensSaved, hc, hb]
    · simp [tokensSaved, hc]
      omega
  · intro hc hlt
    simp [tokensSaved, hc]
    omega

/-- Shared prefix COW slab + Radix-TTL cache state across concurrent sessions. -/
structure PrefixArenaState where
  radixOccupied : Bool
  activeSessions : Nat
  activeBranches : Nat
  prefixRefcount : Nat
  privateSlabs : Nat
  deriving DecidableEq, Repr

def radixRef (st : PrefixArenaState) : Nat :=
  if st.radixOccupied then 1 else 0

def refcountConserved (st : PrefixArenaState) : Prop :=
  st.prefixRefcount = radixRef st + st.activeSessions + st.activeBranches

def peerRadixSafe (st : PrefixArenaState) : Prop :=
  st.activeSessions > 0 → st.radixOccupied = true

def liveCowSlabs (st : PrefixArenaState) : Nat :=
  (if st.prefixRefcount > 0 then 1 else 0) + st.privateSlabs

/-- Guarded `sweep-expired-sessions!` + `kont_radix_release`:
    releases one session's seq ref and drops the shared radix pin ONLY when
    no peer session remains active (`activeSessions - 1 = 0`). -/
def releaseSessionGuarded (st : PrefixArenaState) : PrefixArenaState :=
  let remSessions := st.activeSessions - 1
  let dropRadix := st.radixOccupied && decide (remSessions = 0)
  let dropRefs := 1 + (if dropRadix then 1 else 0)
  { radixOccupied  := if dropRadix then false else st.radixOccupied
    activeSessions := remSessions
    activeBranches := st.activeBranches
    prefixRefcount := st.prefixRefcount - dropRefs
    privateSlabs   := st.privateSlabs }

/-- Unguarded release (adversarial model omitting the `shared?` peer check). -/
def releaseSessionUnguarded (st : PrefixArenaState) : PrefixArenaState :=
  let dropRefs := 1 + (if st.radixOccupied then 1 else 0)
  { radixOccupied  := false
    activeSessions := st.activeSessions - 1
    activeBranches := st.activeBranches
    prefixRefcount := st.prefixRefcount - dropRefs
    privateSlabs   := st.privateSlabs }

/-- Theorem 3: Guarded `kont_radix_release` preserves exact refcount conservation
    and NEVER evicts the shared radix pin while a peer session remains active. -/
theorem guarded_radix_release_preserves_invariants
    (st : PrefixArenaState)
    (hCons : refcountConserved st)
    (hPeer : peerRadixSafe st)
    (hPos : st.activeSessions > 0) :
    let st' := releaseSessionGuarded st
    refcountConserved st' ∧ peerRadixSafe st' := by
  have hRad : st.radixOccupied = true := hPeer hPos
  dsimp [releaseSessionGuarded, refcountConserved, peerRadixSafe, radixRef] at *
  by_cases hRem : st.activeSessions - 1 = 0
  · have hOne : st.activeSessions = 1 := by omega
    simp [hRad, hOne] at *
    omega
  · simp [hRad, hRem] at *
    omega

/-- Theorem 4: When all branches have completed/cancelled (`activeBranches = 0`,
    `privateSlabs = 0`) and the final session executes guarded `kont_radix_release`,
    the shared radix pin is reclaimed and `liveCowSlabs = 0` (zero slab leak). -/
theorem quiescent_tree_zero_slab_leak
    (st : PrefixArenaState)
    (hCons : refcountConserved st)
    (hPeer : peerRadixSafe st)
    (hLast : st.activeSessions = 1)
    (hNoBr : st.activeBranches = 0)
    (hNoPriv : st.privateSlabs = 0) :
    let st' := releaseSessionGuarded st
    st'.radixOccupied = false ∧ st'.prefixRefcount = 0 ∧ liveCowSlabs st' = 0 := by
  have hPos : st.activeSessions > 0 := by omega
  have hRad : st.radixOccupied = true := hPeer hPos
  dsimp [releaseSessionGuarded, refcountConserved, radixRef, liveCowSlabs] at *
  simp [hRad, hLast, hNoBr, hNoPriv] at *
  omega

/-- Theorem 5: Counterexample witnessing that unguarded `kont_radix_release`
    breaks `peerRadixSafe` whenever two concurrent sessions share a prefix hash. -/
theorem unguarded_radix_release_breaks_peer_safety :
    ∃ st : PrefixArenaState,
      refcountConserved st ∧
      peerRadixSafe st ∧
      st.activeSessions = 2 ∧
      ¬ peerRadixSafe (releaseSessionUnguarded st) := by
  refine ⟨{ radixOccupied := true
            activeSessions := 2
            activeBranches := 0
            prefixRefcount := 3
            privateSlabs := 0 }, ?_, ?_, rfl, ?_⟩
  · simp [refcountConserved, radixRef]
  · intro _; rfl
  · simp [releaseSessionUnguarded, peerRadixSafe]

end Kontinuum.TreeCancelRadix
