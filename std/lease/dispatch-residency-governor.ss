;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/dispatch-residency-governor
;;; Feature: DispatchResidencyGovernor (`REQ-DELC-50`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP zero-legacy residency-adaptive
;;; dispatch, checkpoint-replay, Tier-3 NVMe hydration, multi-choice fanout,
;;; context-shield TTL/pin, and bounded compiled-tape cache governor.
;;; Eradicates remaining static cliffs (`3600000/600000 ms`
;;; unbounded wall-clock TTLs, pressure-blind cartridge pinning, unguarded
;;; checkpoint replay / Tier-3 hydration / multi-choice fanout, unbounded
;;; dispatch tape cache, and static wide-batch dispatch constants) behind one
;;; C4-linearized 5-mode dispatch hierarchy and SRFI-230 lock-free telemetry.
;;;
;;; Strictly ZERO C/FFI, ZERO raw `mutex-lock!`, ZERO server/ imports,
;;; ZERO hardcoded natural-language keyword lists.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .+ .call .has? object?)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-dual-channel-guard
                 clos-dispatch-guard-coherent?)
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 make-dispatch-residency-port-capability
                 register-dispatch-residency-port-capability!))

(export
  +drg-min-shield-ttl-ms+
  +drg-ttl-cap-normal-ms+
  +drg-ttl-cap-warn-ms+
  +drg-ttl-cap-high-ms+
  +drg-ttl-cap-critical-ms+
  +drg-default-tape-cache-max+
  DefaultDispatchPolicy.
  DispatchResidencyBase.
  DispatchResidencyPolicy.
  classify-dispatch-residency-mode classify-dispatch-residency-mode$clos-generic
  classify-dispatch-residency-mode-guarded
  dispatch-residency-replay-admissible?
  dispatch-residency-disk-hydrate-admissible?
  dispatch-residency-disk-prefetch-limit
  dispatch-residency-adaptive-spec-cap
  dispatch-residency-fanout-admissible?
  dispatch-residency-fanout-width-cap
  dispatch-residency-cartridge-pin-admissible?
  dispatch-residency-shield-ttl-cap-ms
  dispatch-residency-shield-ttl-ms
  dispatch-residency-tape-cache-evict?
  derive-adaptive-dispatch-policy
  DispatchResidencyGovernorProto.
  dispatch-residency-governor?
  make-dispatch-residency-governor
  default-dispatch-residency-governor)

(declare (block) (standard-bindings) (extended-bindings))

(def +drg-min-shield-ttl-ms+      5000)
(def +drg-ttl-cap-normal-ms+   3600000)
(def +drg-ttl-cap-warn-ms+      300000)
(def +drg-ttl-cap-high-ms+       60000)
(def +drg-ttl-cap-critical-ms+   15000)
(def +drg-default-tape-cache-max+  256)

;; Pure POO GPU dispatch policy prototype (override any slot via `.+` without
;; touching C/ObjC, and smoothly adapt under residency pressure!).
(.def (DispatchPolicy. self)
  mv4-max-batch:          4
  mv8-max-batch:          8
  wide-batch-mode:        'mv4-2d
  lm-wide-mode:           'amx
  lm-q6k-nr2?:            #f
  use-spec-quant-tiles?:  #t
  use-sxhalf-tiles?:      #t
  lm-spec-max-batch:      64
  enable-shortlist-lm?:   #t
  enable-tape-cache?:     #t
  tape-cache-max-entries: +drg-default-tape-cache-max+
  amx-bm16-max-n:         8192
  lm-amx-bm16-max-b:      16
  gdn-readonly-max-b:     16
  gdn-wide-tg-dk:         128)

(def DefaultDispatchPolicy. DispatchPolicy.)

;; C4-linearized 5-mode Dispatch-Residency Lattice:
;;   1. zero-gpu-bypass (Tier-0 symbolic/causal bypass, 0 GPU, breaker-immune)
;;   2. fail-closed-deny (GPU admission denied or critical pressure >= 3)
;;   3. conservative-replay (high pressure == 2: 0 spec, 0 disk hydrate, 0 pin, narrowed tape)
;;   4. pressure-contracted (warn pressure == 1: half spec/fanout/prefetch/batch ceilings)
;;   5. adaptive-pareto (healthy headroom: full hardware-paced dispatch)
(.def (DispatchResidencyBase. self)
  policy-family:      'dispatch-residency-adaptive
  min-shield-ttl-ms:  +drg-min-shield-ttl-ms+
  ttl-cap-normal-ms:  +drg-ttl-cap-normal-ms+
  ttl-cap-warn-ms:    +drg-ttl-cap-warn-ms+
  ttl-cap-high-ms:    +drg-ttl-cap-high-ms+
  ttl-cap-critical-ms: +drg-ttl-cap-critical-ms+
  tape-cache-max:     +drg-default-tape-cache-max+)

(.def (DispatchResidencyPolicy. self [DispatchResidencyBase.])
  policy-name: 'dispatch-residency-adaptive-c4
  mode-precedence:
  '(zero-gpu-bypass
    fail-closed-deny
    conservative-replay
    pressure-contracted
    adaptive-pareto))

(.defgeneric classify-dispatch-residency-mode
  (policy zero-gpu-bypass? gpu-admit? pressure-level))

(defmethod/tracked (classify-dispatch-residency-mode
                     (policy (prototype DispatchResidencyPolicy.))
                     zero-gpu-bypass?
                     gpu-admit?
                     pressure-level)
  (let ((pl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 0)))
    (cond
      (zero-gpu-bypass? 'zero-gpu-bypass)
      ((or (not gpu-admit?) (fx>= pl 3)) 'fail-closed-deny)
      ((fx= pl 2) 'conservative-replay)
      ((fx= pl 1) 'pressure-contracted)
      (else 'adaptive-pareto))))

(def %drg-classify-mode-guard
  (make-clos-dual-channel-guard
    'classify-dispatch-residency-mode
    classify-dispatch-residency-mode$clos-generic))

(def (classify-dispatch-residency-mode-guarded policy zero-gpu-bypass? gpu-admit? pressure-level)
  (if (and (eq? policy DispatchResidencyPolicy.)
           (clos-dispatch-guard-coherent? %drg-classify-mode-guard))
    (let ((pl (if (fixnum? pressure-level) (:- pressure-level :fixnum) 0)))
      (cond
        (zero-gpu-bypass? 'zero-gpu-bypass)
        ((or (not gpu-admit?) (fx>= pl 3)) 'fail-closed-deny)
        ((fx= pl 2) 'conservative-replay)
        ((fx= pl 1) 'pressure-contracted)
        (else 'adaptive-pareto)))
    (classify-dispatch-residency-mode policy zero-gpu-bypass? gpu-admit? pressure-level)))

;; Checkpoint prefix replay GPU admission (fail-closed under breaker OPEN / critical).
(def (dispatch-residency-replay-admissible? (admitted? : :boolean)
                                            (pressure-level : :fixnum)
                                            (mem-gov-ok? : :boolean))
  => :boolean
  (if (and admitted? mem-gov-ok? (fx< pressure-level 3)) #t #f))

;; Tier-3 NVMe->HBM hydration admission & smooth pressure-adaptive prefetch limit.
(def (dispatch-residency-disk-hydrate-admissible? (admitted? : :boolean)
                                                  (pressure-level : :fixnum))
  => :boolean
  (if (and admitted? (fx< pressure-level 2)) #t #f))

(def (dispatch-residency-disk-prefetch-limit (admitted? : :boolean)
                                             (pressure-level : :fixnum))
  => :fixnum
  (cond
    ((or (not admitted?) (fx>= pressure-level 2)) 0)
    ((fx= pressure-level 1) 1)
    (else 2)))

;; Mode-selector speculative window cap (monotone non-increasing in pressure, 0 at lvl >= 2).
(def (dispatch-residency-adaptive-spec-cap (base-max-w : :fixnum)
                                           (admitted? : :boolean)
                                           (pressure-level : :fixnum))
  => :fixnum
  (cond
    ((or (not admitted?) (fx>= pressure-level 2) (fx<= base-max-w 0)) 0)
    ((fx= pressure-level 1)
     (fxmin base-max-w (fxmax 1 (fxquotient base-max-w 2))))
    (else base-max-w)))

;; Multi-choice fanout admission & pressure-adaptive width contraction.
(def (dispatch-residency-fanout-admissible? (admitted? : :boolean)
                                            (pressure-level : :fixnum)
                                            (mem-gov-ok? : :boolean)
                                            (n-choices : :fixnum))
  => :boolean
  (if (and admitted? mem-gov-ok? (fx< pressure-level 3) (fx>= n-choices 1)) #t #f))

(def (dispatch-residency-fanout-width-cap (req-n : :fixnum)
                                          (admitted? : :boolean)
                                          (pressure-level : :fixnum))
  => :fixnum
  (cond
    ((or (not admitted?) (fx>= pressure-level 3) (fx<= req-n 0)) 0)
    ((fx= pressure-level 2) (fxmin req-n 1))
    ((fx= pressure-level 1)
     (fxmax 1 (fxmin req-n (fxquotient (fx+ req-n 1) 2))))
    (else req-n)))

;; Bounded context-shield TTL ceiling & automatic cartridge-pin demotion under pressure.
(def (dispatch-residency-cartridge-pin-admissible? (admitted? : :boolean)
                                                   (pressure-level : :fixnum))
  => :boolean
  (if (and admitted? (fx< pressure-level 2)) #t #f))

(def (dispatch-residency-shield-ttl-cap-ms (admitted? : :boolean)
                                           (pressure-level : :fixnum))
  => :fixnum
  (cond
    ((or (not admitted?) (fx>= pressure-level 3)) +drg-ttl-cap-critical-ms+)
    ((fx= pressure-level 2) +drg-ttl-cap-high-ms+)
    ((fx= pressure-level 1) +drg-ttl-cap-warn-ms+)
    (else +drg-ttl-cap-normal-ms+)))

(def (dispatch-residency-shield-ttl-ms req-ttl
                                       cart-ttl
                                       (cart-pin? : :boolean)
                                       (admitted? : :boolean)
                                       (pressure-level : :fixnum))
  => :fixnum
  (let* ((cap (dispatch-residency-shield-ttl-cap-ms admitted? pressure-level))
         (eff-pin? (and cart-pin?
                        (dispatch-residency-cartridge-pin-admissible? admitted? pressure-level)))
         (default-ttl (if eff-pin? +drg-ttl-cap-normal-ms+ 600000))
         (raw-in (cond
                   ((and (integer? req-ttl) (exact? req-ttl) (> req-ttl 0)) req-ttl)
                   ((and (integer? cart-ttl) (exact? cart-ttl) (> cart-ttl 0)) cart-ttl)
                   (else default-ttl)))
         (clamped-hi (if (> raw-in cap) cap (:- raw-in :fixnum))))
    (fxmax +drg-min-shield-ttl-ms+ clamped-hi)))

;; Bounded compiled-tape cache eviction guard & smooth POO policy contraction.
(def (dispatch-residency-tape-cache-evict? (cur-entries : :fixnum)
                                           (max-entries : :fixnum))
  => :boolean
  (if (fx>= cur-entries (fxmax 1 max-entries)) #t #f))

(def (derive-adaptive-dispatch-policy base-policy
                                      (admitted? : :boolean)
                                      (pressure-level : :fixnum))
  (let* ((base-lm  (:- (.@ base-policy lm-spec-max-batch) :fixnum))
         (base-mv8 (:- (.@ base-policy mv8-max-batch) :fixnum))
         (base-gdn (:- (.@ base-policy gdn-readonly-max-b) :fixnum))
         (base-tc  (:- (.@ base-policy tape-cache-max-entries) :fixnum)))
    (cond
      ((and admitted? (fx<= pressure-level 0))
       base-policy)
      ((and admitted? (fx= pressure-level 1))
       (.+ base-policy
           (.o lm-spec-max-batch:      (fxmin base-lm (fxmax 8 (fxquotient base-lm 2)))
               mv8-max-batch:          (fxmin base-mv8 (fxmax 4 (fxquotient base-mv8 2)))
               gdn-readonly-max-b:     (fxmin base-gdn (fxmax 2 (fxquotient base-gdn 2)))
               tape-cache-max-entries: (fxmin base-tc (fxmax 64 (fxquotient base-tc 2))))))
      (else
       (.+ base-policy
           (.o lm-spec-max-batch:      (fxmin base-lm 8)
               mv8-max-batch:          (fxmin base-mv8 4)
               gdn-readonly-max-b:     (fxmin base-gdn 2)
               wide-batch-mode:        'mv4-2d
               tape-cache-max-entries: (fxmin base-tc (fxmax 32 (fxquotient base-tc 4)))))))))

;; Lock-free SRFI-230 Dispatch-Residency Governor prototype.
(.def (DispatchResidencyGovernorProto. self)
  governor-tag:             'dispatch-residency-governor
  policy:                   DispatchResidencyPolicy.
  replay-denials-box:       (make-atomic-fxbox 0)
  disk-hydrate-skips-box:   (make-atomic-fxbox 0)
  mode-spec-collapses-box:  (make-atomic-fxbox 0)
  fanout-denials-box:       (make-atomic-fxbox 0)
  shield-pin-demotions-box: (make-atomic-fxbox 0)
  shield-ttl-clamps-box:    (make-atomic-fxbox 0)
  tape-evictions-box:       (make-atomic-fxbox 0)
  policy-adapts-box:        (make-atomic-fxbox 0)
  classify-mode:
  (lambda (zero-gpu-bypass? gpu-admit? pressure-level)
    (classify-dispatch-residency-mode-guarded
      (.@ self policy) zero-gpu-bypass? gpu-admit? pressure-level))
  record-replay-deny!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self replay-denials-box) 1 (memory-order relaxed)))
  record-disk-hydrate-skip!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self disk-hydrate-skips-box) 1 (memory-order relaxed)))
  record-mode-spec-collapse!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self mode-spec-collapses-box) 1 (memory-order relaxed)))
  record-fanout-deny!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self fanout-denials-box) 1 (memory-order relaxed)))
  record-shield-pin-demotion!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self shield-pin-demotions-box) 1 (memory-order relaxed)))
  record-shield-ttl-clamp!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self shield-ttl-clamps-box) 1 (memory-order relaxed)))
  record-tape-eviction!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self tape-evictions-box) 1 (memory-order relaxed)))
  record-policy-adapt!:
  (lambda ()
    (atomic-fxbox-fetch-add! (.@ self policy-adapts-box) 1 (memory-order relaxed)))
  reset-metrics!:
  (lambda ()
    (atomic-fxbox-set! (.@ self replay-denials-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self disk-hydrate-skips-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self mode-spec-collapses-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self fanout-denials-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self shield-pin-demotions-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self shield-ttl-clamps-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self tape-evictions-box) 0 (memory-order release))
    (atomic-fxbox-set! (.@ self policy-adapts-box) 0 (memory-order release))
    (void))
  telemetry-alist:
  (lambda ()
    (list
      (cons 'replay-denials       (atomic-fxbox-ref (.@ self replay-denials-box) (memory-order acquire)))
      (cons 'disk-hydrate-skips   (atomic-fxbox-ref (.@ self disk-hydrate-skips-box) (memory-order acquire)))
      (cons 'mode-spec-collapses  (atomic-fxbox-ref (.@ self mode-spec-collapses-box) (memory-order acquire)))
      (cons 'fanout-denials       (atomic-fxbox-ref (.@ self fanout-denials-box) (memory-order acquire)))
      (cons 'shield-pin-demotions (atomic-fxbox-ref (.@ self shield-pin-demotions-box) (memory-order acquire)))
      (cons 'shield-ttl-clamps    (atomic-fxbox-ref (.@ self shield-ttl-clamps-box) (memory-order acquire)))
      (cons 'tape-evictions       (atomic-fxbox-ref (.@ self tape-evictions-box) (memory-order acquire)))
      (cons 'policy-adapts        (atomic-fxbox-ref (.@ self policy-adapts-box) (memory-order acquire))))))

(def (dispatch-residency-governor? x)
  => :boolean
  (if (and (object? x)
           (.has? x governor-tag)
           (eq? (.@ x governor-tag) 'dispatch-residency-governor))
    #t #f))

(def (make-dispatch-residency-governor (policy-in DispatchResidencyPolicy.))
  (.def (inst self [DispatchResidencyGovernorProto.])
    policy:                   policy-in
    replay-denials-box:       (make-atomic-fxbox 0)
    disk-hydrate-skips-box:   (make-atomic-fxbox 0)
    mode-spec-collapses-box:  (make-atomic-fxbox 0)
    fanout-denials-box:       (make-atomic-fxbox 0)
    shield-pin-demotions-box: (make-atomic-fxbox 0)
    shield-ttl-clamps-box:    (make-atomic-fxbox 0)
    tape-evictions-box:       (make-atomic-fxbox 0)
    policy-adapts-box:        (make-atomic-fxbox 0))
  ;; Eagerly materialize lazy POO method & atomic-box slots at construction so
  ;; concurrent multi-thread `.call` / `.@` readers remain strictly wait-free.
  (.@ inst governor-tag)
  (.@ inst policy)
  (.@ inst replay-denials-box)
  (.@ inst disk-hydrate-skips-box)
  (.@ inst mode-spec-collapses-box)
  (.@ inst fanout-denials-box)
  (.@ inst shield-pin-demotions-box)
  (.@ inst shield-ttl-clamps-box)
  (.@ inst tape-evictions-box)
  (.@ inst policy-adapts-box)
  (.@ inst classify-mode)
  (.@ inst record-replay-deny!)
  (.@ inst record-disk-hydrate-skip!)
  (.@ inst record-mode-spec-collapse!)
  (.@ inst record-fanout-deny!)
  (.@ inst record-shield-pin-demotion!)
  (.@ inst record-shield-ttl-clamp!)
  (.@ inst record-tape-eviction!)
  (.@ inst record-policy-adapt!)
  (.@ inst reset-metrics!)
  (.@ inst telemetry-alist)
  inst)

(def %default-dispatch-residency-governor (make-dispatch-residency-governor))

(def (default-dispatch-residency-governor)
  %default-dispatch-residency-governor)

(register-dispatch-residency-port-capability!
  (make-dispatch-residency-port-capability
    'native-dispatch-residency-port
    default-dispatch-residency-governor
    dispatch-residency-fanout-admissible?
    dispatch-residency-adaptive-spec-cap
    dispatch-residency-cartridge-pin-admissible?
    dispatch-residency-shield-ttl-ms))
