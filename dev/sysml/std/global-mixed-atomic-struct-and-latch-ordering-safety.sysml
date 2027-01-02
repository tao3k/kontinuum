// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalMixedAtomicStructAndLatchOrderingSafety {
  private import ScalarValues::*;

  requirement def MonotonicClosDispatchCacheReq {
    doc /* Generation-checked CLOS dispatch caches (`clos-gen-cache`) MUST publish
         * `(epoch . fast-fn)` pairs atomically via monotonic-epoch CAS in an
         * `atomic-box`, eliminating torn `(epoch, fast-fn)` reads and stale-epoch
         * regressions under concurrent SMP method refreshes. */
  }

  requirement def OrderedEventLatchTelemetryReq {
    doc /* Lock-free broadcast latches (`event-latch-ops.ss`) and serving telemetry
         * counters MUST avoid raw `'relaxed` atomic operations and publish
         * `signals-box` with `acquire-release` strictly BEFORE advancing
         * `epoch-box`, guaranteeing `signals >= epoch` on every acquire snapshot. */
  }

  requirement def LeafGatedMixedAtomicStructsReq {
    doc /* Shared controllers and lifecycle structs that combine atomic fields with
         * multi-field mutable state (`device-slab`, `sparse-expert-controller`,
         * `decision-head-prefix-cache`, `single-machine-residency-binding`,
         * `jacobi-lookahead-planner`, `byzantine-capsule-mesh-node`) MUST serialize
         * state transitions under a pure leaf `with-completion-fifo-gate` lock or
         * SRFI-230 atomic cells, executing external callbacks outside the gate. */
  }

  part def MixedAtomicStructSafetyAuthority {
    attribute tier : String = "tier-1-std-protocols-and-ops";
    attribute sourceModule : String = "std/protocols/objects.ss";
    attribute zeroEpochRegressions : Boolean = true;
    attribute zeroLatchOrderViolations : Boolean = true;
    attribute zeroBudgetViolations : Boolean = true;
  }

  part mixedAtomicStructSafetyAuthority : MixedAtomicStructSafetyAuthority;
  requirement monotonicClosDispatchCacheReq : MonotonicClosDispatchCacheReq;
  requirement orderedEventLatchTelemetryReq : OrderedEventLatchTelemetryReq;
  requirement leafGatedMixedAtomicStructsReq : LeafGatedMixedAtomicStructsReq;

  satisfy monotonicClosDispatchCacheReq by mixedAtomicStructSafetyAuthority;
  satisfy orderedEventLatchTelemetryReq by mixedAtomicStructSafetyAuthority;
  satisfy leafGatedMixedAtomicStructsReq by mixedAtomicStructSafetyAuthority;
}
