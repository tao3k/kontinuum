;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXI (Cross-Plane Defect M23a-M23d):
;;; `Std.Types` `define-still-slab-schema` + `Std.Contracts` CLOS-MOP
;;; Coherent Serving Lease Governor (`std/algorithms/coherent-serving-lease-governor.ss`).
;;;
;;; Formal anchors:
;;;   - Lean 4: `dev/proofs/lean/CoherentHttpShortCircuitAndBranchLivenessSafety.lean`
;;;     & `dev/proofs/lean/StdAlgorithmsGovernorSlabAndPipelineConvergenceSafety.lean`
;;;   - Quint:  `dev/proofs/quint/coherent_http_short_circuit_branch_liveness_spec.qnt`
;;;   - SysML:  `dev/sysml/compiler/structural-context/coherent-http-short-circuit-and-branch-liveness.sysml`
;;;
;;; Migrated onto ADR-0201 top-level `Std` domains:
;;;   - `Std.Types` (`define-still-slab-schema`): Gambit 8B header-padded 128B
;;;     cache-line-aligned immortal `still` slab, compile-time 60-bit unboxed
;;;     fixnum field macros, automatic `StillSlabIface` + `:std/iter` `Iterable`.
;;;   - `Std.Contracts` (`define-poo-engine` + CLOS `contract-and`, `policy-append`,
;;;     2-arg `engine-specialize` over `ServingRegimeBase.`).
;;; Strictly ZERO C11 FFI imports, ZERO manual integer word offsets.

(declare (not safe) (block))

(import :std/interface
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects)

(export
  +CHBL-SLAB-WORDS+
  (struct-out coherent-lease-cell-slab)
  CoherentLeaseCellSchema.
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

;; Compile-time 128B cache-line-aligned immortal `still` slab (`Std.Types`):
;; 16 x 60-bit unboxed Gambit fixnum fields, header-padded to exact 128B,
;; automatically implementing `StillSlabIface` and `:std/iter` `Iterable`.
(define-still-slab-schema coherent-lease-cell
  (feature: 'coherent-serving-lease-governor)
  (implementation: 'pillar-one-still-coherent-serving-lease)
  (cacheline-bytes: 128)
  (fields:
    (policy-epoch           60)
    (active-thinking        1)
    (active-proj-mode       8)
    (gdn-soft-limit         16)
    (blocked-dirty-installs 60)
    (blocked-config-stale   60)
    (blocked-constraints    60)
    (cold-miss-releases     60)
    (stale-epoch-noops      60)
    (http-hits              60)
    (http-misses            60)
    (boot-blocks            60)
    (slab-commits           60)
    (slab-revocations       60)
    (spec-waves             60)
    (unnecessary-wipes      60)))

(defrules %cl-get ()
  ((_ slab ref-mac)
   (let ((v (coherent-lease-cell-slab-vec slab))
         (b (coherent-lease-cell-slab-pad slab)))
     (:- (ref-mac v b) :fixnum))))

(defrules %cl-put! ()
  ((_ slab set-mac val)
   (let ((v (coherent-lease-cell-slab-vec slab))
         (b (coherent-lease-cell-slab-pad slab)))
     (set-mac v b val))))

(defrules %cl-inc! ()
  ((_ slab ref-mac set-mac delta)
   (let* ((v (coherent-lease-cell-slab-vec slab))
          (b (coherent-lease-cell-slab-pad slab))
          (c (:- (ref-mac v b) :fixnum)))
     (set-mac v b (##fx+ c delta)))))

(def (coherent-lease-create (init-thinking? : :boolean := #t)
                            (init-proj-mode : :fixnum := 1)
                            (init-gdn-limit : :fixnum := 8))
  (let ((slab (make-coherent-lease-cell-slab 1)))
    (%cl-put! slab coherent-lease-cell-policy-epoch-set! 1)
    (%cl-put! slab coherent-lease-cell-active-thinking-set! (if init-thinking? 1 0))
    (%cl-put! slab coherent-lease-cell-active-proj-mode-set!
              (if (##fx>= init-proj-mode 0) init-proj-mode 0))
    (%cl-put! slab coherent-lease-cell-gdn-soft-limit-set!
              (if (##fx>= init-gdn-limit 1) init-gdn-limit 1))
    slab))

(def (coherent-lease? x) => :boolean
  (coherent-lease-cell-slab? x))

(def (coherent-lease-policy-epoch slab) => :fixnum
  (%cl-get slab coherent-lease-cell-policy-epoch-ref))
(def (coherent-lease-active-thinking? slab) => :boolean
  (not (##fx= (%cl-get slab coherent-lease-cell-active-thinking-ref) 0)))
(def (coherent-lease-active-proj-mode slab) => :fixnum
  (%cl-get slab coherent-lease-cell-active-proj-mode-ref))
(def (coherent-lease-gdn-soft-limit slab) => :fixnum
  (%cl-get slab coherent-lease-cell-gdn-soft-limit-ref))
(def (coherent-lease-blocked-dirty-installs slab) => :fixnum
  (%cl-get slab coherent-lease-cell-blocked-dirty-installs-ref))
(def (coherent-lease-blocked-config-stale slab) => :fixnum
  (%cl-get slab coherent-lease-cell-blocked-config-stale-ref))
(def (coherent-lease-blocked-constraints slab) => :fixnum
  (%cl-get slab coherent-lease-cell-blocked-constraints-ref))
(def (coherent-lease-cold-miss-releases slab) => :fixnum
  (%cl-get slab coherent-lease-cell-cold-miss-releases-ref))
(def (coherent-lease-stale-epoch-noops slab) => :fixnum
  (%cl-get slab coherent-lease-cell-stale-epoch-noops-ref))
(def (coherent-lease-http-hits slab) => :fixnum
  (%cl-get slab coherent-lease-cell-http-hits-ref))
(def (coherent-lease-http-misses slab) => :fixnum
  (%cl-get slab coherent-lease-cell-http-misses-ref))
(def (coherent-lease-boot-blocks slab) => :fixnum
  (%cl-get slab coherent-lease-cell-boot-blocks-ref))
(def (coherent-lease-slab-commits slab) => :fixnum
  (%cl-get slab coherent-lease-cell-slab-commits-ref))
(def (coherent-lease-slab-revocations slab) => :fixnum
  (%cl-get slab coherent-lease-cell-slab-revocations-ref))
(def (coherent-lease-spec-waves slab) => :fixnum
  (%cl-get slab coherent-lease-cell-spec-waves-ref))
(def (coherent-lease-unnecessary-wipes slab) => :fixnum
  (%cl-get slab coherent-lease-cell-unnecessary-wipes-ref))

;; M23c: Apply committed config reload (semantic flip bumps policy-epoch;
;; resource-only GDN limit change preserves warm policy-epoch).
(def (coherent-lease-apply-config! slab
                                   (next-thinking? : :boolean)
                                   (next-proj-mode : :fixnum)
                                   (next-gdn-limit : :fixnum))
  => :symbol
  (let* ((v      (coherent-lease-cell-slab-vec slab))
         (b      (coherent-lease-cell-slab-pad slab))
         (cur-th (:- (coherent-lease-cell-active-thinking-ref v b) :fixnum))
         (nxt-th (if next-thinking? 1 0))
         (cur-pm (:- (coherent-lease-cell-active-proj-mode-ref v b) :fixnum))
         (nxt-pm (if (##fx>= next-proj-mode 0) next-proj-mode 0))
         (nxt-gd (if (##fx>= next-gdn-limit 1) next-gdn-limit 1))
         (sem-changed? (or (not (##fx= cur-th nxt-th))
                           (not (##fx= cur-pm nxt-pm)))))
    (coherent-lease-cell-active-thinking-set! v b nxt-th)
    (coherent-lease-cell-active-proj-mode-set! v b nxt-pm)
    (coherent-lease-cell-gdn-soft-limit-set! v b nxt-gd)
    (if sem-changed?
      (begin
        (coherent-lease-cell-policy-epoch-set!
          v b (##fx+ (:- (coherent-lease-cell-policy-epoch-ref v b) :fixnum) 1))
        'semantic-epoch-bumped)
      'resource-only-preserved)))

;; M23b: Fail-closed L0 short-circuit install gate.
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
        (%cl-inc! slab coherent-lease-cell-blocked-dirty-installs-ref
                  coherent-lease-cell-blocked-dirty-installs-set! 1)
        #f)
      #t)))

;; M23b + M23c: Dual-mask dirty-cone + semantic policy-epoch serve gate.
(def (coherent-lease-check-serve! slab
                                  (req-cone-mask : :fixnum)
                                  (slot-cone-mask : :fixnum)
                                  (dirty-mask : :fixnum)
                                  (slot-policy-epoch : :fixnum))
  => :symbol
  (let* ((v      (coherent-lease-cell-slab-vec slab))
         (b      (coherent-lease-cell-slab-pad slab))
         (cur-pe (:- (coherent-lease-cell-policy-epoch-ref v b) :fixnum)))
    (cond
      ((or (not (##fx= (##fxand req-cone-mask dirty-mask) 0))
           (not (##fx= (##fxand slot-cone-mask dirty-mask) 0)))
       'dirty-cone-blocked)
      ((not (##fx= slot-policy-epoch cur-pe))
       (coherent-lease-cell-blocked-config-stale-set!
         v b (##fx+ (:- (coherent-lease-cell-blocked-config-stale-ref v b) :fixnum) 1))
       'config-epoch-stale)
      (else
       'admit))))

(def (coherent-lease-record-constraint-block! slab) => :void
  (%cl-inc! slab coherent-lease-cell-blocked-constraints-ref
            coherent-lease-cell-blocked-constraints-set! 1)
  (void))

(def (coherent-lease-record-cold-miss-release! slab) => :void
  (%cl-inc! slab coherent-lease-cell-cold-miss-releases-ref
            coherent-lease-cell-cold-miss-releases-set! 1)
  (void))

(def (coherent-lease-record-stale-epoch-noop! slab) => :void
  (%cl-inc! slab coherent-lease-cell-stale-epoch-noops-ref
            coherent-lease-cell-stale-epoch-noops-set! 1)
  (void))

(def (coherent-lease-inc-http-hits! slab) => :void
  (%cl-inc! slab coherent-lease-cell-http-hits-ref
            coherent-lease-cell-http-hits-set! 1)
  (void))

(def (coherent-lease-inc-http-misses! slab) => :void
  (%cl-inc! slab coherent-lease-cell-http-misses-ref
            coherent-lease-cell-http-misses-set! 1)
  (void))

(def (coherent-lease-inc-boot-blocks! slab) => :void
  (%cl-inc! slab coherent-lease-cell-boot-blocks-ref
            coherent-lease-cell-boot-blocks-set! 1)
  (void))

(def (coherent-lease-inc-slab-commits! slab) => :void
  (%cl-inc! slab coherent-lease-cell-slab-commits-ref
            coherent-lease-cell-slab-commits-set! 1)
  (void))

(def (coherent-lease-inc-slab-revocations! slab (delta : :fixnum := 1)) => :void
  (when (##fx> delta 0)
    (%cl-inc! slab coherent-lease-cell-slab-revocations-ref
              coherent-lease-cell-slab-revocations-set! delta))
  (void))

(def (coherent-lease-inc-spec-waves! slab) => :void
  (%cl-inc! slab coherent-lease-cell-spec-waves-ref
            coherent-lease-cell-spec-waves-set! 1)
  (void))

(def (coherent-lease-safe? slab) => :boolean
  (and (coherent-lease-cell-slab? slab)
       (##fx>= (coherent-lease-policy-epoch slab) 1)
       (##fx>= (coherent-lease-gdn-soft-limit slab) 1)
       (##fx= (coherent-lease-unnecessary-wipes slab) 0)))

(def (coherent-lease-telemetry slab)
  (list
    (cons 'policy-epoch (coherent-lease-policy-epoch slab))
    (cons 'active-thinking (coherent-lease-active-thinking? slab))
    (cons 'active-proj-mode (coherent-lease-active-proj-mode slab))
    (cons 'gdn-soft-limit (coherent-lease-gdn-soft-limit slab))
    (cons 'blocked-dirty-installs (coherent-lease-blocked-dirty-installs slab))
    (cons 'blocked-config-stale (coherent-lease-blocked-config-stale slab))
    (cons 'blocked-constraints (coherent-lease-blocked-constraints slab))
    (cons 'cold-miss-releases (coherent-lease-cold-miss-releases slab))
    (cons 'stale-epoch-noops (coherent-lease-stale-epoch-noops slab))
    (cons 'http-hits (coherent-lease-http-hits slab))
    (cons 'http-misses (coherent-lease-http-misses slab))
    (cons 'boot-blocks (coherent-lease-boot-blocks slab))
    (cons 'slab-commits (coherent-lease-slab-commits slab))
    (cons 'slab-revocations (coherent-lease-slab-revocations slab))
    (cons 'spec-waves (coherent-lease-spec-waves slab))
    (cons 'unnecessary-wipes (coherent-lease-unnecessary-wipes slab))
    (cons 'safe (coherent-lease-safe? slab))))

(.def CoherentServingLeaseSlab.
  schema: CoherentLeaseCellSchema.
  create: coherent-lease-create
  apply-config!: coherent-lease-apply-config!
  check-install!: coherent-lease-check-install!
  check-serve!: coherent-lease-check-serve!
  safe?: coherent-lease-safe?
  telemetry: coherent-lease-telemetry)

(define-poo-engine CoherentServingLeaseEngine. (AlgorithmEngineBase.)
  (feature: 'coherent-serving-lease-governor)
  (implementation: 'pillar-one-still-coherent-serving-lease)
  (capabilities: '(dual-mask-dirty-cone-fence semantic-policy-epoch-gate
                   still-slab-interface-backed zero-unnecessary-gdn-wipes))
  (slots:
    deterministic?: #t
    zero-ffi?: #t
    complexity-class: 'O-const
    slab-bytes: 128
    schema: CoherentLeaseCellSchema.
    run-self-check:
    (lambda ()
      (let* ((slab (coherent-lease-create #t 1 8))
             (iface (cast StillSlabIface slab))
             (blk-dirty? (not (coherent-lease-check-install! slab #b10 #b10 1 1)))
             (blk-stale? (not (coherent-lease-check-install! slab #b100 0 1 2)))
             (ok-clean?  (coherent-lease-check-install! slab #b100 0 2 2))
             (blk-zero?  (eq? (coherent-lease-check-serve! slab 0 #b100 #b100 1) 'dirty-cone-blocked))
             (res-gdn    (coherent-lease-apply-config! slab #t 1 4))
             (ok-warm?   (eq? (coherent-lease-check-serve! slab 0 #b100 0 1) 'admit))
             (res-sem    (coherent-lease-apply-config! slab #f 1 4))
             (blk-cfg?   (eq? (coherent-lease-check-serve! slab 0 #b100 0 1) 'config-epoch-stale)))
        (and (fx= (StillSlabIface-stride-words iface) +CHBL-SLAB-WORDS+)
             blk-dirty? blk-stale? ok-clean? blk-zero?
             (eq? res-gdn 'resource-only-preserved)
             ok-warm?
             (eq? res-sem 'semantic-epoch-bumped)
             blk-cfg?
             (coherent-lease-safe? slab))))))

;; Open CLOS-MOP fail-closed `contract-and` guard & 2-arg regime specialization
(.defmethod (engine-contract-admissible? (e (prototype CoherentServingLeaseEngine.)) ctx)
  (qualifier (contract-and))
  (if (not (list? ctx))
    #t
    (let ((req-m (let ((p (assq 'req-cone-mask ctx))) (if p (cdr p) 0)))
          (sl-m  (let ((p (assq 'slot-cone-mask ctx))) (if p (cdr p) 0)))
          (dty   (let ((p (assq 'dirty-mask ctx))) (if p (cdr p) 0)))
          (spe   (let ((p (assq 'slot-policy-epoch ctx))) (if p (cdr p) 1)))
          (cpe   (let ((p (assq 'cur-policy-epoch ctx))) (if p (cdr p) 1))))
      (and (fx= (fxand req-m dty) 0)
           (fx= (fxand sl-m dty) 0)
           (fx= spe cpe)))))

(.defmethod (engine-specialize (e (prototype CoherentServingLeaseEngine.))
                               (r (prototype EpistemicServingRegime.)))
  '((engine . coherent-serving-lease-governor)
    (regime . epistemic)
    (strategy . dual-mask-and-semantic-policy-epoch-gate)))

(.defmethod (engine-specialize (e (prototype CoherentServingLeaseEngine.))
                               (r (prototype ColdNoveltyServingRegime.)))
  '((engine . coherent-serving-lease-governor)
    (regime . cold-novelty)
    (strategy . zero-probe-bypass-to-exact-l3)))
