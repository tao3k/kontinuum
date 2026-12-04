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

    (test-case "REQ-SINGLE-SOURCE-KERNEL-CODEGEN: LITERAL ZERO hand-written Metal MSL & live 31-family AST digest parity"
      ;; PERMANENT FAIL-CLOSED INVARIANT: `csrc/backends/metal/` MUST contain ZERO hand-written `shaders_*.h` files!
      (let ((handwritten
              (filter (lambda (f)
                        (and (>= (string-length f) 10)
                             (string=? (substring f 0 8) "shaders_")
                             (string=? (substring f (- (string-length f) 2) (string-length f)) ".h")))
                      (directory-files "csrc/backends/metal"))))
        (check handwritten => '()))
      ;; All 31 single-source Scheme CST bundles emit exact kernel counts and match C11 compiled digests bit-for-bit:
      (let ((families
              (list
                (list "ptq1_s18_roofline" emit-ptq1-s18-roofline-bundle 7)
                (list "ptq1_x3_fast"      emit-ptq1-x3-fast-bundle      12)
                (list "ptq1_x3_strict"    emit-ptq1-x3-strict-bundle    10)
                (list "looped_depth"      emit-looped-depth-bundle      18)
                (list "hybrid_ssm"        emit-hybrid-ssm-bundle        4)
                (list "hybrid_ssm_27b"    emit-hybrid-ssm-27b-bundle    5)
                (list "q2t_bm8_fast"      emit-q2t-bm8-fast-bundle      1)
                (list "q2t_bm8_audit"     emit-q2t-bm8-audit-bundle     1)
                (list "ptq1_b1_fast"      emit-ptq1-b1-fast-bundle      9)
                (list "ptq1_fast"         emit-ptq1-fast-bundle         9)
                (list "ptq1_amx"          emit-ptq1-amx-bundle          4)
                (list "gemm"              emit-gemm-bundle              15)
                (list "f16_gemm"          emit-f16-gemm-bundle          10)
                (list "decode_fast"       emit-decode-fast-bundle       21)
                (list "p3b_decode"        emit-p3b-decode-bundle        8)
                (list "q2t"               emit-q2t-bundle               13)
                (list "spec_tree"         emit-spec-tree-bundle         4)
                (list "p3c_decode_bw"     emit-p3c-decode-bw-bundle     1)
                (list "attn"              emit-attn-bundle              11)
                (list "flash_gqa"         emit-flash-gqa-bundle         9)
                (list "lineage_gqa"       emit-lineage-gqa-bundle       8)
                (list "flash_gqa_d256"    emit-flash-gqa-d256-bundle    10)
                (list "lineage_gqa_d256"  emit-lineage-gqa-d256-bundle  9)
                (list "dequant_traits"    emit-dequant-traits-bundle    0)
                (list "quant_ext"         emit-quant-ext-bundle         50)
                (list "fused_ext"         emit-fused-ext-bundle         35)
                (list "fused_p3"          emit-fused-p3-bundle          4)
                (list "mla_moe"           emit-mla-moe-bundle           7)
                (list "moe_router"        emit-moe-router-bundle        13)
                (list "mla_amx"           emit-mla-amx-bundle           20)
                (list "moe_fused"         emit-moe-fused-bundle         31)))
            (metal-live? (> (c-kont-metal-generated-shader-digest "gemm") 0)))
        (check (length families) => 31)
        (for-each
          (lambda (spec)
            (let ((name (car spec)) (thunk (cadr spec)) (want-n (caddr spec)))
              (let-values (((_msl dig _hex n) (thunk)))
                (check n => want-n)
                (check (> dig 0) => #t)
                (when metal-live?
                  (check (c-kont-metal-generated-shader-digest name) => dig)))))
          families)
        (check (c-kont-metal-generated-shader-digest "unknown_family") => 0)))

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
