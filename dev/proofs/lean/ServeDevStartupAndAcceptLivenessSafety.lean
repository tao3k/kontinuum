/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Startup `.o1` Fan-Out, Accept-Loop Fault Liveness, Machine Catalog-ID
Symbol Contract & `UM-1f` Zero-Ghost-Wait Liveness (`ServeDevStartupAndAcceptLivenessSafety.lean`).

Mirrors `std/algorithms/serve-startup-budget-policy.ss` and
`dev/proofs/quint/serve_dev_startup_and_accept_liveness_spec.qnt`.
Zero `sorry`, zero custom `axiom`.
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ServeDevStartupAndAcceptLivenessSafety

inductive StartupRole where
  | coordinatorServe
  | workerMain
  | routeDispatch
  | coordinatorCli
  | workerFullRt
  deriving DecidableEq, Repr

inductive UmaQueueAction where
  | admitNow
  | queueFifoWait
  | rejectTimeout
  | rejectStatic
  deriving DecidableEq, Repr

inductive ContractVerdict where
  | admit
  | rejectO1Budget
  | rejectSilentHang
  | rejectCatalogId
  | rejectGhostWait
  deriving DecidableEq, Repr

def o1CapCoordServe   : Nat := 450
def o1CapWorkerMain   : Nat := 650
def o1CapRouteDisp    : Nat := 750
def o1CapCoordCli     : Nat := 1250
def o1CapWorkerFullRt : Nat := 1500

/-- Law S-1: Strict macOS `dyld4` O(N^2 log N) `.o1` fan-out & forbidden-import ceiling. -/
def startupO1BudgetAdmissible
    (role : StartupRole) (o1 mtl prs tp asc bootMs : Nat) : Bool :=
  match role with
  | .coordinatorServe =>
      decide (o1 ≤ o1CapCoordServe ∧ mtl = 0 ∧ prs = 0 ∧ tp = 0 ∧ asc = 0 ∧ bootMs ≤ 2500)
  | .workerMain =>
      decide (o1 ≤ o1CapWorkerMain ∧ mtl = 0 ∧ prs = 0 ∧ tp = 0 ∧ asc = 0 ∧ bootMs ≤ 2500)
  | .routeDispatch =>
      decide (o1 ≤ o1CapRouteDisp ∧ mtl = 0 ∧ asc = 0 ∧ bootMs ≤ 4000)
  | .coordinatorCli =>
      decide (o1 ≤ o1CapCoordCli ∧ mtl = 0 ∧ prs = 0 ∧ tp = 0 ∧ asc = 0 ∧ bootMs ≤ 15000)
  | .workerFullRt =>
      decide (o1 ≤ o1CapWorkerFullRt ∧ prs = 0 ∧ asc = 0 ∧ bootMs ≤ 15000)

/-- Law S-2: Accept-Loop Fault Containment & Zero-Silent-Hang Liveness. -/
def acceptLoopFaultContained
    (listenOpen faultOccurred faultCaught errorReplied loopAlive : Bool) : Bool :=
  if !listenOpen then true
  else if !loopAlive then false
  else if !faultOccurred then true
  else faultCaught && errorReplied

/-- Law S-3: Machine tile catalog-id MUST be a non-empty symbol (`isSymbol ∧ nonEmpty`). -/
def catalogIdValid (isSymbol nonEmpty : Bool) : Bool :=
  isSymbol && nonEmpty

/-- Law S-4 (`UM-1f`): Zero-Ghost-Wait Liveness predicate. -/
def umaZeroGhostWaitShouldRejectNow
    (atFifoHead presBad swapBad : Bool)
    (activeResMb activePrim : Nat)
    (liveBlk kvBlk : Bool) : Bool :=
  atFifoHead && !presBad && !swapBad &&
  decide (activeResMb = 0) && decide (activePrim = 0) &&
  (liveBlk || kvBlk)

def umaZeroGhostWaitAdmissible
    (atFifoHead presBad swapBad : Bool)
    (activeResMb activePrim : Nat)
    (liveBlk kvBlk : Bool)
    (act : UmaQueueAction) : Bool :=
  if umaZeroGhostWaitShouldRejectNow atFifoHead presBad swapBad activeResMb activePrim liveBlk kvBlk then
    act != .queueFifoWait
  else
    true

/-- Unified 4-law contract verdict. -/
def startupContractVerdict (o1Ok acceptOk catOk umaOk : Bool) : ContractVerdict :=
  if !o1Ok then .rejectO1Budget
  else if !acceptOk then .rejectSilentHang
  else if !catOk then .rejectCatalogId
  else if !umaOk then .rejectGhostWait
  else .admit

/-- `SD-1`: `admit` holds IFF all four orthogonal contracts hold simultaneously. -/
theorem sd1_admit_iff_all_four_laws
    (o1Ok acceptOk catOk umaOk : Bool) :
    startupContractVerdict o1Ok acceptOk catOk umaOk = .admit ↔
    (o1Ok = true ∧ acceptOk = true ∧ catOk = true ∧ umaOk = true) := by
  cases o1Ok <;> cases acceptOk <;> cases catOk <;> cases umaOk <;>
    simp [startupContractVerdict]

/-- `SD-2` (Zero-Silent-Hang Soundness): Whenever a listener socket is open and
    `acceptLoopFaultContained` holds, the accept loop MUST be alive AND any
    dispatch fault MUST have been caught and answered with an error reply. -/
theorem sd2_open_listener_forbids_silent_hang
    (faultOccurred faultCaught errorReplied loopAlive : Bool)
    (h : acceptLoopFaultContained true faultOccurred faultCaught errorReplied loopAlive = true) :
    loopAlive = true ∧ (faultOccurred = true → faultCaught = true ∧ errorReplied = true) := by
  cases loopAlive <;> cases faultOccurred <;> cases faultCaught <;> cases errorReplied <;>
    simp [acceptLoopFaultContained] at h ⊢

/-- `SD-3` (`[RED-NEG-SD-2]` Constructive Refutation — Dead Accept Loop on Open Socket):
    An unguarded worker dispatch exception that kills the accept thread while
    leaving the listening TCP socket open is ALWAYS rejected (`rejectSilentHang`). -/
theorem sd3_red_neg_unguarded_accept_death_refuted :
    acceptLoopFaultContained true true false false false = false ∧
    startupContractVerdict true false true true = .rejectSilentHang := by
  decide

/-- `SD-4` (`[RED-NEG-SD-1]` Constructive Refutation — `dyld4` `.o1` Fan-Out Explosion):
    Loading `1,786` `.o1` modules or eager `:gerbil-ascent` / `:gerbil-parser` into
    Coordinator or Worker cold entrypoints is ALWAYS rejected (`rejectO1Budget`). -/
theorem sd4_red_neg_dyld4_o1_explosion_refuted :
    startupO1BudgetAdmissible .coordinatorServe 578 0 0 0 0 1100 = false ∧
    startupO1BudgetAdmissible .workerFullRt 1786 12 0 4 148 15460 = false ∧
    startupO1BudgetAdmissible .coordinatorServe 415 0 0 0 0 950 = true ∧
    startupO1BudgetAdmissible .workerMain 592 0 0 0 0 307 = true ∧
    startupO1BudgetAdmissible .workerFullRt 1358 12 0 4 0 6835 = true := by
  decide

/-- `SD-5` (`[RED-NEG-SD-3]` Constructive Refutation — Pair Catalog-ID Crash):
    Passing a list/pair `(macos-apple-pro 0)` instead of a non-empty symbol to
    `solve-tile-dispatch-plan-for-catalog` is ALWAYS rejected (`rejectCatalogId`). -/
theorem sd5_red_neg_pair_catalog_id_refuted :
    catalogIdValid false true = false ∧
    catalogIdValid true false = false ∧
    catalogIdValid true true = true ∧
    startupContractVerdict true true false true = .rejectCatalogId := by
  decide

/-- `SD-6` (`UM-1f` Zero-Ghost-Wait Soundness):
    Under zero active Kontinuum peers (`activeResMb = 0 ∧ activePrim = 0`), at FIFO
    head with no swap/pressure spike and insufficient headroom, `queueFifoWait`
    is NEVER admissible. -/
theorem sd6_um1f_zero_ghost_wait_forbids_300s_hang
    (liveBlk kvBlk : Bool) (hBlk : liveBlk = true ∨ kvBlk = true) :
    umaZeroGhostWaitAdmissible true false false 0 0 liveBlk kvBlk .queueFifoWait = false ∧
    umaZeroGhostWaitAdmissible true false false 0 0 liveBlk kvBlk .rejectTimeout = true := by
  cases liveBlk <;> cases kvBlk <;>
    simp_all [umaZeroGhostWaitAdmissible, umaZeroGhostWaitShouldRejectNow]

/-- `SD-7` (Peer Contention Queue Preservation):
    When an active primary peer IS holding UMA memory (`activePrim = 1`), queueing
    in FIFO (`queueFifoWait`) remains strictly admissible (zero regression on `UM-1e`). -/
theorem sd7_active_peer_fifo_queue_preserved :
    umaZeroGhostWaitAdmissible true false false 14411 1 true false .queueFifoWait = true := by
  decide

/-- `SD-8` (Full Healthy Production Witness):
    Canonical `serve.ss` + hardened `moe-worker-main.ss` + `full-rt-rpc.ss` +
    canonical symbol catalog-id + `UM-1f` fail-closed satisfy all 4 laws (`admit`). -/
theorem sd8_canonical_production_witness :
    let o1Ok :=
      startupO1BudgetAdmissible .coordinatorServe 415 0 0 0 0 950 &&
      startupO1BudgetAdmissible .workerMain 592 0 0 0 0 307 &&
      startupO1BudgetAdmissible .workerFullRt 1358 12 0 4 0 6835
    let accOk := acceptLoopFaultContained true true true true true
    let catOk := catalogIdValid true true
    let umaOk := umaZeroGhostWaitAdmissible true false false 0 0 true false .rejectTimeout
    startupContractVerdict o1Ok accOk catOk umaOk = .admit := by
  decide

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serveDevStartupAndAcceptLivenessSafetyEntry
  proves: [
    sd1_admit_iff_all_four_laws,
    sd2_open_listener_forbids_silent_hang,
    sd3_red_neg_unguarded_accept_death_refuted,
    sd4_red_neg_dyld4_o1_explosion_refuted,
    sd5_red_neg_pair_catalog_id_refuted,
    sd6_um1f_zero_ghost_wait_forbids_300s_hang,
    sd7_active_peer_fifo_queue_preserved,
    sd8_canonical_production_witness
  ]

end Kontinuum.ServeDevStartupAndAcceptLivenessSafety
