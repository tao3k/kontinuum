;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Dynamic Fused-FFN (`Q4_K_M` SwiGLU / GeGLU) & Heterogeneous
;;; CPU-GPU Wave-Graph Compiler (`runtime/framework/heterogeneous-wave-graph.ss`, ADR-0091).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; Strictly honors the Gerbil-Scheme and C Frameworks separation:
;;;   - Gerbil-Scheme owns 100% of dynamic policy, FFN fusion graph compilation,
;;;     closed-loop heterogeneous CPU-GPU throughput splitting, and Chase-Lev
;;;     Actor-Fanout wave execution (`dynamic-wave-execute-fanout!`).
;;;   - C Mechanism Framework executes strictly stateless, bounded, zero-policy
;;;     ARM64 I8MM (`SMMLA`) / `SDOT` `Q4_K_M` super-block & fused GLU microkernels.
;;; Strictly ZERO `Any`/`:t` types, ZERO `(thread-sleep!)`, ZERO `getenv()`.

(import
        :tao3k/kontinuum/std/ops/simd-kernels :std/sync/atomic
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn/name))

(export +glu-act-swiglu+
        +glu-act-geglu+
        fused-ffn-wave-plan
        make-fused-ffn-wave-plan
        fused-ffn-wave-plan?
        fused-ffn-wave-plan-act-symbol
        fused-ffn-wave-plan-act-kind
        fused-ffn-wave-plan-c-mode
        fused-ffn-wave-plan-batch
        fused-ffn-wave-plan-rows
        fused-ffn-wave-plan-cols
        fused-ffn-wave-plan-tile-rows
        fused-ffn-wave-plan-workers
        fused-ffn-wave-plan-saved-dram-bytes
        compile-fused-ffn-wave-plan
        compile-fused-ffn-wave-plan/caps
        execute-q4k-gemm-plan-fanout!
        execute-fused-ffn-wave-plan-fanout!
        heterogeneous-split-plan
        make-heterogeneous-split-plan
        heterogeneous-split-plan?
        heterogeneous-split-plan-total-rows
        heterogeneous-split-plan-gpu-row-lo
        heterogeneous-split-plan-gpu-row-hi
        heterogeneous-split-plan-cpu-row-lo
        heterogeneous-split-plan-cpu-row-hi
        heterogeneous-split-plan-align
        heterogeneous-split-plan-gpu-share
        compile-heterogeneous-split-plan
        compute-pressure-gpu-scale-bps
        compile-heterogeneous-split-plan/pressure
        compute-vpt-demote-pressure-bps
        pack-het-spillover-signal
        unpack-het-spillover-pressure
        unpack-het-spillover-vpt-bps
        publish-het-spillover-signal!
        reset-het-spillover-signal!
        current-het-spillover-signal
        compile-heterogeneous-split-plan/live
        make-scoped-het-spillover-slot
        publish-scoped-het-spillover!
        reset-scoped-het-spillover!
        read-scoped-het-spillover
        compile-heterogeneous-split-plan/slot
        heterogeneous-throughput-ema
        make-heterogeneous-throughput-ema
        heterogeneous-throughput-ema?
        heterogeneous-throughput-ema-gpu-gops
        heterogeneous-throughput-ema-cpu-gops
        heterogeneous-throughput-ema-samples
        create-heterogeneous-throughput-ema
        update-heterogeneous-throughput-ema!
        execute-heterogeneous-split-wave!)

(def +glu-act-swiglu+ 1) ;; Qwen4-35B-A3B
(def +glu-act-geglu+  2) ;; Gemma-4-26B/31B

;; ============================================================================
;; 1. Fused Q4_K_M Gate+Up+SwiGLU/GeGLU Dynamic Wave-Plan Compiler
;; ============================================================================

(defstruct fused-ffn-wave-plan
  ((act-symbol       : :symbol)
   (act-kind         : :fixnum)
   (c-mode           : :fixnum)
   (batch            : :fixnum)
   (rows             : :fixnum)
   (cols             : :fixnum)
   (tile-rows        : :fixnum)
   (workers          : :fixnum)
   (saved-dram-bytes : :integer))
  final: #t)

(def (compile-fused-ffn-wave-plan/caps (caps : substrate-caps)
                                       (act-sym : :symbol)
                                       (batch : :fixnum)
                                       (rows : :fixnum)
                                       (cols : :fixnum)
                                       (desired-workers : :fixnum := 0)) => fused-ffn-wave-plan
  (unless (or (eq? act-sym 'swiglu) (eq? act-sym 'geglu))
    (error "compile-fused-ffn-wave-plan: unsupported activation (expected 'swiglu or 'geglu)" act-sym))
  (unless (and (fx> batch 0) (fx> rows 0) (fx> cols 0) (fx= (fxand cols 255) 0))
    (error "compile-fused-ffn-wave-plan: invalid dimensions (Q4_K_M requires K multiple of 256)"
           batch rows cols))
  (unless (substrate-caps-valid? caps)
    (error "compile-fused-ffn-wave-plan: substrate capability manifest invalid"))
  (let* ((act-kind  (if (eq? act-sym 'swiglu) +glu-act-swiglu+ +glu-act-geglu+))
         (has-i8mm? (substrate-caps-has-isa? caps +cap-arm-i8mm+))
         (has-sdot? (substrate-caps-has-isa? caps +cap-arm-sdot+))
         (hw-thr    (fxmax 1 (substrate-caps-pool-threads caps)))
         (c-mode    (cond
                     (has-i8mm? +i8mm-mode-smmla+)
                     (has-sdot? +i8mm-mode-sdot+)
                     (else      +i8mm-mode-scalar+)))
         ;; Align tile rows to 8 for SMMLA; ~4 tiles/worker for Chase-Lev stealing
         (target-tiles (fxmax 1 (fx* hw-thr 4)))
         (raw-tile     (fxmax 8 (fxquotient (fx+ rows (fx- target-tiles 1)) target-tiles)))
         (tile-rows    (fx* (fxquotient (fx+ raw-tile 7) 8) 8))
         (n-tiles      (fxquotient (fx+ rows (fx- tile-rows 1)) tile-rows))
         (workers      (if (fx> desired-workers 0)
                         (fxmin (fxmin (fxmax 1 desired-workers) n-tiles) hw-thr)
                         (fxmin n-tiles hw-thr)))
         ;; Eliminates 4 * B * M intermediate floats (gate write/read + up write/read) = 16 * B * M bytes
         (saved-bytes  (* 16 (* batch rows))))
    (make-fused-ffn-wave-plan act-sym act-kind c-mode batch rows cols tile-rows workers saved-bytes)))

(def (compile-fused-ffn-wave-plan (act-sym : :symbol)
                                  (batch : :fixnum)
                                  (rows : :fixnum)
                                  (cols : :fixnum)
                                  (desired-workers : :fixnum := 0)) => fused-ffn-wave-plan
  (compile-fused-ffn-wave-plan/caps (active-substrate-caps) act-sym batch rows cols desired-workers))

;; Execute Q4_K_M GEMM across Actor-Fanout Chase-Lev workers (quantizes & packs x ONCE).
(def (execute-q4k-gemm-plan-fanout! (plan : fused-ffn-wave-plan)
                                 (x-f32 : :f32vector)
                                 (w-q4k-u8 : :u8vector)
                                 (out-f32 : :f32vector)
                                 (slab-pool : worker-slab-pool)
                                 (override-mode : :fixnum := 0)) => :fixnum
  (using (p plan :- fused-ffn-wave-plan)
    (let* ((B       p.batch)
           (M       p.rows)
           (K       p.cols)
           (trows   p.tile-rows)
           (mode    (if (fx> override-mode 0) override-mode p.c-mode))
           (workers p.workers)
           (need-b  (:- (simd-q8k-prepack-bytes B K) :fixnum))
           (pre-u8  (make-u8vector need-b 0))
           (pack-ok (simd-q8k-prepack-acts! x-f32 B K pre-u8)))
      (unless (fx= pack-ok 1)
        (error "execute-q4k-gemm-plan-fanout!: Q8_K activation prepack failed" B K need-b))
      (let ((n-tiles (fxquotient (fx+ M (fx- trows 1)) trows)))
        (dynamic-wave-execute-fanout!
          n-tiles slab-pool
          (lambda (_wid _slab tidx)
            (let* ((rlo (fx* tidx trows))
                   (rhi (fxmin M (fx+ rlo trows)))
                   (ok  (simd-gemm-q4k-prepacked-range!
                          pre-u8 B w-q4k-u8 M K rlo rhi mode out-f32)))
              (unless (fx= ok 1)
                (error "execute-q4k-gemm-plan-fanout!: C Q4_K_M range microkernel rejected arguments"
                       rlo rhi mode))))
          workers 1)
        n-tiles))))

;; Execute zero-intermediate Fused Gate+Up+SwiGLU/GeGLU across Actor-Fanout Chase-Lev workers.
(def (execute-fused-ffn-wave-plan-fanout! (plan : fused-ffn-wave-plan)
                                       (x-f32 : :f32vector)
                                       (w-gate-u8 : :u8vector)
                                       (w-up-u8 : :u8vector)
                                       (out-f32 : :f32vector)
                                       (slab-pool : worker-slab-pool)
                                       (override-mode : :fixnum := 0)) => :fixnum
  (using (p plan :- fused-ffn-wave-plan)
    (let* ((B       p.batch)
           (M       p.rows)
           (K       p.cols)
           (trows   p.tile-rows)
           (ak      p.act-kind)
           (mode    (if (fx> override-mode 0) override-mode p.c-mode))
           (workers p.workers)
           (need-b  (:- (simd-q8k-prepack-bytes B K) :fixnum))
           (pre-u8  (make-u8vector need-b 0))
           (pack-ok (simd-q8k-prepack-acts! x-f32 B K pre-u8)))
      (unless (fx= pack-ok 1)
        (error "execute-fused-ffn-wave-plan-fanout!: Q8_K activation prepack failed" B K need-b))
      (let ((n-tiles (fxquotient (fx+ M (fx- trows 1)) trows)))
        (dynamic-wave-execute-fanout!
          n-tiles slab-pool
          (lambda (_wid _slab tidx)
            (let* ((rlo (fx* tidx trows))
                   (rhi (fxmin M (fx+ rlo trows)))
                   (ok  (simd-fused-glu-q4k-prepacked-range!
                          pre-u8 B w-gate-u8 w-up-u8 M K rlo rhi ak mode out-f32)))
              (unless (fx= ok 1)
                (error "execute-fused-ffn-wave-plan-fanout!: C fused GLU microkernel rejected arguments"
                       rlo rhi ak mode))))
          workers 1)
        n-tiles))))

;; ============================================================================
;; 2. Gerbil-Scheme Closed-Loop Heterogeneous CPU-GPU Split Partitioner
;; ============================================================================

(defstruct heterogeneous-split-plan
  ((total-rows : :fixnum)
   (gpu-row-lo : :fixnum)
   (gpu-row-hi : :fixnum)
   (cpu-row-lo : :fixnum)
   (cpu-row-hi : :fixnum)
   (align      : :fixnum)
   (gpu-share  : :flonum))
  final: #t)

(defstruct heterogeneous-throughput-ema
  ((gpu-gops : :flonum)
   (cpu-gops : :flonum)
   (alpha    : :flonum)
   (samples  : :fixnum))
  final: #t)

(def (create-heterogeneous-throughput-ema (init-gpu-gops : :flonum)
                                          (init-cpu-gops : :flonum)
                                          (alpha : :flonum := 0.25)) => heterogeneous-throughput-ema
  (unless (and (fl>= init-gpu-gops 0.0) (fl>= init-cpu-gops 0.0)
               (fl> alpha 0.0) (fl<= alpha 1.0))
    (error "create-heterogeneous-throughput-ema: invalid throughput/alpha" init-gpu-gops init-cpu-gops alpha))
  (make-heterogeneous-throughput-ema init-gpu-gops init-cpu-gops alpha 0))

(def (update-heterogeneous-throughput-ema! (ema : heterogeneous-throughput-ema)
                                           (obs-gpu-gops : :flonum)
                                           (obs-cpu-gops : :flonum)) => heterogeneous-throughput-ema
  (using (e ema :- heterogeneous-throughput-ema)
    (let* ((a   e.alpha)
           (1ma (fl- 1.0 a)))
      (when (fl>= obs-gpu-gops 0.0)
        (set! e.gpu-gops (fl+ (fl* a obs-gpu-gops) (fl* 1ma e.gpu-gops))))
      (when (fl>= obs-cpu-gops 0.0)
        (set! e.cpu-gops (fl+ (fl* a obs-cpu-gops) (fl* 1ma e.cpu-gops))))
      (set! e.samples (fx+ e.samples 1))
      ema)))

(def (compile-heterogeneous-split-plan (total-rows : :fixnum)
                                       (gpu-gops : :flonum)
                                       (cpu-gops : :flonum)
                                       (align : :fixnum := 8)) => heterogeneous-split-plan
  (unless (and (fx>= total-rows 0) (fl>= gpu-gops 0.0) (fl>= cpu-gops 0.0) (fx>= align 1))
    (error "compile-heterogeneous-split-plan: invalid arguments" total-rows gpu-gops cpu-gops align))
  (let* ((split (cond
                 ((or (fx= total-rows 0) (fl<= gpu-gops 0.0)) 0)
                 ((fl<= cpu-gops 0.0) total-rows)
                 (else
                   (let* ((denom (fl+ gpu-gops cpu-gops))
                          (raw   (inexact->exact (flfloor (fl/ (fl* (exact->inexact total-rows) gpu-gops) denom))))
                          (r-fx  (fxmin total-rows (fxmax 0 (:- raw :fixnum)))))
                     (if (and (fx> align 1) (fx< r-fx total-rows))
                       (fx* (fxquotient r-fx align) align)
                       r-fx)))))
         (share (if (fx> total-rows 0)
                  (fl/ (exact->inexact split) (exact->inexact total-rows))
                  0.0)))
    (make-heterogeneous-split-plan total-rows 0 split split total-rows align share)))

;; Cross-ADR (ADR-0074 x ADR-0091) Memory-Pressure & VPT-Demotion Heterogeneous
;; Spillover Modulator (`AdaptiveStrataVptAndWeightedWaterfill.lean` Thm #110):
;; Computes a pure-integer GPU throughput derating scale in `[10000 - max-derate, 10000]`
;; so GPU unified-memory pressure (`WARN >= 1`, `CRIT >= 2`) or active VPT Q2 demotion
;; monotonically spills FFN rows onto stateless ARM64 I8MM CPU cores without hardcoding
;; machine specs or model names. Returns `10000` (exact identity) when healthy.
(def (compute-pressure-gpu-scale-bps (host-pressure : :fixnum)
                                     (vpt-demote-bps : :fixnum := 0)
                                     (warn-derate-bps : :fixnum := 2500)
                                     (crit-derate-bps : :fixnum := 5000)
                                     (max-derate-bps : :fixnum := 7500)) => :fixnum
  (let* ((cap-der   (fxmin 10000 (fxmax 0 max-derate-bps)))
         (w-der     (fxmin cap-der (fxmax 0 warn-derate-bps)))
         (c-der     (fxmin cap-der (fxmax w-der crit-derate-bps)))
         (p-der     (cond
                     ((fx>= host-pressure 2) c-der)
                     ((fx>= host-pressure 1) w-der)
                     (else 0)))
         (vpt-extra (fxmin cap-der (fxmax 0 vpt-demote-bps)))
         (total-der (fxmin cap-der (fx+ p-der vpt-extra))))
    (fx- 10000 total-der)))

;; Pressure-aware heterogeneous CPU(I8MM)-GPU split compiler:
;; Derates effective GPU throughput proportionally under unified-memory pressure or
;; VPT compact demotion to shift bounded FFN rows onto ARM64 I8MM CPU cores while
;; failing safe (`eff-gpu = gpu-gops`) whenever `cpu-gops <= 0.0`.
(def (compile-heterogeneous-split-plan/pressure (total-rows : :fixnum)
                                                (gpu-gops : :flonum)
                                                (cpu-gops : :flonum)
                                                (host-pressure : :fixnum)
                                                (vpt-demote-bps : :fixnum := 0)
                                                (align : :fixnum := 8)
                                                (warn-derate-bps : :fixnum := 2500)
                                                (crit-derate-bps : :fixnum := 5000)
                                                (max-derate-bps : :fixnum := 7500)) => heterogeneous-split-plan
  (let* ((scale-bps (compute-pressure-gpu-scale-bps
                      host-pressure vpt-demote-bps warn-derate-bps crit-derate-bps max-derate-bps))
         (eff-gpu   (if (fl<= cpu-gops 0.0)
                      gpu-gops
                      (fl* gpu-gops (fl/ (exact->inexact scale-bps) 10000.0)))))
    (compile-heterogeneous-split-plan total-rows eff-gpu cpu-gops align)))

;; Pure-integer normalized VPT demotion pressure signal in `[0, 10000]` bps
;; (`AdaptiveStrataVptAndWeightedWaterfill.lean` Thm #112): exact `0` when
;; `demotes <= 0`, strictly bounded and monotone in `demotes`.
(def (compute-vpt-demote-pressure-bps (demotes : :fixnum)
                                      (promotes : :fixnum)
                                      (runs : :fixnum)) => :fixnum
  (if (fx<= demotes 0)
    0
    (let ((denom (fx+ demotes (fx+ (fxmax 0 promotes) (fxmax 1 runs)))))
      (fxmin 10000 (fxquotient (fx* demotes 10000) denom)))))

;; Lock-free, zero-allocation SRFI-230 atomic fixnum spillover signal (`Thm #112`):
;; Low 4 bits = clamped `host-pressure` (`0..15`), bits 4..17 = clamped `vpt-demote-bps` (`0..10000`).
;; Word `0` encodes the healthy fast-path identity (`host-pressure = 0, vpt-demote-bps = 0`).
(def *live-het-spillover-word* (make-atomic-fxbox 0))

(def (pack-het-spillover-signal (host-pressure : :fixnum)
                                (vpt-demote-bps : :fixnum := 0)) => :fixnum
  (let ((p (fxmin 15 (fxmax 0 host-pressure)))
        (v (fxmin 10000 (fxmax 0 vpt-demote-bps))))
    (fxior (fxarithmetic-shift-left v 4) p)))

(def (unpack-het-spillover-pressure (word : :fixnum)) => :fixnum
  (fxand word 15))

(def (unpack-het-spillover-vpt-bps (word : :fixnum)) => :fixnum
  (fxmin 10000 (fxarithmetic-shift-right (fxmax 0 word) 4)))

(def (publish-het-spillover-signal! (host-pressure : :fixnum)
                                    (vpt-demote-bps : :fixnum := 0)) => :fixnum
  (let ((w (pack-het-spillover-signal host-pressure vpt-demote-bps)))
    (atomic-fxbox-set! *live-het-spillover-word* w (memory-order release))
    w))

(def (reset-het-spillover-signal!) => :void
  (atomic-fxbox-set! *live-het-spillover-word* 0 (memory-order release))
  (void))

(def (current-het-spillover-signal) => :fixnum
  (atomic-fxbox-ref *live-het-spillover-word* (memory-order acquire)))

;; Live zero-lock hot-path heterogeneous split compiler wired into `server/spec-batch.ss`:
;; Single atomic acquire load; when word == 0 (healthy), takes exact zero-overhead baseline path.
(def (compile-heterogeneous-split-plan/live (total-rows : :fixnum)
                                            (gpu-gops : :flonum)
                                            (cpu-gops : :flonum)
                                            (align : :fixnum := 8)
                                            (warn-derate-bps : :fixnum := 2500)
                                            (crit-derate-bps : :fixnum := 5000)
                                            (max-derate-bps : :fixnum := 7500)) => heterogeneous-split-plan
  (let ((w (current-het-spillover-signal)))
    (if (fx= w 0)
      (compile-heterogeneous-split-plan total-rows gpu-gops cpu-gops align)
      (compile-heterogeneous-split-plan/pressure
        total-rows gpu-gops cpu-gops
        (unpack-het-spillover-pressure w)
        (unpack-het-spillover-vpt-bps w)
        align warn-derate-bps crit-derate-bps max-derate-bps))))

;; Per-domain scoped atomic spillover feedback slots (`ADR-0099` REQ-PROF-2, Thm 5):
;; Eliminates cross-model spillover bleed when multiple models co-reside in one
;; process (e.g., a pressured 35B MoE never diverts a co-resident 4B router).
(def (make-scoped-het-spillover-slot)
  (make-atomic-fxbox 0))

(def (publish-scoped-het-spillover! slot
                                    (host-pressure : :fixnum)
                                    (vpt-demote-bps : :fixnum := 0)) => :fixnum
  (let ((w (pack-het-spillover-signal host-pressure vpt-demote-bps)))
    (atomic-fxbox-set! slot w (memory-order release))
    w))

(def (reset-scoped-het-spillover! slot) => :void
  (atomic-fxbox-set! slot 0 (memory-order release))
  (void))

(def (read-scoped-het-spillover slot) => :fixnum
  (atomic-fxbox-ref slot (memory-order acquire)))

(def (compile-heterogeneous-split-plan/slot slot
                                            (total-rows : :fixnum)
                                            (gpu-gops : :flonum)
                                            (cpu-gops : :flonum)
                                            (align : :fixnum := 8)
                                            (warn-derate-bps : :fixnum := 2500)
                                            (crit-derate-bps : :fixnum := 5000)
                                            (max-derate-bps : :fixnum := 7500)) => heterogeneous-split-plan
  (let ((w (read-scoped-het-spillover slot)))
    (if (fx= w 0)
      (compile-heterogeneous-split-plan total-rows gpu-gops cpu-gops align)
      (compile-heterogeneous-split-plan/pressure
        total-rows gpu-gops cpu-gops
        (unpack-het-spillover-pressure w)
        (unpack-het-spillover-vpt-bps w)
        align warn-derate-bps crit-derate-bps max-derate-bps))))

;; Overlap heterogeneous GPU closure [gpu-lo, gpu-hi) and Actor-Fanout CPU closure [cpu-lo, cpu-hi)
;; concurrently via Gambit multicore threads, joining both before returning total processed rows.
(def (execute-heterogeneous-split-wave! (plan : heterogeneous-split-plan)
                                        (gpu-fn : :procedure)
                                        (cpu-fn : :procedure)) => :fixnum
  (using (p plan :- heterogeneous-split-plan)
    (let ((glo p.gpu-row-lo)
          (ghi p.gpu-row-hi)
          (clo p.cpu-row-lo)
          (chi p.cpu-row-hi))
      (cond
       ((and (fx= glo ghi) (fx= clo chi)) 0)
       ((fx= glo ghi) (cpu-fn clo chi) (fx- chi clo))
       ((fx= clo chi) (gpu-fn glo ghi) (fx- ghi glo))
       (else
         (let ((gpu-thr (host-thread-spawn/name 'kont-het-gpu (lambda () (gpu-fn glo ghi)))))
           (cpu-fn clo chi)
           (host-thread-join! gpu-thr)
           p.total-rows))))))
