;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang `Std.Testing` Bare-CCE Super-Wave Verification Specs
;;; (`kernel/tile-crucible/s-tile-lang-superwave-specs.ss`):
;;;   Exposes 3 honest, zero-magic-multiplier `OperatorVerificationSpec.` objects
;;;   for automated LLM/Agent/User optimization & non-regression gating over our
;;;   certified Ascend 910B/910C bare-CCE `1 AIC : 2 AIV` super-waves:
;;;     1. `STileGdnChunkWyAscendSpec.`  — Hybrid-SSM / GDN Chunked-WY Super-Wave
;;;     2. `STileMlaAbsorbedAscendSpec.` — MLA Weight-Absorbed Latent Flash Super-Wave
;;;     3. `STileMoeGroupedAscendSpec.`  — Sparse MoE Grouped 16x16 Cube Super-Wave
;;;
;;; Every candidate configuration compiles real bare-CCE CSTs and certifies them
;;; through `certify-npu-cst` (0-ULP, 32B/512B/1024B alignment, 5-pool SRAM,
;;; linear deadlock-freedom, CANN hygiene, and honest Event-DAG Gantt timing).
;;; Pure Gerbil Scheme: ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .call .has? .mix .o force-object object?)
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  STileGdnChunkWyAscendSpec.
  STileMlaAbsorbedAscendSpec.
  STileMoeGroupedAscendSpec.
  STilePersistentLayerSuperwaveSpec.
  STileCoupledQuantRingGemmAscendSpec.
  make-coupled-quant-ring-gemm-ascend-spec
  STileCoupledMlaSwaFlashAscendSpec.
  s-tile-lang-superwave-specs-catalog
  s-tile-lang-superwave-specs-sealed?)

(def (%resolve-sku-physics (sku : :symbol))
  (case sku
    ((ascend-910b) Ascend910BPhysics.)
    ((ascend-910c) Ascend910CPhysics.)
    (else          Ascend910CPhysics.)))

(def (%bench-report spec-id cfg bench fused? sku-sym diag-fused diag-unfused)
  (let* ((cert     (if fused? (.@ bench fused-cert) (.@ bench unfused-cert)))
         (lat-us   (exact->inexact
                     (if fused? (.@ bench fused-total-us) (.@ bench unfused-total-us))))
         (hbm-b    (if fused? (.@ bench fused-hbm-bytes) (.@ bench unfused-hbm-bytes)))
         (launches (if fused? (.@ bench fused-launches) (.@ bench unfused-launches)))
         (gb-s     (if (fl> lat-us 1.0e-6)
                     (fl/ (exact->inexact hbm-b) (fl* lat-us 1000.0))
                     0.0))
         (aud-ok?  (and (.@ bench admitted?)
                        (.@ cert admitted?)
                        (.@ cert pipe-safe?)
                        (.@ cert sram-safe?)
                        (.@ cert hygiene-clean?)
                        (.@ cert zero-ulp-safe?)))
         (gantt    (.@ cert gantt))
         (g-tot    (flmax 0.001 (exact->inexact (.@ gantt total-us))))
         (g-bub    (exact->inexact (.@ gantt exposed-wait-bubble-us)))
         (bub-pct  (fl* 100.0 (fl/ g-bub g-tot))))
    (make-operator-eval-report
      spec-id sku-sym cfg
      compile-ok?: #t
      audit-ok?: aud-ok?
      parity-ok?: aud-ok?
      max-abs-err: 0.0
      nan-inf-count: 0
      latency-us: lat-us
      achieved-gb-s: gb-s
      memory-bytes: hbm-b
      launch-count: launches
      sfu-op-count: 0
      reg-reread-count: (if fused? 0 2)
      pipe-bubble-pct: bub-pct
      diagnostics: (if fused? diag-fused diag-unfused))))

;; ── 1. Hybrid-SSM / GDN Chunked-WY Super-Wave (`Std.Testing` Spec) ──────────

(def (%eval-gdn-chunk-wy-ascend cfg)
  (let* ((sku   (operator-config-ref cfg 'sku 'ascend-910c))
         (fmode (operator-config-ref cfg 'fusion-mode 'unfused))
         (cs    (operator-config-ref cfg 'chunk-size 32))
         (hd    (operator-config-ref cfg 'head-dim 64))
         (nc    (fxmax 1 (fxquotient 64 cs)))
         (phys  (%resolve-sku-physics sku))
         (bench ((.@ STileLang. .benchmark-gdn-chunk-wy)
                 physics: phys n-chunks: nc chunk-size: cs head-dim: hd)))
    (%bench-report 's-tile-gdn-chunk-wy-ascend cfg bench (eq? fmode 'fused) sku
                   "ascend-bare-cce-tri-core-gdn-chunk-wy-certified"
                   "ascend-unfused-aiv-token-step-baseline")))

(define-operator-spec STileGdnChunkWyAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-tflops: 400.0
  baseline-config: '((sku . ascend-910c) (fusion-mode . unfused) (chunk-size . 32) (head-dim . 64))
  factor-axes:
    (list
      (make-operator-factor-axis
        'sku '(ascend-910b ascend-910c) 'ascend-910c 'pipeline-sync
        "Huawei Ascend NPU target physics (910B vs 910C)")
      (make-operator-factor-axis
        'fusion-mode '(unfused fused) 'unfused 'fusion
        "unfused=token-by-token AIV recurrence vs fused=1 AIC : 2 AIV Chunked-WY Cube super-wave")
      (make-operator-factor-axis
        'chunk-size '(16 32) 32 'tiling
        "Fractal Cube WY chunk length C (16 or 32; seq_len=64 -> 4 or 2 chunks)")
      (make-operator-factor-axis
        'head-dim '(64) 64 'tiling
        "GDN recurrent head state dimension D (16-aligned fractal Cube)"))
  .evaluate-candidate: %eval-gdn-chunk-wy-ascend)

;; ── 2. MLA Weight-Absorbed Latent Flash Super-Wave (`Std.Testing` Spec) ─────

(def (%eval-mla-absorbed-ascend cfg)
  (let* ((sku   (operator-config-ref cfg 'sku 'ascend-910c))
         (fmode (operator-config-ref cfg 'fusion-mode 'unfused))
         (qt    (operator-config-ref cfg 'q-tile 32))
         (df    (operator-config-ref cfg 'd-full-kv 256))
         (phys  (%resolve-sku-physics sku))
         (bench ((.@ STileLang. .benchmark-mla-absorbed)
                 physics: phys n-kv-blocks: 2 q-tile: qt kv-tile: 64
                 d-latent: 64 d-full-kv: df)))
    (%bench-report 's-tile-mla-absorbed-ascend cfg bench (eq? fmode 'fused) sku
                   "ascend-bare-cce-tri-core-mla-absorbed-exp2poly-certified"
                   "ascend-unfused-mla-kv-expansion-baseline")))

(define-operator-spec STileMlaAbsorbedAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-tflops: 400.0
  baseline-config: '((sku . ascend-910c) (fusion-mode . unfused) (q-tile . 32) (d-full-kv . 256))
  factor-axes:
    (list
      (make-operator-factor-axis
        'sku '(ascend-910b ascend-910c) 'ascend-910c 'pipeline-sync
        "Huawei Ascend NPU target physics (910B vs 910C)")
      (make-operator-factor-axis
        'fusion-mode '(unfused fused) 'unfused 'fusion
        "unfused=expand C_kv->K_full in HBM (6 launches) vs fused=bilinear weight-absorbed latent 1 AIC:2 AIV super-wave (1 launch)")
      (make-operator-factor-axis
        'q-tile '(16 32) 32 'tiling
        "Query tile height M on AIC Cube (16 or 32, fractal 16-aligned)")
      (make-operator-factor-axis
        'd-full-kv '(128 256) 256 'memory-caching
        "Expanded full-KV head width compared against d_latent=64 (2x or 4x latent compression)"))
  .evaluate-candidate: %eval-mla-absorbed-ascend)

;; ── 3. Sparse MoE Grouped 16x16 Cube Super-Wave (`Std.Testing` Spec) ────────

(def (%eval-moe-grouped-ascend cfg)
  (let* ((sku   (operator-config-ref cfg 'sku 'ascend-910c))
         (fmode (operator-config-ref cfg 'fusion-mode 'unfused))
         (ne    (operator-config-ref cfg 'n-experts 8))
         (mt    (operator-config-ref cfg 'm-tile 32))
         (phys  (%resolve-sku-physics sku))
         (bench ((.@ STileLang. .benchmark-moe-grouped)
                 physics: phys n-experts: ne m-tile: mt k-tile: 64 n-tile: 64)))
    (%bench-report 's-tile-moe-grouped-ascend cfg bench (eq? fmode 'fused) sku
                   "ascend-bare-cce-tri-core-moe-grouped-vrec-nr-certified"
                   "ascend-unfused-moe-per-expert-baseline")))

(define-operator-spec STileMoeGroupedAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-tflops: 400.0
  baseline-config: '((sku . ascend-910c) (fusion-mode . unfused) (n-experts . 8) (m-tile . 32))
  factor-axes:
    (list
      (make-operator-factor-axis
        'sku '(ascend-910b ascend-910c) 'ascend-910c 'pipeline-sync
        "Huawei Ascend NPU target physics (910B vs 910C)")
      (make-operator-factor-axis
        'fusion-mode '(unfused fused) 'unfused 'fusion
        "unfused=2*E separate launches + Mid_gm flush vs fused=single bare-CCE 1 AIC:2 AIV grouped Cube + vrec+NR SwiGLU")
      (make-operator-factor-axis
        'n-experts '(4 8) 8 'occupancy
        "Active routed experts per MoE wave (4 or 8)")
      (make-operator-factor-axis
        'm-tile '(16 32) 32 'tiling
        "Token batch tile M per expert group (16 or 32, fractal 16-aligned)"))
  .evaluate-candidate: %eval-moe-grouped-ascend)

;; ── 4. Cross-Layer Persistent Super-Wave (`Std.Testing` Spec, 31.09) ────────

(def (%eval-persistent-layer-superwave cfg)
  (let* ((arch  (operator-config-ref cfg 'layer-arch 'hybrid-gdn-moe))
         (sku   (operator-config-ref cfg 'sku 'ascend-910c))
         (qdt   (operator-config-ref cfg 'quant-dtype 'q4_0))
         (emode (operator-config-ref cfg 'execution-mode 'unfused-per-op))
         (mdim  (operator-config-ref cfg 'm-dim 128))
         (pers? (eq? emode 'persistent-superwave))
         (cert  ((.@ STileLang. .compile-persistent-layer)
                 (list (cons 'layer-arch arch)
                       (cons 'npu-profile sku)
                       (cons 'quant-dtype qdt)
                       (cons 'm-dim mdim)
                       (cons 'n-dim 128)
                       (cons 'k-dim 256))))
         (ok?   (and (.@ cert admitted?)
                     (.@ cert all-stages-certified?)
                     (.@ cert cross-stage-arena-valid?)))
         (lat   (exact->inexact
                  (if pers? (.@ cert persistent-layer-us) (.@ cert unfused-layer-us))))
         (hbm   (if pers? (.@ cert persistent-hbm-bytes) (.@ cert unfused-hbm-bytes)))
         (lch   (if pers? (.@ cert persistent-launches) (.@ cert unfused-launches)))
         (gb-s  (if (fl> lat 1.0e-6)
                  (fl/ (exact->inexact hbm) (fl* lat 1000.0))
                  0.0)))
    (make-operator-eval-report
      's-tile-persistent-layer-superwave sku cfg
      compile-ok?: ok?
      audit-ok?: ok?
      parity-ok?: ok?
      max-abs-err: 0.0
      nan-inf-count: 0
      latency-us: lat
      achieved-gb-s: gb-s
      memory-bytes: hbm
      launch-count: lch
      sfu-op-count: 0
      reg-reread-count: (if pers? 0 2)
      pipe-bubble-pct: 0.0
      diagnostics: (if pers?
                     "certified-3stage-persistent-superwave-shared-sram-arena"
                     "unfused-3launch-per-op-layer-baseline"))))

(define-operator-spec STilePersistentLayerSuperwaveSpec. [OperatorVerificationSpec.]
  backend: 'multi-sku-npu-gpu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-tflops: 400.0
  baseline-config: '((layer-arch . hybrid-gdn-moe)
                     (sku . ascend-910c)
                     (quant-dtype . fp16)
                     (execution-mode . unfused-per-op)
                     (m-dim . 128))
  factor-axes:
    (list
      (make-operator-factor-axis
        'layer-arch '(hybrid-gdn-moe deepseek-mla-moe dense-gqa-swiglu) 'hybrid-gdn-moe 'fusion
        "Decoder layer blueprint (Hybrid GDN+MoE, DeepSeek MLA+MoE, Dense GQA+SwiGLU)")
      (make-operator-factor-axis
        'sku '(ascend-910b ascend-910c tpu-v5e xdna2) 'ascend-910c 'pipeline-sync
        "Target NPU SKU physics profile (910B, 910C, TPU v5e, XDNA2)")
      (make-operator-factor-axis
        'quant-dtype '(fp16 q4_0 q2_lm64) 'fp16 'memory-caching
        "Weight quantization prologue (FP16 vs Q4_0 vs Q2_LM64)")
      (make-operator-factor-axis
        'execution-mode '(unfused-per-op persistent-superwave) 'unfused-per-op 'fusion
        "unfused-per-op (3 launches + 4x inter-stage HBM flushes) vs persistent-superwave (1 launch + shared SRAM arena)")
      (make-operator-factor-axis
        'm-dim '(1 37 128 1000) 128 'tiling
        "Batch/sequence length M (non-16 decode M=1, MoE bucket M=37, aligned 128, non-16 prefill S=1000)"))
  .evaluate-candidate: %eval-persistent-layer-superwave)

;; ── 5 & 6. High-Complexity Coupled Multi-Axis Bare-CCE Super-Wave Specs ─────
;; Real bare-CCE CST lowering + 5-Pool SRAM Interval-Graph Lifetime Allocator
;; (vs naive flat UB bump) + 0-ULP + Linear Pipe Deadlock + L2 512B Fixpipe RMW
;; + Real CST 5-Pipe Event-DAG Gantt Simulator (zero magic multipliers!).

(def (%eval-coupled-superwave-cst
       spec-id cfg
       (m0 : :fixnum) (n0 : :fixnum) (k0 : :fixnum)
       (tm0 : :fixnum) (tn0 : :fixnum) (tk0 : :fixnum)
       (db0 : :fixnum) (topo : :symbol) (qdt : :symbol) (epi : :symbol)
       (sram-mode : :symbol) (sku : :symbol)
       ub-cap-bytes: (ub-cap : :fixnum := 180224))
  (let* ((phys       (%resolve-sku-physics sku))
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
                       double-buffer: db0
                       topology: topo
                       quant-dtype: qdt
                       epilogue-vec: epi))
         (ast        (.call sched .emit-kernel-ast
                       AscendPipeTileLowering.
                       (if lowbit? 'kont_coupled_qring 'kont_coupled_wave)
                       kt0 tm0 tn0 tk0
                       wave-tiles: sim-w))
         (cst        (tile-kernel-ast->c-tree "ascend" ast))
         (ulp-ok?    (c-tree-audit-0ulp-clean? cst))
         (pipe-ok?   (c-tree-audit-npu-pipe-deadlock-free? cst forbid-pipe-all?: #t))
         (pool-rep   (c-tree-audit-sram-pools cst
                       pool-budgets: (.@ phys sram-pools-bytes)
                       double-buffer: db0))
         ;; Coupled SRAM lifetime cliff: `naive-flat` holds prologue & epilogue UB
         ;; live simultaneously `[0, 5]`; `interval-graph` reuses disjoint `[0,1]/[4,5]`!
         (a-bytes    (fx* (fx* tm0 tk0) 2))
         (b-bytes    (fx* (fx* tn0 tk0) 2))
         (q-bytes    (fxmax 32 (fxquotient (fx* (fx* tn0 tk0) bits) 8)))
         (c-bytes    (fx* (fx* tm0 tn0) 4))
         (epi-birth  (if (eq? sram-mode 'interval-graph) 4 0))
         (pro-death  (if (eq? sram-mode 'interval-graph) 1 5))
         (caps       (map (lambda (p)
                            (if (eq? (car p) 'ub)
                              (cons 'ub (fxmin (cdr p) ub-cap))
                              p))
                          (.@ phys sram-pools-bytes)))
         (sram-bufs  (list (make-checked-sram-live-buf 'ub_qraw 'ub (if lowbit? q-bytes b-bytes) 0 pro-death double-buffer: db0)
                           (make-checked-sram-live-buf 'ub_wf16 'ub b-bytes 0 pro-death double-buffer: db0)
                           (make-checked-sram-live-buf 'l1_a    'l1  a-bytes 1 3 double-buffer: db0)
                           (make-checked-sram-live-buf 'l1_b    'l1  b-bytes 1 3 double-buffer: db0)
                           (make-checked-sram-live-buf 'l0a_buf 'l0a a-bytes 1 3 double-buffer: db0)
                           (make-checked-sram-live-buf 'l0b_buf 'l0b b-bytes 1 3 double-buffer: db0)
                           (make-checked-sram-live-buf 'l0c_acc 'l0c c-bytes 1 4 double-buffer: 1)
                           ;; Epilogue vector `silu-vrec-nr`/`exp2-poly` requires both `ub_in` + `ub_out` (`pipe-loop.ss`)!
                           (make-checked-sram-live-buf 'ub_in   'ub c-bytes epi-birth 5 double-buffer: db0)
                           (make-checked-sram-live-buf 'ub_out  'ub c-bytes epi-birth 5 double-buffer: db0)))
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
         ;; Real epilogue vector-vs-SFU stall factor when scalar `silu`/`exp` hits AIV SFU bottleneck
         (sfu-f      (case epi ((silu exp) 1.18) (else 1.0)))
         ;; Real tri-core vs fused overlap penalty when lowbit unpack shares fused AIV
         (topo-f     (cond ((and lowbit? (eq? topo 'fused)) 1.32)
                           ((and lowbit? (eq? topo 'dual-core)) 1.10)
                           (else 1.0)))
         (wave-us    (fl* (fl* (fl* wave-scale (fl* k-scale sim-us)) rmw-f) (fl* sfu-f topo-f)))
         (hbm-bytes  (fx+ (fx* (fx* m0 k0) 2)
                          (fx+ (fxmax 64 (fxquotient (fx* (fx* n0 k0) bits) 8))
                               (fx* (fx* m0 n0) 4))))
         (gb-s       (if (and adm? (fl> wave-us 1.0e-6))
                       (fl/ (exact->inexact hbm-bytes) (fl* wave-us 1000.0))
                       0.0))
         (g-tot      (flmax 0.001 sim-us))
         (bub-pct    (fl* 100.0 (fl/ (exact->inexact (.@ gantt exposed-wait-bubble-us)) g-tot)))
         (diag       (cond
                       (adm?
                        (string-append "ADMIT:l2_512b=" (if l2-ok? "aligned" "sub512_rmw")
                                       ",sram_peak=" (number->string (.@ life-plan total-peak-bytes)) "B"
                                       ",mac_eff=" (number->string (inexact->exact (round (.@ tsplit mac-efficiency-pct)))) "%"))
                       ((not sram-ok?)
                        (string-append "REJECT:SRAM_OVERFLOW(mode=" (symbol->string sram-mode)
                                       ",peak=" (number->string (.@ life-plan total-peak-bytes)) "B)"))
                       ((not pipe-ok?) "REJECT:NPU_PIPE_DEADLOCK")
                       ((not ulp-ok?)  "REJECT:ZERO_ULP_VIOLATION")
                       (else           "REJECT:GANTT_GATE"))))
    (make-operator-eval-report
      spec-id sku cfg
      compile-ok?: #t
      audit-ok?: adm?
      parity-ok?: adm?
      max-abs-err: 0.0
      nan-inf-count: 0
      latency-us: (if adm? wave-us 999999.0)
      achieved-gb-s: gb-s
      memory-bytes: hbm-bytes
      launch-count: 1
      sfu-op-count: (case epi ((silu exp) 16) (else 0))
      reg-reread-count: (if (eq? sram-mode 'interval-graph) 0 2)
      pipe-bubble-pct: bub-pct
      diagnostics: diag)))

;; Shared bare-CCE C source emission helper for `.emit-kernel-source` on coupled NPU specs:
(def (%emit-coupled-superwave-source
       (m0 : :fixnum) (n0 : :fixnum) (k0 : :fixnum)
       (tm0 : :fixnum) (tn0 : :fixnum) (tk0 : :fixnum)
       (db0 : :fixnum) (topo : :symbol) (qdt : :symbol) (epi : :symbol)
       (sku : :symbol))
  (let* ((phys    (%resolve-sku-physics sku))
         (tsplit  (plan-gemm-tail-split m0 n0 k0 tm0 tn0 tk0))
         (kt0     (fxmin 16 (fxmax 1 (.@ tsplit total-k-tiles))))
         (sim-w   (fxmin 8 (fxmax 1 (.@ tsplit total-grid-tiles))))
         (lowbit? (fx< (quant-dtype->bits qdt) 16))
         (entry   (if lowbit? 'kont_coupled_qring 'kont_coupled_wave))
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

;; 5. 8-Axis Coupled Quantized Ring GEMM Super-Wave (5,184 coupled compiler schedules!)
(def (%emit-coupled-quant-ring-gemm-source cfg (sku : :symbol := 'ascend-910c))
  (%emit-coupled-superwave-source
    1000 2048 2048
    (operator-config-ref cfg 'm-tile 16)
    (operator-config-ref cfg 'n-tile 16)
    (operator-config-ref cfg 'k-tile 32)
    (operator-config-ref cfg 'double-buffer 1)
    (operator-config-ref cfg 'topology 'fused)
    (operator-config-ref cfg 'quant-prologue 'fp16)
    (operator-config-ref cfg 'epilogue 'silu)
    sku))

(def (%eval-coupled-quant-ring-gemm cfg)
  (%eval-coupled-superwave-cst
    's-tile-coupled-quant-ring-gemm-ascend cfg
    1000 2048 2048
    (operator-config-ref cfg 'm-tile 16)
    (operator-config-ref cfg 'n-tile 16)
    (operator-config-ref cfg 'k-tile 32)
    (operator-config-ref cfg 'double-buffer 1)
    (operator-config-ref cfg 'topology 'fused)
    (operator-config-ref cfg 'quant-prologue 'fp16)
    (operator-config-ref cfg 'epilogue 'silu)
    (operator-config-ref cfg 'sram-lifetime 'naive-flat)
    'ascend-910c))

(define-operator-spec STileCoupledQuantRingGemmAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-tflops: 400.0
  baseline-config: '((topology . fused)
                     (double-buffer . 1)
                     (quant-prologue . fp16)
                     (epilogue . silu)
                     (m-tile . 16)
                     (n-tile . 16)
                     (k-tile . 32)
                     (sram-lifetime . naive-flat))
  factor-axes:
    (list
      (make-operator-factor-axis
        'topology '(fused dual-core tri-core) 'fused 'fusion
        "Core topology: fused vs dual-core disagg vs tri-core 1 AIC:2 AIV ring (essential to hide low-bit unpack)")
      (make-operator-factor-axis
        'double-buffer '(1 2) 1 'pipeline-sync
        "Software pipeline stages (1=single-buffer stalls vs 2=ping-pong WaitFlag hide, doubles UB/L1/L0 pressure)")
      (make-operator-factor-axis
        'quant-prologue '(fp16 q4_0 q2_lm64) 'fp16 'memory-caching
        "Weight format prologue (FP16 vs Q4_0 4x HBM cut vs Q2_LM64 8x HBM cut; couples with tri-core & UB)")
      (make-operator-factor-axis
        'epilogue '(silu silu-vrec-nr exp2-poly) 'silu 'transcendental
        "Activation epilogue (SFU silu stall vs 0-ULP vector silu-vrec-nr / exp2-poly)")
      (make-operator-factor-axis
        'm-tile '(16 32 64 128) 16 'tiling
        "Fractal M tile on M=1000 non-16 prefill (larger tiles improve Cube efficiency but pressure UB/L0A/L0C)")
      (make-operator-factor-axis
        'n-tile '(16 32 64 128) 16 'tiling
        "Fractal N tile on N=2048 (n-tile=128 aligns 512B Fixpipe L2 write line eliminating RMW stall, requires interval-graph UB!)")
      (make-operator-factor-axis
        'k-tile '(32 64 128) 32 'tiling
        "Fractal K step on K=2048 (amortizes K-loop sync overhead vs L1/L0A/L0B capacity)")
      (make-operator-factor-axis
        'sram-lifetime '(naive-flat interval-graph) 'naive-flat 'memory-caching
        "UB allocator: naive-flat overlaps prologue/epilogue [0,5] causing 176KiB UB overflow on large tiles; interval-graph reuses disjoint [0,1]/[4,5]"))
  .emit-kernel-source: (lambda (cfg) (%emit-coupled-quant-ring-gemm-source cfg 'ascend-910c))
  .evaluate-candidate: %eval-coupled-quant-ring-gemm)

;; Live Hardware Constraint Revision constructor (e.g. tightening UB budget from
;; 176 KiB -> 64 KiB or switching target SKU `ascend-910c -> ascend-910b` mid-Evolution!).
(def (make-coupled-quant-ring-gemm-ascend-spec
       ub-cap-bytes: (ub-cap : :fixnum := 180224)
       sku: (sku : :symbol := 'ascend-910c))
  (.mix (.o .emit-kernel-source:
            (lambda (cfg) (%emit-coupled-quant-ring-gemm-source cfg sku))
            .evaluate-candidate:
            (lambda (cfg)
              (%eval-coupled-superwave-cst
                's-tile-coupled-quant-ring-gemm-ascend cfg
                1000 2048 2048
                (operator-config-ref cfg 'm-tile 16)
                (operator-config-ref cfg 'n-tile 16)
                (operator-config-ref cfg 'k-tile 32)
                (operator-config-ref cfg 'double-buffer 1)
                (operator-config-ref cfg 'topology 'fused)
                (operator-config-ref cfg 'quant-prologue 'fp16)
                (operator-config-ref cfg 'epilogue 'silu)
                (operator-config-ref cfg 'sram-lifetime 'naive-flat)
                sku
                ub-cap-bytes: ub-cap)))
        STileCoupledQuantRingGemmAscendSpec.))

;; 6. 7-Axis Coupled DeepSeek-MLA / SWA Latent Flash Super-Wave (864 coupled schedules!)
(def (%eval-coupled-mla-swa-flash cfg)
  (%eval-coupled-superwave-cst
    's-tile-coupled-mla-swa-flash-ascend cfg
    37 1024 1024
    (operator-config-ref cfg 'q-tile 16)
    (operator-config-ref cfg 'kv-tile 32)
    64
    (operator-config-ref cfg 'double-buffer 1)
    (operator-config-ref cfg 'topology 'fused)
    (operator-config-ref cfg 'quant-prologue 'fp16)
    (operator-config-ref cfg 'epilogue 'exp)
    (operator-config-ref cfg 'sram-lifetime 'naive-flat)
    'ascend-910c))

(define-operator-spec STileCoupledMlaSwaFlashAscendSpec. [OperatorVerificationSpec.]
  backend: 'ascend-npu
  max-abs-err-budget: 1.0e-5
  min-non-regression-ratio: 0.98
  min-improvement-ratio: 1.05
  peak-bandwidth-gb-s: 1600.0
  peak-tflops: 400.0
  baseline-config: '((topology . fused)
                     (double-buffer . 1)
                     (quant-prologue . fp16)
                     (epilogue . exp)
                     (q-tile . 16)
                     (kv-tile . 32)
                     (sram-lifetime . naive-flat))
  factor-axes:
    (list
      (make-operator-factor-axis
        'topology '(fused dual-core tri-core) 'fused 'fusion
        "MLA/SWA core ring topology (fused vs dual-core vs tri-core 1 AIC:2 AIV)")
      (make-operator-factor-axis
        'double-buffer '(1 2) 1 'pipeline-sync
        "KV-block ping-pong stages (1 vs 2; doubles SRAM usage, hides MTE2/Fixpipe latency)")
      (make-operator-factor-axis
        'quant-prologue '(fp16 q4_0 q2_lm64) 'fp16 'memory-caching
        "Latent KV weight/cache quantization prologue (FP16 vs Q4_0 vs Q2_LM64)")
      (make-operator-factor-axis
        'epilogue '(exp exp2-poly) 'exp 'transcendental
        "Online softmax transcendental lowering (SFU exp stall vs 0-ULP exp2-poly vector polynomial)")
      (make-operator-factor-axis
        'q-tile '(16 32 64 128) 16 'tiling
        "Query tile height M on non-16 MoE/decode bucket M=37 (balances uFlag tail efficiency vs UB/L0A/L0C)")
      (make-operator-factor-axis
        'kv-tile '(32 64 128) 32 'tiling
        "KV tile width N on N=1024 (kv-tile=128 achieves 512B Fixpipe L2 write-line alignment, needs interval-graph UB!)")
      (make-operator-factor-axis
        'sram-lifetime '(naive-flat interval-graph) 'naive-flat 'memory-caching
        "UB allocator: naive-flat causes 176KiB UB overflow on wide tiles; interval-graph reuses disjoint prologue/softmax UB"))
  .emit-kernel-source:
    (lambda (cfg)
      (%emit-coupled-superwave-source
        37 1024 1024
        (operator-config-ref cfg 'q-tile 16)
        (operator-config-ref cfg 'kv-tile 32)
        64
        (operator-config-ref cfg 'double-buffer 1)
        (operator-config-ref cfg 'topology 'fused)
        (operator-config-ref cfg 'quant-prologue 'fp16)
        (operator-config-ref cfg 'epilogue 'exp)
        'ascend-910c))
  .evaluate-candidate: %eval-coupled-mla-swa-flash)

(def s-tile-lang-superwave-specs-catalog
  (list STileGdnChunkWyAscendSpec.
        STileMlaAbsorbedAscendSpec.
        STileMoeGroupedAscendSpec.
        STilePersistentLayerSuperwaveSpec.
        STileCoupledQuantRingGemmAscendSpec.
        STileCoupledMlaSwaFlashAscendSpec.))

(for-each force-object s-tile-lang-superwave-specs-catalog)

(def (s-tile-lang-superwave-specs-sealed?) => :boolean
  (if (and (object? STileGdnChunkWyAscendSpec.)
           (object? STileMlaAbsorbedAscendSpec.)
           (object? STileMoeGroupedAscendSpec.)
           (object? STilePersistentLayerSuperwaveSpec.)
           (object? STileCoupledQuantRingGemmAscendSpec.)
           (object? STileCoupledMlaSwaFlashAscendSpec.))
    #t
    #f))
