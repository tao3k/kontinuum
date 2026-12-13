;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Scheme Tile Programming System (ADR-0003).
;;; Single `def-tile-pipeline` macro + POO open heterogeneous target prototypes
;;; (`apple-amx`, `apple-metal`, `cuda-sm90`) + Gerbil-Ascent cross-device
;;; overlap & effect-linearity verification + live AMX & Metal GPU execution.

(import (only-in :clan/poo/object .def .o .@ .cc)
        :gerbil-ascent/program/api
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
        analyze-tile-pipeline)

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
