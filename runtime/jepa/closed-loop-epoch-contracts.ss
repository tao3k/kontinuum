;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
;;; Module:    Runtime.Jepa (Self-Contained Closed-Loop Speculative & Causal Epoch Contracts)
;;;
;;; Domain-native POO contracts, monotonic AGM `DRed` causal epoch fences, and
;;; worker-advertised `JEPA` pyramidal `FWHT` bounding-box landmark affinity
;;; scoring owned directly by `Runtime.Jepa` (`< 400` LOC, `JEPA_SIBLING_RUNTIME_IMPORTS = 0`,
;;; zero C/FFI, zero OS mutexes).
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/ClosedLoopJepaSpecTreeAndWeaveEpochLaw.lean`

(import (only-in :clan/poo/object .def .@ .mix force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/type define-type Record Bool PositiveInt element?)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/telemetry/objects
        "./world-contracts.ss"
        "./speculative-causal-contracts.ss"
        "./types.ss"
        "./pyramidal-landmark-tree.ss")

(export
  JepaClosedLoopEpochContract
  JepaClosedLoopEpochContractMixin.
  JepaClosedLoopEpochProto.
  jepa-closed-loop-epoch-contract-valid?
  jepa-closed-loop-epoch-metrics
  reset-jepa-closed-loop-epoch-metrics!
  (struct-out jepa-causal-epoch-fence)
  (struct-out jepa-worker-epistemic-state)
  (struct-out jepa-landmark-affinity-score)
  create-jepa-causal-epoch-fence
  jepa-epoch-fence-clause-retracted?
  jepa-epoch-fence-advance-retraction!
  jepa-epoch-fence-worker-fresh?
  jepa-score-worker-pyramidal-landmark-affinity
  jepa-recertify-closed-loop-epoch-policy!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Closed-Loop Speculative Plasticity & Causal Epoch POO Contract ────────

(define-type JepaClosedLoopEpochContract
  (.mix (Record max-calibrated-surprise-milli:   [PositiveInt]
                default-landmark-box-radius:     [PositiveInt]
                default-weave-cone-bonus-bytes:  [PositiveInt]
                require-atomic-dred-epoch-fence?: [Bool])
        JepaCausalPyramidalMemoryContract))

(def (jepa-closed-loop-epoch-contract-valid? obj) => :boolean
  (if (and (jepa-causal-pyramidal-memory-contract-valid? obj)
           (element? JepaClosedLoopEpochContract obj)
           (eq? (.@ obj require-atomic-dred-epoch-fence?) #t)
           (fx> (:- (.@ obj max-calibrated-surprise-milli) :fixnum) 0)
           (fx> (:- (.@ obj default-landmark-box-radius) :fixnum) 0)
           (fx> (:- (.@ obj default-weave-cone-bonus-bytes) :fixnum) 0))
    #t #f))

(.def (JepaClosedLoopEpochContractMixin. self [JepaCausalPyramidalMemoryContractMixin.])
  max-calibrated-surprise-milli:    240
  default-landmark-box-radius:      280
  default-weave-cone-bonus-bytes:   32768
  require-atomic-dred-epoch-fence?: #t)

(.def (JepaClosedLoopEpochProto. self [JepaClosedLoopEpochContractMixin.])
  feature-name:           'jepa-closed-loop-speculative-and-causal-epoch-contract
  implementation-name:    'monotonic-dred-epoch-fence-and-pyramidal-worker-affinity
  zero-ulp-exact?:        #t
  default-blocks-per-hit: 4
  proof-full-mask:        #b11111
  proof-closed-loop-touch: #b00100)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype JepaClosedLoopEpochProto.)) _ctx)
      (qualifier (contract-and))
      (jepa-closed-loop-epoch-contract-valid? m))
    (.defmethod (engine-capabilities (m (prototype JepaClosedLoopEpochProto.)))
      (qualifier (policy-append))
      '(monotonic-agm-dred-causal-epoch-fence
        worker-pyramidal-fwht-landmark-affinity-scoring
        zero-stale-dred-worker-zombie-rejection))))

(force-object JepaClosedLoopEpochProto.)

;; ── 2. Lock-Free `still` Telemetry Sink ──────────────────────────────────────

(def +jcle-tel-slots+
  '((epoch-retractions-advanced . 0) (worker-fresh-checks . 1)
    (stale-dred-workers-rejected . 2) (pyramidal-landmark-hits . 3)
    (calibrated-cone-bonuses . 4) (selective-policy-recerts . 5)))

(def %jcle-still-sink
  (make-still-telemetry-sink
    6 '(jcle-retractions jcle-fresh-checks jcle-stale-rejects
        jcle-landmark-hits jcle-cone-bonuses jcle-recerts)))

(def (%jcle-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 6) (fx> delta 0))
    (telemetry-sink-record-slot! %jcle-still-sink slot delta))
  (void))

(def (%jcle-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot %jcle-still-sink slot))) s))

(def (reset-jepa-closed-loop-epoch-metrics!) => :void
  (telemetry-sink-reset! %jcle-still-sink) (void))

(def (jepa-closed-loop-epoch-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%jcle-tel-ref (cdr kv)))) +jcle-tel-slots+))

;; ── 3. Monotonic AGM `DRed` Epoch Fence & Worker Epistemic State ─────────────

(defstruct jepa-causal-epoch-fence
  ((dred-epoch           : :fixnum)
   (retracted-clause-ids : :list)
   (revoked-count        : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-causal-epoch-fence)

(defstruct jepa-worker-epistemic-state
  ((worker-id            : :symbol)
   (dred-epoch           : :fixnum)
   (active-clause-ids    : :list)
   (landmark-pyramid     : :t)
   (calibrated-cone-warm? : :boolean)
   (calibrated-mse-milli : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-worker-epistemic-state)

(defstruct jepa-landmark-affinity-score
  ((fresh-epoch?             : :boolean)
   (matched-landmark?        : :boolean)
   (matched-landmark-id      : :t)
   (box-lower-bound-milli    : :fixnum)
   (reusable-landmark-blocks : :fixnum)
   (cone-warm-bonus-bytes    : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/jepa#jepa-landmark-affinity-score)

(def (create-jepa-causal-epoch-fence initial-epoch: (ep : :fixnum := 0))
  => jepa-causal-epoch-fence
  (make-jepa-causal-epoch-fence (fxmax 0 ep) '() 0))

(def (jepa-epoch-fence-clause-retracted?
       (fence : jepa-causal-epoch-fence) (clause-id : :fixnum)) => :boolean
  (if (memv clause-id (jepa-causal-epoch-fence-retracted-clause-ids fence)) #t #f))

(def (jepa-epoch-fence-advance-retraction!
       (fence : jepa-causal-epoch-fence) (culprit-clause-id : :fixnum)) => :fixnum
  (using (f fence :- jepa-causal-epoch-fence)
    (let ((next-ep (fx+ f.dred-epoch 1)))
      (set! f.dred-epoch next-ep)
      (unless (memv culprit-clause-id f.retracted-clause-ids)
        (set! f.retracted-clause-ids (cons culprit-clause-id f.retracted-clause-ids)))
      (set! f.revoked-count (fx+ f.revoked-count 1))
      (%jcle-tel! 0 1)
      next-ep)))

(def (%any-retracted-clause? (active-cids : :list) (retracted-cids : :list)) => :boolean
  (let lp ((xs active-cids))
    (cond
      ((null? xs) #f)
      ((memv (car xs) retracted-cids) #t)
      (else (lp (cdr xs))))))

(def (jepa-epoch-fence-worker-fresh?
       (fence : jepa-causal-epoch-fence)
       (wstate : jepa-worker-epistemic-state)) => :boolean
  (%jcle-tel! 1 1)
  (using (f fence :- jepa-causal-epoch-fence)
    (using (w wstate :- jepa-worker-epistemic-state)
      (let ((ok? (and (fx>= w.dred-epoch f.dred-epoch)
                      (not (%any-retracted-clause? w.active-clause-ids f.retracted-clause-ids)))))
        (unless ok? (%jcle-tel! 2 1))
        ok?))))

;; ── 4. Worker Pyramidal `FWHT` Bounding-Box Landmark Affinity Scoring ────────

(def (jepa-score-worker-pyramidal-landmark-affinity
       (rt : jepa-world-runtime)
       (query-fvec : :f32vector)
       (fence : jepa-causal-epoch-fence)
       (wstate : jepa-worker-epistemic-state)
       radius-milli:    (rad-opt #f)
       blocks-per-hit:  (bph-opt #f)
       proto:           (proto JepaClosedLoopEpochProto.))
  => jepa-landmark-affinity-score
  (if (not (jepa-epoch-fence-worker-fresh? fence wstate))
    (make-jepa-landmark-affinity-score #f #f #f 999999 0 0)
    (using (w wstate :- jepa-worker-epistemic-state)
      (let* ((rad    (fxmax 1 (or rad-opt (:- (.@ proto default-landmark-box-radius) :fixnum))))
             (bph    (fxmax 1 (or bph-opt (:- (.@ proto default-blocks-per-hit) :fixnum))))
             (max-cb (:- (.@ proto default-weave-cone-bonus-bytes) :fixnum))
             (cap-ms (:- (.@ proto max-calibrated-surprise-milli) :fixnum))
             (pyr    w.landmark-pyramid)
             (cone-b (if (and w.calibrated-cone-warm?
                              (fx>= w.calibrated-mse-milli 0)
                              (fx<= w.calibrated-mse-milli cap-ms))
                       (begin (%jcle-tel! 4 1) max-cb)
                       0)))
        (if (not (jepa-landmark-pyramid? pyr))
          (make-jepa-landmark-affinity-score #t #f #f 999999 0 cone-b)
          (let* ((rcpt   (jepa-landmark-pyramid-route rt pyr query-fvec fwht-radius: rad))
                 (hits   (jepa-landmark-route-receipt-matched-landmarks rcpt))
                 (top-pr (and (pair? hits) (car hits)))
                 (top-lm (and (pair? top-pr) (car top-pr)))
                 (best-d (if (pair? top-pr) (:- (cdr top-pr) :fixnum) 999999)))
            (if (and (jepa-subgoal-landmark? top-lm)
                     (not (jepa-epoch-fence-clause-retracted?
                            fence (jepa-subgoal-landmark-clause-id top-lm))))
              (begin
                (%jcle-tel! 3 1)
                (make-jepa-landmark-affinity-score
                  #t #t (jepa-subgoal-landmark-landmark-id top-lm) best-d bph cone-b))
              (make-jepa-landmark-affinity-score #t #f #f best-d 0 cone-b))))))))

(def (jepa-recertify-closed-loop-epoch-policy!
       (obl-table-5 : :t)
       (new-landmark-radius-milli : :fixnum)
       (proto JepaClosedLoopEpochProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-closed-loop-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx> new-landmark-radius-milli 0) (fx<= new-landmark-radius-milli 2000)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%jcle-tel! 5 1))
    (values ok? pend-m cert)))
