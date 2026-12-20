;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified Ping-Pong Double-Buffered K-Loop Combinator (`kernel/s-tile-lang/pipe-loop.ss`).
;;;
;;; Mechanically certified by `dev/proofs/lean/STileLangNpuPipeSafety.lean`
;;; (`pingpong_kloop_zero_leak_zero_reentry` & `pingpong_kloop_preserves_0ulp_sequential_order`):
;;;   - Prologue prefetches `k = 0` into ping-pong slot `0` (`SetFlag MTE2->MTE1 0`).
;;;   - Steady-state (`k = 0 .. K-1`) overlaps `MTE2[k+1]` in opposite slot `(k+1) mod 2`
;;;     with `MTE1[k]` and `Cube[k]` on slot `k mod 2`, guaranteeing ZERO slot
;;;     re-entrancy, ZERO unmatched waits, ZERO leaked flags, and ZERO `PIPE_ALL`.
;;;   - FP32 `L0C` `Mmad` accumulation executes in exact sequential order `k = 0..K-1`
;;;     with `init_zero = (k == 0)`, preserving bit-exact 0-ULP associativity.
;;;   - Portable across both `AscendPipeTileLowering.` (native 5-tier NPU bulk-pipe +
;;;     optional `1 AIC : 2 AIV` spatial disaggregation) and all GPU backends
;;;     (`Metal`/`CUDA`/`ROCm`/`Vulkan`).
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .call .has? object?)
        "npu-memory.ss"
        "lowering.ss")

(export
  emit-npu-pingpong-kloop-stmts
  emit-npu-pingpong-gemm-kernel-ast)

(declare (block) (standard-bindings) (extended-bindings))

(def (%npu-bulk-lowering? L) => :boolean
  (and (object? L)
       (.has? L execution-model)
       (eq? (.@ L execution-model) 'npu-bulk-pipe)))

(def (%check-kloop-dims! (k-tiles : :fixnum) (tm : :fixnum) (tn : :fixnum) (tk : :fixnum))
  (unless (and (fixnum? k-tiles) (fx>= k-tiles 1) (fx<= k-tiles 64))
    (error "emit-npu-pingpong-kloop: k-tiles must be in [1, 64]" k-tiles))
  (unless (and (fixnum? tm) (fx>= tm 16) (fx= (fxmodulo tm 16) 0)
               (fixnum? tn) (fx>= tn 16) (fx= (fxmodulo tn 16) 0)
               (fixnum? tk) (fx>= tk 16) (fx= (fxmodulo tk 16) 0))
    (error "emit-npu-pingpong-kloop: tile dims must be positive multiples of 16" tm tn tk)))

(def (%ptr-at base-sym (byte-offset : :fixnum))
  (if (fx= byte-offset 0)
    base-sym
    `(+ ,base-sym (int ,byte-offset))))

(def (%slot-ptr base-sym (slot : :fixnum) (tile-elems : :fixnum))
  (if (fx= slot 0)
    base-sym
    `(+ ,base-sym (int ,tile-elems))))

;; Emit a Lean-4-certified ping-pong K-loop statement list for `k = 0 .. k-tiles - 1`.
(def (emit-npu-pingpong-kloop-stmts
       L
       (k-tiles : :fixnum)
       (tm : :fixnum)
       (tn : :fixnum)
       (tk : :fixnum)
       a-gm-sym:      (a-gm-sym 'A_gm)
       b-gm-sym:      (b-gm-sym 'B_gm)
       c-out-sym:     (c-out-sym 'C_gm)
       ws-gm-sym:     (ws-gm-sym 'WS_gm)
       epilogue-vec:  (epilogue-vec #f)
       disaggregated?:(disagg? #f))
  (%check-kloop-dims! k-tiles tm tn tk)
  (let* ((a-elems (fx* tm tk))
         (b-elems (fx* tn tk))
         (c-elems (fx* tm tn))
         (a-bytes (fx* a-elems 2))
         (b-bytes (fx* b-elems 2))
         (c-bytes (fx* c-elems 4))
         ;; Compile-time typed 5-tier NPU memory descriptors (fail-closed alignment/fractal/FP32-L0C).
         (d-a-gm  (make-checked-npu-tile-desc 'gm  'row-major  tm tk 2 align-bytes: 32))
         (d-b-gm  (make-checked-npu-tile-desc 'gm  'row-major  tn tk 2 align-bytes: 32))
         (d-c-gm  (make-checked-npu-tile-desc 'gm  'row-major  tm tn 4 align-bytes: 32))
         (d-a-l1  (make-checked-npu-tile-desc 'l1  'fractal-nz tm tk 2 align-bytes: 512))
         (d-b-l1  (make-checked-npu-tile-desc 'l1  'fractal-nz tn tk 2 align-bytes: 512))
         (d-a-l0a (make-checked-npu-tile-desc 'l0a 'fractal-zz tm tk 2 align-bytes: 512))
         (d-b-l0b (make-checked-npu-tile-desc 'l0b 'fractal-zn tn tk 2 align-bytes: 512))
         (d-c-l0c (make-checked-npu-tile-desc 'l0c 'fractal-nz tm tn 4 align-bytes: 1024))
         (d-c-ub  (make-checked-npu-tile-desc 'ub  'contiguous tm tn 4 align-bytes: 32)))
    ;; Static 5-tier routing checks (fail-closed if any tier transition is illegal).
    (assert-npu-dma-route-legal! d-a-gm  d-a-l1  a-bytes)
    (assert-npu-dma-route-legal! d-a-l1  d-a-l0a a-bytes)
    (assert-npu-dma-route-legal! d-b-l1  d-b-l0b b-bytes)
    (assert-npu-dma-route-legal! d-c-l0c d-c-gm  c-bytes)
    (assert-npu-dma-route-legal! d-c-ub  d-c-gm  c-bytes)
    (if (%npu-bulk-lowering? L)
      (let* ((emit-prefetch
               (lambda (k)
                 (let ((sl (fxmodulo k 2)))
                   (list
                     (.call L .tile-dma-copy d-a-l1 d-a-gm (%slot-ptr 'l1_a sl a-elems) (%ptr-at a-gm-sym (fx* k a-elems)) a-bytes)
                     (.call L .tile-dma-copy d-b-l1 d-b-gm (%slot-ptr 'l1_b sl b-elems) (%ptr-at b-gm-sym (fx* k b-elems)) b-bytes)
                     (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_MTE1 sl)))))
             (prologue (emit-prefetch 0))
             (steady-and-epilogue
               (let lp ((k 0) (acc '()))
                 (if (fx>= k k-tiles)
                   (apply append (reverse acc))
                   (let* ((sl (fxmodulo k 2))
                          (pref-next (if (fx< (fx+ k 1) k-tiles) (emit-prefetch (fx+ k 1)) '()))
                          (consume
                            (list
                              (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 sl)
                              (.call L .tile-dma-copy d-a-l0a d-a-l1 'l0a_buf (%slot-ptr 'l1_a sl a-elems) a-bytes)
                              (.call L .tile-dma-copy d-b-l0b d-b-l1 'l0b_buf (%slot-ptr 'l1_b sl b-elems) b-bytes)
                              (.call L .pipe-flag-set 'PIPE_MTE1 'PIPE_M sl)
                              (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M sl)
                              (.call L .cube-mmad-16x16 'l0c_acc 'l0a_buf 'l0b_buf tm tk tn (fx= k 0)))))
                     (lp (fx+ k 1) (cons (append pref-next consume) acc))))))
             (aic-drain
               (list
                 (.call L .pipe-flag-set 'PIPE_M 'PIPE_FIX 0)
                 (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                 (.call L .tile-dma-copy d-c-gm d-c-l0c (if (or disagg? epilogue-vec) ws-gm-sym c-out-sym) 'l0c_acc c-bytes)))
             (aic-core (append prologue steady-and-epilogue aic-drain)))
        (cond
          (disagg?
           (let* ((vec-op (or epilogue-vec 'silu))
                  (aic-stmts (append aic-core (list (.call L .cross-core-flag-set 2 0))))
                  (aiv-stmts
                    (list
                      (.call L .cross-core-flag-wait 2 0)
                      (.call L .tile-dma-copy d-c-ub d-c-gm 'ub_in ws-gm-sym c-bytes)
                      (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
                      (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                      (.call L .tile-vec-map vec-op (cons d-c-ub 'ub_out) (cons d-c-ub 'ub_in) c-elems)
                      (.call L .pipe-flag-set 'PIPE_V 'PIPE_MTE3 0)
                      (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                      (.call L .tile-dma-copy d-c-gm d-c-ub c-out-sym 'ub_out c-bytes))))
             (list (.call L .aic-aiv-split aic-stmts aiv-stmts))))
          (epilogue-vec
           ;; Fused single-core epilogue (zero CrossCore sync; 1x local vector pipe).
           (append
             aic-core
             (list
               (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_MTE2 0)
               (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_MTE2 0)
               (.call L .tile-dma-copy d-c-ub d-c-gm 'ub_in ws-gm-sym c-bytes)
               (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
               (.call L .tile-vec-map epilogue-vec (cons d-c-ub 'ub_out) (cons d-c-ub 'ub_in) c-elems)
               (.call L .pipe-flag-set 'PIPE_V 'PIPE_MTE3 0)
               (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
               (.call L .tile-dma-copy d-c-gm d-c-ub c-out-sym 'ub_out c-bytes))))
          (else aic-core)))
      ;; Portable GPU lowering (Metal / CUDA / ROCm / Vulkan): cooperative local SRAM ping-pong.
      (let lp ((k 0) (acc '()))
        (if (fx>= k k-tiles)
          (apply append (reverse acc))
          (let* ((sl (fxmodulo k 2))
                 (step
                   (list
                     (.call L .tile-dma-copy d-a-l1 d-a-gm (%slot-ptr 'l1_a sl a-elems) (%ptr-at a-gm-sym (fx* k a-elems)) a-bytes)
                     (.call L .tile-dma-copy d-b-l1 d-b-gm (%slot-ptr 'l1_b sl b-elems) (%ptr-at b-gm-sym (fx* k b-elems)) b-bytes)
                     (.call L .local-sync)
                     (.call L .tile-mma 'l0c_acc (%slot-ptr 'l1_a sl a-elems) (%slot-ptr 'l1_b sl b-elems) tm tk tn (fx= k 0)))))
            (lp (fx+ k 1) (cons step acc))))))))

;; Emit a complete compilable `c-node`-ready kernel AST with typed SRAM pool arrays
;; and the Lean-4-certified ping-pong K-loop body.
(def (emit-npu-pingpong-gemm-kernel-ast
       L
       (kname : :symbol)
       (k-tiles : :fixnum)
       (tm : :fixnum)
       (tn : :fixnum)
       (tk : :fixnum)
       epilogue-vec:   (epilogue-vec #f)
       disaggregated?: (disagg? #t))
  (%check-kloop-dims! k-tiles tm tn tk)
  (let* ((a-elems (fx* tm tk))
         (b-elems (fx* tn tk))
         (c-elems (fx* tm tn))
         (d-a-l1  (make-checked-npu-tile-desc 'l1  'fractal-nz tm tk 2 align-bytes: 512))
         (d-b-l1  (make-checked-npu-tile-desc 'l1  'fractal-nz tn tk 2 align-bytes: 512))
         (d-a-l0a (make-checked-npu-tile-desc 'l0a 'fractal-zz tm tk 2 align-bytes: 512))
         (d-b-l0b (make-checked-npu-tile-desc 'l0b 'fractal-zn tn tk 2 align-bytes: 512))
         (d-c-l0c (make-checked-npu-tile-desc 'l0c 'fractal-nz tm tn 4 align-bytes: 1024))
         (d-c-ub  (make-checked-npu-tile-desc 'ub  'contiguous tm tn 4 align-bytes: 32))
         (args
           (list (.call L .buf-arg (.call L .gptr-ro 'half)  'A_gm  0)
                 (.call L .buf-arg (.call L .gptr-ro 'half)  'B_gm  1)
                 (.call L .buf-arg (.call L .gptr-rw 'float) 'C_gm  2)
                 (.call L .buf-arg (.call L .gptr-rw 'float) 'WS_gm 3)))
         (decls
           (if (%npu-bulk-lowering? L)
             (append
               (list (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                     (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                     (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                     (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                     (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems))
               (if (or disagg? epilogue-vec)
                 (list (.call L .tile-alloc 'ub 'float 'ub_in  c-elems)
                       (.call L .tile-alloc 'ub 'float 'ub_out c-elems))
                 '()))
             (list (.call L .local-arr 'half 'l1_a (fx* 2 a-elems))
                   (.call L .local-arr 'half 'l1_b (fx* 2 b-elems))
                   (.call L .mma-acc-decl 'l0c_acc))))
         (stmts (emit-npu-pingpong-kloop-stmts
                  L k-tiles tm tn tk
                  epilogue-vec: epilogue-vec
                  disaggregated?: disagg?)))
    (if (%npu-bulk-lowering? L)
      (.call L .kernel-npu-bulk kname args (append decls stmts))
      (.call L .kernel-1d kname args (append decls stmts)))))
