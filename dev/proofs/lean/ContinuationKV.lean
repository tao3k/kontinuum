-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

-- Lean 4 conservation lemma for Kontinuum COW KV block reference counts
-- under multi-shot continuation fork and branch reclamation.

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

/-- Theorem: Forking a continuation and immediately pruning/reclaiming it
    restores the exact original block refcount (zero KV block leak). -/
theorem fork_then_release_conserves_refcount (p : PoolRefcount) :
    releaseRef (forkRef p) = p := by
  cases p with
  | mk n =>
    simp [forkRef, releaseRef]

end Kontinuum.Proofs
