#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Scheme -> C11 / Scheme / FFI Code Generator (ADR-0051).
;;;
;;; Eliminates cross-language manual duplication for:
;;;   1. All 28 Compute DAG flags + 3 composite masks (`KONT_DAG_*` ->
;;;      `csrc/include/kont_dag_flags_gen.h` with C11 `_Static_assert` checks AND
;;;      `compiler/graph-ir/dag-flags-gen.ss`).
;;;   2. All 23 read-only `uint32_t kont_model_*(const kont_model_t *)` FFI
;;;      bindings (`csrc/ffi-model-props-gen.ss`).
;;;
;;; Usage:
;;;   gxi dev/codegen/spec-gen.ss --write   # regenerate all 3 files
;;;   gxi dev/codegen/spec-gen.ss --check   # fail closed (exit 1) on any drift

(export main)

(def (join-strings xs sep)
  (if (null? xs) ""
    (let lp ((rest (cdr xs)) (acc (car xs)))
      (if (null? rest) acc
        (lp (cdr rest) (string-append acc sep (car rest)))))))

(def (emit out . parts)
  (for-each (lambda (x) (display x out)) parts))

;; ── Single Source of Truth #1: Compute DAG Flags & Masks ─────────────────────
;; Format: `(c-macro scheme-const bit-pos category comment)`
;; category ∈ '(default fast-only custody ownership)
(def +dag-flag-specs+
  '(("KONT_DAG_CPU_GQA_PARALLEL"      "+dag-cpu-gqa-parallel+"      0  default   "Parallel CPU GQA attention")
    ("KONT_DAG_CPU_MLA_PARALLEL"      "+dag-cpu-mla-parallel+"      1  default   "Parallel CPU MLA/MoE")
    ("KONT_DAG_CPU_SSM_PARALLEL"      "+dag-cpu-ssm-parallel+"      2  default   "Parallel CPU Hybrid SSM")
    ("KONT_DAG_METAL_MLA_AMX"         "+dag-metal-mla-amx+"         3  default   "Metal batched AMX MLA projections")
    ("KONT_DAG_METAL_MOE_FUSED_GU"    "+dag-metal-moe-fused-gu+"    4  default   "Metal fused MoE Gate+Up+SwiGLU")
    ("KONT_DAG_METAL_MOE_4SG"         "+dag-metal-moe-4sg+"         5  default   "Metal 4-simdgroup 8x64 AMX MoE")
    ("KONT_DAG_METAL_MOE_FUSED_RMS"   "+dag-metal-moe-fused-rms+"   6  default   "Metal fused MoE Reduce+RMSNorm")
    ("KONT_DAG_METAL_HYBRID_LINEAGE"  "+dag-metal-hybrid-lineage+"  7  default   "Metal Lineage-Clustered Flash-GQA")
    ("KONT_DAG_CUDA_GRAPH_CAPTURE"    "+dag-cuda-graph-capture+"    8  default   "CUDA piecewise graph capture")
    ("KONT_DAG_CUDA_CROSS_LAYER_RMS"  "+dag-cuda-cross-layer-rms+"  9  default   "CUDA cross-layer Reduce+RMSNorm")
    ("KONT_DAG_REQUIRE_0ULP"          "+dag-require-0ulp+"          10 custody   "Strict Audit0ULP custody latch")
    ("KONT_DAG_METAL_FAST_B1_DECODE"  "+dag-metal-fast-b1-decode+"  11 fast-only "FastCommodity only; fail-closed rejected under Audit0ULP")
    ("KONT_DAG_METAL_FUSED_QKV"       "+dag-metal-fused-qkv+"       12 default   "Fused single-pass QKV projection (0-ULP safe)")
    ("KONT_DAG_CUDA_SPLITK_GQA"       "+dag-cuda-splitk-gqa+"       13 default   "2-pass Split-8 Flash-Decoding GQA on CUDA")
    ("KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE" "+dag-cuda-ptq1-alg-collapse+" 14 default "Pure float-pipe algebraic-collapse PTQ1_0 on CUDA")
    ("KONT_DAG_METAL_PTQ1_Q2T"        "+dag-metal-ptq1-q2t+"        15 default   "Lossless bijective Split-SoA 2-bit Q2T view (0-ULP safe)")
    ("KONT_DAG_METAL_GDN_STATE_F16"   "+dag-metal-gdn-state-f16+"   16 fast-only "FastCommodity only: FP16 GDN 128x128 state DRAM (2x BW)")
    ("KONT_DAG_METAL_PTQ1_AMX_PREFILL" "+dag-metal-ptq1-amx-prefill+" 17 fast-only "FastCommodity only: 16KB Direct-A 8x64/64x64 AMX prefill")
    ("KONT_DAG_CUDA_SELECTIVE_LOGITS" "+dag-cuda-selective-logits+" 18 default   "Compact-gather selective final-token LM-head on CUDA")
    ("KONT_DAG_CUDA_LOOPED_DEPTH"     "+dag-cuda-looped-depth+"     19 default   "0-ULP CUDA Looped Recurrent Depth & Signed FWHT")
    ("KONT_DAG_CUDA_PTQ1_Q2T"         "+dag-cuda-ptq1-q2t+"         20 default   "Lossless bijective Split-SoA 2-bit Q2T on CUDA (0-ULP safe)")
    ("KONT_DAG_CUDA_GDN_STATE_F16"    "+dag-cuda-gdn-state-f16+"    21 fast-only "FastCommodity only: FP16 GDN state DRAM on CUDA (2x BW)")
    ("KONT_DAG_METAL_MMAP_WEIGHTS"    "+dag-metal-mmap-weights+"    22 default   "Zero-copy file-backed mmap Metal weights (0-ULP safe)")
    ("KONT_DAG_METAL_GDN_STATE_Q8"    "+dag-metal-gdn-state-q8+"    23 fast-only "FastCommodity only: Q8_0 GDN 128x128 state DRAM (4x BW/RAM)")
    ("KONT_DAG_CUDA_LINEAGE_GQA"      "+dag-cuda-lineage-gqa+"      24 default   "0-ULP Lineage-Batched Shared-Prefix Flash-GQA (cow4/cow8) on CUDA")
    ("KONT_DAG_CUDA_SPLITK_MLA"       "+dag-cuda-splitk-mla+"       25 default   "0-ULP 2-pass Split-8 Flash-MLA (bounded SMEM) on CUDA")
    ("KONT_DAG_CUDA_GDN_STATE_Q8"     "+dag-cuda-gdn-state-q8+"     26 fast-only "FastCommodity only: Split-SoA Q8_0 GDN state DRAM on CUDA (3.76x/4x BW)")
    ("KONT_DAG_CUDA_LINEAGE_MLA"      "+dag-cuda-lineage-mla+"      27 default   "0-ULP Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8) on CUDA")
    ("KONT_DAG_SCHEME_OWNED"          "+dag-scheme-owned+"          31 ownership "Scheme-lowered descriptor ownership bit")))

;; ── Single Source of Truth #2: 23 Read-Only Model Property FFI Bindings ──────
;; Format: `(scheme-fn c-fn ret-type)` — all take `(kont_model_t*)`.
(def +model-prop-ffi-specs+
  '(("c-kont-model-kv-block-bytes"          "kont_model_kv_block_bytes"          "unsigned-int32")
    ("c-kont-model-kv-dtype"                "kont_model_kv_dtype"                "unsigned-int32")
    ("c-kont-model-mla-latent-dim"          "kont_model_mla_latent_dim"          "unsigned-int32")
    ("c-kont-model-mla-sparse-topk-blocks"  "kont_model_mla_sparse_topk_blocks"  "unsigned-int32")
    ("c-kont-model-moe-routing-kind"        "kont_model_moe_routing_kind"        "unsigned-int32")
    ("c-kont-model-n-routed-experts"        "kont_model_n_routed_experts"        "unsigned-int32")
    ("c-kont-model-n-experts-per-tok"       "kont_model_n_experts_per_tok"       "unsigned-int32")
    ("c-kont-model-tokens-per-block"        "kont_model_tokens_per_block"        "unsigned-int32")
    ("c-kont-model-n-layers"                "kont_model_n_layers"                "unsigned-int32")
    ("c-kont-model-hidden-dim"              "kont_model_hidden_dim"              "unsigned-int32")
    ("c-kont-model-vocab-size"              "kont_model_vocab_size"              "unsigned-int32")
    ("c-kont-model-weight-dtype"            "kont_model_weight_dtype"            "unsigned-int32")
    ("c-kont-model-state-kind"              "kont_model_state_kind"              "unsigned-int32")
    ("c-kont-model-has-qk-norm"             "kont_model_has_qk_norm"             "unsigned-int32")
    ("c-kont-model-ssm-n-heads"             "kont_model_ssm_n_heads"             "unsigned-int32")
    ("c-kont-model-ssm-head-k-dim"          "kont_model_ssm_head_k_dim"          "unsigned-int32")
    ("c-kont-model-ssm-head-v-dim"          "kont_model_ssm_head_v_dim"          "unsigned-int32")
    ("c-kont-model-ssm-conv-kernel"         "kont_model_ssm_conv_kernel"         "unsigned-int32")
    ("c-kont-model-ssm-n-layers"            "kont_model_ssm_n_layers"            "unsigned-int32")
    ("c-kont-model-ssm-snapshot-bytes"      "kont_model_ssm_snapshot_bytes"      "unsigned-int32")
    ("c-kont-model-logical-cache-slots"     "kont_model_logical_cache_slots"     "unsigned-int32")
    ("c-kont-model-loop-passes"             "kont_model_loop_passes"             "unsigned-int32")
    ("c-kont-model-loop-max-passes"         "kont_model_loop_max_passes"         "unsigned-int32")))

(def (filter-cat cat)
  (let lp ((xs +dag-flag-specs+) (acc '()))
    (cond
     ((null? xs) (reverse acc))
     ((eq? (cadddr (car xs)) cat) (lp (cdr xs) (cons (car xs) acc)))
     (else (lp (cdr xs) acc)))))

(def (mask-of specs)
  (let lp ((xs specs) (m 0))
    (if (null? xs) m
      (lp (cdr xs) (bitwise-ior m (arithmetic-shift 1 (caddr (car xs))))))))

(def (hex-upper n)
  (string-upcase (number->string n 16)))

(def (gen-c-dag-flags-header)
  (let* ((fast-specs (filter-cat 'fast-only))
         (def-specs  (filter-cat 'default))
         (fast-val   (mask-of fast-specs))
         (def-val    (mask-of def-specs))
         (known-val  (mask-of +dag-flag-specs+))
         (out        (open-output-string)))
    (emit out
      "/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n"
      " * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n"
      " *\n"
      " * AUTO-GENERATED by `dev/codegen/spec-gen.ss` (ADR-0051) — DO NOT HAND-EDIT.\n"
      " * Single-source Compute DAG flags, composite masks & C11 `_Static_assert` checks.\n"
      " */\n\n"
      "#ifndef KONT_DAG_FLAGS_GEN_H\n#define KONT_DAG_FLAGS_GEN_H\n\n")
    (for-each
      (lambda (sp)
        (emit out "#define " (car sp) " (1u << " (caddr sp) ") /* " (list-ref sp 4) " */\n"))
      +dag-flag-specs+)
    (emit out
      "\n#define KONT_DAG_FAST_ONLY_FLAGS_MASK \\\n    ("
      (join-strings (map car fast-specs) " | \\\n     ")
      ")\n\n#define KONT_DAG_DEFAULT_FLAGS \\\n    ("
      (join-strings (map car def-specs) " | \\\n     ")
      ")\n\n#define KONT_DAG_KNOWN_FLAGS_MASK \\\n    ("
      (join-strings (map car +dag-flag-specs+) " | \\\n     ")
      ")\n\n"
      "/* Compile-time ABI & custody disjointness assertions (C11 / C++11). */\n"
      "#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L\n"
      "_Static_assert(KONT_DAG_FAST_ONLY_FLAGS_MASK == 0x" (hex-upper fast-val) "u, \"FAST_ONLY mask mismatch\");\n"
      "_Static_assert(KONT_DAG_DEFAULT_FLAGS == 0x" (hex-upper def-val) "u, \"DEFAULT_FLAGS mask mismatch\");\n"
      "_Static_assert(KONT_DAG_KNOWN_FLAGS_MASK == 0x" (hex-upper known-val) "u, \"KNOWN_FLAGS mask mismatch\");\n"
      "_Static_assert((KONT_DAG_DEFAULT_FLAGS & KONT_DAG_FAST_ONLY_FLAGS_MASK) == 0u, \"DEFAULT_FLAGS must not include FastCommodity-only bits\");\n"
      "_Static_assert((KONT_DAG_REQUIRE_0ULP & KONT_DAG_FAST_ONLY_FLAGS_MASK) == 0u, \"Audit0ULP bit must not overlap FastCommodity-only bits\");\n"
      "#endif\n\n#endif /* KONT_DAG_FLAGS_GEN_H */\n")
    (get-output-string out)))

(def (gen-scheme-dag-flags)
  (let* ((fast-specs (filter-cat 'fast-only))
         (def-specs  (filter-cat 'default))
         (out        (open-output-string)))
    (emit out
      ";;; -*- Gerbil -*-\n"
      ";;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n"
      ";;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n"
      ";;;\n"
      ";;; AUTO-GENERATED by `dev/codegen/spec-gen.ss` (ADR-0051) — DO NOT HAND-EDIT.\n"
      ";;; Strictly ZERO `:clan/poo/*` imports (AOT True-SMP + Yuanxu safe).\n\n"
      "(export\n")
    (for-each (lambda (sp) (emit out "  " (cadr sp) "\n")) +dag-flag-specs+)
    (emit out "  +dag-fast-only-flags-mask+\n  +dag-default-flags+\n  +dag-known-flags-mask+)\n\n")
    (for-each
      (lambda (sp)
        (let* ((sn (cadr sp)) (bit (caddr sp)) (val (arithmetic-shift 1 bit)) (cmt (list-ref sp 4)))
          (if (>= bit 31)
            (emit out "(def " sn " #x" (number->string val 16) ") ;; (1 << " bit ") " cmt "\n")
            (emit out "(def " sn " " val ") ;; (1 << " bit ") " cmt "\n"))))
      +dag-flag-specs+)
    (emit out "\n(def +dag-fast-only-flags-mask+\n  (bitwise-ior\n")
    (for-each (lambda (sp) (emit out "    " (cadr sp) "\n")) fast-specs)
    (emit out "  ))\n\n(def +dag-default-flags+\n  (bitwise-ior\n")
    (for-each (lambda (sp) (emit out "    " (cadr sp) "\n")) def-specs)
    (emit out
      "  ))\n\n(def +dag-known-flags-mask+\n  (bitwise-ior\n"
      "    +dag-default-flags+\n    +dag-require-0ulp+\n    +dag-fast-only-flags-mask+\n    +dag-scheme-owned+))\n")
    (get-output-string out)))

(def (gen-ffi-model-props)
  (let ((out (open-output-string)))
    (emit out
      ";;; -*- Gerbil -*-\n"
      ";;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n"
      ";;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n"
      ";;;\n"
      ";;; AUTO-GENERATED by `dev/codegen/spec-gen.ss` (ADR-0051) — DO NOT HAND-EDIT.\n"
      ";;; Single-source read-only `kont_model_t*` property FFI bindings (23 getters).\n\n"
      "(export\n")
    (for-each (lambda (sp) (emit out "  " (car sp) "\n")) +model-prop-ffi-specs+)
    (emit out ")\n\n(extern\n")
    (for-each (lambda (sp) (emit out "  " (car sp) "\n")) +model-prop-ffi-specs+)
    (emit out
      ")\n\n(begin-foreign\n"
      "  (c-declare \"#include \\\"kont_abi.h\\\"\")\n"
      "  (c-define-type kont_model_t \"kont_model_t\")\n"
      "  (c-define-type kont_model_t* (pointer kont_model_t))\n\n"
      "  (namespace (\"tao3k/kontinuum/csrc/ffi-model-props-gen#\"\n")
    (for-each (lambda (sp) (emit out "              " (car sp) "\n")) +model-prop-ffi-specs+)
    (emit out "              ))\n\n")
    (for-each
      (lambda (sp)
        (emit out "  (define " (car sp) " (c-lambda (kont_model_t*) " (caddr sp) " \"" (cadr sp) "\"))\n"))
      +model-prop-ffi-specs+)
    (emit out ")\n")
    (get-output-string out)))

(def (read-file-string path)
  (if (file-exists? path)
    (call-with-input-file path (lambda (p) (read-line p #f)))
    #f))

(def (write-file-string path content)
  (call-with-output-file path (lambda (p) (display content p))))

(def (main . args)
  (let* ((mode (if (and (pair? args) (string=? (car args) "--write")) 'write 'check))
         (targets
          (list (cons "csrc/include/kont_dag_flags_gen.h"  (gen-c-dag-flags-header))
                (cons "compiler/graph-ir/dag-flags-gen.ss" (gen-scheme-dag-flags))
                (cons "csrc/ffi-model-props-gen.ss"        (gen-ffi-model-props)))))
    (if (eq? mode 'write)
      (begin
        (for-each (lambda (kv)
                    (write-file-string (car kv) (cdr kv))
                    (displayln "[spec-gen] wrote " (car kv)))
                  targets)
        (displayln "SPEC_GEN_WRITE_OK (files=3 dag_flags=" (length +dag-flag-specs+)
                   " model_props=" (length +model-prop-ffi-specs+) ")"))
      (let ((drifted '()))
        (for-each (lambda (kv)
                    (let ((cur (read-file-string (car kv))))
                      (unless (and (string? cur) (string=? cur (cdr kv)))
                        (set! drifted (cons (car kv) drifted)))))
                  targets)
        (if (pair? drifted)
          (begin
            (for-each (lambda (p) (displayln "[spec-gen] DRIFT: " p)) (reverse drifted))
            (exit 1))
          (displayln "SPEC_GEN_CHECK_OK (files=3 dag_flags=" (length +dag-flag-specs+)
                     " model_props=" (length +model-prop-ffi-specs+) ")"))))))
