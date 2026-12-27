;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/hierarchical-plastic-world
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Hierarchical Multi-Timescale JEPA (`H-JEPA`), Cone-Isolated `SI-Plasticity`
;;; Online World-Predictor Residual Adaptation, Taint-Immunized Quiescent
;;; Consolidation, and Hidden-Dimension-Free `Bucket-1` (`<= 64 KiB`) Universal
;;; Latent-Subgoal Capsule Transfer.
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/HierarchicalPlasticJepaAndMeshLaw.lean`
;;; Strictly `< 400` LOC; depends ONLY downward on `std/*` and sibling `runtime/jepa/*`
;;; (`JEPA_SIBLING_RUNTIME_IMPORTS = 0`, ZERO C/FFI, ZERO raw OS mutexes).

(import (only-in :clan/poo/object .o .@ .call .mix force-object)
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 quaternary-project-plasticity-trust-ball)
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-cone
                 si-plasticity-cone-cone-id
                 si-plasticity-cone-dim
                 si-plasticity-cone-rank
                 si-plasticity-cone-u-fvec
                 si-plasticity-cone-v-fvec
                 si-plasticity-cone-accumulated-q
                 si-plasticity-cone-active?
                 si-plasticity-bank-epoch
                 si-plasticity-bank-trust-radius-q
                 si-plasticity-bank-trust-radius-sq
                 si-plasticity-stage-update!
                 si-plasticity-quiescent-consolidate!
                 l0-morphism-tlb-install!
                 l0-morphism-tlb-lookup-and-run)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
                 holo-corouting-index?
                 holo-index-plan-lookahead-prefetches!)
        "./types.ss"
        "./quotient-manifold.ss"
        "./duplex-provenance.ss"
        "./action-rollout-planner.ss")

(export
  jepa-adapt-world-predictor-cone!
  jepa-consolidate-world-predictor-cone!
  jepa-plan-hierarchical-actions!
  jepa-export-universal-subgoal-capsule
  jepa-import-universal-subgoal-capsule!
  jepa-lookup-universal-subgoal-capsule)

(declare (block) (standard-bindings) (extended-bindings))

(def +universal-subgoal-capsule-wire-bytes+ 64)
(def +universal-subgoal-bucket-ceiling-bytes+ 65536)

(def (%clause-tainted-or-retracted? (rt : jepa-world-runtime) (cid : :fixnum))
  (let ((peng (jepa-world-runtime-provenance-engine rt)))
    (if (and (jepa-ascent-provenance-engine? peng) (fx> cid 0))
      (values (jepa-ascent-clause-unendorsed-tainted? peng cid)
              (jepa-ascent-clause-dred-retracted? peng cid))
      (values #f #f))))

(def (%dedup-cids (xs : :list)) => :list
  (let lp ((rest xs) (seen '()) (acc '()))
    (cond
      ((null? rest) (reverse acc))
      ((memv (car rest) seen) (lp (cdr rest) seen acc))
      (else (lp (cdr rest) (cons (car rest) seen) (cons (car rest) acc))))))

;; ── 1. Cone-Isolated `SI-Plasticity` Online World-Predictor Adaptation ──────

(def (jepa-adapt-world-predictor-cone!
       (rt : jepa-world-runtime)
       (cone : si-plasticity-cone)
       (current-fvec : :f32vector)
       (action-code : :fixnum)
       (observed-next-fvec : :f32vector)
       learning-rate:   (eta : :flonum := 0.85)
       clause-id:       (clause-id : :fixnum := 0)
       step-risk-mnats: (step-risk-mnats : :fixnum := 15)
       step-delta-q:    (step-delta-q : :fixnum := 4))
  => jepa-world-plasticity-receipt
  (let* ((proto   (jepa-world-runtime-proto rt))
         (pbank   (jepa-world-runtime-plasticity-bank rt))
         (tau     (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         (z-obs   (jepa-world-project-latent rt observed-next-fvec))
         (z-pre   (jepa-world-predict-next-latent rt current-fvec action-code plasticity-cone: cone))
         (err-pre (jepa-world-energy-distance-milli rt z-pre z-obs))
         (next-q  (quaternary-project-plasticity-trust-ball
                    (si-plasticity-cone-accumulated-q cone)
                    step-delta-q
                    (si-plasticity-bank-trust-radius-q pbank))))
    (let-values (((tainted? retracted?) (%clause-tainted-or-retracted? rt clause-id)))
      (let ((bad-prov? (or tainted? retracted?))
            (d         (si-plasticity-cone-dim cone)))
        (if (or (not (fx= d (f32vector-length z-obs)))
                (not (cone-isolated-world-plasticity-admissible?
                       (si-plasticity-cone-active? cone)
                       bad-prov?
                       step-risk-mnats
                       tau
                       (fx* next-q next-q)
                       (si-plasticity-bank-trust-radius-sq pbank))))
          (begin
            (when bad-prov? (jepa-record-telemetry! 13 1))
            (make-jepa-world-plasticity-receipt
              #f (if bad-prov? 'blocked-ascent-taint 'rejected-plasticity-envelope)
              (si-plasticity-cone-cone-id cone) err-pre err-pre 0
              (si-plasticity-cone-accumulated-q cone) (si-plasticity-bank-epoch pbank) bad-prov?))
          (let* ((r      (si-plasticity-cone-rank cone))
                 (k0     (fxmodulo (fxand action-code #x7fff) r))
                 (y-base (jepa-world-base-transition-latent rt current-fvec action-code))
                 (y-cur  (jepa-world-apply-plastic-residual rt y-base plasticity-cone: cone))
                 (u-cur  (si-plasticity-cone-u-fvec cone))
                 (v-cur  (si-plasticity-cone-v-fvec cone))
                 (n-uv   (fx* d r))
                 (du     (make-f32vector n-uv 0.0))
                 (dv     (make-f32vector n-uv 0.0))
                 (eff-lr (flmax 0.05 (flmin 1.0 eta)))
                 (ss     (let slp ((j 0) (acc 0.0))
                           (if (fx>= j d)
                             acc
                             (let ((x (f32vector-ref y-base j)))
                               (slp (fx+ j 1) (fl+ acc (fl* x x)))))))
                 (proj-k0 (let plp ((j 0) (acc 0.0))
                            (if (fx>= j d)
                              acc
                              (plp (fx+ j 1)
                                   (fl+ acc (fl* (f32vector-ref v-cur (fx+ (fx* j r) k0))
                                                 (f32vector-ref y-base j))))))))
            (when (fl> ss 1.0e-9)
              (let vlp ((j 0))
                (when (fx< j d)
                  (let* ((off   (fx+ (fx* j r) k0))
                         (v-new (fl/ (f32vector-ref y-base j) ss)))
                    (f32vector-set! dv off (fl- v-new (f32vector-ref v-cur off)))
                    (vlp (fx+ j 1)))))
              (let ulp ((i 0))
                (when (fx< i d)
                  (let* ((off      (fx+ (fx* i r) k0))
                         (yc       (f32vector-ref y-cur i))
                         (y-no-k0  (fl- yc (fl* (f32vector-ref u-cur off) proj-k0)))
                         (y-target (fl+ (fl* (fl- 1.0 eff-lr) yc)
                                        (fl* eff-lr (f32vector-ref z-obs i))))
                         (u-new    (fl- y-target y-no-k0)))
                    (f32vector-set! du off (fl- u-new (f32vector-ref u-cur off)))
                    (ulp (fx+ i 1))))))
            (let* ((q-after  (si-plasticity-stage-update! pbank cone du dv step-delta-q))
                   (z-post   (jepa-world-predict-next-latent rt current-fvec action-code plasticity-cone: cone))
                   (err-post (jepa-world-energy-distance-milli rt z-post z-obs)))
              (jepa-record-telemetry! 17 1)
              (make-jepa-world-plasticity-receipt
                #t 'adapted-in-cone (si-plasticity-cone-cone-id cone)
                err-pre err-post (fxmax 0 (fx- err-pre err-post))
                q-after (si-plasticity-bank-epoch pbank) #f))))))))

(def (jepa-consolidate-world-predictor-cone!
       (rt : jepa-world-runtime)
       (cone : si-plasticity-cone)
       quiescent-epoch?: (quiescent? : :boolean := #t)
       clause-id:        (clause-id : :fixnum := 0)
       risk-lcb-mnats:   (risk-mnats : :fixnum := 20))
  (let ((pbank (jepa-world-runtime-plasticity-bank rt)))
    (let-values (((tainted? retracted?) (%clause-tainted-or-retracted? rt clause-id)))
      (if (or tainted? retracted?)
        (begin
          (jepa-record-telemetry! 13 1)
          (values #f (si-plasticity-bank-epoch pbank) 0))
        (let-values (((ok? new-ep cert-mask)
                      (si-plasticity-quiescent-consolidate!
                        pbank cone quiescent? #t #t risk-mnats)))
          (when ok? (jepa-record-telemetry! 18 1))
          (values ok? new-ep cert-mask))))))

;; ── 2. Two-Timescale Hierarchical JEPA (`H-JEPA`) Temporal Abstraction ──────

(def (%find-plan-by-id (plans : :list) plan-id)
  (let lp ((xs plans))
    (cond
      ((null? xs) #f)
      ((eq? (jepa-candidate-action-plan-plan-id (:- (car xs) jepa-candidate-action-plan)) plan-id)
       (car xs))
      (else (lp (cdr xs))))))

(def (%plan-certified-clauses plan-opt (cert-h : :fixnum)) => :list
  (if (not (jepa-candidate-action-plan? plan-opt))
    '()
    (let lp ((steps (jepa-candidate-action-plan-action-steps (:- plan-opt jepa-candidate-action-plan)))
             (d 0) (acc '()))
      (if (or (fx>= d cert-h) (null? steps))
        (%dedup-cids (reverse acc))
        (let ((st (:- (car steps) jepa-action-step-spec)))
          (lp (cdr steps) (fx+ d 1)
              (append (reverse (jepa-action-step-spec-predicted-clause-ids st)) acc)))))))

(def (jepa-plan-hierarchical-actions!
       (rt : jepa-world-runtime)
       (initial-fvec : :f32vector)
       (ultimate-goal-fvec : :f32vector)
       (macro-candidates : :list)
       micro-candidates-or-fn
       macro-horizon-cap:      (macro-hcap : :fixnum := 4)
       micro-horizon-cap:      (micro-hcap : :fixnum := 4)
       macro-lipschitz-milli:  (macro-lip-opt #f)
       dark-row-cap:           (dark-row-cap : :fixnum := 16)
       tokens-per-action:      (tokens-per-action : :fixnum := 12)
       backbone-body-bytes:    (backbone-bytes : :fixnum := 32768)
       full-lmhead-bytes:      (lmhead-bytes : :fixnum := 16384)
       latent-predictor-bytes: (pred-bytes : :fixnum := 4096))
  => jepa-hierarchical-plan-receipt
  (let* ((proto     (jepa-world-runtime-proto rt))
         (micro-lip (fxmax 1 (:- (.@ proto lipschitz-error-bound-milli) :fixnum)))
         (macro-lip (fxmax 1 (fxmin micro-lip
                                    (if (fixnum? macro-lip-opt) (:- macro-lip-opt :fixnum)
                                      (fxmax 1 (fxquotient (fx* micro-lip 3) 4))))))
         (macro-rt  (if (fx= macro-lip micro-lip)
                      rt
                      (let ((mp (.mix (.o lipschitz-error-bound-milli: macro-lip) proto)))
                        (force-object mp)
                        (make-jepa-world-runtime
                          mp
                          (jepa-world-runtime-plasticity-bank rt)
                          (jepa-world-runtime-page-table rt)
                          (jepa-world-runtime-morphism-tlb rt)
                          (jepa-world-runtime-holo-index rt)
                          (jepa-world-runtime-ingress-ring rt)
                          (jepa-world-runtime-ring-tx-scratch rt)
                          (jepa-world-runtime-ring-rx-scratch rt)
                          (jepa-world-runtime-provenance-engine rt)
                          (jepa-world-runtime-dred-retract-hook rt)))))
         (mac-rcpt  (jepa-plan-multi-horizon-actions!
                      macro-rt initial-fvec ultimate-goal-fvec macro-candidates
                      horizon-cap: macro-hcap dark-row-cap: dark-row-cap
                      tokens-per-action: tokens-per-action backbone-body-bytes: backbone-bytes
                      full-lmhead-bytes: lmhead-bytes latent-predictor-bytes: pred-bytes))
         (mac-id    (jepa-multi-horizon-plan-receipt-winning-plan-id mac-rcpt))
         (mac-h     (jepa-multi-horizon-plan-receipt-winning-certified-horizon mac-rcpt))
         (mac-plan  (and mac-id (%find-plan-by-id macro-candidates mac-id)))
         (waypoint
           (if (and (jepa-candidate-action-plan? mac-plan)
                    (fx>= mac-h 1)
                    (pair? (jepa-candidate-action-plan-action-steps (:- mac-plan jepa-candidate-action-plan))))
             (using (cp mac-plan :- jepa-candidate-action-plan)
               (let ((st0 (:- (car cp.action-steps) jepa-action-step-spec)))
                 (jepa-world-predict-next-latent
                   macro-rt initial-fvec (jepa-action-step-spec-action-code st0)
                   plasticity-cone: cp.plasticity-cone)))
             (jepa-world-project-latent rt ultimate-goal-fvec)))
         (mic-cands (if (procedure? micro-candidates-or-fn)
                      (micro-candidates-or-fn waypoint mac-id)
                      (:- micro-candidates-or-fn :list)))
         ;; Neuro-symbolically re-anchored micro-rollout starts with fresh `cum-err = 0` toward `waypoint`!
         (mic-rcpt  (jepa-plan-multi-horizon-actions!
                      rt initial-fvec waypoint mic-cands
                      horizon-cap: micro-hcap dark-row-cap: dark-row-cap
                      tokens-per-action: tokens-per-action backbone-body-bytes: backbone-bytes
                      full-lmhead-bytes: lmhead-bytes latent-predictor-bytes: pred-bytes))
         (mic-id    (jepa-multi-horizon-plan-receipt-winning-plan-id mic-rcpt))
         (mic-h     (jepa-multi-horizon-plan-receipt-winning-certified-horizon mic-rcpt))
         (mic-plan  (and mic-id (%find-plan-by-id mic-cands mic-id)))
         (all-cids  (%dedup-cids (append (%plan-certified-clauses mic-plan mic-h)
                                         (%plan-certified-clauses mac-plan mac-h))))
         (holo      (jepa-world-runtime-holo-index rt))
         (co-plan   (if (and (holo-corouting-index? holo) (pair? all-cids))
                      (holo-index-plan-lookahead-prefetches! holo all-cids 4000 800 400)
                      #f))
         (k-mac     (fxmax 1 (length macro-candidates)))
         (k-mic     (fxmax 1 (length mic-cands)))
         (w-mac     (fxmax 1 (fxquotient (fx+ k-mac (fx- (fxmax 1 dark-row-cap) 1)) (fxmax 1 dark-row-cap))))
         (w-mic     (fxmax 1 (fxquotient (fx+ k-mic (fx- (fxmax 1 dark-row-cap) 1)) (fxmax 1 dark-row-cap))))
         (eff-mh    (fxmax 2 (jepa-multi-horizon-plan-receipt-max-requested-horizon mac-rcpt)))
         (eff-nh    (fxmax 2 (jepa-multi-horizon-plan-receipt-max-requested-horizon mic-rcpt)))
         (hj-b      (hierarchical-jepa-two-scale-dram-bytes w-mac w-mic eff-mh eff-nh pred-bytes))
         (flat-b    (flat-single-scale-rollout-dram-bytes (fx+ k-mac k-mic) eff-mh eff-nh pred-bytes))
         (tree-b    (token-tree-mcts-rollout-dram-bytes
                      (fx* k-mac k-mic) (fx* eff-mh eff-nh) tokens-per-action backbone-bytes lmhead-bytes))
         (re-drift  (hierarchical-jepa-reanchored-peak-drift-milli eff-mh eff-nh macro-lip micro-lip))
         (fl-drift  (flat-open-loop-peak-drift-milli eff-mh eff-nh micro-lip))
         (h-gain    (exact->inexact (.call proto shannon-compression-gain
                                           (fxmax 1 flat-b) (fxmax 1 hj-b)))))
    (jepa-record-telemetry! 16 1)
    (make-jepa-hierarchical-plan-receipt
      mac-id mic-id mac-h mic-h waypoint mac-rcpt mic-rcpt all-cids co-plan
      hj-b flat-b tree-b re-drift fl-drift 0 h-gain)))

;; ── 3. Hidden-Dimension-Free `Bucket-1` (`<= 64 KiB`) Universal Subgoal Capsule

(def (jepa-export-universal-subgoal-capsule
       (rt : jepa-world-runtime)
       (capsule-id : :symbol)
       (waypoint-fvec : :f32vector)
       (recommended-action-code : :fixnum)
       source-arch-family:      (arch-fam : :symbol := 'hybrid-ssm)
       macro-certified-horizon: (mac-h : :fixnum := 1)
       micro-certified-horizon: (mic-h : :fixnum := 1)
       premise-clause-id:       (clause-id : :fixnum := 0)
       conformal-risk-mnats:    (risk-mnats : :fixnum := 15))
  (let* ((proto (jepa-world-runtime-proto rt))
         (tau   (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
         (p-ep  (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
         (d-ep  (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt))))
    (let-values (((tainted? retracted?) (%clause-tainted-or-retracted? rt clause-id)))
      (if (not (universal-subgoal-capsule-admissible?
                 +universal-subgoal-capsule-wire-bytes+
                 +universal-subgoal-bucket-ceiling-bytes+
                 tainted? retracted? risk-mnats tau))
        (begin
          (when (or tainted? retracted?) (jepa-record-telemetry! 13 1))
          #f)
        (let* ((z     (jepa-world-project-latent rt waypoint-fvec))
               (lanes (jepa-world-compute-universal-fwht-lanes z)))
          (jepa-record-telemetry! 19 1)
          (make-jepa-universal-subgoal-capsule
            capsule-id arch-fam (f32vector-length waypoint-fvec) lanes
            recommended-action-code mac-h mic-h clause-id
            p-ep d-ep risk-mnats +universal-subgoal-capsule-wire-bytes+))))))

(def (jepa-import-universal-subgoal-capsule!
       (peer-rt : jepa-world-runtime)
       (capsule : :t)) => :boolean
  (if (not (jepa-universal-subgoal-capsule? capsule))
    #f
    (using (c capsule :- jepa-universal-subgoal-capsule)
      (let* ((proto (jepa-world-runtime-proto peer-rt))
             (tau   (:- (.@ proto tau-cert-mnats-ceiling) :fixnum))
             (p-ep  (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank peer-rt)))
             (d-ep  (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table peer-rt))))
        (let-values (((tainted? retracted?) (%clause-tainted-or-retracted? peer-rt c.premise-clause-id)))
          (if (not (universal-subgoal-capsule-admissible?
                     c.wire-bytes +universal-subgoal-bucket-ceiling-bytes+
                     tainted? retracted? c.conformal-risk-mnats tau))
            (begin
              (when (or tainted? retracted?) (jepa-record-telemetry! 13 1))
              #f)
            (begin
              (l0-morphism-tlb-install!
                (jepa-world-runtime-morphism-tlb peer-rt)
                c.capsule-id
                c.waypoint-fwht-lanes
                p-ep d-ep c.conformal-risk-mnats #t
                (lambda (_ctx) c.recommended-action-code))
              (jepa-record-telemetry! 19 1)
              #t)))))))

(def (jepa-lookup-universal-subgoal-capsule
       (rt : jepa-world-runtime)
       (capsule-id : :symbol)
       (query-fvec : :f32vector))
  (let* ((z     (jepa-world-project-latent rt query-fvec))
         (lanes (jepa-world-compute-universal-fwht-lanes z))
         (p-ep  (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
         (d-ep  (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt))))
    (let-values (((hit? act wakes)
                  (l0-morphism-tlb-lookup-and-run
                    (jepa-world-runtime-morphism-tlb rt)
                    capsule-id lanes p-ep d-ep #f)))
      (when hit? (jepa-record-telemetry! 2 1))
      (values hit? act wakes))))
