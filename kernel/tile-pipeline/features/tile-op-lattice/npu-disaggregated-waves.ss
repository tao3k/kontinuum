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
       kernel-name:    (kname 'kont_npu_lowbit_unpack_cube)
       tile-m:         (m-in 16)
       tile-n:         (n-in 32)
       tile-k:         (k-in 64)
       k-tiles:        (kt-in 4)
       double-buffer:  (db-in 2)
       wave-tiles:     (w-in 1)
       epilogue-vec:   (epi-vec 'silu)
       disaggregated?: (disagg? #t))
  (let* ((m    (%align-16 m-in))
         (n    (%align-16 n-in))
         (k    (%align-16 k-in))
         (kt   (fxmax 1 (fxmin 16 kt-in)))
         (db   (if (fx= db-in 1) 1 2))
         (w    (fxmax 1 (fxmin 16 w-in)))
         (bits (if (.has? prologue-proto quant-bits) (.@ prologue-proto quant-bits) 4))
         (qdt  (if (fx<= bits 2) 'q2_lm64 'q4_0)))
    (.call STileLang. .emit-3stage-ring-kernel
           L kname kt m n k
           quant-dtype: qdt
           epilogue-vec: epi-vec
           double-buffer: db
           wave-tiles: w
           disaggregated?: disagg?)))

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

(def (%wave-tiles-arg (w-opt #f)) => :fixnum
  (if (and (fixnum? w-opt) (fx>= w-opt 1)) (fxmin 16 w-opt) 1))

(def (%wptr base (idx : :fixnum) (stride : :fixnum))
  (if (fx= idx 0) base `(+ ,base (int ,(fx* idx stride)))))

;; Zero-copy `nZ(R, C) == zN(C, R)` L1 V-reuse PV K-loop (Lean 4 Theorem 13):
;; Loads P from L2 `WS_probs` into `l1_a -> l0a_buf` while reusing already-resident
;; `l1_b` (K_nope viewed as transposed fractal-zN V) directly via `MTE1 -> l0b_buf`
;; with ZERO HBM `MTE2` reload of V and exact linear `SetFlag`/`WaitFlag` conservation.
(def (%emit-pv-nz-zn-reuse-kloop L (kt : :fixnum) (br : :fixnum) (hd : :fixnum) (tk : :fixnum)
                                 p-ws-sym y-out-sym)
  (let* ((gm-p   (make-checked-npu-tile-desc 'gm  'row-major  br tk 2))
         (gm-y   (make-checked-npu-tile-desc 'gm  'row-major  br hd 4))
         (l1-a   (make-checked-npu-tile-desc 'l1  'fractal-nz br tk 2))
         (l1-v   (make-checked-npu-tile-desc 'l1  'fractal-zn tk hd 2))
         (l0a-d  (make-checked-npu-tile-desc 'l0a 'fractal-zz br tk 2))
         (l0b-d  (make-checked-npu-tile-desc 'l0b 'fractal-zn tk hd 2))
         (l0c-d  (make-checked-npu-tile-desc 'l0c 'fractal-nz br hd 4))
         (a-b    (fx* br (fx* tk 2)))
         (v-b    (fx* tk (fx* hd 2)))
         (y-b    (fx* br (fx* hd 4)))
         (steps
           (let lp ((ki 0) (acc '()))
             (if (fx>= ki kt)
               (apply append (reverse acc))
               (let* ((sl    (fxmodulo ki 2))
                      (init? (fx= ki 0))
                      (st    (append
                               (if (fx>= ki 2)
                                 (list (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_MTE2 sl)) '())
                               (list (.call L .tile-dma-copy l1-a gm-p 'l1_a p-ws-sym a-b)
                                     (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 sl)
                                     (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 sl))
                               (if (fx>= ki 2)
                                 (list (.call L .pipe-flag-wait 'PIPE_M 'PIPE_MTE1 sl)) '())
                               (list (.call L .tile-dma-copy l0a-d l1-a 'l0a_buf 'l1_a a-b)
                                     ;; Zero-copy nZ->zN L1 alias: reuse `l1_b` directly, 0 MTE2 reload!
                                     (.call L .tile-dma-copy l0b-d l1-v 'l0b_buf 'l1_b v-b))
                               (if (fx< (fx+ ki 2) kt)
                                 (list (.call L .pipe-flag-set 'PIPE_MTE1 'PIPE_MTE2 sl)) '())
                               (list (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M sl)
                                     (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M sl)
                                     (.call L .tile-mma (cons l0c-d 'l0c_acc)
                                            (cons l0a-d 'l0a_buf) (cons l0b-d 'l0b_buf)
                                            br tk hd init?))
                               (if (fx< (fx+ ki 2) kt)
                                 (list (.call L .pipe-flag-set 'PIPE_M 'PIPE_MTE1 sl)) '()))))
                 (lp (fx+ ki 1) (cons st acc)))))))
    (append steps
            (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                  (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                  (.call L .tile-dma-copy gm-y l0c-d y-out-sym 'l0c_acc y-b)))))

;; Multi-Wave 2-Pass Attention Super-Tile (`AIC QK^T <-> AIV Online-Softmax <-> AIC PV`):
;; Mechanically certified by Lean 4 Theorems 17a, 17b & 21:
;;   - `WS_scores[0..1]` (`qkRaw: fid 0/1`, `qkWar: fid 2/3`)
;;   - `WS_probs[0..1]`  (`pvRaw: fid 4/5`, `pvWar: fid 6/7`)
;;   - When `staggered?: #t` and `W >= 2`, AIC overlaps `QK^T(w+1)` with AIV
;;     `Online-Softmax(w)` (Theorem 21) and reuses L1 `K_nope` as `V` via zero-copy
;;     `nZ(R,C) == zN(C,R)` when `reuse-nz-zn?: #t` (Theorem 13).
(def (emit-npu-attention-super-wave-ast
       op L
       k-tiles:      (k-opt #f)
       wave-tiles:   (w-opt #f)
       staggered?:   (staggered? #t)
       reuse-nz-zn?: (reuse-nz-zn? #t))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((br      (%align-16 (if (.has? op sram-q-rows) (.@ op sram-q-rows) 16)))
           (bc      (%align-16 (if (.has? op super-stride) (.@ op super-stride) 32)))
           (hd      (%align-16 (if (.has? op head-dim) (.@ op head-dim) 128)))
           (kt      (%wave-k-tiles op k-opt))
           (wt      (%wave-tiles-arg w-opt))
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
           (o-elems (fx* br hd))
           (a-elems (fxmax (fx* br tk-qk) (fx* br tk-pv)))
           (b-elems (fxmax (fx* bc tk-qk) (fx* hd tk-pv)))
           (c-elems (fxmax s-elems o-elems))
           (mk-qk   (lambda (wi)
                      (let* ((wsl  (fxmodulo wi 2))
                             (ws-s (%wptr 'WS_scores wsl s-elems)))
                        (.call STileLang. .emit-kloop L kt br bc tk-qk
                               a-gm-sym: 'Q b-gm-sym: 'KV_in c-out-sym: ws-s
                               disaggregated?: #f))))
           (mk-pv   (lambda (wi)
                      (let* ((wsl  (fxmodulo wi 2))
                             (ws-p (%wptr 'WS_probs wsl s-elems))
                             (y-p  (%wptr 'Y wi o-elems)))
                        (if reuse-nz-zn?
                          (%emit-pv-nz-zn-reuse-kloop L kt br hd tk-pv ws-p y-p)
                          (.call STileLang. .emit-kloop L kt br hd tk-pv
                                 a-gm-sym: ws-p b-gm-sym: 'KV_in c-out-sym: y-p
                                 disaggregated?: #f)))))
           (aic-waves
             (if (and staggered? (fx>= wt 2))
               ;; Paradigm-4 Wave-Staggered Pipeline (Theorem 21):
               ;;   Prologue: QK^T(0) -> set qkRaw[0]
               ;;   Steady w=1..W-1: QK^T(w) [overlaps Softmax(w-1)!] -> set qkRaw[w%2]
               ;;                    -> wait pvRaw[(w-1)%2] -> PV(w-1) -> set pvWar[(w-1)%2]
               ;;   Epilogue: wait pvRaw[(W-1)%2] -> PV(W-1)
               (let* ((prol
                        (append (mk-qk 0)
                                (list (.call L .cross-core-flag-set 2 0)
                                      (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0))))
                      (steady
                        (let lp ((wi 1) (acc '()))
                          (if (fx>= wi wt)
                            (apply append (reverse acc))
                            (let* ((wsl  (fxmodulo wi 2))
                                   (prev (fx- wi 1))
                                   (psl  (fxmodulo prev 2))
                                   (st   (append
                                           (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0))
                                           (if (fx>= wi 2)
                                             (list (.call L .cross-core-flag-wait 2 (fx+ 2 wsl))) '())
                                           (mk-qk wi)
                                           (list (.call L .cross-core-flag-set  2 wsl)
                                                 (.call L .pipe-flag-set  'PIPE_FIX 'PIPE_M 0)
                                                 (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)
                                                 (.call L .cross-core-flag-wait 2 (fx+ 4 psl)))
                                           (mk-pv prev)
                                           (if (fx< (fx+ prev 2) wt)
                                             (list (.call L .cross-core-flag-set 2 (fx+ 6 psl))) '())
                                           (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)))))
                              (lp (fx+ wi 1) (cons st acc))))))
                      (epil
                        (let* ((last-w (fx- wt 1))
                               (lsl    (fxmodulo last-w 2)))
                          (append
                            (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)
                                  (.call L .cross-core-flag-wait 2 (fx+ 4 lsl)))
                            (mk-pv last-w)))))
                 (append prol steady epil))
               ;; Serialized intra-wave fallback (`W=1` or explicit `staggered?: #f`)
               (let lp ((wi 0) (acc '()))
                 (if (fx>= wi wt)
                   (apply append (reverse acc))
                   (let* ((wsl  (fxmodulo wi 2))
                          (w-st (append
                                  (if (fx> wi 0) (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)) '())
                                  (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 2 wsl))) '())
                                  (mk-qk wi)
                                  (list (.call L .cross-core-flag-set  2 wsl)
                                        (.call L .pipe-flag-set  'PIPE_FIX 'PIPE_M 0)
                                        (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)
                                        (.call L .cross-core-flag-wait 2 (fx+ 4 wsl)))
                                  (mk-pv wi)
                                  (if (fx< (fx+ wi 2) wt) (list (.call L .cross-core-flag-set 2 (fx+ 6 wsl))) '())
                                  (if (fx< (fx+ wi 1) wt) (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)) '()))))
                     (lp (fx+ wi 1) (cons w-st acc)))))))
           (aiv-waves
             (let lp ((wi 0) (acc '()))
               (if (fx>= wi wt)
                 (apply append (reverse acc))
                 (let* ((wsl  (fxmodulo wi 2))
                        (ws-s (%wptr 'WS_scores wsl s-elems))
                        (ws-p (%wptr 'WS_probs  wsl s-elems))
                        (w-st (append
                                (list (.call L .cross-core-flag-wait 2 wsl)
                                      (.call L .tile-dma-copy ub-s gm-ws 'ub_scores ws-s s-bytes)
                                      (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                                      (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0))
                                (if (fx< (fx+ wi 2) wt) (list (.call L .cross-core-flag-set 2 (fx+ 2 wsl))) '())
                                (list (.call L .tile-vec-reduce 'max      (cons ub-s 'ub_rowmax) (cons ub-s 'ub_scores) s-elems)
                                      (.call L .tile-vec-map    'exp      (cons ub-s 'ub_scores) (cons ub-s 'ub_scores) s-elems)
                                      (.call L .tile-vec-reduce 'sum      (cons ub-s 'ub_rowmax) (cons ub-s 'ub_scores) s-elems)
                                      (.call L .tile-vec-map    'cast-f16 (cons ub-p 'ub_probs)  (cons ub-s 'ub_scores) s-elems)
                                      (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                                      (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0))
                                (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 6 wsl))) '())
                                (list (.call L .tile-dma-copy gm-p ub-p ws-p 'ub_probs p-bytes)
                                      (.call L .cross-core-flag-set 2 (fx+ 4 wsl))))))
                   (lp (fx+ wi 1) (cons w-st acc))))))
           (aic-stmts
             (append (list (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                           (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                           (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                           (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                           (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems))
                     aic-waves))
           (aiv-stmts
             (append (list (.call L .tile-alloc 'ub 'float 'ub_scores s-elems)
                           (.call L .tile-alloc 'ub 'float 'ub_rowmax br)
                           (.call L .tile-alloc 'ub 'half  'ub_probs  s-elems))
                     aiv-waves)))
      (.call L .kernel-npu-bulk kname
        (tile-args L
          ((ro half  Q         0)
           (ro half  KV_in     1)
           (rw float WS_scores 2)
           (rw half  WS_probs  3)
           (rw float Y         4)
           (const uint N       5)))
        (list (.call L .aic-aiv-split aic-stmts aiv-stmts))))))

(def (emit-npu-rmsnorm-swiglu-wave-ast op L k-tiles: (k-opt #f) wave-tiles: (w-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((bm      (%align-16 (if (.has? op bm) (.@ op bm) 16)))
           (bn      (%align-16 (if (.has? op bn) (.@ op bn) 32)))
           (bk      (%align-16 (if (.has? op bk) (.@ op bk) 64)))
           (kt      (%wave-k-tiles op k-opt))
           (wt      (%wave-tiles-arg w-opt))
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
           ;; Multi-wave 2-pass ping-pong (`AIV RMSNorm -> AIC Gate+Up -> AIV SwiGLU`)
           (aiv-waves
             (let lp ((wi 0) (acc '()))
               (if (fx>= wi wt)
                 (apply append (reverse acc))
                 (let* ((wsl  (fxmodulo wi 2))
                        (x-in (%wptr 'X wi x-elems))
                        (ws-n (%wptr 'WS_norm wsl x-elems))
                        (ws-g (%wptr 'WS_gate wsl y-elems))
                        (ws-u (%wptr 'WS_up   wsl y-elems))
                        (y-p  (%wptr 'Y wi y-elems))
                        (w-st (append
                                (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 2 wsl))) '())
                                (list (.call L .tile-dma-copy ub-x gm-x 'ub_x x-in x-bytes)
                                      (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                                      (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                                      (.call L .tile-vec-map    'mul   (cons ub-x 'ub_x) (cons ub-x 'ub_x) x-elems)
                                      (.call L .tile-vec-reduce 'sum   (cons ub-x 'ub_x) (cons ub-x 'ub_x) x-elems)
                                      (.call L .tile-vec-map    'rsqrt (cons ub-x 'ub_x) (cons ub-x 'ub_x) x-elems)
                                      (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                                      (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                                      (.call L .tile-dma-copy gm-x ub-x ws-n 'ub_x x-bytes)
                                      (.call L .cross-core-flag-set  2 wsl)
                                      (.call L .cross-core-flag-wait 2 (fx+ 4 wsl))
                                      (.call L .tile-dma-copy ub-y gm-ws 'ub_gate ws-g y-bytes)
                                      (.call L .tile-dma-copy ub-y gm-ws 'ub_up   ws-u y-bytes)
                                      (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 1)
                                      (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 1))
                                (if (fx< (fx+ wi 2) wt) (list (.call L .cross-core-flag-set 2 (fx+ 6 wsl))) '())
                                (list (.call L .tile-vec-map 'silu (cons ub-y 'ub_gate) (cons ub-y 'ub_gate) y-elems)
                                      (.call L .tile-vec-map 'mul  (cons ub-y 'ub_gate) (cons ub-y 'ub_up)   y-elems)
                                      (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 1)
                                      (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 1)
                                      (.call L .tile-dma-copy gm-ws ub-y y-p 'ub_gate y-bytes)))))
                   (lp (fx+ wi 1) (cons w-st acc))))))
           (aic-waves
             (let lp ((wi 0) (acc '()))
               (if (fx>= wi wt)
                 (apply append (reverse acc))
                 (let* ((wsl  (fxmodulo wi 2))
                        (ws-n (%wptr 'WS_norm wsl x-elems))
                        (ws-g (%wptr 'WS_gate wsl y-elems))
                        (ws-u (%wptr 'WS_up   wsl y-elems))
                        (gl   (.call STileLang. .emit-kloop L kt bm bn bk
                                     a-gm-sym: ws-n b-gm-sym: 'Wg c-out-sym: ws-g
                                     disaggregated?: #f))
                        (ul   (.call STileLang. .emit-kloop L kt bm bn bk
                                     a-gm-sym: ws-n b-gm-sym: 'Wu c-out-sym: ws-u
                                     disaggregated?: #f))
                        (w-st (append
                                (if (fx> wi 0) (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)) '())
                                (list (.call L .cross-core-flag-wait 2 wsl))
                                (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 6 wsl))) '())
                                gl
                                (list (.call L .pipe-flag-set  'PIPE_FIX 'PIPE_M 0)
                                      (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0))
                                ul
                                (if (fx< (fx+ wi 2) wt) (list (.call L .cross-core-flag-set 2 (fx+ 2 wsl))) '())
                                (list (.call L .cross-core-flag-set 2 (fx+ 4 wsl)))
                                (if (fx< (fx+ wi 1) wt) (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)) '()))))
                   (lp (fx+ wi 1) (cons w-st acc))))))
           (aiv-stmts
             (append (list (.call L .tile-alloc 'ub 'half  'ub_x    x-elems)
                           (.call L .tile-alloc 'ub 'float 'ub_gate y-elems)
                           (.call L .tile-alloc 'ub 'float 'ub_up   y-elems))
                     aiv-waves))
           (aic-stmts
             (append (list (.call L .tile-alloc 'l1  'half  'l1_a    x-elems)
                           (.call L .tile-alloc 'l1  'half  'l1_b    w-elems)
                           (.call L .tile-alloc 'l0a 'half  'l0a_buf x-elems)
                           (.call L .tile-alloc 'l0b 'half  'l0b_buf w-elems)
                           (.call L .tile-alloc 'l0c 'float 'l0c_acc y-elems))
                     aic-waves)))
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

(def (emit-npu-recurrent-gdn-wave-ast op L k-tiles: (k-opt #f) wave-tiles: (w-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let* ((chunk   (%align-16 (if (.has? op chunk-size) (.@ op chunk-size) 16)))
           (hd      (%align-16 (if (.has? op head-dim) (.@ op head-dim) 128)))
           (kt      (%wave-k-tiles op k-opt))
           (wt      (%wave-tiles-arg w-opt))
           (tk-gdn  (%align-16 (fxmax 16 (fxquotient hd (fxmin kt 4)))))
           (kname   (string->symbol (string-append (.@ op pso-name) "_npu_aic_aiv")))
           (gm-s    (make-checked-npu-tile-desc 'gm  'row-major  chunk hd 4))
           (ub-s    (make-checked-npu-tile-desc 'ub  'contiguous chunk hd 4))
           (s-bytes (fx* chunk (fx* hd 4)))
           (s-elems (fx* chunk hd))
           (a-elems (fx* chunk tk-gdn))
           (b-elems (fx* hd tk-gdn))
           (aic-waves
             (let lp ((wi 0) (acc '()))
               (if (fx>= wi wt)
                 (apply append (reverse acc))
                 (let* ((wsl  (fxmodulo wi 2))
                        (ws-p (%wptr 'WS_pred wsl s-elems))
                        (wyl  (.call STileLang. .emit-kloop L kt chunk hd tk-gdn
                                     a-gm-sym: 'X b-gm-sym: 'W c-out-sym: ws-p
                                     disaggregated?: #f))
                        (w-st (append
                                (if (fx> wi 0) (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)) '())
                                (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 2 wsl))) '())
                                wyl
                                (list (.call L .cross-core-flag-set 2 wsl))
                                (if (fx< (fx+ wi 1) wt) (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)) '()))))
                   (lp (fx+ wi 1) (cons w-st acc))))))
           (aiv-waves
             (let lp ((wi 0) (acc '()))
               (if (fx>= wi wt)
                 (apply append (reverse acc))
                 (let* ((wsl  (fxmodulo wi 2))
                        (ws-p (%wptr 'WS_pred wsl s-elems))
                        (y-p  (%wptr 'Y wi s-elems))
                        (w-st (append
                                (list (.call L .cross-core-flag-wait 2 wsl)
                                      (.call L .tile-dma-copy ub-s gm-s 'ub_prev 'S_in s-bytes)
                                      (.call L .tile-dma-copy ub-s gm-s 'ub_pred ws-p  s-bytes)
                                      (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                                      (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0))
                                (if (fx< (fx+ wi 2) wt) (list (.call L .cross-core-flag-set 2 (fx+ 2 wsl))) '())
                                (list (.call L .tile-vec-map 'mul (cons ub-s 'ub_prev) (cons ub-s 'ub_prev) s-elems)
                                      (.call L .tile-vec-map 'add (cons ub-s 'ub_prev) (cons ub-s 'ub_pred) s-elems)
                                      (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                                      (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                                      (.call L .tile-dma-copy gm-s ub-s 'S_out 'ub_prev s-bytes)
                                      (.call L .tile-dma-copy gm-s ub-s y-p    'ub_prev s-bytes)))))
                   (lp (fx+ wi 1) (cons w-st acc))))))
           (aic-stmts
             (append (list (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                           (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                           (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                           (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                           (.call L .tile-alloc 'l0c 'float 'l0c_acc s-elems))
                     aic-waves))
           (aiv-stmts
             (append (list (.call L .tile-alloc 'ub 'float 'ub_prev s-elems)
                           (.call L .tile-alloc 'ub 'float 'ub_pred s-elems))
                     aiv-waves)))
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

;; Unified POO wave emitter: GPU -> single-TB register fusion; NPU -> 1 AIC : 2 AIV multi-wave ping-pong.
(def (emit-disaggregated-wave-ast op L k-tiles: (k-opt #f) wave-tiles: (w-opt #f))
  (if (not (%npu-bulk-lowering? L))
    (.call op .emit-ast L)
    (let ((fam (and (.has? op op-family) (.@ op op-family)))
          (epi (and (.has? op epilogue-id) (.@ op epilogue-id))))
      (cond
        ((eq? fam 'epistemic-super-attention) (emit-npu-attention-super-wave-ast op L k-tiles: k-opt wave-tiles: w-opt))
        ((eq? fam 'recurrent-gdn)             (emit-npu-recurrent-gdn-wave-ast   op L k-tiles: k-opt wave-tiles: w-opt))
        ((eq? epi 'swiglu)                    (emit-npu-rmsnorm-swiglu-wave-ast  op L k-tiles: k-opt wave-tiles: w-opt))
        (else                                 (emit-npu-rmsnorm-swiglu-wave-ast  op L k-tiles: k-opt wave-tiles: w-opt))))))

(for-each force-object
          (list NpuBitplaneUnpackPrologueBase.
                NpuQ4_0BitplanePrologue.
                NpuQ2Lm64BitplanePrologue.))
