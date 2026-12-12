/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Abstract Protocol Proof Suite (`dev/proofs/lean/CoordinatorEpochLedgerHA.lean`):
   Machine-checked algebraic invariants for Kontinuum's crash-safe POSIX atomic
   monotonic coordinator epoch ledger (`csrc/core/arena_disk.c:kont_epoch_ledger_*`
   + `runtime/emmu-kv/features/epoch-ledger/ledger.ss` + `cluster-router.ss`):
     1. Restarting Coordinator #2 against persisted epoch `E` strictly advances
        `bootEpoch = E + 1 > E` before serving any RPC.
     2. Every pre-crash route ticket (`ticketEpoch <= E`) issued by Coordinator #1
        is strictly rejected by Coordinator #2 (`verifyRouteEpoch = false`).
     3. On-disk ledger persist strictly refuses any regression (`newEpoch <= cur`),
        leaving persisted epoch intact.
     4. Corrupt ledger state (`integrityOk = false`) fails closed on read/boot
        instead of resetting epoch to `1`.
     5. Surviving live worker processes re-registering with Coordinator #2
        synchronize to `bootEpoch` with zero worker restart count (`restarts = 0`).

   Scope Boundary:
     Verifies the abstract monotonic-epoch, fail-closed corruption, and handover
     laws. Does NOT prove POSIX kernel crash consistency under power loss or
     multi-coordinator Raft/Paxos split-brain consensus.
     Zero `sorry`, zero axioms; checked with `lean -DwarningAsError=true`. -/

namespace KontinuumCoordinatorEpochLedgerHA

structure DiskLedger where
  persistedEpoch : Nat
  integrityOk    : Bool
  deriving DecidableEq, Repr

def persistLedger (d : DiskLedger) (newEpoch : Nat) : Option DiskLedger :=
  if !d.integrityOk then
    none
  else if newEpoch ≤ d.persistedEpoch then
    none
  else
    some { persistedEpoch := newEpoch, integrityOk := true }

def bootCoordinator (d : DiskLedger) : Option (Nat × DiskLedger) :=
  if !d.integrityOk then
    none
  else
    let bootEp := d.persistedEpoch + 1
    match persistLedger d bootEp with
    | some d' => some (bootEp, d')
    | none    => none

def verifyRouteEpoch (ticketEpoch liveEpoch : Nat) : Bool :=
  ticketEpoch == liveEpoch

/-- Theorem 1: Booting a replacement coordinator against a valid ledger with
    persisted epoch `E` strictly advances both live and persisted epochs to `E + 1`. -/
theorem coordinator_restart_strictly_monotone (E : Nat) :
    let d : DiskLedger := { persistedEpoch := E, integrityOk := true }
    ∃ d', bootCoordinator d = some (E + 1, d') ∧
          d'.persistedEpoch = E + 1 ∧
          E < d'.persistedEpoch := by
  refine ⟨{ persistedEpoch := E + 1, integrityOk := true }, ?_, rfl, Nat.lt_succ_self E⟩
  have hNotLe : ¬ (E + 1 ≤ E) := by omega
  simp [bootCoordinator, persistLedger, hNotLe]

/-- Theorem 2: Every pre-crash ticket (`ticketEpoch <= E`) from Coordinator #1 is
    strictly rejected after Coordinator #2 boots at `E + 1`. -/
theorem stale_pre_crash_ticket_rejected (ticketEpoch E : Nat) (hPre : ticketEpoch ≤ E) :
    verifyRouteEpoch ticketEpoch (E + 1) = false := by
  unfold verifyRouteEpoch
  have hNe : ticketEpoch ≠ E + 1 := by omega
  simp [hNe]

/-- Theorem 3: Ledger persistence strictly rejects any non-increasing epoch write. -/
theorem ledger_persist_rejects_regression (d : DiskLedger) (newEp : Nat)
    (hReg : newEp ≤ d.persistedEpoch) :
    persistLedger d newEp = none := by
  unfold persistLedger
  cases d.integrityOk <;> simp [hReg]

/-- Theorem 4: A corrupt ledger (`integrityOk = false`) fails closed on boot
    (returns `none`), never resetting epoch to `1`. -/
theorem corrupt_ledger_fails_closed (E : Nat) :
    bootCoordinator { persistedEpoch := E, integrityOk := false } = none := by
  simp [bootCoordinator]

/-- Theorem 5: Re-registering surviving live workers onto Coordinator #2
    synchronizes their epoch to `bootEp` while preserving `workerRestarts = 0`. -/
structure WorkerReg where
  syncedEpoch    : Nat
  workerRestarts : Nat
  healthy        : Bool
  deriving DecidableEq, Repr

def reregisterWorker (w : WorkerReg) (bootEp : Nat) : WorkerReg :=
  { w with syncedEpoch := bootEp }

theorem worker_handover_zero_restart (w : WorkerReg) (bootEp : Nat)
    (hHealthy : w.healthy = true) (hNoRestart : w.workerRestarts = 0) :
    let w' := reregisterWorker w bootEp
    w'.syncedEpoch = bootEp ∧ w'.healthy = true ∧ w'.workerRestarts = 0 := by
  simp [reregisterWorker, hHealthy, hNoRestart]

end KontinuumCoordinatorEpochLedgerHA
