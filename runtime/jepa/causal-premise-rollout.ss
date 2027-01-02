;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/causal-premise-rollout
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Neuro-Algebraic Closed-World Premise-Gated Causal-Monoid JEPA Rollout Planner
;;; and Contrastive `(Failure, Success)` `SI-Plasticity` Cone World Adaptation
;;; (`< 400` LOC, `JEPA_SIBLING_RUNTIME_IMPORTS = 0`, zero C/FFI, zero OS mutexes).
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/JepaCausalMonoidAndPyramidalLandmarkLaw.lean`

(import (only-in :clan/poo/object .def .@ force-object object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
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
                 si-plasticity-stage-update!)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        :tao3k/kontinuum/std/telemetry/objects
        "./world-contracts.ss"
        "./speculative-causal-contracts.ss"
        "./types.ss"
        "./quotient-manifold.ss"
        "./duplex-provenance.ss"
        "./action-rollout-planner.ss")

(export
  JepaCausalPyramidalMemoryProto.
  jepa-record-causal-pyramidal-telemetry!
  jepa-causal-pyramidal-metrics
  reset-jepa-causal-pyramidal-metrics!
  jepa-plan-causal-premise-gated-actions!
  jepa-adapt-contrastive-causal-cone!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (JepaCausalPyramidalMemoryProto. self [JepaCausalPyramidalMemoryContractMixin.])
  feature-name:                    'runtime-jepa-causal-monoid-and-pyramidal-landmark-memory
  implementation-name:             'premise-gated-causal-jepa-and-fwht-box-pyramidal-dred
  zero-ulp-exact?:                 #t
  fwht-landmark-radius-floor:      48
  fwht-landmark-radius-ceiling:    2048
  pyramidal-branching-factor:      4
  pyramidal-zero-fold-bpe-ceiling: 640
  forbid-spurious-unknown?:        #t
  atomic-agm-dred-fenced?:         #t)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype JepaCausalPyramidalMemoryProto.)) _ctx)
      (qualifier (contract-and))
      (jepa-causal-pyramidal-memory-contract-valid? m))
    (.defmethod (engine-capabilities (m (prototype JepaCausalPyramidalMemoryProto.)))
      (qualifier (policy-append))
      '(runtime-jepa-causal-pyramidal-world-memory-engine))))

(force-object JepaCausalPyramidalMemoryProto.)

(def +jepa-cpm-tel-slots+
  '((causal-plans-evaluated . 0) (premise-refuted-prunes . 1)
    (insufficient-scope-probes . 2) (taint-blocked-plans . 3)
    (contrastive-cone-updates . 4) (pyramidal-route-queries . 5)
    (pyramidal-subtrees-pruned . 6) (zombie-dred-filtered . 7)))

(def %jepa-cpm-still-sink
  (make-still-telemetry-sink
    8 '(jcpm-plans jcpm-refuted jcpm-insuff-scope jcpm-taint-blocked
        jcpm-contrastive-updates jcpm-pyr-queries jcpm-pyr-pruned jcpm-zombie-filtered)))

(def (jepa-record-causal-pyramidal-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %jepa-cpm-still-sink slot delta))
  (void))

(def (%cpm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %jepa-cpm-still-sink slot))) s))

(def (reset-jepa-causal-pyramidal-metrics!) => :void
  (telemetry-sink-reset! %jepa-cpm-still-sink) (void))

(def (jepa-causal-pyramidal-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%cpm-tel-ref (cdr kv)))) +jepa-cpm-tel-slots+))

(def (%clause-bad-prov? (rt : jepa-world-runtime) (cid : :fixnum)) => :boolean
  (let ((peng (jepa-world-runtime-provenance-engine rt)))
    (and (jepa-ascent-provenance-engine? peng) (fx> cid 0)
         (or (jepa-ascent-clause-unendorsed-tainted? peng cid)
             (jepa-ascent-clause-dred-retracted? peng cid)))))

;; ── 1. Closed-World Premise-Gated Causal-Monoid JEPA Rollout Planner ─────────

(def (jepa-plan-causal-premise-gated-actions!
       (rt : jepa-world-runtime)
       (initial-fvec : :f32vector)
       (goal-fvec : :f32vector)
       (causal-plans : :list))
  => jepa-causal-rollout-receipt
  (let* ((rt-proto (jepa-world-runtime-proto rt))
         (q-rad    (:- (.@ rt-proto quotient-energy-radius-milli) :fixnum))
         (tau-cert (:- (.@ rt-proto tau-cert-mnats-ceiling) :fixnum))
         (p-ep     (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
         (d-ep     (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt)))
         (z0       (jepa-world-project-latent rt initial-fvec))
         (z-goal   (jepa-world-project-latent rt goal-fvec))
         (open-ev  0) (exec-ev 0) (refuted-n 0) (insuff-n 0) (taint-n 0)
         (leaders  '()) (verdicts-rev '())
         (best-id  #f) (best-v #f) (best-dist 100000000))
    (for-each
      (lambda (pl)
        (using (p (:- pl jepa-causal-plan-spec) :- jepa-causal-plan-spec)
          (jepa-record-causal-pyramidal-telemetry! 0 1)
          (set! open-ev (fx+ open-ev (length p.causal-steps)))
          (let lp ((steps p.causal-steps) (z-cur z0) (done 0)
                   (slo 0) (shi 0) (rsk 0))
            (if (null? steps)
              (let* ((q-hit (let qlp ((ls leaders))
                              (cond
                                ((null? ls) #f)
                                ((let* ((ld (car ls))
                                        (ed (jepa-world-energy-distance-milli rt z-cur (car ld))))
                                   (and (fx= slo (caddr ld)) (fx= shi (cadddr ld))
                                        (continuation-quotient-coalesce-admissible?
                                          ed q-rad p.causal-support-mask (cadr ld)
                                          p-ep p-ep d-ep d-ep)))
                                 (car ls))
                                (else (qlp (cdr ls))))))
                     (gdist (if q-hit
                              (car (cddddr q-hit))
                              (jepa-world-energy-distance-milli rt z-cur z-goal)))
                     (verd  (make-jepa-causal-plan-verdict
                              p.plan-id 'supported-execute #f done '()
                              slo shi gdist rsk z-cur)))
                (unless q-hit
                  (set! leaders (cons (list z-cur p.causal-support-mask slo shi gdist) leaders)))
                (set! verdicts-rev (cons verd verdicts-rev))
                (when (fx< gdist best-dist)
                  (set! best-dist gdist) (set! best-id p.plan-id) (set! best-v verd)))
              (using (st (:- (car steps) jepa-causal-step-spec) :- jepa-causal-step-spec)
                (let* ((rank   (if (object? st.action-proto)
                                 (:- (.@ st.action-proto side-effect-rank) :fixnum) 0))
                       (bad-p? (or (%clause-bad-prov? rt st.clause-id)
                                   (and (eq? st.driver-provenance 'untrusted-screen-or-web-payload)
                                        (not st.explicit-user-grant?) (fx> rank 0))
                                   (fx> (fx+ rsk (fxmax 0 st.step-risk-mnats)) tau-cert)))
                       (rv     (jepa-causal-closed-world-rollout-verdict
                                 st.scope-covered? (length st.missing-witnesses) bad-p?)))
                  (if (not (eq? rv 'supported-execute))
                    (let ((verd (make-jepa-causal-plan-verdict
                                  p.plan-id rv (jepa-causal-rollout-allows-unknown? rv)
                                  done st.missing-witnesses slo shi 999999 rsk z-cur)))
                      (cond ((eq? rv 'premise-refuted-prune)
                             (set! refuted-n (fx+ refuted-n 1))
                             (jepa-record-causal-pyramidal-telemetry! 1 1))
                            ((eq? rv 'insufficient-scope-probe)
                             (set! insuff-n (fx+ insuff-n 1))
                             (jepa-record-causal-pyramidal-telemetry! 2 1))
                            (else
                             (set! taint-n (fx+ taint-n 1))
                             (jepa-record-causal-pyramidal-telemetry! 3 1)))
                      (set! verdicts-rev (cons verd verdicts-rev)))
                    (let ((z-nxt (jepa-world-predict-next-latent
                                   rt z-cur st.action-code plasticity-cone: p.plasticity-cone)))
                      (set! exec-ev (fx+ exec-ev 1))
                      (lp (cdr steps) z-nxt (fx+ done 1)
                          (fxior slo st.delta-sig-lo) (fxior shi st.delta-sig-hi)
                          (fx+ rsk (fxmax 0 st.step-risk-mnats)))))))))))
      causal-plans)
    (let ((gain (if (fx> open-ev 0)
                  (fl/ (fixnum->flonum open-ev) (fixnum->flonum (fxmax 1 exec-ev)))
                  1.0)))
      (make-jepa-causal-rollout-receipt
        best-id best-v (reverse verdicts-rev) (length causal-plans)
        (length leaders) refuted-n insuff-n taint-n open-ev exec-ev gain))))

;; ── 2. Contrastive `(Failure, Success)` `SI-Plasticity` Cone Adaptation ──────

(def (jepa-adapt-contrastive-causal-cone!
       (rt : jepa-world-runtime)
       (cone : si-plasticity-cone)
       (current-fvec : :f32vector)
       (action-code : :fixnum)
       (observed-success-fvec : :f32vector)
       (observed-failure-fvec : :f32vector)
       attract-rate: (eta-pos : :flonum := 0.85)
       repel-rate:   (eta-neg : :flonum := 0.20)
       clause-id:    (clause-id : :fixnum := 0)
       step-delta-q: (step-delta-q : :fixnum := 4))
  => jepa-contrastive-plasticity-receipt
  (let* ((pbank    (jepa-world-runtime-plasticity-bank rt))
         (z-succ   (jepa-world-project-latent rt observed-success-fvec))
         (z-fail   (jepa-world-project-latent rt observed-failure-fvec))
         (z-pre    (jepa-world-predict-next-latent rt current-fvec action-code plasticity-cone: cone))
         (pre-serr (jepa-world-energy-distance-milli rt z-pre z-succ))
         (pre-fmar (jepa-world-energy-distance-milli rt z-pre z-fail))
         (bad-p?   (%clause-bad-prov? rt clause-id))
         (next-q   (quaternary-project-plasticity-trust-ball
                     (si-plasticity-cone-accumulated-q cone)
                     step-delta-q (si-plasticity-bank-trust-radius-q pbank)))
         (norm-sq  (fx* next-q next-q))
         (rad-sq   (si-plasticity-bank-trust-radius-sq pbank))
         (d        (si-plasticity-cone-dim cone)))
    (if (or bad-p? (not (si-plasticity-cone-active? cone))
            (not (fx= d (f32vector-length z-succ))) (fx> norm-sq rad-sq))
      (begin
        (when bad-p? (jepa-record-telemetry! 13 1))
        (make-jepa-contrastive-plasticity-receipt
          #f (if bad-p? 'blocked-ascent-taint 'rejected-trust-envelope)
          (si-plasticity-cone-cone-id cone) pre-serr pre-serr pre-fmar pre-fmar
          (si-plasticity-cone-accumulated-q cone) bad-p?))
      (let* ((r       (si-plasticity-cone-rank cone))
             (k0      (fxmodulo (fxand action-code #x7fff) r))
             (y-base  (jepa-world-base-transition-latent rt current-fvec action-code))
             (y-cur   (jepa-world-apply-plastic-residual rt y-base plasticity-cone: cone))
             (u-cur   (si-plasticity-cone-u-fvec cone))
             (v-cur   (si-plasticity-cone-v-fvec cone))
             (du      (make-f32vector (fx* d r) 0.0))
             (dv      (make-f32vector (fx* d r) 0.0))
             (ztgt    (let ((raw (make-f32vector d 0.0)))
                        (let tlp ((i 0))
                          (when (fx< i d)
                            (f32vector-set! raw i
                              (fl- (f32vector-ref z-succ i)
                                   (fl* (flmax 0.0 (flmin 0.45 eta-neg))
                                        (fl- (f32vector-ref z-fail i) (f32vector-ref z-succ i)))))
                            (tlp (fx+ i 1))))
                        (jepa-world-project-latent rt raw)))
             (ss      (let slp ((j 0) (acc 0.0))
                        (if (fx>= j d) acc
                            (let ((x (f32vector-ref y-base j)))
                              (slp (fx+ j 1) (fl+ acc (fl* x x)))))))
             (proj-k0 (let plp ((j 0) (acc 0.0))
                        (if (fx>= j d) acc
                            (plp (fx+ j 1) (fl+ acc (fl* (f32vector-ref v-cur (fx+ (fx* j r) k0))
                                                         (f32vector-ref y-base j)))))))
             (eff-lr  (flmax 0.10 (flmin 1.0 eta-pos))))
        (when (fl> ss 1.0e-9)
          (let vlp ((j 0))
            (when (fx< j d)
              (let ((off (fx+ (fx* j r) k0)))
                (f32vector-set! dv off (fl- (fl/ (f32vector-ref y-base j) ss) (f32vector-ref v-cur off)))
                (vlp (fx+ j 1)))))
          (let ulp ((i 0))
            (when (fx< i d)
              (let* ((off (fx+ (fx* i r) k0))
                     (yc  (f32vector-ref y-cur i))
                     (ynk (fl- yc (fl* (f32vector-ref u-cur off) proj-k0)))
                     (yt  (fl+ (fl* (fl- 1.0 eff-lr) yc) (fl* eff-lr (f32vector-ref ztgt i)))))
                (f32vector-set! du off (fl- (fl- yt ynk) (f32vector-ref u-cur off)))
                (ulp (fx+ i 1))))))
        (let* ((q-after   (si-plasticity-stage-update! pbank cone du dv step-delta-q))
               (z-post    (jepa-world-predict-next-latent rt current-fvec action-code plasticity-cone: cone))
               (post-serr (jepa-world-energy-distance-milli rt z-post z-succ))
               (post-fmar (jepa-world-energy-distance-milli rt z-post z-fail)))
          (jepa-record-causal-pyramidal-telemetry! 4 1)
          (make-jepa-contrastive-plasticity-receipt
            #t 'contrastive-adapted-in-cone (si-plasticity-cone-cone-id cone)
            pre-serr post-serr pre-fmar post-fmar q-after #f))))))
