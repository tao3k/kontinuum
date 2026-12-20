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

      ;; Direct CST -> 5-Pipe Gantt exact event-DAG simulation on our disaggregated Attention wave
      (let* ((npu-tree (tile-kernel-ast->c-tree "ascend"
                         (emit-disaggregated-wave-ast AttentionSuperTileOp. AscendPipeTileLowering.)))
             (dag      (extract-c-tree-npu-event-dag npu-tree))
             (op-cnt   (length (filter (lambda (e) (eq? (car e) 'op)) dag)))
             (gantt    (simulate-c-tree-npu-5pipe-gantt npu-tree double-buffer: 2)))
        (check (.@ gantt admitted?) => #t)
        (check (fx> op-cnt 0) => #t)
        (check (fx= (length (.@ gantt timeline-events)) op-cnt) => #t))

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
                           (hash ("npu_profile" "ascend-910c")
                                 ("iterations" 4) ("double_buffer" 2)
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
            (check (hash-get gantt "profile_id") => "ascend-910c")
            (check (fx= (length (hash-get gantt "timeline_events")) 20) => #t)))))

    (test-case "Phase 2: Certified Ping-Pong K-Loop, Multi-SKU Physics & Exact CST Event-DAG Gantt"
      ;; 1. Certified Ping-Pong K-Loop across K in {1, 2, 3, 4, 8}:
      ;;    zero re-entrancy, zero PIPE_ALL, 0-ULP sequential init_zero order, disaggregated & portable GPU.
      (let ((L (.call STileLang. .resolve-npu "ascend")))
        (for-each
          (lambda (k-tiles)
            (let* ((ast   (.call STileLang. .emit-kloop-kernel L 'pp_kloop_gemm k-tiles 64 64 64 disaggregated?: #t))
                   (tree  (.call STileLang. .lower-cst "ascend" ast))
                   (code  (.call STileLang. .render-cst tree))
                   (dag   (.call STileLang. .extract-cst-dag tree))
                   (mmads (filter (lambda (e) (and (eq? (car e) 'op) (eq? (cadr e) 'Cube))) dag))
                   (gantt (.call STileLang. .simulate-cst-gantt tree double-buffer: 2)))
              (.call STileLang. .validate-cst! tree)
              (check (.call STileLang. .audit-0ulp? tree) => #t)
              (check (.call STileLang. .audit-npu-pipe? tree forbid-pipe-all?: #t) => #t)
              (check (%str-contains? code "PIPE_ALL") => #f)
              (check (%str-contains? code "kont_ascend_lane_id") => #f)
              (check (%str-contains? code "ASCEND_IS_AIC") => #t)
              (check (%str-contains? code "ASCEND_IS_AIV") => #t)
              (check (fx= (length mmads) k-tiles) => #t)
              (check (%str-contains? code "true") => #t)
              (check (.@ gantt admitted?) => #t)
              (check (eq? (.@ gantt sync-mode) 'aic-aiv-workspace-pingpong) => #t)
              (when (fx>= k-tiles 8)
                ;; Steady-state K-loop (K >= 8): `db = 2` strictly beats `db = 1` even with
                ;; true L1/L0 WAR reuse barriers and one-shot 80ns cross-core epilogue;
                ;; fused K-loop exhibits > 25% net pipeline overlap directly from CST edges!
                (let* ((ast-db1 (.call STileLang. .emit-kloop-kernel L 'pp_kloop_db1 k-tiles 64 64 64 double-buffer: 1 disaggregated?: #t))
                       (c-db1   (.call STileLang. .lower-cst "ascend" ast-db1))
                       (g-db1   (.call STileLang. .simulate-cst-gantt c-db1 double-buffer: 1))
                       (ast-fus (.call STileLang. .emit-kloop-kernel L 'pp_kloop_fus k-tiles 64 64 64 double-buffer: 2 disaggregated?: #f))
                       (c-fus   (.call STileLang. .lower-cst "ascend" ast-fus))
                       (g-fus   (.call STileLang. .simulate-cst-gantt c-fus double-buffer: 2)))
                  (check (< (.@ gantt total-us) (.@ g-db1 total-us)) => #t)
                  (check (> (.@ g-fus overlap-efficiency-pct) 25.0) => #t)))))
          '(1 2 3 4 8))

        ;; 2. Real CST Event-DAG Gantt proves directed ping-pong K-loop strictly beats PIPE_ALL CST!
        (let* ((pp-ast   (.call STileLang. .emit-kloop-kernel L 'pp_fast 4 32 32 32 disaggregated?: #f))
               (pp-tree  (.call STileLang. .lower-cst "ascend" pp-ast))
               (pp-gantt (.call STileLang. .simulate-cst-gantt pp-tree double-buffer: 2))
               (d-gm     (.call STileLang. .tile-desc 'gm  'row-major  32 32 2 align-bytes: 32))
               (d-l1     (.call STileLang. .tile-desc 'l1  'fractal-nz 32 32 2 align-bytes: 512))
               (d-l0a    (.call STileLang. .tile-desc 'l0a 'fractal-zz 32 32 2 align-bytes: 512))
               (d-l0b    (.call STileLang. .tile-desc 'l0b 'fractal-zn 32 32 2 align-bytes: 512))
               (pall-body
                 (apply append
                   (map (lambda (k)
                          (list (.call L .tile-dma-copy d-l1 d-gm 'l1_a 'A_gm 2048)
                                (.call L .tile-dma-copy d-l1 d-gm 'l1_b 'B_gm 2048)
                                '(call-stmt pipe_barrier PIPE_ALL)
                                (.call L .tile-dma-copy d-l0a d-l1 'l0a_buf 'l1_a 2048)
                                (.call L .tile-dma-copy d-l0b d-l1 'l0b_buf 'l1_b 2048)
                                '(call-stmt pipe_barrier PIPE_ALL)
                                (.call L .cube-mmad-16x16 'l0c_acc 'l0a_buf 'l0b_buf 32 32 32 (fx= k 0))
                                '(call-stmt pipe_barrier PIPE_ALL)))
                        '(0 1 2 3))))
               (pall-ast  (.call L .kernel-npu-bulk 'pp_slow '() pall-body))
               (pall-tree (.call STileLang. .lower-cst "ascend" pall-ast))
               (pall-g    (.call STileLang. .simulate-cst-gantt pall-tree double-buffer: 2)))
          (check (.@ pp-gantt admitted?) => #t)
          (check (.@ pall-g admitted?) => #t)
          (check (eq? (.@ pall-g sync-mode) 'pipe-all-barrier) => #t)
          (check (< (.@ pp-gantt total-us) (.@ pall-g total-us)) => #t)
          (check (> (.@ pp-gantt overlap-efficiency-pct) (.@ pall-g overlap-efficiency-pct)) => #t)))

      ;; 3. Multi-SKU NPU Physics Family + L1 Dynamic `.cc` Overrides + SRAM Monotonicity:
      ;;    (tile 64x80x64 fits Ascend 910B, Ascend 910C, TPU v5e; overflows XDNA2 64KiB UB!).
      (let* ((spec   (hash ("iterations" 4) ("double_buffer" 2)
                           ("tile_m" 64) ("tile_n" 80) ("tile_k" 64) ("quant_dtype" "fp16")))
             (g910b  (.call STileLang. .simulate-gantt spec Ascend910BPhysics.))
             (g910c  (.call STileLang. .simulate-gantt spec Ascend910CPhysics.))
             (gtpu   (.call STileLang. .simulate-gantt spec TpuV5ePhysics.))
             (gxdna  (.call STileLang. .simulate-gantt spec Xdna2Physics.))
             (custom (.call STileLang. .resolve-physics "ascend-910b"
                       (hash ("hbm_bw_gbps" 4000.0) ("cube_tflops" 900.0))))
             (gcust  (.call STileLang. .simulate-gantt spec custom)))
        (check (.@ g910b admitted?) => #t)
        (check (.@ g910c admitted?) => #t)
        (check (.@ gtpu  admitted?) => #t)
        (check (.@ gxdna admitted?) => #f)
        (check (.@ gxdna reason) => 'npu-sram-pool-overflow)
        (check (< (.@ g910c total-us) (.@ g910b total-us)) => #t)
        (check (< (.@ gcust total-us) (.@ g910b total-us)) => #t))

      ;; 4. Portable GPU K-Loop Emission via the exact same `STileLang.` combinator
      (for-each
        (lambda (bid)
          (let* ((L    (.call STileLang. .resolve bid))
                 (ast  (.call STileLang. .emit-kloop-kernel L 'gpu_pp 2 32 32 32 disaggregated?: #f))
                 (tree (.call STileLang. .lower-cst bid ast)))
            (.call STileLang. .validate-cst! tree)
            (check (.call STileLang. .audit-0ulp? tree) => #t)))
        '("metal" "cuda" "rocm" "vulkan")))

    (test-case "Phase 3: Multi-K Disaggregated Waves, Certified Multi-SKU Pareto Auto-Tuner & Bottleneck Attribution"
      ;; 1. Real core disaggregated waves (`Attention`, `FusedRmsNormSwiGlu`, `RecurrentGdn`)
      ;;    now compose certified multi-K ping-pong K-loops with real CST DAG overlap!
      (let ((L (.call STileLang. .resolve-npu "ascend")))
        (for-each
          (lambda (op)
            (let* ((ast   (emit-disaggregated-wave-ast op L k-tiles: 4))
                   (tree  (.call STileLang. .lower-cst "ascend" ast))
                   (dag   (.call STileLang. .extract-cst-dag tree))
                   (mmads (filter (lambda (e) (and (eq? (car e) 'op) (eq? (cadr e) 'Cube))) dag))
                   (gantt (.call STileLang. .simulate-cst-gantt tree double-buffer: 2))
                   (bneck (.call STileLang. .analyze-bottleneck gantt)))
              (.call STileLang. .validate-cst! tree)
              (check (.call STileLang. .audit-0ulp? tree) => #t)
              (check (.call STileLang. .audit-npu-pipe? tree forbid-pipe-all?: #t) => #t)
              (check (fx>= (length mmads) 4) => #t)
              (check (.@ gantt admitted?) => #t)
              (check (eq? (.@ gantt sync-mode) 'aic-aiv-workspace-pingpong) => #t)
              (check (.@ bneck admitted?) => #t)
              (check (not (eq? (.@ bneck recommendation) 'remove-pipe-all)) => #t)))
          (list AttentionSuperTileOp.
                (.mix Fp32ZeroUlp. QuantQ4_0. NarrowVerify16Pad4Schedule. SwiGluEpilogue. PairedKVerifyMatrixOp.)
                RecurrentGdnTileOp.)))

      ;; 2. Static CST Critical-Path Bottleneck Attribution:
      ;;    PIPE_ALL CST is diagnosed as `sync-barrier-bound` -> `remove-pipe-all`.
      (let* ((g-pall (.call STileLang. .simulate-gantt
                       (hash ("iterations" 4) ("double_buffer" 2)
                             ("tile_m" 64) ("tile_n" 64) ("tile_k" 64)
                             ("use_pipe_all" #t))))
             (b-pall (.call STileLang. .analyze-bottleneck g-pall)))
        (check (.@ b-pall admitted?) => #t)
        (check (eq? (.@ b-pall dominant-pipe) 'Sync) => #t)
        (check (eq? (.@ b-pall bound-regime) 'sync-barrier-bound) => #t)
        (check (eq? (.@ b-pall recommendation) 'remove-pipe-all) => #t))

      ;; 3. Certified Multi-SKU Pareto Tile Auto-Tuner (Lean 4 Theorems 7a, 7b & 8b):
      ;;    Searches real compiled CSTs across Ascend 910B, Ascend 910C, TPU v5e & XDNA2.
      (let* ((base-workload
               (hash ("m_dim" 128) ("n_dim" 128) ("k_dim" 256)
                     ("quant_dtype" "fp16") ("epilogue_vec" "silu")
                     ("candidate_tiles" '((16 16 32) (32 32 64) (64 64 64) (64 128 64)))))
             (t910b (.call STileLang. .auto-tune-npu base-workload physics: Ascend910BPhysics.))
             (t910c (.call STileLang. .auto-tune-npu base-workload physics: Ascend910CPhysics.))
             (ttpu  (.call STileLang. .auto-tune-npu base-workload physics: TpuV5ePhysics.))
             (txdna (.call STileLang. .auto-tune-npu base-workload physics: Xdna2Physics.)))
        (for-each
          (lambda (tun)
            (let ((w (.@ tun winner)))
              (check (.@ tun admitted?) => #t)
              (check (not (eq? w #f)) => #t)
              (check (.@ w admitted?) => #t)
              (check (.@ w pipe-safe?) => #t)
              (check (.@ w zero-ulp-safe?) => #t)
              (check (.@ w sram-safe?) => #t)
              ;; Theorem 7b: winner achieves global minimum wave-total-us over all admitted candidates.
              (for-each
                (lambda (c)
                  (when (.@ c admitted?)
                    (check (<= (.@ w wave-total-us) (.@ c wave-total-us)) => #t)))
                (.@ tun candidates))))
          (list t910b t910c ttpu txdna))
        ;; Ascend 910C strictly faster than Ascend 910B on identical workload.
        (check (< (.@ (.@ t910c winner) wave-total-us)
                  (.@ (.@ t910b winner) wave-total-us)) => #t)
        ;; XDNA2 (64 KiB UB) MUST reject oversized (64 128 64) db=2 candidates while still finding a safe winner!
        (check (< (.@ txdna admitted-count) (.@ txdna candidate-count)) => #t)
        ;; Theorem 8b (Amdahl single-wave crossover): on 1-AIV SKUs (`TPU v5e`, `XDNA2`),
        ;; fused strictly dominates cross-core disaggregation (no wasted sync overhead)!
        (check (.@ (.@ ttpu amdahl-crossover) disaggregation-wins?) => #f)
        (check (.@ (.@ txdna amdahl-crossover) disaggregation-wins?) => #f))

      ;; 4. `/v1/tile-crucible/verify-boundary` exports BOTH `npu_pipe_gantt.bottleneck`
      ;;    AND `npu_pareto_tuning` end-to-end over HTTP JSON!
      (let* ((req-body
               (json->string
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
                        (hash ("npu_profile" "ascend-910c")
                              ("iterations" 4) ("double_buffer" 2)
                              ("tile_m" 64) ("tile_n" 64) ("tile_k" 64)))
                       ("npu_pareto_tune"
                        (hash ("npu_profile" "ascend-910b")
                              ("m_dim" 128) ("n_dim" 128) ("k_dim" 256)
                              ("epilogue_vec" "silu")
                              ("candidate_tiles" (list (list 16 16 32) (list 32 32 64) (list 64 64 64))))))))
             (vals (call-with-values
                     (lambda () (dispatch-tile-crucible-http-route "POST" "/v1/tile-crucible/verify-boundary" req-body))
                     list))
             (status (car vals))
             (resp   (string->json (caddr vals) (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t)))
             (g-ht   (hash-get resp "npu_pipe_gantt"))
             (bn-ht  (and (hash-table? g-ht) (hash-get g-ht "bottleneck")))
             (pt-ht  (hash-get resp "npu_pareto_tuning")))
        (check status => 200)
        (check (hash-get resp "admitted") => #t)
        (check (hash-table? bn-ht) => #t)
        (check (hash-get bn-ht "admitted") => #t)
        (check (hash-table? pt-ht) => #t)
        (check (hash-get pt-ht "admitted") => #t)
        (check (hash-table? (hash-get pt-ht "winner")) => #t)
        (check (hash-table? (hash-get pt-ht "amdahl_crossover")) => #t)
        (check (hash-table? (hash-get pt-ht "double_buffer_crossover")) => #t)))

    (test-case "Phase 4: WAR Reuse Barriers, db=2 Strict Dominance, SRAM Phase Boundary & Multi-K Low-Bit Waves"
      (let ((L (.call STileLang. .resolve-npu "ascend")))
        ;; 1. Theorems 9, 10 & 11a: `db = 1` (WAR-serialized) vs `db = 2` (2-slot ping-pong
        ;;    with same-slot `k+2` WAR barriers) across K in {1, 2, 3, 4, 8}.
        (for-each
          (lambda (k-tiles)
            (let* ((a1 (.call STileLang. .emit-kloop-kernel L 'war_db1 k-tiles 32 32 64 double-buffer: 1 disaggregated?: #f))
                   (c1 (.call STileLang. .lower-cst "ascend" a1))
                   (g1 (.call STileLang. .simulate-cst-gantt c1 double-buffer: 1))
                   (a2 (.call STileLang. .emit-kloop-kernel L 'war_db2 k-tiles 32 32 64 double-buffer: 2 disaggregated?: #f))
                   (c2 (.call STileLang. .lower-cst "ascend" a2))
                   (g2 (.call STileLang. .simulate-cst-gantt c2 double-buffer: 2)))
              (.call STileLang. .validate-cst! c1)
              (.call STileLang. .validate-cst! c2)
              (check (.call STileLang. .audit-0ulp? c1) => #t)
              (check (.call STileLang. .audit-0ulp? c2) => #t)
              (check (.call STileLang. .audit-npu-pipe? c1 forbid-pipe-all?: #t) => #t)
              (check (.call STileLang. .audit-npu-pipe? c2 forbid-pipe-all?: #t) => #t)
              (check (.@ g1 admitted?) => #t)
              (check (.@ g2 admitted?) => #t)
              ;; Theorem 11a: for every K >= 2, `db = 2` strictly beats `db = 1` in makespan AND overlap!
              (when (fx>= k-tiles 2)
                (check (< (.@ g2 total-us) (.@ g1 total-us)) => #t)
                (check (> (.@ g2 overlap-efficiency-pct) (.@ g1 overlap-efficiency-pct)) => #t))))
          '(1 2 3 4 8))

        ;; 2. Theorem 11c (Pareto SRAM-vs-Overlap Phase Boundary):
        ;;    - Headroom regime (Ascend 910B, Ascend 910C, TPU v5e): `db = 2` STRICTLY beats `db = 1`!
        ;;    - Constrained regime (XDNA2 on tile 64x128x64): `db = 2` overflows UB and is rejected,
        ;;      while `db = 1` is admitted as the unique SRAM-safe fallback!
        (let* ((w-headroom
                 (hash ("m_dim" 128) ("n_dim" 128) ("k_dim" 256)
                       ("quant_dtype" "fp16") ("epilogue_vec" "silu")
                       ("candidate_tiles" '((32 32 64) (64 64 64)))))
               (t910b (.call STileLang. .auto-tune-npu w-headroom physics: Ascend910BPhysics.))
               (t910c (.call STileLang. .auto-tune-npu w-headroom physics: Ascend910CPhysics.))
               (ttpu  (.call STileLang. .auto-tune-npu w-headroom physics: TpuV5ePhysics.))
               (w-xdna-edge
                 (hash ("m_dim" 128) ("n_dim" 128) ("k_dim" 256)
                       ("quant_dtype" "fp16") ("epilogue_vec" "silu")
                       ("candidate_tiles" '((64 128 64)))))
               (txdna-edge (.call STileLang. .auto-tune-npu w-xdna-edge physics: Xdna2Physics.)))
          (for-each
            (lambda (tun)
              (let ((w  (.@ tun winner))
                    (dx (.@ tun double-buffer-crossover)))
                (check (.@ tun admitted?) => #t)
                (check (.@ w double-buffer) => 2)
                (check (.@ dx db1-admitted?) => #t)
                (check (.@ dx db2-admitted?) => #t)
                (check (.@ dx db2-wins?) => #t)
                (check (> (.@ dx db2-speedup-us) 0.0) => #t)))
            (list t910b t910c ttpu))
          ;; XDNA2 64x128x64: `db = 2` overflows UB (rejected), `db = 1` wins as unique SRAM-safe fallback!
          (let ((dx (.@ txdna-edge double-buffer-crossover)))
            (check (.@ txdna-edge admitted?) => #t)
            (check (.@ (.@ txdna-edge winner) double-buffer) => 1)
            (check (.@ dx db1-admitted?) => #t)
            (check (.@ dx db2-admitted?) => #f)
            (check (.@ dx db2-wins?) => #f)))

        ;; 3. Multi-K (`k-tiles: 4`, `double-buffer: 2`) Low-Bit (`Q4_0` & `Q2_LM64`)
        ;;    AIV bitplane unpack + AIC Cube waves: >= 4 FP32 Mmad ops, 0-ULP clean,
        ;;    linear pipe/WAR deadlock-free, zero PIPE_ALL, valid CST Gantt.
        (for-each
          (lambda (proto)
            (let* ((ast   (emit-npu-lowbit-unpack-cube-wave-ast proto L k-tiles: 4 double-buffer: 2))
                   (tree  (.call STileLang. .lower-cst "ascend" ast))
                   (dag   (.call STileLang. .extract-cst-dag tree))
                   (mmads (filter (lambda (e) (and (eq? (car e) 'op) (eq? (cadr e) 'Cube))) dag))
                   (gantt (.call STileLang. .simulate-cst-gantt tree double-buffer: 2)))
              (.call STileLang. .validate-cst! tree)
              (check (.call STileLang. .audit-0ulp? tree) => #t)
              (check (.call STileLang. .audit-npu-pipe? tree forbid-pipe-all?: #t) => #t)
              (check (fx= (length mmads) 4) => #t)
              (check (.@ gantt admitted?) => #t)
              (check (eq? (.@ gantt sync-mode) 'aic-aiv-workspace-pingpong) => #t)))
          (list NpuQ4_0BitplanePrologue. NpuQ2Lm64BitplanePrologue.)))

      (test-case "Phase 5: Multi-wave 1 AIC : 2 AIV workspace ping-pong, cross-core count conservation & Amdahl crossover (Theorems 12-13)"
        (let ((L (.@ (.@ STileLang. backends) ascend-pipe)))
          ;; 1. Exact per-flag-ID cross-core count conservation catches leaked 2nd CrossCoreSetFlag!
          (let* ((bad-cnt-ast
                   (.call L .kernel-npu-bulk 'bad_xcore_count '()
                     (list (.call L .aic-aiv-split
                             (list (.call L .cross-core-flag-set 2 0)
                                   (.call L .cross-core-flag-set 2 0))
                             (list (.call L .cross-core-flag-wait 2 0))))))
                 (bad-cnt-cst (.call STileLang. .lower-cst "ascend" bad-cnt-ast))
                 (rep         (c-tree-audit-npu-pipe-deadlock-report bad-cnt-cst)))
            (check (.call STileLang. .audit-npu-pipe? bad-cnt-cst) => #f)
            (check (and (assq 'cross-core-aic-set-unwaited-by-aiv rep) #t) => #t))

          ;; 2. Dynamic dual-core cross-core deadlock detection fails closed on cyclic waits.
          (let* ((cyc-dag (list '(cross-wait 2 aic) '(cross-set 0 aic)
                                '(cross-wait 0 aiv) '(cross-set 2 aiv)))
                 (cyc-res (simulate-extracted-cst-dag cyc-dag Ascend910BPhysics. 2 '())))
            (check (.@ cyc-res admitted?) => #f)
            (check (.@ cyc-res reason) => 'npu-cross-core-runtime-deadlock))

          ;; 3. Theorem 12 & Theorem 13b wave-count phase transition on Ascend 910B:
          ;;    W=1 -> fused wins; W=4 and W=8 -> 1 AIC : 2 AIV workspace ping-pong strictly wins!
          (for-each
            (lambda (w)
              (let* ((af (.call STileLang. .emit-kloop-kernel L 'mw_f 4 64 128 64
                           epilogue-vec: 'silu double-buffer: 2 wave-tiles: w disaggregated?: #f))
                     (ad (.call STileLang. .emit-kloop-kernel L 'mw_d 4 64 128 64
                           epilogue-vec: 'silu double-buffer: 2 wave-tiles: w disaggregated?: #t))
                     (cf (.call STileLang. .lower-cst "ascend" af))
                     (cd (.call STileLang. .lower-cst "ascend" ad))
                     (gf (.call STileLang. .simulate-cst-gantt cf iterations: 4 double-buffer: 2
                           tile-m: 64 tile-n: 128 tile-k: 64 physics: Ascend910BPhysics.))
                     (gd (.call STileLang. .simulate-cst-gantt cd iterations: 4 double-buffer: 2
                           tile-m: 64 tile-n: 128 tile-k: 64 physics: Ascend910BPhysics.)))
                (.call STileLang. .validate-cst! cf)
                (.call STileLang. .validate-cst! cd)
                (check (.call STileLang. .audit-0ulp? cf) => #t)
                (check (.call STileLang. .audit-0ulp? cd) => #t)
                (check (.call STileLang. .audit-npu-pipe? cf forbid-pipe-all?: #t) => #t)
                (check (.call STileLang. .audit-npu-pipe? cd forbid-pipe-all?: #t) => #t)
                (check (.@ gf admitted?) => #t)
                (check (.@ gd admitted?) => #t)
                (cond
                  ((fx= w 1)
                   (check (< (.@ gf total-us) (.@ gd total-us)) => #t))
                  ((fx>= w 4)
                   (check (< (.@ gd total-us) (.@ gf total-us)) => #t)
                   (check (> (.@ gd overlap-efficiency-pct) (.@ gf overlap-efficiency-pct)) => #t)))))
            '(1 2 4 8))

          ;; 4. Four-SKU Multi-Wave Pareto Auto-Tuner (256x256x256 FP16 + SiLU):
          ;;    - Ascend 910B & Ascend 910C (1 AIC : 2 AIV): flip to disaggregated (`disaggregation-wins?: #t`)!
          ;;    - TPU v5e (1:1 unified): stays fused (`db = 2`)!
          ;;    - XDNA2 (1:1 unified, 64 KiB UB): stays fused AND enforces `db = 1` SRAM boundary!
          (let* ((mw-spec (hash ("m_dim" 256) ("n_dim" 256) ("k_dim" 256)
                                ("epilogue_vec" "silu")
                                ("candidate_tiles" '((32 64 64) (64 64 64) (64 128 64)))))
                 (r910b (.call STileLang. .auto-tune-npu mw-spec physics: Ascend910BPhysics.))
                 (r910c (.call STileLang. .auto-tune-npu mw-spec physics: Ascend910CPhysics.))
                 (rtpu  (.call STileLang. .auto-tune-npu mw-spec physics: TpuV5ePhysics.))
                 (rxdna (.call STileLang. .auto-tune-npu mw-spec physics: Xdna2Physics.)))
            (for-each
              (lambda (r)
                (check (.@ r admitted?) => #t)
                (check (.@ (.@ r winner) disaggregated?) => #t)
                (check (.@ (.@ r winner) double-buffer) => 2)
                (check (.@ (.@ r amdahl-crossover) disaggregation-wins?) => #t)
                (check (> (.@ (.@ r amdahl-crossover) amdahl-net-gain-us) 0.0) => #t))
              (list r910b r910c))
            ;; Unified 1:1 SKUs stay fused; XDNA2 enforces `db = 1` SRAM fallback.
            (check (.@ (.@ rtpu winner) disaggregated?) => #f)
            (check (.@ (.@ rtpu winner) double-buffer) => 2)
            (check (.@ (.@ rtpu amdahl-crossover) disaggregation-wins?) => #f)
            (check (.@ (.@ rxdna winner) disaggregated?) => #f)
            (check (.@ (.@ rxdna winner) double-buffer) => 1)
            (check (.@ (.@ rxdna amdahl-crossover) disaggregation-wins?) => #f)
            ;; Single-wave regime (W=1) on Ascend 910B & 910C stays fused (Theorem 13b(1)).
            (let* ((sw-spec (hash ("m_dim" 64) ("n_dim" 128) ("k_dim" 256)
                                  ("epilogue_vec" "silu")
                                  ("candidate_tiles" '((64 128 64)))))
                   (s910b (.call STileLang. .auto-tune-npu sw-spec physics: Ascend910BPhysics.))
                   (s910c (.call STileLang. .auto-tune-npu sw-spec physics: Ascend910CPhysics.)))
              (check (.@ (.@ s910b winner) disaggregated?) => #f)
              (check (.@ (.@ s910c winner) disaggregated?) => #f))))))))
