#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Build-Time Metal Shader Header Generator (ADR-0071 Pillar III):
;;;   Emits `.gerbil/runtime/generated/shaders_{ptq1_s18_roofline,ptq1_x3_fast,
;;;   ptq1_x3_strict,looped_depth}.gen.h` directly from our validated `gpu-dsl`
;;;   Scheme ASTs (write-if-changed so `-MMD` header timestamps remain stable).

(import "../../kernel/tile-pipeline/shader-bundles.ss")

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

(def (main . args)
  (let ((out-dir (if (pair? args) (car args) ".gerbil/runtime/generated")))
    (create-directory* out-dir)
    (%emit-family! out-dir "shaders_ptq1_s18_roofline.gen.h"
                   "KONTINUUM_SHADERS_PTQ1_S18_ROOFLINE_GEN_H"
                   "kKontinuumMslPtq1S18RooflinePart"
                   "kKontinuumAstDigestPtq1S18Roofline"
                   "ptq1_s18_roofline" emit-ptq1-s18-roofline-bundle)
    (%emit-family! out-dir "shaders_ptq1_x3_fast.gen.h"
                   "KONTINUUM_SHADERS_PTQ1_X3_FAST_GEN_H"
                   "kKontinuumMslPtq1X3FastPart"
                   "kKontinuumAstDigestPtq1X3Fast"
                   "ptq1_x3_fast" emit-ptq1-x3-fast-bundle)
    (%emit-family! out-dir "shaders_ptq1_x3_strict.gen.h"
                   "KONTINUUM_SHADERS_PTQ1_X3_STRICT_GEN_H"
                   "kKontinuumMslPtq1X3StrictPart"
                   "kKontinuumAstDigestPtq1X3Strict"
                   "ptq1_x3_strict" emit-ptq1-x3-strict-bundle)
    (%emit-family! out-dir "shaders_looped_depth.gen.h"
                   "KONTINUUM_SHADERS_LOOPED_DEPTH_GEN_H"
                   "kKontinuumMslLoopedDepthPart"
                   "kKontinuumAstDigestLoopedDepth"
                   "looped_depth" emit-looped-depth-bundle)
    (%emit-family! out-dir "shaders_hybrid_ssm.gen.h"
                   "KONTINUUM_SHADERS_HYBRID_SSM_GEN_H"
                   "kKontinuumMslHybridSsmPart"
                   "kKontinuumAstDigestHybridSsm"
                   "hybrid_ssm" emit-hybrid-ssm-bundle)
    (%emit-family! out-dir "shaders_hybrid_ssm_27b.gen.h"
                   "KONTINUUM_SHADERS_HYBRID_SSM_27B_GEN_H"
                   "kKontinuumMslHybridSsm27bPart"
                   "kKontinuumAstDigestHybridSsm27b"
                   "hybrid_ssm_27b" emit-hybrid-ssm-27b-bundle)
    (%emit-family! out-dir "shaders_q2t_bm8_fast.gen.h"
                   "KONTINUUM_SHADERS_Q2T_BM8_FAST_GEN_H"
                   "kKontinuumMslQ2tBm8FastSrc"
                   "kKontinuumAstDigestQ2tBm8Fast"
                   "q2t_bm8_fast" emit-q2t-bm8-fast-bundle)
    (%emit-family! out-dir "shaders_q2t_bm8_audit.gen.h"
                   "KONTINUUM_SHADERS_Q2T_BM8_AUDIT_GEN_H"
                   "kKontinuumMslQ2tBm8AuditSrc"
                   "kKontinuumAstDigestQ2tBm8Audit"
                   "q2t_bm8_audit" emit-q2t-bm8-audit-bundle)
    (%emit-family! out-dir "shaders_ptq1_b1_fast.gen.h"
                   "KONTINUUM_SHADERS_PTQ1_B1_FAST_GEN_H"
                   "kKontinuumMslPtq1B1FastPart"
                   "kKontinuumAstDigestPtq1B1Fast"
                   "ptq1_b1_fast" emit-ptq1-b1-fast-bundle)
    (%emit-family! out-dir "shaders_ptq1_fast.gen.h"
                   "KONTINUUM_SHADERS_PTQ1_FAST_GEN_H"
                   "kKontinuumMslPtq1FastPart"
                   "kKontinuumAstDigestPtq1Fast"
                   "ptq1_fast" emit-ptq1-fast-bundle)
    (%emit-family! out-dir "shaders_ptq1_amx.gen.h"
                   "KONTINUUM_SHADERS_PTQ1_AMX_GEN_H"
                   "kKontinuumMslPtq1AmxPart"
                   "kKontinuumAstDigestPtq1Amx"
                   "ptq1_amx" emit-ptq1-amx-bundle)))
