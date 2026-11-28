-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

-- Lean 4 machine-checked conservation & transactional safety theorems for
-- Kontinuum COW KV reference counts, commit-boundary SSE monotonicity,
-- selective fact-invalidation isolation, and external-write monotonicity.

namespace Kontinuum.Proofs

structure PoolRefcount where
  refcount : Nat
  deriving Repr, DecidableEq

/-- Forking a continuation increments every shared block refcount by 1. -/
def forkRef (p : PoolRefcount) : PoolRefcount :=
  { refcount := p.refcount + 1 }

/-- Reclaiming a pruned continuation decrements every released block refcount by 1. -/
def releaseRef (p : PoolRefcount) : PoolRefcount :=
  { refcount := p.refcount - 1 }

/-- Theorem 1: Forking a continuation and immediately pruning/reclaiming it
    restores the exact original block refcount (zero KV block leak). -/
theorem fork_then_release_conserves_refcount (p : PoolRefcount) :
    releaseRef (forkRef p) = p := by
  cases p with
  | mk n =>
    simp [forkRef, releaseRef]

/-- Theorem 2: Forking `k` sibling branches from a shared prefix of refcount `n`
    and reclaiming all `k` branches restores the exact original refcount `n`. -/
def forkN (k : Nat) (p : PoolRefcount) : PoolRefcount :=
  { refcount := p.refcount + k }

def releaseN (k : Nat) (p : PoolRefcount) : PoolRefcount :=
  { refcount := p.refcount - k }

theorem forkN_then_releaseN_conserves_refcount (k : Nat) (p : PoolRefcount) :
    releaseN k (forkN k p) = p := by
  cases p with
  | mk n =>
    simp [forkN, releaseN]

/-- Transactional SSE Branch State:
    - `committed` holds already-validated clauses flushed to SSE.
    - `tentative` holds buffered uncommitted tokens (never flushed until validated).
    - `writes` holds committed idempotent external tool-write receipts. -/
structure TransactionalBranch (Clause WriteId : Type) where
  committed : List Clause
  tentative : List Clause
  writes    : List WriteId
  deriving Repr, DecidableEq

/-- Commit-boundary flush: appends validated tentative clause to SSE stream and clears buffer. -/
def commitClause {C W : Type} (b : TransactionalBranch C W) : TransactionalBranch C W :=
  { committed := b.committed ++ b.tentative
    tentative := []
    writes    := b.writes }

/-- Inference-only rollback: discards tentative buffer while preserving committed SSE prefix
    and committed external tool-write receipts intact. -/
def rollbackTentative {C W : Type} (b : TransactionalBranch C W) : TransactionalBranch C W :=
  { committed := b.committed
    tentative := []
    writes    := b.writes }

/-- Theorem 3: Inference rollback never alters or retracts the committed SSE prefix. -/
theorem rollback_preserves_sse_prefix {C W : Type} (b : TransactionalBranch C W) :
    (rollbackTentative b).committed = b.committed := by
  rfl

/-- Theorem 4: Inference rollback never erases or mutates committed external tool writes. -/
theorem rollback_preserves_external_writes {C W : Type} (b : TransactionalBranch C W) :
    (rollbackTentative b).writes = b.writes := by
  rfl

/-- Theorem 5: Transactional SSE commit strictly preserves validity of all emitted clauses
    whenever the prior committed stream and the validated tentative clause satisfy `Valid`. -/
theorem commit_preserves_all_valid {C W : Type} (Valid : C → Prop)
    (b : TransactionalBranch C W)
    (hPrior : ∀ c ∈ b.committed, Valid c)
    (hTent : ∀ c ∈ b.tentative, Valid c) :
    ∀ c ∈ (commitClause b).committed, Valid c := by
  intro c hc
  simp [commitClause] at hc
  cases hc with
  | inl h1 => exact hPrior c h1
  | inr h2 => exact hTent c h2

/-- Theorem 6: Selective fact invalidation leaves every branch whose dependency
    list does not contain the mutated fact `f` completely untouched. -/
def invalidateIfDependent {C W F : Type} [DecidableEq F]
    (f : F) (deps : List F) (b : TransactionalBranch C W) : TransactionalBranch C W :=
  if f ∈ deps then rollbackTentative b else b

theorem selective_invalidation_preserves_unrelated {C W F : Type} [DecidableEq F]
    (f : F) (deps : List F) (b : TransactionalBranch C W) (hNotDep : f ∉ deps) :
    invalidateIfDependent f deps b = b := by
  simp [invalidateIfDependent, hNotDep]

end Kontinuum.Proofs
