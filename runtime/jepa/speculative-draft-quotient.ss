;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/speculative-draft-quotient
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Fail-Closed JEPA Speculative Draft Tail Pruning & Multi-Branch Speculative
;;; Draft Quotient Coalescer (`< 400` LOC):
;;;   - Scores candidate multi-token draft trajectories (`MTP` / `Lineage` / `T=1`)
;;;     against `Runtime.Jepa`'s cone-isolated world predictor (`jepa-world-predict-next-latent`).
;;;   - Prunes off-manifold draft suffixes (`energy > prune-ceiling`) ONLY when
;;;     certified outside logical/syntactic discontinuity cliffs (`2 * L_Phi <= margin`
;;;     and not grammar-forced), saving wasted target verification rows.
;;;   - Coalesces lexically divergent draft branches whose post-anchor latent states
;;;     map into the same `Runtime.Jepa` equivalence ball with identical `:gerbil-ascent`
;;;     causal support, grammar tag, and `(plasticity-epoch, dred-epoch)` fences.
;;;   - Dispatches exact `0-ULP` target verification once per quotient leader (`U <= K`),
;;;     guaranteeing `0` acceptance-distribution drift.
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/JepaSpeculativeCascadeAndCrystalFederationLaw.lean`
;;; Strictly `< 400` LOC; depends ONLY downward on `std/*` and sibling `runtime/jepa/*`
;;; (`JEPA_SIBLING_RUNTIME_IMPORTS = 0`, ZERO C/FFI, ZERO raw OS mutexes).

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/joint-embedding-world
        :tao3k/kontinuum/std/contracts/jepa-speculative-federation
        (only-in :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
                 si-plasticity-bank-epoch)
        (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        :tao3k/kontinuum/std/telemetry/objects
        "./types.ss"
        "./quotient-manifold.ss"
        "./duplex-provenance.ss"
        "./action-rollout-planner.ss")

(export
  JepaSpeculativeCascadeProto.
  JepaSpeculativeTelemetryCollector.
  jepa-speculative-metrics
  reset-jepa-speculative-metrics!
  jepa-score-speculative-draft-trajectory
  jepa-coalesce-speculative-draft-branches!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (JepaSpeculativeCascadeProto. self [JepaSpeculativeCascadeContractMixin.])
  feature-name:                     'runtime-jepa-speculative-draft-quotient-cascade
  implementation-name:              'fail-closed-jepa-draft-tail-pruning-and-branch-quotient
  zero-ulp-exact?:                  #t
  draft-prune-energy-floor-milli:   90
  draft-prune-energy-ceiling-milli: 140
  max-speculative-draft-window:     15
  require-exact-target-verify?:     #t
  cross-silicon-two-eps-hw-milli:   16)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype JepaSpeculativeCascadeProto.)) _ctx)
      (qualifier (contract-and))
      (jepa-speculative-cascade-contract-valid? m))
    (.defmethod (engine-capabilities (m (prototype JepaSpeculativeCascadeProto.)))
      (qualifier (policy-append))
      '(runtime-jepa-speculative-draft-quotient-engine))))

(force-object JepaSpeculativeCascadeProto.)

(def +jepa-spec-tel-slots+
  '((draft-branches-evaluated . 0)
    (off-manifold-tails-pruned . 1)
    (pruned-verify-rows-saved . 2)
    (quotient-coalesced-followers . 3)
    (coalesced-verify-rows-saved . 4)
    (cliff-exact-verifications . 5)
    (taint-pruned-branches . 6)
    (leader-target-verify-waves . 7)))

(def %jepa-spec-still-sink
  (make-still-telemetry-sink
    8 '(jepa-spec-branches
        jepa-spec-tails-pruned
        jepa-spec-pruned-rows-saved
        jepa-spec-coalesced-followers
        jepa-spec-coalesced-rows-saved
        jepa-spec-cliff-exact
        jepa-spec-taint-pruned
        jepa-spec-leader-waves)))

(.def (JepaSpeculativeTelemetryCollector. self)
  sink: %jepa-spec-still-sink
  slot-count: 8)
(force-object JepaSpeculativeTelemetryCollector.)

(def (%spec-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! %jepa-spec-still-sink slot delta))
  (void))

(def (%spec-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %jepa-spec-still-sink slot)))
    s))

(def (reset-jepa-speculative-metrics!) => :void
  (telemetry-sink-reset! %jepa-spec-still-sink)
  (void))

(def (jepa-speculative-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%spec-tel-ref (cdr kv)))) +jepa-spec-tel-slots+))

(def (%step-clause-bad-prov? (rt : jepa-world-runtime) (cid : :fixnum)) => :boolean
  (let ((peng (jepa-world-runtime-provenance-engine rt)))
    (if (and (jepa-ascent-provenance-engine? peng) (fx> cid 0))
      (or (jepa-ascent-clause-unendorsed-tainted? peng cid)
          (jepa-ascent-clause-dred-retracted? peng cid))
      #f)))

;; ── 1. Fail-Closed Multi-Step Speculative Draft Trajectory Scorer & Pruner ───

(def (jepa-score-speculative-draft-trajectory
       (rt : jepa-world-runtime)
       (branch : jepa-draft-branch-spec)
       prune-ceiling-milli: (prune-ceil-opt #f)
       proto:               (proto JepaSpeculativeCascadeProto.))
  => jepa-draft-trajectory-verdict
  (using (b branch :- jepa-draft-branch-spec)
    (let* ((rt-proto   (jepa-world-runtime-proto rt))
           (lip-step   (fxmax 1 (:- (.@ rt-proto lipschitz-error-bound-milli) :fixnum)))
           (tau-cert   (:- (.@ rt-proto tau-cert-mnats-ceiling) :fixnum))
           (max-win    (:- (.@ proto max-speculative-draft-window) :fixnum))
           (prune-ceil (if (fixnum? prune-ceil-opt)
                         (:- prune-ceil-opt :fixnum)
                         (:- (.@ proto draft-prune-energy-ceiling-milli) :fixnum)))
           (z-anchor   (jepa-world-project-latent
                         rt b.anchor-latent-fvec plasticity-cone: b.plasticity-cone))
           (raw-len    (fxmin max-win (length b.draft-steps))))
      (%spec-tel! 0 1)
      (let lp ((steps b.draft-steps)
               (idx 0)
               (z-cur z-anchor)
               (cum-lip 0)
               (cum-risk 0)
               (peak-e 0)
               (any-cliff? #f)
               (surv-rev '()))
        (if (or (fx>= idx raw-len) (null? steps))
          (make-jepa-draft-trajectory-verdict
            b.branch-id raw-len idx 0
            (if any-cliff? 'cliff-exact-full-prefix 'manifold-certified-full-prefix)
            any-cliff? #f peak-e cum-lip cum-risk (reverse surv-rev) z-anchor)
          (using (st (:- (car steps) jepa-draft-step-probe) :- jepa-draft-step-probe)
            (let* ((z-pred   (jepa-world-predict-next-latent
                               rt z-cur st.transition-code plasticity-cone: b.plasticity-cone))
                   (z-draft  (jepa-world-project-latent
                               rt st.draft-latent-fvec plasticity-cone: b.plasticity-cone))
                   (edist    (jepa-world-energy-distance-milli rt z-pred z-draft))
                   (next-lip (fx+ cum-lip lip-step))
                   (next-rsk (fx+ cum-risk (fxmax 0 st.step-risk-mnats)))
                   (bad-p?   (%step-clause-bad-prov? rt st.clause-id))
                   (cliff?   (jepa-speculative-near-discontinuity-cliff?
                               st.hard-grammar-forced? next-lip st.logit-margin-milli))
                   (prune?   (jepa-speculative-draft-step-off-manifold-prune?
                               edist prune-ceil st.hard-grammar-forced?
                               next-lip st.logit-margin-milli
                               next-rsk tau-cert bad-p?))
                   (peak1    (fxmax peak-e edist)))
              (when cliff? (%spec-tel! 5 1) (jepa-record-telemetry! 4 1))
              (if prune?
                (let ((pruned-n (fx- raw-len idx))
                      (taint-r? (or bad-p? (fx> next-rsk tau-cert))))
                  (when (fx> pruned-n 0)
                    (%spec-tel! 1 1)
                    (%spec-tel! 2 pruned-n))
                  (when taint-r?
                    (%spec-tel! 6 1)
                    (when bad-p? (jepa-record-telemetry! 13 1)))
                  (make-jepa-draft-trajectory-verdict
                    b.branch-id raw-len idx pruned-n
                    (if taint-r? 'taint-or-risk-pruned 'off-manifold-tail-pruned)
                    any-cliff? taint-r? peak1 next-lip next-rsk (reverse surv-rev) z-anchor))
                (lp (cdr steps) (fx+ idx 1) z-draft next-lip next-rsk peak1
                    (or any-cliff? cliff?)
                    (cons st.draft-token-id surv-rev))))))))))

;; ── 2. Deterministic Multi-Branch Speculative Draft Quotient Coalescer ───────

(defstruct %draft-quotient-leader
  ((branch           : jepa-draft-branch-spec)
   (verdict          : jepa-draft-trajectory-verdict)
   (anchor-latent    : :f32vector)
   (causal-mask      : :integer)
   (grammar-tag      : :integer)
   (surviving-tokens : :list)
   (leader-result    : :t))
  final: #t)

(def (%match-draft-quotient-leader
       (rt : jepa-world-runtime)
       (leaders : :list)
       (z-anc : :f32vector)
       (cmask : :integer)
       (gtag : :integer)
       (surv-toks : :list)
       (q-rad : :fixnum)
       (p-ep : :fixnum)
       (d-ep : :fixnum))
  (let lp ((xs leaders))
    (if (null? xs)
      #f
      (using (ld (:- (car xs) %draft-quotient-leader) :- %draft-quotient-leader)
        (let ((dist (jepa-world-energy-distance-milli rt z-anc ld.anchor-latent)))
          (if (and (= gtag ld.grammar-tag)
                   (fx= (length surv-toks) (length ld.surviving-tokens))
                   (continuation-quotient-coalesce-admissible?
                     dist q-rad cmask ld.causal-mask p-ep p-ep d-ep d-ep))
            ld
            (lp (cdr xs))))))))

;; `verify-leader-fn` has signature `(lambda (branch-spec trajectory-verdict) => target-outcome)`
;; and runs exact `0-ULP` target verification once per quotient equivalence class (`U <= K`).
(def (jepa-coalesce-speculative-draft-branches!
       (rt : jepa-world-runtime)
       (branches : :list)
       (verify-leader-fn : :procedure)
       prune-ceiling-milli: (prune-ceil-opt #f)
       proto:               (proto JepaSpeculativeCascadeProto.))
  => jepa-speculative-cascade-receipt
  (let* ((rt-proto (jepa-world-runtime-proto rt))
         (q-rad    (:- (.@ rt-proto quotient-energy-radius-milli) :fixnum))
         (p-ep     (si-plasticity-bank-epoch (jepa-world-runtime-plasticity-bank rt)))
         (d-ep     (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt)))
         (verdicts (map (lambda (b)
                          (jepa-score-speculative-draft-trajectory
                            rt (:- b jepa-draft-branch-spec)
                            prune-ceiling-milli: prune-ceil-opt proto: proto))
                        branches)))
    (let lp ((bs branches)
             (vs verdicts)
             (leaders-rev '())
             (outcomes-rev '())
             (blind-rows 0)
             (jepa-rows 0)
             (pruned-rows 0)
             (coal-foll 0)
             (coal-rows 0)
             (cliff-cnt 0)
             (taint-cnt 0))
      (if (or (null? bs) (null? vs))
        (let* ((raw-k  (length branches))
               (lead-u (length leaders-rev))
               (gain   (exact->inexact
                         (.call rt-proto shannon-compression-gain
                                (fxmax 1 blind-rows) (fxmax 1 jepa-rows)))))
          (when (fx> coal-foll 0)
            (%spec-tel! 3 coal-foll)
            (%spec-tel! 4 coal-rows)
            (jepa-record-telemetry! 0 coal-foll)
            (jepa-record-telemetry! 1 coal-foll))
          (when (fx> lead-u 0) (%spec-tel! 7 lead-u))
          (make-jepa-speculative-cascade-receipt
            (reverse outcomes-rev) verdicts raw-k lead-u coal-foll
            blind-rows jepa-rows pruned-rows coal-rows
            cliff-cnt taint-cnt gain))
        (using ((b (:- (car bs) jepa-draft-branch-spec) :- jepa-draft-branch-spec)
                (v (:- (car vs) jepa-draft-trajectory-verdict) :- jepa-draft-trajectory-verdict))
          (let* ((b-rows (fx+ 1 v.raw-draft-len))
                 (s-rows (fx+ 1 v.surviving-draft-len))
                 (hit-ld (%match-draft-quotient-leader
                           rt (reverse leaders-rev) v.quotient-anchor-latent
                           b.causal-support-mask b.grammar-tag v.surviving-tokens
                           q-rad p-ep d-ep)))
            (if hit-ld
              (using (ld (:- hit-ld %draft-quotient-leader) :- %draft-quotient-leader)
                (lp (cdr bs) (cdr vs) leaders-rev
                    (cons (cons b.branch-id ld.leader-result) outcomes-rev)
                    (fx+ blind-rows b-rows)
                    jepa-rows
                    (fx+ pruned-rows v.pruned-tail-tokens)
                    (fx+ coal-foll 1)
                    (fx+ coal-rows s-rows)
                    (fx+ cliff-cnt (if v.cliff-exact-verify? 1 0))
                    (fx+ taint-cnt (if v.taint-or-risk-pruned? 1 0))))
              (let* ((res (verify-leader-fn b v))
                     (nld (make-%draft-quotient-leader
                            b v v.quotient-anchor-latent b.causal-support-mask
                            b.grammar-tag v.surviving-tokens res)))
                (lp (cdr bs) (cdr vs)
                    (cons nld leaders-rev)
                    (cons (cons b.branch-id res) outcomes-rev)
                    (fx+ blind-rows b-rows)
                    (fx+ jepa-rows s-rows)
                    (fx+ pruned-rows v.pruned-tail-tokens)
                    coal-foll coal-rows
                    (fx+ cliff-cnt (if v.cliff-exact-verify? 1 0))
                    (fx+ taint-cnt (if v.taint-or-risk-pruned? 1 0)))))))))))
