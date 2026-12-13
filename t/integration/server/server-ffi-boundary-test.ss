;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0071 & Lever E Permanent Architectural Regression Gate (`server-ffi-boundary-test.ss`):
;;;   1. `REQ-DOMAIN-DECOUPLED-FFI`: 0 umbrella `:tao3k/kontinuum/csrc/ffi` imports
;;;      in `server/`, `bin/kontinuum-serve.ss`, or transitive server-lib core files;
;;;      `fanout-pool.ss` decoupled from `ffi-verify`; every `csrc/include/kont_abi*.h`
;;;      strictly `< 600` lines (`< 800` ADR-0071 ceiling).
;;;   2. `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`: `shadow_handwritten_count == 0` for
;;;      retired `shaders_ptq1_s18_roofline.h` & `shaders_ptq1_x3_fast.h`, plus live
;;;      C11 <-> Scheme `activeShaderDigest == generatedAstDigest` bit-exact parity.
;;;   3. `REQ-NO-UNWIRED-HOTPATH-SILOS`: `pareto-kdt-governor`, `dual-slot-pipeline`,
;;;      and `moe-strata-cache` are wired into BOTH `bin/kontinuum-serve.ss` AND
;;;      `server/scheduler-plane/scheduler-core.ss` and pass live lifecycle/wave smoke verification.

(import :std/test
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache)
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

(def (%trim (s : :string)) => :string
  (let* ((n (string-length s))
         (a (let lp ((i 0))
              (if (and (< i n) (char-whitespace? (string-ref s i))) (lp (+ i 1)) i)))
         (b (let lp ((i n))
              (if (and (> i a) (char-whitespace? (string-ref s (- i 1)))) (lp (- i 1)) i))))
    (substring s a b)))

(def (%read-gen-header-digest-and-count (path : :string))
  (let ((dig #f) (cnt #f))
    (call-with-input-file path
      (lambda (p)
        (let lp ((i 0))
          (when (< i 20)
            (let ((ln (read-line p)))
              (unless (eof-object? ln)
                (let ((p-fam (string-contains ln "kernels)")))
                  (when p-fam
                    (let* ((open (let scan ((k p-fam))
                                   (cond ((< k 0) #f)
                                         ((char=? (string-ref ln k) #\() k)
                                         (else (scan (- k 1)))))))
                      (when open
                        (set! cnt (string->number (%trim (substring ln (+ open 1) p-fam))))))))
                (let ((p-dig (string-contains ln "AST FNV-1a 64-bit digest: 0x")))
                  (when p-dig
                    (let ((hex (%trim (substring ln (+ p-dig 28) (string-length ln)))))
                      (set! dig (string->number hex 16)))))
                (lp (+ i 1))))))))
    (values dig cnt)))

(def server-ffi-boundary-test
  (test-suite "ADR-0071 & Lever E: Domain FFI, Single-Source Metal Codegen & Anti-Silo Hot-Path Gates"
    (test-case "REQ-DOMAIN-DECOUPLED-FFI: 0 umbrella FFI imports, fanout-pool decoupled & kont_abi*.h < 600L"
      (let* ((srv-files (%collect-ss "server"))
             (all-files (append '("server/http-plane/kontinuum-serve.ss"
                                  "runtime/evolution/device-eval-bridge.ss"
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
        (check (%file-has-exact-import? "runtime/concurrency/features/actor-worker-pool/pool.ss" ":tao3k/kontinuum/csrc/ffi-verify") => #f)
        ;; Domain FFI fanout budgets (preventing future umbrella re-coupling;
        ;; excludes `kontinuum-serve.ss` entrypoint moved from top-level `bin/`):
        (let ((srv-lib-files (filter (lambda (f) (not (string=? f "server/http-plane/kontinuum-serve.ss")))
                                     srv-files)))
          (check (<= (%count-importers srv-lib-files ":tao3k/kontinuum/csrc/ffi-platform") 3) => #t)
          (check (= (%count-importers srv-lib-files ":tao3k/kontinuum/csrc/ffi-verify") 0) => #t)
          (check (= (%count-importers srv-lib-files ":tao3k/kontinuum/csrc/ffi-looped") 0) => #t)
          (check (= (%count-importers srv-lib-files ":tao3k/kontinuum/csrc/ffi-engine") 0) => #t))
        ;; ADR-0071 & ADR-0204: ZERO `kont_abi*.h` headers remain (pure-Scheme BPE + blind GPU ABI):
        (check (length abi-files) => 0)
        ;; Stage XXIII permanent server modularity guard: ZERO `server/**/*.ss` files >= 800 lines:
        (check (filter (lambda (f) (>= (%count-file-lines f) 800)) srv-files) => '())))

    (test-case "REQ-SINGLE-SOURCE-KERNEL-CODEGEN: LITERAL ZERO hand-written Metal MSL & live 31-family AST digest parity"
      ;; PERMANENT FAIL-CLOSED INVARIANT: `csrc/backends/metal/` MUST contain ZERO hand-written `shaders_*.h` files!
      (let ((handwritten
              (filter (lambda (f)
                        (and (>= (string-length f) 10)
                             (string=? (substring f 0 8) "shaders_")
                             (string=? (substring f (- (string-length f) 2) (string-length f)) ".h")))
                      (directory-files "csrc/backends/metal"))))
        (check handwritten => '()))
      ;; All 31 generated single-source CST headers match expected kernel counts & live C11 compiled digests bit-for-bit:
      (let ((families
              '(("ptq1_s18_roofline" 7)
                ("ptq1_s20_pretrans" 6)
                ("ptq1_x3_fast"      12)
                ("ptq1_x3_strict"    10)
                ("looped_depth"      18)
                ("hybrid_ssm"        4)
                ("hybrid_ssm_27b"    5)
                ("q2t_bm8_fast"      1)
                ("q2t_bm8_audit"     1)
                ("ptq1_b1_fast"      9)
                ("ptq1_fast"         9)
                ("ptq1_amx"          4)
                ("gemm"              15)
                ("f16_gemm"          10)
                ("decode_fast"       24)
                ("p3b_decode"        8)
                ("q2t"               13)
                ("spec_tree"         4)
                ("p3c_decode_bw"     1)
                ("attn"              14)
                ("flash_gqa"         14)
                ("lineage_gqa"       8)
                ("flash_gqa_d256"    10)
                ("lineage_gqa_d256"  9)
                ("dequant_traits"    0)
                ("quant_ext"         56)
                ("fused_ext"         40)
                ("fused_p3"          4)
                ("mla_moe"           7)
                ("moe_router"        13)
                ("mla_amx"           20)
                ("moe_fused"         32)
                ("qwen4_moe"         17)))
            (metal-live? (> (c-kont-metal-generated-shader-digest "gemm") 0)))
        (check (length families) => 33)
        (for-each
          (lambda (spec)
            (let* ((name   (car spec))
                   (want-n (cadr spec))
                   (hdr    (string-append ".gerbil/runtime/generated/shaders_" name ".gen.h")))
              (when (file-exists? hdr)
                (let-values (((dig n) (%read-gen-header-digest-and-count hdr)))
                  (check n => want-n)
                  (check (and (integer? dig) (> dig 0)) => #t)
                  (when metal-live?
                    (check (c-kont-metal-generated-shader-digest name) => dig))))))
          families)
        (check (c-kont-metal-generated-shader-digest "unknown_family") => 0)))

    (test-case "REQ-NO-UNWIRED-HOTPATH-SILOS: governor, dual-slot & moe-strata wired in live HTTP server & scheduler"
      (for-each
        (lambda (mod)
          (check (%file-has-exact-import? "server/http-plane/kontinuum-serve.ss" mod) => #t)
          (check (%file-has-exact-import? "server/scheduler-plane/scheduler-core.ss" mod) => #t))
        '(":tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor"
          ":tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline"
          ":tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache"))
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

      (install-moe-strata-cache! 4 8 2)
      (check (moe-strata-wave-step! 0 2) => #t)
      (check (hash-get (moe-strata-telemetry) "wired") => #t)
      (check (shutdown-moe-strata-cache!) => 'stopped))

    (test-case "Root build.ss & Justfile enforce Yuanxu Server __std-make-spec projection, FFI guard, defbuild-script, -MMD, native gerbil build, single-source codegen & serve-dev"
      (check (file-exists? "dev/build-fanout-serve.ss") => #f)
      (check (file-exists? "dev/build-kontinuum.ss") => #f)
      (let ((drv   (call-with-input-file "build.ss"             (lambda (p) (read-line p #f))))
            (bjust (call-with-input-file "dev/just/build.just"  (lambda (p) (read-line p #f))))
            (sjust (call-with-input-file "dev/just/serve.just"  (lambda (p) (read-line p #f))))
            (srv-files (%collect-ss "server")))
        (check (not (not (string-contains drv "assert-no-server-umbrella-ffi-imports!"))) => #t)
        (check (not (not (string-contains drv "__std-make-spec"))) => #t)
        (check (not (not (string-contains drv "defbuild-script"))) => #t)
        (check (string-contains drv "+server-lib-modules+") => #f)
        (check (filter (lambda (f) (%file-has-exact-import? f ":tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/shader-bundles"))
                       (cons "server/http-plane/kontinuum-serve.ss" srv-files)) => '())
        (check (not (not (string-contains bjust "generate-metal-shaders"))) => #t)
        (check (not (not (string-contains bjust "-MMD -MF"))) => #t)
        (check (not (not (string-contains bjust "gerbil build"))) => #t)
        (check (not (not (string-contains bjust "gerbil deps --install"))) => #t)
        (check (string-contains bjust "prepare-store") => #f)
        (check (string-contains bjust "build-fanout-upstream") => #f)
        (check (not (not (string-contains sjust "serve-dev"))) => #t)))))
