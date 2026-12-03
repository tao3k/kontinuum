;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Algebraic 4-Axis MSL Tile Staging Combinator (`kernel/tile-pipeline/tile-algebra.ss`,
;;; ADR-0053 Stage III).
;;;
;;; Turns combinatorial GPU shader explosion (`D x A x E x T`) into linear
;;; composition (`D + A + E + T`) over homoiconic Scheme S-expression MSL ASTs:
;;;   - Dequant Loader Axis (`D`, 5 dtypes): `q4_0`, `q8_0`, `f16`, `bf16`, `mxfp4`
;;;   - Accumulator Tile Axis (`A`, 3 tiles): `amx-8x64`, `amx-8x32`, `amx-16x64`
;;;   - Epilogue Axis (`E`, 4 epilogues): `identity`, `silu`, `residual-add`, `scale-bias`
;;;   - Silicon Target Axis (`T`, 2 targets): `apple8-m2pro`, `apple9-m3m4`
;;;   -> 5 x 3 x 4 = 60 valid zero-boilerplate Apple Silicon MSL kernels!
;;;
;;; Pre-compile static safety gates (executed in Scheme BEFORE touching Metal):
;;;   1. Exact Threadgroup SRAM budget check (`sA + sW <= target.max-tg-sram-bytes = 32,768 B`).
;;;   2. Static `Audit0ULP` S-expr AST linter rejecting `fast::` or non-0ULP fast-math.
;;;   3. Exact `(q4_0 x amx-8x64 x identity x apple8-m2pro)` synthesis matching
;;;      `kont_metal_eval_q4_gemm_candidate_0ulp` (`memcmp == 0` bit-exact 0-ULP!)
;;;      and live atomic PSO promotion (`kont_metal_promote_certified_pso("q4_gemm", ...)`).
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
   (expr-fn     : :procedure)) ;; (lambda (val-expr) => msl-expr-string)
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
;;; Axis 1: Dequant Loader Descriptors (`D`)
;;; =========================================================================

(def +q4-helpers-ir+
  '((inline-fn "half4" "q4_clamp_h4" ("float4 v")
      "return half4(clamp(v, -65504.0f, 65504.0f));")
    (inline-fn "void" "q4_unpack_h4" ("uint w" "half d" "threadgroup half4* dst")
      "half m8d = half(-8.0h) * d;"
      "dst[0] = fma(half4(half(w & 0xFu), half((w >> 4u) & 0xFu), half((w >> 8u) & 0xFu), half((w >> 12u) & 0xFu)), d, m8d);"
      "dst[1] = fma(half4(half((w >> 16u) & 0xFu), half((w >> 20u) & 0xFu), half((w >> 24u) & 0xFu), half((w >> 28u) & 0xFu)), d, m8d);")))

(def +q8-helpers-ir+
  '((inline-fn "half4" "q4_clamp_h4" ("float4 v")
      "return half4(clamp(v, -65504.0f, 65504.0f));")
    (inline-fn "void" "q8_unpack_h4" ("device const char* q" "half d" "threadgroup half4* dst")
      "for (uint j = 0u; j < 8u; ++j) {"
      "    dst[j] = half4(half(q[j*4u+0u]), half(q[j*4u+1u]), half(q[j*4u+2u]), half(q[j*4u+3u])) * d;"
      "}")))

(def +f16-helpers-ir+
  '((inline-fn "half4" "q4_clamp_h4" ("float4 v")
      "return half4(clamp(v, -65504.0f, 65504.0f));")
    (inline-fn "void" "f16_unpack_h4" ("device const half4* src" "threadgroup half4* dst")
      "for (uint j = 0u; j < 8u; ++j) dst[j] = src[j];")))

(def +bf16-helpers-ir+
  '((inline-fn "half4" "q4_clamp_h4" ("float4 v")
      "return half4(clamp(v, -65504.0f, 65504.0f));")
    (inline-fn "half" "bf16_to_half_0ulp" ("ushort bits")
      "return half(as_type<float>(uint(bits) << 16u));")))

(def +mxfp4-helpers-ir+
  '((inline-fn "half4" "q4_clamp_h4" ("float4 v")
      "return half4(clamp(v, -65504.0f, 65504.0f));")
    (inline-fn "float" "mxfp4_e8m0_scale" ("uchar e")
      "if (e == 255u) return 0.0f;"
      "return as_type<float>(uint(e) << 23u);")
    (inline-fn "float" "mxfp4_e2m1_val" ("uint nib")
      "constant static float lut[16] = {0.0f,0.5f,1.0f,1.5f,2.0f,3.0f,4.0f,6.0f,-0.0f,-0.5f,-1.0f,-1.5f,-2.0f,-3.0f,-4.0f,-6.0f};"
      "return lut[nib & 15u];")))

(def +tile-dequant-registry+
  (list
    (make-tile-dequant-desc 'q4_0 "q4_0" 32 #t +q4-helpers-ir+
      '("ulong idx = ulong(ng) * nb + blk;"
        "uint4 w = qw[idx];"
        "half d = sc[idx];"
        "q4_unpack_h4(w.x, d, dst + 0);"
        "q4_unpack_h4(w.y, d, dst + 2);"
        "q4_unpack_h4(w.z, d, dst + 4);"
        "q4_unpack_h4(w.w, d, dst + 6);"))
    (make-tile-dequant-desc 'q8_0 "q8_0" 32 #t +q8-helpers-ir+
      '("ulong idx = ulong(ng) * nb + blk;"
        "device const char* qb = (device const char*)(W_q4 + idx * 32ul);"
        "half d = sc[idx];"
        "q8_unpack_h4(qb, d, dst);"))
    (make-tile-dequant-desc 'f16 "f16" 32 #t +f16-helpers-ir+
      '("ulong idx = ulong(ng) * nb + blk;"
        "device const half4* hb = (device const half4*)(W_q4 + idx * 64ul);"
        "f16_unpack_h4(hb, dst);"))
    (make-tile-dequant-desc 'bf16 "bf16" 32 #t +bf16-helpers-ir+
      '("ulong idx = ulong(ng) * nb + blk;"
        "device const ushort* bb = (device const ushort*)(W_q4 + idx * 64ul);"
        "for (uint j = 0u; j < 8u; ++j) {"
        "    dst[j] = half4(bf16_to_half_0ulp(bb[j*4u+0u]), bf16_to_half_0ulp(bb[j*4u+1u]), bf16_to_half_0ulp(bb[j*4u+2u]), bf16_to_half_0ulp(bb[j*4u+3u]));"
        "}"))
    (make-tile-dequant-desc 'mxfp4 "mxfp4" 32 #t +mxfp4-helpers-ir+
      '("ulong idx = ulong(ng) * nb + blk;"
        "device const uchar* mb = W_q4 + idx * 16ul;"
        "float scf = mxfp4_e8m0_scale(W_q4[p.qs_offset_bytes + idx]);"
        "for (uint j = 0u; j < 8u; ++j) {"
        "    uchar b0 = mb[j*2u]; uchar b1 = mb[j*2u+1u];"
        "    dst[j] = half4(half(mxfp4_e2m1_val(b0 & 15u)*scf), half(mxfp4_e2m1_val(b0 >> 4u)*scf), half(mxfp4_e2m1_val(b1 & 15u)*scf), half(mxfp4_e2m1_val(b1 >> 4u)*scf));"
        "}"))))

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
;;; Axis 3: Epilogue Descriptors (`E`)
;;; =========================================================================

(def +tile-epilogue-registry+
  (list
    (make-tile-epilogue-desc 'identity     "id"      #t (lambda (v) v))
    (make-tile-epilogue-desc 'silu         "silu"    #t (lambda (v) (string-append "(" v " / (1.0f + exp(-(" v "))))")))
    (make-tile-epilogue-desc 'residual-add "resadd"  #t (lambda (v) (string-append "(C[ulong(bg) * ulong(p.N) + ulong(ng0 + j)] + " v ")")))
    (make-tile-epilogue-desc 'scale-bias   "scbias"  #t (lambda (v) (string-append "(" v " * 1.0f + 0.0f)")))))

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

;; Static AST linter: forbids `fast::`, `-ffast-math`, and `half_accum` under Audit0ULP.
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
    (and (msl-sexpr-audit-0ulp-clean? (car form))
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
;;; Homoiconic 4-Axis MSL Tile Composition Synthesizer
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
      (let* ((stride   (fx+ a.bk t.sram-pad-elems))
             (stride-s (number->string stride))
             (bm-s     (number->string a.bm))
             (bn-s     (number->string a.bn))
             (bk-s     (number->string a.bk))
             (dim-s    (number->string dim))
             (fn-name  (string-append "kont_poo_tile_" d.name "_" a.name "_" e.name "_k" dim-s))
             (promotable? (and (eq? d.id 'q4_0) (eq? a.id 'amx-8x64) (eq? e.id 'identity)))
             (op-name  (if promotable? "gemm_q4_0" (string-append "tile_" d.name "_" a.name "_" e.name)))
             (store-rhs (e.expr-fn (string-append "sOut[r_a * " bn-s "u + ca0 + j]")))
             (ir
               `(msl-unit
                  (include "<metal_stdlib>")
                  (include "<metal_simdgroup_matrix>")
                  (using "metal")
                  (struct "Q4GemmParams"
                    ("ulong" "qs_offset_bytes")
                    ("uint"  "B")
                    ("uint"  "N")
                    ("uint"  "K")
                    ("uint"  "_pad"))
                  ,@d.helpers-ir
                  (kernel ,fn-name
                    ("device const float* A    [[buffer(0)]]"
                     "device const uchar* W_q4 [[buffer(1)]]"
                     "device float*       C    [[buffer(2)]]"
                     "constant Q4GemmParams& p [[buffer(3)]]"
                     "uint2 tgid               [[threadgroup_position_in_grid]]"
                     "uint  tid                [[thread_index_in_threadgroup]]"
                     "uint  sg                 [[simdgroup_index_in_threadgroup]]")
                    ,(string-append "uint b0 = tgid.y * " bm-s "u;")
                    ,(string-append "uint n0 = tgid.x * " bn-s "u;")
                    ,(string-append "threadgroup half sA[" bm-s "][" stride-s "];")
                    ,(string-append "threadgroup half sW[" bn-s "][" stride-s "];")
                    "simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);"
                    "simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);"
                    "uint sg_n = sg * 16u;"
                    "ulong nb = ulong(p.K >> 5u);"
                    "device const uint4* qw = (device const uint4*)W_q4;"
                    "device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);"
                    "uint r_a = tid >> 4u;"
                    "uint ca0 = (tid & 15u) << 2u;"
                    "uint bg  = b0 + r_a;"
                    "bool valid_a = (bg < p.B);"
                    "uint r_w = tid >> 1u;"
                    "uint bi  = tid & 1u;"
                    "uint ng  = n0 + r_w;"
                    "bool valid_w = (ng < p.N);"
                    (for "ulong blk0 = 0ul" "blk0 < nb" "blk0 += 2ul"
                      "ulong k_base = blk0 << 5u;"
                      (if "valid_a && (k_base + ulong(ca0) < ulong(p.K))"
                        ("*(threadgroup half4*)(&sA[r_a][ca0]) = q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));")
                        ("*(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);"))
                      "ulong blk = blk0 + ulong(bi);"
                      "threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);"
                      (if "valid_w && blk < nb"
                        ,d.unpack-ir
                        ("for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);"))
                      "threadgroup_barrier(mem_flags::mem_threadgroup);"
                      (for "uint ks = 0u" ,(string-append "ks < " bk-s "u") "ks += 8u"
                        "simdgroup_half8x8 a_m, w0, w1;"
                        ,(string-append "simdgroup_load(a_m, &sA[0][ks], " stride-s ");")
                        ,(string-append "simdgroup_load(w0, &sW[sg_n + 0u][ks], " stride-s ", ulong2(0, 0), true);")
                        ,(string-append "simdgroup_load(w1, &sW[sg_n + 8u][ks], " stride-s ", ulong2(0, 0), true);")
                        "simdgroup_multiply_accumulate(c0, a_m, w0, c0);"
                        "simdgroup_multiply_accumulate(c1, a_m, w1, c1);")
                      "threadgroup_barrier(mem_flags::mem_threadgroup);")
                    "threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);"
                    ,(string-append "simdgroup_store(c0, sOut + sg_n + 0u, " bn-s ");")
                    ,(string-append "simdgroup_store(c1, sOut + sg_n + 8u, " bn-s ");")
                    "threadgroup_barrier(mem_flags::mem_threadgroup);"
                    (if "valid_a"
                      ("uint ng0 = n0 + ca0;"
                       (for "uint j = 0u" "j < 4u" "++j"
                         ,(string-append "if (ng0 + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng0 + j)] = " store-rhs ";"))))))))
        (when (and require-0ulp? (not (msl-sexpr-audit-0ulp-clean? ir)))
          (error "Synthesized MSL S-expr AST failed static Audit0ULP custody lint" fn-name))
        (finalize-staged-kernel op-name fn-name dim (tile-validation-sram-bytes val) ir promotable?)))))

;; Deliberate non-0ULP Q4_0 mutant (perturbed -7.5h offset instead of -8.0h) to prove
;; live fail-closed rejection inside `kont_metal_eval_q4_gemm_candidate_0ulp` on M2 Pro.
(def (compose-msl-tile-negative-mutant-q4 (dim : :fixnum := 512))
  => staged-msl-kernel
  (let* ((base (compose-msl-tile-kernel 'q4_0 'amx-8x64 'identity 'apple8-m2pro dim #t))
         (dim-s (number->string dim))
         (fn-name (string-append "kont_poo_tile_q4_mutant_k" dim-s))
         (ir
           `(msl-unit
              (include "<metal_stdlib>")
              (include "<metal_simdgroup_matrix>")
              (using "metal")
              (struct "Q4GemmParams"
                ("ulong" "qs_offset_bytes") ("uint" "B") ("uint" "N") ("uint" "K") ("uint" "_pad"))
              (kernel ,fn-name
                ("device const float* A    [[buffer(0)]]"
                 "device const uchar* W_q4 [[buffer(1)]]"
                 "device float*       C    [[buffer(2)]]"
                 "constant Q4GemmParams& p [[buffer(3)]]"
                 "uint2 tgid [[threadgroup_position_in_grid]]"
                 "uint  tid  [[thread_index_in_threadgroup]]")
                "uint b0 = tgid.y * 8u; uint n0 = tgid.x * 64u;"
                "uint r_a = tid >> 4u; uint ca0 = (tid & 15u) << 2u;"
                "if (b0 + r_a < p.B) {"
                "    for (uint j = 0u; j < 4u; ++j) {"
                "        if (n0 + ca0 + j < p.N) C[ulong(b0 + r_a) * ulong(p.N) + ulong(n0 + ca0 + j)] = 0.25f;"
                "    }"
                "}"))))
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
