;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Scheme Tile Programming System (ADR-0003).
;;; Replaces external Python/TVM Kernel DSLs (e.g., TileLang) with a single
;;; Gerbil Scheme metaprogramming macro (`def-tile-pipeline`) + POO open target
;;; prototypes + Gerbil-Ascent cross-device wave/overlap/effect-linearity
;;; verification + direct C11/Accelerate quantitative baseline comparison.

(import (only-in :clan/poo/object .def .o .@ .cc)
        :gerbil-ascent/program/api
        :kontinuum-native/kontinuum-ffi
        "types.ss")

(export (struct-out tile-task-node)
        (struct-out tile-pipeline-ir)
        (struct-out tile-pipeline-analysis)
        (struct-out tile-pipeline-comparison-report)
        def-tile-pipeline
        make-canonical-decode-pipeline
        lower-pipeline-for-target
        analyze-tile-pipeline
        run-tile-pipeline-comparison)

;;; Declarative Scheme metaprogramming macro emitting unified Device Tile IR +
;;; Host Cross-Device Tile Task DAG from one S-expression specification.
(defrules def-tile-pipeline ()
  ((_ pipe-name (task tid tname kernel: kop device: dev tile-m: tm tile-n: tn effect: eff cost: cus after: deps) ...)
   (make-tile-pipeline-ir
     'pipe-name
     (list (make-tile-task-node tid 'tname kop dev tm tn eff 'deps cus) ...))))

;;; Canonical multi-device decode step pipeline uniting intra-tile compute and
;;; cross-device RDMA transfer + pure vs. linear-one-shot effect annotations.
(def (make-canonical-decode-pipeline)
  (def-tile-pipeline decode-step
    (task 1 qkv-proj    kernel: 'qkv-tile         device: 'gpu0  tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 40 after: ())
    (task 2 kv-transfer kernel: 'nixl-rdma-copy   device: 'link0 tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 35 after: (1))
    (task 3 pref-norm   kernel: 'rms-norm-tile    device: 'gpu1  tile-m: 64 tile-n: 64 effect: 'pure-cow-multishot cost: 25 after: ())
    (task 4 tree-attn   kernel: 'cow-tree-gqa     device: 'gpu1  tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 55 after: (2 3))
    (task 5 swiglu-mlp  kernel: 'swiglu-ffn-tile  device: 'gpu1  tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 45 after: (4))))

;;; POO Open Prototype Extension System for Heterogeneous Targets.
;;; New hardware backends extend BaseTileTarget. without modifying core IR!
(.def BaseTileTarget.
  target-id: 'generic-c11
  lower-op: (lambda (op)
              (string->symbol (string-append "c11." (symbol->string op)))))

(.def (AppleAmxTarget. @ BaseTileTarget.)
  target-id: 'apple-amx
  lower-op: (lambda (op)
              (case op
                ((qkv-tile swiglu-ffn-tile) 'amx.cblas-sgemm)
                ((rms-norm-tile)            'amx.pairwise-rmsnorm-0ulp)
                ((cow-tree-gqa)             'amx.cow-slab-gqa)
                ((nixl-rdma-copy)           'amx.unified-mem-zero-copy)
                (else                       'amx.generic-c11))))

(.def (AppleMetalTarget. @ BaseTileTarget.)
  target-id: 'apple-metal
  lower-op: (lambda (op)
              (case op
                ((qkv-tile swiglu-ffn-tile) 'metal.mps-matrix-mul)
                ((rms-norm-tile)            'metal.simdgroup-rmsnorm)
                ((cow-tree-gqa)             'metal.cow-tree-attention)
                ((nixl-rdma-copy)           'metal.blit-shared-event)
                (else                       'metal.compute-dispatch))))

(.def (CudaSm90Target. @ BaseTileTarget.)
  target-id: 'cuda-sm90
  lower-op: (lambda (op)
              (case op
                ((qkv-tile swiglu-ffn-tile) 'cuda.cutlass-wgmma-tma)
                ((rms-norm-tile)            'cuda.warp-rmsnorm-0ulp)
                ((cow-tree-gqa)             'cuda.flashinfer-tree-gqa)
                ((nixl-rdma-copy)           'cuda.nixl-rdma-one-sided)
                (else                       'cuda.mlir-gpu-launch))))

(def (resolve-target-prototype target-sym)
  (case target-sym
    ((apple-amx)   AppleAmxTarget.)
    ((apple-metal) AppleMetalTarget.)
    ((cuda-sm90)   CudaSm90Target.)
    (else          BaseTileTarget.)))

;;; Lower the unified Scheme pipeline IR to any heterogeneous hardware target
;;; via open POO prototype dispatch.
(def (lower-pipeline-for-target pipe target-sym)
  (let* ((proto (resolve-target-prototype target-sym))
         (lower-fn (.@ proto lower-op)))
    (map (lambda (t) (lower-fn (tile-task-node-kernel-op t)))
         (tile-pipeline-ir-tasks pipe))))

(def (device->code dev)
  (case dev
    ((gpu0)  1)
    ((gpu1)  2)
    ((link0) 3)
    ((amx0)  4)
    (else    0)))

(def (effect->code eff)
  (if (eq? eff 'linear-one-shot) 1 0))

;;; Gerbil-Ascent Unified Cross-Device Schedule, Overlap & Effect-Linearity Verifier.
;;;   - Verifies DAG acyclicity (`cycle_node`)
;;;   - Computes transitive dependencies (`trans_dep`) & topological waves (`task_wave`)
;;;   - Discovers concurrent cross-device compute/transfer overlap pairs (`overlap_pair`)
;;;   - Blocks illegal multi-shot continuation replay of `'linear-one-shot` device tasks!
(def (analyze-tile-pipeline pipe replay-attempt-ids)
  (let* ((tasks (tile-pipeline-ir-tasks pipe))
         (task-rows (map (lambda (t)
                           (list (tile-task-node-id t)
                                 (device->code (tile-task-node-device t))
                                 (effect->code (tile-task-node-effect-kind t))))
                         tasks))
         (edge-rows (apply append
                           (map (lambda (t)
                                  (map (lambda (dep) (list dep (tile-task-node-id t)))
                                       (tile-task-node-after-ids t)))
                                tasks)))
         (replay-rows (map (lambda (tid) (list tid)) replay-attempt-ids))
         (prog
          (relational-program
           (relation task_info (tid dev eff) task-rows)
           (relation dep_edge (src dst) edge-rows)
           (relation replay_attempt (tid) replay-rows)

           (relation trans_dep (a b))
           (relation cycle_node (n))
           (relation ordered_pair (a b))
           (relation overlap_pair (a b))
           (relation illegal_replay (tid))

           ;; Transitive dependency closure & cycle detection
           (rule (trans_dep ?a ?b) (dep_edge ?a ?b))
           (rule (trans_dep ?a ?c) (trans_dep ?a ?b) (dep_edge ?b ?c))
           (rule (cycle_node ?n) (trans_dep ?n ?n))

           ;; Ordered pair (either a->b or b->a)
           (rule (ordered_pair ?a ?b) (trans_dep ?a ?b))
           (rule (ordered_pair ?a ?b) (trans_dep ?b ?a))

           ;; Effect Linearity Gate: reject any multi-shot replay of a linear-one-shot task!
           (rule (illegal_replay ?tid)
             (replay_attempt ?tid)
             (task_info ?tid ?dev 1))

           (limits 256 1024 4096)))
         (sess (relational-open-program-session prog))
         (res (relational-program-session-run sess))
         (cycles (relational-program-query res 'cycle_node))
         (ordered (relational-program-query res 'ordered_pair))
         (illegal (map car (relational-program-query res 'illegal_replay)))
         ;; Discover true cross-device overlap pairs: a < b, different devices, unordered!
         (overlaps
          (let outer ((xs tasks) (acc '()))
            (if (null? xs)
              (reverse acc)
              (let ((a (car xs)))
                (outer
                  (cdr xs)
                  (let inner ((ys (cdr xs)) (iacc acc))
                    (if (null? ys)
                      iacc
                      (let ((b (car ys)))
                        (if (and (not (eq? (tile-task-node-device a) (tile-task-node-device b)))
                                 (not (member (list (tile-task-node-id a) (tile-task-node-id b)) ordered)))
                          (inner (cdr ys) (cons (list (tile-task-node-id a) (tile-task-node-id b)) iacc))
                          (inner (cdr ys) iacc))))))))))
         ;; Compute critical-path wave assignments & compare sequential vs overlapped critical path
         (wave-map (make-table))
         (finish-map (make-table)))
    (let compute-waves ((pass 0))
      (when (< pass (+ (length tasks) 1))
        (for-each
          (lambda (t)
            (let* ((deps (tile-task-node-after-ids t))
                   (w (if (null? deps)
                        0
                        (+ 1 (foldl (lambda (d m) (max m (table-ref wave-map d 0))) 0 deps))))
                   (start-t (foldl (lambda (d m) (max m (table-ref finish-map d 0))) 0 deps))
                   (end-t (+ start-t (tile-task-node-cost-us t))))
              (table-set! wave-map (tile-task-node-id t) w)
              (table-set! finish-map (tile-task-node-id t) end-t)))
          tasks)
        (compute-waves (+ pass 1))))
    (let* ((waves (map (lambda (t) (list (tile-task-node-id t) (table-ref wave-map (tile-task-node-id t) 0)))
                       tasks))
           (max-wave (foldl (lambda (w m) (max m (cadr w))) 0 waves))
           (seq-cost (foldl (lambda (t acc) (+ acc (tile-task-node-cost-us t))) 0 tasks))
           (ovl-cost (foldl (lambda (t m) (max m (table-ref finish-map (tile-task-node-id t) 0))) 0 tasks)))
      (make-tile-pipeline-analysis
        (null? cycles)
        (+ max-wave 1)
        waves
        overlaps
        illegal
        seq-cost
        ovl-cost))))

;;; Quantitative Side-by-Side Comparison:
;;;   Baseline: Uncoalesced per-sequence `cblas_sgemv` decode (no batching / no overlap)
;;;   Unified:  Kontinuum `def-tile-pipeline` -> POO 3-target lowering -> Ascent overlap
;;;             & effect-linearity gate -> Coalesced AMX `cblas_sgemm` + C11 RingBuffer
(def (run-tile-pipeline-comparison (batch-size 32) (decode-steps 6))
  (let* ((pipe (make-canonical-decode-pipeline))
         ;; Verify POO open target extensibility across 3 heterogeneous targets
         (amx-ops   (lower-pipeline-for-target pipe 'apple-amx))
         (metal-ops (lower-pipeline-for-target pipe 'apple-metal))
         (cuda-ops  (lower-pipeline-for-target pipe 'cuda-sm90))
         (targets-ok (if (and (= (length amx-ops) 5)
                              (= (length metal-ops) 5)
                              (= (length cuda-ops) 5)
                              (not (equal? amx-ops cuda-ops)))
                       3 0))
         ;; Attempt multi-shot replay on task 2 (linear-one-shot RDMA) and task 3 (pure COW norm)
         ;; -> Ascent MUST block task 2 and allow task 3!
         (analysis (analyze-tile-pipeline pipe '(2 3)))
         ;; Real C11/Accelerate hardware comparison (4L / 256d / 768ffn / 1024v)
         (vocab-size 1024)
         (tokens-per-block 8)
         (prefix-len 8)
         (model (c-kont-model-create 4 256 4 2 768 vocab-size tokens-per-block 2026))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create (+ (* batch-size 6) 32) kv-bytes))
         (ring (c-kont-ring-create 1024))
         (dctx (c-kont-decode-ctx-create model 64))
         (bctx (c-kont-batch-ctx-create model batch-size 64))
         (root (c-kont-seq-create arena 16)))
    ;; Shared prefix prefill (8 tokens -> 1 COW block)
    (let pfill ((p 0) (tok 1))
      (when (< p prefix-len)
        (pfill (+ p 1) (c-kont-model-decode-step model dctx root p tok 0))))

    ;; --- Baseline: Uncoalesced sequential `cblas_sgemv` across B sequences ---
    (let* ((base-seqs (make-vector batch-size #f))
           (base-toks (make-vector batch-size 1))
           (t0 (time->seconds (current-time))))
      (let init ((b 0))
        (when (< b batch-size)
          (vector-set! base-seqs b (c-kont-seq-fork root))
          (init (+ b 1))))
      (let sloop ((s 0))
        (when (< s decode-steps)
          (let bloop ((b 0))
            (when (< b batch-size)
              (let ((nt (c-kont-model-decode-step model dctx (vector-ref base-seqs b)
                                                  (+ prefix-len s) (vector-ref base-toks b) 0)))
                (vector-set! base-toks b nt))
              (bloop (+ b 1))))
          (sloop (+ s 1))))
      (let ((base-us (max 1 (inexact->exact (round (* (- (time->seconds (current-time)) t0) 1000000.0))))))
        (let cleanup ((b 0))
          (when (< b batch-size)
            (c-kont-seq-release-all (vector-ref base-seqs b))
            (cleanup (+ b 1))))

        ;; --- Unified Kontinuum Tile Pipeline: C11 Ring + Coalesced AMX `cblas_sgemm` + Bitset ---
        (let* ((uni-seqs (make-vector batch-size #f))
               (uni-masks (make-vector batch-size #f))
               (uni-toks (make-vector batch-size 1))
               (mask-ok? #t)
               (total-toks 0)
               (t1 (time->seconds (current-time))))
          (let init ((b 0))
            (when (< b batch-size)
              (let ((bs (c-kont-bitset-create vocab-size))
                    (lo (+ 8 (* (modulo b 16) 4))))
                (c-kont-bitset-allow bs lo)
                (c-kont-bitset-allow bs (+ lo 1))
                (vector-set! uni-seqs b (c-kont-seq-fork root))
                (vector-set! uni-masks b bs))
              (init (+ b 1))))
          (let sloop ((s 0))
            (when (< s decode-steps)
              ;; Enqueue tile-pipeline wave command on lock-free C11 SPSC ring
              (c-kont-ring-enqueue ring 4 s batch-size)
              (c-kont-ring-dequeue-checksum ring)
              (c-kont-batch-reset bctx)
              (let push ((b 0))
                (when (< b batch-size)
                  (c-kont-batch-push bctx (vector-ref uni-seqs b)
                                     (+ prefix-len s) (vector-ref uni-toks b)
                                     (vector-ref uni-masks b))
                  (push (+ b 1))))
              (c-kont-batch-exec model bctx 0)
              (let collect ((b 0))
                (when (< b batch-size)
                  (let ((nt (c-kont-batch-result-token bctx b))
                        (lo (+ 8 (* (modulo b 16) 4))))
                    (set! total-toks (+ total-toks 1))
                    (unless (or (= nt lo) (= nt (+ lo 1))) (set! mask-ok? #f))
                    (vector-set! uni-toks b nt))
                  (collect (+ b 1))))
              (sloop (+ s 1))))
          (let ((uni-us (max 1 (inexact->exact (round (* (- (time->seconds (current-time)) t1) 1000000.0))))))
            (let cleanup ((b 0))
              (when (< b batch-size)
                (c-kont-seq-release-all (vector-ref uni-seqs b))
                (c-kont-bitset-destroy (vector-ref uni-masks b))
                (cleanup (+ b 1))))
            (c-kont-seq-release-all root)
            (let* ((live-after (c-kont-arena-live-blocks arena))
                   (speedup-x100 (quotient (* base-us 100) uni-us)))
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-decode-ctx-destroy dctx)
              (c-kont-ring-destroy ring)
              (c-kont-arena-destroy arena)
              (c-kont-model-destroy model)
              (make-tile-pipeline-comparison-report
                targets-ok
                (tile-pipeline-analysis-acyclic? analysis)
                (length (tile-pipeline-analysis-overlap-pairs analysis))
                (length (tile-pipeline-analysis-illegal-replays-blocked analysis))
                (tile-pipeline-analysis-sequential-cost-us analysis)
                (tile-pipeline-analysis-overlapped-cost-us analysis)
                base-us
                uni-us
                speedup-x100
                total-toks
                mask-ok?
                (= live-after 0)))))))))
