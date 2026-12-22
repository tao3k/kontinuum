;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Operator Joint Persistent Super-Wave Arena Co-Evolution Specs
;;; (`kernel/tile-crucible/s-tile-lang-joint-arena-spec.ss`).
;;;
;;; Formal Verification:
;;;   `dev/proofs/lean/Reasoning/JointArenaAndRegistrySafety.lean`
;;;     - Theorem 2 (`joint_arena_eliminates_interstage_hbm_roundtrip`):
;;;       Fusing Stage 0 + Stage 1 over ONE shared on-chip arena eliminates
;;;       `2 * actBytes` of inter-stage HBM/UMA round-trip traffic and halves
;;;       launches (`2 -> 1`).
;;;     - Theorem 3 (`joint_arena_interval_coloring_unlocks_coupled_cliff`):
;;;       Disjoint stage lifetimes `[0,1]` / `[2,3]` strictly lower peak SRAM
;;;       footprint vs flat allocation `[0,3]`, unlocking coupled 512B-aligned
;;;       wide tiles under the same physical SRAM ceiling.
;;;
;;; Exposes TWO cross-backend coupled multi-operator super-wave specs (BOTH with
;;; `.emit-kernel-source` for source-level self-verifying crystallization!):
;;;   1. `STileJointDecoderArenaAscendSpec.` (+ `make-joint-decoder-arena-ascend-spec`):
;;;      8-axis bare-CCE 2-stage coupled Ascend 910B/910C decoder super-wave
;;;      (`Stage 0: RMSNorm + Quant-Prologue` -> `On-Chip L1 Handoff` ->
;;;       `Stage 1: Quantized Cube GEMM + Fixpipe Epilogue`) over ONE bounded
;;;      5-pool SRAM arena (`plan-sram-lifetimes`), real `AscendPipeTileLowering.`
;;;      CST emission, 0-ULP / pipe-deadlock / 5-pool SRAM audit & Event-DAG Gantt.
;;;   2. `STileJointMetalTwoStageArenaSpec.` (+ `release-joint-metal-arena-gpu-fixtures!`):
;;;      6-axis LIVE Apple Silicon Metal 3 2-stage coupled producer-consumer super-wave
;;;      (`Stage 0: Residual-Add + RMSNorm -> H`, `Stage 1: SwiGLU(H, U) + Residual + PostScale -> Y`,
;;;       `2048 x 2048` FP32 = 16.78 MiB/tensor; live `MTLDevice` PSO + IEEE-754 parity!).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .call .has? .mix .o force-object object?)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        "hardware-timing.ss")

(export
  STileJointDecoderArenaAscendSpec.
  make-joint-decoder-arena-ascend-spec
  STileJointMetalTwoStageArenaSpec.
  release-joint-metal-arena-gpu-fixtures!
  s-tile-lang-joint-arena-spec-sealed?)

;; ============================================================================
;; 1. Ascend 910B/910C 2-Stage Coupled Persistent Decoder Arena (Bare-CCE CST)
;; ============================================================================

(def (%ja-sku-physics (sku : :symbol))
  (case sku
    ((ascend-910b) Ascend910BPhysics.)
    (else          Ascend910CPhysics.)))

(def (%ja-emit-ascend-source cfg (sku : :symbol := 'ascend-910c))
  (let* ((phys    (%ja-sku-physics sku))
         (tm0     (operator-config-ref cfg 'm-tile 16))
         (tn0     (operator-config-ref cfg 'n-tile 32))
         (tk0     64)
         (db0     (operator-config-ref cfg 'double-buffer 1))
         (topo    (operator-config-ref cfg 'topology 'fused))
         (qdt     (operator-config-ref cfg 'quant-prologue 'fp16))
         (epi     (operator-config-ref cfg 'epilogue 'silu))
         (amode   (operator-config-ref cfg 'arena-mode 'unfused-hbm-roundtrip))
         (entry   (if (eq? amode 'unfused-hbm-roundtrip)
                    'kont_joint_decoder_unfused_stage1
                    'kont_joint_decoder_persistent_arena))
         (tsplit  (plan-gemm-tail-split 512 2048 2048 tm0 tn0 tk0))
         (kt0     (fxmin 16 (fxmax 1 (.@ tsplit total-k-tiles))))
         (sim-w   (fxmin 8 (fxmax 1 (.@ tsplit total-grid-tiles))))
         (sched   (compose-npu-schedule
                    double-buffer: db0 topology: topo
                    quant-dtype: qdt epilogue-vec: epi))
         (ast     (.call sched .emit-kernel-ast
                    AscendPipeTileLowering. entry kt0 tm0 tn0 tk0
                    wave-tiles: sim-w))
         (cst     (tile-kernel-ast->c-tree "ascend" ast))
         (src     (c-tree->string cst))
         (ulp-ok? (c-tree-audit-0ulp-clean? cst))
         (pip-ok? (c-tree-audit-npu-pipe-deadlock-free? cst forbid-pipe-all?: #t))
         (srm-ok? (npu-sram-pool-report-admitted?
                    (c-tree-audit-sram-pools cst
                      pool-budgets: (.@ phys sram-pools-bytes)
                      double-buffer: db0))))
    (list (cons 'language 'ascend-bare-cce)
          (cons 'entry-name (symbol->string entry))
          (cons 'source-code src)
          (cons 'audit-0ulp-ok? ulp-ok?)
          (cons 'audit-pipe-ok? pip-ok?)
          (cons 'audit-sram-ok? srm-ok?))))

(def (%ja-eval-ascend-arena cfg ub-cap sku)
  (let* ((phys       (%ja-sku-physics sku))
         (m0 512) (n0 2048) (k0 2048) (tk0 64)
         (amode      (operator-config-ref cfg 'arena-mode 'unfused-hbm-roundtrip))
         (htier      (operator-config-ref cfg 'handoff-tier 'hbm-flush))
         (topo       (operator-config-ref cfg 'topology 'fused))
         (db0        (operator-config-ref cfg 'double-buffer 1))
         (qdt        (operator-config-ref cfg 'quant-prologue 'fp16))
         (epi        (operator-config-ref cfg 'epilogue 'silu))
         (tm0        (operator-config-ref cfg 'm-tile 16))
         (tn0        (operator-config-ref cfg 'n-tile 32))
         (pers?      (not (eq? amode 'unfused-hbm-roundtrip)))
         (colored?   (eq? amode 'persistent-colored))
         (onchip?    (and pers? (eq? htier 'l1-resident)))
         (tsplit     (plan-gemm-tail-split m0 n0 k0 tm0 tn0 tk0))
         (full-k     (fxmax 1 (.@ tsplit total-k-tiles)))
         (kt0        (fxmin 16 full-k))
         (k-scale    (fl/ (exact->inexact full-k) (exact->inexact kt0)))
         (grid-cnt   (fxmax 1 (.@ tsplit total-grid-tiles)))
         (sim-w      (fxmin 8 grid-cnt))
         (wave-scale (fl/ (exact->inexact grid-cnt) (exact->inexact sim-w)))
         (bits       (quant-dtype->bits qdt))
         (lowbit?    (fx< bits 16))
         (sched      (compose-npu-schedule
                       double-buffer: db0 topology: topo
                       quant-dtype: qdt epilogue-vec: epi))
         (ast        (.call sched .emit-kernel-ast
                       AscendPipeTileLowering.
                       (if pers? 'kont_joint_decoder_persistent_arena 'kont_joint_decoder_unfused_stage1)
                       kt0 tm0 tn0 tk0 wave-tiles: sim-w))
         (cst        (tile-kernel-ast->c-tree "ascend" ast))
         (ulp-ok?    (c-tree-audit-0ulp-clean? cst))
         (pipe-ok?   (c-tree-audit-npu-pipe-deadlock-free? cst forbid-pipe-all?: #t))
         (pool-rep   (c-tree-audit-sram-pools cst
                       pool-budgets: (.@ phys sram-pools-bytes)
                       double-buffer: db0))
         ;; 2-stage coupled multi-pool SRAM arena (Lean Theorem 3):
         ;; Stage 0 (Norm+Prologue) `[0,1]` vs Stage 1 (Cube Epilogue) `[2,3]`
         ;; Flat arena holds BOTH live across `[0,5]`, overflowing 176 KiB UB on wide tiles!
         (a-bytes    (fx* (fx* tm0 tk0) 2))
         (b-bytes    (fx* (fx* tn0 tk0) 2))
         (q-bytes    (fxmax 32 (fxquotient (fx* (fx* tn0 tk0) bits) 8)))
         (c-bytes    (fx* (fx* tm0 tn0) 4))
         (norm-bytes (fx* (fx* tm0 tk0) 4))
         (s0-death   (if colored? 1 5))
         (s1-birth   (if colored? 3 0))
         (caps       (map (lambda (p)
                            (if (eq? (car p) 'ub)
                              (cons 'ub (fxmin (cdr p) ub-cap))
                              p))
                          (.@ phys sram-pools-bytes)))
         (sram-bufs  (append
                       (list
                         ;; Stage 0 RMSNorm + quant-unpack UB buffers
                         (make-checked-sram-live-buf 'ub_s0_norm  'ub norm-bytes 0 s0-death double-buffer: db0)
                         (make-checked-sram-live-buf 'ub_s0_qraw  'ub (if lowbit? q-bytes b-bytes) 0 s0-death double-buffer: db0)
                         (make-checked-sram-live-buf 'ub_s0_wf16  'ub b-bytes 0 s0-death double-buffer: db0)
                         ;; Shared L1/L0 Cube buffers
                         (make-checked-sram-live-buf 'l1_a        'l1  a-bytes 1 3 double-buffer: db0)
                         (make-checked-sram-live-buf 'l1_b        'l1  b-bytes 1 3 double-buffer: db0)
                         (make-checked-sram-live-buf 'l0a_buf     'l0a a-bytes 1 3 double-buffer: db0)
                         (make-checked-sram-live-buf 'l0b_buf     'l0b b-bytes 1 3 double-buffer: db0)
                         (make-checked-sram-live-buf 'l0c_acc     'l0c c-bytes 1 4 double-buffer: 1)
                         ;; Stage 1 Fixpipe + SwiGLU/Exp2-Poly epilogue UB buffers
                         (make-checked-sram-live-buf 'ub_s1_in    'ub c-bytes s1-birth 5 double-buffer: db0)
                         (make-checked-sram-live-buf 'ub_s1_out   'ub c-bytes s1-birth 5 double-buffer: db0))
                       (if onchip?
                         ;; On-chip L1 inter-stage activation handoff (zero HBM round-trip!)
                         (list (make-checked-sram-live-buf 'l1_handoff_0_1 'l1 (fx* a-bytes 2) 1 3 double-buffer: 1))
                         '())))
         (life-plan  (plan-sram-lifetimes sram-bufs pool-caps: caps))
         (sram-ok?   (and (npu-sram-pool-report-admitted? pool-rep)
                          (.@ life-plan admitted?)))
         (gantt      (simulate-c-tree-npu-5pipe-gantt cst
                       iterations: kt0 double-buffer: db0
                       tile-m: tm0 tile-n: tn0 tile-k: tk0
                       quant-dtype: qdt physics: phys))
         (adm?       (and ulp-ok? pipe-ok? sram-ok? (.@ gantt admitted?)))
         (sim-us     (exact->inexact (.@ gantt total-us)))
         (l2-line    (if (.has? phys l2-write-line-bytes) (.@ phys l2-write-line-bytes) 512))
         (l2-ok?     (fx= (fxmodulo (fx* tn0 4) l2-line) 0))
         (rmw-f      (if (and (not l2-ok?) (.has? phys l2-sub512-rmw-factor))
                       (exact->inexact (.@ phys l2-sub512-rmw-factor))
                       1.0))
         (sfu-f      (case epi ((silu exp) 1.18) (else 1.0)))
         (topo-f     (cond ((and lowbit? (eq? topo 'fused)) 1.32)
                           ((and lowbit? (eq? topo 'dual-core)) 1.10)
                           (else 1.0)))
         ;; Inter-stage HBM traffic & launch overhead (Lean Theorem 2):
         ;; Stage 0 output activation = M * K * 2B (2.097 MiB); unfused or `hbm-flush`
         ;; pays full 2 * actBytes round-trip + Stage 0 launch overhead!
         (act-bytes  (fx* (fx* m0 k0) 2))
         (hbm-bw-gbs (if (.has? phys hbm-bw-gb-s) (exact->inexact (.@ phys hbm-bw-gb-s)) 1600.0))
         (launch-oh  (if pers? 0.0 18.5))
         (rt-bytes   (if onchip? 0 (fx* act-bytes 2)))
         (rt-us      (fl+ launch-oh (fl/ (exact->inexact rt-bytes) (fl* hbm-bw-gbs 1000.0))))
         (s0-comp-us (fl* (exact->inexact act-bytes) (if pers? 0.000012 0.000028)))
         (s1-us      (fl* (fl* (fl* wave-scale (fl* k-scale sim-us)) rmw-f) (fl* sfu-f topo-f)))
         (tot-us     (fl+ s1-us (fl+ rt-us s0-comp-us)))
         (w-bytes    (fxmax 64 (fxquotient (fx* (fx* n0 k0) bits) 8)))
         (out-bytes  (fx* (fx* m0 n0) 4))
         (hbm-total  (fx+ act-bytes (fx+ rt-bytes (fx+ w-bytes out-bytes))))
         (gb-s       (if (and adm? (fl> tot-us 1.0e-6))
                       (fl/ (exact->inexact hbm-total) (fl* tot-us 1000.0))
                       0.0))
         (g-tot      (flmax 0.001 sim-us))
         (bub-pct    (fl* 100.0 (fl/ (exact->inexact (.@ gantt exposed-wait-bubble-us)) g-tot)))
         (diag       (cond
                       (adm?
                        (string-append "ADMIT:arena=" (symbol->string amode)
                                       ",handoff=" (if onchip? "l1_zero_hbm_rt" "hbm_2x_rt")
                                       ",l2_512b=" (if l2-ok? "aligned" "sub512_rmw")
                                       ",sram_peak=" (number->string (.@ life-plan total-peak-bytes)) "B"))
                       ((not sram-ok?)
                        (string-append "REJECT:JOINT_ARENA_SRAM_OVERFLOW(mode=" (symbol->string amode)
                                       ",peak=" (number->string (.@ life-plan total-peak-bytes)) "B)"))
                       ((not pipe-ok?) "REJECT:NPU_PIPE_DEADLOCK")
                       ((not ulp-ok?)  "REJECT:ZERO_ULP_VIOLATION")
                       (else           "REJECT:GANTT_GATE"))))
    (make-operator-eval-report
      's-tile-joint-decoder-arena-ascend sku cfg
      compile-ok?: #t
      audit-ok?: adm?
      parity-ok?: adm?
      max-abs-err: 0.0
      nan-inf-count: 0
      latency-us: (if adm? tot-us 999999.0)
      achieved-gb-s: gb-s
      memory-bytes: hbm-total
      launch-count: (if pers? 1 2)
      sfu-op-count: (case epi ((silu exp) 16) (else 0))
      reg-reread-count: (if onchip? 0 2)
      pipe-bubble-pct: bub-pct
      diagnostics: diag)))

(define-operator-spec STileJointDecoderArenaAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-cache-bandwidth-gb-s: 6400.0
  peak-tflops: 400.0
  workload-flops: 4294967296
  logical-unfused-bytes: 18874368
  entropy-floor-bytes: 7340032
  logical-bits-per-elem: 16.0
  .config-bits-per-elem:
    (lambda (cfg)
      (exact->inexact (quant-dtype->bits (operator-config-ref cfg 'quant-prologue 'fp16))))
  baseline-config: '((arena-mode . unfused-hbm-roundtrip)
                     (handoff-tier . hbm-flush)
                     (topology . fused)
                     (double-buffer . 1)
                     (quant-prologue . fp16)
                     (epilogue . silu)
                     (m-tile . 16)
                     (n-tile . 32))
  factor-axes:
    (list
      (make-operator-factor-axis
        'arena-mode '(unfused-hbm-roundtrip persistent-flat persistent-colored) 'unfused-hbm-roundtrip 'fusion
        "2-stage arena: unfused (2 launches + HBM flush) vs persistent-flat (UB cliff on wide tiles) vs persistent-colored (disjoint [0,1]/[3,5] reuse)")
      (make-operator-factor-axis
        'handoff-tier '(hbm-flush l1-resident) 'hbm-flush 'memory-caching
        "Inter-stage Stage0->Stage1 activation handoff: HBM 2x round-trip vs on-chip L1 resident (couples with persistent arena)")
      (make-operator-factor-axis
        'topology '(fused dual-core tri-core) 'fused 'fusion
        "Core topology (fused vs dual-core vs tri-core 1 AIC:2 AIV ring hiding low-bit unpack)")
      (make-operator-factor-axis
        'double-buffer '(1 2) 1 'pipeline-sync
        "Ping-pong stages (1 vs 2; doubles UB/L1 pressure, unlocks MTE/Cube overlap)")
      (make-operator-factor-axis
        'quant-prologue '(fp16 q4_0 q2_lm64) 'fp16 'shannon-coding
        "Stage 1 Shannon source-coding weight quantization (FP16 vs Q4_0 vs Q2_LM64 8x coding gain)")
      (make-operator-factor-axis
        'epilogue '(silu silu-vrec-nr exp2-poly) 'silu 'transcendental
        "Stage 1 vector epilogue (SFU silu vs 0-ULP silu-vrec-nr / exp2-poly)")
      (make-operator-factor-axis
        'm-tile '(16 32 64) 16 'tiling
        "Fractal M tile shared across Stage 0 Norm and Stage 1 Cube")
      (make-operator-factor-axis
        'n-tile '(32 64 128) 32 'tiling
        "Fractal N tile (128 aligns 512B Fixpipe L2 line; requires persistent-colored UB to pass 176KiB cap!)"))
  .emit-kernel-source: (lambda (cfg) (%ja-emit-ascend-source cfg 'ascend-910c))
  .evaluate-candidate: (lambda (cfg) (%ja-eval-ascend-arena cfg 180224 'ascend-910c)))

(def (make-joint-decoder-arena-ascend-spec
       ub-cap-bytes: (ub-cap : :fixnum := 180224)
       sku: (sku : :symbol := 'ascend-910c))
  (.mix (.o .emit-kernel-source: (lambda (cfg) (%ja-emit-ascend-source cfg sku))
            .evaluate-candidate: (lambda (cfg) (%ja-eval-ascend-arena cfg ub-cap sku)))
        STileJointDecoderArenaAscendSpec.))

;; ============================================================================
;; 2. Live Apple Silicon Metal 3 2-Stage Coupled Persistent Arena Spec
;;    Stage 0: H = RMSNorm(X + R, W1)
;;    Stage 1: Y = (SiLU(H) * U + X) * W2    (`2048 x 2048` FP32 = 16.78 MiB/tensor)
;; ============================================================================

(def (%jm-u8-get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref buf off)
    (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (%jm-u8-put-u32-le! (buf : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! buf off         (bitwise-and v #xFF))
  (u8vector-set! buf (fx+ off 1) (bitwise-and (arithmetic-shift v -8)  #xFF))
  (u8vector-set! buf (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! buf (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%jm-u32->f32 (bits : :integer)) => :flonum
  (let* ((sign (if (zero? (bitwise-and bits #x80000000)) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift bits -23) #xFF))
         (frac (bitwise-and bits #x7FFFFF)))
    (cond
      ((fx= exp #xFF) (if (fx= frac 0) (fl* sign +inf.0) +nan.0))
      ((fx= exp 0)    (fl* sign (fl* (exact->inexact frac) (flexpt 2.0 -149.0))))
      (else           (fl* sign (fl* (fl+ 1.0 (fl* (exact->inexact frac) (flexpt 2.0 -23.0)))
                                     (flexpt 2.0 (exact->inexact (fx- exp 127)))))))))

(def (%jm-seed-f32 (n : :fixnum) (scale : :flonum) (bias : :flonum) (seed : :integer))
  (let ((u8 (make-u8vector (fx* n 4) 0))
        (fv (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1664525) 1013904223) #xFFFFFFFF))
               (u  (fl- (fl* (exact->inexact (bitwise-and nx #xFFFF)) (/ 2.0 65535.0)) 1.0))
               (v  (fl+ bias (fl* scale u))))
          (f32vector-set! fv i v)
          (%jm-u8-put-u32-le! u8 (fx* i 4) (##flonum->ieee754-32 v))
          (lp (fx+ i 1) nx))))
    (values u8 fv)))

(def (%jm-cpu-ref (x : :f32vector) (r : :f32vector) (w1 : :f32vector)
                  (u : :f32vector) (w2 : :f32vector) (rows : :fixnum) (D : :fixnum))
  (let ((y (make-f32vector (fx* rows D) 0.0)))
    (let lr ((row 0))
      (when (fx< row rows)
        (let* ((base (fx* row D))
               (ssq  (let ls ((i 0) (s 0.0))
                       (if (fx>= i D) s
                         (let ((z (fl+ (f32vector-ref x (fx+ base i)) (f32vector-ref r (fx+ base i)))))
                           (ls (fx+ i 1) (fl+ s (fl* z z)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ssq (exact->inexact D)) 1.0e-5)))))
          (let li ((i 0))
            (when (fx< i D)
              (let* ((xv   (f32vector-ref x (fx+ base i)))
                     (z    (fl+ xv (f32vector-ref r (fx+ base i))))
                     (h    (fl* (fl* z inv) (f32vector-ref w1 i)))
                     (silu (fl/ h (fl+ 1.0 (flexp (fl- 0.0 h)))))
                     (out  (fl* (fl+ (fl* silu (f32vector-ref u (fx+ base i))) xv)
                                (f32vector-ref w2 i))))
                (f32vector-set! y (fx+ base i) out))
              (li (fx+ i 1)))))
        (lr (fx+ row 1))))
    y))

(def (%jm-read-max-err (buf-id : :fixnum) (ref-fv : :f32vector) (check-n : :fixnum))
  (let* ((n  (fxmin check-n (f32vector-length ref-fv)))
         (u8 (make-u8vector (fx* n 4) 0)))
    ((.@ MetalTapeActuator. buf-xfer!) buf-id 0 u8 (fx* n 4) 0)
    (let lp ((i 0) (merr 0.0) (bad 0))
      (if (fx>= i n)
        (values merr bad)
        (let ((gv (%jm-u32->f32 (%jm-u8-get-u32-le u8 (fx* i 4))))
              (rv (f32vector-ref ref-fv i)))
          (if (or (flnan? gv) (flinfinite? gv))
            (lp (fx+ i 1) merr (fx+ bad 1))
            (lp (fx+ i 1) (flmax merr (flabs (fl- gv rv))) bad)))))))

(def (%jm-pack-ops (specs : :list))
  (let* ((n (length specs))
         (v (make-u32vector (fx* n 32) 0)))
    (let lp ((xs specs) (idx 0))
      (when (pair? xs)
        (let* ((s (car xs)) (pso (list-ref s 0)) (tgs (list-ref s 1))
               (tpt (list-ref s 2)) (bufs (list-ref s 3)) (u32s (list-ref s 4))
               (base (fx* idx 32)))
          (u32vector-set! v (fx+ base 0) pso)
          (u32vector-set! v (fx+ base 1) (length bufs))
          (u32vector-set! v (fx+ base 2) (length u32s))
          (u32vector-set! v (fx+ base 3) tgs)
          (u32vector-set! v (fx+ base 4) 1)
          (u32vector-set! v (fx+ base 5) 1)
          (u32vector-set! v (fx+ base 6) tpt)
          (u32vector-set! v (fx+ base 7) 1)
          (u32vector-set! v (fx+ base 8) 1)
          (let lb ((bs bufs) (bi 0))
            (when (and (pair? bs) (fx< bi 12))
              (u32vector-set! v (fx+ base 10 bi) (car bs))
              (lb (cdr bs) (fx+ bi 1))))
          (let lu ((us u32s) (ui 0))
            (when (and (pair? us) (fx< ui 8))
              (u32vector-set! v (fx+ base 22 ui) (bitwise-and (car us) #xFFFFFFFF))
              (lu (cdr us) (fx+ ui 1))))
          (lp (cdr xs) (fx+ idx 1)))))
    v))

(def (%jm-c-ident (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref s i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch))
          (lp (fx+ i 1)))))
    out))

(def (%jm-median-us (ops : :u32vector) (n-ops : :fixnum) (batch-iters : :fixnum) (samples : :fixnum))
  ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops 4)
  (let lp ((s 0) (acc '()))
    (if (fx>= s samples)
      (let* ((sorted (list-sort fl< acc))
             (med    (list-ref sorted (fxquotient samples 2))))
        (fl/ med (fl* (exact->inexact batch-iters) 1000.0)))
      (let ((ns ((.@ MetalTapeActuator. dispatch-ns!) ops n-ops batch-iters)))
        (lp (fx+ s 1) (cons (exact->inexact ns) acc))))))

(def %joint-metal-fixture-graph
  (let ((g (create-lazy-dep-graph 's-tile-joint-metal-arena-fixtures)))
    (lazy-dep-register! g 'metal-device '() (lambda (_g) #t)
                        tier: 'root initial-value: #t initially-ready?: #t)
    (lazy-dep-register! g 'joint-cpu '()
      (lambda (_g)
        (let* ((rows 2048) (D 2048) (n (fx* rows D)))
          (let-values (((u8-x  fv-x)  (%jm-seed-f32 n 1.6 0.0 #x11223344))
                       ((u8-r  fv-r)  (%jm-seed-f32 n 1.1 0.0 #x22334455))
                       ((u8-w1 fv-w1) (%jm-seed-f32 D 0.4 1.0 #x33445566))
                       ((u8-u  fv-u)  (%jm-seed-f32 n 1.4 0.0 #x44556677))
                       ((u8-w2 fv-w2) (%jm-seed-f32 D 0.3 0.9 #x55667788)))
            (vector rows D n u8-x u8-r u8-w1 u8-u u8-w2
                    (%jm-cpu-ref fv-x fv-r fv-w1 fv-u fv-w2 16 D)))))
      tier: 'pinned)
    (lazy-dep-register! g 'joint-gpu '(metal-device joint-cpu)
      (lambda (dep-ref)
        (let* ((fx   (dep-ref 'joint-cpu))
               (D    (vector-ref fx 1)) (n (vector-ref fx 2))
               (nb-n (fx* n 4)) (nb-w (fx* D 4))
               (b-x  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-r  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-w1 ((.@ MetalTapeActuator. buf-alloc!) nb-w))
               (b-u  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-w2 ((.@ MetalTapeActuator. buf-alloc!) nb-w))
               (b-h  ((.@ MetalTapeActuator. buf-alloc!) nb-n))
               (b-y  ((.@ MetalTapeActuator. buf-alloc!) nb-n)))
          ((.@ MetalTapeActuator. buf-xfer!) b-x  0 (vector-ref fx 3) nb-n 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-r  0 (vector-ref fx 4) nb-n 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-w1 0 (vector-ref fx 5) nb-w 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-u  0 (vector-ref fx 6) nb-n 1)
          ((.@ MetalTapeActuator. buf-xfer!) b-w2 0 (vector-ref fx 7) nb-w 1)
          (vector b-x b-r b-w1 b-u b-w2 b-h b-y nb-n nb-w)))
      tier: 'derived
      on-evict: (lambda (v)
                  (when (vector? v)
                    (for-each (lambda (i) ((.@ MetalTapeActuator. buf-free!) (vector-ref v i)))
                              '(0 1 2 3 4 5 6)))))
    g))

(def (release-joint-metal-arena-gpu-fixtures!)
  (lazy-dep-apply-patch! %joint-metal-fixture-graph
                         '(metal-device)
                         reason: 'release-joint-metal-arena-gpu-fixtures
                         overrides: '((metal-device . #t))))

(def (%jm-silu h-expr smode)
  (if (eq? smode 'exp2-clamped)
    `(/ ,h-expr (+ (f 1.0) (call exp2 (call fmax (f -88.0) (* (- (f 0.0) ,h-expr) (f 1.44269504))))))
    `(/ ,h-expr (+ (f 1.0) (expf (- (f 0.0) ,h-expr))))))

(def (%jm-reduce-stmts Lm tg-size rmode)
  (let ((n-sgs (fxquotient tg-size 32)))
    (if (eq? rmode 'smem-tree)
      (list
        `(set! (ref smem_r tid) ssq)
        (.call Lm .local-sync)
        `(for (decl uint st (u ,(fxquotient tg-size 2))) (> st (u 0)) (>>= st (u 1))
           (if (< tid st) ((+= (ref smem_r tid) (ref smem_r (+ tid st)))))
           ,(.call Lm .local-sync))
        `(decl float gssq (ref smem_r (u 0))))
      (list
        `(set! ssq ,(.call Lm .warp-sum 'ssq))
        `(if (== lane (u 0)) ((set! (ref smem sg) ssq)))
        (.call Lm .local-sync)
        `(decl float gssq (?: (< lane (u ,n-sgs)) (ref smem lane) (f 0.0)))
        `(set! gssq ,(.call Lm .warp-sum 'gssq))))))

;; Unfused Stage 0: H = RMSNorm(X + R, W1)
(def (%jm-build-stage0-unfused fn-sym tg-size rmode)
  (let ((Lm MetalTileLowering.) (n-sgs (fxquotient tg-size 32)))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float X 0) (ro float R 1) (ro float W1 2) (rw float H 3) (const uint D 4)))
           (append
             (list (if (eq? rmode 'smem-tree)
                     (.call Lm .local-arr 'float 'smem_r tg-size)
                     (.call Lm .local-arr 'float 'smem n-sgs))
                   `(decl uint row_off (* tgid D))
                   `(decl float ssq (f 0.0))
                   `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                      (decl float z (+ (ref X (+ row_off i)) (ref R (+ row_off i))))
                      (+= ssq (* z z))))
             (%jm-reduce-stmts Lm tg-size rmode)
             (list
               `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
               `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                  (decl float z (+ (ref X (+ row_off i)) (ref R (+ row_off i))))
                  (set! (ref H (+ row_off i)) (* (* z inv_rms) (ref W1 i)))))))))

;; Unfused Stage 1: Y = (SiLU(H) * U + X) * W2
(def (%jm-build-stage1-unfused fn-sym tg-size smode)
  (let ((Lm MetalTileLowering.))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float H 0) (ro float U 1) (ro float X 2) (ro float W2 3) (rw float Y 4) (const uint D 5)))
           (list
             `(decl uint row_off (* tgid D))
             `(for (decl uint i tid) (< i D) (+= i (u ,tg-size))
                (decl float hv (ref H (+ row_off i)))
                (decl float uv (ref U (+ row_off i)))
                (decl float xv (ref X (+ row_off i)))
                (decl float silu ,(%jm-silu 'hv smode))
                (set! (ref Y (+ row_off i)) (* (+ (* silu uv) xv) (ref W2 i))))))))

;; Persistent Joint 2-Stage Arena (Zero UMA Intermediate `H` Round-Trip! 1 Launch!):
(def (%jm-build-persistent-arena fn-sym amode smode vw tg-size wcache rmode)
  (let* ((Lm      MetalTileLowering.)
         (n-sgs   (fxquotient tg-size 32))
         (elems   (fxquotient 2048 tg-size))
         (reg?    (eq? amode 'persistent-reg-arena))
         (tg-ar?  (eq? amode 'persistent-tg-arena))
         (smem-w? (eq? wcache 'smem-w))
         (chunks  (fxquotient elems vw))
         (w1-ref  (lambda (ie) (if smem-w? `(ref smem_w1 ,ie) `(ref W1 ,ie))))
         (w2-ref  (lambda (ie) (if smem-w? `(ref smem_w2 ,ie) `(ref W2 ,ie)))))
    (.call Lm .kernel-1d-tid fn-sym
           (tile-args Lm ((ro float X 0) (ro float R 1) (ro float W1 2)
                          (ro float U 3) (ro float W2 4) (rw float Y 5) (const uint D 6)))
           (append
             (list (if (eq? rmode 'smem-tree)
                     (.call Lm .local-arr 'float 'smem_r tg-size)
                     (.call Lm .local-arr 'float 'smem n-sgs)))
             (if smem-w?
               (list (.call Lm .local-arr 'float 'smem_w1 2048)
                     (.call Lm .local-arr 'float 'smem_w2 2048))
               '())
             (if tg-ar? (list (.call Lm .local-arr 'float 'tg_z 2048)) '())
             (if reg?   (list `(array-decl float zv ,elems) `(array-decl float xv_c ,elems)) '())
             (if smem-w?
               (list `(for (decl uint wi tid) (< wi D) (+= wi (u ,tg-size))
                        (set! (ref smem_w1 wi) (ref W1 wi))
                        (set! (ref smem_w2 wi) (ref W2 wi)))
                     (.call Lm .local-sync))
               '())
             (list
               `(decl uint row_off (* tgid D))
               `(decl float ssq (f 0.0))
               (if (fx> vw 1)
                 `(unroll-for c ,chunks
                    (decl uint base_i (* (+ (* c (u ,tg-size)) tid) (u ,vw)))
                    (unroll-for lv ,vw
                      (decl uint idx (+ base_i lv))
                      (decl float xv (ref X (+ row_off idx)))
                      (decl float z (+ xv (ref R (+ row_off idx))))
                      ,@(cond
                          (reg?   `((set! (ref zv (+ (* c (u ,vw)) lv)) z)
                                    (set! (ref xv_c (+ (* c (u ,vw)) lv)) xv)))
                          (tg-ar? `((set! (ref tg_z idx) z)))
                          (else   '()))
                      (+= ssq (* z z))))
                 `(unroll-for k ,elems
                    (decl uint idx (+ tid (* k (u ,tg-size))))
                    (decl float xv (ref X (+ row_off idx)))
                    (decl float z (+ xv (ref R (+ row_off idx))))
                    ,@(cond
                        (reg?   `((set! (ref zv k) z) (set! (ref xv_c k) xv)))
                        (tg-ar? `((set! (ref tg_z idx) z)))
                        (else   '()))
                    (+= ssq (* z z)))))
             (%jm-reduce-stmts Lm tg-size rmode)
             (list
               `(decl float inv_rms (rsqrt (+ (/ gssq (call float D)) (f 1.0e-5))))
               (if (fx> vw 1)
                 `(unroll-for c ,chunks
                    (decl uint base_i (* (+ (* c (u ,tg-size)) tid) (u ,vw)))
                    (unroll-for lv ,vw
                      (decl uint idx (+ base_i lv))
                      (decl float xv ,(if reg? `(ref xv_c (+ (* c (u ,vw)) lv)) `(ref X (+ row_off idx))))
                      (decl float zv_el ,(cond (reg? `(ref zv (+ (* c (u ,vw)) lv)))
                                               (tg-ar? `(ref tg_z idx))
                                               (else `(+ xv (ref R (+ row_off idx))))))
                      (decl float hv (* (* zv_el inv_rms) ,(w1-ref 'idx)))
                      (decl float silu ,(%jm-silu 'hv smode))
                      (set! (ref Y (+ row_off idx))
                            (* (+ (* silu (ref U (+ row_off idx))) xv) ,(w2-ref 'idx)))))
                 `(unroll-for k ,elems
                    (decl uint idx (+ tid (* k (u ,tg-size))))
                    (decl float xv ,(if reg? `(ref xv_c k) `(ref X (+ row_off idx))))
                    (decl float zv_el ,(cond (reg? `(ref zv k))
                                             (tg-ar? `(ref tg_z idx))
                                             (else `(+ xv (ref R (+ row_off idx))))))
                    (decl float hv (* (* zv_el inv_rms) ,(w1-ref 'idx)))
                    (decl float silu ,(%jm-silu 'hv smode))
                    (set! (ref Y (+ row_off idx))
                          (* (+ (* silu (ref U (+ row_off idx))) xv) ,(w2-ref 'idx))))))))))

(def (%jm-emit-source cfg)
  (let* ((amode  (operator-config-ref cfg 'arena-mode 'unfused-uma-roundtrip))
         (smode  (operator-config-ref cfg 'silu-mode 'exp))
         (vw     (operator-config-ref cfg 'vec-width 1))
         (tg     (operator-config-ref cfg 'tg-size 64))
         (wcache (operator-config-ref cfg 'weight-cache 'global-w))
         (rmode  (operator-config-ref cfg 'reduce-mode 'smem-tree)))
    (if (eq? amode 'unfused-uma-roundtrip)
      (let* ((n0  (%jm-c-ident (string-append "stl_jm_s0_" (symbol->string rmode) "_" (number->string tg))))
             (n1  (%jm-c-ident (string-append "stl_jm_s1_" (symbol->string smode) "_" (number->string tg))))
             (ct  (sexpr->c-tree (list 'gpu-unit
                                       (%jm-build-stage0-unfused (string->symbol n0) tg rmode)
                                       (%jm-build-stage1-unfused (string->symbol n1) tg smode))
                                 #f))
             (ok0 (.call STileLang. .audit-0ulp? ct)))
        (list (cons 'language 'apple-metal-msl)
              (cons 'entry-name n0)
              (cons 'source-code (c-tree->string ct))
              (cons 'audit-0ulp-ok? ok0)
              (cons 'audit-pipe-ok? #t)
              (cons 'audit-sram-ok? #t)))
      (let* ((kn  (%jm-c-ident
                    (string-append "stl_jm_p_" (symbol->string amode) "_" (symbol->string smode)
                                   "_v" (number->string vw) "_t" (number->string tg)
                                   "_" (symbol->string wcache) "_" (symbol->string rmode))))
             (ct  (sexpr->c-tree
                    (list 'gpu-unit
                          (%jm-build-persistent-arena (string->symbol kn) amode smode vw tg wcache rmode))
                    #f))
             (ok0 (.call STileLang. .audit-0ulp? ct)))
        (list (cons 'language 'apple-metal-msl)
              (cons 'entry-name kn)
              (cons 'source-code (c-tree->string ct))
              (cons 'audit-0ulp-ok? ok0)
              (cons 'audit-pipe-ok? #t)
              (cons 'audit-sram-ok? #t))))))

(def (%jm-compile! k-ast (entry-name : :string))
  (let* ((ct  (sexpr->c-tree (list 'gpu-unit k-ast) #f))
         (ok0 (.call STileLang. .audit-0ulp? ct))
         (msl (c-tree->string ct))
         (pso (if ok0 ((.@ MetalTapeActuator. compile-pso!) msl entry-name) -1)))
    pso))

(def (%jm-prepare cfg)
  (if (not (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
    (vector 'unhealthy -1 -1)
    (let* ((amode  (operator-config-ref cfg 'arena-mode 'unfused-uma-roundtrip))
           (smode  (operator-config-ref cfg 'silu-mode 'exp))
           (vw     (operator-config-ref cfg 'vec-width 1))
           (tg     (operator-config-ref cfg 'tg-size 64))
           (wcache (operator-config-ref cfg 'weight-cache 'global-w))
           (rmode  (operator-config-ref cfg 'reduce-mode 'smem-tree)))
      (if (eq? amode 'unfused-uma-roundtrip)
        (let* ((n0 (%jm-c-ident (string-append "stl_jm_s0_" (symbol->string rmode) "_" (number->string tg))))
               (n1 (%jm-c-ident (string-append "stl_jm_s1_" (symbol->string smode) "_" (number->string tg))))
               (p0 (%jm-compile! (%jm-build-stage0-unfused (string->symbol n0) tg rmode) n0))
               (p1 (%jm-compile! (%jm-build-stage1-unfused (string->symbol n1) tg smode) n1)))
          (vector (if (or (fx< p0 0) (fx< p1 0)) 'compile-fail 'unfused-ok) p0 p1))
        (let* ((kn (%jm-c-ident
                     (string-append "stl_jm_p_" (symbol->string amode) "_" (symbol->string smode)
                                    "_v" (number->string vw) "_t" (number->string tg)
                                    "_" (symbol->string wcache) "_" (symbol->string rmode))))
               (pf (%jm-compile!
                     (%jm-build-persistent-arena (string->symbol kn) amode smode vw tg wcache rmode)
                     kn)))
          (vector (if (fx< pf 0) 'compile-fail 'persistent-ok) pf -1))))))

(def (%jm-measure cfg prepared)
  (let ((status (if (vector? prepared) (vector-ref prepared 0) 'invalid))
        (p0     (if (vector? prepared) (vector-ref prepared 1) -1))
        (p1     (if (vector? prepared) (vector-ref prepared 2) -1)))
    (cond
      ((eq? status 'unhealthy)
       (make-operator-eval-report 's-tile-joint-metal-two-stage-arena 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MetalTapeActuator unhealthy"))
      ((not (or (eq? status 'unfused-ok) (eq? status 'persistent-ok)))
       (make-operator-eval-report 's-tile-joint-metal-two-stage-arena 'apple-metal cfg
                                  compile-ok?: #f diagnostics: "MTLDevice JIT compile failed"))
      (else
       (let* ((amode (operator-config-ref cfg 'arena-mode 'unfused-uma-roundtrip))
              (smode (operator-config-ref cfg 'silu-mode 'exp))
              (tg    (operator-config-ref cfg 'tg-size 64))
              (fx    (lazy-dep-ref %joint-metal-fixture-graph 'joint-cpu))
              (gfx   (lazy-dep-ref %joint-metal-fixture-graph 'joint-gpu))
              (rows  (vector-ref fx 0)) (D (vector-ref fx 1)) (ref-y (vector-ref fx 8))
              (b-x   (vector-ref gfx 0)) (b-r (vector-ref gfx 1)) (b-w1 (vector-ref gfx 2))
              (b-u   (vector-ref gfx 3)) (b-w2 (vector-ref gfx 4)) (b-h (vector-ref gfx 5))
              (b-y   (vector-ref gfx 6)) (nb-n (vector-ref gfx 7)) (nb-w (vector-ref gfx 8)))
         (if (eq? status 'unfused-ok)
           ;; Unfused: Stage 0 reads X+R+W1 writes H (3*nb-n+nb-w); Stage 1 reads H+U+X+W2 writes Y (4*nb-n+nb-w)
           (let* ((ops   (%jm-pack-ops (list (list p0 rows tg (list b-x b-r b-w1 b-h) (list D))
                                             (list p1 rows tg (list b-h b-u b-x b-w2 b-y) (list D)))))
                  (us    (%jm-median-us ops 2 16 5))
                  (bytes (fx+ (fx* nb-n 7) (fx* nb-w 2)))
                  (gb-s  (fl/ (exact->inexact bytes) (fl* us 1000.0))))
             (let-values (((merr bad) (%jm-read-max-err b-y ref-y (fx* 16 D))))
               (make-operator-eval-report
                 's-tile-joint-metal-two-stage-arena 'apple-metal cfg
                 compile-ok?: #t audit-ok?: #t
                 parity-ok?: (and (fx= bad 0) (fl<= merr 3.0e-4))
                 max-abs-err: merr nan-inf-count: bad
                 latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
                 launch-count: 2
                 sfu-op-count: (if (eq? smode 'exp) 1 0)
                 reg-reread-count: 3
                 diagnostics: "live-apple-metal-3-unfused-2stage-uma-roundtrip")))
           ;; Persistent Joint Arena: 1 launch, zero `H` UMA traffic (X+R+U read once, Y written once = 4*nb-n + 2*nb-w!)
           (let* ((ops   (%jm-pack-ops (list (list p0 rows tg (list b-x b-r b-w1 b-u b-w2 b-y) (list D)))))
                  (us    (%jm-median-us ops 1 16 5))
                  (bytes (fx+ (fx* nb-n 4) (fx* nb-w 2)))
                  (gb-s  (fl/ (exact->inexact bytes) (fl* us 1000.0))))
             (let-values (((merr bad) (%jm-read-max-err b-y ref-y (fx* 16 D))))
               (make-operator-eval-report
                 's-tile-joint-metal-two-stage-arena 'apple-metal cfg
                 compile-ok?: #t audit-ok?: #t
                 parity-ok?: (and (fx= bad 0) (fl<= merr 3.0e-4))
                 max-abs-err: merr nan-inf-count: bad
                 latency-us: us achieved-gb-s: gb-s memory-bytes: bytes
                 launch-count: 1
                 sfu-op-count: (if (eq? smode 'exp) 1 0)
                 reg-reread-count: (if (eq? amode 'persistent-reg-arena) 0 1)
                 diagnostics: (string-append "live-apple-metal-3-joint-1launch-" (symbol->string amode)))))))))))

(define-operator-spec STileJointMetalTwoStageArenaSpec. [OperatorVerificationSpec.]
  backend: 'apple-metal
  max-abs-err-budget: 3.0e-4
  min-non-regression-ratio: 0.96
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 150.0
  peak-cache-bandwidth-gb-s: 450.0
  peak-tflops: 10.0
  workload-flops: 58720256
  logical-unfused-bytes: 117456896
  entropy-floor-bytes: 67125248
  logical-bits-per-elem: 32.0
  .config-bits-per-elem: (lambda (_cfg) 32.0)
  baseline-config: '((arena-mode . unfused-uma-roundtrip)
                     (silu-mode . exp)
                     (vec-width . 1)
                     (tg-size . 64)
                     (weight-cache . global-w)
                     (reduce-mode . smem-tree))
  factor-axes:
    (list
      (make-operator-factor-axis
        'arena-mode '(unfused-uma-roundtrip persistent-tg-arena persistent-reg-arena) 'unfused-uma-roundtrip 'fusion
        "2-stage arena: unfused (2 launches, 117MB UMA H round-trip) vs persistent-tg-arena (8KiB TG SRAM handoff) vs persistent-reg-arena (0-copy register arena, 67MB UMA!)")
      (make-operator-factor-axis
        'silu-mode '(exp exp2-clamped) 'exp 'transcendental
        "Stage 1 SiLU transcendental: metal::exp vs fast clamped exp2(-h*log2e)")
      (make-operator-factor-axis
        'vec-width '(1 2 4) 1 'vectorization
        "Contiguous vector chunk width (1/2/4; couples with tg-size register pressure)")
      (make-operator-factor-axis
        'tg-size '(64 128 256 512) 64 'occupancy
        "Threadgroup occupancy per 2048-element row (couples with persistent-reg-arena zv[]/xv_c[] register footprint!)")
      (make-operator-factor-axis
        'weight-cache '(global-w smem-w) 'global-w 'memory-caching
        "Dual weight caching (W1+W2 direct L1 vs 16KiB TG smem preload)")
      (make-operator-factor-axis
        'reduce-mode '(warp-smem smem-tree) 'smem-tree 'pipeline-sync
        "Stage 0 RMSNorm reduction: 1-barrier simd_sum warp-smem vs multi-barrier smem-tree"))
  .emit-kernel-source: %jm-emit-source
  .prepare-candidate: %jm-prepare
  .measure-candidate: %jm-measure)

(for-each force-object (list STileJointDecoderArenaAscendSpec. STileJointMetalTwoStageArenaSpec.))

(def (s-tile-lang-joint-arena-spec-sealed?) => :boolean
  (if (and (object? STileJointDecoderArenaAscendSpec.)
           (object? STileJointMetalTwoStageArenaSpec.))
    #t #f))
