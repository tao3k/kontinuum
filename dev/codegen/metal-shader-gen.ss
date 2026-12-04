#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Build-Time Metal Shader Header Generator (ADR-0071 Pillar III):
;;;   Emits `.gerbil/runtime/generated/shaders_ptq1_{s18_roofline,x3_fast}.gen.h`
;;;   directly from our validated `gpu-dsl` Scheme ASTs (write-if-changed so
;;;   `-MMD` header timestamps remain stable on no-op builds).

(import :tao3k/kontinuum/kernel/tile-pipeline/shader-bundles)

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

(def (main . args)
  (let ((out-dir (if (pair? args) (car args) ".gerbil/runtime/generated")))
    (create-directory* out-dir)
    (let-values (((msl18 _d18 hex18 n18) (emit-ptq1-s18-roofline-bundle))
                 ((mslxf _dxf hexxf nxf) (emit-ptq1-x3-fast-bundle)))
      (let* ((h18 (render-metal-shader-header
                    "KONTINUUM_SHADERS_PTQ1_S18_ROOFLINE_GEN_H"
                    "kKontinuumMslPtq1S18RooflinePart"
                    "kKontinuumAstDigestPtq1S18Roofline"
                    "ptq1_s18_roofline"
                    msl18 hex18 n18))
             (hxf (render-metal-shader-header
                    "KONTINUUM_SHADERS_PTQ1_X3_FAST_GEN_H"
                    "kKontinuumMslPtq1X3FastPart"
                    "kKontinuumAstDigestPtq1X3Fast"
                    "ptq1_x3_fast"
                    mslxf hexxf nxf))
             (p18 (string-append out-dir "/shaders_ptq1_s18_roofline.gen.h"))
             (pxf (string-append out-dir "/shaders_ptq1_x3_fast.gen.h"))
             (w18 (%write-if-changed! p18 h18))
             (wxf (%write-if-changed! pxf hxf)))
        (displayln "[metal-shader-gen] ptq1_s18_roofline: " n18 " kernels digest=0x" hex18
                   (if w18 " (updated)" " (unchanged)"))
        (displayln "[metal-shader-gen] ptq1_x3_fast: " nxf " kernels digest=0x" hexxf
                   (if wxf " (updated)" " (unchanged)"))))))
