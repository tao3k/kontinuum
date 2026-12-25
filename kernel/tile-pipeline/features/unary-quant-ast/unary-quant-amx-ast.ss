;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Parametric Raw PTQ1_0 Direct-A `(8*MT)x32` AMX
;;; Kernel Core (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast.ss`):
;;;   Authored 100% with the compile-time hygienic `gpu-dsl-unit` / `gpu-dsl-inline` /
;;;   `gpu-dsl-stmts` macros (`compiler/abi/gpu-dsl.ss`), lowering straight into
;;;   validated `compiler/abi/c/tree.ss` CST nodes (`finalize-staged-gpu-kernel`).
;;;
;;;   Composable by POO tile axis prototypes (`kernel/tile-pipeline/features/msl-staging/kernels.ss` &
;;;   `tile-prototypes.ss`): callers plug in `mt-tiles`, `dual-weight?`, `emit-helpers`,
;;;   `emit-init-lut`, `emit-unpack-row`, and `emit-epilogue` CST closures directly
;;;   from POO slots — zero `case` dispatch on tile or epilogue symbols!
;;; Compiled AOT Actor-Fanout shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export +ptq1-tglut-helpers-cst+
        emit-ptq1-tglut-init-cst
        emit-ptq1-tglut-unpack-cst
        emit-amx-identity-epilogue-cst
        emit-amx-swiglu-upbias-epilogue-cst
        synthesize-ptq1-amx-mx32-kernel
        stage-msl-ptq1-amx-mx32-gemm
        stage-msl-ptq1-amx-mx32-swiglu
        stage-msl-ptq1-amx-suite)

(def (%amx-sym prefix n)
  (string->symbol (string-append prefix (number->string n))))

(def (%amx-ident prefix n)
  (c-ident (%amx-sym prefix n)))

(def (%amx-iota n)
  (let lp ((i (fx- n 1)) (acc '()))
    (if (fx< i 0) acc (lp (fx- i 1) (cons i acc)))))

(def (%gpu->staged-msl (gk : staged-gpu-kernel) (promotable? : :boolean))
  => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) promotable?)))

;;; =========================================================================
;;; 1. Composable Compile-Time `gpu-dsl` CST Slot Emitters (Dequant & Epilogue)
;;; =========================================================================

;; Shared 2.5 KiB TG-LUT initializer + 4-thread coalesced Raw PTQ1_0 28B unpack.
(def +ptq1-tglut-helpers-cst+
  (list
    (gpu-dsl-inline #f void x3_ptq1_init_lut
      ((uint tid) (uint stride) ((threadgroup half4*) lut4) ((threadgroup half*) lut1))
      (for (decl uint i tid) (< i 256) (+= i stride)
        (decl half t0 (call half (- (call int (shr (* (bit-and (* i 1)  255) 3) 8)) (int 1))))
        (decl half t1 (call half (- (call int (shr (* (bit-and (* i 3)  255) 3) 8)) (int 1))))
        (decl half t2 (call half (- (call int (shr (* (bit-and (* i 9)  255) 3) 8)) (int 1))))
        (decl half t3 (call half (- (call int (shr (* (bit-and (* i 27) 255) 3) 8)) (int 1))))
        (decl half t4 (call half (- (call int (shr (* (bit-and (* i 81) 255) 3) 8)) (int 1))))
        (set! (ref lut4 i) (call half4 t0 t1 t2 t3))
        (set! (ref lut1 i) t4)))
    (gpu-dsl-inline #f void x3_ptq1_unpack_row_tglut_4w
      (((device const uchar*) bp) ((threadgroup half*) dst) (uint wt)
       ((threadgroup const half4*) lut4) ((threadgroup const half*) lut1))
      (decl half d (deref-cast (device const half*) (+ bp 26)))
      (decl uint q (deref-cast (device const uint*) (+ bp (* wt 4))))
      (decl uint b0 (bit-and q 255))
      (decl uint b1 (bit-and (shr q 8) 255))
      (decl uint b2 (bit-and (shr q 16) 255))
      (decl uint b3 (shr q 24))
      (decl half4 t0 (* (ref lut4 b0) d))
      (decl half4 t1 (* (ref lut4 b1) d))
      (decl half4 t2 (* (ref lut4 b2) d))
      (decl half4 t3 (* (ref lut4 b3) d))
      (set! (ref (cast (threadgroup half4*) (+ dst  0)) wt) (call half4 (field t0 x) (field t1 x) (field t2 x) (field t3 x)))
      (set! (ref (cast (threadgroup half4*) (+ dst 16)) wt) (call half4 (field t0 y) (field t1 y) (field t2 y) (field t3 y)))
      (set! (ref (cast (threadgroup half4*) (+ dst 32)) wt) (call half4 (field t0 z) (field t1 z) (field t2 z) (field t3 z)))
      (set! (ref (cast (threadgroup half4*) (+ dst 48)) wt) (call half4 (field t0 w) (field t1 w) (field t2 w) (field t3 w)))
      (set! (ref (cast (threadgroup half4*) (+ dst 64)) wt) (* (call half4 (ref lut1 b0) (ref lut1 b1) (ref lut1 b2) (ref lut1 b3)) d))
      (decl ushort q2 (deref-cast (device const ushort*) (+ bp 16 (* wt 2))))
      (decl uint c0 (bit-and (call uint q2) 255))
      (decl uint c1 (shr (call uint q2) 8))
      (decl half4 u0 (* (ref lut4 c0) d))
      (decl half4 u1 (* (ref lut4 c1) d))
      (set! (ref (cast (threadgroup half2*) (+ dst  80)) wt) (call half2 (field u0 x) (field u1 x)))
      (set! (ref (cast (threadgroup half2*) (+ dst  88)) wt) (call half2 (field u0 y) (field u1 y)))
      (set! (ref (cast (threadgroup half2*) (+ dst  96)) wt) (call half2 (field u0 z) (field u1 z)))
      (set! (ref (cast (threadgroup half2*) (+ dst 104)) wt) (call half2 (field u0 w) (field u1 w)))
      (set! (ref (cast (threadgroup half2*) (+ dst 112)) wt) (* (call half2 (ref lut1 c0) (ref lut1 c1)) d))
      (when (< wt 2)
        (decl uint b (call uint (ref bp (+ 24 wt))))
        (decl half4 t (* (ref lut4 b) d))
        (set! (ref dst (+ 120 wt)) (field t x))
        (set! (ref dst (+ 122 wt)) (field t y))
        (set! (ref dst (+ 124 wt)) (field t z))
        (set! (ref dst (+ 126 wt)) (field t w))))))

(def (emit-ptq1-tglut-init-cst) => :list
  (gpu-dsl-stmts #f
    (tg-array half4 lut4 256)
    (tg-array half lut1 256)
    (call-stmt x3_ptq1_init_lut tid 128 lut4 lut1)
    (tg-barrier)))

(def (emit-ptq1-tglut-unpack-cst (wrow-sym : :symbol) (dst-sym : :symbol)) => :list
  (let ((wr (c-ident wrow-sym))
        (ds (c-ident dst-sym)))
    (gpu-dsl-stmts #f
      (call-stmt x3_ptq1_unpack_row_tglut_4w
                 (+ ,wr (* (call ulong ib) (ul 28)))
                 (addr (ref2 ,ds lr 0)) wt lut4 lut1))))

;; Epilogue Slot Emitter #1: Direct-store fast path + guarded SRAM tail store (Identity GEMM).
(def (emit-amx-identity-epilogue-cst (mt : :fixnum)) => :list
  (let* ((bm  (fx* mt 8))
         (mts (%amx-iota mt))
         (fast-stores
           (map (lambda (m)
                  (let ((acc (%amx-ident "ag" m))
                        (mo  (fx* m 8)))
                    (gpu-dsl-stmt #f
                      (call-stmt simdgroup_store ,acc
                        (+ C (* (call ulong (+ b0 (u ,mo))) (call ulong (field p N)))
                           (call ulong (+ n0 (* sgid 8))))
                        (call ulong (field p N))))))
                mts))
         (tail-stores
           (map (lambda (m)
                  (let ((acc (%amx-ident "ag" m))
                        (so  (fx* m 256)))
                    (gpu-dsl-stmt #f
                      (call-stmt simdgroup_store ,acc
                        (+ sOut (u ,so) (* sgid 8))
                        (ul 32)))))
                mts)))
    (gpu-dsl-stmts #f
      (if (and (<= (+ b0 (u ,bm)) (field p B)) (<= (+ n0 32) (field p N)))
        (,@fast-stores)
        ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sBg 0 0))))
         ,@tail-stores
         (tg-barrier)
         (for (decl uint idx tid) (< idx (u ,(fx* bm 32))) (+= idx 128)
           (decl uint r (shr idx 5))
           (decl uint c (bit-and idx 31))
           (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
             (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N)))
                             (call ulong (+ n0 c))))
                   (ref sOut idx)))))))))

;; Epilogue Slot Emitter #2: Fused Gate+Up+SwiGLU + Optional UpBias (aliases `sBg`/`sBu`).
(def (emit-amx-swiglu-upbias-epilogue-cst (mt : :fixnum)) => :list
  (let* ((bm  (fx* mt 8))
         (mts (%amx-iota mt))
         (out-stores
           (apply append
             (map (lambda (m)
                    (let ((ag (%amx-ident "ag" m))
                          (au (%amx-ident "au" m))
                          (so (fx* m 256)))
                      (gpu-dsl-stmts #f
                        (call-stmt simdgroup_store ,ag (+ sOutG (u ,so) (* sgid 8)) (ul 32))
                        (call-stmt simdgroup_store ,au (+ sOutU (u ,so) (* sgid 8)) (ul 32)))))
                  mts))))
    (gpu-dsl-stmts #f
      (decl (threadgroup float*) sOutG (cast (threadgroup float*) (addr (ref2 sBg 0 0))))
      (decl (threadgroup float*) sOutU (cast (threadgroup float*) (addr (ref2 sBu 0 0))))
      ,@out-stores
      (tg-barrier)
      (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
      (for (decl uint idx tid) (< idx (u ,(fx* bm 32))) (+= idx 128)
        (decl uint r (shr idx 5))
        (decl uint c (bit-and idx 31))
        (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
          (decl ulong co (+ (* (call ulong (+ b0 r)) (call ulong (field p N)))
                            (call ulong (+ n0 c))))
          (decl float gv (ref sOutG idx))
          (decl float uv (ref sOutU idx))
          (when has_ub (set! uv (+ uv (ref UpBias co))))
          (set! (ref C co) (* (/ gv (+ 1.0 (call exp (neg gv)))) uv)))))))

;;; =========================================================================
;;; 2. Unified Slot-Driven Parametric `(8*MT)x32` Direct-A AMX Synthesizer
;;; =========================================================================

(def (synthesize-ptq1-amx-mx32-kernel
       (mt : :fixnum)
       (k-dim : :fixnum)
       (dual-weight? : :boolean)
       (helpers-cst : :list)
       (init-lut-fn : :procedure)
       (unpack-row-fn : :procedure)
       (epilogue-fn : :procedure)
       (op-str : :string)
       (fn-name : :string)
       (max-sram-bytes : :fixnum := 32768))
  => staged-gpu-kernel
  (unless (and (fx>= mt 1) (fx<= mt 4))
    (error "synthesize-ptq1-amx-mx32-kernel requires mt in [1..4]" mt))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "synthesize-ptq1-amx-mx32-kernel requires K multiple of 128" k-dim))
  (let* ((bm       (fx* mt 8))
         (mts      (%amx-iota mt))
         (kparams
           (if dual-weight?
             '(((device const half*) Ah (buffer 0))
               ((device const uchar*) Wg (buffer 1))
               ((device const uchar*) Wu (buffer 2))
               ((device float*) C (buffer 3))
               ((constant Ptq1X3Params&) p (buffer 4))
               ((device const float*) UpBias (buffer 5))
               (uint3 tgid threadgroup_position_in_grid)
               (uint tid thread_index_in_threadgroup)
               (uint sgid simdgroup_index_in_threadgroup))
             '(((device const half*) Ah (buffer 0))
               ((device const uchar*) Wg (buffer 1))
               ((device float*) C (buffer 2))
               ((constant Ptq1X3Params&) p (buffer 3))
               (uint3 tgid threadgroup_position_in_grid)
               (uint tid thread_index_in_threadgroup)
               (uint sgid simdgroup_index_in_threadgroup))))
         (sram-b-decls
           (if dual-weight?
             (gpu-dsl-stmts #f (tg-array2 half sBg 32 136) (tg-array2 half sBu 32 136))
             (gpu-dsl-stmts #f (tg-array2 half sBg 32 136))))
         (wu-ptr-decl
           (if dual-weight?
             (gpu-dsl-stmts #f
               (decl (device const uchar*) wur
                 (+ Wu (* (call ulong (call min gr (- (field p N) 1))) row_bytes))))
             '()))
         (acc-decls
           (apply append
             (map (lambda (m)
                    (let ((ag (%amx-sym "ag" m))
                          (au (%amx-sym "au" m)))
                      (if dual-weight?
                        (gpu-dsl-stmts #f
                          (decl simdgroup_float8x8 ,ag (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                          (decl simdgroup_float8x8 ,au (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
                        (gpu-dsl-stmts #f
                          (decl simdgroup_float8x8 ,ag (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))))
                  mts)))
         (unpack-stmts
           (append (unpack-row-fn 'wgr 'sBg)
                   (if dual-weight? (unpack-row-fn 'wur 'sBu) '())))
         (zero-stmts
           (if dual-weight?
             (gpu-dsl-stmts #f
               (for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c)
                 (set! (ref2 sBg lr c) (half 0.0))
                 (set! (ref2 sBu lr c) (half 0.0))))
             (gpu-dsl-stmts #f
               (for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c)
                 (set! (ref2 sBg lr c) (half 0.0))))))
         (load-b-stmts
           (if dual-weight?
             (gpu-dsl-stmts #f
               (decl simdgroup_half8x8 mbg)
               (decl simdgroup_half8x8 mbu)
               (call-stmt simdgroup_load mbg (addr (ref2 sBg (* sgid 8) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbu (addr (ref2 sBu (* sgid 8) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true))
             (gpu-dsl-stmts #f
               (decl simdgroup_half8x8 mbg)
               (call-stmt simdgroup_load mbg (addr (ref2 sBg (* sgid 8) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true))))
         (mma-stmts
           (map (lambda (m)
                  (let ((ag (%amx-ident "ag" m))
                        (au (%amx-ident "au" m))
                        (mo (fx* m 8)))
                    (if dual-weight?
                      (gpu-dsl-stmt #f
                        (scope
                          (decl simdgroup_half8x8 ma)
                          (call-stmt simdgroup_load ma
                            (+ A0 (* (ul ,mo) (call ulong (field p K))) (call ulong (+ k0 kk)))
                            (call ulong (field p K)))
                          (call-stmt simdgroup_multiply_accumulate ,ag ma mbg ,ag)
                          (call-stmt simdgroup_multiply_accumulate ,au ma mbu ,au)))
                      (gpu-dsl-stmt #f
                        (scope
                          (decl simdgroup_half8x8 ma)
                          (call-stmt simdgroup_load ma
                            (+ A0 (* (ul ,mo) (call ulong (field p K))) (call ulong (+ k0 kk)))
                            (call ulong (field p K)))
                          (call-stmt simdgroup_multiply_accumulate ,ag ma mbg ,ag))))))
                mts))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1X3Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@helpers-cst
             (kernel ,fn-name ,kparams
               (const-decl uint b0 (* (field tgid y) (u ,bm)))
               (const-decl uint n0 (* (field tgid x) 32))
               (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
               ,@sram-b-decls
               ,@(init-lut-fn)
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint lr (shr tid 2))
               (const-decl uint wt (bit-and tid 3))
               (const-decl uint gr (+ n0 lr))
               (const-decl bool valid_r (< gr (field p N)))
               (decl (device const uchar*) wgr
                 (+ Wg (* (call ulong (call min gr (- (field p N) 1))) row_bytes)))
               ,@wu-ptr-decl
               (decl (device const half*) A0 (+ Ah (* (call ulong b0) (call ulong (field p K)))))
               ,@acc-decls
               (for (decl uint ib 0) (< ib nb) (++ ib)
                 (if valid_r (,@unpack-stmts) (,@zero-stmts))
                 (tg-barrier)
                 (const-decl uint k0 (shl ib 7))
                 (pragma-unroll)
                 (for (decl uint kk 0) (< kk 128) (+= kk 8)
                   ,@load-b-stmts
                   ,@mma-stmts)
                 (tg-barrier))
               ,@(epilogue-fn mt)))))
    (finalize-staged-gpu-kernel 'apple8-m2pro op-str fn-name k-dim cst #t max-sram-bytes)))

;;; Convenience AOT wrappers for Actor-Fanout `server/kernel-staging.ss` (delegate to slot core).
(def (stage-msl-ptq1-amx-mx32-gemm (mt : :fixnum := 1) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let ((bm (fx* mt 8)))
    (%gpu->staged-msl
      (synthesize-ptq1-amx-mx32-kernel
        mt k-dim #f
        +ptq1-tglut-helpers-cst+ emit-ptq1-tglut-init-cst emit-ptq1-tglut-unpack-cst
        emit-amx-identity-epilogue-cst
        (string-append "ptq1_amx_gemm_" (number->string bm) "x32")
        (string-append "kont_ast_ptq1_amx_" (number->string bm) "x32_tglut_dirA_k" (number->string k-dim)))
      #t)))

(def (stage-msl-ptq1-amx-mx32-swiglu (mt : :fixnum := 1) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let ((bm (fx* mt 8)))
    (%gpu->staged-msl
      (synthesize-ptq1-amx-mx32-kernel
        mt k-dim #t
        +ptq1-tglut-helpers-cst+ emit-ptq1-tglut-init-cst emit-ptq1-tglut-unpack-cst
        emit-amx-swiglu-upbias-epilogue-cst
        (string-append "ptq1_amx_swiglu_" (number->string bm) "x32")
        (string-append "kont_ast_ptq1_amx_fused_swiglu_" (number->string bm) "x32_tglut_dirA_k" (number->string k-dim)))
      #t)))

(def (stage-msl-ptq1-amx-suite (k-dim : :fixnum := 5120)) => :list
  (list
    (stage-msl-ptq1-amx-mx32-gemm   1 k-dim)
    (stage-msl-ptq1-amx-mx32-gemm   2 k-dim)
    (stage-msl-ptq1-amx-mx32-gemm   3 k-dim)
    (stage-msl-ptq1-amx-mx32-swiglu 1 k-dim)
    (stage-msl-ptq1-amx-mx32-swiglu 2 k-dim)
    (stage-msl-ptq1-amx-mx32-swiglu 3 k-dim)))
