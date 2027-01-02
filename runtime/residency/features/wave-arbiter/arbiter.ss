;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
;;; Feature: WaveResidencyArbiter
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP wave residency, pressure-rescue,
;;; and hardware-adaptive shedding arbiter. Replaces static VSync cliffs,
;;; static coalesce caps, static hot-cluster caps, busy-spin breaker denials,
;;; and premature HTTP 503 rejections before zero-device causal/decision rescue
;;; with one C4-linearized 5-mode dispatch hierarchy and lock-free atomic
;;; telemetry.
;;;
;;; Strictly ZERO C/FFI, ZERO raw unguarded mutexes, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call .has? object? object-revision)
        (only-in :clan/poo/mop .defgeneric prototype clos-find-generic-function)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked))

(export
  +wave-arbiter-min-vsync-pressure-us+
  +wave-arbiter-default-vsync-cap-us+
  WaveArbiterBase.
  WaveArbiterPolicy.
  classify-wave-residency-mode
  classify-wave-residency-mode$clos-generic
  classify-wave-residency-mode/fast
  wave-arbiter-vsync-pressure-threshold-us
  wave-arbiter-vsync-pressure-flag
  wave-arbiter-coalesce-target
  wave-arbiter-effective-k-max
  wave-arbiter-gpu-admissible?
  wave-arbiter-denial-plan
  WaveResidencyArbiterProto.
  wave-residency-arbiter?
  make-wave-residency-arbiter
  default-wave-residency-arbiter)

(declare (block) (standard-bindings) (extended-bindings))

(def +wave-arbiter-min-vsync-pressure-us+ 1500)
(def +wave-arbiter-default-vsync-cap-us+  8000)

;; C4-linearized 5-mode Wave Residency Policy Hierarchy:
;;   1. zero-gpu-rescue (L0/L1/Causal-IR/Decision-L0, 0 device waves, breaker-immune)
;;   2. shadow-dram-shed-and-preempt (breaker/pressure deny with active device work: shed + preempt, no hot-spin)
;;   3. fail-closed-503 (device-requiring ingress under saturation with zero-device rescue miss)
;;   4. vsync-defer-and-yield (120Hz VSync frame quantum exhausted: defer & yield outside lock)
;;   5. hardware-adaptive-paced-wave (concave hardware-paced device wave)
(.def (WaveArbiterBase. self)
  policy-family: 'epistemic-wave-residency
  min-vsync-pressure-us: +wave-arbiter-min-vsync-pressure-us+
  default-vsync-cap-us:  +wave-arbiter-default-vsync-cap-us+)

(.def (WaveArbiterPolicy. self [WaveArbiterBase.])
  policy-name: 'epistemic-wave-residency-c4
  mode-precedence:
  '(zero-gpu-rescue
    shadow-dram-shed-and-preempt
    vsync-defer-and-yield
    hardware-adaptive-paced-wave
    fail-closed-503))

(.defgeneric classify-wave-residency-mode
  (policy zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level))

(defmethod/tracked (classify-wave-residency-mode
                     (policy (prototype WaveArbiterPolicy.))
                     zero-gpu-ready?
                     gpu-admit?
                     vsync-admit?
                     active-work?
                     pressure-level)
  (cond
    (zero-gpu-ready?
     'zero-gpu-rescue)
    ((or (not gpu-admit?)
         (and (fixnum? pressure-level) (fx>= (:- pressure-level :fixnum) 3)))
     (if active-work?
       'shadow-dram-shed-and-preempt
       'fail-closed-503))
    ((not vsync-admit?)
     'vsync-defer-and-yield)
    (else
     'hardware-adaptive-paced-wave)))

(def %gf-wave-arbiter-mode   (clos-find-generic-function 'classify-wave-residency-mode))
(def %rev0-wave-arbiter-mode (object-revision %gf-wave-arbiter-mode))

;; Revision-checked O(1) CLOS fast path (`clos_gen_checked_monitor_preserves_zero_stale_bypass`).
(def (classify-wave-residency-mode/fast
       policy zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level)
  (if (and (eq? policy WaveArbiterPolicy.)
           (fx= (object-revision %gf-wave-arbiter-mode) %rev0-wave-arbiter-mode))
    (cond
      (zero-gpu-ready?
       'zero-gpu-rescue)
      ((or (not gpu-admit?)
           (and (fixnum? pressure-level) (fx>= (:- pressure-level :fixnum) 3)))
       (if active-work?
         'shadow-dram-shed-and-preempt
         'fail-closed-503))
      ((not vsync-admit?)
       'vsync-defer-and-yield)
      (else
       'hardware-adaptive-paced-wave))
    (classify-wave-residency-mode
      policy zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level)))

;; Hardware-adaptive VSync host-pressure threshold (microseconds):
;; strictly monotonic in hardware `vsync-cap-us`, clamped at `>= 1500 us`.
(def (wave-arbiter-vsync-pressure-threshold-us (vsync-cap-us : :fixnum))
  => :fixnum
  (let ((eff-cap (if (fx> vsync-cap-us 0)
                   vsync-cap-us
                   +wave-arbiter-default-vsync-cap-us+)))
    (fxmax +wave-arbiter-min-vsync-pressure-us+
           (fxquotient eff-cap 2))))

;; Raises VSync host pressure when either pressure >= warn (2) or device step
;; exceeds half of the live concave hardware VSync frame budget.
(def (wave-arbiter-vsync-pressure-flag (gpu-us : :fixnum)
                                       (vsync-cap-us : :fixnum)
                                       (pressure-code : :fixnum := 0))
  => :fixnum
  (if (or (fx>= pressure-code 2)
          (fx> gpu-us (wave-arbiter-vsync-pressure-threshold-us vsync-cap-us)))
    1
    0))

;; Pressure-aware, concave-breaker-aware micro-coalescing target clamped to
;; `[1, max(1, max-batch)]`.
(def (wave-arbiter-coalesce-target (budget-mb : :fixnum)
                                   (max-batch : :fixnum)
                                   (pressure-code : :fixnum := 0)
                                   (breaker-open? : :boolean := #f))
  => :fixnum
  (let* ((safe-max (fxmax 1 max-batch))
         (cap (cond
                ((or breaker-open? (fx>= pressure-code 3)) 1)
                ((fx>= pressure-code 2) 2)
                ((and (fx> budget-mb 0) (fx<= budget-mb 4700)) 2)
                (else 4))))
    (fxmax 1 (fxmin safe-max cap))))

;; Pressure-adaptive active hot RAM cluster cap: clamps active hot clusters to
;; `1` under warn/critical pressure or breaker OPEN so excess clusters park
;; immediately to Tier-3 PackStore / Shadow-DRAM.
(def (wave-arbiter-effective-k-max (base-k-max : :fixnum)
                                   (pressure-code : :fixnum := 0)
                                   (breaker-open? : :boolean := #f))
  => :fixnum
  (let ((safe-base (fxmax 1 base-k-max)))
    (if (or breaker-open? (fx>= pressure-code 2))
      1
      safe-base)))

;; Unified single-authority device admission conjunction across MemoryGovernor,
;; ResidencyWaveGuard, and concave AdaptiveCircuitBreaker.
(def (wave-arbiter-gpu-admissible? (mem-gov-admit? : :boolean)
                                   (rwg-admit? : :boolean)
                                   (breaker-open? : :boolean))
  => :boolean
  (and mem-gov-admit? rwg-admit? (not breaker-open?)))

;; Cooperative denial plan eliminating hot-spin loops:
;; returns `(values shed-kv? preempt-level force-drain-lock?)`.
;; `force-drain-lock?` is ALWAYS `#t` on denial so the scheduler exits the
;; `skip-q-lock?` direct path and cooperatively drains/waits instead of burning CPU.
(def (wave-arbiter-denial-plan (deny-reason : :symbol)
                               (active-count : :fixnum)
                               (vsync-cap-us : :fixnum := 8000))
  (let ((has-active? (fx> active-count 0)))
    (case deny-reason
      ((residency-pressure-critical breaker-open)
       (values has-active? (if has-active? 3 0) #t))
      ((track-hibernated-or-switching)
       (values has-active? (if has-active? 2 0) #t))
      ((vsync-frame-exhausted)
       (values #f 0 #t))
      (else
       (values #f 0 #t)))))

;; Lock-free atomic POO Coordinator tracking wave residency arbitration telemetry
;; across HTTP, Scheduler, Decision-Head, and IDWR PagedMultiturnBank planes.
(.def (WaveResidencyArbiterProto. self)
  tag:    'wave-residency-arbiter
  policy: WaveArbiterPolicy.
  zero-gpu-rescues-b:    #f
  breaker-sheds-b:       #f
  vsync-deferrals-b:     #f
  oob-plain-rejects-b:   #f
  sse-precheck-denies-b: #f
  k-max-clamps-b:        #f
  fail-closed-503s-b:    #f
  last-vsync-cap-us-b:   #f
  last-deny-active-b:    #f

  classify:
  (lambda (zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level)
    (classify-wave-residency-mode/fast
      (.@ self policy)
      zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level))

  record-zero-gpu-rescue!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self zero-gpu-rescues-b) 1 (memory-order relaxed)))

  record-breaker-shed!:
  (lambda ()
    (atomic-fxbox-set! (.@ self last-deny-active-b) 1 (memory-order release))
    (atomic-fxbox-fetch-add! (.@ self breaker-sheds-b) 1 (memory-order relaxed)))

  consume-deny-drain-latch!:
  (lambda ()
    (fx= (atomic-fxbox-swap! (.@ self last-deny-active-b) 0 (memory-order acquire-release)) 1))

  record-vsync-deferral!:
  (lambda ()
    (atomic-fxbox-set! (.@ self last-deny-active-b) 1 (memory-order release))
    (atomic-fxbox-fetch-add! (.@ self vsync-deferrals-b) 1 (memory-order relaxed)))

  record-oob-plain-reject!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self oob-plain-rejects-b) 1 (memory-order relaxed)))

  record-sse-precheck-deny!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self sse-precheck-denies-b) 1 (memory-order relaxed)))

  record-k-max-clamp!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self k-max-clamps-b) 1 (memory-order relaxed)))

  record-fail-closed-503!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self fail-closed-503s-b) 1 (memory-order relaxed)))

  observe-vsync-cap-us!:
  (lambda (cap-us)
    (when (and (fixnum? cap-us) (fx> cap-us 0))
      (atomic-fxbox-set! (.@ self last-vsync-cap-us-b) cap-us (memory-order release))))

  last-vsync-cap-us:
  (lambda ()
    (atomic-fxbox-ref (.@ self last-vsync-cap-us-b) (memory-order acquire)))

  telemetry:
  (lambda ()
    (list
      (cons 'zero-gpu-rescues    (atomic-fxbox-ref (.@ self zero-gpu-rescues-b) (memory-order acquire)))
      (cons 'breaker-sheds       (atomic-fxbox-ref (.@ self breaker-sheds-b) (memory-order acquire)))
      (cons 'vsync-deferrals     (atomic-fxbox-ref (.@ self vsync-deferrals-b) (memory-order acquire)))
      (cons 'oob-plain-rejects   (atomic-fxbox-ref (.@ self oob-plain-rejects-b) (memory-order acquire)))
      (cons 'sse-precheck-denies (atomic-fxbox-ref (.@ self sse-precheck-denies-b) (memory-order acquire)))
      (cons 'k-max-clamps        (atomic-fxbox-ref (.@ self k-max-clamps-b) (memory-order acquire)))
      (cons 'fail-closed-503s    (atomic-fxbox-ref (.@ self fail-closed-503s-b) (memory-order acquire)))
      (cons 'last-vsync-cap-us   (atomic-fxbox-ref (.@ self last-vsync-cap-us-b) (memory-order acquire))))))

(def (wave-residency-arbiter? x) => :boolean
  (if (and (object? x)
           (.has? x tag)
           (eq? (.@ x tag) 'wave-residency-arbiter))
    #t #f))

(def (make-wave-residency-arbiter (policy-in WaveArbiterPolicy.))
  (.def (inst self [WaveResidencyArbiterProto.])
    policy:                policy-in
    zero-gpu-rescues-b:    (make-atomic-fxbox 0)
    breaker-sheds-b:       (make-atomic-fxbox 0)
    vsync-deferrals-b:     (make-atomic-fxbox 0)
    oob-plain-rejects-b:   (make-atomic-fxbox 0)
    sse-precheck-denies-b: (make-atomic-fxbox 0)
    k-max-clamps-b:        (make-atomic-fxbox 0)
    fail-closed-503s-b:    (make-atomic-fxbox 0)
    last-vsync-cap-us-b:   (make-atomic-fxbox +wave-arbiter-default-vsync-cap-us+)
    last-deny-active-b:    (make-atomic-fxbox 0))
  inst)

(def %default-wave-residency-arbiter (make-wave-residency-arbiter))

(def (default-wave-residency-arbiter)
  %default-wave-residency-arbiter)
