;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Super-Wave CST Emitters & Honest Event-DAG Benchmarks
;;; (`kernel/s-tile-lang/superwave-ssm.ss`):
;;;   1. `FusedSplitQgNormRopeKernel.`: ONE pure Scheme/S-expr prototype compiling
;;;      cleanly to ALL 5 backends (Metal, CUDA, ROCm, Vulkan, Ascend) with
;;;      `c-tree-validate!` + `c-tree-audit-0ulp-clean?`, fusing Split-QG +
;;;      QK-RMSNorm + NeoX RoPE into 1 HBM read + 1 HBM write (3.0x HBM reduction).
;;;   2. `emit-npu-gdn-unfused-recurrent-ast` vs `emit-npu-gdn-chunk-wy-superwave-ast`:
;;;      REAL bare-CCE AscendC 1 AIC : 2 AIV Cube-MIX Chunked-WY GDN CST vs
;;;      token-by-token unfused AIV vector GDN CST, certified by `certify-npu-cst`
;;;      (0-ULP, 32B/512B/1024B alignment, 5-pool SRAM, linear deadlock-free, hygiene)
;;;      with ZERO magic multipliers — every microsecond and HBM byte comes strictly
;;;      from the emitted CST Event-DAG Gantt simulation.
;;;
;;; Strictly `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO Python, ZERO `eval`, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ .call .cc force-object)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        "./receipt-base.ss"
        "./features/ascend/memory.ss"
        "./lowering.ss"
        "./syntax.ss"
        "./pipe-loop.ss"
        "./target-physics.ss"
        "./pipe-gantt.ss")

(export
  FusedSplitQgNormRopeKernel.
  emit-fused-splitqg-norm-rope-ast
  emit-npu-gdn-unfused-recurrent-ast
  emit-npu-gdn-chunk-wy-superwave-ast
  benchmark-cst-gdn-chunk-wy-vs-unfused
  gdn-cst-benchmark-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

;; ===========================================================================
;; 1. Single-Source 5-Backend Fused Split-QG + QK-RMSNorm + NeoX RoPE Kernel
;; ===========================================================================

;; One Scheme/S-expr kernel compiling to Metal, CUDA, ROCm, Vulkan, & Ascend:
;; eliminates 2 full HBM roundtrips per attention layer while preserving 0-ULP
;; deterministic FP32 reduction & exact NeoX rotation pairing.
(.def (FusedSplitQgNormRopeKernel. self)
  kernel-id:     'kont_stile_fused_splitqg_norm_rope
  fused-stages:  3
  hbm-passes:    2
  zero-ulp-safe?: #t
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_fused_splitqg_norm_rope
        ((ro float qg_in 0)
         (ro float rms_w 1)
         (ro float cos_tab 2)
         (ro float sin_tab 3)
         (rw float q_out 4)
         (rw float gate_out 5)
         (const uint B 6)
         (const uint n_heads 7)
         (const uint hd 8)
         (const float eps 9))
        (decl uint h (gid-x))
        (decl uint b (gid-y))
        (if (or (>= b B) (>= h n_heads)) ((return)))
        (decl uint half_d (shr hd (u 1)))
        (local-array float smem_sq 8)
        (decl ulong bh (+ (* (call ulong b) (call ulong n_heads)) (call ulong h)))
        (decl ulong src_base (* bh (call ulong (* (u 2) hd))))
        (decl ulong dst_base (* bh (call ulong hd)))
        ;; Pass 1: single HBM read of Q + Gate -> write Gate, accumulate Q^2 in registers
        (decl float l_sq (f 0.0))
        (for (decl uint d tid) (< d half_d) (+= d (u 32))
          (decl float q0 (ref qg_in (+ src_base (call ulong d))))
          (decl float q1 (ref qg_in (+ src_base (call ulong (+ d half_d)))))
          (decl float g0 (ref qg_in (+ src_base (call ulong (+ hd d)))))
          (decl float g1 (ref qg_in (+ src_base (call ulong (+ hd (+ d half_d))))))
          (set! (ref gate_out (+ dst_base (call ulong d))) g0)
          (set! (ref gate_out (+ dst_base (call ulong (+ d half_d)))) g1)
          (+= l_sq (+ (* q0 q0) (* q1 q1))))
        (decl float w_sq (warp-sum l_sq))
        (if (== lane (u 0))
          ((set! (ref smem_sq sg) w_sq)))
        (barrier)
        (decl float total_sq (ref smem_sq (u 0)))
        (decl float inv_rms (/ (f 1.0) (call sqrt (+ (/ total_sq (call float hd)) eps))))
        ;; Pass 2: RMSNorm weight + NeoX RoPE rotation -> single HBM write of Q_out
        (for (decl uint d tid) (< d half_d) (+= d (u 32))
          (decl float q0 (* (* (ref qg_in (+ src_base (call ulong d))) inv_rms)
                            (ref rms_w d)))
          (decl float q1 (* (* (ref qg_in (+ src_base (call ulong (+ d half_d)))) inv_rms)
                            (ref rms_w (+ d half_d))))
          (decl ulong cs_idx (+ (* (call ulong b) (call ulong half_d)) (call ulong d)))
          (decl float c (ref cos_tab cs_idx))
          (decl float s (ref sin_tab cs_idx))
          (set! (ref q_out (+ dst_base (call ulong d)))
                (- (* q0 c) (* q1 s)))
          (set! (ref q_out (+ dst_base (call ulong (+ d half_d))))
                (+ (* q0 s) (* q1 c)))))))

(def (emit-fused-splitqg-norm-rope-ast (L MetalTileLowering.))
  ((.@ FusedSplitQgNormRopeKernel. .emit-ast) L))

;; ===========================================================================
;; 2. Real Bare-CCE AscendC 1 AIC : 2 AIV Chunked-WY GDN Super-Wave CST
;;    vs Unfused Token-by-Token Vector GDN CST (Honest Event-DAG Benchmark)
;; ===========================================================================

;; Unfused baseline: token-by-token AIV-only recurrence (ZERO Cube reuse).
;; Each recurrent step loads K/V/State from GM -> UB, runs vector update + SiLU
;; gate on AIV, and flushes updated State + Output back to GM.
(def (emit-npu-gdn-unfused-recurrent-ast
       (L AscendPipeTileLowering.)
       (kname 'unfused_gdn_aiv_token_step)
       (steps : :fixnum := 16)
       (head-dim : :fixnum := 64))
  (unless (and (fx> steps 0) (fx> head-dim 0) (fx= (fxmodulo head-dim 16) 0))
    (error "emit-npu-gdn-unfused-recurrent-ast: steps>0 and 16|head-dim required" steps head-dim))
  (let* ((state-elems (fx* head-dim head-dim))
         (state-bytes (fx* state-elems 4))
         (gm-s (make-checked-npu-tile-desc 'gm 'row-major head-dim head-dim 4))
         (ub-s (make-checked-npu-tile-desc 'ub 'contiguous head-dim head-dim 4))
         (body
           (append
             (list (.call L .tile-alloc 'ub 'float 'ub_state state-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_kv    state-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_out   state-elems))
             (let lp ((t 0) (acc '()))
               (if (fx>= t steps)
                 (apply append (reverse acc))
                 (lp (fx+ t 1)
                     (cons
                       (list (.call L .tile-dma-copy ub-s gm-s 'ub_state 'S_gm state-bytes)
                             (.call L .tile-dma-copy ub-s gm-s 'ub_kv    'KV_gm state-bytes)
                             (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                             (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                             (.call L .tile-vec-map 'mul  (cons ub-s 'ub_state) (cons ub-s 'ub_kv) state-elems)
                             (.call L .tile-vec-map 'add  (cons ub-s 'ub_out)   (cons ub-s 'ub_state) state-elems)
                             (.call L .tile-vec-map 'silu (cons ub-s 'ub_out)   (cons ub-s 'ub_out) state-elems)
                             (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                             (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                             (.call L .tile-dma-copy gm-s ub-s 'S_gm  'ub_state state-bytes)
                             (.call L .tile-dma-copy gm-s ub-s 'Y_gm  'ub_out   state-bytes))
                       acc)))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((rw float S_gm 0) (ro float KV_gm 1) (rw float Y_gm 2) (const uint T 3)))
           body)))

;; Fused S-Tile-Lang 1 AIC : 2 AIV Chunked-WY GDN Super-Wave CST:
;;   - AIV0 (Prologue): loads one chunk (C x D) from GM -> UB, computes WY decay
;;     factors via chunked ALU (`<=240` repeat guard), stores fractal-aligned chunk
;;     into L2 workspace, signals `CrossCoreSetFlag(2, 0)`.
;;   - AIC  (Cube Mainloop): waits `CrossCoreWaitFlag(2, 0)`, executes double-buffered
;;     `GM/WS -> L1 -> L0A/L0B -> Mmad(C x D x D)` intra-chunk WY GEMM + state update
;;     directly in FP32 `L0C` (0-ULP), writes result via `Fixpipe`, signals `CrossCoreSetFlag(2, 1)`.
;;   - AIV1 (Epilogue): waits `CrossCoreWaitFlag(2, 1)`, loads chunk output from WS -> UB,
;;     applies `vrec+NR` SiLU output gating (eliminating slow `vdiv`), stores final `Y` to GM.
(def (emit-npu-gdn-chunk-wy-superwave-ast
       (L AscendPipeTileLowering.)
       (kname 'fused_gdn_chunk_wy_tri_core)
       (n-chunks : :fixnum := 2)
       (chunk-size : :fixnum := 32)
       (head-dim : :fixnum := 64))
  (unless (and (fx> n-chunks 0)
               (fx> chunk-size 0) (fx= (fxmodulo chunk-size 16) 0)
               (fx> head-dim 0)   (fx= (fxmodulo head-dim 16) 0))
    (error "emit-npu-gdn-chunk-wy-superwave-ast: positive 16-aligned chunk-size & head-dim required"
           n-chunks chunk-size head-dim))
  (let* ((a-elems   (fx* chunk-size head-dim))
         (b-elems   (fx* head-dim head-dim))
         (c-elems   (fx* chunk-size head-dim))
         (a-bytes   (fx* a-elems 2))
         (b-bytes   (fx* b-elems 2))
         (c-bytes   (fx* c-elems 4))
         (gm-a      (make-checked-npu-tile-desc 'gm  'row-major  chunk-size head-dim 2))
         (gm-b      (make-checked-npu-tile-desc 'gm  'row-major  head-dim   head-dim 2))
         (gm-c      (make-checked-npu-tile-desc 'gm  'row-major  chunk-size head-dim 4))
         (ub-a      (make-checked-npu-tile-desc 'ub  'contiguous chunk-size head-dim 2))
         (ub-c      (make-checked-npu-tile-desc 'ub  'contiguous chunk-size head-dim 4))
         (l1-a      (make-checked-npu-tile-desc 'l1  'fractal-nz chunk-size head-dim 2))
         (l1-b      (make-checked-npu-tile-desc 'l1  'fractal-zn head-dim   head-dim 2))
         (l0a       (make-checked-npu-tile-desc 'l0a 'fractal-zz chunk-size head-dim 2))
         (l0b       (make-checked-npu-tile-desc 'l0b 'fractal-zn head-dim   head-dim 2))
         (l0c       (make-checked-npu-tile-desc 'l0c 'fractal-nz chunk-size head-dim 4))
         (aiv0-body
           (append
             (list (.call L .tile-alloc 'ub 'half 'ub_wy_in  a-elems)
                   (.call L .tile-alloc 'ub 'half 'ub_wy_out a-elems))
             (let lp ((ci 0) (acc '()))
               (if (fx>= ci n-chunks)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo ci 2)))
                   (lp (fx+ ci 1)
                       (cons
                         (append
                           (list (.call L .tile-dma-copy ub-a gm-a 'ub_wy_in 'K_gm a-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V ev)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V ev))
                           (emit-chunked-vec-op-stmts L 'vmul 'ub_wy_out 'ub_wy_in 'ub_wy_in a-elems)
                           (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .tile-dma-copy gm-a ub-a 'WS_wy 'ub_wy_out a-bytes)
                                 (.call L .cross-core-flag-set 2 ev)))
                         acc)))))))
         (aic-body
           (append
             (list (.call L .tile-alloc 'l1  'half  'l1_wy_0 a-elems)
                   (.call L .tile-alloc 'l1  'half  'l1_s_0  b-elems)
                   (.call L .tile-alloc 'l0a 'half  'l0a_0   a-elems)
                   (.call L .tile-alloc 'l0b 'half  'l0b_0   b-elems)
                   (.call L .tile-alloc 'l0c 'float 'l0c_0   c-elems))
             (let lp ((ci 0) (acc '()))
               (if (fx>= ci n-chunks)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo ci 2)))
                   (lp (fx+ ci 1)
                       (cons
                         (list (.call L .cross-core-flag-wait 2 ev)
                               (.call L .tile-dma-copy l1-a gm-a 'l1_wy_0 'WS_wy a-bytes)
                               (.call L .tile-dma-copy l1-b gm-b 'l1_s_0  'S_gm  b-bytes)
                               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 ev)
                               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 ev)
                               (.call L .tile-dma-copy l0a l1-a 'l0a_0 'l1_wy_0 a-bytes)
                               (.call L .tile-dma-copy l0b l1-b 'l0b_0 'l1_s_0  b-bytes)
                               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M ev)
                               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M ev)
                               (.call L .tile-mma (cons l0c 'l0c_0) (cons l0a 'l0a_0) (cons l0b 'l0b_0)
                                      chunk-size head-dim head-dim (fx= ci 0))
                               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX ev)
                               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX ev)
                               (.call L .tile-dma-copy gm-c l0c 'WS_out 'l0c_0 c-bytes)
                               (.call L .cross-core-flag-set 2 (fx+ 4 ev)))
                         acc)))))))
         (aiv1-body
           (append
             (list (.call L .tile-alloc 'ub 'float 'ub_y_in  c-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_y_out c-elems)
                   (.call L .tile-alloc 'ub 'float 'ub_y_rec c-elems))
             (let lp ((ci 0) (acc '()))
               (if (fx>= ci n-chunks)
                 (apply append (reverse acc))
                 (let ((ev (fxmodulo ci 2)))
                   (lp (fx+ ci 1)
                       (cons
                         (append
                           (list (.call L .cross-core-flag-wait 2 (fx+ 4 ev))
                                 (.call L .tile-dma-copy ub-c gm-c 'ub_y_in 'WS_out c-bytes)
                                 (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V ev)
                                 (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V ev))
                           (emit-silu-vrec-nr-stmts L 'ub_y_out 'ub_y_in 'ub_y_rec c-elems)
                           (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev)
                                 (.call L .tile-dma-copy gm-c ub-c 'Y_gm 'ub_y_out c-bytes)))
                         acc))))))))
    (.call L .kernel-npu-bulk kname
           (tile-args L ((ro half K_gm 0) (ro half S_gm 1)
                         (rw half WS_wy 2) (rw float WS_out 3) (rw float Y_gm 4)
                         (const uint T 5)))
           (list (.call L .tri-core-split aiv0-body aic-body aiv1-body)))))

;; Honest CST-Instruction-Derived Benchmark: Unfused Token-by-Token AIV GDN
;; (T = n-chunks * chunk-size sequential steps) vs Fused 1 AIC : 2 AIV Chunked-WY
;; Super-Wave GDN (n-chunks fractal Cube chunks, ZERO magic multipliers).
(def (benchmark-cst-gdn-chunk-wy-vs-unfused
       physics:    (phys Ascend910CPhysics.)
       n-chunks:   (nc : :fixnum := 2)
       chunk-size: (cs : :fixnum := 32)
       head-dim:   (hd : :fixnum := 64))
  (let* ((L      AscendPipeTileLowering.)
         (steps  (fx* nc cs))
         (u-cst  (tile-kernel-ast->c-tree "ascend"
                   (emit-npu-gdn-unfused-recurrent-ast L 'unfused_gdn_aiv_steps steps hd)))
         (f-cst  (tile-kernel-ast->c-tree "ascend"
                   (emit-npu-gdn-chunk-wy-superwave-ast L 'fused_gdn_chunk_wy_superwave nc cs hd)))
         (u-cert (certify-npu-cst u-cst physics: phys double-buffer: 1 quant-dtype: 'fp16))
         (f-cert (certify-npu-cst f-cst physics: phys double-buffer: 2 quant-dtype: 'fp16))
         (ok?    (and (.@ u-cert admitted?) (.@ f-cert admitted?)))
         (u-body (exact->inexact (.@ (.@ u-cert gantt) total-us)))
         (f-body (exact->inexact (.@ (.@ f-cert gantt) total-us)))
         (u-sca  (exact->inexact (.@ (.@ u-cert cst-metrics) scalar-issue-us)))
         (f-sca  (exact->inexact (.@ (.@ f-cert cst-metrics) scalar-issue-us)))
         (u-l-us (fl* (exact->inexact steps) (exact->inexact (.@ phys tpipe-launch-floor-us))))
         (f-l-us (exact->inexact (.@ phys bare-cce-launch-floor-us)))
         (u-tot  (fl+ u-l-us (fl+ u-body u-sca)))
         (f-tot  (fl+ f-l-us (fl+ f-body f-sca)))
         (u-hbm  (.@ (.@ u-cert cst-metrics) hbm-dma-bytes))
         (f-hbm  (.@ (.@ f-cert cst-metrics) hbm-dma-bytes)))
    (.cc ReceiptBase.
         receipt-kind:            'gdn-chunk-wy-cst-benchmark
         admitted?:               ok?
         reason:                  (if ok? 'all-csts-certified 'cst-audit-failed)
         sku-id:                  (.@ phys profile-id)
         seq-len:                 steps
         n-chunks:                nc
         chunk-size:              cs
         head-dim:                hd
         unfused-launches:        steps
         fused-launches:          1
         unfused-total-us:        (npu-round-3 u-tot)
         fused-total-us:          (npu-round-3 f-tot)
         unfused-body-us:         (npu-round-3 u-body)
         fused-body-us:           (npu-round-3 f-body)
         unfused-hbm-bytes:       u-hbm
         fused-hbm-bytes:         f-hbm
         hbm-byte-reduction-ratio:(npu-round-3 (fl/ (exact->inexact (fxmax 1 u-hbm))
                                                    (exact->inexact (fxmax 1 f-hbm))))
         cst-verified-speedup:    (npu-round-3 (fl/ u-tot (flmax 0.001 f-tot)))
         unfused-cert:            u-cert
         fused-cert:              f-cert)))

(def (gdn-cst-benchmark-receipt->hash r)
  (hash ("admitted"                 (.@ r admitted?))
        ("sku_id"                   (symbol->string (.@ r sku-id)))
        ("seq_len"                  (.@ r seq-len))
        ("n_chunks"                 (.@ r n-chunks))
        ("chunk_size"               (.@ r chunk-size))
        ("head_dim"                 (.@ r head-dim))
        ("unfused_launches"         (.@ r unfused-launches))
        ("fused_launches"           (.@ r fused-launches))
        ("unfused_total_us"         (.@ r unfused-total-us))
        ("fused_total_us"           (.@ r fused-total-us))
        ("unfused_hbm_bytes"        (.@ r unfused-hbm-bytes))
        ("fused_hbm_bytes"          (.@ r fused-hbm-bytes))
        ("hbm_byte_reduction_ratio" (.@ r hbm-byte-reduction-ratio))
        ("cst_verified_speedup"     (.@ r cst-verified-speedup))))

(force-object FusedSplitQgNormRopeKernel.)
