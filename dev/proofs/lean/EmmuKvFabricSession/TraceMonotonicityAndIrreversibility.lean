/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  EmmuKvFabricSession Submodule 3: Trace Monotonicity, Irreversibility & Code Contract (Section F2).
-/

import LiveRefutationReceipts
import EmmuKvFabricSession.StateAndInvariant

namespace EmmuKvFabricSessionSafety

-- ============================================================================
-- Section F2: Monotonicity, Irreversibility & Zero-Fault Corollaries
-- ============================================================================

theorem applyFabricActionMonotonicMaxGen (s : EmmuKvFabricState) (a : FabricAction) :
    (applyFabricAction s a).bundle.maxGen ≥ s.bundle.maxGen := by
  cases a with
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]
      split
      · rename_i hAdmit
        have hGt := bundleInstallStrictlyAdvancesMaxGen s.bundle candGen hAdmit
        dsimp only
        omega
      · exact Nat.le_refl _
  | bundleRollback =>
      dsimp only [applyFabricAction]
      rw [bundleRollbackPreservesMaxGen]
      exact Nat.le_refl _
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | arenaCloseOwned isFile doUnlink =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | memoRecord =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | ringFenceEpoch =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | _ => exact Nat.le_refl _

theorem applyFabricTraceMonotonicMaxGen (s : EmmuKvFabricState) (tr : List FabricAction) :
    (applyFabricTrace s tr).bundle.maxGen ≥ s.bundle.maxGen := by
  induction tr generalizing s with
  | nil => exact Nat.le_refl _
  | cons a rest ih =>
      have hStep := applyFabricActionMonotonicMaxGen s a
      have hRest := ih (applyFabricAction s a)
      dsimp only [applyFabricTrace]
      omega

theorem applyFabricActionMonotonicDiskEpoch (s : EmmuKvFabricState) (a : FabricAction) :
    (applyFabricAction s a).diskEpoch ≥ s.diskEpoch := by
  cases a with
  | epochPersist regularNoFollow candEpoch =>
      exact epochLedgerPersistMonotonic regularNoFollow s.diskEpoch candEpoch
  | arenaCloseOwned isFile doUnlink =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | memoRecord =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | ringFenceEpoch =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | _ => exact Nat.le_refl _

theorem applyFabricTraceMonotonicDiskEpoch (s : EmmuKvFabricState) (tr : List FabricAction) :
    (applyFabricTrace s tr).diskEpoch ≥ s.diskEpoch := by
  induction tr generalizing s with
  | nil => exact Nat.le_refl _
  | cons a rest ih =>
      have hStep := applyFabricActionMonotonicDiskEpoch s a
      have hRest := ih (applyFabricAction s a)
      dsimp only [applyFabricTrace]
      omega

theorem applyFabricActionMonotonicRingEpoch (s : EmmuKvFabricState) (a : FabricAction) :
    (applyFabricAction s a).ringEpoch ≥ s.ringEpoch := by
  cases a with
  | ringFenceEpoch =>
      dsimp only [applyFabricAction]
      split
      · exact Nat.le_refl _
      · dsimp only; omega
  | arenaCloseOwned isFile doUnlink =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | memoRecord =>
      dsimp only [applyFabricAction]; split <;> exact Nat.le_refl _
  | _ => exact Nat.le_refl _

theorem applyFabricTraceMonotonicRingEpoch (s : EmmuKvFabricState) (tr : List FabricAction) :
    (applyFabricTrace s tr).ringEpoch ≥ s.ringEpoch := by
  induction tr generalizing s with
  | nil => exact Nat.le_refl _
  | cons a rest ih =>
      have hStep := applyFabricActionMonotonicRingEpoch s a
      have hRest := ih (applyFabricAction s a)
      dsimp only [applyFabricTrace]
      omega

theorem arenaCloseIrreversibleStep (s : EmmuKvFabricState) (a : FabricAction)
    (hClosed : s.arenaOpen = false) :
    (applyFabricAction s a).arenaOpen = false := by
  cases a with
  | arenaCloseOwned isFile doUnlink =>
      simp [applyFabricAction, hClosed]
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | memoRecord =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | ringFenceEpoch =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | _ => exact hClosed

theorem arenaCloseIrreversibleTrace (s : EmmuKvFabricState) (tr : List FabricAction)
    (hClosed : s.arenaOpen = false) :
    (applyFabricTrace s tr).arenaOpen = false := by
  induction tr generalizing s with
  | nil => exact hClosed
  | cons a rest ih =>
      exact ih (applyFabricAction s a) (arenaCloseIrreversibleStep s a hClosed)

theorem memoCloseIrreversibleStep (s : EmmuKvFabricState) (a : FabricAction)
    (hClosed : s.memoClosed = true) :
    (applyFabricAction s a).memoClosed = true := by
  cases a with
  | arenaCloseOwned isFile doUnlink =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | memoRecord =>
      simp [applyFabricAction, hClosed]
  | ringFenceEpoch =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | memoDestroy => rfl
  | _ => exact hClosed

theorem memoCloseIrreversibleTrace (s : EmmuKvFabricState) (tr : List FabricAction)
    (hClosed : s.memoClosed = true) :
    (applyFabricTrace s tr).memoClosed = true := by
  induction tr generalizing s with
  | nil => exact hClosed
  | cons a rest ih =>
      exact ih (applyFabricAction s a) (memoCloseIrreversibleStep s a hClosed)

theorem ringCloseIrreversibleStep (s : EmmuKvFabricState) (a : FabricAction)
    (hClosed : s.ringClosed = true) :
    (applyFabricAction s a).ringClosed = true := by
  cases a with
  | arenaCloseOwned isFile doUnlink =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | bundleInstall candGen =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | bundleAcquireTicket =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | memoRecord =>
      dsimp only [applyFabricAction]; split <;> exact hClosed
  | ringFenceEpoch =>
      simp [applyFabricAction, hClosed]
  | ringDestroy => rfl
  | _ => exact hClosed

theorem ringCloseIrreversibleTrace (s : EmmuKvFabricState) (tr : List FabricAction)
    (hClosed : s.ringClosed = true) :
    (applyFabricTrace s tr).ringClosed = true := by
  induction tr generalizing s with
  | nil => exact hClosed
  | cons a rest ih =>
      exact ih (applyFabricAction s a) (ringCloseIrreversibleStep s a hClosed)

theorem fabricZeroRawMutexAlways (tr : List FabricAction) :
    (applyFabricTrace fabricInitState tr).rawMutexCount = 0 :=
  (applyFabricTracePreservesAll tr).1

theorem fabricZeroTornTelemetryAlways (tr : List FabricAction) :
    (applyFabricTrace fabricInitState tr).tornTelemetryCount = 0 :=
  (applyFabricTracePreservesAll tr).2.2.2.2.2.2.2.2.1

theorem fabricZeroUnownedUnlinkAlways (tr : List FabricAction) :
    (applyFabricTrace fabricInitState tr).unownedUnlinkCount = 0 :=
  (applyFabricTracePreservesAll tr).2.2.2.2.2.2.2.2.2.1

theorem fabricZeroForcedOobAlways (tr : List FabricAction) :
    (applyFabricTrace fabricInitState tr).forcedOobCount = 0 :=
  (applyFabricTracePreservesAll tr).2.2.2.2.2.2.2.2.2.2

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:          Kontinuum.LiveRefutationReceipts.emmuKvFabricSessionEntry
  require_probes: [LeanPoo.Object.CodeContractSyntax.concurrencyKillProbe "fabric-session:atomic-close-fence-barrier"]
  proves:         [arenaCloseIrreversibleTrace, fabricZeroTornTelemetryAlways, fabricZeroUnownedUnlinkAlways, fabricZeroForcedOobAlways]

end EmmuKvFabricSessionSafety
