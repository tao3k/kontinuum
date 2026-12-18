;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Unified Mixed-Quant Transformer/MoE Layer Wave-Graph Compiler
;;; (`runtime/wave-compiler/mixed-quant-layer-graph.ss`, ADR-0092).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; Closes 100% of production GGUF quantized formats (`Q4_0`, `Q8_0`, `Q4_K_M`,
;;; `Q6_K`) for `Qwen4-35B-A3B` and `Gemma-4-26B/31B` under the Gerbil-Scheme
;;; and C Frameworks separation:
;;;   - `compile-q6k-gemm-plan` / `execute-q6k-gemm-plan-fanout!`: Standalone `Q6_K`
;;;     wide LM-Head (`Qwen4 V=151,665`, `Gemma-4 V=262,144`) or fused
;;;     `Q6_K Down + Residual Add` over Actor-Fanout Chase-Lev `dynamic-wave-execute-fanout!`.
;;;   - `compile-mixed-quant-ffn-block-plan` / `execute-mixed-quant-ffn-block-fanout!`:
;;;     Declaratively chains Stage 1 (`ADR-0091` Fused `Q4_K_M` `Gate+Up+SwiGLU/GeGLU`)
;;;     into Stage 2 (`ADR-0092` Fused `Q6_K` `Down + Residual Add`) with zero
;;;     `gate`/`up` intermediate buffers and zero separate residual-add pass.
;;; Strictly ZERO `Any`/`:t` types, ZERO `(thread-sleep!)`, ZERO `getenv()`.

(import
        (only-in :clan/poo/object .def .cc force-object object?)
        (only-in :clan/poo/type Record Exactly Bool Symbol element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/ops/simd-kernels
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph)

(export q6k-gemm-plan
        make-q6k-gemm-plan
        q6k-gemm-plan?
        q6k-gemm-plan-c-mode
        q6k-gemm-plan-batch
        q6k-gemm-plan-rows
        q6k-gemm-plan-cols
        q6k-gemm-plan-tile-rows
        q6k-gemm-plan-workers
        q6k-gemm-plan-has-residual?
        mixed-quant-q6k-plan-admissible?
        compile-q6k-gemm-plan
        compile-q6k-gemm-plan/caps
        execute-q6k-gemm-plan-fanout!
        execute-q6k-gemm-plan-with-residual-fanout!
        mixed-quant-ffn-block-plan
        make-mixed-quant-ffn-block-plan
        mixed-quant-ffn-block-plan?
        mixed-quant-ffn-block-plan-act-symbol
        mixed-quant-ffn-block-plan-batch
        mixed-quant-ffn-block-plan-hidden-dim
        mixed-quant-ffn-block-plan-ffn-dim
        mixed-quant-ffn-block-plan-stage1
        mixed-quant-ffn-block-plan-stage2
        mixed-quant-ffn-block-plan-total-saved-bytes
        compile-mixed-quant-ffn-block-plan
        execute-mixed-quant-ffn-block-fanout!
        MixedQuantLayerGraphContract
        MixedQuantLayerGraphCoordinator.
        mixed-quant-layer-graph-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def (mixed-quant-q6k-plan-admissible?
       (batch : :fixnum)
       (rows : :fixnum)
       (cols : :fixnum)
       (tile-rows : :fixnum)
       (workers : :fixnum)) => :boolean
  (if (and (fixnum? batch) (fx> batch 0)
           (fixnum? rows) (fx> rows 0)
           (fixnum? cols) (fx> cols 0) (fx= (fxand cols 255) 0)
           (fixnum? tile-rows) (fx>= tile-rows 8) (fx= (fxand tile-rows 7) 0)
           (fixnum? workers) (fx>= workers 1))
    #t #f))

;; ============================================================================
;; 1. Q6_K Super-Block GEMM & Fused Residual Add Wave Plan
;; ============================================================================

(defstruct q6k-gemm-plan
  ((c-mode        : :fixnum)
   (batch         : :fixnum)
   (rows          : :fixnum)
   (cols          : :fixnum)
   (tile-rows     : :fixnum)
   (workers       : :fixnum)
   (has-residual? : :boolean))
  final: #t)

(def (compile-q6k-gemm-plan/caps (caps : substrate-caps)
                                 (batch : :fixnum)
                                 (rows : :fixnum)
                                 (cols : :fixnum)
                                 (has-residual? : :boolean := #f)
                                 (desired-workers : :fixnum := 0)) => q6k-gemm-plan
  (unless (and (fx> batch 0) (fx> rows 0) (fx> cols 0) (fx= (fxand cols 255) 0))
    (error "compile-q6k-gemm-plan: invalid dimensions (Q6_K requires K multiple of 256)"
           batch rows cols))
  (unless (substrate-caps-valid? caps)
    (error "compile-q6k-gemm-plan: substrate capability manifest invalid"))
  (let* ((has-i8mm? (substrate-caps-has-isa? caps +cap-arm-i8mm+))
         (has-sdot? (substrate-caps-has-isa? caps +cap-arm-sdot+))
         (hw-thr    (fxmax 1 (substrate-caps-pool-threads caps)))
         (c-mode    (cond
                     (has-i8mm? +i8mm-mode-smmla+)
                     (has-sdot? +i8mm-mode-sdot+)
                     (else      +i8mm-mode-scalar+)))
         (target-tiles (fxmax 1 (fx* hw-thr 4)))
         (raw-tile     (fxmax 8 (fxquotient (fx+ rows (fx- target-tiles 1)) target-tiles)))
         (tile-rows    (fxand (fx+ raw-tile 7) -8))
         (n-tiles      (fxquotient (fx+ rows (fx- tile-rows 1)) tile-rows))
         (workers      (if (fx> desired-workers 0)
                         (fxmin (fxmin (fxmax 1 desired-workers) n-tiles) hw-thr)
                         (fxmin n-tiles hw-thr))))
    (make-q6k-gemm-plan c-mode batch rows cols tile-rows workers has-residual?)))

(def (compile-q6k-gemm-plan (batch : :fixnum)
                            (rows : :fixnum)
                            (cols : :fixnum)
                            (has-residual? : :boolean := #f)
                            (desired-workers : :fixnum := 0)) => q6k-gemm-plan
  (compile-q6k-gemm-plan/caps (active-substrate-caps) batch rows cols has-residual? desired-workers))

(def +empty-f32+ (make-f32vector 0 0.0))

(def (%exec-q6k-core! (plan : q6k-gemm-plan)
                      (x-f32 : :f32vector)
                      (w-q6k-u8 : :u8vector)
                      (has-res? : :boolean)
                      (res-f32 : :f32vector)
                      (out-f32 : :f32vector)
                      (slab-pool : worker-slab-pool)
                      (override-mode : :fixnum)) => :fixnum
  (using (p plan :- q6k-gemm-plan)
    (let* ((B       p.batch)
           (M       p.rows)
           (K       p.cols)
           (trows   p.tile-rows)
           (mode    (if (fx> override-mode 0) override-mode p.c-mode))
           (workers p.workers))
      (unless (and (fx>= (f32vector-length x-f32) (fx* B K))
                   (fx>= (f32vector-length out-f32) (fx* B M))
                   (or (not has-res?) (fx>= (f32vector-length res-f32) (fx* B M))))
        (error "execute-q6k-gemm-plan-fanout!: input/output/residual buffer length too small"
               B M K (f32vector-length x-f32) (f32vector-length out-f32)))
      ;; Reuse ADR-0090 Q8_0 contiguous prepacker (even_odd_for_q4 = 0)
      (let* ((need-b  (:- (simd-q8-prepack-bytes B K) :fixnum))
             (pre-u8  (make-u8vector need-b 0))
             (pack-ok (simd-q8-prepack-acts! x-f32 B K 0 pre-u8)))
        (unless (fx= pack-ok 1)
          (error "execute-q6k-gemm-plan-fanout!: Q8_0 activation prepack failed" B K need-b))
        (let ((n-tiles (fxquotient (fx+ M (fx- trows 1)) trows)))
          (dynamic-wave-execute-fanout!
            n-tiles slab-pool
            (lambda (_wid _slab tidx)
              (let* ((rlo (fx* tidx trows))
                     (rhi (fxmin M (fx+ rlo trows)))
                     (ok  (simd-gemm-q6k-prepacked-range!
                            pre-u8 B w-q6k-u8 M K rlo rhi mode
                            (if has-res? res-f32 #f) out-f32)))
                (unless (fx= ok 1)
                  (error "execute-q6k-gemm-plan-fanout!: C Q6_K microkernel rejected arguments"
                         rlo rhi mode))))
            workers 1)
          n-tiles)))))

(def (execute-q6k-gemm-plan-fanout! (plan : q6k-gemm-plan)
                                 (x-f32 : :f32vector)
                                 (w-q6k-u8 : :u8vector)
                                 (out-f32 : :f32vector)
                                 (slab-pool : worker-slab-pool)
                                 (override-mode : :fixnum := 0)) => :fixnum
  (%exec-q6k-core! plan x-f32 w-q6k-u8 #f +empty-f32+ out-f32 slab-pool override-mode))

(def (execute-q6k-gemm-plan-with-residual-fanout! (plan : q6k-gemm-plan)
                                               (x-f32 : :f32vector)
                                               (w-q6k-u8 : :u8vector)
                                               (residual-f32 : :f32vector)
                                               (out-f32 : :f32vector)
                                               (slab-pool : worker-slab-pool)
                                               (override-mode : :fixnum := 0)) => :fixnum
  (%exec-q6k-core! plan x-f32 w-q6k-u8 #t residual-f32 out-f32 slab-pool override-mode))

;; ============================================================================
;; 2. Unified Mixed-Quant FFN Block Wave Graph (Q4_K_M GLU -> Q6_K Down+Res)
;; ============================================================================

(defstruct mixed-quant-ffn-block-plan
  ((act-symbol        : :symbol)
   (batch             : :fixnum)
   (hidden-dim        : :fixnum)
   (ffn-dim           : :fixnum)
   (stage1            : fused-ffn-wave-plan)
   (stage2            : q6k-gemm-plan)
   (total-saved-bytes : :integer))
  final: #t)

(def (compile-mixed-quant-ffn-block-plan (act-sym : :symbol)
                                         (batch : :fixnum)
                                         (hidden-dim : :fixnum)
                                         (ffn-dim : :fixnum)
                                         (desired-workers : :fixnum := 0)) => mixed-quant-ffn-block-plan
  (let* ((st1   (compile-fused-ffn-wave-plan act-sym batch ffn-dim hidden-dim desired-workers))
         (st2   (compile-q6k-gemm-plan batch hidden-dim ffn-dim #t desired-workers))
         ;; Stage 1 saves 4*B*ffn_dim floats (16*B*ffn_dim B); Stage 2 saves 2*B*hidden_dim floats (8*B*hidden_dim B)
         (saved (+ (fused-ffn-wave-plan-saved-dram-bytes st1) (* 8 (* batch hidden-dim)))))
    (make-mixed-quant-ffn-block-plan act-sym batch hidden-dim ffn-dim st1 st2 saved)))

(def (execute-mixed-quant-ffn-block-fanout! (plan : mixed-quant-ffn-block-plan)
                                         (x-in-f32 : :f32vector)
                                         (residual-f32 : :f32vector)
                                         (w-gate-q4k : :u8vector)
                                         (w-up-q4k : :u8vector)
                                         (w-down-q6k : :u8vector)
                                         (mid-ffn-f32 : :f32vector)
                                         (out-f32 : :f32vector)
                                         (slab-pool : worker-slab-pool)
                                         (override-mode : :fixnum := 0)) => :fixnum
  (using (p plan :- mixed-quant-ffn-block-plan)
    (let ((t1 (execute-fused-ffn-wave-plan-fanout! p.stage1 x-in-f32 w-gate-q4k w-up-q4k
                                                mid-ffn-f32 slab-pool override-mode))
          (t2 (execute-q6k-gemm-plan-with-residual-fanout! p.stage2 mid-ffn-f32 w-down-q6k
                                                        residual-f32 out-f32 slab-pool override-mode)))
      (fx+ t1 t2))))

;; ============================================================================
;; 3. Sealed POO Governance Contract & Coordinator Prototype
;; ============================================================================

(def MixedQuantLayerGraphContract
  (.cc (Record authority-module: [(Exactly 'runtime/wave-compiler/mixed-quant-layer-graph)]
               q6k-superblock-align: [(Exactly 256)]
               tile-row-align: [(Exactly 8)]
               zero-ffi-direct?: [(Exactly #t)]
               zero-ulp-plan-deterministic?: [(Exactly #t)])
       identity: 'runtime/wave-compiler/mixed-quant-layer-graph-contract
       sealed: #t))

(.def MixedQuantLayerGraphCoordinator.
  authority-module: 'runtime/wave-compiler/mixed-quant-layer-graph
  q6k-superblock-align: 256
  tile-row-align: 8
  zero-ffi-direct?: #t
  zero-ulp-plan-deterministic?: #t)

(def *mixed-quant-layer-graph-sealed*
  (begin
    (force-object MixedQuantLayerGraphContract)
    (force-object MixedQuantLayerGraphCoordinator.)
    (if (and (object? MixedQuantLayerGraphCoordinator.)
             (element? MixedQuantLayerGraphContract MixedQuantLayerGraphCoordinator.))
      #t #f)))

(def (mixed-quant-layer-graph-sealed?) => :boolean
  *mixed-quant-layer-graph-sealed*)
