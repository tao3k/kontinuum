;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/online-jepa-epistemic-plasticity
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Online Spectral/Frobenius-Bounded & Taint-Immune `JEPA` World-Model
;;; Self-Calibration (< 400 LOC, zero C/FFI, zero raw mutexes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 axpy-f32!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops fnv64-f32vector)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        "./manifold-state.ss")

(export
  EdvmOnlineJepaEpistemicPlasticityProto.
  default-online-jepa-plasticity-telemetry-sink
  online-jepa-epistemic-plasticity-metrics reset-online-jepa-epistemic-plasticity-metrics!
  (struct-out online-jepa-causal-obs) (struct-out online-jepa-epistemic-calibrator)
  (struct-out online-jepa-calibration-receipt)
  create-online-jepa-epistemic-calibrator edvm-online-jepa-predict-next-latent
  edvm-online-jepa-prediction-mse edvm-online-jepa-bucket-frobenius-norm
  edvm-online-jepa-adapter-digest-u64 edvm-online-jepa-observe-transition!
  edvm-online-jepa-retract-clause-dred! edvm-recertify-online-jepa-plasticity-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmOnlineJepaEpistemicPlasticityProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin. EpistemicEnvelopeContractMixin.])
  feature-name: 'edvm-online-jepa-epistemic-plasticity
  implementation-name: 'frobenius-clamped-taint-immune-causal-jepa-calibrator
  zero-ulp-exact?: #t default-adapter-rank: 4 default-action-buckets: 8 default-journal-cap: 64
  default-learning-rate: 0.55 default-frobenius-cap: 1.25 default-surprise-threshold: 0.12
  proof-full-mask: #b11111 proof-plasticity-touch: #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmOnlineJepaEpistemicPlasticityProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-adapter-rank) :fixnum) 1)
           (fx>= (:- (.@ m default-action-buckets) :fixnum) 1)
           (fl>  (:- (.@ m default-frobenius-cap) :flonum) 0.0)
           (fl>  (:- (.@ m default-learning-rate) :flonum) 0.0)))
    (.defmethod (engine-capabilities (m (prototype EdvmOnlineJepaEpistemicPlasticityProto.)))
      (qualifier (policy-append))
      '(deep-spine-grounded-contrastive-world-model-plasticity
        exact-frobenius-ball-lipschitz-stability-clamp
        multi-hop-ascent-taint-zero-mutation-quarantine
        non-lifo-causal-dred-plasticity-excision-replay
        ood-surprise-driven-deep-verification-promotion))))

(force-object EdvmOnlineJepaEpistemicPlasticityProto.)

(def +online-jepa-tel-slots+
  '((grounded-updates-applied . 0) (unverified-self-preds-rejected . 1)
    (taint-or-dred-quarantined . 2) (frobenius-projections-clamped . 3)
    (ood-surprise-deep-promotions . 4) (causal-dred-rollbacks . 5)
    (calibrated-predictions . 6) (selective-policy-recerts . 7)))

(def default-online-jepa-plasticity-telemetry-sink
  (make-still-telemetry-sink
    8 '(ojep-grounded-updates ojep-unverified-rejected ojep-taint-quarantined ojep-frob-clamped
        ojep-ood-promotions ojep-dred-rollbacks ojep-predictions ojep-selective-recerts)))

(def (%ojep-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-online-jepa-plasticity-telemetry-sink slot delta))
  (void))

(def (%ojep-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-online-jepa-plasticity-telemetry-sink slot))) s))

(def (reset-online-jepa-epistemic-plasticity-metrics!) => :void
  (telemetry-sink-reset! default-online-jepa-plasticity-telemetry-sink) (void))

(def (online-jepa-epistemic-plasticity-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ojep-tel-ref (cdr kv)))) +online-jepa-tel-slots+))

(defstruct online-jepa-causal-obs
  ((clause-id : :fixnum) (action-code : :fixnum) (z-in : :f32vector) (z-target : :f32vector))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#online-jepa-causal-obs)

(defstruct online-jepa-epistemic-calibrator
  ((proto : :t) (jepa-rt : jepa-world-runtime) (latent-dim : :fixnum) (rank : :fixnum)
   (n-buckets : :fixnum) (journal-cap : :fixnum) (learning-rate : :flonum)
   (frobenius-cap : :flonum) (surprise-threshold : :flonum)
   (drift-vecs : :vector) (u-factors : :vector) (v-factors : :vector) (rank-cursors : :s32vector)
   (retracted-clauses : :list) (causal-journal : :list) (plasticity-epoch : :fixnum)
   (ood-deep-mode? : :boolean) (updates-applied : :fixnum) (poison-quarantined : :fixnum)
   (unverified-blocks : :fixnum) (frob-clamps : :fixnum) (dred-rollbacks : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#online-jepa-epistemic-calibrator)

(defstruct online-jepa-calibration-receipt
  ((status : :symbol) (admitted? : :boolean) (taint-quarantined? : :boolean)
   (ood-deep-promoted? : :boolean) (frobenius-clamped? : :boolean)
   (pre-update-mse : :flonum) (post-update-mse : :flonum)
   (bucket-frobenius-norm : :flonum) (frobenius-cap : :flonum)
   (adapter-digest-u64 : :integer) (plasticity-epoch : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#online-jepa-calibration-receipt)

(def (%zero-f32! (v : :f32vector)) => :void
  (let ((n (f32vector-length v)))
    (let lp ((i 0)) (when (fx< i n) (f32vector-set! v i 0.0) (lp (fx+ i 1))))) (void))

(def (%l2-sq (v : :f32vector) (off : :fixnum) (len : :fixnum)) => :flonum (dot-f32 v off v off len))

(def (create-online-jepa-epistemic-calibrator
       (jrt : jepa-world-runtime) (latent-dim : :fixnum)
       rank: (rk-opt #f) action-buckets: (nb-opt #f) journal-cap: (jc-opt #f)
       learning-rate: (lr-opt #f) frobenius-cap: (fc-opt #f) surprise-threshold: (st-opt #f)
       proto: (proto EdvmOnlineJepaEpistemicPlasticityProto.))
  => online-jepa-epistemic-calibrator
  (let* ((d  (fxmax 1 latent-dim))
         (rk (fxmax 1 (or rk-opt (:- (.@ proto default-adapter-rank) :fixnum))))
         (nb (fxmax 1 (or nb-opt (:- (.@ proto default-action-buckets) :fixnum))))
         (jc (fxmax 4 (or jc-opt (:- (.@ proto default-journal-cap) :fixnum))))
         (lr (flmax 1e-4 (or lr-opt (:- (.@ proto default-learning-rate) :flonum))))
         (fc (flmax 1e-4 (or fc-opt (:- (.@ proto default-frobenius-cap) :flonum))))
         (st (flmax 1e-6 (or st-opt (:- (.@ proto default-surprise-threshold) :flonum))))
         (dv (make-vector nb #f)) (uv (make-vector nb #f)) (vv (make-vector nb #f)))
    (let lp ((b 0))
      (when (fx< b nb)
        (vector-set! dv b (make-f32vector d 0.0))
        (vector-set! uv b (make-f32vector (fx* rk d) 0.0))
        (vector-set! vv b (make-f32vector (fx* rk d) 0.0))
        (lp (fx+ b 1))))
    (make-online-jepa-epistemic-calibrator
      proto jrt d rk nb jc lr fc st dv uv vv (make-s32vector nb 0) '() '() 0 #f 0 0 0 0 0)))

(def (edvm-online-jepa-bucket-frobenius-norm
       (cal : online-jepa-epistemic-calibrator) (action-code : :fixnum)) => :flonum
  (using (c cal :- online-jepa-epistemic-calibrator)
    (let* ((b   (fxmodulo (fxand action-code #x7fffffff) c.n-buckets))
           (dsq (%l2-sq (vector-ref c.drift-vecs b) 0 c.latent-dim))
           (usq (%l2-sq (vector-ref c.u-factors b)  0 (fx* c.rank c.latent-dim))))
      (flsqrt (fl+ dsq (fl* (exact->inexact c.rank) usq))))))

(def (edvm-online-jepa-adapter-digest-u64 (cal : online-jepa-epistemic-calibrator)) => :integer
  (using (c cal :- online-jepa-epistemic-calibrator)
    (let lp ((b 0) (acc 14695981039346656037))
      (if (fx>= b c.n-buckets) acc
        (let* ((h1 (fnv64-f32vector (vector-ref c.drift-vecs b) c.latent-dim))
               (h2 (fnv64-f32vector (vector-ref c.u-factors b) (fx* c.rank c.latent-dim)))
               (h3 (fnv64-f32vector (vector-ref c.v-factors b) (fx* c.rank c.latent-dim))))
          (lp (fx+ b 1) (bitwise-and (+ (* (bitwise-xor acc h1 h2 h3) 1099511628211) b)
                                     #xFFFFFFFFFFFFFFFF)))))))

(def (edvm-online-jepa-predict-next-latent
       (cal : online-jepa-epistemic-calibrator) (z-in : :f32vector) (action-code : :fixnum)) => :f32vector
  (using (c cal :- online-jepa-epistemic-calibrator)
    (%ojep-tel! 6 1)
    (let* ((base (jepa-world-predict-next-latent c.jepa-rt z-in action-code))
           (d c.latent-dim) (out (make-f32vector d 0.0))
           (b (fxmodulo (fxand action-code #x7fffffff) c.n-buckets))
           (db (vector-ref c.drift-vecs b)) (ub (vector-ref c.u-factors b)) (vb (vector-ref c.v-factors b)))
      (let cp ((i 0))
        (when (fx< i d)
          (f32vector-set! out i (fl+ (f32vector-ref base i) (f32vector-ref db i))) (cp (fx+ i 1))))
      (let klp ((k 0))
        (when (fx< k c.rank)
          (let* ((off (fx* k d)) (proj (dot-f32 vb off z-in 0 d)))
            (when (not (fl= proj 0.0)) (axpy-f32! proj ub off out 0 d)))
          (klp (fx+ k 1))))
      out)))

(def (edvm-online-jepa-prediction-mse
       (cal : online-jepa-epistemic-calibrator)
       (z-in : :f32vector) (action-code : :fixnum) (z-target : :f32vector)) => :flonum
  (let* ((pred (edvm-online-jepa-predict-next-latent cal z-in action-code))
         (d    (fxmin (f32vector-length pred) (f32vector-length z-target))))
    (let lp ((i 0) (s 0.0))
      (if (fx>= i d) (fl/ s (exact->inexact (fxmax 1 d)))
        (let ((df (fl- (f32vector-ref z-target i) (f32vector-ref pred i))))
          (lp (fx+ i 1) (fl+ s (fl* df df))))))))

(def (%apply-grounded-step! (cal : online-jepa-epistemic-calibrator)
                            (action-code : :fixnum) (z-in : :f32vector) (z-target : :f32vector)) => :boolean
  (using (c cal :- online-jepa-epistemic-calibrator)
    (let* ((d     c.latent-dim)
           (pred  (edvm-online-jepa-predict-next-latent cal z-in action-code))
           (err   (make-f32vector d 0.0))
           (b     (fxmodulo (fxand action-code #x7fffffff) c.n-buckets))
           (db    (vector-ref c.drift-vecs b)) (ub (vector-ref c.u-factors b)) (vb (vector-ref c.v-factors b))
           (znorm (flsqrt (%l2-sq z-in 0 d)))
           (enorm (let lp ((i 0) (s 0.0))
                    (if (fx>= i d) (flsqrt s)
                      (let ((df (fl- (f32vector-ref z-target i) (f32vector-ref pred i))))
                        (f32vector-set! err i df) (lp (fx+ i 1) (fl+ s (fl* df df)))))))
           (eff-lr (if (fl> enorm (fl* 4.0 c.frobenius-cap))
                     (fl* c.learning-rate (fl/ (fl* 4.0 c.frobenius-cap) enorm)) c.learning-rate)))
      (axpy-f32! (fl* 0.5 eff-lr) err 0 db 0 d)
      (when (fl> znorm 1e-6)
        (let* ((best-k (let flp ((k 0) (bk -1))
                         (if (fx>= k c.rank) bk
                           (if (fl>= (flabs (fl/ (dot-f32 vb (fx* k d) z-in 0 d) znorm)) 0.92)
                             k (flp (fx+ k 1) bk)))))
               (slot   (if (fx>= best-k 0) best-k
                         (let ((cur (s32vector-ref c.rank-cursors b)))
                           (s32vector-set! c.rank-cursors b (fxmodulo (fx+ cur 1) c.rank)) cur)))
               (off    (fx* slot d)) (invz (fl/ 1.0 znorm)))
          (when (fx< best-k 0)
            (let vp ((i 0))
              (when (fx< i d) (f32vector-set! vb (fx+ off i) (fl* invz (f32vector-ref z-in i))) (vp (fx+ i 1)))))
          (let* ((zproj (dot-f32 vb off z-in 0 d))
                 (gain  (fl/ (fl* 0.5 eff-lr zproj) (flmax 1.0 (fl* zproj zproj)))))
            (axpy-f32! gain err 0 ub off d))))
      (let ((fnorm (edvm-online-jepa-bucket-frobenius-norm cal action-code)))
        (if (fl> fnorm c.frobenius-cap)
          (let ((sc (fl/ c.frobenius-cap fnorm)) (un (fx* c.rank d)))
            (let s1 ((i 0)) (when (fx< i d)  (f32vector-set! db i (fl* sc (f32vector-ref db i))) (s1 (fx+ i 1))))
            (let s2 ((i 0)) (when (fx< i un) (f32vector-set! ub i (fl* sc (f32vector-ref ub i))) (s2 (fx+ i 1))))
            #t)
          #f)))))

(def (edvm-online-jepa-observe-transition!
       (cal : online-jepa-epistemic-calibrator)
       (z-in : :f32vector) (action-code : :fixnum) (z-deep-target : :f32vector)
       clause-id: (cid : :fixnum := 0) verified-deep-spine?: (deep? : :boolean := #t)
       seq-manifold: (mf-opt #f))
  => online-jepa-calibration-receipt
  (using (c cal :- online-jepa-epistemic-calibrator)
    (let* ((peng   (jepa-world-runtime-provenance-engine c.jepa-rt))
           (taint? (and (fx> cid 0)
                        (or (memv cid c.retracted-clauses)
                            (and (edvm-seq-manifold? mf-opt) (edvm-manifold-clause-retracted? mf-opt cid))
                            (and (jepa-ascent-provenance-engine? peng)
                                 (or (jepa-ascent-clause-dred-retracted? peng cid)
                                     (jepa-ascent-clause-unendorsed-tainted? peng cid))))))
           (pre-m  (edvm-online-jepa-prediction-mse cal z-in action-code z-deep-target)))
      (cond
        ((not deep?)
         (set! c.unverified-blocks (fx+ c.unverified-blocks 1)) (%ojep-tel! 1 1)
         (make-online-jepa-calibration-receipt
           'unverified-self-prediction-rejected #f #f c.ood-deep-mode? #f pre-m pre-m
           (edvm-online-jepa-bucket-frobenius-norm cal action-code)
           c.frobenius-cap (edvm-online-jepa-adapter-digest-u64 cal) c.plasticity-epoch))
        (taint?
         (set! c.poison-quarantined (fx+ c.poison-quarantined 1)) (%ojep-tel! 2 1)
         (make-online-jepa-calibration-receipt
           'taint-or-dred-quarantined #f #t c.ood-deep-mode? #f pre-m pre-m
           (edvm-online-jepa-bucket-frobenius-norm cal action-code)
           c.frobenius-cap (edvm-online-jepa-adapter-digest-u64 cal) c.plasticity-epoch))
        (else
         (let* ((clamped? (%apply-grounded-step! cal action-code z-in z-deep-target))
                (post-m   (edvm-online-jepa-prediction-mse cal z-in action-code z-deep-target))
                (ood?     (fl> post-m c.surprise-threshold))
                (obs      (make-online-jepa-causal-obs
                            cid action-code (f32vector-copy z-in) (f32vector-copy z-deep-target)))
                (jnext    (append c.causal-journal (list obs))))
           (set! c.causal-journal (if (fx> (length jnext) c.journal-cap) (cdr jnext) jnext))
           (set! c.ood-deep-mode? ood?)
           (set! c.plasticity-epoch (fx+ c.plasticity-epoch 1))
           (set! c.updates-applied (fx+ c.updates-applied 1))
           (%ojep-tel! 0 1)
           (when clamped? (set! c.frob-clamps (fx+ c.frob-clamps 1)) (%ojep-tel! 3 1))
           (when ood? (%ojep-tel! 4 1))
           (when (edvm-seq-manifold? mf-opt) (edvm-manifold-bump-plasticity-epoch! mf-opt))
           (make-online-jepa-calibration-receipt
             'grounded-calibrated #t #f ood? clamped? pre-m post-m
             (edvm-online-jepa-bucket-frobenius-norm cal action-code)
             c.frobenius-cap (edvm-online-jepa-adapter-digest-u64 cal) c.plasticity-epoch)))))))

(def (edvm-online-jepa-retract-clause-dred!
       (cal : online-jepa-epistemic-calibrator) (dead-clause-id : :fixnum)
       seq-manifold: (mf-opt #f)) => :fixnum
  (using (c cal :- online-jepa-epistemic-calibrator)
    (if (fx<= dead-clause-id 0) 0
      (let* ((surv   (let lp ((xs c.causal-journal) (ac '()))
                       (if (null? xs) (reverse ac)
                         (let ((o (:- (car xs) online-jepa-causal-obs)))
                           (if (fx= (online-jepa-causal-obs-clause-id o) dead-clause-id)
                             (lp (cdr xs) ac) (lp (cdr xs) (cons o ac)))))))
             (excised (fx- (length c.causal-journal) (length surv))))
        (unless (memv dead-clause-id c.retracted-clauses)
          (set! c.retracted-clauses (cons dead-clause-id c.retracted-clauses)))
        (let zlp ((b 0))
          (when (fx< b c.n-buckets)
            (%zero-f32! (vector-ref c.drift-vecs b)) (%zero-f32! (vector-ref c.u-factors b))
            (%zero-f32! (vector-ref c.v-factors b)) (s32vector-set! c.rank-cursors b 0) (zlp (fx+ b 1))))
        (for-each (lambda (o)
                    (using (ob o :- online-jepa-causal-obs)
                      (%apply-grounded-step! cal ob.action-code ob.z-in ob.z-target))) surv)
        (set! c.causal-journal surv)
        (set! c.plasticity-epoch (fx+ c.plasticity-epoch 1))
        (set! c.dred-rollbacks (fx+ c.dred-rollbacks 1)) (%ojep-tel! 5 1)
        (when (edvm-seq-manifold? mf-opt)
          (unless (edvm-manifold-clause-retracted? mf-opt dead-clause-id)
            (edvm-manifold-dred-retract-clause! mf-opt dead-clause-id))
          (edvm-manifold-bump-plasticity-epoch! mf-opt))
        excised))))

(def (edvm-recertify-online-jepa-plasticity-policy!
       (obl-table-5 : :t) (new-frob-cap : :flonum) (proto EdvmOnlineJepaEpistemicPlasticityProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-plasticity-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fl> new-frob-cap 0.0) (fl<= new-frob-cap 10.0)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%ojep-tel! 7 1)) (values ok? pend-m cert)))
