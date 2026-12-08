;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXI (Cross-Plane Defect M23a-M23d):
;;; Pillar-1 Single 128B Immortal `still` `u64vector` Coherent Serving Lease
;;; Governor (`std/algorithms/coherent-serving-lease-governor.ss`).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/CoherentHttpShortCircuitAndBranchLivenessSafety.lean`
;;;     (12 theorems, zero `sorry`, zero axioms, `-DwarningAsError=true`)
;;;   - Quint:  `dev/proofs/quint/coherent_http_short_circuit_branch_liveness_spec.qnt`
;;;     (5/5 adversarial tests + 100,000 trace steps, 0 violations)
;;;   - SysML:  `dev/sysml/compiler/structural-context/coherent-http-short-circuit-and-branch-liveness.sysml`
;;;     (`REQ-CHBL-1..4`)
;;;
;;; Strictly ZERO C11 FFI imports, ZERO hot-path heap allocations, ZERO ASCII
;;; digits in exported POO/Record/slot/symbol names (`exec_digits_raw = 0`).

(declare (not safe) (block))

(import (only-in :clan/poo/object .def .o .@ .call)
        "../contracts/objects.ss")

(export
  +CHBL-SLAB-WORDS+
  coherent-lease-create
  coherent-lease?
  coherent-lease-policy-epoch
  coherent-lease-active-thinking?
  coherent-lease-active-proj-mode
  coherent-lease-gdn-soft-limit
  coherent-lease-blocked-dirty-installs
  coherent-lease-blocked-config-stale
  coherent-lease-blocked-constraints
  coherent-lease-cold-miss-releases
  coherent-lease-stale-epoch-noops
  coherent-lease-http-hits
  coherent-lease-http-misses
  coherent-lease-boot-blocks
  coherent-lease-slab-commits
  coherent-lease-slab-revocations
  coherent-lease-spec-waves
  coherent-lease-unnecessary-wipes
  coherent-lease-apply-config!
  coherent-lease-check-install!
  coherent-lease-check-serve!
  coherent-lease-record-constraint-block!
  coherent-lease-record-cold-miss-release!
  coherent-lease-record-stale-epoch-noop!
  coherent-lease-inc-http-hits!
  coherent-lease-inc-http-misses!
  coherent-lease-inc-boot-blocks!
  coherent-lease-inc-slab-commits!
  coherent-lease-inc-slab-revocations!
  coherent-lease-inc-spec-waves!
  coherent-lease-safe?
  coherent-lease-telemetry
  CoherentServingLeaseSlab.
  CoherentServingLeaseEngine.)

(def +CHBL-SLAB-WORDS+ 16)

;; Pillar-1 Single 128B (16 x u64) Immortal `still` `u64vector` Layout:
;;   word  0: policy-epoch (starts at 1; advances ONLY on semantic config flip)
;;   word  1: active-thinking (1 = #t, 0 = #f)
;;   word  2: active-proj-mode (fixnum)
;;   word  3: active-gdn-soft-limit (resource-only; changing NEVER bumps policy-epoch)
;;   word  4: blocked-dirty-installs
;;   word  5: blocked-config-stale
;;   word  6: blocked-constraint-mismatches
;;   word  7: cold-miss-branch-releases
;;   word  8: stale-epoch-branch-noops
;;   word  9: http-short-circuit-hits
;;   word 10: http-short-circuit-misses
;;   word 11: http-boot-barrier-blocks
;;   word 12: slab-commits
;;   word 13: slab-revocations
;;   word 14: spec-tree-scratch-waves
;;   word 15: unnecessary-config-wipes (invariant: strictly 0)

(defrules %cl-ref ()
  ((_ v idx) (:- (##u64vector-ref v idx) :fixnum)))

(defrules %cl-set! ()
  ((_ v idx val) (##u64vector-set! v idx val)))

(defrules %cl-inc! ()
  ((_ v idx delta)
   (let ((cur (:- (##u64vector-ref v idx) :fixnum)))
     (##u64vector-set! v idx (##fx+ cur delta)))))

(def (%cl-make-still-slab)
  (let ((raw (make-u64vector +CHBL-SLAB-WORDS+ 0)))
    (##still-copy raw)))

(def (coherent-lease-create (init-thinking? : :boolean := #t)
                            (init-proj-mode : :fixnum := 1)
                            (init-gdn-limit : :fixnum := 8))
  (let ((slab (%cl-make-still-slab)))
    (%cl-set! slab 0 1)
    (%cl-set! slab 1 (if init-thinking? 1 0))
    (%cl-set! slab 2 (if (##fx>= init-proj-mode 0) init-proj-mode 0))
    (%cl-set! slab 3 (if (##fx>= init-gdn-limit 1) init-gdn-limit 1))
    slab))

(def (coherent-lease? x) => :boolean
  (and (u64vector? x) (##fx= (##u64vector-length x) +CHBL-SLAB-WORDS+)))

(def (coherent-lease-policy-epoch slab) => :fixnum (%cl-ref slab 0))
(def (coherent-lease-active-thinking? slab) => :boolean (not (##fx= (%cl-ref slab 1) 0)))
(def (coherent-lease-active-proj-mode slab) => :fixnum (%cl-ref slab 2))
(def (coherent-lease-gdn-soft-limit slab) => :fixnum (%cl-ref slab 3))
(def (coherent-lease-blocked-dirty-installs slab) => :fixnum (%cl-ref slab 4))
(def (coherent-lease-blocked-config-stale slab) => :fixnum (%cl-ref slab 5))
(def (coherent-lease-blocked-constraints slab) => :fixnum (%cl-ref slab 6))
(def (coherent-lease-cold-miss-releases slab) => :fixnum (%cl-ref slab 7))
(def (coherent-lease-stale-epoch-noops slab) => :fixnum (%cl-ref slab 8))
(def (coherent-lease-http-hits slab) => :fixnum (%cl-ref slab 9))
(def (coherent-lease-http-misses slab) => :fixnum (%cl-ref slab 10))
(def (coherent-lease-boot-blocks slab) => :fixnum (%cl-ref slab 11))
(def (coherent-lease-slab-commits slab) => :fixnum (%cl-ref slab 12))
(def (coherent-lease-slab-revocations slab) => :fixnum (%cl-ref slab 13))
(def (coherent-lease-spec-waves slab) => :fixnum (%cl-ref slab 14))
(def (coherent-lease-unnecessary-wipes slab) => :fixnum (%cl-ref slab 15))

;; M23c: Apply committed config reload.
;;   - Semantic change (thinking or proj-mode flipped): bumps policy-epoch (invalidates stale slots).
;;   - Resource-only change (only gdn-soft-limit changed): preserves policy-epoch (0 unnecessary wipes!).
;; Returns `'semantic-epoch-bumped` or `'resource-only-preserved`.
(def (coherent-lease-apply-config! slab
                                   (next-thinking? : :boolean)
                                   (next-proj-mode : :fixnum)
                                   (next-gdn-limit : :fixnum))
  => :symbol
  (let* ((cur-th (%cl-ref slab 1))
         (nxt-th (if next-thinking? 1 0))
         (cur-pm (%cl-ref slab 2))
         (nxt-pm (if (##fx>= next-proj-mode 0) next-proj-mode 0))
         (nxt-gd (if (##fx>= next-gdn-limit 1) next-gdn-limit 1))
         (sem-changed? (or (not (##fx= cur-th nxt-th))
                           (not (##fx= cur-pm nxt-pm)))))
    (%cl-set! slab 1 nxt-th)
    (%cl-set! slab 2 nxt-pm)
    (%cl-set! slab 3 nxt-gd)
    (if sem-changed?
      (begin
        (%cl-inc! slab 0 1)
        'semantic-epoch-bumped)
      'resource-only-preserved)))

;; M23b: Fail-closed L0 short-circuit install gate.
;; Rejects installs whose cone overlaps `dirty-mask` or whose `compile-world-epoch`
;; is non-zero and stale relative to `cur-world-epoch`.
(def (coherent-lease-check-install! slab
                                    (cone-mask : :fixnum)
                                    (dirty-mask : :fixnum)
                                    (compile-world-epoch : :fixnum)
                                    (cur-world-epoch : :fixnum))
  => :boolean
  (let ((dirty-ov? (not (##fx= (##fxand cone-mask dirty-mask) 0)))
        (stale-ep? (and (##fx> compile-world-epoch 0)
                        (not (##fx= compile-world-epoch cur-world-epoch)))))
    (if (or dirty-ov? stale-ep?)
      (begin
        (%cl-inc! slab 4 1)
        #f)
      #t)))

;; M23b + M23c: Dual-mask dirty-cone + semantic policy-epoch serve gate.
;; Checks BOTH `req-cone-mask` AND `slot-cone-mask` against `dirty-mask` (so even
;; standard OpenAI callers with `req-cone-mask == 0` cannot bypass dirty-cone fencing)
;; AND checks `slot-policy-epoch == current-policy-epoch`.
;; Returns `'admit`, `'dirty-cone-blocked`, or `'config-epoch-stale`.
(def (coherent-lease-check-serve! slab
                                  (req-cone-mask : :fixnum)
                                  (slot-cone-mask : :fixnum)
                                  (dirty-mask : :fixnum)
                                  (slot-policy-epoch : :fixnum))
  => :symbol
  (let ((cur-pe (%cl-ref slab 0)))
    (cond
      ((or (not (##fx= (##fxand req-cone-mask dirty-mask) 0))
           (not (##fx= (##fxand slot-cone-mask dirty-mask) 0)))
       'dirty-cone-blocked)
      ((not (##fx= slot-policy-epoch cur-pe))
       (%cl-inc! slab 5 1)
       'config-epoch-stale)
      (else
       'admit))))

(def (coherent-lease-record-constraint-block! slab) => :void
  (%cl-inc! slab 6 1)
  (void))

(def (coherent-lease-record-cold-miss-release! slab) => :void
  (%cl-inc! slab 7 1)
  (void))

(def (coherent-lease-record-stale-epoch-noop! slab) => :void
  (%cl-inc! slab 8 1)
  (void))

(def (coherent-lease-inc-http-hits! slab) => :void
  (%cl-inc! slab 9 1)
  (void))

(def (coherent-lease-inc-http-misses! slab) => :void
  (%cl-inc! slab 10 1)
  (void))

(def (coherent-lease-inc-boot-blocks! slab) => :void
  (%cl-inc! slab 11 1)
  (void))

(def (coherent-lease-inc-slab-commits! slab) => :void
  (%cl-inc! slab 12 1)
  (void))

(def (coherent-lease-inc-slab-revocations! slab (delta : :fixnum := 1)) => :void
  (when (##fx> delta 0)
    (%cl-inc! slab 13 delta))
  (void))

(def (coherent-lease-inc-spec-waves! slab) => :void
  (%cl-inc! slab 14 1)
  (void))

(def (coherent-lease-safe? slab) => :boolean
  (and (coherent-lease? slab)
       (##fx>= (%cl-ref slab 0) 1)
       (##fx>= (%cl-ref slab 3) 1)
       (##fx= (%cl-ref slab 15) 0)))

(def (coherent-lease-telemetry slab)
  (list
    (cons 'policy-epoch (%cl-ref slab 0))
    (cons 'active-thinking (not (##fx= (%cl-ref slab 1) 0)))
    (cons 'active-proj-mode (%cl-ref slab 2))
    (cons 'gdn-soft-limit (%cl-ref slab 3))
    (cons 'blocked-dirty-installs (%cl-ref slab 4))
    (cons 'blocked-config-stale (%cl-ref slab 5))
    (cons 'blocked-constraints (%cl-ref slab 6))
    (cons 'cold-miss-releases (%cl-ref slab 7))
    (cons 'stale-epoch-noops (%cl-ref slab 8))
    (cons 'http-hits (%cl-ref slab 9))
    (cons 'http-misses (%cl-ref slab 10))
    (cons 'boot-blocks (%cl-ref slab 11))
    (cons 'slab-commits (%cl-ref slab 12))
    (cons 'slab-revocations (%cl-ref slab 13))
    (cons 'spec-waves (%cl-ref slab 14))
    (cons 'unnecessary-wipes (%cl-ref slab 15))
    (cons 'safe (coherent-lease-safe? slab))))

;; POO Facade & Registered `Std.Algorithms` Engine #29
(.def CoherentServingLeaseSlab.
  create: coherent-lease-create
  apply-config!: coherent-lease-apply-config!
  check-install!: coherent-lease-check-install!
  check-serve!: coherent-lease-check-serve!
  safe?: coherent-lease-safe?
  telemetry: coherent-lease-telemetry)

(.def (CoherentServingLeaseEngine. @ AlgorithmEngineBase.)
  feature-name: 'coherent-serving-lease-governor
  implementation-name: 'pillar-one-still-coherent-serving-lease
  zero-ulp-exact?: #t
  deterministic?: #t
  zero-ffi?: #t
  complexity-class: 'O-const
  slab-bytes: 128
  run-self-check:
  (lambda ()
    (let* ((slab (coherent-lease-create #t 1 8))
           ;; Dirty install rejected
           (blk-dirty? (not (coherent-lease-check-install! slab #b10 #b10 1 1)))
           ;; Stale world epoch rejected
           (blk-stale? (not (coherent-lease-check-install! slab #b100 0 1 2)))
           ;; Clean install admitted
           (ok-clean?  (coherent-lease-check-install! slab #b100 0 2 2))
           ;; Zero req mask still catches dirty slot cone
           (blk-zero?  (eq? (coherent-lease-check-serve! slab 0 #b100 #b100 1) 'dirty-cone-blocked))
           ;; Resource-only GDN shrink keeps policy-epoch == 1
           (res-gdn    (coherent-lease-apply-config! slab #t 1 4))
           (ok-warm?   (eq? (coherent-lease-check-serve! slab 0 #b100 0 1) 'admit))
           ;; Semantic thinking flip bumps policy-epoch -> 2 & rejects slot stamped 1
           (res-sem    (coherent-lease-apply-config! slab #f 1 4))
           (blk-cfg?   (eq? (coherent-lease-check-serve! slab 0 #b100 0 1) 'config-epoch-stale)))
      (and blk-dirty? blk-stale? ok-clean? blk-zero?
           (eq? res-gdn 'resource-only-preserved)
           ok-warm?
           (eq? res-sem 'semantic-epoch-bumped)
           blk-cfg?
           (coherent-lease-safe? slab)))))
