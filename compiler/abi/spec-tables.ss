;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source S-Expression ABI & Spec Tables (`compiler/abi/spec-tables.ss`).
;;;
;;; Pure homoiconic Scheme data shared across TWO consumers with ZERO drift:
;;;   1. Gerbil compile-time `defsyntax` macros (`for-syntax`): expand directly
;;;      into `c-lambda` FFI bindings (`csrc/ffi-model-props.ss`) and Scheme
;;;      constants (`compiler/graph-ir/dag-flags.ss`) with ZERO generated `.ss`
;;;      files on disk.
;;;   2. Structured S-expr -> C11 AST emitter (`compiler/abi/c-ast.ss` via
;;;      `dev/codegen/spec-gen.ss`): emits standalone `.h` headers + C11
;;;      `_Static_assert`s required by non-Gambit C11/Obj-C/CUDA/CBMC compilers.

(export +dag-flag-specs+
        +model-prop-ffi-specs+
        +spec-limit-specs+
        +dtype-capability-specs+
        +dag-flag-categories+
        +dtype-fast-codegen-kinds+
        dag-flag-spec-valid?
        dag-flag-specs-valid?
        model-prop-ffi-specs-valid?
        spec-limit-specs-valid?
        dtype-capability-specs-valid?
        lookup-dag-flag-spec
        lookup-spec-limit
        lookup-dtype-capability-spec
        dag-flag-bit-mask
        dag-flags-audit-0ulp-admissible?
        assert-abi-spec-tables-valid!)

;; Format: `(c-macro scheme-const bit-pos category comment)`
;; category ∈ '(default fast-only custody ownership)
(def +dag-flag-specs+
  '(("KONT_DAG_CPU_GQA_PARALLEL"       "+dag-cpu-gqa-parallel+"       0  default   "Parallel CPU GQA attention")
    ("KONT_DAG_CPU_MLA_PARALLEL"       "+dag-cpu-mla-parallel+"       1  default   "Parallel CPU MLA/MoE")
    ("KONT_DAG_CPU_SSM_PARALLEL"       "+dag-cpu-ssm-parallel+"       2  default   "Parallel CPU Hybrid SSM")
    ("KONT_DAG_METAL_MLA_AMX"          "+dag-metal-mla-amx+"          3  default   "Metal batched AMX MLA projections")
    ("KONT_DAG_METAL_MOE_FUSED_GU"     "+dag-metal-moe-fused-gu+"     4  default   "Metal fused MoE Gate+Up+SwiGLU")
    ("KONT_DAG_METAL_MOE_4SG"          "+dag-metal-moe-4sg+"          5  default   "Metal 4-simdgroup 8x64 AMX MoE")
    ("KONT_DAG_METAL_MOE_FUSED_RMS"    "+dag-metal-moe-fused-rms+"    6  default   "Metal fused MoE Reduce+RMSNorm")
    ("KONT_DAG_METAL_HYBRID_LINEAGE"   "+dag-metal-hybrid-lineage+"   7  default   "Metal Lineage-Clustered Flash-GQA")
    ("KONT_DAG_CUDA_GRAPH_CAPTURE"     "+dag-cuda-graph-capture+"     8  default   "CUDA piecewise graph capture")
    ("KONT_DAG_CUDA_CROSS_LAYER_RMS"   "+dag-cuda-cross-layer-rms+"   9  default   "CUDA cross-layer Reduce+RMSNorm")
    ("KONT_DAG_REQUIRE_0ULP"           "+dag-require-0ulp+"           10 custody   "Strict Audit0ULP custody latch")
    ("KONT_DAG_METAL_FAST_B1_DECODE"   "+dag-metal-fast-b1-decode+"   11 fast-only "FastCommodity only; fail-closed rejected under Audit0ULP")
    ("KONT_DAG_METAL_FUSED_QKV"        "+dag-metal-fused-qkv+"        12 default   "Fused single-pass QKV projection (0-ULP safe)")
    ("KONT_DAG_CUDA_SPLITK_GQA"        "+dag-cuda-splitk-gqa+"        13 default   "2-pass Split-8 Flash-Decoding GQA on CUDA")
    ("KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE" "+dag-cuda-ptq1-alg-collapse+" 14 default   "Pure float-pipe algebraic-collapse PTQ1_0 on CUDA")
    ("KONT_DAG_METAL_PTQ1_Q2T"         "+dag-metal-ptq1-q2t+"         15 default   "Lossless bijective Split-SoA 2-bit Q2T view (0-ULP safe)")
    ("KONT_DAG_METAL_GDN_STATE_F16"    "+dag-metal-gdn-state-f16+"    16 fast-only "FastCommodity only: FP16 GDN 128x128 state DRAM (2x BW)")
    ("KONT_DAG_METAL_PTQ1_AMX_PREFILL" "+dag-metal-ptq1-amx-prefill+" 17 fast-only "FastCommodity only: 16KB Direct-A 8x64/64x64 AMX prefill")
    ("KONT_DAG_CUDA_SELECTIVE_LOGITS"  "+dag-cuda-selective-logits+"  18 default   "Compact-gather selective final-token LM-head on CUDA")
    ("KONT_DAG_CUDA_LOOPED_DEPTH"      "+dag-cuda-looped-depth+"      19 default   "0-ULP CUDA Looped Recurrent Depth & Signed FWHT")
    ("KONT_DAG_CUDA_PTQ1_Q2T"          "+dag-cuda-ptq1-q2t+"          20 default   "Lossless bijective Split-SoA 2-bit Q2T on CUDA (0-ULP safe)")
    ("KONT_DAG_CUDA_GDN_STATE_F16"     "+dag-cuda-gdn-state-f16+"     21 fast-only "FastCommodity only: FP16 GDN state DRAM on CUDA (2x BW)")
    ("KONT_DAG_METAL_MMAP_WEIGHTS"     "+dag-metal-mmap-weights+"     22 default   "Zero-copy file-backed mmap Metal weights (0-ULP safe)")
    ("KONT_DAG_METAL_GDN_STATE_Q8"     "+dag-metal-gdn-state-q8+"     23 fast-only "FastCommodity only: Q8_0 GDN 128x128 state DRAM (4x BW/RAM)")
    ("KONT_DAG_CUDA_LINEAGE_GQA"       "+dag-cuda-lineage-gqa+"       24 default   "0-ULP Lineage-Batched Shared-Prefix Flash-GQA (cow4/cow8) on CUDA")
    ("KONT_DAG_CUDA_SPLITK_MLA"        "+dag-cuda-splitk-mla+"        25 default   "0-ULP 2-pass Split-8 Flash-MLA (bounded SMEM) on CUDA")
    ("KONT_DAG_CUDA_GDN_STATE_Q8"      "+dag-cuda-gdn-state-q8+"      26 fast-only "FastCommodity only: Split-SoA Q8_0 GDN state DRAM on CUDA (3.76x/4x BW)")
    ("KONT_DAG_CUDA_LINEAGE_MLA"       "+dag-cuda-lineage-mla+"       27 default   "0-ULP Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8) on CUDA")
    ("KONT_DAG_SCHEME_OWNED"           "+dag-scheme-owned+"           31 ownership "Scheme-lowered descriptor ownership bit")))

;; Format: `(scheme-sym c-fn-str ret-type-sym)` — 23 read-only `(kont_model_t*)` getters.
(def +model-prop-ffi-specs+
  '((c-kont-model-kv-block-bytes          "kont_model_kv_block_bytes"          unsigned-int32)
    (c-kont-model-kv-dtype                "kont_model_kv_dtype"                unsigned-int32)
    (c-kont-model-mla-latent-dim          "kont_model_mla_latent_dim"          unsigned-int32)
    (c-kont-model-mla-sparse-topk-blocks  "kont_model_mla_sparse_topk_blocks"  unsigned-int32)
    (c-kont-model-moe-routing-kind        "kont_model_moe_routing_kind"        unsigned-int32)
    (c-kont-model-n-routed-experts        "kont_model_n_routed_experts"        unsigned-int32)
    (c-kont-model-n-experts-per-tok       "kont_model_n_experts_per_tok"       unsigned-int32)
    (c-kont-model-tokens-per-block        "kont_model_tokens_per_block"        unsigned-int32)
    (c-kont-model-n-layers                "kont_model_n_layers"                unsigned-int32)
    (c-kont-model-hidden-dim              "kont_model_hidden_dim"              unsigned-int32)
    (c-kont-model-head-dim                "kont_model_head_dim"                unsigned-int32)
    (c-kont-model-vocab-size              "kont_model_vocab_size"              unsigned-int32)
    (c-kont-model-weight-dtype            "kont_model_weight_dtype"            unsigned-int32)
    (c-kont-model-state-kind              "kont_model_state_kind"              unsigned-int32)
    (c-kont-model-has-qk-norm             "kont_model_has_qk_norm"             unsigned-int32)
    (c-kont-model-ssm-n-heads             "kont_model_ssm_n_heads"             unsigned-int32)
    (c-kont-model-ssm-head-k-dim          "kont_model_ssm_head_k_dim"          unsigned-int32)
    (c-kont-model-ssm-head-v-dim          "kont_model_ssm_head_v_dim"          unsigned-int32)
    (c-kont-model-ssm-conv-kernel         "kont_model_ssm_conv_kernel"         unsigned-int32)
    (c-kont-model-ssm-n-layers            "kont_model_ssm_n_layers"            unsigned-int32)
    (c-kont-model-ssm-snapshot-bytes      "kont_model_ssm_snapshot_bytes"      unsigned-int32)
    (c-kont-model-logical-cache-slots     "kont_model_logical_cache_slots"     unsigned-int32)
    (c-kont-model-loop-passes             "kont_model_loop_passes"             unsigned-int32)
    (c-kont-model-loop-max-passes         "kont_model_loop_max_passes"         unsigned-int32)))

;; Single-source Speculation & CopySpec buffer-capacity ABI limits (ADR-0072).
;; Shared across C11 (`csrc/include/kont_spec_limits_gen.h` via `dev/codegen/spec-gen.ss`)
;; and Gerbil Scheme compile-time macros (`profiles/inference/spec-profile.ss`)
;; so C static buffers and Scheme s32vector strides can NEVER drift apart.
;; Format: `(c-macro scheme-const u32-val comment)`
(def +spec-limit-specs+
  '(("KONT_SPEC_ALLOC_MAX_W"       "+spec-alloc-max-w+"       63  "Max draft window W per request (64-row AMX tile = 1 + 63)")
    ("KONT_SPEC_ALLOC_STRIDE"      "+spec-alloc-stride+"      64  "Flat per-request output/draft stride (MAX_W + 1)")
    ("KONT_SPEC_ALLOC_MAX_REQS"    "+spec-alloc-max-reqs+"    64  "Max coalesced requests in one speculative wave")
    ("KONT_SPEC_ALLOC_MAX_NGRAM"   "+spec-alloc-max-ngram+"   16  "Max deep suffix anchor length for CopySpec/Lineage lookup")
    ("KONT_SPEC_ALLOC_TMP_MASKS"   "+spec-alloc-tmp-masks+"   256 "Bounded stack DFA mask intersection capacity per wave")
    ("KONT_SPEC_ALLOC_HIST_CAP"    "+spec-alloc-hist-cap+"    512 "Sampler penalty history window capacity")
    ("KONT_SPEC_ALLOC_HASH_PROBES" "+spec-alloc-hash-probes+" 128 "Max lineage bigram hash chain probes per lookup")
    ("KONT_SPEC_ALLOC_OWN_SCANS"   "+spec-alloc-own-scans+"   256 "Max own-history suffix scan hits per lookup")
    ("KONT_SPEC_VERIFY_ROWS_GQA"   "+spec-verify-rows-gqa+"   384 "Default coalesced speculative verify row budget for GQA (6x64)")
    ("KONT_SPEC_VERIFY_ROWS_SSM"   "+spec-verify-rows-ssm+"   128 "Default coalesced speculative verify row budget for Hybrid-SSM")))

;; Single-source Frontier / Quantized Weight Dtype Capability Matrix (ADR-0072 / POO-MOP).
;; Shared across THREE consumers with ZERO manual duplication:
;;   1. Plane-2 POO/MOP `KernelCapabilityMatrix.` (`profiles/inference/kernel-capability-matrix.ss`)
;;      which enforces `KernelMatrixCompletenessContract` fail-closed.
;;   2. Plane-3 C11 / Obj-C / Metal codegen (`dev/codegen/spec-gen.ss` -> `csrc/include/kont_dtype_matrix_gen.h`),
;;      eliminating ALL hardcoded `[7]`, `ext_names[7]`, `dtypes[7]`, `switch (w_dt)`,
;;      and hand-listed MSL macro instantiations.
;;   3. Lean 4 & Quint matrix-completeness & Audit0ULP non-downgrade verification.
;;
;; Format:
;; `(ext-slot dtype-sym c-enum-str msl-name tiled-loader fast-loader fast-codegen block-elems max-sram-bytes caps)`
;;   fast-codegen ∈ '(specialized template)
(def +dtype-capability-specs+
  '((0 bf16     "KONT_DTYPE_BF16"     "bf16"     "KontBf16Loader"    "KontFastBf16"    specialized  16 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (1 fp8_e4m3 "KONT_DTYPE_FP8_E4M3" "fp8_e4m3" "KontFp8E4m3Loader" "KontFastFp8E4m3" template     16 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (2 q8_0     "KONT_DTYPE_Q8_0"     "q8_0"     "KontQ80Loader"     "KontFastQ80"     template     32 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (3 q4_k_m   "KONT_DTYPE_Q4_K_M"   "q4_k"     "KontQ4KMLoader"    "KontFastQ4KM"    template    256 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (4 q6_k     "KONT_DTYPE_Q6_K"     "q6_k"     "KontQ6KLoader"     "KontFastQ6K"     template    256 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (5 mxfp4    "KONT_DTYPE_MXFP4"    "mxfp4"    "KontMxfp4Loader"   "KontFastMxfp4"   template     32 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (6 ptq1_0   "KONT_DTYPE_PTQ1_0"   "ptq1_0"   "KontPtq1Loader"    "KontFastPtq1"    template    128 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (7 q4_0     "KONT_DTYPE_Q4_0"     "q4_0"     "KontQ40Loader"     "KontFastQ40"     coalesced-1sg2r 32 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))))

(def +dag-flag-categories+ '(default fast-only custody ownership))
(def +ffi-ret-types+ '(unsigned-int32 int32 unsigned-int64 int64))
(def +dtype-fast-codegen-kinds+ '(specialized template coalesced-1sg2r))

(def (%non-empty-string? x) => :boolean
  (if (and (string? x) (fx> (string-length x) 0)) #t #f))

(def (%non-empty-symbol? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(def (%power-of-two-fixnum? n) => :boolean
  (if (and (fixnum? n) (fx> n 0) (fx= (bitwise-and n (fx- n 1)) 0)) #t #f))

(def (dag-flag-spec-valid? entry) => :boolean
  (if (and (list? entry)
           (fx= (length entry) 5)
           (%non-empty-string? (car entry))
           (%non-empty-string? (cadr entry))
           (fixnum? (caddr entry))
           (fx>= (caddr entry) 0)
           (fx<= (caddr entry) 31)
           (memq (cadddr entry) +dag-flag-categories+)
           (%non-empty-string? (car (cddddr entry))))
    #t
    #f))

(def (dag-flag-specs-valid? specs) => :boolean
  (if (and (list? specs)
           (pair? specs)
           (let lp ((xs specs) (seen-c '()) (seen-s '()) (seen-bits '())
                    (saw-custody? #f) (saw-ownership? #f))
             (if (null? xs)
               (and saw-custody? saw-ownership?)
               (let ((e (car xs)))
                 (if (not (dag-flag-spec-valid? e))
                   #f
                   (let ((cm (car e)) (sc (cadr e)) (bp (caddr e)) (cat (cadddr e)))
                     (if (or (member cm seen-c) (member sc seen-s) (memv bp seen-bits))
                       #f
                       (lp (cdr xs)
                           (cons cm seen-c)
                           (cons sc seen-s)
                           (cons bp seen-bits)
                           (or saw-custody? (and (string=? cm "KONT_DAG_REQUIRE_0ULP") (eq? cat 'custody)))
                           (or saw-ownership? (and (string=? cm "KONT_DAG_SCHEME_OWNED") (eq? cat 'ownership) (fx= bp 31)))))))))))
    #t
    #f))

(def (model-prop-ffi-specs-valid? specs) => :boolean
  (if (and (list? specs)
           (pair? specs)
           (let lp ((xs specs) (seen-s '()) (seen-c '()))
             (if (null? xs)
               #t
               (let ((e (car xs)))
                 (if (not (and (list? e)
                               (fx= (length e) 3)
                               (%non-empty-symbol? (car e))
                               (%non-empty-string? (cadr e))
                               (memq (caddr e) +ffi-ret-types+)))
                   #f
                   (let ((ss (car e)) (cf (cadr e)))
                     (if (or (memq ss seen-s) (member cf seen-c))
                       #f
                       (lp (cdr xs) (cons ss seen-s) (cons cf seen-c)))))))))
    #t
    #f))

(def (spec-limit-specs-valid? specs) => :boolean
  (if (and (list? specs)
           (pair? specs)
           (let lp ((xs specs) (seen-c '()) (seen-s '()) (max-w #f) (stride #f))
             (if (null? xs)
               (and max-w stride (fx= stride (fx+ max-w 1)))
               (let ((e (car xs)))
                 (if (not (and (list? e)
                               (fx= (length e) 4)
                               (%non-empty-string? (car e))
                               (%non-empty-string? (cadr e))
                               (fixnum? (caddr e))
                               (fx> (caddr e) 0)
                               (<= (caddr e) #xFFFFFFFF)
                               (%non-empty-string? (cadddr e))))
                   #f
                   (let ((cm (car e)) (sc (cadr e)) (v (caddr e)))
                     (if (or (member cm seen-c) (member sc seen-s))
                       #f
                       (lp (cdr xs)
                           (cons cm seen-c)
                           (cons sc seen-s)
                           (if (string=? cm "KONT_SPEC_ALLOC_MAX_W") v max-w)
                           (if (string=? cm "KONT_SPEC_ALLOC_STRIDE") v stride)))))))))
    #t
    #f))

(def (dtype-capability-specs-valid? specs) => :boolean
  (if (and (list? specs)
           (pair? specs)
           (let lp ((xs specs) (idx 0) (seen-dt '()) (seen-c '()) (seen-msl '()))
             (if (null? xs)
               #t
               (let ((e (car xs)))
                 (if (not (and (list? e)
                               (fx= (length e) 10)
                               (fixnum? (car e))
                               (fx= (car e) idx)
                               (%non-empty-symbol? (cadr e))
                               (%non-empty-string? (caddr e))
                               (%non-empty-string? (cadddr e))
                               (%non-empty-string? (list-ref e 4))
                               (%non-empty-string? (list-ref e 5))
                               (memq (list-ref e 6) +dtype-fast-codegen-kinds+)
                               (%power-of-two-fixnum? (list-ref e 7))
                               (fixnum? (list-ref e 8))
                               (fx> (list-ref e 8) 0)
                               (fx<= (list-ref e 8) 32768)
                               (list? (list-ref e 9))
                               (memq 'tiled-amx (list-ref e 9))
                               (memq 'audit-0ulp (list-ref e 9))))
                   #f
                   (let ((dt (cadr e)) (ce (caddr e)) (msl (cadddr e)))
                     (if (or (memq dt seen-dt) (member ce seen-c) (member msl seen-msl))
                       #f
                       (lp (cdr xs) (fx+ idx 1) (cons dt seen-dt) (cons ce seen-c) (cons msl seen-msl)))))))))
    #t
    #f))

(def (lookup-dag-flag-spec key)
  (let lp ((xs +dag-flag-specs+))
    (cond
      ((null? xs) #f)
      ((and (string? key) (or (string=? (caar xs) key) (string=? (cadar xs) key))) (car xs))
      ((and (fixnum? key) (fx= (caddar xs) key)) (car xs))
      (else (lp (cdr xs))))))

(def (lookup-spec-limit key)
  (if (not (string? key))
    #f
    (let lp ((xs +spec-limit-specs+))
      (cond
        ((null? xs) #f)
        ((or (string=? (caar xs) key) (string=? (cadar xs) key)) (caddar xs))
        (else (lp (cdr xs)))))))

(def (lookup-dtype-capability-spec key)
  (let lp ((xs +dtype-capability-specs+))
    (cond
      ((null? xs) #f)
      ((and (symbol? key) (eq? (cadar xs) key)) (car xs))
      ((and (fixnum? key) (fx= (caar xs) key)) (car xs))
      ((and (string? key) (or (string=? (caddar xs) key) (string=? (car (cdddar xs)) key))) (car xs))
      (else (lp (cdr xs))))))

(def (dag-flag-bit-mask (category : :symbol)) => :integer
  (unless (or (eq? category 'all) (memq category +dag-flag-categories+))
    (error "dag-flag-bit-mask: unknown category" category))
  (let lp ((xs +dag-flag-specs+) (mask 0))
    (if (null? xs)
      mask
      (let* ((e (car xs))
             (bp (caddr e))
             (cat (cadddr e)))
        (lp (cdr xs)
            (if (or (eq? category 'all) (eq? cat category))
              (bitwise-ior mask (arithmetic-shift 1 bp))
              mask))))))

(def (dag-flags-audit-0ulp-admissible? mask) => :boolean
  (if (not (and (exact-integer? mask) (>= mask 0) (<= mask #xFFFFFFFF)))
    #f
    (let ((custody-mask (dag-flag-bit-mask 'custody))
          (fast-mask    (dag-flag-bit-mask 'fast-only)))
      (if (zero? (bitwise-and mask custody-mask))
        #t
        (if (zero? (bitwise-and mask fast-mask)) #t #f)))))

(def (assert-abi-spec-tables-valid!) => :boolean
  (unless (dag-flag-specs-valid? +dag-flag-specs+)
    (error "spec-tables: +dag-flag-specs+ failed ABI integrity check"))
  (unless (model-prop-ffi-specs-valid? +model-prop-ffi-specs+)
    (error "spec-tables: +model-prop-ffi-specs+ failed ABI integrity check"))
  (unless (spec-limit-specs-valid? +spec-limit-specs+)
    (error "spec-tables: +spec-limit-specs+ failed ABI integrity check"))
  (unless (dtype-capability-specs-valid? +dtype-capability-specs+)
    (error "spec-tables: +dtype-capability-specs+ failed ABI integrity check"))
  #t)

(assert-abi-spec-tables-valid!)
