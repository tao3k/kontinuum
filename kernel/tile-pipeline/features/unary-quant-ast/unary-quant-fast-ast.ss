;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XX Composable GPU-DSL CST Primitives for `shaders_ptq1_x3_fast.h`
;;; (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-fast-ast.ss`):
;;;   Provides fine-grained, stage-level CST builders (`sram`, `prologue`, `kloop`,
;;;   `epilogue`, `helpers`) for ALL 6 remaining Apple Silicon Fast Raw PTQ1_0
;;;   (1.75 bpw, zero `.q2t`) Pareto KDT kernels (slots 109..114):
;;;     - `ptq1_gemm_bm4_tglut_4sg_nr4`              (slot 109, BM=4 NR=4 h2)
;;;     - `ptq1_gemm_bm8_tglut_4sg_nr2`              (slot 110, BM=8 NR=2 h1)
;;;     - `ptq1_fused_swiglu_bm4_tglut_4sg_nr2`      (slot 111, BM=4 NR=2 h2)
;;;     - `ptq1_fused_swiglu_bm8_tglut_4sg_nr1`      (slot 112, BM=8 NR=1 h1)
;;;     - `ptq1_amx_fused_swiglu_64x32_tglut_dirA`   (slot 113, 64x32 Direct-A AMX)
;;;     - `ptq1_amx_64x64_tglut_dirA`                (slot 114, 64x64 Direct-A AMX)
;;;   Consumed directly by `:clan/poo/mop`'s `gpu-kernel-pipeline` long method
;;;   combination (`mop-pipeline.ss`) AND POO-lowered AOT `server/kernel-staging.ss`.

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast)

(export +ptq1-x3-params-struct-cst+
        emit-ptq1-load-yb-helper-cst
        emit-ptq1-tglut-sram-cst
        emit-ptq1-tglut-init-prologue-cst
        emit-ptq1-simd-bm-prologue-cst
        emit-ptq1-simd-bm-gemm-kloop-cst
        emit-ptq1-simd-bm-gemm-epilogue-cst
        emit-ptq1-simd-bm-swiglu-kloop-cst
        emit-ptq1-simd-bm-swiglu-epilogue-cst
        emit-ptq1-amx-64x32-swiglu-sram-cst
        emit-ptq1-amx-64x32-swiglu-prologue-cst
        emit-ptq1-amx-64x32-swiglu-kloop-cst
        emit-ptq1-amx-64x32-swiglu-epilogue-cst
        emit-ptq1-amx-64x64-gemm-sram-cst
        emit-ptq1-amx-64x64-gemm-prologue-cst
        emit-ptq1-amx-64x64-gemm-kloop-cst
        emit-ptq1-amx-64x64-gemm-epilogue-cst
        stage-msl-ptq1-fast-gemm-bm
        stage-msl-ptq1-fast-swiglu-bm
        stage-msl-ptq1-amx-64x32-swiglu
        stage-msl-ptq1-amx-64x64-gemm)

(def (%pf-sym prefix i j)
  (string->symbol (string-append prefix (number->string i) (number->string j))))

(def (%pf-id prefix i j)
  (c-ident (%pf-sym prefix i j)))

(def (%pf-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

;;; =========================================================================
;;; 1. Shared Struct, Load Helpers & TG-LUT Pipeline Stages
;;; =========================================================================

(def +ptq1-x3-params-struct-cst+
  (car (gpu-dsl-stmts #f
         (struct Ptq1X3Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h)))))

(def (emit-ptq1-load-yb-helper-cst (use-h2? : :boolean)) => c-node
  (if use-h2?
    (gpu-dsl-inline #f void x3_ptq1_load_yb_h2
      (((device const half*) yb) (uint it)
       ((thread half4&) y0a) ((thread half4&) y1a)
       ((thread half4&) y2a) ((thread half4&) yrem))
      (decl (device const half2*) yb2 (cast (device const half2*) yb))
      (decl half2 v0 (ref yb2 it))
      (decl half2 v1 (ref yb2 (+ it 8)))
      (decl half2 v2 (ref yb2 (+ it 16)))
      (decl half2 v3 (ref yb2 (+ it 24)))
      (decl half2 v4 (ref yb2 (+ it 32)))
      (set! y0a  (call half4 (field v0 x) (field v1 x) (field v2 x) (field v3 x)))
      (set! y1a  (call half4 (field v0 y) (field v1 y) (field v2 y) (field v3 y)))
      (set! y2a  (call half4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
      (set! yrem (call half4 (field v4 x) (field v4 y) (ref yb (+ 112 it)) (ref yb (+ 120 it)))))
    (gpu-dsl-inline #f void x3_ptq1_load_yb_h1
      (((device const half*) yb) (uint it)
       ((thread half4&) y0a) ((thread half4&) y1a)
       ((thread half4&) y2a) ((thread half4&) yrem))
      (decl uint m0 (* 2 it))
      (decl uint m1 (+ m0 1))
      (set! y0a  (call half4 (ref yb m0) (ref yb (+ m0 16)) (ref yb (+ m0 32)) (ref yb (+ m0 48))))
      (set! y1a  (call half4 (ref yb m1) (ref yb (+ m1 16)) (ref yb (+ m1 32)) (ref yb (+ m1 48))))
      (set! y2a  (call half4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
      (set! yrem (call half4 (ref yb (+ m0 64)) (ref yb (+ m1 64)) (ref yb (+ 112 it)) (ref yb (+ 120 it)))))))

(def (emit-ptq1-tglut-sram-cst) => :list
  (gpu-dsl-stmts #f
    (tg-array half4 lut4 256)
    (tg-array half lut1 256)))

(def (emit-ptq1-tglut-init-prologue-cst (threads : :fixnum)) => :list
  (gpu-dsl-stmts #f
    (call-stmt x3_ptq1_init_lut tid (u ,threads) lut4 lut1)
    (tg-barrier)))

;;; =========================================================================
;;; 2. Coalesced BM=4/8 TG-LUT SIMD Pipeline Stages (GEMM & Fused SwiGLU)
;;; =========================================================================

(def (emit-ptq1-simd-bm-prologue-cst (bm : :fixnum) (nr : :fixnum)) => :list
  (gpu-dsl-stmts #f
    (const-decl uint b0 (* (field tgid y) (u ,bm)))
    (const-decl uint r0 (+ (* (field tgid x) (u ,(fx* 4 nr))) (* sgid (u ,nr))))
    (when (or (>= b0 (field p B)) (>= r0 (field p N))) (return))
    (const-decl uint nb (field p nb))
    (const-decl uint bn (call min (u ,bm) (- (field p B) b0)))
    (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
    (const-decl uint ix (shr lane 3))
    (const-decl uint it (bit-and lane 7))
    (const-decl uint trit_k (shr it 1))))

(def (emit-ptq1-simd-bm-gemm-kloop-cst (bm : :fixnum) (nr : :fixnum) (use-h2? : :boolean)) => :list
  (let ((load-fn (c-ident (if use-h2? 'x3_ptq1_load_yb_h2 'x3_ptq1_load_yb_h1))))
    (gpu-dsl-stmts #f
      (array-decl float acc ,(fx* nr bm))
      (unroll-for r ,nr (unroll-for b ,bm (set! (ref acc (+ (* r (u ,bm)) b)) 0.0)))
      (for (decl uint ib ix) (< ib nb) (+= ib 4)
        (decl ulong boff (* (call ulong ib) (ul 28)))
        (array-decl half4 pw0 ,nr) (array-decl half4 pw1 ,nr)
        (array-decl half4 pw2 ,nr) (array-decl half4 pw3 ,nr)
        (array-decl float dw ,nr)
        (unroll-for r ,nr
          (decl uint rr (call min (+ r0 r) (- (field p N) 1)))
          (decl (device const uchar*) bp (+ W (* (call ulong rr) row_bytes) boff))
          (decl ushort q (deref-cast (device const ushort*) (+ bp (* 2 it))))
          (decl uint wb0 (bit-and (call uint q) 255))
          (decl uint wb1 (shr (call uint q) 8))
          (decl uint wb2 (call uint (ref bp (+ 16 it))))
          (decl uint wb3 (call uint (ref bp (+ 24 (bit-and it 1)))))
          (set! (ref dw r)  (call float (deref-cast (device const half*) (+ bp 26))))
          (set! (ref pw0 r) (ref lut4 wb0))
          (set! (ref pw1 r) (ref lut4 wb1))
          (set! (ref pw2 r) (ref lut4 wb2))
          (set! (ref pw3 r) (call half4 (ref lut1 wb0) (ref lut1 wb1) (ref lut1 wb2) (ref (ref lut4 wb3) trit_k))))
        (unroll-for b ,bm
          (when (< b bn)
            (decl half4 y0a) (decl half4 y1a) (decl half4 y2a) (decl half4 yrem)
            (call-stmt ,load-fn (+ Ah (* (call ulong (+ b0 b)) (call ulong (field p K))) (* (call ulong ib) (ul 128)))
                       it y0a y1a y2a yrem)
            (unroll-for r ,nr
              (decl half4 a (* (ref pw0 r) y0a))
              (set! a (fma (ref pw1 r) y1a a))
              (set! a (fma (ref pw2 r) y2a a))
              (set! a (fma (ref pw3 r) yrem a))
              (+= (ref acc (+ (* r (u ,bm)) b))
                  (* (ref dw r) (call float (+ (+ (field a x) (field a y)) (+ (field a z) (field a w)))))))))))))

(def (emit-ptq1-simd-bm-gemm-epilogue-cst (bm : :fixnum) (nr : :fixnum)) => :list
  (gpu-dsl-stmts #f
    (unroll-for b ,bm
      (unroll-for r ,nr
        (decl float t (call simd_sum (ref acc (+ (* r (u ,bm)) b))))
        (when (and (== lane 0) (< b bn) (< (+ r0 r) (field p N)))
          (set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong (+ r0 r)))) t))))))

(def (emit-ptq1-simd-bm-swiglu-kloop-cst (bm : :fixnum) (nr : :fixnum) (use-h2? : :boolean)) => :list
  (let ((load-fn (c-ident (if use-h2? 'x3_ptq1_load_yb_h2 'x3_ptq1_load_yb_h1))))
    (gpu-dsl-stmts #f
      (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
      (array-decl float ag ,(fx* nr bm))
      (array-decl float au ,(fx* nr bm))
      (unroll-for r ,nr (unroll-for b ,bm
        (set! (ref ag (+ (* r (u ,bm)) b)) 0.0)
        (set! (ref au (+ (* r (u ,bm)) b)) 0.0)))
      (for (decl uint ib ix) (< ib nb) (+= ib 4)
        (decl ulong boff (* (call ulong ib) (ul 28)))
        (array-decl half4 gp0 ,nr) (array-decl half4 gp1 ,nr) (array-decl half4 gp2 ,nr) (array-decl half4 gp3 ,nr)
        (array-decl half4 up0 ,nr) (array-decl half4 up1 ,nr) (array-decl half4 up2 ,nr) (array-decl half4 up3 ,nr)
        (array-decl float dg ,nr)  (array-decl float du ,nr)
        (unroll-for r ,nr
          (decl uint rr (call min (+ r0 r) (- (field p N) 1)))
          (decl (device const uchar*) bg (+ Wg (* (call ulong rr) row_bytes) boff))
          (decl ushort qg (deref-cast (device const ushort*) (+ bg (* 2 it))))
          (decl uint gb0 (bit-and (call uint qg) 255))
          (decl uint gb1 (shr (call uint qg) 8))
          (decl uint gb2 (call uint (ref bg (+ 16 it))))
          (decl uint gb3 (call uint (ref bg (+ 24 (bit-and it 1)))))
          (set! (ref dg r)  (call float (deref-cast (device const half*) (+ bg 26))))
          (set! (ref gp0 r) (ref lut4 gb0)) (set! (ref gp1 r) (ref lut4 gb1))
          (set! (ref gp2 r) (ref lut4 gb2))
          (set! (ref gp3 r) (call half4 (ref lut1 gb0) (ref lut1 gb1) (ref lut1 gb2) (ref (ref lut4 gb3) trit_k)))
          (decl (device const uchar*) bu (+ Wu (* (call ulong rr) row_bytes) boff))
          (decl ushort qu (deref-cast (device const ushort*) (+ bu (* 2 it))))
          (decl uint ub0 (bit-and (call uint qu) 255))
          (decl uint ub1 (shr (call uint qu) 8))
          (decl uint ub2 (call uint (ref bu (+ 16 it))))
          (decl uint ub3 (call uint (ref bu (+ 24 (bit-and it 1)))))
          (set! (ref du r)  (call float (deref-cast (device const half*) (+ bu 26))))
          (set! (ref up0 r) (ref lut4 ub0)) (set! (ref up1 r) (ref lut4 ub1))
          (set! (ref up2 r) (ref lut4 ub2))
          (set! (ref up3 r) (call half4 (ref lut1 ub0) (ref lut1 ub1) (ref lut1 ub2) (ref (ref lut4 ub3) trit_k))))
        (unroll-for b ,bm
          (when (< b bn)
            (decl half4 y0a) (decl half4 y1a) (decl half4 y2a) (decl half4 yrem)
            (call-stmt ,load-fn (+ Ah (* (call ulong (+ b0 b)) (call ulong (field p K))) (* (call ulong ib) (ul 128)))
                       it y0a y1a y2a yrem)
            (unroll-for r ,nr
              (decl half4 accg (* (ref gp0 r) y0a))
              (set! accg (fma (ref gp1 r) y1a accg)) (set! accg (fma (ref gp2 r) y2a accg)) (set! accg (fma (ref gp3 r) yrem accg))
              (+= (ref ag (+ (* r (u ,bm)) b))
                  (* (ref dg r) (call float (+ (+ (field accg x) (field accg y)) (+ (field accg z) (field accg w))))))
              (decl half4 accu (* (ref up0 r) y0a))
              (set! accu (fma (ref up1 r) y1a accu)) (set! accu (fma (ref up2 r) y2a accu)) (set! accu (fma (ref up3 r) yrem accu))
              (+= (ref au (+ (* r (u ,bm)) b))
                  (* (ref du r) (call float (+ (+ (field accu x) (field accu y)) (+ (field accu z) (field accu w)))))))))))))

(def (emit-ptq1-simd-bm-swiglu-epilogue-cst (bm : :fixnum) (nr : :fixnum)) => :list
  (gpu-dsl-stmts #f
    (unroll-for b ,bm
      (unroll-for r ,nr
        (decl float tg (call simd_sum (ref ag (+ (* r (u ,bm)) b))))
        (decl float tu (call simd_sum (ref au (+ (* r (u ,bm)) b))))
        (when (and (== lane 0) (< b bn) (< (+ r0 r) (field p N)))
          (decl ulong co (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong (+ r0 r))))
          (when has_ub (set! tu (+ tu (ref UpBias co))))
          (set! (ref C co) (* (/ tg (+ 1.0 (call exp (neg tg)))) tu)))))))

;;; =========================================================================
;;; 3. Direct-A 64x32 AMX SwiGLU & 64x64 AMX GEMM Pipeline Stages
;;; =========================================================================

(def (emit-ptq1-amx-64x32-swiglu-sram-cst) => :list
  (gpu-dsl-stmts #f (tg-array2 half sBg 32 136) (tg-array2 half sBu 32 136)))

(def (emit-ptq1-amx-64x32-swiglu-prologue-cst) => :list
  (append
    (gpu-dsl-stmts #f
      (const-decl uint bm (* (field tgid y) 64))
      (const-decl uint bn (* (field tgid x) 32))
      (when (or (>= bm (field p B)) (>= bn (field p N))) (return))
      (const-decl uint nb (field p nb))
      (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
      (const-decl uint sg_m (* (shr sgid 1) 32))
      (const-decl uint sg_n (* (bit-and sgid 1) 16))
      (const-decl uint lr (shr tid 2))
      (const-decl uint wt (bit-and tid 3))
      (const-decl uint gr (+ bn lr))
      (const-decl bool valid_r (< gr (field p N)))
      (decl (device const uchar*) wgr (+ Wg (* (call ulong (call min gr (- (field p N) 1))) row_bytes)))
      (decl (device const uchar*) wur (+ Wu (* (call ulong (call min gr (- (field p N) 1))) row_bytes))))
    (apply append
      (map (lambda (i)
             (gpu-dsl-stmts #f
               (decl simdgroup_float8x8 ,(%pf-sym "ag" i 0) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ,(%pf-sym "ag" i 1) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ,(%pf-sym "au" i 0) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ,(%pf-sym "au" i 1) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
           '(0 1 2 3)))))

(def (emit-ptq1-amx-64x32-swiglu-kloop-cst) => :list
  (let ((loads (apply append
                 (map (lambda (i)
                        (gpu-dsl-stmts #f
                          (decl simdgroup_half8x8 ,(%pf-sym "ma" i 0))
                          (call-stmt simdgroup_load ,(%pf-id "ma" i 0)
                                     (+ Ah (* (call ulong (+ bm sg_m (u ,(fx* i 8)))) (call ulong (field p K))) (call ulong (+ k_base kk)))
                                     (call ulong (field p K)))))
                      '(0 1 2 3))))
        (mmas  (apply append
                 (map (lambda (i)
                        (gpu-dsl-stmts #f
                          (call-stmt simdgroup_multiply_accumulate ,(%pf-id "ag" i 0) ,(%pf-id "ma" i 0) mbg0 ,(%pf-id "ag" i 0))
                          (call-stmt simdgroup_multiply_accumulate ,(%pf-id "ag" i 1) ,(%pf-id "ma" i 0) mbg1 ,(%pf-id "ag" i 1))
                          (call-stmt simdgroup_multiply_accumulate ,(%pf-id "au" i 0) ,(%pf-id "ma" i 0) mbu0 ,(%pf-id "au" i 0))
                          (call-stmt simdgroup_multiply_accumulate ,(%pf-id "au" i 1) ,(%pf-id "ma" i 0) mbu1 ,(%pf-id "au" i 1))))
                      '(0 1 2 3)))))
    (gpu-dsl-stmts #f
      (for (decl uint ib 0) (< ib nb) (++ ib)
        (if valid_r
          ((call-stmt x3_ptq1_unpack_row_tglut_4w (+ wgr (* (call ulong ib) (ul 28))) (addr (ref2 sBg lr 0)) wt lut4 lut1)
           (call-stmt x3_ptq1_unpack_row_tglut_4w (+ wur (* (call ulong ib) (ul 28))) (addr (ref2 sBu lr 0)) wt lut4 lut1))
          ((for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c)
             (set! (ref2 sBg lr c) (half 0.0)) (set! (ref2 sBu lr c) (half 0.0)))))
        (tg-barrier)
        (const-decl uint k_base (shl ib 7))
        (pragma-unroll)
        (for (decl uint kk 0) (< kk 128) (+= kk 8)
          ,@loads
          (decl simdgroup_half8x8 mbg0) (decl simdgroup_half8x8 mbg1)
          (decl simdgroup_half8x8 mbu0) (decl simdgroup_half8x8 mbu1)
          (call-stmt simdgroup_load mbg0 (addr (ref2 sBg (+ sg_n 0) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true)
          (call-stmt simdgroup_load mbg1 (addr (ref2 sBg (+ sg_n 8) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true)
          (call-stmt simdgroup_load mbu0 (addr (ref2 sBu (+ sg_n 0) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true)
          (call-stmt simdgroup_load mbu1 (addr (ref2 sBu (+ sg_n 8) kk)) (ul 136) (call ulong2 (int 0) (int 0)) true)
          ,@mmas)
        (tg-barrier)))))

(def (emit-ptq1-amx-64x32-swiglu-epilogue-cst) => :list
  (let ((stores (apply append
                  (map (lambda (i)
                         (gpu-dsl-stmts #f
                           (call-stmt simdgroup_store ,(%pf-id "ag" i 0) (+ outG (u ,(fx* i 256)) sg_n) (ul 32))
                           (call-stmt simdgroup_store ,(%pf-id "ag" i 1) (+ outG (u ,(fx* i 256)) (+ sg_n 8)) (ul 32))
                           (call-stmt simdgroup_store ,(%pf-id "au" i 0) (+ outU (u ,(fx* i 256)) sg_n) (ul 32))
                           (call-stmt simdgroup_store ,(%pf-id "au" i 1) (+ outU (u ,(fx* i 256)) (+ sg_n 8)) (ul 32))))
                       '(0 1 2 3)))))
    (gpu-dsl-stmts #f
      (decl (threadgroup float*) outG (cast (threadgroup float*) (addr (ref2 sBg 0 0))))
      (decl (threadgroup float*) outU (cast (threadgroup float*) (addr (ref2 sBu 0 0))))
      (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
      (for (decl uint half_m 0) (< half_m 2) (++ half_m)
        (when (== (shr sgid 1) half_m) ,@stores)
        (tg-barrier)
        (for (decl uint idx tid) (< idx 1024) (+= idx 128)
          (decl uint lm (shr idx 5)) (decl uint ln (bit-and idx 31))
          (decl uint gm (+ bm (* half_m 32) lm)) (decl uint gn (+ bn ln))
          (when (and (< gm (field p B)) (< gn (field p N)))
            (decl ulong co (+ (* (call ulong gm) (call ulong (field p N))) (call ulong gn)))
            (decl float gv (ref outG idx))
            (decl float uv (ref outU idx))
            (when has_ub (set! uv (+ uv (ref UpBias co))))
            (set! (ref C co) (* (/ gv (+ 1.0 (call exp (neg gv)))) uv))))
        (tg-barrier)))))

(def (emit-ptq1-amx-64x64-gemm-sram-cst) => :list
  (gpu-dsl-stmts #f (tg-array2 half sW 64 136)))

(def (emit-ptq1-amx-64x64-gemm-prologue-cst) => :list
  (append
    (gpu-dsl-stmts #f
      (const-decl uint b0 (* (field tgid y) 64))
      (const-decl uint n0 (* (field tgid x) 64))
      (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
      (const-decl uint nb (field p nb))
      (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
      (const-decl uint sg_m (shr sgid 1))
      (const-decl uint sg_n (bit-and sgid 1))
      (const-decl uint wn (shr tid 2))
      (const-decl uint wt (bit-and tid 3))
      (decl (device const uchar*) wr (+ W (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
      (decl (device const half*) A0 (+ Ah (* (call ulong (+ b0 (* sg_m 16) 0)) (call ulong (field p K)))))
      (decl (device const half*) A1 (+ Ah (* (call ulong (+ b0 (* sg_m 16) 8)) (call ulong (field p K))))))
    (apply append
      (map (lambda (ni)
             (gpu-dsl-stmts #f
               (decl simdgroup_float8x8 ,(%pf-sym "acc" 0 ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ,(%pf-sym "acc" 1 ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
           '(0 1 2 3)))))

(def (emit-ptq1-amx-64x64-gemm-kloop-cst) => :list
  (let ((mmas (apply append
                (map (lambda (ni)
                       (gpu-dsl-stmts #f
                         (decl simdgroup_half8x8 ,(%pf-sym "wm" 0 ni))
                         (call-stmt simdgroup_load ,(%pf-id "wm" 0 ni)
                                    (addr (ref2 sW (+ (* sg_n 32) (u ,(fx* ni 8))) kk))
                                    (ul 136) (call ulong2 (int 0) (int 0)) true)
                         (call-stmt simdgroup_multiply_accumulate ,(%pf-id "acc" 0 ni) a0h ,(%pf-id "wm" 0 ni) ,(%pf-id "acc" 0 ni))
                         (call-stmt simdgroup_multiply_accumulate ,(%pf-id "acc" 1 ni) a1h ,(%pf-id "wm" 0 ni) ,(%pf-id "acc" 1 ni))))
                     '(0 1 2 3)))))
    (gpu-dsl-stmts #f
      (for (decl uint ib 0) (< ib nb) (++ ib)
        (decl uint k0 (shl ib 7))
        (if (< (+ n0 wn) (field p N))
          ((call-stmt x3_ptq1_unpack_row_tglut_4w (+ wr (* (call ulong ib) (ul 28))) (addr (ref2 sW wn 0)) wt lut4 lut1))
          ((for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c) (set! (ref2 sW wn c) (half 0.0)))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk 0) (< kk 128) (+= kk 8)
          (decl simdgroup_half8x8 a0h) (decl simdgroup_half8x8 a1h)
          (call-stmt simdgroup_load a0h (+ A0 (call ulong (+ k0 kk))) (call ulong (field p K)))
          (call-stmt simdgroup_load a1h (+ A1 (call ulong (+ k0 kk))) (call ulong (field p K)))
          ,@mmas)
        (tg-barrier)))))

(def (emit-ptq1-amx-64x64-gemm-epilogue-cst) => :list
  (let ((fast-st (apply append
                   (map (lambda (ni)
                          (gpu-dsl-stmts #f
                            (call-stmt simdgroup_store ,(%pf-id "acc" 0 ni)
                                       (+ C (* (call ulong (+ b0 (* sg_m 16) 0)) (call ulong (field p N)))
                                            (call ulong (+ n0 (* sg_n 32) (u ,(fx* ni 8)))))
                                       (call ulong (field p N)))
                            (call-stmt simdgroup_store ,(%pf-id "acc" 1 ni)
                                       (+ C (* (call ulong (+ b0 (* sg_m 16) 8)) (call ulong (field p N)))
                                            (call ulong (+ n0 (* sg_n 32) (u ,(fx* ni 8)))))
                                       (call ulong (field p N)))))
                        '(0 1 2 3))))
        (tail-st (apply append
                   (map (lambda (ni)
                          (gpu-dsl-stmts #f
                            (call-stmt simdgroup_store ,(%pf-id "acc" 0 ni)
                                       (+ sOut (* (+ (* sg_m 16) 0) 64) (+ (* sg_n 32) (u ,(fx* ni 8)))) (ul 64))
                            (call-stmt simdgroup_store ,(%pf-id "acc" 1 ni)
                                       (+ sOut (* (+ (* sg_m 16) 8) 64) (+ (* sg_n 32) (u ,(fx* ni 8)))) (ul 64))))
                        '(0 1 2 3)))))
    (gpu-dsl-stmts #f
      (if (and (<= (+ b0 64) (field p B)) (<= (+ n0 64) (field p N)))
        (,@fast-st)
        ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
         ,@tail-st
         (tg-barrier)
         (for (decl uint idx tid) (< idx 4096) (+= idx 256)
           (decl uint r (shr idx 6)) (decl uint c (bit-and idx 63))
           (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
             (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c)))) (ref sOut idx)))))))))

;;; =========================================================================
;;; 4. Thin POO-lowered AOT Entrypoints (Same Atomic Stages as MOP Pipeline)
;;; =========================================================================

(def (%pf-finalize op fn-name k-dim includes helpers params body)
  (%pf-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name k-dim
      (gpu-dsl-unit msl #f ,@includes ,@helpers (kernel ,fn-name ,params ,@body))
      #f)))

(def (stage-msl-ptq1-fast-gemm-bm (bm : :fixnum) (nr : :fixnum) (use-h2? : :boolean) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((tag (string-append "bm" (number->string bm) "_tglut_4sg_nr" (number->string nr)))
         (op  (string-append "ptq1_gemm_bm" (number->string bm) "_tglut_nr" (number->string nr)))
         (fn  (string-append "kont_ast_ptq1_gemm_" tag "_k" (number->string k-dim))))
    (%pf-finalize op fn k-dim
      (gpu-dsl-stmts #f (include <metal_stdlib>) (using metal))
      (list +ptq1-x3-params-struct-cst+ (car +ptq1-tglut-helpers-cst+) (emit-ptq1-load-yb-helper-cst use-h2?))
      '(((device const half*) Ah (buffer 0)) ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2)) ((constant Ptq1X3Params&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup) (uint lane thread_index_in_simdgroup))
      (append (emit-ptq1-tglut-sram-cst) (emit-ptq1-tglut-init-prologue-cst 128)
              (emit-ptq1-simd-bm-prologue-cst bm nr)
              (emit-ptq1-simd-bm-gemm-kloop-cst bm nr use-h2?)
              (emit-ptq1-simd-bm-gemm-epilogue-cst bm nr)))))

(def (stage-msl-ptq1-fast-swiglu-bm (bm : :fixnum) (nr : :fixnum) (use-h2? : :boolean) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((tag (string-append "bm" (number->string bm) "_tglut_4sg_nr" (number->string nr)))
         (op  (string-append "ptq1_swiglu_bm" (number->string bm) "_tglut_nr" (number->string nr)))
         (fn  (string-append "kont_ast_ptq1_fused_swiglu_" tag "_k" (number->string k-dim))))
    (%pf-finalize op fn k-dim
      (gpu-dsl-stmts #f (include <metal_stdlib>) (using metal))
      (list +ptq1-x3-params-struct-cst+ (car +ptq1-tglut-helpers-cst+) (emit-ptq1-load-yb-helper-cst use-h2?))
      '(((device const half*) Ah (buffer 0)) ((device const uchar*) Wg (buffer 1))
        ((device const uchar*) Wu (buffer 2)) ((device float*) C (buffer 3))
        ((constant Ptq1X3Params&) p (buffer 4)) ((device const float*) UpBias (buffer 5))
        (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup) (uint lane thread_index_in_simdgroup))
      (append (emit-ptq1-tglut-sram-cst) (emit-ptq1-tglut-init-prologue-cst 128)
              (emit-ptq1-simd-bm-prologue-cst bm nr)
              (emit-ptq1-simd-bm-swiglu-kloop-cst bm nr use-h2?)
              (emit-ptq1-simd-bm-swiglu-epilogue-cst bm nr)))))

(def (stage-msl-ptq1-amx-64x32-swiglu (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pf-finalize "ptq1_amx_swiglu_64x32"
    (string-append "kont_ast_ptq1_amx_fused_swiglu_64x32_tglut_dirA_k" (number->string k-dim)) k-dim
    (gpu-dsl-stmts #f (include <metal_stdlib>) (include <metal_simdgroup_matrix>) (using metal))
    (cons +ptq1-x3-params-struct-cst+ +ptq1-tglut-helpers-cst+)
    '(((device const half*) Ah (buffer 0)) ((device const uchar*) Wg (buffer 1))
      ((device const uchar*) Wu (buffer 2)) ((device float*) C (buffer 3))
      ((constant Ptq1X3Params&) p (buffer 4)) ((device const float*) UpBias (buffer 5))
      (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup))
    (append (emit-ptq1-tglut-sram-cst) (emit-ptq1-amx-64x32-swiglu-sram-cst)
            (emit-ptq1-tglut-init-prologue-cst 128) (emit-ptq1-amx-64x32-swiglu-prologue-cst)
            (emit-ptq1-amx-64x32-swiglu-kloop-cst) (emit-ptq1-amx-64x32-swiglu-epilogue-cst))))

(def (stage-msl-ptq1-amx-64x64-gemm (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pf-finalize "ptq1_amx_gemm_64x64"
    (string-append "kont_ast_ptq1_amx_64x64_tglut_dirA_k" (number->string k-dim)) k-dim
    (gpu-dsl-stmts #f (include <metal_stdlib>) (include <metal_simdgroup_matrix>) (using metal))
    (cons +ptq1-x3-params-struct-cst+ +ptq1-tglut-helpers-cst+)
    '(((device const half*) Ah (buffer 0)) ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2)) ((constant Ptq1X3Params&) p (buffer 3))
      (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup))
    (append (emit-ptq1-tglut-sram-cst) (emit-ptq1-amx-64x64-gemm-sram-cst)
            (emit-ptq1-tglut-init-prologue-cst 256) (emit-ptq1-amx-64x64-gemm-prologue-cst)
            (emit-ptq1-amx-64x64-gemm-kloop-cst) (emit-ptq1-amx-64x64-gemm-epilogue-cst))))
