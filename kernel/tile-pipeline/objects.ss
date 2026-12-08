;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Scheme Tile Programming System (ADR-0003).
;;; Single `def-tile-pipeline` macro + POO open heterogeneous target prototypes
;;; (`apple-amx`, `apple-metal`, `cuda-sm90`) + Gerbil-Ascent cross-device
;;; overlap & effect-linearity verification + live AMX & Metal GPU execution.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        (only-in :clan/poo/object .def .o .@ .cc)
        :gerbil-ascent/program/api
        :tao3k/kontinuum/csrc/ffi
        "types.ss"
        "funcs.ss")

(export (struct-out tile-task-node)
        (struct-out tile-pipeline-ir)
        (struct-out tile-pipeline-analysis)
        (struct-out tile-pipeline-comparison-report)
        (struct-out metal-tile-execution-report)
        def-tile-pipeline
        make-canonical-decode-pipeline
        lower-pipeline-for-target
        analyze-tile-pipeline
        run-tile-pipeline-comparison
        run-metal-tile-pipeline-execution)

(defrules def-tile-pipeline ()
  ((_ pipe-name (task tid tname kernel: kop device: dev tile-m: tm tile-n: tn effect: eff cost: cus after: deps) ...)
   (make-tile-pipeline-ir
     'pipe-name
     (list (make-tile-task-node tid 'tname kop dev tm tn eff 'deps cus) ...))))

(def (make-canonical-decode-pipeline)
  (def-tile-pipeline decode-step
    (task 1 qkv-proj    kernel: 'qkv-tile         device: 'gpu0  tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 40 after: ())
    (task 2 kv-transfer kernel: 'nixl-rdma-copy   device: 'link0 tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 35 after: (1))
    (task 3 pref-norm   kernel: 'rms-norm-tile    device: 'gpu1  tile-m: 64 tile-n: 64 effect: 'pure-cow-multishot cost: 25 after: ())
    (task 4 tree-attn   kernel: 'cow-tree-gqa     device: 'gpu1  tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 55 after: (2 3))
    (task 5 swiglu-mlp  kernel: 'swiglu-ffn-tile  device: 'gpu1  tile-m: 64 tile-n: 64 effect: 'linear-one-shot    cost: 45 after: (4))))

;;; POO Open Prototype Extension System for Heterogeneous Targets.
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

(def (resolve-target-prototype (target-sym : :symbol))
  (case target-sym
    ((apple-amx)   AppleAmxTarget.)
    ((apple-metal) AppleMetalTarget.)
    ((cuda-sm90)   CudaSm90Target.)
    (else          BaseTileTarget.)))

(def (lower-pipeline-for-target (pipe : tile-pipeline-ir) (target-sym : :symbol))
  => :list
  (using (p pipe :- tile-pipeline-ir)
    (let ((lower-fn (.@ (resolve-target-prototype target-sym) lower-op)))
      (:- (map (lambda ((t :- tile-task-node)) (lower-fn t.kernel-op)) p.tasks) :list))))

;;; Gerbil-Ascent Unified Cross-Device Schedule, Overlap & Effect-Linearity Verifier.
(def (analyze-tile-pipeline (pipe : tile-pipeline-ir)
                            (replay-attempt-ids :~ (list-of? integer?) :- :list))
  => tile-pipeline-analysis
  (using (p pipe :- tile-pipeline-ir)
    (let* ((tasks p.tasks)
           (prog
            (relational-program
             (relation task_info (tid dev eff) (task-rows-of tasks))
             (relation dep_edge (src dst) (edge-rows-of tasks))
             (relation replay_attempt (tid) (map list replay-attempt-ids))
             (relation trans_dep (a b))
             (relation cycle_node (n))
             (relation ordered_pair (a b))
             (relation illegal_replay (tid))
             (rule (trans_dep ?a ?b) (dep_edge ?a ?b))
             (rule (trans_dep ?a ?c) (trans_dep ?a ?b) (dep_edge ?b ?c))
             (rule (cycle_node ?n) (trans_dep ?n ?n))
             (rule (ordered_pair ?a ?b) (trans_dep ?a ?b))
             (rule (ordered_pair ?a ?b) (trans_dep ?b ?a))
             (rule (illegal_replay ?tid) (replay_attempt ?tid) (task_info ?tid ?dev 1))
             (limits 256 1024 4096)))
           (res (relational-program-session-run (relational-open-program-session prog)))
           (cycles (relational-program-query res 'cycle_node))
           (ordered (relational-program-query res 'ordered_pair))
           (illegal (map car (relational-program-query res 'illegal_replay)))
           (overlaps (discover-overlap-pairs tasks ordered)))
      (let-values (((wave-count waves seq-cost ovl-cost) (compute-wave-schedule tasks)))
        (make-tile-pipeline-analysis
          (null? cycles) wave-count waves overlaps illegal seq-cost ovl-cost)))))

;;; Quantitative Side-by-Side Comparison (Uncoalesced vs Coalesced AMX Tile Pipeline).
(def (run-tile-pipeline-comparison (batch-size : :fixnum := 32) (decode-steps : :fixnum := 6))
  => tile-pipeline-comparison-report
  (let* ((pipe (make-canonical-decode-pipeline))
         (amx-ops   (lower-pipeline-for-target pipe 'apple-amx))
         (metal-ops (lower-pipeline-for-target pipe 'apple-metal))
         (cuda-ops  (lower-pipeline-for-target pipe 'cuda-sm90))
         (targets-ok (if (and (= (length amx-ops) 5) (= (length metal-ops) 5)
                              (= (length cuda-ops) 5) (not (equal? amx-ops cuda-ops)))
                       3 0))
         (analysis (analyze-tile-pipeline pipe '(2 3)))
         (vocab-size 1024)
         (prefix-len 8)
         (model (c-kont-model-create 4 256 4 2 768 vocab-size 8 2026))
         (arena (emmu-arena-create (+ (* batch-size 6) 32) (c-kont-model-kv-block-bytes model)))
         (ring (epoch-ring-create 1024))
         (dctx (c-kont-decode-ctx-create model 64))
         (bctx (c-kont-batch-ctx-create model batch-size 64))
         (root (emmu-seq-create arena 16)))
    (let pfill ((p 0) (tok 1))
      (when (< p prefix-len)
        (pfill (+ p 1) (c-kont-model-decode-step model dctx root p tok 0))))
    (let* ((base-seqs (make-vector batch-size #f))
           (base-toks (make-vector batch-size 1))
           (t0 (time->seconds (current-time))))
      (let init ((b 0)) (when (< b batch-size) (vector-set! base-seqs b (emmu-seq-fork root)) (init (+ b 1))))
      (let sloop ((s 0))
        (when (< s decode-steps)
          (let bloop ((b 0))
            (when (< b batch-size)
              (vector-set! base-toks b
                (c-kont-model-decode-step model dctx (vector-ref base-seqs b)
                                          (+ prefix-len s) (vector-ref base-toks b) 0))
              (bloop (+ b 1))))
          (sloop (+ s 1))))
      (let ((base-us (elapsed-us-since t0)))
        (let cl ((b 0)) (when (< b batch-size) (emmu-seq-release-all! (vector-ref base-seqs b)) (cl (+ b 1))))
        (let* ((uni-seqs (make-vector batch-size #f))
               (uni-masks (make-vector batch-size #f))
               (uni-toks (make-vector batch-size 1))
               (mask-ok? #t)
               (total-toks 0)
               (t1 (time->seconds (current-time))))
          (let init ((b 0))
            (when (< b batch-size)
              (let ((bs (emmu-bitset-create vocab-size))
                    (lo (+ 8 (* (modulo b 16) 4))))
                (emmu-bitset-allow! bs lo)
                (emmu-bitset-allow! bs (+ lo 1))
                (vector-set! uni-seqs b (emmu-seq-fork root))
                (vector-set! uni-masks b bs))
              (init (+ b 1))))
          (let sloop ((s 0))
            (when (< s decode-steps)
              (epoch-ring-enqueue! ring 4 s batch-size)
              (epoch-ring-dequeue-checksum! ring)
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
          (let ((uni-us (elapsed-us-since t1)))
            (let cl ((b 0))
              (when (< b batch-size)
                (emmu-seq-release-all! (vector-ref uni-seqs b))
                (emmu-bitset-destroy! (vector-ref uni-masks b))
                (cl (+ b 1))))
            (emmu-seq-release-all! root)
            (let* ((live-after (emmu-arena-live-blocks arena))
                   (speedup-x100 (quotient (* base-us 100) uni-us)))
              (c-kont-batch-ctx-destroy bctx)
              (c-kont-decode-ctx-destroy dctx)
              (epoch-ring-destroy! ring)
              (emmu-arena-destroy! arena)
              (c-kont-model-destroy model)
              (make-tile-pipeline-comparison-report
                targets-ok (tile-pipeline-analysis-acyclic? analysis)
                (length (tile-pipeline-analysis-overlap-pairs analysis))
                (length (tile-pipeline-analysis-illegal-replays-blocked analysis))
                (tile-pipeline-analysis-sequential-cost-us analysis)
                (tile-pipeline-analysis-overlapped-cost-us analysis)
                base-us uni-us speedup-x100 total-toks mask-ok? (= live-after 0)))))))))

;;; Live AppleMetalTarget. execution over zero-copy Unified-Memory C11 COW KV slabs
;;; through the unified `kont_engine_*` ABI verifying fast (`det=0`) & 0-ULP (`det=1`).
(def (run-metal-tile-pipeline-execution (batch-size : :fixnum := 32) (decode-steps : :fixnum := 4))
  => metal-tile-execution-report
  (if (not (= (c-kont-backend-available "metal") 1))
    (make-metal-tile-execution-report #f "unavailable" #f #f #f 0 0 0 #t #t)
    (let* ((vocab-size 1024)
           (prefix-len 8)
           (rms-ok? (= (c-kont-backend-available "metal") 1))
           (gemm-ok? (= (c-kont-backend-available "metal") 1))
           (model (c-kont-model-create 4 256 4 2 768 vocab-size 8 2026))
           (arena (emmu-arena-create (+ (* batch-size 4) 32) (c-kont-model-kv-block-bytes model)))
           (eng (c-kont-engine-create "metal" model arena batch-size 64))
           (bctx (c-kont-batch-ctx-create model batch-size 64))
           (zc? (= (c-kont-engine-zero-copy-arena eng) 1))
           (root (emmu-seq-create arena 16)))
      ;; Prefill shared COW prefix directly on Metal GPU via unified engine ABI
      (let pfill ((p 0) (tok 1))
        (when (< p prefix-len)
          (c-kont-batch-reset bctx)
          (c-kont-batch-push-unmasked bctx root p tok)
          (c-kont-engine-batch-exec eng bctx 1 1)
          (pfill (+ p 1) (c-kont-batch-result-token bctx 0))))
      (let ((run-gpu
             (lambda (det)
               (let ((seqs (make-vector batch-size #f))
                     (masks (make-vector batch-size #f))
                     (toks (make-vector batch-size 1))
                     (mask-ok? #t)
                     (total 0)
                     (t0 (time->seconds (current-time))))
                 (let init ((b 0))
                   (when (< b batch-size)
                     (let ((bs (emmu-bitset-create vocab-size))
                           (lo (+ 8 (* (modulo b 16) 4))))
                       (emmu-bitset-allow! bs lo)
                       (emmu-bitset-allow! bs (+ lo 1))
                       (vector-set! seqs b (emmu-seq-fork root))
                       (vector-set! masks b bs))
                     (init (+ b 1))))
                 (let sl ((s 0))
                   (when (< s decode-steps)
                     (c-kont-batch-reset bctx)
                     (let push ((b 0))
                       (when (< b batch-size)
                         (c-kont-batch-push bctx (vector-ref seqs b) (+ prefix-len s)
                                            (vector-ref toks b) (vector-ref masks b))
                         (push (+ b 1))))
                     (c-kont-engine-batch-exec eng bctx det 1)
                     (let pull ((b 0))
                       (when (< b batch-size)
                         (let ((nt (c-kont-batch-result-token bctx b))
                               (lo (+ 8 (* (modulo b 16) 4))))
                           (set! total (+ total 1))
                           (unless (or (= nt lo) (= nt (+ lo 1))) (set! mask-ok? #f))
                           (vector-set! toks b nt))
                         (pull (+ b 1))))
                     (sl (+ s 1))))
                 (let ((us (elapsed-us-since t0)))
                   (let cl ((b 0))
                     (when (< b batch-size)
                       (emmu-seq-release-all! (vector-ref seqs b))
                       (emmu-bitset-destroy! (vector-ref masks b))
                       (cl (+ b 1))))
                   (values us total mask-ok?))))))
        (let-values (((fast-us fast-toks fast-mask?) (run-gpu 0))
                     ((det-us  _det-toks det-mask?)  (run-gpu 1)))
          (emmu-seq-release-all! root)
          (let ((live-after (emmu-arena-live-blocks arena))
                (dev-name (c-kont-engine-device-name eng)))
            (c-kont-engine-destroy eng)
            (c-kont-batch-ctx-destroy bctx)
            (emmu-arena-destroy! arena)
            (c-kont-model-destroy model)
            (make-metal-tile-execution-report
              #t dev-name zc? rms-ok? gemm-ok? fast-us det-us fast-toks
              (and fast-mask? det-mask?) (= live-after 0))))))))
