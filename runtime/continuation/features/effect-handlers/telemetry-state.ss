;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Algebraic Effect Handlers Telemetry, Fault Counter & Dynamic Context State
;;; (`runtime/continuation/features/effect-handlers/telemetry-state.ss`).
;;;
;;; Owns the 128B cache-line-isolated `still` telemetry sink, fault counter,
;;; lock-free 4-state continuation constants, and dynamic parameters for active
;;; effect stack, 44-bit QSBR epoch, and parked continuation registry.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry)

(export +EFFECT-K-PENDING+
        +EFFECT-K-RESUMED+
        +EFFECT-K-ABORTED+
        +EFFECT-K-CLONING+
        current-continuation-epoch
        with-continuation-epoch
        current-continuation-registry
        default-continuation-registry
        with-continuation-registry
        reset-effect-handler-metrics!
        effect-handler-metrics
        default-effect-handlers-telemetry-sink
        EffectHandlersTelemetryCollector.
        effect-handlers-fault-count
        reset-effect-handlers-fault-count!
        %effect-handlers-record-fault!
        %active-effect-stack
        %current-continuation-reg
        %current-branch-id
        +eh-slot-prompts+
        +eh-slot-dispatches+
        +eh-slot-resumes+
        +eh-slot-aborts+
        +eh-slot-double-rej+
        +eh-slot-clones+
        +eh-slot-barrier-rej+
        +eh-slot-res-clones+
        +eh-slot-res-drops+
        +eh-slot-opaque+
        +eh-slot-uncloneable+
        +eh-slot-invalidations+
        +eh-slot-stale-rej+
        +eh-slot-fast-abort+
        +eh-slot-static+
        %eh-add!)

(def *effect-handlers-fault-count* (make-atomic-fxbox 0))

(def (effect-handlers-fault-count) => :fixnum
  (atomic-fxbox-ref *effect-handlers-fault-count* (memory-order acquire)))

(def (reset-effect-handlers-fault-count!) => :void
  (atomic-fxbox-set! *effect-handlers-fault-count* 0 (memory-order release))
  (void))

(def (%effect-handlers-record-fault! _e)
  (atomic-fxbox-fetch-add! *effect-handlers-fault-count* 1 (memory-order relaxed))
  (void))

;; Lock-free 4-state linearizable continuation states (bits [0..1] of 60-bit header):
(def +EFFECT-K-PENDING+ +CONT-STATE-PENDING+)
(def +EFFECT-K-RESUMED+ +CONT-STATE-RESUMED+)
(def +EFFECT-K-ABORTED+ +CONT-STATE-ABORTED+)
(def +EFFECT-K-CLONING+ +CONT-STATE-CLONING+)

;; Dynamic parameters for active effect stack, 44-bit QSBR epoch, and optional parked registry.
(def %active-effect-stack        (make-parameter '()))
(def %current-continuation-epoch (make-parameter 0))
(def %current-continuation-reg   (make-parameter #f))
(def %default-continuation-reg   (make-parked-continuation-registry))
(def %current-branch-id          (make-parameter #f))

;; Compiled 128B cache-line-isolated `still` telemetry sink (zero loose heap boxes).
(def default-effect-handlers-telemetry-sink
  (make-still-telemetry-sink
    16
    '(effect-prompts-installed
      effect-dispatches
      effect-resumes
      effect-aborts
      effect-double-rejected
      effect-multishot-clones
      effect-barrier-rejections
      effect-resource-clones
      effect-resource-drops
      effect-opaque-captures
      effect-uncloneable-rejections
      effect-invalidations
      effect-stale-resume-rejected
      effect-fast-abort-prompts
      effect-static-prompts)))

(.def (EffectHandlersTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'effect-handlers-telemetry
  implementation-name: 'still-slab-backed-certified-effect-handlers-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-effect-handlers-telemetry-sink)

(def +eh-slot-prompts+       0)
(def +eh-slot-dispatches+    1)
(def +eh-slot-resumes+       2)
(def +eh-slot-aborts+        3)
(def +eh-slot-double-rej+    4)
(def +eh-slot-clones+        5)
(def +eh-slot-barrier-rej+   6)
(def +eh-slot-res-clones+    7)
(def +eh-slot-res-drops+     8)
(def +eh-slot-opaque+        9)
(def +eh-slot-uncloneable+  10)
(def +eh-slot-invalidations+ 11)
(def +eh-slot-stale-rej+    12)
(def +eh-slot-fast-abort+   13)
(def +eh-slot-static+       14)

(def (%eh-add! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! default-effect-handlers-telemetry-sink slot delta)
  (void))

(def (%eh-sum (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-effect-handlers-telemetry-sink slot)))
    s))

(def (reset-effect-handler-metrics!) => :void
  (telemetry-sink-reset! default-effect-handlers-telemetry-sink)
  (void))

(def (effect-handler-metrics)
  (hash ("prompts_installed"      (%eh-sum +eh-slot-prompts+))
        ("effect_dispatches"      (%eh-sum +eh-slot-dispatches+))
        ("effect_resumes"         (%eh-sum +eh-slot-resumes+))
        ("effect_aborts"          (%eh-sum +eh-slot-aborts+))
        ("double_resume_rejected" (%eh-sum +eh-slot-double-rej+))
        ("multishot_clones"       (%eh-sum +eh-slot-clones+))
        ("barrier_rejections"     (%eh-sum +eh-slot-barrier-rej+))
        ("resource_clones"        (%eh-sum +eh-slot-res-clones+))
        ("resource_drops"         (%eh-sum +eh-slot-res-drops+))
        ("opaque_captures"        (%eh-sum +eh-slot-opaque+))
        ("uncloneable_rejections" (%eh-sum +eh-slot-uncloneable+))
        ("invalidations"          (%eh-sum +eh-slot-invalidations+))
        ("stale_resume_rejected"  (%eh-sum +eh-slot-stale-rej+))
        ("fast_abort_prompts"     (%eh-sum +eh-slot-fast-abort+))
        ("static_prompts"         (%eh-sum +eh-slot-static+))))

(def (current-continuation-epoch) => :fixnum
  (:- (%current-continuation-epoch) :fixnum))

(def (with-continuation-epoch (epoch : :fixnum) (thunk : :procedure))
  (parameterize ((%current-continuation-epoch (fxand (fxmax 0 epoch) +CONT-EPOCH-MASK+)))
    (thunk)))

(def (current-continuation-registry)
  (%current-continuation-reg))

(def (default-continuation-registry) => continuation-registry
  %default-continuation-reg)

(def (with-continuation-registry (reg : continuation-registry)
                                 (thunk : :procedure)
                                 (branch-id #f))
  (parameterize ((%current-continuation-reg reg)
                 (%current-branch-id branch-id))
    (thunk)))
