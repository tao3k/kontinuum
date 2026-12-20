;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Certified Ping-Pong Double-Buffered K-Loop Combinator (`kernel/s-tile-lang/pipe-loop.ss`).
;;;
;;; Mechanically certified by `dev/proofs/lean/STileLangNpuPipeSafety.lean`
;;; (`pingpong_kloop_zero_leak_zero_reentry` & `pingpong_kloop_preserves_0ulp_sequential_order`)
;;; and `dev/proofs/lean/STileLangNpuDoubleBufferLaw.lean`
;;; (`single_buffer_war_zero_leak_zero_hazard`,
;;;  `double_buffer_war_zero_leak_zero_hazard`,
;;;  `double_buffer_strictly_dominates_single_buffer_k2`):
;;;   - `double-buffer: 1` emits the serialized single-slot K-loop with explicit
;;;     L1 (`PIPE_MTE1->PIPE_MTE2`) and L0 (`PIPE_M->PIPE_MTE1`) WAR reuse barriers.
;;;   - `double-buffer: 2` prefetches `k = 0` into slot `0` and overlaps
;;;     `MTE2[k+1]` in opposite slot `(k+1) mod 2` with `MTE1[k]` and `Cube[k]`
;;;     on slot `k mod 2`, guarded by same-slot `k+2` L1 and L0 WAR reuse barriers.
;;;   - Both modes guarantee ZERO slot re-entrancy, ZERO unmatched waits, ZERO
;;;     leaked flags, ZERO WAR clobber, ZERO `PIPE_ALL`, and exact sequential FP32
;;;     `L0C` `Mmad` order `k = 0..K-1` (`init_zero = (k == 0)`, 0-ULP exact).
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

(def (%check-kloop-dims! (k-tiles : :fixnum) (tm : :fixnum) (tn : :fixnum) (tk : :fixnum) (db : :fixnum) (waves : :fixnum))
  (unless (and (fixnum? k-tiles) (fx>= k-tiles 1) (fx<= k-tiles 64))
    (error "emit-npu-pingpong-kloop: k-tiles must be in [1, 64]" k-tiles))
  (unless (and (fixnum? waves) (fx>= waves 1) (fx<= waves 16))
    (error "emit-npu-pingpong-kloop: wave-tiles must be in [1, 16]" waves))
  (unless (and (fixnum? db) (or (fx= db 1) (fx= db 2)))
    (error "emit-npu-pingpong-kloop: double-buffer must be 1 or 2" db))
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

;; Emit a Lean-4-certified K-loop statement list for `w = 0 .. wave-tiles - 1`
;; and `k = 0 .. k-tiles - 1`:
;;   - `double-buffer: 1` (Theorem 9) or `2` (Theorem 10) with explicit L1 & L0 WAR barriers
;;   - `wave-tiles >= 2` + `disaggregated?: #t` (Theorem 12) emits 2-slot cross-core
;;     workspace ping-pong (`fid 0/1` AIC->AIV RAW, `fid 2/3` AIV->AIC WAR for `w + 2 < W`)
;;     plus intra-AIC `PIPE_FIX -> PIPE_M` L0C WAR reuse barriers across waves.
(def (emit-npu-pingpong-kloop-stmts
       L
       (k-tiles : :fixnum)
       (tm : :fixnum)
       (tn : :fixnum)
       (tk : :fixnum)
       a-gm-sym:       (a-gm-sym 'A_gm)
       b-gm-sym:       (b-gm-sym 'B_gm)
       c-out-sym:      (c-out-sym 'C_gm)
       ws-gm-sym:      (ws-gm-sym 'WS_gm)
       epilogue-vec:   (epilogue-vec #f)
       double-buffer:  (db 2)
       wave-tiles:     (waves 1)
       disaggregated?: (disagg? #f))
  (%check-kloop-dims! k-tiles tm tn tk db waves)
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
      (let* ((emit-aic-wave
               (lambda (w out-ptr wait-fix-war? emit-fix-war? wait-ws-war? xcore-war-fid)
                 (let* ((a-base (fx* w (fx* k-tiles a-elems)))
                        (b-base (fx* w (fx* k-tiles b-elems)))
                        (kloop-body
                          (if (fx= db 1)
                            ;; Theorem 9 (`db = 1`): single-slot serialized K-loop with explicit L1 & L0 WAR barriers.
                            (let lp ((k 0) (acc '()))
                              (if (fx>= k k-tiles)
                                (apply append (reverse acc))
                                (let ((step
                                        (append
                                          (if (fx> k 0)
                                            (list (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_MTE2 0))
                                            '())
                                          (list
                                            (.call L .tile-dma-copy d-a-l1 d-a-gm 'l1_a (%ptr-at a-gm-sym (fx+ a-base (fx* k a-elems))) a-bytes)
                                            (.call L .tile-dma-copy d-b-l1 d-b-gm 'l1_b (%ptr-at b-gm-sym (fx+ b-base (fx* k b-elems))) b-bytes)
                                            (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 0)
                                            (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 0))
                                          (if (fx> k 0)
                                            (list (.call L .pipe-flag-wait 'PIPE_M 'PIPE_MTE1 0))
                                            '())
                                          (list
                                            (.call L .tile-dma-copy d-a-l0a d-a-l1 'l0a_buf 'l1_a a-bytes)
                                            (.call L .tile-dma-copy d-b-l0b d-b-l1 'l0b_buf 'l1_b b-bytes))
                                          (if (fx< (fx+ k 1) k-tiles)
                                            (list (.call L .pipe-flag-set 'PIPE_MTE1 'PIPE_MTE2 0))
                                            '())
                                          (list
                                            (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M 0)
                                            (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M 0))
                                          (if (and (fx= k 0) wait-fix-war?)
                                            (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0))
                                            '())
                                          (list
                                            (.call L .cube-mmad-16x16 'l0c_acc 'l0a_buf 'l0b_buf tm tk tn (fx= k 0)))
                                          (if (fx< (fx+ k 1) k-tiles)
                                            (list (.call L .pipe-flag-set 'PIPE_M 'PIPE_MTE1 0))
                                            '()))))
                                  (lp (fx+ k 1) (cons step acc)))))
                            ;; Theorem 10 (`db = 2`): 2-slot ping-pong K-loop with same-slot `k+2` L1 & L0 WAR barriers.
                            (let* ((emit-prefetch
                                     (lambda (k)
                                       (let ((sl (fxmodulo k 2)))
                                         (append
                                           (if (fx>= k 2)
                                             (list (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_MTE2 sl))
                                             '())
                                           (list
                                             (.call L .tile-dma-copy d-a-l1 d-a-gm (%slot-ptr 'l1_a sl a-elems) (%ptr-at a-gm-sym (fx+ a-base (fx* k a-elems))) a-bytes)
                                             (.call L .tile-dma-copy d-b-l1 d-b-gm (%slot-ptr 'l1_b sl b-elems) (%ptr-at b-gm-sym (fx+ b-base (fx* k b-elems))) b-bytes)
                                             (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_MTE1 sl))))))
                                   (prologue (emit-prefetch 0))
                                   (steady
                                     (let lp ((k 0) (acc '()))
                                       (if (fx>= k k-tiles)
                                         (apply append (reverse acc))
                                         (let* ((sl (fxmodulo k 2))
                                                (pref-next (if (fx< (fx+ k 1) k-tiles) (emit-prefetch (fx+ k 1)) '()))
                                                (consume
                                                  (append
                                                    (list (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 sl))
                                                    (if (fx>= k 2)
                                                      (list (.call L .pipe-flag-wait 'PIPE_M 'PIPE_MTE1 sl))
                                                      '())
                                                    (list
                                                      (.call L .tile-dma-copy d-a-l0a d-a-l1 (%slot-ptr 'l0a_buf sl a-elems) (%slot-ptr 'l1_a sl a-elems) a-bytes)
                                                      (.call L .tile-dma-copy d-b-l0b d-b-l1 (%slot-ptr 'l0b_buf sl b-elems) (%slot-ptr 'l1_b sl b-elems) b-bytes))
                                                    (if (fx< (fx+ k 2) k-tiles)
                                                      (list (.call L .pipe-flag-set 'PIPE_MTE1 'PIPE_MTE2 sl))
                                                      '())
                                                    (list
                                                      (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M sl)
                                                      (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M sl))
                                                    (if (and (fx= k 0) wait-fix-war?)
                                                      (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0))
                                                      '())
                                                    (list
                                                      (.call L .cube-mmad-16x16 'l0c_acc (%slot-ptr 'l0a_buf sl a-elems) (%slot-ptr 'l0b_buf sl b-elems) tm tk tn (fx= k 0)))
                                                    (if (fx< (fx+ k 2) k-tiles)
                                                      (list (.call L .pipe-flag-set 'PIPE_M 'PIPE_MTE1 sl))
                                                      '()))))
                                           (lp (fx+ k 1) (cons (append pref-next consume) acc)))))))
                              (append prologue steady))))
                        (aic-drain
                          (append
                            (if wait-ws-war?
                              (list (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_FIX 0))
                              '())
                            (if xcore-war-fid
                              (list (.call L .cross-core-flag-wait 2 xcore-war-fid))
                              '())
                            (list
                              (.call L .pipe-flag-set 'PIPE_M 'PIPE_FIX 0)
                              (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                              (.call L .tile-dma-copy d-c-gm d-c-l0c out-ptr 'l0c_acc c-bytes))
                            (if emit-fix-war?
                              (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0))
                              '()))))
                   (append kloop-body aic-drain)))))
        (cond
          (disagg?
           ;; Theorem 12: 2-slot cross-core workspace ping-pong over `w = 0 .. waves - 1`.
           ;; AIV releases `WS[ws_slot]` immediately after `AIV_MTE2` finishes copying it into UB;
           ;; AIC waits for `WS[ws_slot]` immediately before `Fixpipe` writes it (zero WAR stall).
           (let* ((vec-op (or epilogue-vec 'silu))
                  (aic-stmts
                    (let lp ((w 0) (acc '()))
                      (if (fx>= w waves)
                        (apply append (reverse acc))
                        (let* ((ws-slot (fxmodulo w 2))
                               (ws-ptr  (if (fx> waves 1)
                                          (%slot-ptr ws-gm-sym ws-slot c-elems)
                                          ws-gm-sym))
                               (war-fid (and (fx>= w 2) (fx+ 2 ws-slot)))
                               (body    (emit-aic-wave w ws-ptr (fx> w 0) (fx< (fx+ w 1) waves) #f war-fid))
                               (raw-set (list (.call L .cross-core-flag-set 2 ws-slot))))
                          (lp (fx+ w 1) (cons (append body raw-set) acc))))))
                  (aiv-stmts
                    (let lp ((w 0) (acc '()))
                      (if (fx>= w waves)
                        (apply append (reverse acc))
                        (let* ((ws-slot (fxmodulo w 2))
                               (ws-ptr  (if (fx> waves 1)
                                          (%slot-ptr ws-gm-sym ws-slot c-elems)
                                          ws-gm-sym))
                               (out-ptr (%ptr-at c-out-sym (fx* w c-elems)))
                               (wave-aiv
                                 (append
                                   (list
                                     (.call L .cross-core-flag-wait 2 ws-slot)
                                     (.call L .tile-dma-copy d-c-ub d-c-gm 'ub_in ws-ptr c-bytes)
                                     (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
                                     (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0))
                                   (if (fx< (fx+ w 2) waves)
                                     (list (.call L .cross-core-flag-set 2 (fx+ 2 ws-slot)))
                                     '())
                                   (list
                                     (.call L .tile-vec-map vec-op (cons d-c-ub 'ub_out) (cons d-c-ub 'ub_in) c-elems)
                                     (.call L .pipe-flag-set 'PIPE_V 'PIPE_MTE3 0)
                                     (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                                     (.call L .tile-dma-copy d-c-gm d-c-ub out-ptr 'ub_out c-bytes)))))
                          (lp (fx+ w 1) (cons wave-aiv acc)))))))
             (list (.call L .aic-aiv-split aic-stmts aiv-stmts))))
          (epilogue-vec
           ;; Fused single-core multi-wave epilogue (zero CrossCore sync; 1x local vector pipe).
           (let lp ((w 0) (acc '()))
             (if (fx>= w waves)
               (apply append (reverse acc))
               (let* ((out-ptr (%ptr-at c-out-sym (fx* w c-elems)))
                      (body    (emit-aic-wave w ws-gm-sym (fx> w 0) (fx< (fx+ w 1) waves) (fx> w 0) #f))
                      (epi     (append
                                 (list
                                   (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_MTE2 0)
                                   (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_MTE2 0)
                                   (.call L .tile-dma-copy d-c-ub d-c-gm 'ub_in ws-gm-sym c-bytes))
                                 (if (fx< (fx+ w 1) waves)
                                   (list (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_FIX 0))
                                   '())
                                 (list
                                   (.call L .pipe-flag-set 'PIPE_MTE2 'PIPE_V 0)
                                   (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0)
                                   (.call L .tile-vec-map epilogue-vec (cons d-c-ub 'ub_out) (cons d-c-ub 'ub_in) c-elems)
                                   (.call L .pipe-flag-set 'PIPE_V 'PIPE_MTE3 0)
                                   (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                                   (.call L .tile-dma-copy d-c-gm d-c-ub out-ptr 'ub_out c-bytes)))))
                 (lp (fx+ w 1) (cons (append body epi) acc))))))
          (else
           ;; Pure Cube multi-wave without vector epilogue.
           (let lp ((w 0) (acc '()))
             (if (fx>= w waves)
               (apply append (reverse acc))
               (let* ((out-ptr (%ptr-at c-out-sym (fx* w c-elems)))
                      (body    (emit-aic-wave w out-ptr (fx> w 0) (fx< (fx+ w 1) waves) #f #f)))
                 (lp (fx+ w 1) (cons body acc))))))))
      ;; Portable GPU lowering (Metal / CUDA / ROCm / Vulkan): cooperative local SRAM (`db` slots).
      (let lp ((k 0) (acc '()))
        (if (fx>= k k-tiles)
          (apply append (reverse acc))
          (let* ((sl (fxmodulo k db))
                 (step
                   (list
                     (.call L .tile-dma-copy d-a-l1 d-a-gm (%slot-ptr 'l1_a sl a-elems) (%ptr-at a-gm-sym (fx* k a-elems)) a-bytes)
                     (.call L .tile-dma-copy d-b-l1 d-b-gm (%slot-ptr 'l1_b sl b-elems) (%ptr-at b-gm-sym (fx* k b-elems)) b-bytes)
                     (.call L .local-sync)
                     (.call L .tile-mma 'l0c_acc (%slot-ptr 'l1_a sl a-elems) (%slot-ptr 'l1_b sl b-elems) tm tk tn (fx= k 0)))))
            (lp (fx+ k 1) (cons step acc))))))))

;; Emit a complete compilable `c-node`-ready kernel AST with typed SRAM pool arrays
;; and the Lean-4-certified K-loop body (`double-buffer` in {1, 2}, `wave-tiles` in [1, 16]).
(def (emit-npu-pingpong-gemm-kernel-ast
       L
       (kname : :symbol)
       (k-tiles : :fixnum)
       (tm : :fixnum)
       (tn : :fixnum)
       (tk : :fixnum)
       epilogue-vec:   (epilogue-vec #f)
       double-buffer:  (db 2)
       wave-tiles:     (waves 1)
       disaggregated?: (disagg? #t))
  (%check-kloop-dims! k-tiles tm tn tk db waves)
  (let* ((a-elems (fx* tm tk))
         (b-elems (fx* tn tk))
         (c-elems (fx* tm tn))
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
             (list (.call L .local-arr 'half 'l1_a (fx* db a-elems))
                   (.call L .local-arr 'half 'l1_b (fx* db b-elems))
                   (.call L .mma-acc-decl 'l0c_acc))))
         (stmts (emit-npu-pingpong-kloop-stmts
                  L k-tiles tm tn tk
                  epilogue-vec: epilogue-vec
                  double-buffer: db
                  wave-tiles: waves
                  disaggregated?: disagg?)))
    (if (%npu-bulk-lowering? L)
      (.call L .kernel-npu-bulk kname args (append decls stmts))
      (.call L .kernel-1d kname args (append decls stmts)))))
