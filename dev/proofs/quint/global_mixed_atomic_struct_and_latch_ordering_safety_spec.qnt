// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for global mixed-atomic struct publication, leaf-gated
// residency conservation, and acquire-release event-latch ordering safety:
//   - `std/protocols/objects.ss` (`clos-gen-cache` atomic `(ep . fn)` CAS)
//   - `std/ops/event-latch-ops.ss` (`signals-box` before `epoch-box` acq_rel)
//   - `std/lease/sparse-expert-residency.ss` (leaf-gated byte/pin accounting)

module global_mixed_atomic_struct_and_latch_ordering_safety_spec {
  var closEpoch: int
  var closFnEpoch: int
  var closRegressions: int
  var closTornPairs: int
  var latchSignals: int
  var latchEpoch: int
  var latchWakeups: int
  var latchOrderViolations: int
  var ctrlBudget: int
  var ctrlResident: int
  var ctrlPinned: int
  var ctrlBudgetViolations: int
  var lastAction: str

  action init = all {
    closEpoch' = 0,
    closFnEpoch' = 0,
    closRegressions' = 0,
    closTornPairs' = 0,
    latchSignals' = 0,
    latchEpoch' = 0,
    latchWakeups' = 0,
    latchOrderViolations' = 0,
    ctrlBudget' = 8,
    ctrlResident' = 0,
    ctrlPinned' = 0,
    ctrlBudgetViolations' = 0,
    lastAction' = "init",
  }

  action closBumpAndRefresh = {
    val nextEp = closEpoch + 1
    val nextFnEp = if (nextEp >= closFnEpoch) nextEp else closFnEpoch
    val regressed = nextFnEp < closFnEpoch
    val torn = nextFnEp != nextEp
    all {
      closEpoch < 6,
      closEpoch' = nextEp,
      closFnEpoch' = nextFnEp,
      closRegressions' = if (regressed) closRegressions + 1 else closRegressions,
      closTornPairs' = if (torn) closTornPairs + 1 else closTornPairs,
      latchSignals' = latchSignals,
      latchEpoch' = latchEpoch,
      latchWakeups' = latchWakeups,
      latchOrderViolations' = latchOrderViolations,
      ctrlBudget' = ctrlBudget,
      ctrlResident' = ctrlResident,
      ctrlPinned' = ctrlPinned,
      ctrlBudgetViolations' = ctrlBudgetViolations,
      lastAction' = "clos-bump-refresh",
    }
  }

  action latchSignal = {
    val nextSig = latchSignals + 1
    val nextEp = latchEpoch + 1
    val violated = nextSig < nextEp
    all {
      latchEpoch < 6,
      closEpoch' = closEpoch,
      closFnEpoch' = closFnEpoch,
      closRegressions' = closRegressions,
      closTornPairs' = closTornPairs,
      latchSignals' = nextSig,
      latchEpoch' = nextEp,
      latchWakeups' = latchWakeups,
      latchOrderViolations' = if (violated) latchOrderViolations + 1 else latchOrderViolations,
      ctrlBudget' = ctrlBudget,
      ctrlResident' = ctrlResident,
      ctrlPinned' = ctrlPinned,
      ctrlBudgetViolations' = ctrlBudgetViolations,
      lastAction' = "latch-signal",
    }
  }

  action latchWaitWake = all {
    latchEpoch > 0,
    latchWakeups < latchSignals,
    closEpoch' = closEpoch,
    closFnEpoch' = closFnEpoch,
    closRegressions' = closRegressions,
    closTornPairs' = closTornPairs,
    latchSignals' = latchSignals,
    latchEpoch' = latchEpoch,
    latchWakeups' = latchWakeups + 1,
    latchOrderViolations' = if (latchSignals < latchEpoch) latchOrderViolations + 1 else latchOrderViolations,
    ctrlBudget' = ctrlBudget,
    ctrlResident' = ctrlResident,
    ctrlPinned' = ctrlPinned,
    ctrlBudgetViolations' = ctrlBudgetViolations,
    lastAction' = "latch-wait-wake",
  }

  action ctrlAdmit = {
    val nextRes = if (ctrlResident + 2 <= ctrlBudget) ctrlResident + 2 else ctrlResident
    val nextPin = if (ctrlPinned + 2 <= nextRes) ctrlPinned + 2 else ctrlPinned
    val bad = nextPin > nextRes or nextRes > ctrlBudget
    all {
      ctrlResident + 2 <= ctrlBudget,
      ctrlPinned + 2 <= ctrlBudget,
      closEpoch' = closEpoch,
      closFnEpoch' = closFnEpoch,
      closRegressions' = closRegressions,
      closTornPairs' = closTornPairs,
      latchSignals' = latchSignals,
      latchEpoch' = latchEpoch,
      latchWakeups' = latchWakeups,
      latchOrderViolations' = latchOrderViolations,
      ctrlBudget' = ctrlBudget,
      ctrlResident' = nextRes,
      ctrlPinned' = nextPin,
      ctrlBudgetViolations' = if (bad) ctrlBudgetViolations + 1 else ctrlBudgetViolations,
      lastAction' = "ctrl-admit",
    }
  }

  action ctrlComplete = all {
    ctrlPinned >= 2,
    closEpoch' = closEpoch,
    closFnEpoch' = closFnEpoch,
    closRegressions' = closRegressions,
    closTornPairs' = closTornPairs,
    latchSignals' = latchSignals,
    latchEpoch' = latchEpoch,
    latchWakeups' = latchWakeups,
    latchOrderViolations' = latchOrderViolations,
    ctrlBudget' = ctrlBudget,
    ctrlResident' = ctrlResident,
    ctrlPinned' = ctrlPinned - 2,
    ctrlBudgetViolations' = ctrlBudgetViolations,
    lastAction' = "ctrl-complete",
  }

  action ctrlEvict = all {
    ctrlResident - ctrlPinned >= 2,
    closEpoch' = closEpoch,
    closFnEpoch' = closFnEpoch,
    closRegressions' = closRegressions,
    closTornPairs' = closTornPairs,
    latchSignals' = latchSignals,
    latchEpoch' = latchEpoch,
    latchWakeups' = latchWakeups,
    latchOrderViolations' = latchOrderViolations,
    ctrlBudget' = ctrlBudget,
    ctrlResident' = ctrlResident - 2,
    ctrlPinned' = ctrlPinned,
    ctrlBudgetViolations' = ctrlBudgetViolations,
    lastAction' = "ctrl-evict",
  }

  action step = any {
    closBumpAndRefresh,
    latchSignal,
    latchWaitWake,
    ctrlAdmit,
    ctrlComplete,
    ctrlEvict,
  }

  val invAll =
    closFnEpoch == closEpoch and
    closRegressions == 0 and
    closTornPairs == 0 and
    latchSignals >= latchEpoch and
    latchOrderViolations == 0 and
    ctrlPinned >= 0 and
    ctrlPinned <= ctrlResident and
    ctrlResident <= ctrlBudget and
    ctrlBudgetViolations == 0
}
