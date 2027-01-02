;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/federated-async-refinement-mesh
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Lock-Free Multi-Core Async `EoRA` Slab Refinement & Dual-Track `Split-Merkle` /
;;; Tri-Silicon Byzantine `E_univ` Federation Mesh (< 400 LOC, zero C/FFI, zero mutexes).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join!)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/epistemic-federation
        :tao3k/kontinuum/std/telemetry/objects
        "./canonical-cut-migration.ss" "./sgpt-plasticity.ss" "./federation.ss"
        "./intent-moe-residency.ss" "./physical-elastic-moe-slab.ss"
        "./manifold-state.ss" "./cartridge-graduation.ss")

(export
  EdvmFederatedAsyncRefinementMeshProto.
  default-federated-refinement-mesh-telemetry-sink
  federated-refinement-mesh-metrics reset-federated-refinement-mesh-metrics!
  (struct-out concurrent-eora-refinement-receipt)
  (struct-out federated-handoff-mesh-receipt)
  edvm-matrix-frobenius-sq-err
  edvm-run-concurrent-async-eora-refinement!
  edvm-run-federated-split-merkle-and-byzantine-handoff!
  edvm-recertify-federated-refinement-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmFederatedAsyncRefinementMeshProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin. EpistemicEnvelopeContractMixin.])
  feature-name: 'edvm-federated-async-refinement-mesh
  implementation-name: 'lockfree-multicore-aba-eora-and-split-merkle-byzantine-mesh
  zero-ulp-exact?: #t default-refiner-lanes: 2
  default-merkle-digest-bytes: 32 default-tokens-per-block: 4
  default-honest-wide-diff-milli: 6 default-honest-tie-diff-milli: 12
  default-honest-tie-margin-milli: 18 default-byzantine-diff-milli: 85
  default-stake-bond: 500 proof-full-mask: #b11111 proof-federation-touch: #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmFederatedAsyncRefinementMeshProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-refiner-lanes) :fixnum) 1)
           (fx>  (:- (.@ m default-merkle-digest-bytes) :fixnum) 0)
           (fx>  (:- (.@ m default-stake-bond) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype EdvmFederatedAsyncRefinementMeshProto.)))
      (qualifier (policy-append))
      '(lockfree-multicore-aba-fenced-async-eora-refinement
        zero-tearing-shadow-slab-pythagorean-residual-commit
        nonprefix-split-merkle-emuu-kv-bit-identical-hydration
        tri-silicon-tie-safe-byzantine-e-univ-adjudication))))

(force-object EdvmFederatedAsyncRefinementMeshProto.)

(def +fed-ref-tel-slots+
  '((concurrent-refinement-jobs . 0) (aba-generation-commits . 1) (aba-stale-rejects . 2)
    (distortion-improvements . 3) (split-merkle-hydrations . 4) (heterogeneous-l0-mounts . 5)
    (byzantine-slashes . 6) (selective-policy-recerts . 7)))

(def default-federated-refinement-mesh-telemetry-sink
  (make-still-telemetry-sink
    8 '(frm-refinement-jobs frm-aba-commits frm-aba-stale-rejects frm-distortion-improved
        frm-split-merkle-hydrations frm-hetero-l0-mounts frm-byzantine-slashes frm-selective-recerts)))

(def (%frm-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-federated-refinement-mesh-telemetry-sink slot delta)) (void))

(def (%frm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-federated-refinement-mesh-telemetry-sink slot))) s))

(def (reset-federated-refinement-mesh-metrics!) => :void
  (telemetry-sink-reset! default-federated-refinement-mesh-telemetry-sink) (void))

(def (federated-refinement-mesh-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%frm-tel-ref (cdr kv)))) +fed-ref-tel-slots+))

(defstruct concurrent-eora-refinement-receipt
  ((worker-lanes : :fixnum) (jobs-extracted : :fixnum) (commits-installed : :fixnum)
   (aba-stale-rejected : :fixnum) (aba-stale-overwrites : :fixnum)
   (warm-frobenius-sq-err : :flonum) (eora-frobenius-sq-err : :flonum)
   (distortion-strictly-reduced? : :boolean) (seals-intact? : :boolean))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#concurrent-eora-refinement-receipt)

(defstruct federated-handoff-mesh-receipt
  ((split-merkle-hydrated? : :boolean) (split-merkle-bit-identical? : :boolean)
   (monolithic-wire-bytes : :fixnum) (split-merkle-wire-bytes : :fixnum)
   (split-merkle-wire-gain : :flonum) (cross-arch-e-iso-rejected? : :boolean)
   (honest-wide-mounted-zero-gpu? : :boolean) (honest-tie-quarantined? : :boolean)
   (honest-false-slashes : :fixnum) (byzantine-slashed? : :boolean)
   (byzantine-slashed-bond : :fixnum) (byzantine-mounts : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#federated-handoff-mesh-receipt)

(defstruct %shadow-refine-task
  ((job : elastic-refinement-job) (slab : physical-expert-slab)
   (target-gen : :fixnum) (cold-seal : :integer)
   (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
   (qg : q2-eora-matrix) (qu : q2-eora-matrix) (qd : q2-eora-matrix)
   (warm-err : :flonum) (eora-err : :flonum))
  final: #t)

(def (edvm-matrix-frobenius-sq-err (qm : q2-eora-matrix) (exact-f32 : :f32vector)) => :flonum
  (let* ((rec (dequant-q2-eora-matrix-f32 qm))
         (n   (fxmin (f32vector-length rec) (f32vector-length exact-f32))))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n) acc
        (let ((d (fl- (f32vector-ref rec i) (f32vector-ref exact-f32 i))))
          (lp (fx+ i 1) (fl+ acc (fl* d d))))))))

(def (%clone-shadow-q2 (qm : q2-eora-matrix)) => q2-eora-matrix
  (using (m qm :- q2-eora-matrix)
    (make-q2-eora-matrix m.rows m.cols m.n-blocks 0 m.q2-u8 #f #f m.seal-u64)))

;; ── 1. Lock-Free Multi-Core Shadow `EoRA` Refinement + ABA Generation Commit ──

(def (edvm-run-concurrent-async-eora-refinement!
       (store : physical-elastic-moe-store)
       worker-lanes:            (lanes-opt #f)
       midflight-interleave-fn: (midflight-fn #f)
       proto:                   (proto EdvmFederatedAsyncRefinementMeshProto.))
  => concurrent-eora-refinement-receipt
  (using (st store :- physical-elastic-moe-store)
    (let* ((jobs (let ((q st.refinement-queue)) (set! st.refinement-queue '()) q))
           (extracted '())
           (pre-stale 0))
      ;; Phase 1: Snapshot immutable Q2 slabs & sealed cold exact weights (zero shared scratch)
      (for-each
        (lambda (jb)
          (using (j (:- jb elastic-refinement-job) :- elastic-refinement-job)
            (let ((sl (physical-elastic-moe-slab-ref store j.layer j.eid)))
              (if (not (physical-expert-slab? sl))
                (begin (set! pre-stale (fx+ pre-stale 1))
                       (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1)))
                (using (s sl :- physical-expert-slab)
                  (if (or (not (fx= s.generation j.target-gen))
                          (not (eq? s.tier 'q2-eora))
                          (not (q2-eora-matrix? s.q2-gate))
                          (not (q2-eora-matrix? s.q2-up))
                          (not (q2-eora-matrix? s.q2-down))
                          ;; Shannon Q4-dominance preflight: skip cold disk I/O if sub-threshold matrix cannot admit rank >= 1
                          (not (elastic-slab-eora-rank-admissible?
                                 (q2-eora-matrix-n-blocks s.q2-gate)
                                 (q2-eora-matrix-rows s.q2-gate)
                                 (q2-eora-matrix-cols s.q2-gate) 1 4)))
                    (begin (set! pre-stale (fx+ pre-stale 1))
                           (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1)))
                    (let-values (((ok? wg wu wd) (physical-elastic-read-cold-alloc! store sl)))
                      (if (not ok?)
                        (begin (set! pre-stale (fx+ pre-stale 1))
                               (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1)))
                        (let* ((qg (%clone-shadow-q2 s.q2-gate))
                               (qu (%clone-shadow-q2 s.q2-up))
                               (qd (%clone-shadow-q2 s.q2-down))
                               (w0 (fl+ (edvm-matrix-frobenius-sq-err qg wg)
                                        (fl+ (edvm-matrix-frobenius-sq-err qu wu)
                                             (edvm-matrix-frobenius-sq-err qd wd)))))
                          (set! extracted
                            (cons (make-%shadow-refine-task
                                    j sl j.target-gen s.cold-seal-u64 wg wu wd qg qu qd w0 w0)
                                  extracted)))))))))))
        jobs)
      (let* ((task-v  (list->vector (reverse extracted)))
             (n-tasks (vector-length task-v))
             (n-lanes (fxmax 1 (fxmin (fxmax 1 n-tasks)
                                      (if (fixnum? lanes-opt) (:- lanes-opt :fixnum)
                                        (:- (.@ proto default-refiner-lanes) :fixnum)))))
             (cursor  (make-atomic-fxbox 0))
             (wkrs    (make-vector n-lanes #f)))
        (when (fx> n-tasks 0) (%frm-tel! 0 n-tasks))
        ;; Phase 2: True Multi-Core `HostThreadCap.` Refiner Lanes (`0` mutexes, `0` tearing)
        (when (fx> n-tasks 0)
          (let spawn-lp ((lid 0))
            (when (fx< lid n-lanes)
              (vector-set! wkrs lid
                (host-thread-spawn/name
                  (string->symbol (string-append "edvm-eora-refiner-" (number->string lid)))
                  (lambda ()
                    (let wlp ()
                      (let ((idx (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
                        (when (fx< idx n-tasks)
                          (using (tk (:- (vector-ref task-v idx) %shadow-refine-task) :- %shadow-refine-task)
                            (using (j tk.job :- elastic-refinement-job)
                              (fit-eora-residual! tk.qg tk.wg 0 j.req-rank iters: j.iters enforce-q4-bound?: #t)
                              (fit-eora-residual! tk.qu tk.wu 0 j.req-rank iters: j.iters enforce-q4-bound?: #t)
                              (fit-eora-residual! tk.qd tk.wd 0 j.req-rank iters: j.iters enforce-q4-bound?: #t)
                              (set! tk.eora-err
                                (fl+ (edvm-matrix-frobenius-sq-err tk.qg tk.wg)
                                     (fl+ (edvm-matrix-frobenius-sq-err tk.qu tk.wu)
                                          (edvm-matrix-frobenius-sq-err tk.qd tk.wd))))))
                          (wlp)))))))
              (spawn-lp (fx+ lid 1))))
          ;; Optional concurrent foreground inference / tier-mutation interleave while refiners execute!
          (when (procedure? midflight-fn) (midflight-fn))
          (let join-lp ((lid 0))
            (when (fx< lid n-lanes) (host-thread-join! (vector-ref wkrs lid)) (join-lp (fx+ lid 1)))))
        (when (and (fx= n-tasks 0) (procedure? midflight-fn)) (midflight-fn))
        ;; Phase 3: ABA Generation- & Cold-Seal-Fenced Atomic Publication
        (let clp ((i 0) (inst 0) (stale pre-stale) (aba-ow 0) (w-sum 0.0) (e-sum 0.0) (seals-ok? #t))
          (if (fx>= i n-tasks)
            (begin
              (when (fx> inst 0) (%frm-tel! 1 inst))
              (when (fx> stale 0) (%frm-tel! 2 stale))
              (when (and (fx> inst 0) (fl< e-sum w-sum)) (%frm-tel! 3 inst))
              (make-concurrent-eora-refinement-receipt
                n-lanes (length jobs) inst stale aba-ow w-sum e-sum
                (or (fx= inst 0) (fl< e-sum w-sum)) seals-ok?))
            (using (tk (:- (vector-ref task-v i) %shadow-refine-task) :- %shadow-refine-task)
              (using (s tk.slab :- physical-expert-slab)
                (let ((sok? (and (verify-q2-eora-matrix-seal? tk.qg)
                                 (verify-q2-eora-matrix-seal? tk.qu)
                                 (verify-q2-eora-matrix-seal? tk.qd))))
                  (if (and sok? s.seal-valid?
                           (fx= s.generation tk.target-gen)
                           (eq? s.tier 'q2-eora)
                           (= s.cold-seal-u64 tk.cold-seal))
                    (begin
                      (set! s.q2-gate tk.qg) (set! s.q2-up tk.qu) (set! s.q2-down tk.qd)
                      (set! st.eora-fits (fx+ st.eora-fits 3))
                      (elastic-slab-record-telemetry! 1 3)
                      (set! st.refinements-installed (fx+ st.refinements-installed 1))
                      (clp (fx+ i 1) (fx+ inst 1) stale aba-ow
                           (fl+ w-sum tk.warm-err) (fl+ e-sum tk.eora-err) (and seals-ok? sok?)))
                    (begin
                      (set! st.refinements-stale-rejected (fx+ st.refinements-stale-rejected 1))
                      (clp (fx+ i 1) inst (fx+ stale 1) aba-ow w-sum e-sum (and seals-ok? sok?)))))))))))))

;; ── 2. Dual-Track `Split-Merkle` `EMUU-KV` + Tri-Silicon Byzantine `E_univ` Mesh

(def (edvm-run-federated-split-merkle-and-byzantine-handoff!
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq)
       (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)
       (peer-canonical-pool : emuu-canonical-pool)
       producer-model (producer-seq : emmu-seq)
       (tx-fed : epistemic-federation-runtime)
       honest-wide-model (honest-wide-mf : edvm-seq-manifold)
       (honest-wide-sgpt : sgpt-plasticity-runtime) (rx-wide-fed : epistemic-federation-runtime)
       honest-tie-model (honest-tie-mf : edvm-seq-manifold)
       (honest-tie-sgpt : sgpt-plasticity-runtime) (rx-tie-fed : epistemic-federation-runtime)
       byzantine-target-model (byz-mf : edvm-seq-manifold)
       (byz-sgpt : sgpt-plasticity-runtime) (rx-byz-fed : epistemic-federation-runtime)
       (route-key : :symbol) (fwht-lanes : :vector)
       (premise-clause : :fixnum) (pos : :fixnum) (tok : :fixnum)
       model-epoch: (m-ep 1) plasticity-epoch: (p-ep 1)
       proto: (proto EdvmFederatedAsyncRefinementMeshProto.))
  => federated-handoff-mesh-receipt
  (let* ((tpb     (:- (.@ proto default-tokens-per-block) :fixnum))
         (mdig-b  (:- (.@ proto default-merkle-digest-bytes) :fixnum))
         (stake   (:- (.@ proto default-stake-bond) :fixnum))
         (pkt     (emuu-split-merkle-build-delta-packet
                    src-arena src-seq peer-canonical-pool m-ep p-ep tpb mdig-b))
         (hyd-ok? (emuu-split-merkle-hydrate-cut! dst-arena dst-seq peer-canonical-pool pkt))
         (bit-eq? (and hyd-ok? (emuu-seqs-bit-identical? src-arena src-seq dst-arena dst-seq)))
         (iso-v   (edvm-attempt-cross-arch-isomorphic-cut! tx-fed rx-wide-fed 'hetero-iso-probe 0 0 1))
         (iso-rj? (not (fed-ingress-verdict-mounted? iso-v)))
         ;; Emit `Tier-C` cross-silicon adjudicated `E_univ` cartridges (`tier0-ascent?: #f`)
         (c-wide  (edvm-emit-neural-lemma-cartridge!
                    producer-model producer-seq tx-fed rx-wide-fed 'honest-hbm-peer 1 1 2
                    route-key fwht-lanes premise-clause pos tok tier0-ascent?: #f))
         (m-wide  (edvm-graduate-cartridge-to-peer!
                    honest-wide-model honest-wide-mf honest-wide-sgpt rx-wide-fed c-wide 'honest-hbm-peer
                    observed-diff-opt: (:- (.@ proto default-honest-wide-diff-milli) :fixnum)
                    stake-bond-opt: stake))
         (c-tie0  (edvm-emit-neural-lemma-cartridge!
                    producer-model producer-seq tx-fed rx-tie-fed 'honest-cube-tie-peer 2 2 2
                    route-key fwht-lanes premise-clause pos tok tier0-ascent?: #f))
         (c-tie   (using (ct c-tie0 :- emitted-lemma-cartridge)
                    (make-emitted-lemma-cartridge
                      ct.producer-arch ct.route-key ct.fwht-lanes ct.premise-clause
                      ct.query-pos ct.query-tok ct.winner-token ct.risk-lcb-mnats
                      (:- (.@ proto default-honest-tie-margin-milli) :fixnum)
                      ct.canonical-recipe ct.attested-digest ct.lane ct.arena-offset
                      ct.frame-bytes ct.seq-generation)))
         (m-tie   (edvm-graduate-cartridge-to-peer!
                    honest-tie-model honest-tie-mf honest-tie-sgpt rx-tie-fed c-tie 'honest-cube-tie-peer
                    observed-diff-opt: (:- (.@ proto default-honest-tie-diff-milli) :fixnum)
                    stake-bond-opt: stake))
         (c-byz   (edvm-emit-neural-lemma-cartridge!
                    producer-model producer-seq tx-fed rx-byz-fed 'adversarial-byz-peer 3 3 2
                    route-key fwht-lanes premise-clause pos tok tier0-ascent?: #f))
         (m-byz   (edvm-graduate-cartridge-to-peer!
                    byzantine-target-model byz-mf byz-sgpt rx-byz-fed c-byz 'adversarial-byz-peer
                    observed-diff-opt: (:- (.@ proto default-byzantine-diff-milli) :fixnum)
                    stake-bond-opt: stake))
         (hon-sl  (fx+ (if (fx> (graduated-peer-mount-receipt-slashed-bond m-wide) 0) 1 0)
                       (if (fx> (graduated-peer-mount-receipt-slashed-bond m-tie) 0) 1 0)))
         (byz-mnt (if (graduated-peer-mount-receipt-mounted-zero-gpu? m-byz) 1 0)))
    (when bit-eq? (%frm-tel! 4 1))
    (when (graduated-peer-mount-receipt-mounted-zero-gpu? m-wide) (%frm-tel! 5 1))
    (when (eq? (graduated-peer-mount-receipt-verdict m-byz) 'slash-byzantine) (%frm-tel! 6 1))
    (make-federated-handoff-mesh-receipt
      hyd-ok? bit-eq?
      (emuu-split-merkle-cut-packet-monolithic-wire-bytes pkt)
      (emuu-split-merkle-cut-packet-split-merkle-wire-bytes pkt)
      (emuu-split-merkle-cut-packet-shannon-wire-gain pkt)
      iso-rj?
      (graduated-peer-mount-receipt-mounted-zero-gpu? m-wide)
      (and (eq? (graduated-peer-mount-receipt-verdict m-tie) 'tie-reanchor-one-wave)
           (fx= (graduated-peer-mount-receipt-gpu-waves m-tie) 1))
      hon-sl
      (eq? (graduated-peer-mount-receipt-verdict m-byz) 'slash-byzantine)
      (graduated-peer-mount-receipt-slashed-bond m-byz)
      byz-mnt)))

(def (edvm-recertify-federated-refinement-policy!
       (obl-table-5 : :t) (new-refiner-lanes : :fixnum) (new-stake-bond : :fixnum)
       (proto EdvmFederatedAsyncRefinementMeshProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-federation-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (disch   (if (and (fx>= new-refiner-lanes 1) (fx> new-stake-bond 0)) pend-m 0))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m disch))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (%frm-tel! 7 1))
    (values ok? pend-m cert)))
