;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/jepa-closed-loop-speculative-plasticity
;;; Module:    Runtime.Edvm (Direct Consumer of `Runtime.Jepa` & `Reasoning.TemporalCausality`)
;;;
;;; Closes the open-loop gap between Zero-Copy `EMUU-KV` Speculative Epistemic
;;; Trees, Closed-World Causal Premise Verification, Online Frobenius-Bounded
;;; `JEPA` Epistemic Plasticity, Beyond-SWA Pyramidal Landmark Promotion, and
;;; Atomic 4-Store AGM `DRed` Epoch Revocation (`< 400` LOC, zero C/FFI, zero
;;; OS mutexes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope
                 EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./manifold-state.ss"
        "./speculative-epistemic-tree.ss"
        "./online-jepa-epistemic-plasticity.ss")

(export
  EdvmClosedLoopSpeculativePlasticityProto.
  closed-loop-speculative-plasticity-metrics
  reset-closed-loop-speculative-plasticity-metrics!
  (struct-out closed-loop-speculative-branch)
  (struct-out closed-loop-speculative-turn-receipt)
  (struct-out atomic-dred-revocation-receipt)
  edvm-step-closed-loop-speculative-tree!
  edvm-retract-atomic-causal-epoch!
  edvm-recertify-closed-loop-speculative-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmClosedLoopSpeculativePlasticityProto. self
        [JepaClosedLoopEpochContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:           'edvm-closed-loop-speculative-plasticity-and-dred-epoch
  implementation-name:    'direct-premise-gated-spec-tree-online-jepa-and-4store-dred
  zero-ulp-exact?:        #t
  default-surprise-cap:   1.5
  proof-full-mask:        #b11111
  proof-closed-loop-touch: #b00100)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmClosedLoopSpeculativePlasticityProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (jepa-closed-loop-epoch-contract-valid? m)))
    (.defmethod (engine-capabilities (m (prototype EdvmClosedLoopSpeculativePlasticityProto.)))
      (qualifier (policy-append))
      '(closed-world-premise-prewave-speculative-branch-pruning
        zero-ulp-speculative-winner-online-jepa-calibration-feedback
        verified-subgoal-pyramidal-landmark-promotion
        atomic-four-store-agm-dred-epoch-revocation))))

(force-object EdvmClosedLoopSpeculativePlasticityProto.)

(def +clsp-tel-slots+
  '((closed-loop-waves . 0) (premise-refuted-branches-pruned . 1)
    (calibrated-surprise-pruned . 2) (online-feedback-calibrations . 3)
    (landmarks-promoted . 4) (atomic-dred-revocations . 5)
    (selective-policy-recerts . 6)))

(def %clsp-still-sink
  (make-still-telemetry-sink
    7 '(clsp-waves clsp-prem-pruned clsp-surp-pruned clsp-calibs
        clsp-landmarks clsp-dred-revokes clsp-recerts)))

(def (%clsp-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 7) (fx> delta 0))
    (telemetry-sink-record-slot! %clsp-still-sink slot delta))
  (void))

(def (%clsp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %clsp-still-sink slot))) s))

(def (reset-closed-loop-speculative-plasticity-metrics!) => :void
  (telemetry-sink-reset! %clsp-still-sink) (void))

(def (closed-loop-speculative-plasticity-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%clsp-tel-ref (cdr kv)))) +clsp-tel-slots+))

(defstruct closed-loop-speculative-branch
  ((tree-node           : speculative-tree-node)
   (scope-atoms         : :list)
   (required-predicates : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#closed-loop-speculative-branch)

(defstruct closed-loop-speculative-turn-receipt
  ((tree-receipt                : speculative-epistemic-tree-receipt)
   (premise-refuted-pruned      : :fixnum)
   (calibrated-surprise-pruned  : :fixnum)
   (calibration-receipt         : :t)
   (pre-calib-mse               : :flonum)
   (post-calib-mse              : :flonum)
   (mse-drop-pct                : :flonum)
   (updated-pyramid             : :t)
   (landmark-interned?          : :boolean)
   (shannon-closed-loop-gain    : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#closed-loop-speculative-turn-receipt)

(defstruct atomic-dred-revocation-receipt
  ((culprit-clause-id           : :fixnum)
   (new-dred-epoch              : :fixnum)
   (ascent-retracted?           : :boolean)
   (updated-pyramid             : :t)
   (calibrator-excised-obs      : :fixnum)
   (calibrator-post-digest-u64  : :integer)
   (stale-workers-flagged       : :fixnum)
   (remaining-zombies           : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#atomic-dred-revocation-receipt)

(def (%branch-premise-refuted?
       (br : closed-loop-speculative-branch) (covered : :list) (observed : :list)) => :boolean
  (using (b br :- closed-loop-speculative-branch)
    (if (null? b.required-predicates)
      #f
      (let ((rcpt (epistemic-verify-closed-world-premise
                    b.scope-atoms b.required-predicates covered observed)))
        (eq? (closed-world-premise-receipt-verdict rcpt) 'premise-refuted)))))

(def (%fvec-mse (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (s 0.0))
      (if (fx>= i n) (fl/ s (exact->inexact (fxmax 1 n)))
        (let ((d (fl- (f32vector-ref a i) (f32vector-ref b i))))
          (lp (fx+ i 1) (fl+ s (fl* d d))))))))

(def (edvm-step-closed-loop-speculative-tree!
       m (base-seq : emmu-seq) (base-pos : :fixnum)
       (branches : :list)
       (jrt : jepa-world-runtime)
       (calibrator : online-jepa-epistemic-calibrator)
       (fence : jepa-causal-epoch-fence)
       covered-scopes:       (covered : :list := '())
       observed-predicates:  (observed : :list := '())
       initial-latent:       (z-in-opt #f)
       goal-latent:          (z-goal-opt #f)
       landmark-pyramid:     (pyr-opt #f)
       landmark-id:          (lm-id : :string := "cl-verified-subgoal")
       win-clause-id:        (win-cid : :fixnum := 0)
       win-action-code:      (win-act : :fixnum := 1)
       surprise-cap:         (scap-opt #f)
       exact-0ulp?:          (exact-0ulp? #t)
       smp-workers:          (smp-w : :fixnum := 1)
       session-arena:        (arena-opt #f)
       proto:                (proto EdvmClosedLoopSpeculativePlasticityProto.))
  => closed-loop-speculative-turn-receipt
  (%clsp-tel! 0 1)
  (let* ((scap       (flmax 1e-4 (or scap-opt (:- (.@ proto default-surprise-cap) :flonum))))
         (hdim       (model-hidden-dim m))
         (z-in       (if (f32vector? z-in-opt) z-in-opt
                       (let ((hb (make-f32vector hdim 0.0)))
                         (when (pair? branches)
                           (forward-row-embed!
                             m (speculative-tree-node-draft-token
                                 (closed-loop-speculative-branch-tree-node (car branches)))
                             hb))
                         (jepa-world-project-latent jrt hb))))
         (old->new   (make-hash-table-eq))
         (prem-pruned 0)
         (surp-pruned 0)
         (surv-nodes '())
         (next-idx   0))
    ;; 1. Pre-Superwave Closed-World Premise, Epoch-Fence & Calibrated-JEPA Pruning
    (for-each
      (lambda (br-raw)
        (let* ((br  (:- br-raw closed-loop-speculative-branch))
               (nd  (closed-loop-speculative-branch-tree-node br))
               (oid (speculative-tree-node-node-id nd))
               (pid (speculative-tree-node-parent-id nd))
               (cid (speculative-tree-node-clause-id nd))
               (root? (fx< pid 0))
               (par-new (if root? -1 (hash-ref old->new pid -2)))
               (fenced? (and (fx> cid 0) (jepa-epoch-fence-clause-retracted? fence cid)))
               (prem-bad? (%branch-premise-refuted? br covered observed)))
          (cond
            ((and (not root?) (fx< par-new 0))
             ;; Parent was pruned; cascade-prune descendant at 0 GPU rows
             (set! prem-pruned (fx+ prem-pruned 1)))
            ((and (not root?) (or fenced? prem-bad?))
             (set! prem-pruned (fx+ prem-pruned 1)))
            ((and (not root?) (f32vector? z-goal-opt)
                  (let* ((pred (edvm-online-jepa-predict-next-latent
                                 calibrator z-in (speculative-tree-node-action-code nd)))
                         (err  (%fvec-mse pred z-goal-opt)))
                    (fl> err scap)))
             (set! surp-pruned (fx+ surp-pruned 1)))
            (else
             (hash-put! old->new oid next-idx)
             (set! surv-nodes
               (cons (make-speculative-tree-node
                       next-idx par-new
                       (speculative-tree-node-draft-token nd)
                       (speculative-tree-node-action-code nd)
                       cid
                       (speculative-tree-node-step-risk-mnats nd)
                       (speculative-tree-node-grammar-mask nd))
                     surv-nodes))
             (set! next-idx (fx+ next-idx 1))))))
      branches)
    (%clsp-tel! 1 prem-pruned)
    (%clsp-tel! 2 surp-pruned)
    ;; 2. Exact `0-ULP` Single-Superwave Speculative Epistemic Tree Verification
    (let* ((dense-nodes (reverse surv-nodes))
           (tree-rcpt   (edvm-verify-speculative-epistemic-tree!
                          m base-seq base-pos dense-nodes
                          jepa-runtime: jrt initial-latent: z-in goal-latent: z-goal-opt
                          exact-0ulp?: exact-0ulp? smp-workers: smp-w
                          session-arena: arena-opt))
           (acc-toks    (speculative-epistemic-tree-receipt-accepted-tokens tree-rcpt))
           (win-tok     (if (pair? acc-toks) (car (reverse acc-toks)) 0))
           (win-emb     (make-f32vector hdim 0.0)))
      ;; 3. Closed-Loop Deep-Spine Ground-Truth -> Online Frobenius-Bounded JEPA Calibration
      (forward-row-embed! m win-tok win-emb)
      (let* ((z-win    (jepa-world-project-latent jrt win-emb))
             (pre-m    (edvm-online-jepa-prediction-mse calibrator z-in win-act z-win))
             (n-cal    (fxmin 2 (fxmax 1 (length acc-toks))))
             (cal-rcpt (let clp ((step 0) (last-r #f))
                         (if (fx>= step n-cal)
                           last-r
                           (let ((r (edvm-online-jepa-observe-transition!
                                      calibrator z-in win-act z-win
                                      clause-id: win-cid verified-deep-spine?: #t
                                      seq-manifold: (seq-edvm-manifold base-seq))))
                             (if (online-jepa-calibration-receipt-admitted? r)
                               (clp (fx+ step 1) r)
                               r)))))
             (admit?   (online-jepa-calibration-receipt-admitted? cal-rcpt))
             (post-m   (online-jepa-calibration-receipt-post-update-mse cal-rcpt))
             (drop-pct (if (fl> pre-m 1e-12)
                         (fl* 100.0 (fl/ (fl- pre-m post-m) pre-m))
                         0.0)))
        (when admit? (%clsp-tel! 3 1))
        ;; 4. Promote Verified Subgoal into Beyond-SWA `JEPA` Pyramidal Landmark Tree
        (let* ((intern? (and admit? (fx> (length acc-toks) 0)))
               (new-pyr (if (not intern?)
                          pyr-opt
                          (let ((lm (jepa-make-subgoal-landmark
                                      jrt lm-id z-win clause-id: win-cid payload: acc-toks)))
                            (%clsp-tel! 4 1)
                            (if (jepa-landmark-pyramid? pyr-opt)
                              (jepa-landmark-pyramid-append pyr-opt lm)
                              (jepa-landmark-pyramid-build jrt (list lm))))))
               (cand-n  (fxmax 1 (length branches)))
               (surv-n  (fxmax 1 (length dense-nodes)))
               (base-g  (speculative-epistemic-tree-receipt-shannon-tree-gain tree-rcpt))
               (cl-gain (fl* base-g (fl/ (exact->inexact cand-n) (exact->inexact surv-n)))))
          (make-closed-loop-speculative-turn-receipt
            tree-rcpt prem-pruned surp-pruned cal-rcpt pre-m post-m drop-pct
            new-pyr intern? cl-gain))))))

;; ── Atomic 4-Store AGM `DRed` Causal Epoch Revocation ────────────────────────

(def (edvm-retract-atomic-causal-epoch!
       (culprit-clause-id : :fixnum)
       (jrt : jepa-world-runtime)
       (fence : jepa-causal-epoch-fence)
       (calibrator : online-jepa-epistemic-calibrator)
       landmark-pyramid: (pyr-opt #f)
       ascent-fact-key:  (fact-key #f)
       seq-manifold:     (mf-opt #f)
       worker-states:    (workers : :list := '()))
  => atomic-dred-revocation-receipt
  (%clsp-tel! 5 1)
  (let* ((new-ep   (jepa-epoch-fence-advance-retraction! fence culprit-clause-id))
         (peng     (jepa-world-runtime-provenance-engine jrt))
         (asc-ok?  (if (and (jepa-ascent-provenance-engine? peng) fact-key)
                     (begin (jepa-ascent-retract-fact! peng fact-key) #t)
                     #f))
         (new-pyr  (if (jepa-landmark-pyramid? pyr-opt)
                     (jepa-landmark-pyramid-tombstone pyr-opt culprit-clause-id bump-dred-epoch?: #f)
                     pyr-opt))
         (excised  (edvm-online-jepa-retract-clause-dred!
                     calibrator culprit-clause-id seq-manifold: mf-opt))
         (post-dig (edvm-online-jepa-adapter-digest-u64 calibrator))
         (stale-w  0)
         (zombies  0))
    (for-each
      (lambda (ws-raw)
        (let ((ws (:- ws-raw jepa-worker-epistemic-state)))
          (if (jepa-epoch-fence-worker-fresh? fence ws)
            ;; Verify fresh worker does not carry culprit clause
            (when (memv culprit-clause-id (jepa-worker-epistemic-state-active-clause-ids ws))
              (set! zombies (fx+ zombies 1)))
            (set! stale-w (fx+ stale-w 1)))))
      workers)
    (make-atomic-dred-revocation-receipt
      culprit-clause-id new-ep asc-ok? new-pyr excised post-dig stale-w zombies)))

(def (edvm-recertify-closed-loop-speculative-policy!
       (obl-table-5 : :t)
       (new-landmark-radius-milli : :fixnum)
       (proto EdvmClosedLoopSpeculativePlasticityProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-closed-loop-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx> new-landmark-radius-milli 0) (fx<= new-landmark-radius-milli 2000)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%clsp-tel! 6 1))
    (values ok? pend-m cert)))
