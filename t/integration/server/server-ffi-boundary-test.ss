;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0071 & Lever E Permanent Architectural Regression Gate (`server-ffi-boundary-test.ss`):
;;;   1. `REQ-DOMAIN-DECOUPLED-FFI`: 0 umbrella `:tao3k/kontinuum/csrc/ffi` imports
;;;      in `server/`, `bin/kontinuum-serve.ss`, or transitive server-lib core files;
;;;      `smp-pool.ss` decoupled from `ffi-verify`; every `csrc/include/kont_abi*.h`
;;;      strictly `< 600` lines (`< 800` ADR-0071 ceiling).
;;;   2. `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`: `shadow_handwritten_count == 0` for
;;;      retired `shaders_ptq1_s18_roofline.h` & `shaders_ptq1_x3_fast.h`, plus live
;;;      C11 <-> Scheme `activeShaderDigest == generatedAstDigest` bit-exact parity.
;;;   3. `REQ-NO-UNWIRED-HOTPATH-SILOS`: `pareto-kdt-governor`, `dual-slot-pipeline`,
;;;      and `moe-strata-cache` are wired into BOTH `bin/kontinuum-serve.ss` AND
;;;      `server/scheduler-core.ss` and pass live lifecycle/wave smoke verification.

(import :std/test
        :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/kernel/tile-pipeline/shader-bundles
        :tao3k/kontinuum/server/pareto-kdt-governor
        :tao3k/kontinuum/server/dual-slot-pipeline
        :tao3k/kontinuum/server/moe-strata-cache)
(export server-ffi-boundary-test)

(def (%strip-comment (line : :string)) => :string
  (let ((n (string-length line)))
    (let lp ((i 0) (in-str? #f) (esc? #f))
      (cond
       ((>= i n) line)
       (esc? (lp (+ i 1) in-str? #f))
       ((and in-str? (char=? (string-ref line i) #\\)) (lp (+ i 1) #t #t))
       ((char=? (string-ref line i) #\") (lp (+ i 1) (not in-str?) #f))
       ((and (not in-str?) (char=? (string-ref line i) #\;)) (substring line 0 i))
       (else (lp (+ i 1) in-str? #f))))))

(def (%file-has-exact-import? (path : :string) (mod : :string)) => :boolean
  (let ((mlen (string-length mod)))
    (call-with-input-file path
      (lambda (p)
        (let lp ()
          (let ((ln (read-line p)))
            (if (eof-object? ln)
              #f
              (let* ((code (%strip-comment ln))
                     (len  (string-length code)))
                (let scan ((i 0))
                  (if (> (+ i mlen) len)
                    (lp)
                    (if (and (string=? (substring code i (+ i mlen)) mod)
                             (or (= (+ i mlen) len)
                                 (let ((ch (string-ref code (+ i mlen))))
                                   (or (char-whitespace? ch) (char=? ch #\))))))
                      #t
                      (scan (+ i 1)))))))))))))

(def (%collect-ss (dir : :string)) => :list
  (let lp ((xs (directory-files dir)) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((name (car xs))
             (full (string-append dir "/" name)))
        (cond
         ((eq? (file-type full) 'directory)
          (lp (cdr xs) (append (reverse (%collect-ss full)) acc)))
         ((and (> (string-length name) 3)
               (string=? (substring name (- (string-length name) 3) (string-length name)) ".ss"))
          (lp (cdr xs) (cons full acc)))
         (else (lp (cdr xs) acc)))))))

(def (%count-importers (files : :list) (mod : :string)) => :fixnum
  (length (filter (lambda (f) (%file-has-exact-import? f mod)) files)))

(def (%count-file-lines (path : :string)) => :fixnum
  (call-with-input-file path
    (lambda (p)
      (let lp ((n 0))
        (if (eof-object? (read-line p)) n (lp (+ n 1)))))))

(def server-ffi-boundary-test
  (test-suite "ADR-0071 & Lever E: Domain FFI, Single-Source Metal Codegen & Anti-Silo Hot-Path Gates"
    (test-case "REQ-DOMAIN-DECOUPLED-FFI: 0 umbrella FFI imports, smp-pool decoupled & kont_abi*.h < 600L"
      (let* ((srv-files (%collect-ss "server"))
             (all-files (append '("bin/kontinuum-serve.ss"
                                  "runtime/evolution/engine.ss"
                                  "compiler/contract-decoder/dfa-compiler.ss")
                                srv-files))
             (offenders (filter (lambda (f) (%file-has-exact-import? f ":tao3k/kontinuum/csrc/ffi"))
                                all-files))
             (abi-files (filter (lambda (f)
                                  (and (>= (string-length f) 10)
                                       (string=? (substring f 0 8) "kont_abi")
                                       (string=? (substring f (- (string-length f) 2) (string-length f)) ".h")))
                                (directory-files "csrc/include"))))
        (check (> (length srv-files) 40) => #t)
        (check offenders => '())
        (check (%file-has-exact-import? "server/smp-pool.ss" ":tao3k/kontinuum/csrc/ffi-verify") => #f)
        ;; Domain FFI fanout budgets (preventing future umbrella re-coupling):
        (check (<= (%count-importers srv-files ":tao3k/kontinuum/csrc/ffi-platform") 3) => #t)
        (check (<= (%count-importers srv-files ":tao3k/kontinuum/csrc/ffi-verify") 5) => #t)
        (check (<= (%count-importers srv-files ":tao3k/kontinuum/csrc/ffi-looped") 25) => #t)
        ;; ADR-0071 Step 0 (`maxAbiHeaderLines < 800`, strict `< 600` budget):
        (check (>= (length abi-files) 4) => #t)
        (for-each
          (lambda (h)
            (check (< (%count-file-lines (string-append "csrc/include/" h)) 600) => #t))
          abi-files)))

    (test-case "REQ-SINGLE-SOURCE-KERNEL-CODEGEN: shadow_handwritten_count == 0 & live AST digest parity"
      ;; Legacy hand-written shadow headers MUST stay physically deleted (Waves 1..4, -5,841 LOC, ZERO shaders_ptq1_*.h):
      (for-each
        (lambda (retired) (check (file-exists? retired) => #f))
        '("csrc/backends/metal/shaders_ptq1_s18_roofline.h"
          "csrc/backends/metal/shaders_ptq1_x3_fast.h"
          "csrc/backends/metal/shaders_ptq1_x3_strict.h"
          "csrc/backends/metal/shaders_looped_depth.h"
          "csrc/backends/metal/shaders_hybrid_ssm.h"
          "csrc/backends/metal/shaders_hybrid_ssm_27b.h"
          "csrc/backends/metal/shaders_q2t_bm8.h"
          "csrc/backends/metal/shaders_ptq1_b1_fast.h"
          "csrc/backends/metal/shaders_ptq1_fast.h"
          "csrc/backends/metal/shaders_ptq1_amx.h"))
      ;; Single-source Scheme AST bundles emit exact 80 kernels across 11 generated headers and match C11 compiled digests:
      (let-values (((_m18 d18 _h18 n18) (emit-ptq1-s18-roofline-bundle))
                   ((_mxf dxf _hxf nxf) (emit-ptq1-x3-fast-bundle))
                   ((_mxs dxs _hxs nxs) (emit-ptq1-x3-strict-bundle))
                   ((_mld dld _hld nld) (emit-looped-depth-bundle))
                   ((_mhs dhs _hhs nhs) (emit-hybrid-ssm-bundle))
                   ((_mh2 dh2 _hh2 nh2) (emit-hybrid-ssm-27b-bundle))
                   ((_mqf dqf _hqf nqf) (emit-q2t-bm8-fast-bundle))
                   ((_mqa dqa _hqa nqa) (emit-q2t-bm8-audit-bundle))
                   ((_mb1 db1 _hb1 nb1) (emit-ptq1-b1-fast-bundle))
                   ((_mpf dpf _hpf npf) (emit-ptq1-fast-bundle))
                   ((_mpa dpa _hpa npa) (emit-ptq1-amx-bundle)))
        (check (list n18 nxf nxs nld nhs nh2 nqf nqa nb1 npf npa) => '(7 12 10 18 4 5 1 1 9 9 4))
        (for-each (lambda (d) (check (> d 0) => #t))
                  (list d18 dxf dxs dld dhs dh2 dqf dqa db1 dpf dpa))
        (let ((c18 (c-kont-metal-generated-shader-digest "ptq1_s18_roofline"))
              (cxf (c-kont-metal-generated-shader-digest "ptq1_x3_fast"))
              (cxs (c-kont-metal-generated-shader-digest "ptq1_x3_strict"))
              (cld (c-kont-metal-generated-shader-digest "looped_depth"))
              (chs (c-kont-metal-generated-shader-digest "hybrid_ssm"))
              (ch2 (c-kont-metal-generated-shader-digest "hybrid_ssm_27b"))
              (cqf (c-kont-metal-generated-shader-digest "q2t_bm8_fast"))
              (cqa (c-kont-metal-generated-shader-digest "q2t_bm8_audit"))
              (cb1 (c-kont-metal-generated-shader-digest "ptq1_b1_fast"))
              (cpf (c-kont-metal-generated-shader-digest "ptq1_fast"))
              (cpa (c-kont-metal-generated-shader-digest "ptq1_amx")))
          ;; On Apple Silicon Metal builds, every compiled shader digest MUST equal Scheme AST digest bit-for-bit:
          (when (> c18 0)
            (check (list c18 cxf cxs cld chs ch2 cqf cqa cb1 cpf cpa)
                   => (list d18 dxf dxs dld dhs dh2 dqf dqa db1 dpf dpa)))
          (check (c-kont-metal-generated-shader-digest "unknown_family") => 0))))

    (test-case "REQ-NO-UNWIRED-HOTPATH-SILOS: governor, dual-slot & moe-strata wired in live HTTP server & scheduler"
      (for-each
        (lambda (mod)
          (check (%file-has-exact-import? "bin/kontinuum-serve.ss" mod) => #t)
          (check (%file-has-exact-import? "server/scheduler-core.ss" mod) => #t))
        '(":tao3k/kontinuum/server/pareto-kdt-governor"
          ":tao3k/kontinuum/server/dual-slot-pipeline"
          ":tao3k/kontinuum/server/moe-strata-cache"))
      ;; Live lifecycle & wave execution smoke test for all 3 controllers:
      (install-live-pareto-kdt-governor! "metal" #f)
      (check (> (live-pareto-kdt-observe-wave! 16 1570) 0) => #t)
      (check (hash-get (pareto-kdt-governor-telemetry) "live_wired") => #t)
      (check (shutdown-live-pareto-kdt-governor!) => 'stopped)

      (let ((p (ensure-default-dual-slot-pipeline!)))
        (check (dual-slot-live-begin! p 0) => #t)
        (check (dual-slot-live-exec! p 0 #f) => #t)
        (check (dual-slot-live-retire! p 0) => #t)
        (check (hash-get (dual-slot-pipeline-telemetry) "hot_path_wired") => #t)
        (shutdown-default-dual-slot-pipeline!))

      (install-live-moe-strata-cache! 4 8 2)
      (check (live-moe-strata-wave-step! 0 2) => #t)
      (check (hash-get (live-moe-strata-telemetry) "live_wired") => #t)
      (check (shutdown-live-moe-strata-cache!) => 'stopped))

    (test-case "Build driver & Justfile enforce fail-closed FFI guard, dirty-closure pre-filter, -MMD, CAS .o, single-source codegen & serve-dev"
      (let ((drv   (call-with-input-file "dev/build-smp-serve.ss" (lambda (p) (read-line p #f))))
            (bjust (call-with-input-file "dev/just/build.just"    (lambda (p) (read-line p #f))))
            (sjust (call-with-input-file "dev/just/serve.just"    (lambda (p) (read-line p #f)))))
        (check (not (not (string-contains drv "assert-no-server-umbrella-ffi-imports!"))) => #t)
        (check (not (not (string-contains drv "%compute-dirty-modules"))) => #t)
        (check (not (not (string-contains bjust "generate-metal-shaders"))) => #t)
        (check (not (not (string-contains bjust "-MMD -MF"))) => #t)
        (check (not (not (string-contains bjust ".cache/cc-obj"))) => #t)
        (check (not (not (string-contains sjust "serve-dev"))) => #t)))))
