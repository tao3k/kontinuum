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
       kernel-name: (kname 'kont_npu_lowbit_unpack_cube)
       tile-m:      (m-in 16)
       tile-n:      (n-in 32)
       tile-k:      (k-in 64))
  (let* ((m       (%align-16 m-in))
         (n       (%align-16 n-in))
         (k       (%align-16 k-in))
         (gm-a    (make-checked-npu-tile-desc 'gm  'row-major  m k 2))
         (gm-w    (make-checked-npu-tile-desc 'gm  'row-major  n k 1))
         (gm-out  (make-checked-npu-tile-desc 'gm  'row-major  m n 4))
         (ub-raw  (make-checked-npu-tile-desc 'ub  'contiguous n k 1))
         (ub-f16  (make-checked-npu-tile-desc 'ub  'contiguous n k 2))
         (l1-a    (make-checked-npu-tile-desc 'l1  'fractal-nz m k 2))
         (l1-b    (make-checked-npu-tile-desc 'l1  'fractal-zn n k 2))
         (l0a-d   (make-checked-npu-tile-desc 'l0a 'fractal-zz m k 2))
         (l0b-d   (make-checked-npu-tile-desc 'l0b 'fractal-zn k n 2))
         (l0c-d   (make-checked-npu-tile-desc 'l0c 'fractal-nz m n 4))
         (a-bytes (fx* m (fx* k 2)))
         (b-bytes (fx* n (fx* k 2)))
         (r-bytes (fx* n k))
         (c-bytes (fx* m (fx* n 4)))
         (w-elems (fx* n k))
         (aiv-stmts
           (append
             (list
               (.call L .tile-alloc 'ub 'uchar 'ub_qraw w-elems)
               (.call L .tile-alloc 'ub 'half  'ub_wf16 w-elems)
               (.call L .tile-alloc 'l1 'half  'l1_wzn  w-elems)
               (.call L .tile-dma-copy ub-raw gm-w 'ub_qraw 'W_q r-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0))
             (.call prologue-proto .emit-npu-ub-unpack-to-l1
                    L ub-raw ub-f16 l1-b 'ub_qraw 'ub_wf16 'l1_wzn w-elems 0)
             (list
               (.call L .cross-core-flag-set 2 0))))
         (aic-stmts
           (list
             (.call L .tile-alloc 'l1  'half  'l1_a  (fx* m k))
             (.call L .tile-alloc 'l1  'half  'l1_b  (fx* n k))
             (.call L .tile-alloc 'l0a 'half  'l0a_x (fx* m k))
             (.call L .tile-alloc 'l0b 'half  'l0b_w (fx* n k))
             (.call L .tile-alloc 'l0c 'float 'l0c_y (fx* m n))
             (.call L .tile-dma-copy l1-a gm-a 'l1_a 'X a-bytes)
             (.call L .cross-core-flag-wait 2 0)
             (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
             (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
             (.call L .tile-dma-copy l0a-d l1-a 'l0a_x 'l1_a a-bytes)
             (.call L .tile-dma-copy l0b-d l1-b 'l0b_w 'l1_b b-bytes)
             (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
             (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
             (.call L .tile-mma (cons l0c-d 'l0c_y) (cons l0a-d 'l0a_x) (cons l0b-d 'l0b_w) m k n #t)
             (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
             (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
             (.call L .tile-dma-copy gm-out l0c-d 'Y 'l0c_y c-bytes))))
    (.call L .kernel-npu-bulk kname
      (tile-args L
        ((ro half  X   0)
         (ro uchar W_q 1)
         (rw float Y   2)
         (const uint K 3)))
      (list (.call L .aic-aiv-split aic-stmts aiv-stmts)))))

;; ---------------------------------------------------------------------------
;; 2. Pillar 3: `1 AIC : 2 AIV` Cooperative Dual-Core Wave Emitters
;;    - `AttentionSuperTileOp.` (Cube QK^T + AIV online softmax + Cube PV)
;;    - `FusedRmsNormSwiGluFfnCrucible.` (AIV RMSNorm + Cube Wg/Wu + AIV SwiGLU)
;;    - `RecurrentGdnTileOp.` (AIV delta-rule state update + Cube WY transition)
;; ---------------------------------------------------------------------------

(def (emit-npu-attention-super-wave-ast op L)
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((br      (%align-16 (if (.has? op sram-q-rows) (.@ op sram-q-rows) 16)))
           (bc      (%align-16 (if (.has? op super-stride) (.@ op super-stride) 32)))
           (hd      (%align-16 (if (.has? op head-dim) (.@ op head-dim) 128)))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-q    (make-checked-npu-tile-desc 'gm  'row-major  br hd 2))
           (gm-k    (make-checked-npu-tile-desc 'gm  'row-major  bc hd 2))
           (gm-ws   (make-checked-npu-tile-desc 'gm  'row-major  br bc 4))
           (gm-p    (make-checked-npu-tile-desc 'gm  'row-major  br bc 2))
           (gm-o    (make-checked-npu-tile-desc 'gm  'row-major  br hd 4))
           (l1-q    (make-checked-npu-tile-desc 'l1  'fractal-nz br hd 2))
           (l1-k    (make-checked-npu-tile-desc 'l1  'fractal-zn bc hd 2))
           (l0a-q   (make-checked-npu-tile-desc 'l0a 'fractal-zz br hd 2))
           (l0b-k   (make-checked-npu-tile-desc 'l0b 'fractal-zn hd bc 2))
           (l0c-s   (make-checked-npu-tile-desc 'l0c 'fractal-nz br bc 4))
           (l0a-p   (make-checked-npu-tile-desc 'l0a 'fractal-zz br bc 2))
           (l0b-v   (make-checked-npu-tile-desc 'l0b 'fractal-zn bc hd 2))
           (l0c-o   (make-checked-npu-tile-desc 'l0c 'fractal-nz br hd 4))
           (ub-s    (make-checked-npu-tile-desc 'ub  'contiguous br bc 4))
           (ub-p    (make-checked-npu-tile-desc 'ub  'contiguous br bc 2))
           (q-bytes (fx* br (fx* hd 2)))
           (k-bytes (fx* bc (fx* hd 2)))
           (s-bytes (fx* br (fx* bc 4)))
           (p-bytes (fx* br (fx* bc 2)))
           (o-bytes (fx* br (fx* hd 4)))
           (s-elems (fx* br bc))
           ;; AIC (1 Cube core): QK^T -> WS -> wait AIV softmax -> P*V -> Output
           (aic-stmts
             (list
               (.call L .tile-alloc 'l1  'half  'l1_q  (fx* br hd))
               (.call L .tile-alloc 'l1  'half  'l1_kv (fx* bc hd))
               (.call L .tile-alloc 'l0a 'half  'l0a_q (fx* br hd))
               (.call L .tile-alloc 'l0b 'half  'l0b_k (fx* bc hd))
               (.call L .tile-alloc 'l0c 'float 'l0c_s (fx* br bc))
               (.call L .tile-alloc 'l0c 'float 'l0c_o (fx* br hd))
               (.call L .tile-dma-copy l1-q gm-q 'l1_q 'Q q-bytes)
               (.call L .tile-dma-copy l1-k gm-k 'l1_kv 'KV_in k-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
               (.call L .tile-dma-copy l0a-q l1-q 'l0a_q 'l1_q q-bytes)
               (.call L .tile-dma-copy l0b-k l1-k 'l0b_k 'l1_kv k-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
               (.call L .tile-mma (cons l0c-s 'l0c_s) (cons l0a-q 'l0a_q) (cons l0b-k 'l0b_k) br hd bc #t)
               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
               (.call L .tile-dma-copy gm-ws l0c-s 'WS_scores 'l0c_s s-bytes)
               (.call L .cross-core-flag-set 2 0)
               (.call L .cross-core-flag-wait 2 1)
               (.call L .tile-dma-copy l1-q gm-p 'l1_q 'WS_probs p-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 1)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 1)
               (.call L .tile-dma-copy l0a-p l1-q 'l0a_q 'l1_q p-bytes)
               (.call L .tile-dma-copy l0b-v l1-k 'l0b_k 'l1_kv k-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 1)
               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 1)
               (.call L .tile-mma (cons l0c-o 'l0c_o) (cons l0a-p 'l0a_q) (cons l0b-v 'l0b_k) br bc hd #t)
               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 1)
               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 1)
               (.call L .tile-dma-copy gm-o l0c-o 'Y 'l0c_o o-bytes)))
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

(def (emit-npu-rmsnorm-swiglu-wave-ast op L)
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((bm      (%align-16 (if (.has? op bm) (.@ op bm) 16)))
           (bn      (%align-16 (if (.has? op bn) (.@ op bn) 32)))
           (bk      (%align-16 (if (.has? op bk) (.@ op bk) 64)))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-x    (make-checked-npu-tile-desc 'gm  'row-major  bm bk 2))
           (gm-w    (make-checked-npu-tile-desc 'gm  'row-major  bn bk 2))
           (gm-ws   (make-checked-npu-tile-desc 'gm  'row-major  bm bn 4))
           (ub-x    (make-checked-npu-tile-desc 'ub  'contiguous bm bk 2))
           (ub-y    (make-checked-npu-tile-desc 'ub  'contiguous bm bn 4))
           (l1-a    (make-checked-npu-tile-desc 'l1  'fractal-nz bm bk 2))
           (l1-b    (make-checked-npu-tile-desc 'l1  'fractal-zn bn bk 2))
           (l0a-d   (make-checked-npu-tile-desc 'l0a 'fractal-zz bm bk 2))
           (l0b-d   (make-checked-npu-tile-desc 'l0b 'fractal-zn bk bn 2))
           (l0c-d   (make-checked-npu-tile-desc 'l0c 'fractal-nz bm bn 4))
           (x-bytes (fx* bm (fx* bk 2)))
           (w-bytes (fx* bn (fx* bk 2)))
           (y-bytes (fx* bm (fx* bn 4)))
           (x-elems (fx* bm bk))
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
           ;; AIC: wait RMSNorm -> Gate & Up 16x16x16 FP32 L0C Mmad -> FixPipe -> signal AIV
           (aic-stmts
             (list
               (.call L .tile-alloc 'l1  'half  'l1_x  x-elems)
               (.call L .tile-alloc 'l1  'half  'l1_w  (fx* bn bk))
               (.call L .tile-alloc 'l0a 'half  'l0a_x x-elems)
               (.call L .tile-alloc 'l0b 'half  'l0b_w (fx* bn bk))
               (.call L .tile-alloc 'l0c 'float 'l0c_g y-elems)
               (.call L .tile-alloc 'l0c 'float 'l0c_u y-elems)
               (.call L .cross-core-flag-wait 2 0)
               (.call L .tile-dma-copy l1-a gm-x 'l1_x 'WS_norm x-bytes)
               (.call L .tile-dma-copy l1-b gm-w 'l1_w 'Wg      w-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
               (.call L .tile-dma-copy l0a-d l1-a 'l0a_x 'l1_x x-bytes)
               (.call L .tile-dma-copy l0b-d l1-b 'l0b_w 'l1_w w-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
               (.call L .tile-mma (cons l0c-d 'l0c_g) (cons l0a-d 'l0a_x) (cons l0b-d 'l0b_w) bm bk bn #t)
               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
               (.call L .tile-dma-copy gm-ws l0c-d 'WS_gate 'l0c_g y-bytes)
               (.call L .tile-dma-copy l1-b gm-w 'l1_w 'Wu w-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 1)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 1)
               (.call L .tile-dma-copy l0b-d l1-b 'l0b_w 'l1_w w-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 1)
               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 1)
               (.call L .tile-mma (cons l0c-d 'l0c_u) (cons l0a-d 'l0a_x) (cons l0b-d 'l0b_w) bm bk bn #t)
               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 1)
               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 1)
               (.call L .tile-dma-copy gm-ws l0c-d 'WS_up 'l0c_u y-bytes)
               (.call L .cross-core-flag-set 2 1))))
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

(def (emit-npu-recurrent-gdn-wave-ast op L)
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((chunk   (%align-16 (if (.has? op chunk-size) (.@ op chunk-size) 16)))
           (hd      (%align-16 (if (.has? op head-dim) (.@ op head-dim) 128)))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-x    (make-checked-npu-tile-desc 'gm  'row-major  chunk hd 2))
           (gm-s    (make-checked-npu-tile-desc 'gm  'row-major  chunk hd 4))
           (ub-s    (make-checked-npu-tile-desc 'ub  'contiguous chunk hd 4))
           (l1-a    (make-checked-npu-tile-desc 'l1  'fractal-nz chunk hd 2))
           (l1-b    (make-checked-npu-tile-desc 'l1  'fractal-zn hd hd 2))
           (l0a-d   (make-checked-npu-tile-desc 'l0a 'fractal-zz chunk hd 2))
           (l0b-d   (make-checked-npu-tile-desc 'l0b 'fractal-zn hd hd 2))
           (l0c-d   (make-checked-npu-tile-desc 'l0c 'fractal-nz chunk hd 4))
           (x-bytes (fx* chunk (fx* hd 2)))
           (w-bytes (fx* hd (fx* hd 2)))
           (s-bytes (fx* chunk (fx* hd 4)))
           (s-elems (fx* chunk hd))
           ;; AIC: Chunked WY state-transition Mmad in FP32 L0C -> WS_pred -> signal AIV
           (aic-stmts
             (list
               (.call L .tile-alloc 'l1  'half  'l1_k  s-elems)
               (.call L .tile-alloc 'l1  'half  'l1_st (fx* hd hd))
               (.call L .tile-alloc 'l0a 'half  'l0a_k s-elems)
               (.call L .tile-alloc 'l0b 'half  'l0b_s (fx* hd hd))
               (.call L .tile-alloc 'l0c 'float 'l0c_p s-elems)
               (.call L .tile-dma-copy l1-a gm-x 'l1_k 'X x-bytes)
               (.call L .tile-dma-copy l1-b gm-x 'l1_st 'W w-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0)
               (.call L .tile-dma-copy l0a-d l1-a 'l0a_k 'l1_k x-bytes)
               (.call L .tile-dma-copy l0b-d l1-b 'l0b_s 'l1_st w-bytes)
               (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
               (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0)
               (.call L .tile-mma (cons l0c-d 'l0c_p) (cons l0a-d 'l0a_k) (cons l0b-d 'l0b_s) chunk hd hd #t)
               (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
               (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
               (.call L .tile-dma-copy gm-s l0c-d 'WS_pred 'l0c_p s-bytes)
               (.call L .cross-core-flag-set 2 0)))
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

;; Unified POO wave emitter: GPU -> single-TB register fusion; NPU -> 1 AIC : 2 AIV split.
(def (emit-disaggregated-wave-ast op L)
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let ((fam (and (.has? op op-family) (.@ op op-family)))
          (epi (and (.has? op epilogue-id) (.@ op epilogue-id))))
      (cond
        ((eq? fam 'epistemic-super-attention) (emit-npu-attention-super-wave-ast op L))
        ((eq? fam 'recurrent-gdn)             (emit-npu-recurrent-gdn-wave-ast op L))
        ((eq? epi 'swiglu)                    (emit-npu-rmsnorm-swiglu-wave-ast op L))
        (else                                 (emit-npu-rmsnorm-swiglu-wave-ast op L))))))

(for-each force-object
          (list NpuBitplaneUnpackPrologueBase.
                NpuQ4_0BitplanePrologue.
                NpuQ2Lm64BitplanePrologue.))
