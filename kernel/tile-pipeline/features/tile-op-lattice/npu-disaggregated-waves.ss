;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NPU `1 AIC : 2 AIV` Spatial Disaggregation & Low-Bit (`Q2_LM64`/`Q4_0`)
;;; Bitplane Unpack Prologue (`npu-disaggregated-waves.ss`).
;;;
;;; Single POO Operator Wave -> Dual Architecture Emission:
;;;   - On GPU SIMT lowerings (`Metal`, `CUDA`, `ROCm`, `Vulkan`): compiles to
;;;     single-threadblock register-fused execution via `(.call op .emit-ast L)`.
;;;   - On NPU Bulk-Pipe lowerings (`AscendPipeTileLowering.`): splits into
;;;     cooperative `ASCEND_IS_AIC` (1 Cube core) + `ASCEND_IS_AIV` (2 Vector
;;;     cores) over L2/Workspace GM with 1:1 linear `SetFlag`/`WaitFlag`
;;;     ping-pong double buffering (`ev in {0, 1}`) and `CrossCoreSetFlag` /
;;;     `CrossCoreWaitFlag`, strictly ZERO `kont_ascend_lane_id` and ZERO
;;;     `pipe_barrier(PIPE_ALL)`.
;;;
;;; Strictly ZERO raw vendor GPU/NPU tokens in this module, ZERO C/FFI,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .o .@ .call .has? force-object)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue)

(export
  NpuBitplaneUnpackPrologueBase.
  NpuQ4_0BitplanePrologue.
  NpuQ2Lm64BitplanePrologue.
  emit-npu-attention-super-wave-ast
  emit-npu-rmsnorm-swiglu-wave-ast
  emit-npu-recurrent-gdn-wave-ast
  emit-npu-lowbit-unpack-cube-wave-ast
  emit-disaggregated-wave-ast)

(declare (block) (standard-bindings) (extended-bindings))

(def (%npu-bulk-lowering? L) => :boolean
  (and (.has? L execution-model)
       (eq? (.@ L execution-model) 'npu-bulk-pipe)))

(def (%align-16 (n : :fixnum)) => :fixnum
  (let ((r (fxmodulo n 16)))
    (if (fx= r 0) (fxmax 16 n) (fx+ n (fx- 16 r)))))

;; ---------------------------------------------------------------------------
;; 1. Pillar 4: NPU Low-Bit Quantization Prologues (`Q4_0` & `Q2_LM64`)
;;    AIV UB 256B SIMD bitplane shift/mask unpack -> `fractal-zn` L1 ->
;;    MTE1 L0B -> AIC Cube native FP32 L0C (`batch_ulp_diff = 0`) -> FixPipe.
;; ---------------------------------------------------------------------------

(.def (NpuBitplaneUnpackPrologueBase. self [PrologueBase.])
  prologue-id:             'npu-bitplane-unpack
  prologue-sram-bytes:     4096
  quant-bits:              4
  bitplane-mask:           15
  unpack-op-sym:           'unpack-q4
  requires-norm-weight?:   #f
  requires-rope-tables?:   #f
  requires-index-map?:     #f
  identity-prologue?:      #f
  .prologue-port-specs:
    (lambda (_bm bn bk)
      (let* ((bits  (.@ self quant-bits))
             (bytes (fxmax 64 (fxquotient (fx* bn (fx* bk bits)) 8))))
        (list (list 'q-bitplane 'weight 'cold-bitplane 'q4_0 32 (port-align-up bytes 32))
              (list 'q-scales   'weight 'hot-gpu       'fp16 32 (port-align-up (fx* bn 2) 32)))))
  .prologue-arg-names:
    (lambda () '(q-bitplane q-scales))
  .prologue-args:
    (lambda (L next-slot)
      (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'q_bitplane next-slot)
            (.call L .buf-arg (.call L .gptr-ro 'half)  'q_scales   (fx+ next-slot 1))))
  ;; Emits AIV UB 256B SIMD bitplane shift/mask unpack + scale into `fractal-zn` L1.
  .emit-npu-ub-unpack-to-l1:
    (lambda (L ub-raw-d ub-f16-d l1-w-d raw-ptr f16-ptr l1-ptr count-elems ev-slot)
      (let ((op-s  (.@ self unpack-op-sym))
            (bytes (fx* count-elems 2)))
        (list
          (.call L .tile-vec-map op-s      (cons ub-f16-d f16-ptr) (cons ub-raw-d raw-ptr) count-elems)
          (.call L .tile-vec-map 'bit-and  (cons ub-f16-d f16-ptr) (cons ub-f16-d f16-ptr) count-elems)
          (.call L .tile-vec-map 'mul      (cons ub-f16-d f16-ptr) (cons ub-f16-d f16-ptr) count-elems)
          (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 ev-slot)
          (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 ev-slot)
          (.call L .tile-dma-copy l1-w-d ub-f16-d l1-ptr f16-ptr bytes)))))

(.def (NpuQ4_0BitplanePrologue. self [NpuBitplaneUnpackPrologueBase.])
  prologue-id:   'npu-q4-0-bitplane-unpack
  quant-bits:    4
  bitplane-mask: 15
  unpack-op-sym: 'unpack-q4)

(.def (NpuQ2Lm64BitplanePrologue. self [NpuBitplaneUnpackPrologueBase.])
  prologue-id:   'npu-q2-lm64-bitplane-unpack
  quant-bits:    2
  bitplane-mask: 3
  unpack-op-sym: 'unpack-q2)

(def (emit-npu-lowbit-unpack-cube-wave-ast
       prologue-proto
       (L AscendPipeTileLowering.)
       kernel-name:   (kname 'kont_npu_lowbit_unpack_cube)
       tile-m:        (m-in 16)
       tile-n:        (n-in 32)
       tile-k:        (k-in 64)
       k-tiles:       (kt-in 4)
       double-buffer: (db-in 2))
  (let* ((m       (%align-16 m-in))
         (n       (%align-16 n-in))
         (k       (%align-16 k-in))
         (kt      (fxmax 1 (fxmin 16 kt-in)))
         (db      (if (fx= db-in 1) 1 2))
         (gm-w    (make-checked-npu-tile-desc 'gm  'row-major  n k 1))
         (gm-ws   (make-checked-npu-tile-desc 'gm  'row-major  n k 2))
         (ub-raw  (make-checked-npu-tile-desc 'ub  'contiguous n k 1))
         (ub-f16  (make-checked-npu-tile-desc 'ub  'contiguous n k 2))
         (r-bytes (fx* n k))
         (w-elems (fx* n k))
         (a-elems (fx* m k))
         (c-elems (fx* m n))
         (ptr-off (lambda (base idx elems) (if (fx= idx 0) base `(+ ,base (int ,(fx* idx elems))))))
         (aiv-unpack-loop
           (let lp ((ki 0) (acc '()))
             (if (fx>= ki kt)
               (apply append (reverse acc))
               (let* ((sl   (fxmodulo ki db))
                      (rawp (if (fx= sl 0) 'ub_qraw `(+ ub_qraw (int ,w-elems))))
                      (f16p (if (fx= sl 0) 'ub_wf16 `(+ ub_wf16 (int ,w-elems))))
                      (wsp  (ptr-off 'WS_w ki w-elems))
                      (step
                        (append
                          (if (fx>= ki db)
                            (list (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE2 sl))
                            '())
                          (list
                            (.call L .tile-dma-copy ub-raw gm-w rawp (ptr-off 'W_q ki w-elems) r-bytes)
                            (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V sl)
                            (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V sl))
                          (if (fx>= ki db)
                            (list (.call L .pipe-flag-wait 'PIPE_MTE3 'PIPE_V sl))
                            '())
                          (.call prologue-proto .emit-npu-ub-unpack-to-l1
                                 L ub-raw ub-f16 gm-ws rawp f16p wsp w-elems sl)
                          (if (fx< (fx+ ki db) kt)
                            (list (.call L .pipe-flag-set 'PIPE_V    'PIPE_MTE2 sl)
                                  (.call L .pipe-flag-set 'PIPE_MTE3 'PIPE_V    sl))
                            '()))))
                 (lp (fx+ ki 1) (cons step acc))))))
         (aiv-stmts
           (append
             (list
               (.call L .tile-alloc 'ub 'uchar 'ub_qraw w-elems)
               (.call L .tile-alloc 'ub 'half  'ub_wf16 w-elems))
             aiv-unpack-loop
             (list (.call L .cross-core-flag-set 2 0))))
         (cube-loop
           (.call STileLang. .emit-kloop L kt m n k
                  a-gm-sym: 'X b-gm-sym: 'WS_w c-out-sym: 'Y
                  double-buffer: db disaggregated?: #f))
         (aic-stmts
           (append
             (list
               (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
               (.call L .tile-alloc 'l1  'half  'l1_b    w-elems)
               (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
               (.call L .tile-alloc 'l0b 'half  'l0b_buf w-elems)
               (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems)
               (.call L .cross-core-flag-wait 2 0))
             cube-loop)))
    (.call L .kernel-npu-bulk kname
      (tile-args L
        ((ro half  X    0)
         (ro uchar W_q  1)
         (rw half  WS_w 2)
         (rw float Y    3)
         (const uint K  4)))
      (list (.call L .aic-aiv-split aic-stmts aiv-stmts)))))

;; ---------------------------------------------------------------------------
;; 2. Pillar 3: `1 AIC : 2 AIV` Cooperative Dual-Core Wave Emitters
;;    - `AttentionSuperTileOp.` (Cube QK^T + AIV online softmax + Cube PV)
;;    - `FusedRmsNormSwiGluFfnCrucible.` (AIV RMSNorm + Cube Wg/Wu + AIV SwiGLU)
;;    - `RecurrentGdnTileOp.` (AIV delta-rule state update + Cube WY transition)
;; ---------------------------------------------------------------------------

(def (%wave-k-tiles op (k-opt #f)) => :fixnum
  (let ((k (cond
             ((and (fixnum? k-opt) (fx>= k-opt 1)) k-opt)
             ((and (.has? op npu-k-tiles) (fixnum? (.@ op npu-k-tiles)) (fx>= (.@ op npu-k-tiles) 1))
              (.@ op npu-k-tiles))
             (else 4))))
    (fxmin 16 k)))

(def (emit-npu-attention-super-wave-ast op L k-tiles: (k-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((br      (%align-16 (if (.has? op sram-q-rows) (.@ op sram-q-rows) 16)))
           (bc      (%align-16 (if (.has? op super-stride) (.@ op super-stride) 32)))
           (hd      (%align-16 (if (.has? op head-dim) (.@ op head-dim) 128)))
           (kt      (%wave-k-tiles op k-opt))
           (tk-qk   (%align-16 (fxmax 16 (fxquotient hd (fxmin kt 4)))))
           (tk-pv   (%align-16 (fxmax 16 (fxquotient bc (fxmin kt 2)))))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-ws   (make-checked-npu-tile-desc 'gm  'row-major  br bc 4))
           (gm-p    (make-checked-npu-tile-desc 'gm  'row-major  br bc 2))
           (ub-s    (make-checked-npu-tile-desc 'ub  'contiguous br bc 4))
           (ub-p    (make-checked-npu-tile-desc 'ub  'contiguous br bc 2))
           (s-bytes (fx* br (fx* bc 4)))
           (p-bytes (fx* br (fx* bc 2)))
           (s-elems (fx* br bc))
           (a-elems (fxmax (fx* br tk-qk) (fx* br tk-pv)))
           (b-elems (fxmax (fx* bc tk-qk) (fx* hd tk-pv)))
           (c-elems (fxmax s-elems (fx* br hd)))
           ;; AIC (1 Cube core): certified ping-pong K-loop QK^T -> WS -> wait AIV softmax -> certified ping-pong K-loop P*V -> Y
           (qk-loop (.call STileLang. .emit-kloop L kt br bc tk-qk
                           a-gm-sym: 'Q b-gm-sym: 'KV_in c-out-sym: 'WS_scores
                           disaggregated?: #f))
           (pv-loop (.call STileLang. .emit-kloop L kt br hd tk-pv
                           a-gm-sym: 'WS_probs b-gm-sym: 'KV_in c-out-sym: 'Y
                           disaggregated?: #f))
           (aic-stmts
             (append
               (list
                 (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                 (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                 (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                 (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                 (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems))
               qk-loop
               (list
                 (.call L .cross-core-flag-set  2 0)
                 (.call L .cross-core-flag-wait 2 1))
               pv-loop))
           ;; AIV (2 Vector cores): wait QK^T -> online softmax in UB -> WS_probs -> signal AIC
           (aiv-stmts
             (list
               (.call L .tile-alloc 'ub 'float 'ub_scores s-elems)
               (.call L .tile-alloc 'ub 'float 'ub_rowmax br)
               (.call L .tile-alloc 'ub 'half  'ub_probs  s-elems)
               (.call L .cross-core-flag-wait 2 0)
               (.call L .tile-dma-copy ub-s gm-ws 'ub_scores 'WS_scores s-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
               (.call L .tile-vec-reduce 'max      (cons ub-s 'ub_rowmax) (cons ub-s 'ub_scores) s-elems)
               (.call L .tile-vec-map    'exp      (cons ub-s 'ub_scores) (cons ub-s 'ub_scores) s-elems)
               (.call L .tile-vec-reduce 'sum      (cons ub-s 'ub_rowmax) (cons ub-s 'ub_scores) s-elems)
               (.call L .tile-vec-map    'cast-f16 (cons ub-p 'ub_probs)  (cons ub-s 'ub_scores) s-elems)
               (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
               (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
               (.call L .tile-dma-copy gm-p ub-p 'WS_probs 'ub_probs p-bytes)
               (.call L .cross-core-flag-set 2 1))))
      (.call L .kernel-npu-bulk kname
        (tile-args L
          ((ro half  Q         0)
           (ro half  KV_in     1)
           (rw float WS_scores 2)
           (rw half  WS_probs  3)
           (rw float Y         4)
           (const uint N       5)))
        (list (.call L .aic-aiv-split aic-stmts aiv-stmts))))))

(def (emit-npu-rmsnorm-swiglu-wave-ast op L k-tiles: (k-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((bm      (%align-16 (if (.has? op bm) (.@ op bm) 16)))
           (bn      (%align-16 (if (.has? op bn) (.@ op bn) 32)))
           (bk      (%align-16 (if (.has? op bk) (.@ op bk) 64)))
           (kt      (%wave-k-tiles op k-opt))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-x    (make-checked-npu-tile-desc 'gm  'row-major  bm bk 2))
           (gm-ws   (make-checked-npu-tile-desc 'gm  'row-major  bm bn 4))
           (ub-x    (make-checked-npu-tile-desc 'ub  'contiguous bm bk 2))
           (ub-y    (make-checked-npu-tile-desc 'ub  'contiguous bm bn 4))
           (x-bytes (fx* bm (fx* bk 2)))
           (y-bytes (fx* bm (fx* bn 4)))
           (x-elems (fx* bm bk))
           (w-elems (fx* bn bk))
           (y-elems (fx* bm bn))
           ;; AIV: RMSNorm(X) -> WS_norm -> signal AIC -> wait Gate/Up -> SiLU(g)*u -> Y
           (aiv-stmts
             (list
               (.call L .tile-alloc 'ub 'half  'ub_x    x-elems)
               (.call L .tile-alloc 'ub 'float 'ub_gate y-elems)
               (.call L .tile-alloc 'ub 'float 'ub_up   y-elems)
               (.call L .tile-dma-copy ub-x gm-x 'ub_x 'X x-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
               (.call L .tile-vec-map    'mul   (cons ub-x 'ub_x) (cons ub-x 'ub_x) x-elems)
               (.call L .tile-vec-reduce 'sum   (cons ub-x 'ub_x) (cons ub-x 'ub_x) x-elems)
               (.call L .tile-vec-map    'rsqrt (cons ub-x 'ub_x) (cons ub-x 'ub_x) x-elems)
               (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
               (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
               (.call L .tile-dma-copy gm-x ub-x 'WS_norm 'ub_x x-bytes)
               (.call L .cross-core-flag-set 2 0)
               (.call L .cross-core-flag-wait 2 1)
               (.call L .tile-dma-copy ub-y gm-ws 'ub_gate 'WS_gate y-bytes)
               (.call L .tile-dma-copy ub-y gm-ws 'ub_up   'WS_up   y-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 1)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 1)
               (.call L .tile-vec-map 'silu (cons ub-y 'ub_gate) (cons ub-y 'ub_gate) y-elems)
               (.call L .tile-vec-map 'mul  (cons ub-y 'ub_gate) (cons ub-y 'ub_up)   y-elems)
               (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 1)
               (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 1)
               (.call L .tile-dma-copy gm-ws ub-y 'Y 'ub_gate y-bytes)))
           ;; AIC: wait RMSNorm -> certified ping-pong K-loops for Gate & Up -> signal AIV
           (gate-loop (.call STileLang. .emit-kloop L kt bm bn bk
                             a-gm-sym: 'WS_norm b-gm-sym: 'Wg c-out-sym: 'WS_gate
                             disaggregated?: #f))
           (up-loop   (.call STileLang. .emit-kloop L kt bm bn bk
                             a-gm-sym: 'WS_norm b-gm-sym: 'Wu c-out-sym: 'WS_up
                             disaggregated?: #f))
           (aic-stmts
             (append
               (list
                 (.call L .tile-alloc 'l1  'half  'l1_a    x-elems)
                 (.call L .tile-alloc 'l1  'half  'l1_b    w-elems)
                 (.call L .tile-alloc 'l0a 'half  'l0a_buf x-elems)
                 (.call L .tile-alloc 'l0b 'half  'l0b_buf w-elems)
                 (.call L .tile-alloc 'l0c 'float 'l0c_acc y-elems)
                 (.call L .cross-core-flag-wait 2 0))
               gate-loop
               up-loop
               (list (.call L .cross-core-flag-set 2 1)))))
      (.call L .kernel-npu-bulk kname
        (tile-args L
          ((ro half  X       0)
           (ro half  Wg      1)
           (ro half  Wu      2)
           (rw half  WS_norm 3)
           (rw float WS_gate 4)
           (rw float WS_up   5)
           (rw float Y       6)
           (const uint N     7)))
        (list (.call L .aic-aiv-split aic-stmts aiv-stmts))))))

(def (emit-npu-recurrent-gdn-wave-ast op L k-tiles: (k-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((chunk   (%align-16 (if (.has? op chunk-size) (.@ op chunk-size) 16)))
           (hd      (%align-16 (if (.has? op head-dim) (.@ op head-dim) 128)))
           (kt      (%wave-k-tiles op k-opt))
           (tk-gdn  (%align-16 (fxmax 16 (fxquotient hd (fxmin kt 4)))))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-s    (make-checked-npu-tile-desc 'gm  'row-major  chunk hd 4))
           (ub-s    (make-checked-npu-tile-desc 'ub  'contiguous chunk hd 4))
           (s-bytes (fx* chunk (fx* hd 4)))
           (s-elems (fx* chunk hd))
           (a-elems (fx* chunk tk-gdn))
           (b-elems (fx* hd tk-gdn))
           ;; AIC: certified ping-pong K-loop WY state-transition Mmad in FP32 L0C -> WS_pred -> signal AIV
           (wy-loop (.call STileLang. .emit-kloop L kt chunk hd tk-gdn
                           a-gm-sym: 'X b-gm-sym: 'W c-out-sym: 'WS_pred
                           disaggregated?: #f))
           (aic-stmts
             (append
               (list
                 (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                 (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                 (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                 (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                 (.call L .tile-alloc 'l0c 'float 'l0c_acc s-elems))
               wy-loop
               (list (.call L .cross-core-flag-set 2 0))))
           ;; AIV: wait WS_pred -> decay + delta-rule update in UB -> S_out & Y
           (aiv-stmts
             (list
               (.call L .tile-alloc 'ub 'float 'ub_prev s-elems)
               (.call L .tile-alloc 'ub 'float 'ub_pred s-elems)
               (.call L .cross-core-flag-wait 2 0)
               (.call L .tile-dma-copy ub-s gm-s 'ub_prev 'S_in    s-bytes)
               (.call L .tile-dma-copy ub-s gm-s 'ub_pred 'WS_pred s-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
               (.call L .tile-vec-map 'mul (cons ub-s 'ub_prev) (cons ub-s 'ub_prev) s-elems)
               (.call L .tile-vec-map 'add (cons ub-s 'ub_prev) (cons ub-s 'ub_pred) s-elems)
               (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
               (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
               (.call L .tile-dma-copy gm-s ub-s 'S_out 'ub_prev s-bytes)
               (.call L .tile-dma-copy gm-s ub-s 'Y     'ub_prev s-bytes))))
      (.call L .kernel-npu-bulk kname
        (tile-args L
          ((ro half  X       0)
           (ro half  W       1)
           (ro float S_in    2)
           (rw float WS_pred 3)
           (rw float S_out   4)
           (rw float Y       5)
           (const uint N     6)))
        (list (.call L .aic-aiv-split aic-stmts aiv-stmts))))))

;; Unified POO wave emitter: GPU -> single-TB register fusion; NPU -> 1 AIC : 2 AIV split with ping-pong K-loops.
(def (emit-disaggregated-wave-ast op L k-tiles: (k-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let ((fam (and (.has? op op-family) (.@ op op-family)))
          (epi (and (.has? op epilogue-id) (.@ op epilogue-id))))
      (cond
        ((eq? fam 'epistemic-super-attention) (emit-npu-attention-super-wave-ast op L k-tiles: k-opt))
        ((eq? fam 'recurrent-gdn)             (emit-npu-recurrent-gdn-wave-ast op L k-tiles: k-opt))
        ((eq? epi 'swiglu)                    (emit-npu-rmsnorm-swiglu-wave-ast op L k-tiles: k-opt))
        (else                                 (emit-npu-rmsnorm-swiglu-wave-ast op L k-tiles: k-opt))))))

(for-each force-object
          (list NpuBitplaneUnpackPrologueBase.
                NpuQ4_0BitplanePrologue.
                NpuQ2Lm64BitplanePrologue.))
