#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Build-Time Metal Shader Header Generator (ADR-0071 Pillar III):
;;;   Emits all 31 `.gerbil/runtime/generated/shaders_*.gen.h` headers directly
;;;   from validated `gpu-dsl` Scheme ASTs (write-if-changed so `-MMD` header
;;;   timestamps remain stable). Supports `--group=<ptq1|core|attn|quant|mla|all>`
;;;   for 5x parallel domain codegen (`dev/just/build.just`).

(import "../../kernel/tile-pipeline/features/msl-staging/shader-bundle-core.ss"
        (only-in :gerbil/expander import-module eval-syntax module-context-ns))

(def +bundle-dir+
  (path-normalize (path-expand "../../kernel/tile-pipeline"
                               (path-directory (this-source-file)))))

(def (%read-all-if-exists (path : :string))
  (and (file-exists? path)
       (call-with-input-file path (lambda (p) (read-line p #f)))))

(def (%write-if-changed! (path : :string) (content : :string)) => :boolean
  (let ((existing (%read-all-if-exists path)))
    (if (and (string? existing) (string=? existing content))
      #f
      (let ((tmp (string-append path ".tmp." (number->string (##os-getpid)))))
        (create-directory* (path-directory path))
        (call-with-output-file tmp (lambda (p) (display content p)))
        (rename-file tmp path)
        #t))))

(def (%emit-family! (out-dir : :string) (filename : :string)
                    (guard : :string) (ns-sym : :string)
                    (digest-sym : :string) (label : :string)
                    (thunk : :procedure))
  (let-values (((msl _dig hex n) (thunk)))
    (let* ((hdr (render-metal-shader-header guard ns-sym digest-sym label msl hex n))
           (dst (string-append out-dir "/" filename))
           (upd (%write-if-changed! dst hdr)))
      (displayln "[metal-shader-gen] " label ": " n " kernels digest=0x" hex
                 (if upd " (updated)" " (unchanged)")))))

(def (%emit-specs! (out-dir : :string) (mod-name : :string) (specs : :list))
  (let* ((mod-path (path-expand mod-name +bundle-dir+))
         (ctx      (import-module mod-path #t #t))
         (raw-ns   (module-context-ns ctx))
         (ns-str   (if (symbol? raw-ns) (symbol->string raw-ns) raw-ns)))
    (for-each
      (lambda (sp)
        (let* ((sym (string->symbol (string-append ns-str "#" (symbol->string (list-ref sp 5)))))
               (fn  (##global-var-ref (##make-global-var sym))))
          (%emit-family! out-dir
                         (list-ref sp 0) (list-ref sp 1) (list-ref sp 2)
                         (list-ref sp 3) (list-ref sp 4) fn)))
      specs)))

(def +ptq1-specs+
  '(("shaders_ptq1_s18_roofline.gen.h" "KONTINUUM_SHADERS_PTQ1_S18_ROOFLINE_GEN_H"
     "kKontinuumMslPtq1S18RooflinePart" "kKontinuumAstDigestPtq1S18Roofline"
     "ptq1_s18_roofline" emit-ptq1-s18-roofline-bundle)
    ("shaders_ptq1_s20_pretrans.gen.h" "KONTINUUM_SHADERS_PTQ1_S20_PRETRANS_GEN_H"
     "kKontinuumMslPtq1S20PretransPart" "kKontinuumAstDigestPtq1S20Pretrans"
     "ptq1_s20_pretrans" emit-ptq1-s20-pretrans-bundle)
    ("shaders_ptq1_x3_fast.gen.h" "KONTINUUM_SHADERS_PTQ1_X3_FAST_GEN_H"
     "kKontinuumMslPtq1X3FastPart" "kKontinuumAstDigestPtq1X3Fast"
     "ptq1_x3_fast" emit-ptq1-x3-fast-bundle)
    ("shaders_ptq1_x3_strict.gen.h" "KONTINUUM_SHADERS_PTQ1_X3_STRICT_GEN_H"
     "kKontinuumMslPtq1X3StrictPart" "kKontinuumAstDigestPtq1X3Strict"
     "ptq1_x3_strict" emit-ptq1-x3-strict-bundle)
    ("shaders_looped_depth.gen.h" "KONTINUUM_SHADERS_LOOPED_DEPTH_GEN_H"
     "kKontinuumMslLoopedDepthPart" "kKontinuumAstDigestLoopedDepth"
     "looped_depth" emit-looped-depth-bundle)
    ("shaders_hybrid_ssm.gen.h" "KONTINUUM_SHADERS_HYBRID_SSM_GEN_H"
     "kKontinuumMslHybridSsmPart" "kKontinuumAstDigestHybridSsm"
     "hybrid_ssm" emit-hybrid-ssm-bundle)
    ("shaders_hybrid_ssm_27b.gen.h" "KONTINUUM_SHADERS_HYBRID_SSM_27B_GEN_H"
     "kKontinuumMslHybridSsm27bPart" "kKontinuumAstDigestHybridSsm27b"
     "hybrid_ssm_27b" emit-hybrid-ssm-27b-bundle)
    ("shaders_q2t_bm8_fast.gen.h" "KONTINUUM_SHADERS_Q2T_BM8_FAST_GEN_H"
     "kKontinuumMslQ2tBm8FastSrc" "kKontinuumAstDigestQ2tBm8Fast"
     "q2t_bm8_fast" emit-q2t-bm8-fast-bundle)
    ("shaders_q2t_bm8_audit.gen.h" "KONTINUUM_SHADERS_Q2T_BM8_AUDIT_GEN_H"
     "kKontinuumMslQ2tBm8AuditSrc" "kKontinuumAstDigestQ2tBm8Audit"
     "q2t_bm8_audit" emit-q2t-bm8-audit-bundle)
    ("shaders_ptq1_b1_fast.gen.h" "KONTINUUM_SHADERS_PTQ1_B1_FAST_GEN_H"
     "kKontinuumMslPtq1B1FastPart" "kKontinuumAstDigestPtq1B1Fast"
     "ptq1_b1_fast" emit-ptq1-b1-fast-bundle)
    ("shaders_ptq1_fast.gen.h" "KONTINUUM_SHADERS_PTQ1_FAST_GEN_H"
     "kKontinuumMslPtq1FastPart" "kKontinuumAstDigestPtq1Fast"
     "ptq1_fast" emit-ptq1-fast-bundle)
    ("shaders_ptq1_amx.gen.h" "KONTINUUM_SHADERS_PTQ1_AMX_GEN_H"
     "kKontinuumMslPtq1AmxPart" "kKontinuumAstDigestPtq1Amx"
     "ptq1_amx" emit-ptq1-amx-bundle)))

(def +core-specs+
  '(("shaders_gemm.gen.h" "KONTINUUM_SHADERS_GEMM_GEN_H"
     "kKontinuumMslGemmPart" "kKontinuumAstDigestGemm"
     "gemm" emit-gemm-bundle)
    ("shaders_f16_gemm.gen.h" "KONTINUUM_SHADERS_F16_GEMM_GEN_H"
     "kKontinuumMslF16GemmPart" "kKontinuumAstDigestF16Gemm"
     "f16_gemm" emit-f16-gemm-bundle)
    ("shaders_decode_fast.gen.h" "KONTINUUM_SHADERS_DECODE_FAST_GEN_H"
     "kKontinuumMslDecodeFastPart" "kKontinuumAstDigestDecodeFast"
     "decode_fast" emit-decode-fast-bundle)
    ("shaders_p3b_decode.gen.h" "KONTINUUM_SHADERS_P3B_DECODE_GEN_H"
     "kKontinuumMslP3bDecodePart" "kKontinuumAstDigestP3bDecode"
     "p3b_decode" emit-p3b-decode-bundle)
    ("shaders_q2t.gen.h" "KONTINUUM_SHADERS_Q2T_GEN_H"
     "kKontinuumMslQ2tPart" "kKontinuumAstDigestQ2t"
     "q2t" emit-q2t-bundle)
    ("shaders_spec_tree.gen.h" "KONTINUUM_SHADERS_SPEC_TREE_GEN_H"
     "kKontinuumMslSpecTreePart" "kKontinuumAstDigestSpecTree"
     "spec_tree" emit-spec-tree-bundle)
    ("shaders_p3c_decode_bw.gen.h" "KONTINUUM_SHADERS_P3C_DECODE_BW_GEN_H"
     "kKontinuumMslP3cDecodeBwPart" "kKontinuumAstDigestP3cDecodeBw"
     "p3c_decode_bw" emit-p3c-decode-bw-bundle)
    ("shaders_idwr.gen.h" "KONTINUUM_SHADERS_IDWR_GEN_H"
     "kKontinuumMslIdwrPart" "kKontinuumAstDigestIdwr"
     "idwr" emit-idwr-bundle)))

(def +attn-specs+
  '(("shaders_attn.gen.h" "KONTINUUM_SHADERS_ATTN_GEN_H"
     "kKontinuumMslAttnPart" "kKontinuumAstDigestAttn"
     "attn" emit-attn-bundle)
    ("shaders_flash_gqa.gen.h" "KONTINUUM_SHADERS_FLASH_GQA_GEN_H"
     "kKontinuumMslFlashGqaPart" "kKontinuumAstDigestFlashGqa"
     "flash_gqa" emit-flash-gqa-bundle)
    ("shaders_lineage_gqa.gen.h" "KONTINUUM_SHADERS_LINEAGE_GQA_GEN_H"
     "kKontinuumMslLineageGqaPart" "kKontinuumAstDigestLineageGqa"
     "lineage_gqa" emit-lineage-gqa-bundle)
    ("shaders_flash_gqa_d256.gen.h" "KONTINUUM_SHADERS_FLASH_GQA_D256_GEN_H"
     "kKontinuumMslFlashGqaD256Part" "kKontinuumAstDigestFlashGqaD256"
     "flash_gqa_d256" emit-flash-gqa-d256-bundle)
    ("shaders_lineage_gqa_d256.gen.h" "KONTINUUM_SHADERS_LINEAGE_GQA_D256_GEN_H"
     "kKontinuumMslLineageGqaD256Part" "kKontinuumAstDigestLineageGqaD256"
     "lineage_gqa_d256" emit-lineage-gqa-d256-bundle)))

(def +quant-specs+
  '(("shaders_dequant_traits.gen.h" "KONTINUUM_SHADERS_DEQUANT_TRAITS_GEN_H"
     "kKontinuumMslDequantTraitsPart" "kKontinuumAstDigestDequantTraits"
     "dequant_traits" emit-dequant-traits-bundle)
    ("shaders_quant_ext.gen.h" "KONTINUUM_SHADERS_QUANT_EXT_GEN_H"
     "kKontinuumMslQuantExtPart" "kKontinuumAstDigestQuantExt"
     "quant_ext" emit-quant-ext-bundle)
    ("shaders_fused_ext.gen.h" "KONTINUUM_SHADERS_FUSED_EXT_GEN_H"
     "kKontinuumMslFusedExtPart" "kKontinuumAstDigestFusedExt"
     "fused_ext" emit-fused-ext-bundle)
    ("shaders_fused_p3.gen.h" "KONTINUUM_SHADERS_FUSED_P3_GEN_H"
     "kKontinuumMslFusedP3Part" "kKontinuumAstDigestFusedP3"
     "fused_p3" emit-fused-p3-bundle)))

(def +mla-specs+
  '(("shaders_mla_moe.gen.h" "KONTINUUM_SHADERS_MLA_MOE_GEN_H"
     "kKontinuumMslMlaMoePart" "kKontinuumAstDigestMlaMoe"
     "mla_moe" emit-mla-moe-bundle)
    ("shaders_moe_router.gen.h" "KONTINUUM_SHADERS_MOE_ROUTER_GEN_H"
     "kKontinuumMslMoeRouterPart" "kKontinuumAstDigestMoeRouter"
     "moe_router" emit-moe-router-bundle)
    ("shaders_mla_amx.gen.h" "KONTINUUM_SHADERS_MLA_AMX_GEN_H"
     "kKontinuumMslMlaAmxPart" "kKontinuumAstDigestMlaAmx"
     "mla_amx" emit-mla-amx-bundle)
    ("shaders_moe_fused.gen.h" "KONTINUUM_SHADERS_MOE_FUSED_GEN_H"
     "kKontinuumMslMoeFusedPart" "kKontinuumAstDigestMoeFused"
     "moe_fused" emit-moe-fused-bundle)
    ("shaders_qwen4_moe.gen.h" "KONTINUUM_SHADERS_QWEN4_MOE_GEN_H"
     "kKontinuumMslQwen4MoePart" "kKontinuumAstDigestQwen4Moe"
     "qwen4_moe" emit-qwen4-moe-bundle)))

(def +vpt-specs+
  '(("shaders_vpt_moe.gen.h" "KONTINUUM_SHADERS_VPT_MOE_GEN_H"
     "kKontinuumMslVptMoePart" "kKontinuumAstDigestVptMoe"
     "vpt_moe" emit-vpt-moe-bundle)))

(def (%run-group! (out-dir : :string) (grp : :string))
  (cond
   ((string=? grp "ptq1")  (%emit-specs! out-dir "features/shader-bundles/shader-bundles-unary-quant.ss" +ptq1-specs+))
   ((string=? grp "core")  (%emit-specs! out-dir "features/shader-bundles/shader-bundles-core.ss" +core-specs+))
   ((string=? grp "attn")  (%emit-specs! out-dir "features/shader-bundles/shader-bundles-attn.ss" +attn-specs+))
   ((string=? grp "quant") (%emit-specs! out-dir "features/shader-bundles/shader-bundles-quant.ss" +quant-specs+))
   ((string=? grp "mla")   (%emit-specs! out-dir "features/shader-bundles/shader-bundles-mla.ss" +mla-specs+))
   ((string=? grp "vpt")   (%emit-specs! out-dir "features/vpt-shaders/shader-bundles-vpt.ss" +vpt-specs+))
   ((string=? grp "all")
    (%run-group! out-dir "ptq1")
    (%run-group! out-dir "core")
    (%run-group! out-dir "attn")
    (%run-group! out-dir "quant")
    (%run-group! out-dir "mla")
    (%run-group! out-dir "vpt"))
   (else (error "metal-shader-gen: unknown --group" grp))))

(def (main . args)
  (let ((out-dir ".gerbil/runtime/generated")
        (group   "all"))
    (for-each
      (lambda (a)
        (cond
         ((and (>= (string-length a) 8)
               (string=? (substring a 0 8) "--group="))
          (set! group (substring a 8 (string-length a))))
         (else (set! out-dir a))))
      args)
    (create-directory* out-dir)
    (%run-group! out-dir group)))
