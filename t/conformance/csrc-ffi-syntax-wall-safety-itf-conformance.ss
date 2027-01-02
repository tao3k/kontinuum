;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `csrc/ffi-syntax.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/csrc/ffi-syntax)

(include "conformance-funflow-runner.ss")

(def %p8-valid-headers '("kont_gpu_device.h" "<stdlib.h>" "<string.h>"))
(def %p8-valid-fns
  '((c-kont-gpu-dev-create () kont_gpu_device_t* "kont_gpu_dev_create")
    (c-kont-gpu-dev-close  (kont_gpu_device_t*) void "kont_gpu_dev_close")))
(def %p8-valid-inlines
  '((c-inline-fast ((x u64)) -> u64 "kont_inline_fast")))

(.def (CsrcFfiSyntaxWallSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "csrc-ffi-syntax-wall-safety"
  source-path:          "csrc/ffi-syntax.ss"
  boundary-probe-id:    "csrc-ffi-syntax-wall-safety:bounds"
  concurrency-probe-id: "csrc-ffi-syntax-wall-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & hardware-only 37-binding wall constant
    (cf-assert-true! "sealed" (ffi-syntax-sealed?))
    (cf-assert-true! "facade" (object? FfiSyntaxContract.))
    (cf-assert-eq!   "cap37"  +ffi-hardware-only-cap+ 37)
    (cf-assert-eq!   "fcap37" (.@ FfiSyntaxContract. hardware-ffi-cap) 37)

    ;; 2. Header safety & directive rendering + injection rejection
    (cf-assert-true!  "hdr-local"  (ffi-header-safe? "kont_gpu_device.h"))
    (cf-assert-true!  "hdr-sys"    (ffi-header-safe? "<stdlib.h>"))
    (cf-assert-true!  "inc-local"  (string=? (ffi-header->include-line "kont_gpu_device.h") "#include \"kont_gpu_device.h\""))
    (cf-assert-true!  "inc-sys"    (string=? (ffi-header->include-line "<stdlib.h>") "#include <stdlib.h>"))
    (for-each
      (lambda (bad)
        (cf-assert-false! "hdr-bad" (ffi-header-safe? bad))
        (cf-assert-true!  "inc-err" (cf-rejects-error? (lambda () (ffi-header->include-line bad)))))
      (list "" "<>" "<unclosed" "bad>" "a\nb.h" "a\rb.h" "a\"b.h" "a;b.h"
            (make-string 257 #\a) 123 #f))

    ;; 3. Function & gvm-inline spec validation
    (cf-assert-true!  "fn-ok"    (ffi-fn-spec-valid? '(c-dev () void "dev_fn")))
    (cf-assert-false! "fn-short" (ffi-fn-spec-valid? '(c-dev () void)))
    (cf-assert-false! "fn-nsym"  (ffi-fn-spec-valid? '("str" () void "dev_fn")))
    (cf-assert-false! "fn-nargs" (ffi-fn-spec-valid? '(c-dev bad void "dev_fn")))
    (cf-assert-false! "fn-empty" (ffi-fn-spec-valid? '(c-dev () void "")))

    (cf-assert-true!  "in-ok"    (ffi-inline-spec-valid? '(c-in ((a u64)) -> u64 "in_fn")))
    (cf-assert-false! "in-short" (ffi-inline-spec-valid? '(c-in ((a u64)) -> u64)))
    (cf-assert-false! "in-arr"   (ffi-inline-spec-valid? '(c-in ((a u64)) => u64 "in_fn")))
    (cf-assert-false! "in-empty" (ffi-inline-spec-valid? '(c-in ((a u64)) -> u64 "")))

    ;; 4. Full binding-table admission: valid, duplicate symbols, bad header, >37 cap breach
    (cf-assert-true!  "tbl-ok"   (ffi-binding-table-admitted? %p8-valid-headers %p8-valid-fns %p8-valid-inlines))
    (cf-assert-false! "tbl-nh"   (ffi-binding-table-admitted? 'bad %p8-valid-fns '()))
    (cf-assert-false! "tbl-bhdr" (ffi-binding-table-admitted? '("a\nb.h") %p8-valid-fns '()))
    (cf-assert-false! "tbl-dup1" (ffi-binding-table-admitted? %p8-valid-headers
                                   '((c-a () void "a") (c-a () void "a2")) '()))
    (cf-assert-false! "tbl-dup2" (ffi-binding-table-admitted? %p8-valid-headers
                                   '((c-a () void "a"))
                                   '((c-a ((x u64)) -> u64 "a_in"))))
    (let ((over-cap
           (let lp ((i 0) (acc '()))
             (if (fx>= i 38)
               acc
               (lp (fx+ i 1)
                   (cons (list (string->symbol (string-append "c-fn-" (number->string i)))
                               '() 'void "c_fn")
                         acc))))))
      (cf-assert-false! "tbl-cap38" (ffi-binding-table-admitted? %p8-valid-headers over-cap '()))
      (cf-assert-true!  "tbl-cap37" (ffi-binding-table-admitted? %p8-valid-headers (cdr over-cap) '())))

    ;; 5. Compile-time `define-c-ffi` macro expansion MUST reject newline-injected headers
    (let* ((err-msg
             (with-catch
               (lambda (e)
                 (let ((os (open-output-string)))
                   (display-exception e os)
                   (get-output-string os)))
               (lambda ()
                 (eval '(begin
                          (import :tao3k/kontinuum/csrc/ffi-syntax)
                          (define-c-ffi "probe_"
                            (headers "evil.h\n#include <x.h>"))))
                 "")))
           (needle "invalid FFI header path")
           (hlen   (string-length err-msg))
           (nlen   (string-length needle))
           (hit?   (let lp ((i 0))
                     (cond
                       ((fx> (fx+ i nlen) hlen) #f)
                       ((string=? (substring err-msg i (fx+ i nlen)) needle) #t)
                       (else (lp (fx+ i 1)))))))
      (cf-assert-true! "macro-rejects-hdr-inject" hit?)))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true!  "p8-sealed" (ffi-syntax-sealed?))
    (cf-assert-true!  "p8-tbl"    (ffi-binding-table-admitted? %p8-valid-headers %p8-valid-fns %p8-valid-inlines))
    (cf-assert-false! "p8-inj"    (ffi-header-safe? "evil.h\n#define X 1")))

  check-state!:
  (lambda (st tag)
    (let ((cap   (cf-state-int  st "hardwareFfiCap"))
          (bad?  (cf-state-bool st "headerInjectOrCapBreachObserved"))
          (seal? (cf-state-bool st "ffiSyntaxSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cap") cap 37)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (ffi-syntax-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! CsrcFfiSyntaxWallSafetySpec. args))
