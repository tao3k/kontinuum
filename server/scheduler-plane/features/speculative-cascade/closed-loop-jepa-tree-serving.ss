;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/closed-loop-jepa-tree-serving
;;; Plane:     Server.SpeculativePlane (Direct Unidirectional Consumer of
;;;            `Runtime.Edvm`, `Runtime.Jepa`, and `Router.weave-fabric`)
;;;
;;; Live Single-Superwave Hoisted-Batch SMP Speculative Epistemic Tree Serving,
;;; `WEAVE` Epoch-Fenced Cluster Admission, Online `SI-Plasticity` Calibration,
;;; Atomic 4-Store AGM `DRed` Epoch Revocation, and `1/5` `LeanPoo.FFI`
;;; Selective Recertification (`< 400` LOC, zero C/FFI, zero OS mutexes).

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
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
        :tao3k/kontinuum/runtime/edvm/jepa-closed-loop-speculative-plasticity
        :tao3k/kontinuum/router/weave-fabric/types
        :tao3k/kontinuum/router/weave-fabric/jepa-epistemic-affinity)

(export
  SpecPlaneClosedLoopJepaServingProto.
  default-spec-plane-closed-loop-telemetry-sink
  spec-plane-closed-loop-jepa-metrics
  reset-spec-plane-closed-loop-jepa-metrics!
  (struct-out spec-plane-closed-loop-receipt)
  spec-plane-serve-closed-loop-jepa-tree!
  spec-plane-retract-session-causal-epoch!
  spec-plane-recertify-closed-loop-serving-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (SpecPlaneClosedLoopJepaServingProto. self
        [JepaClosedLoopEpochContractMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                'server-spec-plane-hoisted-closed-loop-jepa-tree
  implementation-name:         'direct-weave-epoch-fenced-single-superwave-smp-tree-serving
  zero-ulp-exact?:             #t
  default-smp-workers:         4
  default-hoisted-tile-cap:    8
  proof-full-mask:             #b11111
  proof-hoisted-serving-touch: #b01000)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype SpecPlaneClosedLoopJepaServingProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (jepa-closed-loop-epoch-contract-valid? m)
           (fx>= (:- (.@ m default-smp-workers) :fixnum) 1)
           (fx>= (:- (.@ m default-hoisted-tile-cap) :fixnum) 2)))
    (.defmethod (engine-capabilities (m (prototype SpecPlaneClosedLoopJepaServingProto.)))
      (qualifier (policy-append))
      '(weave-epoch-fenced-cluster-admission
        single-superwave-hoisted-batch-smp-speculative-tree
        closed-loop-online-jepa-calibration-and-landmark-promotion
        atomic-four-store-agm-dred-epoch-revocation))))

(force-object SpecPlaneClosedLoopJepaServingProto.)

(def +spcl-tel-slots+
  '((turns-served . 0)
    (premise-short-circuits . 1)
    (epoch-or-tenant-rejects . 2)
    (superwaves-executed . 3)
    (accepted-tokens-total . 4)
    (zero-ulp-audits-passed . 5)
    (atomic-dred-retractions . 6)
    (selective-policy-recerts . 7)))

(def default-spec-plane-closed-loop-telemetry-sink
  (make-still-telemetry-sink
    8 '(spcl-turns spcl-prem-sc spcl-ep-rej spcl-superwaves
        spcl-acc-toks spcl-0ulp-ok spcl-dred-ret spcl-recerts)))

(def (%spcl-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-spec-plane-closed-loop-telemetry-sink slot delta))
  (void))

(def (%spcl-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-spec-plane-closed-loop-telemetry-sink slot)))
    s))

(def (reset-spec-plane-closed-loop-jepa-metrics!) => :void
  (telemetry-sink-reset! default-spec-plane-closed-loop-telemetry-sink)
  (void))

(def (spec-plane-closed-loop-jepa-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%spcl-tel-ref (cdr kv)))) +spcl-tel-slots+))

(defstruct spec-plane-closed-loop-receipt
  ((admitted?              : :boolean)
   (short-circuited?       : :boolean)
   (selected-worker-id     : :symbol)
   (transport-sort         : :symbol)
   (route-decision         : weave-jepa-route-decision)
   (turn-receipt           : :t)
   (accepted-tokens        : :list)
   (accepted-logits-fnv64  : :list)
   (zero-ulp-verified?     : :boolean)
   (gpu-wakes              : :fixnum)
   (physical-dram-bytes    : :integer)
   (saved-dram-bytes       : :integer)
   (shannon-compound-gain  : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade#spec-plane-closed-loop-receipt)

(def (%verify-tree-0ulp-serial! model (ref-seq : emmu-seq) (base-pos : :fixnum)
                                (root-tok : :fixnum) (acc-toks : :list) (acc-fnvs : :list))
  => :boolean
  (let ((nl (model-n-layers model)))
    (let lp ((toks acc-toks) (fnvs acc-fnvs) (pos base-pos) (in-tok root-tok))
      (cond
        ((null? toks) #t)
        ((null? fnvs) #f)
        (else
         (let-values (((r-nt _lg r-fnv)
                       (forward-row-step! model ref-seq pos in-tok #f #t 0 nl #f)))
           (if (and (fx= r-nt (:- (car toks) :fixnum))
                    (= r-fnv (:- (car fnvs) :integer)))
             (lp (cdr toks) (cdr fnvs) (fx+ pos 1) r-nt)
             #f)))))))

;; ── 1. Live Epoch-Fenced Single-Superwave Hoisted-Batch Speculative Serving ──

(def (spec-plane-serve-closed-loop-jepa-tree!
       model
       (base-seq : emmu-seq)
       (base-pos : :fixnum)
       (branches : :list)
       (jrt : jepa-world-runtime)
       (calibrator : online-jepa-epistemic-calibrator)
       (fence : jepa-causal-epoch-fence)
       (routing-req : weave-jepa-routing-request)
       (cluster-workers : :list)
       covered-scopes:      (covered : :list := '())
       observed-predicates: (observed : :list := '())
       initial-latent:      (z-in-opt #f)
       goal-latent:         (z-goal-opt #f)
       landmark-pyramid:    (pyr-opt #f)
       landmark-id:         (lm-id : :string := "sp-verified-subgoal")
       win-clause-id:       (win-cid : :fixnum := 0)
       win-action-code:     (win-act : :fixnum := 1)
       surprise-cap:        (scap-opt #f)
       exact-0ulp?:         (exact-0ulp? #t)
       smp-workers:         (smp-w-opt #f)
       session-arena:       (arena-opt #f)
       verify-0ulp?:        (verify-0ulp? #f)
       proto:               (proto SpecPlaneClosedLoopJepaServingProto.))
  => spec-plane-closed-loop-receipt
  (%spcl-tel! 0 1)
  (let ((rdec (weave-route-jepa-epistemic-request! routing-req cluster-workers jrt fence)))
    (if (not (weave-jepa-route-decision-admitted? rdec))
      (let ((sc? (weave-jepa-route-decision-premise-short-circuited? rdec)))
        (if sc? (%spcl-tel! 1 1) (%spcl-tel! 2 1))
        (make-spec-plane-closed-loop-receipt
          #f sc? (weave-jepa-route-decision-selected-worker-id rdec)
          (weave-jepa-route-decision-transport-sort rdec)
          rdec #f '() '() #t 0 0
          (weave-jepa-route-decision-vllm-1d-baseline-bytes rdec)
          1.0))
      (let* ((smp-w    (fxmax 1 (or smp-w-opt (:- (.@ proto default-smp-workers) :fixnum))))
             (ref-seq  (and verify-0ulp? (emmu-seq-fork base-seq)))
             (root-tok (if (pair? branches)
                         (speculative-tree-node-draft-token
                           (closed-loop-speculative-branch-tree-node (car branches)))
                         0)))
        (try
          (let* ((turn-rcpt (edvm-step-closed-loop-speculative-tree!
                              model base-seq base-pos branches jrt calibrator fence
                              covered-scopes: covered
                              observed-predicates: observed
                              initial-latent: z-in-opt
                              goal-latent: z-goal-opt
                              landmark-pyramid: pyr-opt
                              landmark-id: lm-id
                              win-clause-id: win-cid
                              win-action-code: win-act
                              surprise-cap: scap-opt
                              exact-0ulp?: exact-0ulp?
                              smp-workers: smp-w
                              session-arena: arena-opt))
                 (tr       (closed-loop-speculative-turn-receipt-tree-receipt turn-rcpt))
                 (acc-t    (speculative-epistemic-tree-receipt-accepted-tokens tr))
                 (acc-f    (speculative-epistemic-tree-receipt-accepted-logits-fnv64 tr))
                 (z-ok?    (if (emmu-seq? ref-seq)
                             (%verify-tree-0ulp-serial! model ref-seq base-pos root-tok acc-t acc-f)
                             #t))
                 (phys-b   (speculative-epistemic-tree-receipt-physical-shannon-expert-bytes tr))
                 (naive-b  (speculative-epistemic-tree-receipt-naive-serial-expert-bytes tr))
                 (saved-b  (max 0 (- naive-b phys-b)))
                 (cl-gain  (closed-loop-speculative-turn-receipt-shannon-closed-loop-gain turn-rcpt)))
            (%spcl-tel! 3 1)
            (%spcl-tel! 4 (length acc-t))
            (when (and verify-0ulp? z-ok?) (%spcl-tel! 5 1))
            (make-spec-plane-closed-loop-receipt
              #t #f
              (weave-jepa-route-decision-selected-worker-id rdec)
              (weave-jepa-route-decision-transport-sort rdec)
              rdec turn-rcpt acc-t acc-f z-ok? 1 phys-b saved-b cl-gain))
          (finally
            (when (emmu-seq? ref-seq)
              (emmu-seq-release-all! ref-seq))))))))

;; ── 2. Atomic 4-Store AGM `DRed` Epoch Retraction ────────────────────────────

(def (spec-plane-retract-session-causal-epoch!
       (culprit-clause-id : :fixnum)
       (jrt : jepa-world-runtime)
       (fence : jepa-causal-epoch-fence)
       (calibrator : online-jepa-epistemic-calibrator)
       landmark-pyramid: (pyr-opt #f)
       ascent-fact-key:  (fact-key #f)
       seq-manifold:     (mf-opt #f)
       worker-states:    (workers : :list := '()))
  => atomic-dred-revocation-receipt
  (%spcl-tel! 6 1)
  (edvm-retract-atomic-causal-epoch!
    culprit-clause-id jrt fence calibrator
    landmark-pyramid: pyr-opt
    ascent-fact-key: fact-key
    seq-manifold: mf-opt
    worker-states: workers))

;; ── 3. Selective `1/5` `LeanPoo.FFI` Policy Recertification ──────────────────

(def (spec-plane-recertify-closed-loop-serving-policy!
       (obl-table-5 : :t)
       (new-hoisted-tile-cap : :fixnum)
       (proto SpecPlaneClosedLoopJepaServingProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-hoisted-serving-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx>= new-hoisted-tile-cap 2) (fx<= new-hoisted-tile-cap 16)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%spcl-tel! 7 1))
    (values ok? pend-m cert)))
