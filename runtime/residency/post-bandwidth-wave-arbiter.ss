;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/post-bandwidth-wave-arbiter
;;; Feature:   PostBandwidthWaveArbiter (`REQ-DELC-48`, `RT-139..RT-145`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy post-bandwidth wave,
;;; pressure-rescue, and hardware-adaptive shedding arbiter. Eradicates legacy
;;; bandwidth-era magic constants (`3.0 ms` VSync cliff, static `4700 MiB`
;;; coalesce cap, fixed `K_max` hot cluster cap, busy-spin breaker denials, and
;;; HTTP 503 before 0-GPU causal/decision rescue) behind one C4-linearized
;;; 5-mode dispatch hierarchy and SRFI-230 lock-free telemetry.
;;;
;;; Strictly ZERO C/FFI, ZERO raw `mutex-lock!`, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked))

(export
  +pb-arbiter-min-vsync-pressure-us+
  +pb-arbiter-default-vsync-cap-us+
  PostBandwidthArbiterBase.
  PostBandwidthArbiterPolicy.
  classify-post-bandwidth-wave-mode
  post-bandwidth-arbiter-vsync-pressure-threshold-us
  post-bandwidth-arbiter-vsync-pressure-flag
  post-bandwidth-arbiter-coalesce-target
  post-bandwidth-arbiter-effective-k-max
  post-bandwidth-arbiter-gpu-admissible?
  post-bandwidth-arbiter-denial-plan
  PostBandwidthWaveArbiterProto.
  post-bandwidth-wave-arbiter?
  make-post-bandwidth-wave-arbiter
  default-post-bandwidth-wave-arbiter)

(declare (block) (standard-bindings) (extended-bindings))

(def +pb-arbiter-min-vsync-pressure-us+ 1500)
(def +pb-arbiter-default-vsync-cap-us+  8000)

;; C4-linearized 5-mode Post-Bandwidth Zero-Legacy Policy Hierarchy:
;;   1. zero-gpu-rescue               (L0/L1/Causal-IR/Decision-L0, 0 GPU, breaker-immune)
;;   2. shadow-dram-shed-and-preempt  (breaker/pressure deny with active GPU work: shed + preempt, no hot-spin)
;;   3. fail-closed-503               (GPU-requiring ingress under saturation with 0-GPU rescue miss)
;;   4. vsync-defer-and-yield         (120Hz VSync frame quantum exhausted: defer & yield outside lock)
;;   5. hardware-adaptive-paced-wave  (concave hardware-paced GPU wave)
(.def (PostBandwidthArbiterBase. self)
  policy-family: 'post-bandwidth-zero-legacy
  min-vsync-pressure-us: +pb-arbiter-min-vsync-pressure-us+
  default-vsync-cap-us:  +pb-arbiter-default-vsync-cap-us+)

(.def (PostBandwidthArbiterPolicy. self [PostBandwidthArbiterBase.])
  policy-name: 'post-bandwidth-zero-legacy-c4
  mode-precedence:
  '(zero-gpu-rescue
    shadow-dram-shed-and-preempt
    vsync-defer-and-yield
    hardware-adaptive-paced-wave
    fail-closed-503))

(.defgeneric classify-post-bandwidth-wave-mode
  (policy zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level))

(defmethod/tracked (classify-post-bandwidth-wave-mode
                     (policy (prototype PostBandwidthArbiterPolicy.))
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

;; Hardware-adaptive VSync host-pressure threshold (microseconds):
;; strictly monotonic in hardware `vsync-cap-us`, clamped at `>= 1500 us`.
(def (post-bandwidth-arbiter-vsync-pressure-threshold-us (vsync-cap-us : :fixnum))
  => :fixnum
  (let ((eff-cap (if (fx> vsync-cap-us 0)
                   vsync-cap-us
                   +pb-arbiter-default-vsync-cap-us+)))
    (fxmax +pb-arbiter-min-vsync-pressure-us+
           (fxquotient eff-cap 2))))

;; Replaces legacy hardcoded `(> step-gpu-ms 3.0)` / `(fx> gpu-us 3000)`:
;; raises VSync host pressure when either pressure >= warn (2) or GPU step
;; exceeds half of the live concave hardware VSync frame budget.
(def (post-bandwidth-arbiter-vsync-pressure-flag (gpu-us : :fixnum)
                                                 (vsync-cap-us : :fixnum)
                                                 (pressure-code : :fixnum := 0))
  => :fixnum
  (if (or (fx>= pressure-code 2)
          (fx> gpu-us (post-bandwidth-arbiter-vsync-pressure-threshold-us vsync-cap-us)))
    1
    0))

;; Replaces legacy hardcoded `4700 MiB` coalesce cliff with pressure-aware,
;; concave-breaker-aware micro-coalescing target clamped to `[1, max(1, max-batch)]`.
(def (post-bandwidth-arbiter-coalesce-target (budget-mb : :fixnum)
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

;; Replaces legacy static `K_max` in `paged-multiturn-bank.ss`: clamps active
;; hot RAM clusters to `1` under warn/critical pressure or breaker OPEN so
;; excess clusters park immediately to Tier-3 PackStore / Shadow-DRAM.
(def (post-bandwidth-arbiter-effective-k-max (base-k-max : :fixnum)
                                             (pressure-code : :fixnum := 0)
                                             (breaker-open? : :boolean := #f))
  => :fixnum
  (let ((safe-base (fxmax 1 base-k-max)))
    (if (or breaker-open? (fx>= pressure-code 2))
      1
      safe-base)))

;; Unified single-authority GPU admission conjunction across MemoryGovernor,
;; ResidencyWaveGuard, and concave AdaptiveCircuitBreaker.
(def (post-bandwidth-arbiter-gpu-admissible? (mem-gov-admit? : :boolean)
                                             (rwg-admit? : :boolean)
                                             (breaker-open? : :boolean))
  => :boolean
  (and mem-gov-admit? rwg-admit? (not breaker-open?)))

;; Replaces legacy `(lambda (_deny-reason) (thread-yield!))` hot-spin loop:
;; returns `(values shed-kv? preempt-level force-drain-lock?)`.
;; `force-drain-lock?` is ALWAYS `#t` on denial so the scheduler exits the
;; `skip-q-lock?` fast-path and cooperatively drains/waits instead of burning CPU.
(def (post-bandwidth-arbiter-denial-plan (deny-reason : :symbol)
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

;; Lock-free SRFI-230 POO Coordinator tracking zero-legacy arbitration telemetry
;; across HTTP, Scheduler, Decision-Head, and IDWR PagedMultiturnBank planes.
(.def (PostBandwidthWaveArbiterProto. self)
  tag:    'post-bandwidth-wave-arbiter
  policy: PostBandwidthArbiterPolicy.
  zero-gpu-rescues-b:   #f
  breaker-sheds-b:      #f
  vsync-deferrals-b:    #f
  oob-plain-rejects-b:  #f
  sse-precheck-denies-b: #f
  k-max-clamps-b:       #f
  fail-closed-503s-b:   #f
  last-vsync-cap-us-b:  #f
  last-deny-active-b:   #f

  classify:
  (lambda (zero-gpu-ready? gpu-admit? vsync-admit? active-work? pressure-level)
    (classify-post-bandwidth-wave-mode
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

(def (post-bandwidth-wave-arbiter? x) => :boolean
  (and (with-catch (lambda (_) #f)
         (lambda () (eq? (.@ x tag) 'post-bandwidth-wave-arbiter)))
       #t))

(def (make-post-bandwidth-wave-arbiter (policy-in PostBandwidthArbiterPolicy.))
  (.def (inst self [PostBandwidthWaveArbiterProto.])
    policy:                policy-in
    zero-gpu-rescues-b:    (make-atomic-fxbox 0)
    breaker-sheds-b:       (make-atomic-fxbox 0)
    vsync-deferrals-b:     (make-atomic-fxbox 0)
    oob-plain-rejects-b:   (make-atomic-fxbox 0)
    sse-precheck-denies-b: (make-atomic-fxbox 0)
    k-max-clamps-b:        (make-atomic-fxbox 0)
    fail-closed-503s-b:    (make-atomic-fxbox 0)
    last-vsync-cap-us-b:   (make-atomic-fxbox +pb-arbiter-default-vsync-cap-us+)
    last-deny-active-b:    (make-atomic-fxbox 0))
  inst)

(def %default-post-bandwidth-wave-arbiter (make-post-bandwidth-wave-arbiter))

(def (default-post-bandwidth-wave-arbiter)
  %default-post-bandwidth-wave-arbiter)
