;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree-core
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Contract Prototype, Lock-Free 128B `still` Telemetry, Typed Records,
;;; `JEPA` Free-Energy & `:gerbil-ascent` Taint Pre-Pruning, Frontier COW
;;; Layer Sync, and `1/5` `LeanPoo` Selective Recertification (< 400 LOC).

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
        (only-in :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
                 kv-slot-bytes mla-slot-bytes)
        (only-in :tao3k/kontinuum/runtime/jepa/world-contracts
                 jepa-variational-step-free-energy-milli)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/ops/tensor-batch-ops
                 row-block-shard-bounds matvec-rows-offset-batch-f32!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join!
                 host-thread-current hermetic-virtual-thread?)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset vocab-bitset?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/action-rollout-planner
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        "./manifold-state.ss")

(export
  EdvmSpeculativeEpistemicTreeProto.
  default-speculative-tree-telemetry-sink
  speculative-epistemic-tree-metrics
  reset-speculative-epistemic-tree-metrics!
  speculative-tree-record-telemetry!
  (struct-out speculative-tree-node)
  (struct-out speculative-epistemic-tree-receipt)
  speculative-tree-mask-active?
  speculative-tree-hoisted-weight-passes
  speculative-tree-sync-frontier-layer!
  speculative-tree-exec-raw-moe-group!
  speculative-tree-exec-shared-ffn-batch!
  edvm-prune-speculative-tree-jepa
  edvm-recertify-speculative-tree-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EdvmSpeculativeEpistemicTreeProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                  'edvm-zero-copy-speculative-epistemic-tree
  implementation-name:           'emuu-cow-jepa-pruned-single-superwave-tree-verifier
  zero-ulp-exact?:               #t
  default-max-frontier-nodes:    16
  default-max-tree-depth:        5
  default-free-energy-cap-milli: 12000
  default-risk-weight-milli:     200
  default-info-weight-milli:     50
  proof-full-mask:               #b11111
  proof-spec-tree-touch:         #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EdvmSpeculativeEpistemicTreeProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-max-frontier-nodes) :fixnum) 1)
           (fx>= (:- (.@ m default-max-tree-depth) :fixnum) 1)
           (fx>  (:- (.@ m default-free-energy-cap-milli) :fixnum) 0)))
    (.defmethod (engine-capabilities (m (prototype EdvmSpeculativeEpistemicTreeProto.)))
      (qualifier (policy-append))
      '(zero-copy-emuu-kv-cow-tree-forking
        jepa-free-energy-and-ascent-taint-prewave-pruning
        single-superwave-topological-shared-expert-verification
        zero-ulp-greedy-and-grammar-masked-prefix-collapse
        instant-zero-zombie-cow-branch-reclamation))))

(force-object EdvmSpeculativeEpistemicTreeProto.)

(def +spec-tree-tel-slots+
  '((tree-waves-executed . 0) (jepa-pruned-branches . 1) (taint-or-dred-pruned . 2)
    (surviving-nodes-verified . 3) (accepted-tokens-emitted . 4)
    (shared-expert-coalesced-evals . 5) (rejected-cow-seqs-reclaimed . 6)
    (selective-policy-recerts . 7) (hoisted-batch-matvec-dispatches . 8)
    (smp-row-block-waves . 9) (batched-gqa-layer-waves . 10)
    (batched-lmhead-waves . 11) (persistent-pool-helper-spawns . 12)
    (arena-warm-reuses . 13) (arena-layer-allocs-avoided . 14)
    (batched-mla-layer-waves . 15) (flat-kv-scratch-reuses . 16)))

(def default-speculative-tree-telemetry-sink
  (make-still-telemetry-sink
    17 '(stree-waves-executed stree-jepa-pruned stree-taint-pruned stree-nodes-verified
         stree-accepted-tokens stree-shared-expert-coalesced stree-cow-reclaimed
         stree-selective-recerts stree-hoisted-batches stree-smp-row-waves
         stree-batched-gqa-waves stree-batched-lmhead-waves stree-pool-helper-spawns
         stree-arena-warm-reuses stree-arena-layer-allocs-avoided
         stree-batched-mla-waves stree-flat-kv-scratch-reuses)))

(def (speculative-tree-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 17) (fx> delta 0))
    (telemetry-sink-record-slot! default-speculative-tree-telemetry-sink slot delta))
  (void))

(def (%stree-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-speculative-tree-telemetry-sink slot))) s))

(def (reset-speculative-epistemic-tree-metrics!) => :void
  (telemetry-sink-reset! default-speculative-tree-telemetry-sink) (void))

(def (speculative-epistemic-tree-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%stree-tel-ref (cdr kv)))) +spec-tree-tel-slots+))

(defstruct speculative-tree-node
  ((node-id : :fixnum) (parent-id : :fixnum) (draft-token : :fixnum)
   (action-code : :fixnum) (clause-id : :fixnum) (step-risk-mnats : :fixnum) (grammar-mask : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#speculative-tree-node)

(defstruct speculative-epistemic-tree-receipt
  ((accepted-tokens : :list) (accepted-logits-fnv64 : :list) (accepted-count : :fixnum)
   (candidate-nodes : :fixnum) (surviving-nodes : :fixnum)
   (jepa-pruned-count : :fixnum) (taint-or-dred-pruned-count : :fixnum)
   (neural-superwaves : :fixnum) (shared-expert-coalesced-evals : :fixnum)
   (copied-prefix-kv-bytes : :fixnum) (reclaimed-cow-seqs : :fixnum) (leaked-cow-seqs : :fixnum)
   (exact-0ulp-mode? : :boolean) (naive-serial-expert-bytes : :integer)
   (physical-shannon-expert-bytes : :integer) (effective-wave-speedup : :flonum) (shannon-tree-gain : :flonum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/edvm#speculative-epistemic-tree-receipt)

(def (speculative-tree-mask-active? mask)
  (or (vocab-bitset? mask) (and (integer? mask) (> mask 0))))

(def (%ensure-writable-blk! (seq : emmu-seq) (bi : :fixnum)) => :fixnum
  (let lp ()
    (when (fx<= (emmu-seq-block-count seq) bi)
      (when (fx< (emmu-seq-append-new-block! seq) 0)
        (error "speculative-epistemic-tree: block allocation exhausted" bi))
      (lp)))
  (emmu-seq-ensure-writable-block! seq bi))

(def (%copy-arena-slice! (arena : emmu-slab-arena) (src-bid : :fixnum) (dst-bid : :fixnum)
                         (off : :fixnum) (len : :fixnum)) => :void
  (when (and (fx>= src-bid 0) (fx>= dst-bid 0) (not (fx= src-bid dst-bid)) (fx> len 0))
    (let* ((bpb (emmu-slab-arena-bytes-per-block arena))
           (sbf (make-u8vector bpb 0)) (dbf (make-u8vector bpb 0)))
      (when (fx<= (fx+ off len) bpb)
        (emmu-slab-read-bytes! arena src-bid sbf 0 bpb)
        (emmu-slab-read-bytes! arena dst-bid dbf 0 bpb)
        (subu8vector-move! sbf off (fx+ off len) dbf off)
        (emmu-slab-write-bytes! arena dst-bid dbf 0 bpb))))
  (void))

(def (speculative-tree-sync-frontier-layer! m (l : :fixnum) lw (p-seq : emmu-seq) (c-seq : emmu-seq)
                                            (base-pos : :fixnum) (p-pos : :fixnum)) => :void
  (let ((pmf (seq-edvm-manifold p-seq)) (cmf (seq-edvm-manifold c-seq)))
    (when (and pmf cmf) (edvm-manifold-sync-parent-layer! pmf cmf l base-pos p-pos)))
  (let ((arena (emmu-seq-arena p-seq)) (tpb (fxmax 1 (model-tokens-per-block m))))
    (when (emmu-slab-arena? arena)
      (if (fx= (layer-weights-kind lw) +layer-linear-ssm+)
        (let ((ssm-sb (model-ssm-snapshot-bytes m)))
          (when (fx> ssm-sb 0)
            (if (not (fx= (model-ssm-decoupled m) 0))
              (let ((pool (emmu-slab-arena-ssm-pool arena))
                    (offs (model-prop m 'layer-ssm-offsets #f))
                    (psid (emmu-seq-ssm-slot-id p-seq)))
                (when (and (emmu-slab-arena? pool) (fx>= psid 0) offs (fx< l (vector-length offs)))
                  (let ((csid (emmu-seq-ensure-writable-ssm-slot! c-seq)))
                    (%copy-arena-slice! pool psid csid (vector-ref offs l) ssm-sb))))
              (let ((offs (model-prop m 'layer-slab-offsets #f)) (bi (fxquotient p-pos tpb)))
                (when (and offs (fx< l (vector-length offs)))
                  (%copy-arena-slice! arena (emmu-seq-block-at p-seq bi)
                                      (%ensure-writable-blk! c-seq bi) (vector-ref offs l) ssm-sb))))))
        (let* ((kvdt  (model-kv-dtype m))
               (sk    (model-state-kind m))
               (sb    (if (fx= sk +state-mla-latent+)
                        (mla-slot-bytes (model-mla-latent-dim m) kvdt)
                        (kv-slot-bytes  (model-prop m 'kv-dim) kvdt)))
               (offs  (model-prop m 'layer-slab-offsets #f))
               (lbase (if (and offs (fx< l (vector-length offs))) (vector-ref offs l) (* l tpb sb))))
          (when (fx> sb 0)
            (let tlp ((t base-pos))
              (when (fx<= t p-pos)
                (let* ((bi (fxquotient t tpb)) (si (fxmodulo t tpb)) (pbid (emmu-seq-block-at p-seq bi)))
                  (when (fx>= pbid 0)
                    (let ((cbid (%ensure-writable-blk! c-seq bi)))
                      (%copy-arena-slice! arena pbid cbid (fx+ lbase (fx* si sb)) sb))))
                (tlp (fx+ t 1)))))))))
  (void))

(def (speculative-tree-hoisted-weight-passes (m : :fixnum)) => :fixnum
  (if (fx<= m 0) 0 (fxquotient (fx+ m 7) 8)))

(def (%hoisted-matvec-smp! (w : :f32vector) (w-off : :fixnum)
                           (xbs : :vector) (outs : :vector)
                           (m : :fixnum) (rows : :fixnum) (cols : :fixnum)
                           (smp-w : :fixnum)) => :void
  (when (and (fx> m 0) (fx> rows 0))
    (speculative-tree-record-telemetry! 8 1)
    (let ((eff-w (if (and (fx> smp-w 1) (fx>= rows 32)
                          (not (hermetic-virtual-thread? (host-thread-current))))
                   (fxmin smp-w (fxmax 1 (fxquotient rows 16)))
                   1)))
      (if (fx<= eff-w 1)
        (matvec-rows-offset-batch-f32! w w-off xbs outs m cols 0 rows (make-f64vector 12 0.0))
        (let* ((nh (fx- eff-w 1))
               (hs (make-vector nh #f)))
          (speculative-tree-record-telemetry! 9 1)
          (let slp ((k 1))
            (when (fx< k eff-w)
              (let-values (((r0 r1) (row-block-shard-bounds rows eff-w k)))
                (vector-set! hs (fx- k 1)
                  (host-thread-spawn/name
                    (string->symbol (string-append "edvm-stree-rb-" (number->string k)))
                    (lambda ()
                      (matvec-rows-offset-batch-f32!
                        w w-off xbs outs m cols r0 r1 (make-f64vector 12 0.0))))))
              (slp (fx+ k 1))))
          (let-values (((r0 r1) (row-block-shard-bounds rows eff-w 0)))
            (matvec-rows-offset-batch-f32!
              w w-off xbs outs m cols r0 r1 (make-f64vector 12 0.0)))
          (let jlp ((i 0))
            (when (fx< i nh)
              (let ((th (vector-ref hs i)))
                (when th (host-thread-join! th)))
              (jlp (fx+ i 1))))))))
  (void))

(def (speculative-tree-exec-raw-moe-group! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector) (eid : :fixnum)
                                           (xbs : :vector) (gbs : :vector) (ubs : :vector) (abs : :vector)
                                           (outs : :vector) (m : :fixnum) (hdim : :fixnum) (moed : :fixnum)
                                           (act-fn : :procedure)
                                           smp-workers: (smp-w : :fixnum := 1)) => :void
  (let ((b1 (fx* eid (fx* moed hdim))) (b3 (fx* eid (fx* hdim moed))))
    (%hoisted-matvec-smp! wg b1 xbs gbs m moed hdim smp-w)
    (%hoisted-matvec-smp! wu b1 xbs ubs m moed hdim smp-w)
    (let jlp ((j 0))
      (when (fx< j m)
        (act-fn (vector-ref gbs j) (vector-ref ubs j) (vector-ref abs j) moed)
        (jlp (fx+ j 1))))
    (%hoisted-matvec-smp! wd b3 abs outs m hdim moed smp-w))
  (void))

(def (speculative-tree-exec-shared-ffn-batch! (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
                                              (xbs : :vector) (outs : :vector)
                                              (m : :fixnum) (hdim : :fixnum) (ffnd : :fixnum)
                                              (act-fn : :procedure)
                                              smp-workers: (smp-w : :fixnum := 1)) => :void
  (when (and (fx> m 0) (fx> ffnd 0))
    (let ((gbs (make-vector m #f)) (ubs (make-vector m #f)) (abs (make-vector m #f)))
      (let ilp ((j 0))
        (when (fx< j m)
          (vector-set! gbs j (make-f32vector ffnd 0.0))
          (vector-set! ubs j (make-f32vector ffnd 0.0))
          (vector-set! abs j (make-f32vector ffnd 0.0))
          (ilp (fx+ j 1))))
      (%hoisted-matvec-smp! wg 0 xbs gbs m ffnd hdim smp-w)
      (%hoisted-matvec-smp! wu 0 xbs ubs m ffnd hdim smp-w)
      (let alp ((j 0))
        (when (fx< j m)
          (act-fn (vector-ref gbs j) (vector-ref ubs j) (vector-ref abs j) ffnd)
          (alp (fx+ j 1))))
      (%hoisted-matvec-smp! wd 0 abs outs m hdim ffnd smp-w)))
  (void))

(def (edvm-prune-speculative-tree-jepa
       (nodes : :list)
       jepa-runtime:    (jrt #f)
       seq-manifold:    (mf #f)
       initial-latent:  (z-init #f)
       goal-latent:     (z-goal #f)
       max-frontier:    (max-front-opt #f)
       max-depth:       (max-depth-opt #f)
       free-energy-cap: (fe-cap-opt #f)
       proto:           (proto EdvmSpeculativeEpistemicTreeProto.))
  (when (null? nodes)
    (error "edvm-prune-speculative-tree-jepa: speculative tree requires at least root node"))
  (let* ((nvec    (list->vector nodes)) (n (vector-length nvec))
         (mfront  (fxmax 1 (or max-front-opt (:- (.@ proto default-max-frontier-nodes) :fixnum))))
         (mdepth  (fxmax 1 (or max-depth-opt (:- (.@ proto default-max-tree-depth) :fixnum))))
         (fecap   (fxmax 1 (or fe-cap-opt    (:- (.@ proto default-free-energy-cap-milli) :fixnum))))
         (rw      (:- (.@ proto default-risk-weight-milli) :fixnum))
         (iw      (:- (.@ proto default-info-weight-milli) :fixnum))
         (peng    (and (jepa-world-runtime? jrt) (jepa-world-runtime-provenance-engine jrt)))
         (depths  (make-s32vector n -1)) (latents (make-vector n #f))
         (dists   (make-s32vector n 0))  (status  (make-vector n 'pending))
         (z0      (and (jepa-world-runtime? jrt) (f32vector? z-init) (jepa-world-project-latent jrt z-init)))
         (zg      (and (jepa-world-runtime? jrt) (f32vector? z-goal) (jepa-world-project-latent jrt z-goal))))
    (let ((root (:- (vector-ref nvec 0) speculative-tree-node)))
      (unless (and (fx= (speculative-tree-node-node-id root) 0) (fx= (speculative-tree-node-parent-id root) -1))
        (error "edvm-prune-speculative-tree-jepa: node 0 must be root with parent-id -1" root))
      (s32vector-set! depths 0 0) (vector-set! status 0 'admitted)
      (when (and z0 zg)
        (vector-set! latents 0 z0)
        (s32vector-set! dists 0 (jepa-world-energy-distance-milli jrt z0 zg))))
    (let lp ((i 1) (kept 1) (jepa-pruned 0) (taint-pruned 0))
      (if (fx>= i n)
        (let collect ((k 0) (surv-rev '()) (remap (make-s32vector n -1)) (new-idx 0))
          (if (fx>= k n)
            (values (reverse surv-rev) jepa-pruned taint-pruned)
            (if (not (eq? (vector-ref status k) 'admitted))
              (collect (fx+ k 1) surv-rev remap new-idx)
              (let* ((nd (:- (vector-ref nvec k) speculative-tree-node))
                     (np (if (fx= k 0) -1 (s32vector-ref remap (speculative-tree-node-parent-id nd)))))
                (s32vector-set! remap k new-idx)
                (collect (fx+ k 1)
                         (cons (make-speculative-tree-node
                                 new-idx np (speculative-tree-node-draft-token nd)
                                 (speculative-tree-node-action-code nd) (speculative-tree-node-clause-id nd)
                                 (speculative-tree-node-step-risk-mnats nd) (speculative-tree-node-grammar-mask nd))
                               surv-rev)
                         remap (fx+ new-idx 1))))))
        (let* ((nd (:- (vector-ref nvec i) speculative-tree-node))
               (pid (speculative-tree-node-parent-id nd)) (cid (speculative-tree-node-clause-id nd)))
          (unless (and (fx= (speculative-tree-node-node-id nd) i) (fx>= pid 0) (fx< pid i))
            (error "edvm-prune-speculative-tree-jepa: topological parent-id invariant violated" i pid))
          (let* ((pstat  (vector-ref status pid))
                 (d      (fx+ (s32vector-ref depths pid) 1))
                 (taint? (and (fx> cid 0)
                              (or (and (edvm-seq-manifold? mf) (edvm-manifold-clause-retracted? mf cid))
                                  (and (jepa-ascent-provenance-engine? peng)
                                       (or (jepa-ascent-clause-dred-retracted? peng cid)
                                           (jepa-ascent-clause-unendorsed-tainted? peng cid)))))))
            (cond
              ((or (eq? pstat 'taint-pruned) taint?)
               (vector-set! status i 'taint-pruned)
               (lp (fx+ i 1) kept jepa-pruned (fx+ taint-pruned 1)))
              ((or (not (eq? pstat 'admitted)) (fx>= kept mfront) (fx> d mdepth))
               (vector-set! status i 'jepa-pruned)
               (lp (fx+ i 1) kept (fx+ jepa-pruned 1) taint-pruned))
              ((and (jepa-world-runtime? jrt) z0 zg (f32vector? (vector-ref latents pid)))
               (let* ((zp  (vector-ref latents pid))
                      (zn  (jepa-world-predict-next-latent jrt zp (speculative-tree-node-action-code nd)))
                      (gd  (jepa-world-energy-distance-milli jrt zn zg))
                      (ig  (fxmax 0 (fx- (s32vector-ref dists pid) gd)))
                      (sfe (jepa-variational-step-free-energy-milli
                             gd (fxmax 0 (speculative-tree-node-step-risk-mnats nd)) ig rw iw)))
                 (if (fx> sfe fecap)
                   (begin (vector-set! status i 'jepa-pruned)
                          (lp (fx+ i 1) kept (fx+ jepa-pruned 1) taint-pruned))
                   (begin (s32vector-set! depths i d) (vector-set! latents i zn) (s32vector-set! dists i gd)
                          (vector-set! status i 'admitted)
                          (lp (fx+ i 1) (fx+ kept 1) jepa-pruned taint-pruned)))))
              (else
               (s32vector-set! depths i d) (vector-set! status i 'admitted)
               (lp (fx+ i 1) (fx+ kept 1) jepa-pruned taint-pruned)))))))))

(def (edvm-recertify-speculative-tree-policy!
       (obl-table-5 : :t) (new-max-frontier : :fixnum)
       (proto EdvmSpeculativeEpistemicTreeProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-spec-tree-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (cert    (formal-proof-kernel-close-pending-mask
                    full-m full-m pend-m (if (fx>= new-max-frontier 1) pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (speculative-tree-record-telemetry! 7 1))
    (values ok? pend-m cert)))
