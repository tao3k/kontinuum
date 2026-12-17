;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
;;; Feature:   Progressive multi-plane (MSB -> lazy LSB) zero-ULP decoding,
;;;            MoE Top-K expert interval pruning, local depth early-exit,
;;;            CLOS-MOP + lock-free atomic dispatch, and trace-refinement checker.

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .mix .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        "types.ss"
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export
  (import: "types.ss")

  make-closure-progressive-bitplane-decoder-iface
  make-interval-moe-pruner-iface
  make-bitplane-fastweight-regime-iface

  certify-msb-zero-ulp-skip?
  certify-moe-expert-prune?
  certify-local-interval-depth-exit

  ProgressiveColdRegime.
  SymbolicFastWeightRegime.
  BitPlaneFastWeightEngine.
  select-bitplane-precision          select-bitplane-precision$clos-generic
  select-bitplane-precision-fast
  admit-moe-expert-prune?            admit-moe-expert-prune?$clos-generic
  admit-moe-expert-prune?-fast
  admit-symbolic-fastweight-rule?    admit-symbolic-fastweight-rule?$clos-generic
  admit-symbolic-fastweight-rule?-fast

  make-bitplane-trace-recorder-empty
  record-bitplane-trace-event!
  bitplane-trace-recorder-events
  verify-bitplane-refinement-trace

  default-bitplane-mop-telemetry-sink
  BitPlaneFastWeightMopCollector.
  bitplane-mop-telemetry-snapshot
  reset-bitplane-mop-telemetry!)

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

(def default-bitplane-mop-telemetry-sink
  (make-still-telemetry-sink
    16
    '(bitplane-mop-msb-skips-certified
      bitplane-mop-lsb-upgrades-required
      bitplane-mop-moe-experts-pruned
      bitplane-mop-local-exits-admitted
      bitplane-mop-fastweight-hits
      bitplane-mop-fastweight-misses
      bitplane-mop-fastweight-distilled
      bitplane-mop-fastweight-rejected
      bitplane-mop-refinement-traces-ok
      bitplane-mop-refinement-traces-fail)))

(.def (BitPlaneFastWeightMopCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'bitplane-fastweight-mop-telemetry
  implementation-name: 'still-slab-backed-bitplane-mop-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-bitplane-mop-telemetry-sink)

(def (reset-bitplane-mop-telemetry!) => :void
  (telemetry-sink-reset! default-bitplane-mop-telemetry-sink)
  (void))

(def (bitplane-mop-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-bitplane-mop-telemetry-sink idx)))
                s))))
    `((msb-skips-certified  . ,(rd 0))
      (lsb-upgrades-needed  . ,(rd 1))
      (moe-experts-pruned   . ,(rd 2))
      (local-exits-admitted . ,(rd 3))
      (fastweight-hits      . ,(rd 4))
      (fastweight-misses    . ,(rd 5))
      (fastweight-distilled . ,(rd 6))
      (fastweight-rejected  . ,(rd 7))
      (refinement-traces-ok . ,(rd 8))
      (refinement-traces-ko . ,(rd 9)))))

;; ============================================================================
;; 2. Pure 0-ULP Mathematical Oracles
;; ============================================================================

(def (certify-msb-zero-ulp-skip? (top-logit : :fixnum)
                                 (runner-logit : :fixnum)
                                 (msb-err-bound : :fixnum)) => :boolean
  (and (fx>= msb-err-bound 0)
       (fx> (fx- top-logit runner-logit) (fx* 2 msb-err-bound))))

(def (certify-moe-expert-prune? (total-experts : :fixnum)
                                (visited-experts : :fixnum)
                                (partial-top : :fixnum)
                                (partial-runner : :fixnum)
                                (rem-bound : :fixnum)) => :boolean
  (and (fx> total-experts 0)
       (fx>= visited-experts 1)
       (fx< visited-experts total-experts)
       (fx>= rem-bound 0)
       (fx> (fx- partial-top partial-runner) (fx* 2 rem-bound))))

(def (certify-local-interval-depth-exit (mcde : mcde-store)
                                        (exit-layer : :fixnum)
                                        (z1 : :fixnum)
                                        (z2 : :fixnum)
                                        (local-rem-bound : :fixnum))
  => local-depth-exit-decision
  (let* ((total-l (mcde-total-layers mcde))
         (min-rec (mcde-min-rec-layer mcde)))
    (if (or (fx< exit-layer 1) (fx>= exit-layer total-l) (fx< local-rem-bound 0))
      (make-local-depth-exit-decision #f total-l total-l 0 0 local-rem-bound 0 #t)
      (let* ((global-rem (fxmax 0 (mcde-rem-bound-fast mcde exit-layer)))
             (tail-rec   (fxmax 0 (mcde-tail-rec-delta-fast mcde exit-layer)))
             (eff-rem    (fxmin global-rem local-rem-bound))
             (rec-ok?    (mcde-recurrent-safe? exit-layer min-rec tail-rec))
             (margin-ok? (fx> (fx- z1 z2) (fx* 2 eff-rem)))
             (admit?     (and rec-ok? margin-ok?)))
        (when admit?
          (telemetry-sink-record-slot! default-bitplane-mop-telemetry-sink 3 1))
        (make-local-depth-exit-decision
          admit?
          (if admit? exit-layer total-l)
          total-l
          (if admit? (fx- total-l exit-layer) 0)
          global-rem local-rem-bound eff-rem rec-ok?)))))

;; ============================================================================
;; 3. Concrete `:std/interface` Implementations
;; ============================================================================

(implement ProgressiveBitPlaneIface closure-progressive-bitplane-decoder
  (eval-msb-plane!
    (lambda (self req-id step-idx prompt-hash)
      (using (d self :- closure-progressive-bitplane-decoder)
        (atomic-fxbox-fetch-add! d.msb-box 1 (memory-order relaxed))
        (:- (d.msb-fn req-id step-idx prompt-hash) msb-plane-probe))))
  (upgrade-lsb-batch!
    (lambda (self requests)
      (using (d self :- closure-progressive-bitplane-decoder)
        (atomic-fxbox-fetch-add! d.lsb-box 1 (memory-order relaxed))
        (:- (d.lsb-fn requests) :list)))))

(def (make-closure-progressive-bitplane-decoder-iface (msb-fn : :procedure)
                                                      (lsb-fn : :procedure))
  (ProgressiveBitPlaneIface
    (make-closure-progressive-bitplane-decoder
      msb-fn lsb-fn (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(implement MoEIntervalPrunerIface interval-moe-pruner
  (prune-experts-interval
    (lambda (self total-experts visited-experts partial-top partial-runner rem-bound)
      (using (p self :- interval-moe-pruner)
        (let* ((te      (:- total-experts :fixnum))
               (ve      (:- visited-experts :fixnum))
               (pt      (:- partial-top :fixnum))
               (pr      (:- partial-runner :fixnum))
               (rb      (:- rem-bound :fixnum))
               (margin  (fx- pt pr))
               (pruned? (certify-moe-expert-prune? te ve pt pr rb))
               (npruned (if pruned? (fx- te ve) 0)))
          (when (fx> npruned 0)
            (atomic-fxbox-fetch-add! p.pruned-total-box npruned (memory-order relaxed))
            (telemetry-sink-record-slot! default-bitplane-mop-telemetry-sink 2 npruned))
          (make-moe-prune-decision pruned? te ve npruned margin rb))))))

(def (make-interval-moe-pruner-iface)
  (MoEIntervalPrunerIface (make-interval-moe-pruner (make-atomic-fxbox 0))))

;; ============================================================================
;; 4. Open CLOS-MOP Prototypes & Lock-Free Atomic Epoch Fast Paths
;; ============================================================================

(def ProgressiveColdRegime.
  (.mix (.o regime-symbol:       'progressive-cold-novelty
            msb-first?:          #t
            moe-interval-prune?: #t
            local-depth-exit?:   #t)
        ColdNoveltyRegime.))

(def SymbolicFastWeightRegime.
  (.mix (.o regime-symbol:       'symbolic-fast-weight
            homoiconic-rewrite?: #t
            sev-anchored?:       #t)
        MConeCodingEditRegime.))

(def BitPlaneFastWeightEngine.
  (.mix (.o engine-id:             'bitplane-fastweight-serving-engine
            feature-name:          'bitplane-fastweight-actor-effect-kernel
            implementation-name:   'pure-scheme-progressive-bitplane-symbolic-fastweight-kernel
            progressive-bitplane?: #t
            symbolic-fastweight?:  #t
            zero-ulp-exact?:       #t)
        MConeHoleEngine.))

(.defgeneric select-bitplane-precision (engine regime probe))
(.defgeneric admit-moe-expert-prune? (engine regime decision)
             (method-combination contract-and))
(.defgeneric admit-symbolic-fastweight-rule? (engine regime rule-ctx)
             (method-combination contract-and))

(defmethod/tracked (select-bitplane-precision (engine (prototype BitPlaneFastWeightEngine.)) regime probe)
  (let ((p (:- probe msb-plane-probe)))
    (if (certify-msb-zero-ulp-skip?
          (msb-plane-probe-top-logit p)
          (msb-plane-probe-runner-logit p)
          (msb-plane-probe-msb-err-bound p))
      'msb-only
      'lazy-lsb-upgrade)))

(defmethod/tracked (admit-moe-expert-prune? (engine (prototype BitPlaneFastWeightEngine.)) regime decision)
  (qualifier (contract-and))
  (let ((d (:- decision moe-prune-decision)))
    (and (moe-prune-decision-pruned? d)
         (fx> (moe-prune-decision-pruned-experts d) 0)
         (fx> (moe-prune-decision-margin d) (fx* 2 (moe-prune-decision-rem-bound d))))))

(defmethod/tracked (admit-symbolic-fastweight-rule? (engine (prototype BitPlaneFastWeightEngine.)) regime rule-ctx)
  (qualifier (contract-and))
  (let* ((rule     (:- (vector-ref rule-ctx 0) symbolic-fast-weight-rule))
         (cur-ep   (:- (vector-ref rule-ctx 1) :fixnum))
         (inv-cone (:- (vector-ref rule-ctx 2) :fixnum))
         (sev      (:- (vector-ref rule-ctx 3) sev-store)))
    (and (not (fx= (symbolic-fast-weight-rule-proposer-id rule)
                   (symbolic-fast-weight-rule-endorser-id rule)))
         (fx= (symbolic-fast-weight-rule-dred-epoch rule) cur-ep)
         (fx= (fxand (symbolic-fast-weight-rule-cone-mask rule) inv-cone) 0)
         (eq? (sev-fast-decide-state sev (symbolic-fast-weight-rule-sev-state-id rule))
              'fast-verified))))

(def %select-bitplane-epoch-box (clos-epoch-box-for 'select-bitplane-precision))
(def %select-bitplane-base-epoch
  (atomic-fxbox-ref %select-bitplane-epoch-box (memory-order acquire)))
(def %admit-moe-epoch-box (clos-epoch-box-for 'admit-moe-expert-prune?))
(def %admit-moe-base-epoch
  (atomic-fxbox-ref %admit-moe-epoch-box (memory-order acquire)))
(def %admit-fw-epoch-box (clos-epoch-box-for 'admit-symbolic-fastweight-rule?))
(def %admit-fw-base-epoch
  (atomic-fxbox-ref %admit-fw-epoch-box (memory-order acquire)))
(def %bitplane-clos-fallback-mu (make-completion-fifo-gate 'bitplane-clos-fallback))

(def (select-bitplane-precision-fast engine regime (probe : msb-plane-probe)) => :symbol
  (if (and (eq? engine BitPlaneFastWeightEngine.)
           (##fx= (atomic-fxbox-ref %select-bitplane-epoch-box (memory-order acquire))
                  %select-bitplane-base-epoch))
    (if (certify-msb-zero-ulp-skip?
          (msb-plane-probe-top-logit probe)
          (msb-plane-probe-runner-logit probe)
          (msb-plane-probe-msb-err-bound probe))
      'msb-only
      'lazy-lsb-upgrade)
    (:- (with-completion-fifo-gate %bitplane-clos-fallback-mu
          (select-bitplane-precision engine regime probe))
        :symbol)))

(def (admit-moe-expert-prune?-fast engine regime (decision : moe-prune-decision)) => :boolean
  (if (and (eq? engine BitPlaneFastWeightEngine.)
           (##fx= (atomic-fxbox-ref %admit-moe-epoch-box (memory-order acquire))
                  %admit-moe-base-epoch))
    (and (moe-prune-decision-pruned? decision)
         (fx> (moe-prune-decision-pruned-experts decision) 0)
         (fx> (moe-prune-decision-margin decision)
              (fx* 2 (moe-prune-decision-rem-bound decision))))
    (:- (with-completion-fifo-gate %bitplane-clos-fallback-mu
          (admit-moe-expert-prune? engine regime decision))
        :boolean)))

(def (admit-symbolic-fastweight-rule?-fast engine regime
                                           (rule : symbolic-fast-weight-rule)
                                           (cur-ep : :fixnum)
                                           (inv-cone : :fixnum)
                                           (sev : sev-store)) => :boolean
  (if (and (eq? engine BitPlaneFastWeightEngine.)
           (##fx= (atomic-fxbox-ref %admit-fw-epoch-box (memory-order acquire))
                  %admit-fw-base-epoch))
    (and (not (fx= (symbolic-fast-weight-rule-proposer-id rule)
                   (symbolic-fast-weight-rule-endorser-id rule)))
         (fx= (symbolic-fast-weight-rule-dred-epoch rule) cur-ep)
         (fx= (fxand (symbolic-fast-weight-rule-cone-mask rule) inv-cone) 0)
         (eq? (sev-fast-decide-state sev (symbolic-fast-weight-rule-sev-state-id rule))
              'fast-verified))
    (:- (with-completion-fifo-gate %bitplane-clos-fallback-mu
          (admit-symbolic-fastweight-rule?
            engine regime (vector rule cur-ep inv-cone sev)))
        :boolean)))

(implement BitplaneFastweightRegimeIface bitplane-fastweight-regime-adapter
  (select-precision
    (lambda (self regime probe)
      (select-bitplane-precision-fast
        (bitplane-fastweight-regime-adapter-engine self) regime probe)))
  (admit-moe-prune?
    (lambda (self regime decision)
      (admit-moe-expert-prune?-fast
        (bitplane-fastweight-regime-adapter-engine self) regime decision)))
  (admit-fastweight-rule?
    (lambda (self regime rule cur-ep inv-cone sev)
      (admit-symbolic-fastweight-rule?-fast
        (bitplane-fastweight-regime-adapter-engine self) regime rule cur-ep inv-cone sev)))
  (telemetry-snapshot
    (lambda (_self)
      (bitplane-mop-telemetry-snapshot))))

(def (make-bitplane-fastweight-regime-iface (engine BitPlaneFastWeightEngine.))
  (BitplaneFastweightRegimeIface (make-bitplane-fastweight-regime-adapter engine)))

;; ============================================================================
;; 5. Executable Trace-Refinement Checker
;; ============================================================================

(def +bitplane-trace-max-events+ 4096)

(def (make-bitplane-trace-recorder-empty) => bitplane-trace-recorder
  (make-bitplane-trace-recorder (make-completion-fifo-gate 'bitplane-trace) 0 (make-atomic-box '())))

(def (record-bitplane-trace-event! (rec : bitplane-trace-recorder)
                                   (ev : bitplane-trace-event)) => :void
  (using (r rec :- bitplane-trace-recorder)
    (with-completion-fifo-gate r.mu
      (when (fx< r.event-count +bitplane-trace-max-events+)
        (atomic-box-update! r.events-b (lambda (cur) (cons ev cur)))
        (set! r.event-count (fx+ r.event-count 1)))))
  (void))

(def (bitplane-trace-recorder-events (rec : bitplane-trace-recorder)) => :list
  (using (r rec :- bitplane-trace-recorder)
    (:- (with-completion-fifo-gate r.mu
          (reverse (atomic-box-ref r.events-b)))
        :list)))

(def (verify-bitplane-refinement-trace (rec : bitplane-trace-recorder)
                                       (total-layers : :fixnum := 32))
  (let ((evs (bitplane-trace-recorder-events rec)))
    (let lp ((xs evs) (violations '()))
      (if (null? xs)
        (if (null? violations)
          (begin
            (telemetry-sink-record-slot! default-bitplane-mop-telemetry-sink 8 1)
            (values #t '()))
          (begin
            (telemetry-sink-record-slot! default-bitplane-mop-telemetry-sink 9 1)
            (values #f (reverse violations))))
        (let* ((e  (:- (car xs) bitplane-trace-event))
               (k  (bitplane-trace-event-kind e))
               (v0 violations)
               (v1 (if (fx= (bitplane-trace-event-lsb-wasted e) 0)
                     v0 (cons 'invZeroLsbReadWhenMsbSeparated v0)))
               (v2 (if (fx= (bitplane-trace-event-ulp-flips e) 0)
                     v1 (cons 'invZeroUlpArgmaxFlip v1)))
               (v3 (if (or (fx>= (bitplane-trace-event-local-exit-layer e) total-layers)
                           (fx>= (bitplane-trace-event-local-exit-layer e)
                                 (bitplane-trace-event-min-rec-layer e))
                           (fx= (bitplane-trace-event-tail-rec-delta e) 0))
                     v2 (cons 'invRecurrentDepthSafe v2)))
               (v4 (if (bitplane-trace-event-fw-sev-sound? e)
                     v3 (cons 'invFastWeightConservativeRefinement v3)))
               (v5 (if (fx= (bitplane-trace-event-stale-resumes e) 0)
                     v4 (cons 'invNoStaleLsbResume v4)))
               (v6 (if (bitplane-trace-event-lease-conserved? e)
                     v5 (cons 'invFourDimLeaseConserved v5)))
               (v7 (if (or (not (or (eq? k 'done) (eq? k 'aborted)))
                           (and (fx= (bitplane-trace-event-active-lane-a e) 0)
                                (fx= (bitplane-trace-event-active-lane-b e) 0)))
                     v6 (cons 'invZeroOrphanActorsOnTerminal v6)))
               (v8 (if (and (fx<= (bitplane-trace-event-done-count e) 1)
                            (or (not (eq? k 'done))
                                (fx= (bitplane-trace-event-done-count e) 1)))
                     v7 (cons 'invExactOnceDone v7)))
               (v9 (if (fx= (bitplane-trace-event-tail-captures e) 0)
                     v8 (cons 'invTailEffectsZeroCapture v8))))
          (lp (cdr xs) v9))))))
