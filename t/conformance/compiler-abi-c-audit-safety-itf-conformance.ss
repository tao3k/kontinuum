;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/c/audit.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit)

(include "conformance-funflow-runner.ss")

(.def (CompilerAbiCAuditSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-abi-c-audit-safety"
  source-path:          "compiler/abi/c/audit.ss"
  boundary-probe-id:    "compiler-abi-c-audit-safety:bounds"
  concurrency-probe-id: "compiler-abi-c-audit-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) LUTs: FP16, scalar bytes, GPR words, fast-math, barriers
    (cf-assert-true!  "sealed"    (c-abi-audit-sealed?))
    (cf-assert-true!  "fp16-h"    (c-type-is-fp16? 'half))
    (cf-assert-true!  "fp16-wmma" (c-type-is-fp16? 'kont_cuda_wmma_f16_8x8))
    (cf-assert-false! "fp16-f32"  (c-type-is-fp16? 'float))
    (cf-assert-eq!    "sz-u8"     (c-type-scalar-bytes 'uint8_t) 1)
    (cf-assert-eq!    "sz-half"   (c-type-scalar-bytes 'half) 2)
    (cf-assert-eq!    "sz-f32"    (c-type-scalar-bytes 'float) 4)
    (cf-assert-eq!    "sz-f64"    (c-type-scalar-bytes 'double) 8)
    (cf-assert-eq!    "sz-f4"     (c-type-scalar-bytes 'float4) 16)
    (cf-assert-eq!    "sz-sg16"   (c-type-scalar-bytes 'simdgroup_half8x8) 128)
    (cf-assert-eq!    "sz-sg32"   (c-type-scalar-bytes 'simdgroup_float8x8) 256)
    (cf-assert-eq!    "sz-def"    (c-type-scalar-bytes 'custom_t) 4)
    (cf-assert-eq!    "gpr-ptr"   (c-type-gpr-words 'float #t 1) 2)
    (cf-assert-eq!    "gpr-f32"   (c-type-gpr-words 'float #f 3) 3)
    (cf-assert-eq!    "gpr-f64"   (c-type-gpr-words 'double #f 2) 4)
    (cf-assert-eq!    "gpr-f4"    (c-type-gpr-words 'float4 #f 2) 8)
    (cf-assert-true!  "fm-expf"   (c-abi-audit-forbidden-fastmath? '__expf))
    (cf-assert-false! "fm-fma"    (c-abi-audit-forbidden-fastmath? 'fma))
    (cf-assert-true!  "bar-tg"    (c-abi-audit-barrier-callee? 'threadgroup_barrier))
    (cf-assert-false! "bar-nop"   (c-abi-audit-barrier-callee? 'foo))

    ;; 2. Comment & string stripping (line comment, block comment, escaped quotes)
    (let ((stripped (c-strip-comments-and-strings "int a = 1; // cmt\n/* blk\n*/ const char* s = \"a\\\"b\";")))
      (cf-assert-true! "strip-len" (fx> (string-length stripped) 10))
      (cf-assert-true! "strip-no-cmt" (not (string-contains stripped "cmt")))
      (cf-assert-true! "strip-no-blk" (not (string-contains stripped "blk"))))

    ;; 3. Valid Metal kernel: validate!, SRAM accounting, 0-ULP clean, summary, CAKE resources
    (let* ((clean-unit
             (sexpr->c-tree
               '(msl-unit
                  (struct TileHdr (uint32_t tag))
                  (inline-fn float helper ((float x)) (return x))
                  (kernel "k_clean"
                    (((device float*) x (buffer 0))
                     ((device float*) y (buffer 1)))
                    (tg-array2 float smem 64 4)
                    (decl float acc 0.0)
                    (set! (ref smem 0) (ref x 0))
                    (tg-barrier)
                    (+= acc (ref smem 0))
                    (set! (ref y 0) acc)))))
           (summ (c-tree-summary clean-unit))
           (rep  (analyze-c-tree-resources clean-unit)))
      (cf-assert-true! "val-clean" (c-tree-validate! clean-unit))
      (cf-assert-eq!   "sram-1024" (c-tree-static-sram-bytes clean-unit) 1024)
      (cf-assert-true! "0ulp-clean" (c-tree-audit-0ulp-clean? clean-unit))
      (cf-assert-eq!   "sum-be"    (cdr (assq 'backend summ)) 'apple-metal)
      (cf-assert-eq!   "sum-str"   (length (cdr (assq 'struct-names summ))) 1)
      (cf-assert-eq!   "sum-inl"   (length (cdr (assq 'inline-fn-names summ))) 1)
      (cf-assert-eq!   "sum-krn"   (length (cdr (assq 'kernel-names summ))) 1)
      (cf-assert-true! "sum-0ulp"  (cdr (assq 'audit-0ulp-ok? summ)))
      (cf-assert-true! "cake-adm"  (c-tree-resource-report-admitted? rep))
      (cf-assert-eq!   "cake-sram" (c-tree-resource-report-sram-bytes rep) 1024)
      (cf-assert-eq!   "cake-bar"  (c-tree-resource-report-barrier-count rep) 1)
      (cf-assert-eq!   "cake-bmem" (c-tree-resource-report-bottleneck-class rep) 'memory-fabric-bound)
      (cf-assert-eq!   "cake-bsrm"
        (c-tree-resource-report-bottleneck-class (analyze-c-tree-resources clean-unit max-sram-bytes: 2048))
        'sram-occupancy-bound)
      (cf-assert-false! "cake-exp" (c-tree-resource-report-unsafe-exp-inverse-decay? rep)))

    ;; 4. Validation rejections: duplicate param, duplicate buffer slot, malformed/negative buffer slot
    (let* ((mk-param (lambda (pnm bidx)
                       (c-node 'ParamDecl
                         (list (c-field 'name (list (c-tok 'ident pnm)))
                               (c-node 'MetalAttr
                                 (list (c-field 'attr-name (list (c-tok 'ident "buffer")))
                                       (c-field 'attr-arg (list (c-tok 'ident bidx)))))))))
           (mk-unit  (lambda (knm ps)
                       (c-node 'TranslationUnit
                         (list (c-node 'KernelDecl
                                 (cons (c-field 'name (list (c-tok 'ident knm))) ps))))))
           (dup-param (mk-unit "k_dp" (list (mk-param "x" "0") (mk-param "x" "1"))))
           (dup-buf   (mk-unit "k_db" (list (mk-param "x" "0") (mk-param "y" "0"))))
           (bad-buf   (mk-unit "k_bd" (list (mk-param "x" "-1")))))
      (cf-assert-true! "rej-dup-param" (cf-rejects-error? (lambda () (c-tree-validate! dup-param))))
      (cf-assert-true! "rej-dup-buf"   (cf-rejects-error? (lambda () (c-tree-validate! dup-buf))))
      (cf-assert-true! "rej-bad-buf"   (cf-rejects-error? (lambda () (c-tree-validate! bad-buf)))))

    ;; 5. Audit0ULP violations: forbidden fast-math, FP16 accumulator decl/+= /fma
    (let* ((bad-fm (sexpr->c-tree '(msl-unit (kernel "k_fm" (((device float*) y (buffer 0)))
                                               (set! (ref y 0) (call __expf 1.0))))))
           (bad-fp (sexpr->c-tree '(msl-unit (kernel "k_fp" (((device float*) y (buffer 0)))
                                               (decl half acc 0.0)
                                               (decl half tmp 0.0)
                                               (+= tmp 1.0)
                                               (set! tmp (fma 1.0 2.0 tmp))
                                               (set! (ref y 0) tmp)))))
           (viols-fm (c-tree-audit-0ulp-report bad-fm))
           (viols-fp (c-tree-audit-0ulp-report bad-fp)))
      (cf-assert-false! "fm-not-clean" (c-tree-audit-0ulp-clean? bad-fm))
      (cf-assert-eq!    "fm-kind"      (caar viols-fm) 'forbidden-fastmath-call)
      (cf-assert-false! "fp-not-clean" (c-tree-audit-0ulp-clean? bad-fp))
      (cf-assert-true!  "fp-3-viols"   (fx>= (length viols-fp) 3)))

    ;; 6. Unsafe exp inverse decay, SMEM hazard, SRAM cap, and invalid budget rejection
    (let* ((exp-div (sexpr->c-tree '(msl-unit (kernel "k_ed" (((device float*) y (buffer 0)))
                                                (set! (ref y 0) (/ 1.0 (call exp 2.0)))))))
           (exp-mul (sexpr->c-tree '(msl-unit (kernel "k_em" (((device float*) y (buffer 0)))
                                                (set! (ref y 0) (* (call exp 2.0) (call exp (neg 1.0))))))))
           (raw-haz (sexpr->c-tree '(msl-unit (kernel "k_rh" (((device float*) x (buffer 0))
                                                              ((device float*) y (buffer 1)))
                                                (tg-array float smem 64)
                                                (set! (ref smem 0) (ref x 0))
                                                (set! (ref y 0) (ref smem 0))))))
           (rep-ed  (analyze-c-tree-resources exp-div))
           (rep-rh  (analyze-c-tree-resources raw-haz max-sram-bytes: 128)))
      (cf-assert-true!  "ed-unsafe"   (c-tree-has-unsafe-exp-inverse-decay? exp-div))
      (cf-assert-true!  "em-unsafe"   (c-tree-has-unsafe-exp-inverse-decay? exp-mul))
      (cf-assert-false! "ed-blocked"  (c-tree-resource-report-admitted? rep-ed))
      (cf-assert-false! "rh-blocked"  (c-tree-resource-report-admitted? rep-rh))
      (cf-assert-true!  "rh-hazards"  (pair? (c-tree-resource-report-smem-hazards rep-rh)))
      ;; Budget validation fail-closed
      (cf-assert-true! "bud-tg0"   (cf-rejects-error? (lambda () (analyze-c-tree-resources raw-haz tg-threads: 0))))
      (cf-assert-true! "bud-dr0"   (cf-rejects-error? (lambda () (analyze-c-tree-resources raw-haz dram-kloop-bytes: 0))))
      (cf-assert-true! "bud-sr-1"  (cf-rejects-error? (lambda () (analyze-c-tree-resources raw-haz max-sram-bytes: -1))))
      (cf-assert-true! "bud-cl0"   (cf-rejects-error? (lambda () (analyze-c-tree-resources raw-haz occupancy-cliff-gprs: 0))))
      (cf-assert-true! "bud-ic-1"  (cf-rejects-error? (lambda () (analyze-c-tree-resources raw-haz max-icache-ops: -1))))
      (cf-assert-true! "bud-gpr0"  (cf-rejects-error? (lambda () (analyze-c-tree-resources raw-haz max-gprs: 0))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let* ((u (sexpr->c-tree '(msl-unit (kernel "k_w" (((device float*) x (buffer 0))
                                                       ((device float*) y (buffer 1)))
                                          (tg-array float sm 32)
                                          (set! (ref sm 0) (ref x 0))
                                          (tg-barrier)
                                          (set! (ref y 0) (ref sm 0))))))
           (r (analyze-c-tree-resources u)))
      (cf-assert-true! "p8-sealed" (c-abi-audit-sealed?))
      (cf-assert-true! "p8-val"    (c-tree-validate! u))
      (cf-assert-true! "p8-adm"    (c-tree-resource-report-admitted? r))))

  check-state!:
  (lambda (st tag)
    (let ((fcnt  (cf-state-int st "fp16TypeCount"))
          (bad?  (cf-state-bool st "fastmathOrBadSlotAdmitted"))
          (seal? (cf-state-bool st "cAbiAuditSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":fp16-types") fcnt 12)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (c-abi-audit-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! CompilerAbiCAuditSafetySpec. args))
