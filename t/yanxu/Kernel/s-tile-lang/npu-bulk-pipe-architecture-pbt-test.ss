;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive End-to-End & Adversarial PBT Suite for Tile-Lang NPU
;;; Bulk-Tile + Directed 5-Pipeline Architecture:
;;;   - Pillar 1: Typed 5-tier NPU descriptors, compile-time illegal route/layout
;;;     rejection, Bulk-Tile + Pipe-Channel 5-backend lowering, zero vendor tokens
;;;     in portable IR, and zero `kont_ascend_lane_id`/`PIPE_ALL` in AscendPipe.
;;;   - Pillar 2: Multi-pool SRAM vector budget (`ub/l1/l0a/l0b/l0c`, `db=2`),
;;;     linear directed `SetFlag`/`WaitFlag` + `AllocTensor`/`FreeTensor` +
;;;     `EnQue`/`DeQue` + `CrossCore` deadlock freedom & counterexample rejection.
;;;   - Pillar 3 & 4: `1 AIC : 2 AIV` cooperative dual-core waves for
;;;     `AttentionSuperTileOp.`, `FusedRmsNormSwiGluFfnCrucible.`, and
;;;     `RecurrentGdnTileOp.`, plus `Q4_0`/`Q2_LM64` 256B SIMD bitplane unpack
;;;     prologue targeting FP32 `L0C` (`0-ULP`).
;;;   - Pillar 5: Zero-hardware deterministic 5-Pipe Gantt simulator &
;;;     `POST /v1/tile-crucible/verify-boundary` JSON Gantt export.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o .@ .call .cc .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export npu-bulk-pipe-architecture-pbt-test)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%str-contains? hay needle)
  (and (string? hay) (string? needle) (if (string-contains hay needle) #t #f)))

(def npu-bulk-pipe-architecture-pbt-test
  (test-suite "tile-lang-npu-bulk-pipe-architecture"

    (test-case "Pillar 1: 5-tier NPU descriptors, compile-time redlines & 5-backend Bulk-Tile lowering"
      ;; Valid 5-tier descriptors pass POO type & coherence checks
      (let ((d-gm  (make-checked-npu-tile-desc 'gm  'row-major  16 64 2))
            (d-l1  (make-checked-npu-tile-desc 'l1  'fractal-nz 16 64 2))
            (d-l0a (make-checked-npu-tile-desc 'l0a 'fractal-zz 16 64 2))
            (d-l0b (make-checked-npu-tile-desc 'l0b 'fractal-zn 64 32 2))
            (d-l0c (make-checked-npu-tile-desc 'l0c 'fractal-nz 16 32 4))
            (d-ub  (make-checked-npu-tile-desc 'ub  'contiguous 16 64 2)))
        (check (element? NpuTileDescriptorType d-gm)  => #t)
        (check (element? NpuTileDescriptorType d-l1)  => #t)
        (check (element? NpuTileDescriptorType d-l0a) => #t)
        (check (element? NpuTileDescriptorType d-l0b) => #t)
        (check (element? NpuTileDescriptorType d-l0c) => #t)
        (check (element? NpuTileDescriptorType d-ub)  => #t)
        (check (npu-tile-desc-align-bytes d-gm)  => 32)
        (check (npu-tile-desc-align-bytes d-l1)  => 512)
        (check (npu-tile-desc-align-bytes d-l0c) => 1024)
        (check (npu-pipe-for-route 'gm 'l1)  => 'PIPE_MTE2)
        (check (npu-pipe-for-route 'l1 'l0a) => 'PIPE_MTE1)
        (check (npu-pipe-for-route 'ub 'gm)  => 'PIPE_MTE3)
        (check (npu-pipe-for-route 'l0c 'gm) => 'PIPE_FIX)

        ;; Compile-time rejection of illegal cross-tier copies, bad alignments & bad layouts
        (check (%raises? (lambda () (make-checked-npu-tile-desc 'l0a 'row-major 16 64 2))) => #t)
        (check (%raises? (lambda () (make-checked-npu-tile-desc 'l0c 'fractal-nz 16 32 2))) => #t) ;; L0C requires FP32 (4B)
        (check (%raises? (lambda () (make-checked-npu-tile-desc 'l1 'fractal-nz 16 64 2 align-bytes: 64))) => #t) ;; < 512B
        (check (%raises? (lambda () (make-checked-npu-tile-desc 'l0a 'fractal-zz 8 16 2))) => #t) ;; not 16x16
        (check (%raises? (lambda () (.call AscendPipeTileLowering. .tile-dma-copy d-l0c d-gm 'c 'g 512))) => #t) ;; gm->l0c forbidden
        (check (%raises? (lambda () (.call AscendPipeTileLowering. .tile-dma-copy d-l0a d-gm 'a 'g 512))) => #t) ;; gm->l0a forbidden
        (check (%raises? (lambda () (.call AscendPipeTileLowering. .tile-dma-copy d-l1 d-gm 'a 'g 48))) => #t)   ;; non-32B DMA len
        (check (%raises? (lambda () (.call AscendPipeTileLowering. .tile-vec-map 'add (cons d-l0a 'a) (cons d-ub 'u) 64))) => #t)
        (check (%raises? (lambda () (.call AscendPipeTileLowering. .cube-mmad-16x16 'c 'a 'b 8 16 16 #t))) => #t)
        (check (%raises? (lambda () (.call AscendPipeTileLowering. .pipe-flag-set 'PIPE_MTE2 'PIPE_V 2))) => #t)

        ;; Converged `STileLang.` POO facade & unified single-import contract
        (check (.@ STileLang. identity) => 's-tile-lang)
        (check (eq? (.call STileLang. .resolve-npu "ascend-pipe") AscendPipeTileLowering.) => #t)
        (check (element? STileLangScopeType
                         (.o facade: STileLang.
                             prototypes: (.o tile-lowering-base:        TileLoweringBase.
                                             metal-tile-lowering:       MetalTileLowering.
                                             cuda-tile-lowering:        CudaTileLowering.
                                             rocm-tile-lowering:        RocmTileLowering.
                                             ascend-tile-lowering:      AscendTileLowering.
                                             ascend-pipe-tile-lowering: AscendPipeTileLowering.
                                             vulkan-tile-lowering:      VulkanTileLowering.
                                             ascend-910b-physics:       Ascend910BPhysics.))) => #t)
        (check (tile-lowering-valid? AscendPipeTileLowering.) => #t)
        (check (element? TileLoweringType AscendPipeTileLowering.) => #t)
        (check (eq? (resolve-npu-tile-lowering "ascend-pipe") AscendPipeTileLowering.) => #t)
        (check (tile-lang-syntax-sealed?) => #t)
        (check (tile-lang-forbidden-vendor-sym? (string->symbol (string-append "Set" "Flag"))) => #t)
        (check (tile-lang-forbidden-vendor-sym? (string->symbol (string-append "pipe_" "barrier"))) => #t)
        (check (tile-lang-op-known? 'pipe-flag-set) => #t)
        (check (tile-lang-op-known? 'cube-mmad-16x16) => #t)

        (for-each
          (lambda (L)
            (let* ((k (.call L .kernel-npu-bulk 'bulk_demo
                        (tile-args L ((ro half X 0) (rw float Y 1)))
                        (list
                          (.call L .tile-alloc 'ub 'half 'ub_buf 64)
                          (.call L .tile-dma-copy d-ub d-gm 'ub_buf 'X 128)
                          (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
                          (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0))))
                   (tree (tile-kernel-ast->c-tree (.@ L backend-id) k))
                   (code (c-tree->string tree)))
              (check (c-tree-validate! tree) => #t)
              (check (fx> (string-length code) 40) => #t)
              (when (eq? (.@ L execution-model) 'npu-bulk-pipe)
                (check (%str-contains? code "DataCopyPad") => #t)
                (check (%str-contains? code "SetFlag") => #t)
                (check (%str-contains? code "WaitFlag") => #t)
                (check (%str-contains? code "kont_ascend_lane_id") => #f)
                (check (%str-contains? code "PIPE_ALL") => #f))))
          (append (all-tile-lowerings) (list AscendPipeTileLowering.)))))

    (test-case "Pillar 2: Linear NPU pipe deadlock audit & multi-pool SRAM double-buffer zero-overflow"
      ;; Clean double-buffered AscendPipe kernel passes both deadlock & 910B SRAM audits
      (let* ((clean-k
               (.call AscendPipeTileLowering. .kernel-npu-bulk 'k_npu_clean
                 (tile-args AscendPipeTileLowering. ((ro half X 0) (rw float Y 1)))
                 (list
                   (.call AscendPipeTileLowering. .tile-alloc 'ub  'half  'ub_x  4096)  ;; 8 KiB
                   (.call AscendPipeTileLowering. .tile-alloc 'l1  'half  'l1_x  16384) ;; 32 KiB
                   (.call AscendPipeTileLowering. .tile-alloc 'l0a 'half  'l0a_x 8192)  ;; 16 KiB
                   (.call AscendPipeTileLowering. .tile-alloc 'l0b 'half  'l0b_w 8192)  ;; 16 KiB
                   (.call AscendPipeTileLowering. .tile-alloc 'l0c 'float 'l0c_y 4096)  ;; 16 KiB
                   (.call AscendPipeTileLowering. .pipe-acquire 'q_in 't0)
                   (.call AscendPipeTileLowering. .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                   (.call AscendPipeTileLowering. .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                   (.call AscendPipeTileLowering. .pipe-release 'q_in 't0))))
             (clean-tree (tile-kernel-ast->c-tree "ascend" clean-k))
             (pool-rep   (c-tree-audit-sram-pools clean-tree double-buffer: 2))
             (res-rep    (analyze-c-tree-resources clean-tree
                           sram-pools-bytes: +c-npu-910b-sram-pools-bytes+
                           double-buffer: 2
                           require-npu-pipe-audit?: #t)))
        (check (c-tree-audit-0ulp-clean? clean-tree) => #t)
        (check (c-tree-audit-npu-pipe-deadlock-free? clean-tree) => #t)
        (check (npu-sram-pool-report-admitted? pool-rep) => #t)
        (check (c-tree-resource-report-admitted? res-rep) => #t))

      ;; Negative counterexample 1: Re-entrant SetFlag on event 0 without WaitFlag
      (let* ((reentry-tree
               (tile-kernel-ast->c-tree "ascend"
                 (.call AscendPipeTileLowering. .kernel-npu-bulk 'k_reentry '()
                   (list
                     (.call AscendPipeTileLowering. .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
                     (.call AscendPipeTileLowering. .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
                     (.call AscendPipeTileLowering. .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)))))
             (viols (c-tree-audit-npu-pipe-deadlock-report reentry-tree)))
        (check (c-tree-audit-npu-pipe-deadlock-free? reentry-tree) => #f)
        (check (pair? (assq 'pipe-flag-reentry viols)) => #t))

      ;; Negative counterexample 2: Branch imbalance (SetFlag only in then branch)
      (let* ((branch-tree
               (tile-kernel-ast->c-tree "ascend"
                 (.call AscendPipeTileLowering. .kernel-npu-bulk 'k_branch '((uint flag))
                   (list
                     `(if (> flag (u 0))
                        (,(.call AscendPipeTileLowering. .pipe-flag-set 'PIPE_MTE2 'PIPE_V 1)))))))
             (viols (c-tree-audit-npu-pipe-deadlock-report branch-tree)))
        (check (c-tree-audit-npu-pipe-deadlock-free? branch-tree) => #f)
        (check (pair? (assq 'pipe-branch-flag-imbalance viols)) => #t))

      ;; Negative counterexample 3: Loop leak (WaitFlag missing inside loop)
      (let* ((loop-tree
               (tile-kernel-ast->c-tree "ascend"
                 (.call AscendPipeTileLowering. .kernel-npu-bulk 'k_loop '()
                   (list
                     `(for (decl uint i (u 0)) (< i (u 4)) (++ i)
                        ,(.call AscendPipeTileLowering. .pipe-flag-set 'PIPE_MTE1 'PIPE_M 0))))))
             (viols (c-tree-audit-npu-pipe-deadlock-report loop-tree)))
        (check (pair? (assq 'pipe-loop-flag-leak viols)) => #t))

      ;; Negative counterexample 4: Global pipe_barrier(PIPE_ALL) flagged
      (let* ((pall-tree
               (tile-kernel-ast->c-tree "ascend"
                 (.call AscendPipeTileLowering. .kernel-npu-bulk 'k_pall '()
                   (list '(call-stmt pipe_barrier PIPE_ALL)))))
             (viols (c-tree-audit-npu-pipe-deadlock-report pall-tree)))
        (check (pair? (assq 'pipe-all-throughput-hazard viols)) => #t))

      ;; Negative counterexample 5: Multi-pool L0A double-buffer overflow (2 * 40 KiB > 64 KiB)
      (let* ((ov-tree
               (tile-kernel-ast->c-tree "ascend"
                 (.call AscendPipeTileLowering. .kernel-npu-bulk 'k_l0a_ov '()
                   (list (.call AscendPipeTileLowering. .tile-alloc 'l0a 'half 'big_a 20480)))))
             (pool-rep1 (c-tree-audit-sram-pools ov-tree double-buffer: 1))
             (pool-rep2 (c-tree-audit-sram-pools ov-tree double-buffer: 2))
             (res-rep2  (analyze-c-tree-resources ov-tree
                          sram-pools-bytes: +c-npu-910b-sram-pools-bytes+
                          double-buffer: 2)))
        (check (npu-sram-pool-report-admitted? pool-rep1) => #t)
        (check (npu-sram-pool-report-admitted? pool-rep2) => #f)
        (check (caar (npu-sram-pool-report-overflow-pools pool-rep2)) => 'l0a)
        (check (c-tree-resource-report-admitted? res-rep2) => #f)
        (check (pair? (memq 'npu-sram-pool-budget-exceeded (c-tree-resource-report-blocker-reasons res-rep2))) => #t)))

    (test-case "Pillar 3 & 4: 1 AIC : 2 AIV disaggregated waves & Q4_0/Q2_LM64 SIMD unpack prologue"
      (let* ((attn-op AttentionSuperTileOp.)
             (swig-op (.mix Fp32ZeroUlp. QuantQ4_0. NarrowVerify16Pad4Schedule. SwiGluEpilogue. PairedKVerifyMatrixOp.))
             (gdn-op  RecurrentGdnTileOp.)
             (ops     (list attn-op swig-op gdn-op)))
        (for-each
          (lambda (op)
            ;; Metal single-TB fused vs AscendPipe split `ASCEND_IS_AIC` / `ASCEND_IS_AIV`
            (let* ((mtl-ast  (emit-disaggregated-wave-ast op MetalTileLowering.))
                   (npu-ast  (emit-disaggregated-wave-ast op AscendPipeTileLowering.))
                   (mtl-tree (tile-kernel-ast->c-tree "metal" mtl-ast))
                   (npu-tree (tile-kernel-ast->c-tree "ascend" npu-ast))
                   (npu-code (c-tree->string npu-tree))
                   (res-npu  (analyze-c-tree-resources npu-tree
                               sram-pools-bytes: +c-npu-910b-sram-pools-bytes+
                               double-buffer: 2
                               require-audit-0ulp?: #t
                               require-npu-pipe-audit?: #t)))
              (check (c-tree-validate! mtl-tree) => #t)
              (check (c-tree-validate! npu-tree) => #t)
              (check (%str-contains? npu-code "ASCEND_IS_AIC") => #t)
              (check (%str-contains? npu-code "ASCEND_IS_AIV") => #t)
              (check (%str-contains? npu-code "CrossCoreSetFlag") => #t)
              (check (%str-contains? npu-code "CrossCoreWaitFlag") => #t)
              (check (%str-contains? npu-code "Mmad") => #t)
              (check (%str-contains? npu-code "kont_ascend_lane_id") => #f)
              (check (%str-contains? npu-code "PIPE_ALL") => #f)
              (check (c-tree-audit-0ulp-clean? npu-tree) => #t)
              (check (c-tree-audit-npu-pipe-deadlock-free? npu-tree) => #t)
              (check (c-tree-resource-report-admitted? res-npu) => #t)))
          ops)

        ;; Pillar 4: Q4_0 & Q2_LM64 AIV UB 256B SIMD unpack -> L1 fractal-zn -> AIC FP32 L0C Mmad
        (for-each
          (lambda (proto)
            (let* ((ast  (emit-npu-lowbit-unpack-cube-wave-ast proto AscendPipeTileLowering.))
                   (tree (tile-kernel-ast->c-tree "ascend" ast))
                   (code (c-tree->string tree))
                   (rep  (analyze-c-tree-resources tree
                           sram-pools-bytes: +c-npu-910b-sram-pools-bytes+
                           double-buffer: 2
                           require-audit-0ulp?: #t
                           require-npu-pipe-audit?: #t)))
              (check (%str-contains? code "ShiftRight") => #t)
              (check (%str-contains? code "Mmad") => #t)
              (check (%str-contains? code "Fixpipe") => #t)
              (check (c-tree-audit-0ulp-clean? tree) => #t)
              (check (c-tree-audit-npu-pipe-deadlock-free? tree) => #t)
              (check (c-tree-resource-report-admitted? rep) => #t)))
          (list NpuQ4_0BitplanePrologue. NpuQ2Lm64BitplanePrologue.))))

    (test-case "Pillar 5: Zero-hardware 5-Pipe Gantt simulator & /v1/tile-crucible/verify-boundary export"
      ;; Directed ping-pong double-buffer strictly beats PIPE_ALL makespan
      (let* ((dir-rcpt  (simulate-npu-5pipe-gantt
                          (hash ("iterations" 6) ("double_buffer" 2)
                                ("tile_m" 64) ("tile_n" 64) ("tile_k" 64)
                                ("quant_dtype" "q4_0")
                                ("aic_aiv_disaggregated" #t) ("use_pipe_all" #f))))
             (pall-rcpt (simulate-npu-5pipe-gantt
                          (hash ("iterations" 6) ("double_buffer" 2)
                                ("tile_m" 64) ("tile_n" 64) ("tile_k" 64)
                                ("quant_dtype" "q4_0")
                                ("aic_aiv_disaggregated" #t) ("use_pipe_all" #t))))
             (ov-rcpt   (simulate-npu-5pipe-gantt
                          (hash ("iterations" 4) ("double_buffer" 2)
                                ("tile_m" 256) ("tile_n" 256) ("tile_k" 256)
                                ("quant_dtype" "fp16")))))
        (check (element? NpuPipeGanttReceiptContract dir-rcpt) => #t)
        (check (.@ dir-rcpt admitted?) => #t)
        (check (.@ pall-rcpt admitted?) => #t)
        (check (< (.@ dir-rcpt total-us) (.@ pall-rcpt total-us)) => #t)
        (check (> (.@ dir-rcpt overlap-efficiency-pct) (.@ pall-rcpt overlap-efficiency-pct)) => #t)
        (check (fx= (length (.@ dir-rcpt timeline-events)) 30) => #t) ;; 6 iters * 5 pipes
        (check (.@ ov-rcpt admitted?) => #f)
        (check (.@ ov-rcpt reason) => 'npu-sram-pool-overflow)
        (check (pair? (.@ ov-rcpt sram-overflow-pools)) => #t))

      ;; Direct CST -> 5-Pipe Gantt simulation on our disaggregated Attention wave
      (let* ((npu-tree (tile-kernel-ast->c-tree "ascend"
                         (emit-disaggregated-wave-ast AttentionSuperTileOp. AscendPipeTileLowering.)))
             (gantt    (simulate-c-tree-npu-5pipe-gantt npu-tree iterations: 4 double-buffer: 2)))
        (check (.@ gantt admitted?) => #t)
        (check (fx= (length (.@ gantt timeline-events)) 20) => #t))

      ;; HTTP POST /v1/tile-crucible/verify-boundary exports `npu_pipe_gantt` AND accepts `aic-aiv-workspace-pingpong`
      (let ((body (json->string
                    (hash ("schema" +wave-boundary-spec-schema-id+)
                          ("boundary_edges"
                           (list (hash ("sync_mode" "aic-aiv-workspace-pingpong")
                                       ("prod_tier" "cold-bitplane")
                                       ("cons_tier" "hot-gpu")
                                       ("residency_migration" "emmu/npu-simd-bitplane-unpack")
                                       ("sufficient_stat" "full-tile")
                                       ("prod_cow" #f) ("cons_cow" #f)
                                       ("raw_bytes" 4096) ("projected_bytes" 4096)
                                       ("epistemic_min_bytes" 256) ("preserved_epistemic_bytes" 256)
                                       ("num_tiles" 4) ("per_tile_us" 4.0) ("sm_contention_us" 0.0))))
                          ("npu_pipe_schedule"
                           (hash ("iterations" 4) ("double_buffer" 2)
                                 ("tile_m" 64) ("tile_n" 64) ("tile_k" 64)
                                 ("quant_dtype" "q2_lm64")
                                 ("aic_aiv_disaggregated" #t)
                                 ("use_pipe_all" #f)))))))
        (let-values (((code ctype resp-str)
                      (dispatch-tile-crucible-http-route "POST" "/v1/tile-crucible/verify-boundary" body)))
          (check code => 200)
          (check ctype => "application/json")
          (let* ((resp  (string->json resp-str (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t)))
                 (gantt (hash-get resp "npu_pipe_gantt")))
            (check (hash-get resp "admitted") => #t)
            (check (hash-table? gantt) => #t)
            (check (hash-get gantt "admitted") => #t)
            (check (fx= (length (hash-get gantt "timeline_events")) 20) => #t)))))))
