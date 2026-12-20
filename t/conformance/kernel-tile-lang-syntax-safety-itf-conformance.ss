;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/s-tile-lang/syntax.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/s-tile-lang/lowering
        :tao3k/kontinuum/kernel/s-tile-lang/syntax)

(include "conformance-funflow-runner.ss")

(def (%op-for-kind ok)
  (case ok
    ((1) 'gid-1d)
    ((2) 'warp-sum)
    ((3) 'dot)
    (else (string->symbol (string-append "simd" "_sum")))))

(.def (KernelTileLangSyntaxSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-lang-syntax-safety"
  source-path:          "kernel/s-tile-lang/syntax.ss"
  boundary-probe-id:    "kernel-tile-lang-syntax-safety:bounds"
  concurrency-probe-id: "kernel-tile-lang-syntax-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed single-source O(1) LUTs & vendor token prohibition
    (cf-assert-true!  "syntax-sealed" (tile-lang-syntax-sealed?))
    (cf-assert-true!  "op-gid1d"      (tile-lang-op-known? 'gid-1d))
    (cf-assert-eq!    "ar-gid1d"      (tile-lang-op-arity 'gid-1d) 0)
    (cf-assert-eq!    "meth-gid1d"    (tile-lang-op-lowering-method 'gid-1d) '.gid-1d)
    (cf-assert-eq!    "ar-warpsum"    (tile-lang-op-arity 'warp-sum) 1)
    (cf-assert-eq!    "meth-warpsum"  (tile-lang-op-lowering-method 'warp-sum) '.warp-sum)
    (cf-assert-eq!    "ar-dot"        (tile-lang-op-arity 'dot) 2)
    (cf-assert-eq!    "ar-mmaload"    (tile-lang-op-arity 'mma-load) 6)
    (cf-assert-false! "op-unk"        (tile-lang-op-known? 'not-a-tile-op))
    (cf-assert-false! "ar-unk"        (tile-lang-op-arity 'not-a-tile-op))
    (cf-assert-false! "meth-unk"      (tile-lang-op-lowering-method 'not-a-tile-op))

    ;; Vendor token O(1) rejection across Metal, CUDA, and Vulkan/GLSL
    (let ((v-metal (string->symbol (string-append "simd" "_sum")))
          (v-cuda  (string->symbol (string-append "__" "syncthreads")))
          (v-vk    (string->symbol (string-append "gl_" "WorkGroupID"))))
      (cf-assert-true!  "forb-metal" (tile-lang-forbidden-vendor-sym? v-metal))
      (cf-assert-true!  "forb-cuda"  (tile-lang-forbidden-vendor-sym? v-cuda))
      (cf-assert-true!  "forb-vk"    (tile-lang-forbidden-vendor-sym? v-vk))
      (cf-assert-false! "allow-port" (tile-lang-forbidden-vendor-sym? 'warp-sum))
      (cf-assert-false! "forb-notsym" (tile-lang-forbidden-vendor-sym? "simd_sum"))

      ;; Arg kind contract
      (cf-assert-true!  "ak-ro"    (tile-lang-arg-kind-valid? 'ro))
      (cf-assert-true!  "ak-rw"    (tile-lang-arg-kind-valid? 'rw))
      (cf-assert-true!  "ak-at"    (tile-lang-arg-kind-valid? 'atomic-u32))
      (cf-assert-true!  "ak-const" (tile-lang-arg-kind-valid? 'const))
      (cf-assert-true!  "ak-spl"   (tile-lang-arg-kind-valid? 'splice-args))
      (cf-assert-false! "ak-bad"   (tile-lang-arg-kind-valid? 'raw-ptr))

      ;; Recursive portable IR expression validator
      (cf-assert-true!  "ir-ok-1"     (tile-lang-expr-portable? '(warp-sum (dot x y))))
      (cf-assert-true!  "ir-ok-2"     (tile-lang-expr-portable? '(+ (gid-1d) 1)))
      (cf-assert-true!  "ir-ok-lit"   (tile-lang-expr-portable? 42))
      (cf-assert-false! "ir-bad-vend" (tile-lang-expr-portable? (list v-metal 'x)))
      (cf-assert-false! "ir-bad-arg"  (tile-lang-expr-portable? (list 'warp-sum v-cuda)))
      (cf-assert-false! "ir-bad-ar"   (tile-lang-expr-portable? '(warp-sum x y)))
      (cf-assert-false! "ir-bad-impr" (tile-lang-expr-portable? '(+ a . b)))
      (cf-assert-false! "ir-bad-vec"  (tile-lang-expr-portable? '#(1 2))))

    ;; 2. Live compile-time macro expansion against `MetalTileLowering.`
    (let* ((L MetalTileLowering.)
           (k (tile-kernel-1d L 'test_portable_k
                ((ro float X 0) (rw float Y 1) (const uint N 2))
                (decl uint idx (gid-1d))
                (if (< idx N)
                  ((decl float acc (warp-sum (dot (ref X idx) (ref X idx))))
                   (set! (ref Y idx) acc)))))
           (args (tile-args L ((ro float X 0) (atomic-u32 cnt 1))))
           (e1 (tile-ir L (gid-1d)))
           (ss (tile-ir-stmts L (barrier) (device-fence))))
      (cf-assert-true! "k-pair"    (pair? k))
      (cf-assert-eq!   "args-len"  (length args) 2)
      (cf-assert-true! "e1-ok"     (not (not e1)))
      (cf-assert-eq!   "ss-len"    (length ss) 2)))

  state-check!:
  (lambda (st _idx)
    (let* ((ok  (cf-jint (cf-jref st "opKind")))
           (ar  (cf-jint (cf-jref st "argArity")))
           (akc (cf-jint (cf-jref st "argKindCount")))
           (ss  (cf-jbool (cf-jref st "syntaxSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (op  (%op-for-kind ok)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and ss (tile-lang-syntax-sealed?)))
      (cf-assert-eq!    "st-akc"       akc 5)
      (cf-assert-true!  "st-op-known"  (tile-lang-op-known? op))
      (cf-assert-eq!    "st-op-arity"  (tile-lang-op-arity op) ar)
      (cf-assert-false! "st-not-vend"  (tile-lang-forbidden-vendor-sym? op))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((ok (fx+ 1 (fxmodulo (fx+ wid it) 3)))
           (op (%op-for-kind ok))
           (ar (tile-lang-op-arity op))
           (expr (cond ((fx= ar 0) (list op))
                       ((fx= ar 1) (list op 'x))
                       (else       (list op 'x 'y)))))
      (cf-assert-true! "w-sealed" (tile-lang-syntax-sealed?))
      (cf-assert-true! "w-known"  (tile-lang-op-known? op))
      (cf-assert-true! "w-port"   (tile-lang-expr-portable? expr))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((ok  (cf-jint (cf-jref final-st "opKind")))
           (op  (%op-for-kind ok)))
      (cf-assert-true!  "atk-vend-forb" (tile-lang-forbidden-vendor-sym? op))
      (cf-assert-false! "atk-op-unk"    (tile-lang-op-known? op))
      (cf-assert-false! "atk-ir-vend"   (tile-lang-expr-portable? (list op 'x)))
      (cf-assert-false! "atk-ir-arity"  (tile-lang-expr-portable? '(dot x y z))))))

(def (main . args)
  (conformance-funflow-main! KernelTileLangSyntaxSafetySpec. args))
