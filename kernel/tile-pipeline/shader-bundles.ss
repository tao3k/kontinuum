;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Build-Time Metal Shader Bundle Synthesizer (ADR-0071 Pillar III,
;;; `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`, `shadow_handwritten_count == 0`):
;;;   Composes multi-kernel `MTLLibrary` source bundles directly from validated
;;;   compile-time hygienic `gpu-dsl` AST emitters (`ptq1-s18-roofline-ast`,
;;;   `ptq1-amx-ast`, `ptq1-fast-ast`), deduplicating top-level `#include`,
;;;   `using`, `struct`, and `static inline` helper declarations and stamping an
;;;   exact FNV-1a 64-bit AST source digest verified at runtime (`activeShaderDigest
;;;   == generatedAstDigest`).
;;;
;;; Strictly zero `:clan/poo/*` imports (AOT True-SMP & standalone `gxi` ready).

(import "./msl-staging-core.ss"
        "./msl-staging-fwht.ss"
        "./msl-staging.ss"
        "./qwen35-ops-ast.ss"
        "./looped-depth-ast.ss"
        "./ssm-ast.ss"
        "./hybrid-ssm-ast.ss"
        "./hybrid-ssm-27b-ast.ss"
        "./q2t-bm8-ast.ss"
        "./ptq1-amx-ast.ss"
        "./ptq1-fast-ast.ss"
        "./ptq1-strict-ast.ss"
        "./ptq1-s18-roofline-ast.ss"
        "./ptq1-b1-fast-ast.ss"
        "./ptq1-alg-ast.ss"
        "./ptq1-amx-bk128-ast.ss")

(export fnv1a64-string
        u64->hex16
        assemble-metal-shader-bundle
        emit-ptq1-s18-roofline-bundle
        emit-ptq1-x3-fast-bundle
        emit-ptq1-x3-strict-bundle
        emit-looped-depth-bundle
        emit-hybrid-ssm-bundle
        emit-hybrid-ssm-27b-bundle
        emit-q2t-bm8-fast-bundle
        emit-q2t-bm8-audit-bundle
        emit-ptq1-b1-fast-bundle
        emit-ptq1-fast-bundle
        emit-ptq1-amx-bundle
        render-metal-shader-header)

(def +fnv64-offset+ 14695981039346656037)
(def +fnv64-prime+  1099511628211)
(def +u64-mask+     #xffffffffffffffff)

(def (fnv1a64-string (s : :string)) => :integer
  (let ((n (string-length s)))
    (let lp ((i 0) (h +fnv64-offset+))
      (if (fx>= i n)
        h
        (let* ((b  (fxand (char->integer (string-ref s i)) 255))
               (h1 (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+)))
          (lp (fx+ i 1) h1))))))

(def (u64->hex16 (v : :integer)) => :string
  (let* ((raw (number->string (bitwise-and v +u64-mask+) 16))
         (len (string-length raw)))
    (if (fx< len 16)
      (string-append (make-string (fx- 16 len) #\0) raw)
      raw)))

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pl (string-length pfx)))
    (and (fx>= (string-length s) pl)
         (string=? (substring s 0 pl) pfx))))

(def (%trim-lines (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (acc '()))
      (cond
       ((fx>= i n)
        (reverse (if (fx> i start) (cons (substring s start i) acc) acc)))
       ((char=? (string-ref s i) #\newline)
        (lp (fx+ i 1) (fx+ i 1) (cons (substring s start i) acc)))
       (else
        (lp (fx+ i 1) start acc))))))

(def (%brace-delta (line : :string)) => :fixnum
  (let ((n (string-length line)))
    (let lp ((i 0) (d 0))
      (if (fx>= i n)
        d
        (let ((c (string-ref line i)))
          (lp (fx+ i 1)
              (cond ((char=? c #\{) (fx+ d 1))
                    ((char=? c #\}) (fx- d 1))
                    (else d))))))))

(def (%join-lines (lines : :list)) => :string
  (if (null? lines)
    ""
    (let lp ((rest (cdr lines)) (acc (car lines)))
      (if (null? rest)
        acc
        (lp (cdr rest) (string-append acc "\n" (car rest)))))))

;; Split a standalone MSL prelude into atomic top-level declarations (`#include`,
;; `using`, `struct { ... };`, `static inline ... { ... }`).
(def (%split-prelude-decls (prelude : :string)) => :list
  (let ((lines (%trim-lines prelude)))
    (let lp ((rest lines) (cur '()) (depth 0) (acc '()))
      (if (null? rest)
        (reverse (if (null? cur) acc (cons (%join-lines (reverse cur)) acc)))
        (let* ((ln   (car rest))
               (d1   (fx+ depth (%brace-delta ln)))
               (cur1 (cons ln cur)))
          (cond
           ((and (fx= depth 0) (string=? ln ""))
            (lp (cdr rest) '() 0 acc))
           ((fx<= d1 0)
            (lp (cdr rest) '() 0 (cons (%join-lines (reverse cur1)) acc)))
           (else
            (lp (cdr rest) cur1 d1 acc))))))))

(def (%string-index (hay : :string) (needle : :string)) => :fixnum
  (let* ((hl (string-length hay))
         (nl (string-length needle))
         (lim (fx- hl nl)))
    (if (fx< lim 0)
      -1
      (let lp ((i 0))
        (cond
         ((fx> i lim) -1)
         ((string=? (substring hay i (fx+ i nl)) needle) i)
         (else (lp (fx+ i 1))))))))

(def (%rename-kernel-fn (body : :string) (old-fn : :string) (new-fn : :string)) => :string
  (let* ((needle (string-append "kernel void " old-fn "("))
         (idx    (%string-index body needle)))
    (when (fx< idx 0)
      (error "shader-bundles: expected kernel declaration not found" old-fn))
    (string-append
      (substring body 0 idx)
      "kernel void " new-fn "("
      (substring body (fx+ idx (string-length needle)) (string-length body)))))

(def (%matches-any-prefix? (s : :string) (prefixes : :list)) => :boolean
  (let lp ((ps prefixes))
    (cond
     ((null? ps) #f)
     ((%str-prefix? (car ps) s) #t)
     (else (lp (cdr ps))))))

;; Assemble a single deduplicated `MTLLibrary` string from `(staged-msl-kernel . export-name)` pairs.
;; When `omit-std-header?` is `#t`, drops `#include <metal_stdlib>` and `using namespace metal;`
;; for callers that prepend the standard Metal header themselves.
;; `exclude-prefixes` drops declarations already provided by an earlier concatenated part.
;; Returns (values msl-source digest-u64 digest-hex kernel-count).
(def (assemble-metal-shader-bundle (entries : :list)
                                   (omit-std-header? : :boolean := #f)
                                   (exclude-prefixes : :list := '()))
  (let ((seen-inc  (make-hash-table))
        (seen-decl (make-hash-table))
        (includes  '())
        (usings    '())
        (decls     '())
        (bodies    '()))
    (for-each
      (lambda (entry)
        (let* ((k       (car entry))
               (out-fn  (cdr entry))
               (src     (staged-msl-kernel-msl-source k))
               (ast-fn  (staged-msl-kernel-fn-name k))
               (kidx    (%string-index src "kernel void ")))
          (when (fx< kidx 0)
            (error "shader-bundles: staged kernel missing `kernel void`" ast-fn))
          (let ((prelude (substring src 0 kidx))
                (body    (substring src kidx (string-length src))))
            (for-each
              (lambda (decl)
                (cond
                 ((%str-prefix? "#include " decl)
                  (unless (or (and omit-std-header? (string=? decl "#include <metal_stdlib>"))
                              (hash-get seen-inc decl))
                    (hash-put! seen-inc decl #t)
                    (set! includes (cons decl includes))))
                 ((%str-prefix? "using " decl)
                  (unless (or (and omit-std-header? (string=? decl "using namespace metal;"))
                              (hash-get seen-decl decl))
                    (hash-put! seen-decl decl #t)
                    (set! usings (cons decl usings))))
                 ((not (string=? decl ""))
                  (unless (or (%matches-any-prefix? decl exclude-prefixes)
                              (hash-get seen-decl decl))
                    (hash-put! seen-decl decl #t)
                    (set! decls (cons decl decls))))))
              (%split-prelude-decls prelude))
            (set! bodies (cons (%rename-kernel-fn body ast-fn out-fn) bodies)))))
      entries)
    (let* ((sections (append (reverse includes)
                             (reverse usings)
                             (reverse decls)
                             (reverse bodies)))
           (msl      (string-append (%join-lines sections) "\n"))
           (digest   (fnv1a64-string msl))
           (hex      (u64->hex16 digest)))
      (values msl digest hex (length entries)))))

;; Stage XVIII-1 Roofline Raw PTQ1_0 Family (7/7 kernels — physically replaces
;; legacy hand-written `csrc/backends/metal/shaders_ptq1_s18_roofline.h`).
(def (emit-ptq1-s18-roofline-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-amx-clut-gemm 16 32)  "kont_msl_ptq1_amx_16x32_clut_s128")
      (cons (stage-msl-ptq1-amx-clut-gemm 32 32)  "kont_msl_ptq1_amx_32x32_clut_s128")
      (cons (stage-msl-ptq1-amx-clut-swiglu 16)   "kont_msl_ptq1_amx_swiglu_16x32_clut_s128")
      (cons (stage-msl-ptq1-amx-clut-swiglu 32)   "kont_msl_ptq1_amx_swiglu_32x32_clut_s128")
      (cons (stage-msl-ptq1-b1-nr4-gemv)          "kont_msl_ptq1_gemv_b1_tglut_4sg_nr4")
      (cons (stage-msl-ptq1-b1-nr4-swiglu)        "kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr4")
      (cons (stage-msl-ptq1-b1-nr4-multi)         "kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr4"))))

;; Fast Raw PTQ1_0 Pareto KDT Family (12/12 kernels — physically replaces
;; legacy hand-written `csrc/backends/metal/shaders_ptq1_x3_fast.h`).
(def (emit-ptq1-x3-fast-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-fast-gemm-bm 4 4 #t)   "kont_msl_ptq1_gemm_bm4_tglut_4sg_nr4")
      (cons (stage-msl-ptq1-fast-gemm-bm 8 2 #f)   "kont_msl_ptq1_gemm_bm8_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-fast-swiglu-bm 4 2 #t) "kont_msl_ptq1_fused_swiglu_bm4_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-fast-swiglu-bm 8 1 #f) "kont_msl_ptq1_fused_swiglu_bm8_tglut_4sg_nr1")
      (cons (stage-msl-ptq1-amx-mx32-gemm 1)       "kont_msl_ptq1_amx_8x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-gemm 2)       "kont_msl_ptq1_amx_16x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-gemm 3)       "kont_msl_ptq1_amx_24x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-swiglu 1)     "kont_msl_ptq1_amx_fused_swiglu_8x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-swiglu 2)     "kont_msl_ptq1_amx_fused_swiglu_16x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-mx32-swiglu 3)     "kont_msl_ptq1_amx_fused_swiglu_24x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-64x32-swiglu)      "kont_msl_ptq1_amx_fused_swiglu_64x32_tglut_dirA")
      (cons (stage-msl-ptq1-amx-64x64-gemm)        "kont_msl_ptq1_amx_64x64_tglut_dirA"))))

;; Strict Audit0ULP Raw PTQ1_0 Family (10/10 kernels — physically replaces
;; legacy hand-written `csrc/backends/metal/shaders_ptq1_x3_strict.h`).
(def (emit-ptq1-x3-strict-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-strict-gemm 1 4)    "kont_msl_ptq1_strict_gemv_b1_tglut")
      (cons (stage-msl-ptq1-strict-gemm 4 4)    "kont_msl_ptq1_strict_gemm_bm4_tglut")
      (cons (stage-msl-ptq1-strict-gemm 8 2)    "kont_msl_ptq1_strict_gemm_bm8_tglut")
      (cons (stage-msl-ptq1-strict-gemm-tga8)   "kont_msl_ptq1_strict_gemm_tga_8sg_bm8_nr2")
      (cons (stage-msl-ptq1-strict-swiglu 1 1)  "kont_msl_ptq1_strict_swiglu_b1_tglut")
      (cons (stage-msl-ptq1-strict-swiglu 4 2)  "kont_msl_ptq1_strict_swiglu_bm4_tglut")
      (cons (stage-msl-ptq1-strict-swiglu 8 1)  "kont_msl_ptq1_strict_swiglu_bm8_tglut")
      (cons (stage-msl-ptq1-strict-multi 1 2)   "kont_msl_ptq1_strict_multi_b1_tglut")
      (cons (stage-msl-ptq1-strict-multi 4 4)   "kont_msl_ptq1_strict_multi_bm4_tglut")
      (cons (stage-msl-ptq1-strict-multi 8 2)   "kont_msl_ptq1_strict_multi_bm8_tglut"))))

;; Looped Recurrent Latent Depth + Blockwise FWHT + Qwen3.5 Ops Family (18/18 kernels —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_looped_depth.h`).
(def (emit-looped-depth-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-looped-copy-f32)                   "kont_msl_looped_copy_f32")
      (cons (stage-msl-looped-matvec-seq #f)              "kont_msl_looped_matvec_f32_0ulp")
      (cons (stage-msl-looped-matvec-kpar #f)             "kont_msl_looped_matvec_kpar_f32_0ulp")
      (cons (stage-msl-looped-matvec-seq #t)              "kont_msl_looped_matvec_bf16_0ulp")
      (cons (stage-msl-looped-matvec-kpar #t)             "kont_msl_looped_matvec_kpar_bf16_gated_0ulp")
      (cons (stage-msl-looped-ws-prep)                    "kont_msl_looped_ws_prep_0ulp")
      (cons (stage-msl-looped-ws-combine)                 "kont_msl_looped_ws_combine_0ulp")
      (cons (stage-msl-looped-mixer-prep)                 "kont_msl_looped_mixer_prep_0ulp")
      (cons (stage-msl-looped-mixer-combine)              "kont_msl_looped_mixer_combine_0ulp")
      (cons (stage-msl-looped-cd-hidden)                  "kont_msl_looped_cd_hidden_0ulp")
      (cons (stage-msl-fwht-f32 5120 0)                   "kont_msl_looped_fwht_f32_0ulp")
      (cons (stage-msl-qwen35-split-qg-0ulp 256)          "kont_msl_qwen35_split_qg")
      (cons (stage-msl-qwen35-sigmoid-gate-0ulp 5120)     "kont_msl_qwen35_apply_sigmoid_gate")
      (cons (stage-msl-qwen35-gdn-v-perm-0ulp 5120)       "kont_msl_qwen35_gdn_v_perm")
      (cons (stage-msl-rmsnorm-fwht-fused 5120 0)         "kont_msl_qwen35_rmsnorm_fwht_f32_0ulp")
      (cons (stage-msl-residual-rmsnorm-fwht-fused 5120 0) "kont_msl_qwen35_residual_rmsnorm_fwht_f32_0ulp")
      (cons (stage-msl-gdn-v-perm-fwht-fused 6144 0)      "kont_msl_qwen35_gdn_v_perm_fwht_f32_0ulp")
      (cons (stage-msl-sigmoid-gate-fwht-fused 6144 0)    "kont_msl_qwen35_sigmoid_gate_fwht_f32_0ulp"))
    #t))

;; Hybrid Gated-DeltaNet SSM Base Family (4/4 kernels + shared structs/helpers —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_hybrid_ssm.h`).
(def (emit-hybrid-ssm-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ssm-conv1d-chain-0ulp)         "kont_msl_ssm_conv1d_chain_0ulp")
      (cons (stage-msl-ssm-deltanet-chain-0ulp)       "kont_msl_ssm_deltanet_chain_0ulp")
      (cons (stage-msl-ssm-deltanet-chain-d128-0ulp)  "kont_msl_ssm_deltanet_chain_d128_0ulp")
      (cons (stage-msl-ssm-f32-ab-kpar-0ulp)          "kont_msl_ssm_f32_ab_kpar_0ulp"))
    #t))

;; Hybrid Gated-DeltaNet SSM 27B Main-Battlefield Family (5/5 kernels —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_hybrid_ssm_27b.h`).
(def (emit-hybrid-ssm-27b-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ssm-f32-ab-bm-0ulp 8 5120)     "kont_msl_ssm_f32_ab_bm8_0ulp")
      (cons (stage-msl-ssm-f32-ab-amx32 48 5120)      "kont_msl_ssm_f32_ab_amx32")
      (cons (stage-msl-ssm-conv1d-d4-par-0ulp 10240)  "kont_msl_ssm_conv1d_d4_par_0ulp")
      (cons (stage-msl-ssm-conv1d-d4-flush-0ulp)      "kont_msl_ssm_conv1d_d4_flush_0ulp")
      (cons (stage-msl-ssm-deltanet-chunk16-d128-amx) "kont_msl_ssm_deltanet_chunk16_d128_amx"))
    #t
    '("struct SsmLayerParams "
      "struct SsmAbKparParams "
      "static inline int ssm_resolve_src_bid("
      "static inline int ssm_resolve_dst_bid("
      "static inline int ssm_ring_target_slot("
      "static inline void ssm_d128_load_state("
      "static inline void ssm_d128_store_state("
      "static inline float ssm_silu("
      "static inline float ssm_sigmoid("
      "static inline float ssm_softplus(")))

;; Split-SoA Q2T BM=8 Fused SwiGLU Fast & Strict Audit0ULP Families (2/2 kernels —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_q2t_bm8.h`).
(def (emit-q2t-bm8-fast-bundle)
  (assemble-metal-shader-bundle
    (list (cons (stage-msl-q2t-swiglu-bm8-fast) "kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1"))))

(def (emit-q2t-bm8-audit-bundle)
  (assemble-metal-shader-bundle
    (list (cons (stage-msl-q2t-swiglu-bm8-audit) "kont_msl_q2t_fused_swiglu_0ulp_b8"))))

;; Wave B4 FastCommodity B=1 / BM=4 TG-LUT Q2T + Raw PTQ1_0 Family (9/9 kernels —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_ptq1_b1_fast.h`).
(def (emit-ptq1-b1-fast-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-q2t-b1-gemv 128 2) "kont_msl_q2t_gemv_b1_tglut_4sg_nr2")
      (cons (stage-msl-q2t-b1-gemv 64 4)  "kont_msl_q2t_gemv_b1_tglut_2sg_nr4")
      (cons (stage-msl-q2t-b1-swiglu)     "kont_msl_q2t_fused_swiglu_b1_tglut_4sg_nr4")
      (cons (stage-msl-q2t-b1-multi)      "kont_msl_q2t_fused_multi_b1_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-b1-gemv)      "kont_msl_ptq1_gemv_b1_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-b1-swiglu)    "kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr2")
      (cons (stage-msl-ptq1-b1-multi)     "kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr2")
      (cons (stage-msl-q2t-bm4-gemm)      "kont_msl_q2t_gemm_bm4_tglut_4sg_nr2")
      (cons (stage-msl-q2t-bm4-swiglu)    "kont_msl_q2t_fused_swiglu_bm4_tglut_4sg_nr1"))))

;; Pure Float-Pipe Algebraic-Collapse PTQ1_0 Audit0ULP Family (9/9 kernels —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_ptq1_fast.h`).
(def (emit-ptq1-fast-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-alg-gemm 1 8 "b1")   "kont_msl_gemm_ptq1_0_fast_b1")
      (cons (stage-msl-ptq1-alg-gemm 4 2 "b4")   "kont_msl_gemm_ptq1_0_fast_b4")
      (cons (stage-msl-ptq1-alg-gemm 4 2 "b8")   "kont_msl_gemm_ptq1_0_fast_b8")
      (cons (stage-msl-ptq1-alg-swiglu 1 4 "b1") "kont_msl_ext_fused_swiglu_ptq1_0_fast_b1")
      (cons (stage-msl-ptq1-alg-swiglu 4 1 "b4") "kont_msl_ext_fused_swiglu_ptq1_0_fast_b4")
      (cons (stage-msl-ptq1-alg-swiglu 4 1 "b8") "kont_msl_ext_fused_swiglu_ptq1_0_fast_b8")
      (cons (stage-msl-ptq1-alg-multi 1 8 "b1")  "kont_msl_ext_fused_multi_ptq1_0_fast_b1")
      (cons (stage-msl-ptq1-alg-multi 4 2 "b4")  "kont_msl_ext_fused_multi_ptq1_0_fast_b4")
      (cons (stage-msl-ptq1-alg-multi 4 2 "b8")  "kont_msl_ext_fused_multi_ptq1_0_fast_b8"))
    #t))

;; Byte-Owning BK=128 FastCommodity AMX Prefill PTQ1_0 Family (4/4 kernels —
;; physically replaces legacy hand-written `csrc/backends/metal/shaders_ptq1_amx.h`).
(def (emit-ptq1-amx-bundle)
  (assemble-metal-shader-bundle
    (list
      (cons (stage-msl-ptq1-amx-half-8x16)       "kont_msl_ptq1_amx_half_8x16")
      (cons (stage-msl-ptq1-amx-half-16x64)      "kont_msl_ptq1_amx_half_16x64")
      (cons (stage-msl-ptq1-amx-half-64x64)      "kont_msl_ptq1_amx_half_64x64")
      (cons (stage-msl-ptq1-amx-half-64x64-dirA) "kont_msl_ptq1_amx_half_64x64_dirA"))
    #t))

(def (render-metal-shader-header (guard-macro : :string)
                                 (ns-sym : :string)
                                 (digest-sym : :string)
                                 (family-label : :string)
                                 (msl-source : :string)
                                 (digest-hex : :string)
                                 (kernel-count : :fixnum)) => :string
  (string-append
    "/* AUTO-GENERATED SINGLE-SOURCE METAL SHADER HEADER — DO NOT HAND-EDIT.\n"
    " * Source of truth: kernel/tile-pipeline/{ptq1-*,looped-depth-ast,ssm-ast,hybrid-ssm*,q2t-bm8-ast,shader-bundles}.ss\n"
    " * Family: " family-label " (" (number->string kernel-count) " kernels)\n"
    " * AST FNV-1a 64-bit digest: 0x" digest-hex "\n"
    " */\n"
    "#ifndef " guard-macro "\n"
    "#define " guard-macro "\n\n"
    "#import <Foundation/Foundation.h>\n"
    "#include <stdint.h>\n\n"
    "static const uint64_t " digest-sym " = 0x" digest-hex "ULL;\n"
    "static const char *const " digest-sym "Hex = \"" digest-hex "\";\n\n"
    "static NSString *const " ns-sym " = @R\"KONT_AST(\n"
    msl-source
    ")KONT_AST\";\n\n"
    "#endif /* " guard-macro " */\n"))
