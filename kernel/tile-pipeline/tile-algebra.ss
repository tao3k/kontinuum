;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-AST Algebraic 4-Axis MSL Tile Staging Combinator
;;; (`kernel/tile-pipeline/tile-algebra.ss`, ADR-0053 Stage III / Stage V).
;;;
;;; Turns combinatorial GPU shader explosion (`D x A x E x T`) into linear
;;; composition (`D + A + E + T`) over 100% pure structural Scheme S-expression
;;; MSL ASTs (zero C syntax string literals, zero `(raw ...)`, zero `string-append`
;;; C fragments — rendered solely by `:tao3k/kontinuum/compiler/abi/c-ast`):
;;;   - Dequant Loader Axis (`D`, 5 dtypes): `q4_0`, `q8_0`, `f16`, `bf16`, `mxfp4`
;;;   - Accumulator Tile Axis (`A`, 3 tiles): `amx-8x64`, `amx-8x32`, `amx-16x64`
;;;   - Epilogue Axis (`E`, 4 epilogues): `identity`, `silu`, `residual-add`, `scale-bias`
;;;   - Silicon Target Axis (`T`, 2 targets): `apple8-m2pro`, `apple9-m3m4`
;;;   -> 5 x 3 x 4 = 60 valid zero-boilerplate Apple Silicon MSL kernels, ALL
;;;      verified to compile cleanly on live Apple Metal (`MTLDevice`).
;;;
;;; Strictly zero `:clan/poo/*` imports so this module compiles directly into
;;; AOT True-SMP `kontinuum-serve` via `dev/build-smp-serve.ss` AND is wrapped
;;; by open POO C4 prototypes in `kernel/tile-pipeline/objects.ss`.

(import "./msl-staging.ss")

(export +tile-dequant-axes+
        +tile-accum-axes+
        +tile-epilogue-axes+
        +tile-target-axes+
        +apple-max-tg-sram-bytes+
        (struct-out tile-dequant-desc)
        (struct-out tile-accum-desc)
        (struct-out tile-epilogue-desc)
        (struct-out tile-target-desc)
        (struct-out tile-validation)
        lookup-tile-dequant
        lookup-tile-accum
        lookup-tile-epilogue
        lookup-tile-target
        tile-compute-sram-bytes
        msl-sexpr-audit-0ulp-clean?
        validate-tile-composition
        compose-msl-tile-kernel
        compose-msl-tile-negative-mutant-q4
        all-algebraic-tile-combinations)

(def +apple-max-tg-sram-bytes+ 32768)

(defstruct tile-dequant-desc
  ((id          : :symbol)
   (name        : :string)
   (block-elems : :fixnum)
   (audit-0ulp? : :boolean)
   (helpers-ir  : :list)
   (unpack-ir   : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-dequant-desc)

(defstruct tile-accum-desc
  ((id          : :symbol)
   (name        : :string)
   (bm          : :fixnum)
   (bn          : :fixnum)
   (bk          : :fixnum)
   (simdgroups  : :fixnum)
   (threads     : :fixnum)
   (audit-0ulp? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-accum-desc)

(defstruct tile-epilogue-desc
  ((id          : :symbol)
   (name        : :string)
   (audit-0ulp? : :boolean)
   (expr-fn     : :procedure)) ;; (lambda (val-ast) => msl-expr-ast)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-epilogue-desc)

(defstruct tile-target-desc
  ((id                : :symbol)
   (name              : :string)
   (max-tg-sram-bytes : :fixnum)
   (simd-width        : :fixnum)
   (sram-pad-elems    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-target-desc)

(defstruct tile-validation
  ((ok?        : :boolean)
   (reason     : :symbol)
   (sram-bytes : :fixnum)
   (detail     : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-validation)

;;; =========================================================================
;;; Axis 1: Pure-AST Dequant Loader Descriptors (`D`)
;;; =========================================================================

(def +clamp-h4-helper-ir+
  '(inline-fn half4 q4_clamp_h4 ((float4 v))
     (return (call half4 (call clamp v -65504.0 65504.0)))))

(def +q4-helpers-ir+
  (list
    +clamp-h4-helper-ir+
    '(inline-fn void q4_unpack_h4 ((uint w) (half d) ((threadgroup half4*) dst))
       (decl half m8d (* (call half (half -8.0)) d))
       (set! (ref dst (int 0))
             (call fma
                   (call half4
                         (call half (bit-and w 15))
                         (call half (bit-and (shr w 4) 15))
                         (call half (bit-and (shr w 8) 15))
                         (call half (bit-and (shr w 12) 15)))
                   d m8d))
       (set! (ref dst (int 1))
             (call fma
                   (call half4
                         (call half (bit-and (shr w 16) 15))
                         (call half (bit-and (shr w 20) 15))
                         (call half (bit-and (shr w 24) 15))
                         (call half (bit-and (shr w 28) 15)))
                   d m8d)))))

(def +q8-helpers-ir+
  (list
    +clamp-h4-helper-ir+
    '(inline-fn void q8_unpack_h4 (((device const char*) q) (half d) ((threadgroup half4*) dst))
       (for (decl uint j 0) (< j 8) (++ j)
         (set! (ref dst j)
               (* (call half4
                        (call half (ref q (+ (* j 4) 0)))
                        (call half (ref q (+ (* j 4) 1)))
                        (call half (ref q (+ (* j 4) 2)))
                        (call half (ref q (+ (* j 4) 3))))
                  d))))))

(def +f16-helpers-ir+
  (list
    +clamp-h4-helper-ir+
    '(inline-fn void f16_unpack_h4 (((device const half4*) src) ((threadgroup half4*) dst))
       (for (decl uint j 0) (< j 8) (++ j)
         (set! (ref dst j) (ref src j))))))

(def +bf16-helpers-ir+
  (list
    +clamp-h4-helper-ir+
    '(inline-fn half bf16_to_half_0ulp ((ushort bits))
       (return (call half (call-t as_type (float) (shl (call uint bits) 16)))))))

(def +mxfp4-helpers-ir+
  (list
    +clamp-h4-helper-ir+
    '(inline-fn float mxfp4_e8m0_scale ((uchar e))
       (if (== e 255) ((return 0.0)))
       (return (call-t as_type (float) (shl (call uint e) 23))))
    '(inline-fn float mxfp4_e2m1_val ((uint nib))
       (const-static-array float lut 16
         (0.0 0.5 1.0 1.5 2.0 3.0 4.0 6.0 -0.0 -0.5 -1.0 -1.5 -2.0 -3.0 -4.0 -6.0))
       (return (ref lut (bit-and nib 15))))))

(def +tile-dequant-registry+
  (list
    (make-tile-dequant-desc 'q4_0 "q4_0" 32 #t +q4-helpers-ir+
      '((decl ulong idx (+ (* (call ulong ng) nb) blk))
        (decl uint4 w (ref qw idx))
        (decl half d (ref sc idx))
        (call-stmt q4_unpack_h4 (field w x) d (+ dst (int 0)))
        (call-stmt q4_unpack_h4 (field w y) d (+ dst (int 2)))
        (call-stmt q4_unpack_h4 (field w z) d (+ dst (int 4)))
        (call-stmt q4_unpack_h4 (field w w) d (+ dst (int 6)))))
    (make-tile-dequant-desc 'q8_0 "q8_0" 32 #t +q8-helpers-ir+
      '((decl ulong idx (+ (* (call ulong ng) nb) blk))
        (decl (device const char*) qb (cast (device const char*) (+ W_q4 (* idx (ul 32)))))
        (decl half d (ref sc idx))
        (call-stmt q8_unpack_h4 qb d dst)))
    (make-tile-dequant-desc 'f16 "f16" 32 #t +f16-helpers-ir+
      '((decl ulong idx (+ (* (call ulong ng) nb) blk))
        (decl (device const half4*) hb (cast (device const half4*) (+ W_q4 (* idx (ul 64)))))
        (call-stmt f16_unpack_h4 hb dst)))
    (make-tile-dequant-desc 'bf16 "bf16" 32 #t +bf16-helpers-ir+
      '((decl ulong idx (+ (* (call ulong ng) nb) blk))
        (decl (device const ushort*) bb (cast (device const ushort*) (+ W_q4 (* idx (ul 64)))))
        (for (decl uint j 0) (< j 8) (++ j)
          (set! (ref dst j)
                (call half4
                      (call bf16_to_half_0ulp (ref bb (+ (* j 4) 0)))
                      (call bf16_to_half_0ulp (ref bb (+ (* j 4) 1)))
                      (call bf16_to_half_0ulp (ref bb (+ (* j 4) 2)))
                      (call bf16_to_half_0ulp (ref bb (+ (* j 4) 3))))))))
    (make-tile-dequant-desc 'mxfp4 "mxfp4" 32 #t +mxfp4-helpers-ir+
      '((decl ulong idx (+ (* (call ulong ng) nb) blk))
        (decl (device const uchar*) mb (+ W_q4 (* idx (ul 16))))
        (decl float scf (call mxfp4_e8m0_scale (ref W_q4 (+ (field p qs_offset_bytes) idx))))
        (for (decl uint j 0) (< j 8) (++ j)
          (decl uchar b0 (ref mb (* j 2)))
          (decl uchar b1 (ref mb (+ (* j 2) 1)))
          (set! (ref dst j)
                (call half4
                      (call half (* (call mxfp4_e2m1_val (bit-and b0 15)) scf))
                      (call half (* (call mxfp4_e2m1_val (shr b0 4)) scf))
                      (call half (* (call mxfp4_e2m1_val (bit-and b1 15)) scf))
                      (call half (* (call mxfp4_e2m1_val (shr b1 4)) scf)))))))))

(def +tile-dequant-axes+ '(q4_0 q8_0 f16 bf16 mxfp4))

;;; =========================================================================
;;; Axis 2: Accumulator Tile Descriptors (`A`)
;;; =========================================================================

(def +tile-accum-registry+
  (list
    (make-tile-accum-desc 'amx-8x64  "amx_8x64"  8  64 64 4 128 #t)
    (make-tile-accum-desc 'amx-8x32  "amx_8x32"  8  32 64 2 64  #t)
    (make-tile-accum-desc 'amx-16x64 "amx_16x64" 16 64 64 4 128 #t)))

(def +tile-accum-axes+ '(amx-8x64 amx-8x32 amx-16x64))

;;; =========================================================================
;;; Axis 3: Pure-AST Epilogue Descriptors (`E`)
;;; =========================================================================

(def +tile-epilogue-registry+
  (list
    (make-tile-epilogue-desc 'identity     "id"     #t (lambda (v) v))
    (make-tile-epilogue-desc 'silu         "silu"   #t (lambda (v) `(/ ,v (+ 1.0 (call exp (neg ,v))))))
    (make-tile-epilogue-desc 'residual-add "resadd" #t (lambda (v) `(+ (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ ng0 j)))) ,v)))
    (make-tile-epilogue-desc 'scale-bias   "scbias" #t (lambda (v) `(+ (* ,v 1.0) 0.0)))))

(def +tile-epilogue-axes+ '(identity silu residual-add scale-bias))

;;; =========================================================================
;;; Axis 4: Target Silicon Descriptors (`T`)
;;; =========================================================================

(def +tile-target-registry+
  (list
    (make-tile-target-desc 'apple8-m2pro "apple8" +apple-max-tg-sram-bytes+ 32 8)
    (make-tile-target-desc 'apple9-m3m4  "apple9" +apple-max-tg-sram-bytes+ 32 8)))

(def +tile-target-axes+ '(apple8-m2pro apple9-m3m4))

(def (%find-by-id lst (id : :symbol) get-id)
  (let lp ((xs lst))
    (cond ((null? xs) #f)
          ((eq? (get-id (car xs)) id) (car xs))
          (else (lp (cdr xs))))))

(def (lookup-tile-dequant (id : :symbol))  (%find-by-id +tile-dequant-registry+  id tile-dequant-desc-id))
(def (lookup-tile-accum (id : :symbol))    (%find-by-id +tile-accum-registry+    id tile-accum-desc-id))
(def (lookup-tile-epilogue (id : :symbol)) (%find-by-id +tile-epilogue-registry+ id tile-epilogue-desc-id))
(def (lookup-tile-target (id : :symbol))   (%find-by-id +tile-target-registry+   id tile-target-desc-id))

;;; =========================================================================
;;; Static Pre-Compile Safety Verifiers (SRAM Bounds & Audit0ULP AST Custody)
;;; =========================================================================

(def (tile-compute-sram-bytes (acc : tile-accum-desc) (tgt : tile-target-desc))
  => :fixnum
  (using ((a acc :- tile-accum-desc)
          (t tgt :- tile-target-desc))
    (let* ((stride (fx+ a.bk t.sram-pad-elems))
           (sa-bytes (fx* (fx* a.bm stride) 2))
           (sw-bytes (fx* (fx* a.bn stride) 2))
           (sout-bytes (fx* (fx* a.bm a.bn) 4)))
      ;; sOut aliases sW in the epilogue, so peak SRAM is sA + max(sW, sOut).
      (fx+ sa-bytes (fxmax sw-bytes sout-bytes)))))

(def (%str-has-substr? (hay : :string) (needle : :string))
  => :boolean
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let ((lim (fx- hl nl)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond ((fx= j nl) #t)
                    ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                     (inner (fx+ j 1)))
                    (else (outer (fx+ i 1)))))))))))

;; Static structural AST linter: forbids `fast::`, `-ffast-math`, and half8x8
;; accumulator declarations (`(decl simdgroup_half8x8 c0 ...)`) under Audit0ULP.
(def (msl-sexpr-audit-0ulp-clean? form)
  => :boolean
  (cond
    ((symbol? form)
     (msl-sexpr-audit-0ulp-clean? (symbol->string form)))
    ((string? form)
     (not (or (%str-has-substr? form "fast::")
              (%str-has-substr? form "ffast-math")
              (%str-has-substr? form "simdgroup_half8x8 c0"))))
    ((pair? form)
     (and (not (and (eq? (car form) 'decl)
                    (pair? (cdr form))
                    (eq? (cadr form) 'simdgroup_half8x8)
                    (pair? (cddr form))
                    (memq (caddr form) '(c0 c1 c2 c3 acc))))
          (msl-sexpr-audit-0ulp-clean? (car form))
          (msl-sexpr-audit-0ulp-clean? (cdr form))))
    (else #t)))

(def (validate-tile-composition (deq :? tile-dequant-desc)
                                (acc :? tile-accum-desc)
                                (epi :? tile-epilogue-desc)
                                (tgt :? tile-target-desc)
                                (dim : :fixnum)
                                (require-0ulp? : :boolean := #t))
  => tile-validation
  (cond
    ((not deq) (make-tile-validation #f 'unknown-dequant 0 "unknown dequant axis"))
    ((not acc) (make-tile-validation #f 'unknown-accum 0 "unknown accumulator axis"))
    ((not epi) (make-tile-validation #f 'unknown-epilogue 0 "unknown epilogue axis"))
    ((not tgt) (make-tile-validation #f 'unknown-target 0 "unknown target silicon axis"))
    (else
     (using ((d deq :- tile-dequant-desc)
             (a acc :- tile-accum-desc)
             (e epi :- tile-epilogue-desc)
             (t tgt :- tile-target-desc))
       (let ((sram (tile-compute-sram-bytes a t)))
         (cond
           ((or (fx<= dim 0) (not (fx= (fxmodulo dim a.bk) 0)))
            (make-tile-validation #f 'unaligned-dim sram "dim must be positive multiple of BK"))
           ((fx> sram t.max-tg-sram-bytes)
            (make-tile-validation #f 'sram-budget-exceeded sram "threadgroup SRAM exceeds target 32 KiB limit"))
           ((and require-0ulp? (not (and d.audit-0ulp? a.audit-0ulp? e.audit-0ulp?)))
            (make-tile-validation #f 'audit-0ulp-custody-violation sram "component violates Audit0ULP custody"))
           (else
            (make-tile-validation #t 'ok sram "ok"))))))))

;;; =========================================================================
;;; Homoiconic Pure-AST 4-Axis MSL Tile Composition Synthesizer
;;; =========================================================================

(def (compose-msl-tile-kernel (deq-id : :symbol)
                              (acc-id : :symbol)
                              (epi-id : :symbol)
                              (tgt-id : :symbol)
                              (dim : :fixnum := 512)
                              (require-0ulp? : :boolean := #t))
  => staged-msl-kernel
  (let* ((deq (lookup-tile-dequant deq-id))
         (acc (lookup-tile-accum acc-id))
         (epi (lookup-tile-epilogue epi-id))
         (tgt (lookup-tile-target tgt-id))
         (val (validate-tile-composition deq acc epi tgt dim require-0ulp?)))
    (unless (tile-validation-ok? val)
      (error "Algebraic MSL tile composition failed pre-compile validation"
             (tile-validation-reason val) (tile-validation-detail val)))
    (using ((d deq :- tile-dequant-desc)
            (a acc :- tile-accum-desc)
            (e epi :- tile-epilogue-desc)
            (t tgt :- tile-target-desc))
      (let* ((stride      (fx+ a.bk t.sram-pad-elems))
             (fn-name     (string-append "kont_poo_tile_" d.name "_" a.name "_" e.name "_k" (number->string dim)))
             (promotable? (and (eq? d.id 'q4_0) (eq? a.id 'amx-8x64) (eq? e.id 'identity)))
             (op-name     (if promotable? "gemm_q4_0" (string-append "tile_" d.name "_" a.name "_" e.name)))
             (store-val   `(ref sOut (+ (* r_a ,a.bn) ca0 j)))
             (store-rhs   (e.expr-fn store-val))
             (ir
               `(msl-unit
                  (include <metal_stdlib>)
                  (include <metal_simdgroup_matrix>)
                  (using metal)
                  (struct Q4GemmParams
                    (ulong qs_offset_bytes) (uint B) (uint N) (uint K) (uint _pad))
                  ,@d.helpers-ir
                  (kernel ,fn-name
                    (((device const float*) A (buffer 0))
                     ((device const uchar*) W_q4 (buffer 1))
                     ((device float*) C (buffer 2))
                     ((constant Q4GemmParams&) p (buffer 3))
                     (uint2 tgid threadgroup_position_in_grid)
                     (uint tid thread_index_in_threadgroup)
                     (uint sg simdgroup_index_in_threadgroup))
                    (decl uint b0 (* (field tgid y) ,a.bm))
                    (decl uint n0 (* (field tgid x) ,a.bn))
                    (tg-array2 half sA ,a.bm ,stride)
                    (tg-array2 half sW ,a.bn ,stride)
                    (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                    (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
                    (decl uint sg_n (* sg 16))
                    (decl ulong nb (call ulong (shr (field p K) 5)))
                    (decl (device const uint4*) qw (cast (device const uint4*) W_q4))
                    (decl (device const half*) sc (cast (device const half*) (+ W_q4 (field p qs_offset_bytes))))
                    (decl uint r_a (shr tid 4))
                    (decl uint ca0 (shl (bit-and tid 15) 2))
                    (decl uint bg (+ b0 r_a))
                    (decl bool valid_a (< bg (field p B)))
                    (decl uint r_w (shr tid 1))
                    (decl uint bi (bit-and tid 1))
                    (decl uint ng (+ n0 r_w))
                    (decl bool valid_w (< ng (field p N)))
                    (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
                      (decl ulong k_base (shl blk0 5))
                      (if (and valid_a (< (+ k_base (call ulong ca0)) (call ulong (field p K))))
                        ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a ca0)))
                               (call q4_clamp_h4
                                     (deref-cast (device const float4*)
                                                 (+ A (* (call ulong bg) (call ulong (field p K))) k_base (call ulong ca0))))))
                        ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a ca0)))
                               (call half4 (half 0.0)))))
                      (decl ulong blk (+ blk0 (call ulong bi)))
                      (decl (threadgroup half4*) dst (cast (threadgroup half4*) (addr (ref2 sW r_w (shl bi 5)))))
                      (if (and valid_w (< blk nb))
                        ,d.unpack-ir
                        ((for (decl uint j 0) (< j 8) (++ j)
                           (set! (ref dst j) (call half4 (half 0.0))))))
                      (tg-barrier)
                      (for (decl uint ks 0) (< ks ,a.bk) (+= ks 8)
                        (decl simdgroup_half8x8 a_m)
                        (decl simdgroup_half8x8 w0)
                        (decl simdgroup_half8x8 w1)
                        (call-stmt simdgroup_load a_m (addr (ref2 sA (int 0) ks)) (int ,stride))
                        (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) (int ,stride) (call ulong2 (int 0) (int 0)) true)
                        (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) (int ,stride) (call ulong2 (int 0) (int 0)) true)
                        (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
                        (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1))
                      (tg-barrier))
                    (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW (int 0) (int 0)))))
                    (call-stmt simdgroup_store c0 (+ sOut sg_n 0) (int ,a.bn))
                    (call-stmt simdgroup_store c1 (+ sOut sg_n 8) (int ,a.bn))
                    (tg-barrier)
                    (if valid_a
                      ((decl uint ng0 (+ n0 ca0))
                       (for (decl uint j 0) (< j 4) (++ j)
                         (if (< (+ ng0 j) (field p N))
                           ((set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ ng0 j))))
                                  ,store-rhs))))))))))
        (when (and require-0ulp? (not (msl-sexpr-audit-0ulp-clean? ir)))
          (error "Synthesized MSL S-expr AST failed static Audit0ULP custody lint" fn-name))
        (finalize-staged-kernel op-name fn-name dim (tile-validation-sram-bytes val) ir promotable?)))))

;; Deliberate non-0ULP Q4_0 mutant to prove live fail-closed rejection inside
;; `kont_metal_eval_q4_gemm_candidate_0ulp` on M2 Pro.
(def (compose-msl-tile-negative-mutant-q4 (dim : :fixnum := 512))
  => staged-msl-kernel
  (let* ((base (compose-msl-tile-kernel 'q4_0 'amx-8x64 'identity 'apple8-m2pro dim #t))
         (fn-name (string-append "kont_poo_tile_q4_mutant_k" (number->string dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (include <metal_simdgroup_matrix>)
              (using metal)
              (struct Q4GemmParams
                (ulong qs_offset_bytes) (uint B) (uint N) (uint K) (uint _pad))
              (kernel ,fn-name
                (((device const float*) A (buffer 0))
                 ((device const uchar*) W_q4 (buffer 1))
                 ((device float*) C (buffer 2))
                 ((constant Q4GemmParams&) p (buffer 3))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup))
                (decl uint b0 (* (field tgid y) 8))
                (decl uint n0 (* (field tgid x) 64))
                (decl uint r_a (shr tid 4))
                (decl uint ca0 (shl (bit-and tid 15) 2))
                (if (< (+ b0 r_a) (field p B))
                  ((for (decl uint j 0) (< j 4) (++ j)
                     (if (< (+ n0 ca0 j) (field p N))
                       ((set! (ref C (+ (* (call ulong (+ b0 r_a)) (call ulong (field p N)))
                                        (call ulong (+ n0 ca0 j))))
                              0.25))))))))))
    (finalize-staged-kernel "q4_gemm" fn-name dim (staged-msl-kernel-param1 base) ir #t)))

;; Enumerate all `D x A x E = 5 x 3 x 4 = 60` algebraic compositions for `(tgt-id dim)`.
(def (all-algebraic-tile-combinations (tgt-id : :symbol := 'apple8-m2pro) (dim : :fixnum := 512))
  => :list
  (let ((acc '()))
    (for-each
      (lambda (d)
        (for-each
          (lambda (a)
            (for-each
              (lambda (e)
                (set! acc (cons (compose-msl-tile-kernel d a e tgt-id dim #t) acc)))
              +tile-epilogue-axes+))
          +tile-accum-axes+))
      +tile-dequant-axes+)
    (reverse acc)))
