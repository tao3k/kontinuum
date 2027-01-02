;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/c/grammar.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c/grammar)

(include "conformance-funflow-runner.ss")

(def (%alist-replace alist key val)
  (cons (cons key val)
        (filter (lambda (p) (not (eq? (car p) key))) alist)))

(.def (CompilerCGrammarSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-c-grammar-ir-and-recovery-contract-safety"
  source-path:          "compiler/abi/c/grammar.ss"
  boundary-probe-id:    "compiler-c-grammar-ir-and-recovery-contract-safety:bounds"
  concurrency-probe-id: "compiler-c-grammar-ir-and-recovery-contract-safety:p8-storm"
  attack-probe-id:      "compiler-c-grammar-ir-and-recovery-contract-safety:attack:schema-or-tag-drift"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let ((didx (cf-jint (cf-jref st "dialectIdx")))
          (kwc  (cf-jint (cf-jref st "kwCount")))
          (rc   (cf-jint (cf-jref st "ruleCount"))))
      (cf-assert-true! "replay-spec-valid" (c-grammar-spec-valid?))
      (cf-assert-eq! "replay-kw-count" (length (cdr (assq 'keywords c-grammar))) kwc)
      (cf-assert-eq! "replay-rule-count" (length (cdr (assq 'rules c-grammar))) rc)
      (cond
        ((fx= didx 0)
         (cf-assert-true! "replay-c11-kw" (c-grammar-has-keyword? "_Static_assert"))
         (cf-assert-true! "replay-c11-rule" (c-grammar-has-rule? 'typedef-struct-decl)))
        ((fx= didx 1)
         (cf-assert-true! "replay-msl-kw" (c-grammar-has-keyword? "simdgroup_half8x8"))
         (cf-assert-true! "replay-msl-rule" (c-grammar-has-rule? 'shared-decl)))
        (else
         (cf-assert-true! "replay-cuda-kw" (c-grammar-has-keyword? "__global__"))
         (cf-assert-true! "replay-cuda-rule" (c-grammar-has-rule? 'kernel-decl))))))

  boundary-check!:
  (lambda ()
    ;; 1. Canonical O(1) indexed grammar & parser IR verification
    (cf-assert-true! "canonical-spec-valid" (c-grammar-spec-valid?))
    (cf-assert-true! "canonical-gir-valid" (c-grammar-ir-valid? c-grammar))
    (cf-assert-true! "canonical-pir-valid" (c-parser-ir-valid? c-parser-ir c-grammar))
    (cf-assert-eq! "schema-const" +c-grammar-schema+ "gerbil-parser.grammar-ir.v1")
    (cf-assert-eq! "pir-schema-const" +c-parser-ir-schema+ "gerbil-parser.parser-ir.v1")
    (cf-assert-eq! "rec-tag-const" +c-grammar-recovery-tag+ "KONTINUUM-C-V1")

    ;; 2. O(1) fast path AND non-canonical fallback parity for keywords & rules
    (let ((g-copy (append c-grammar '())))
      (for-each (lambda (kw)
                  (cf-assert-true! "kw-fast-hit" (c-grammar-has-keyword? kw c-grammar))
                  (cf-assert-true! "kw-fallback-hit" (c-grammar-has-keyword? kw g-copy)))
                '("typedef" "struct" "kernel" "__global__" "threadgroup" "__shared__"
                  "_Static_assert" "simdgroup_half8x8" "simdgroup_float8x8"))
      (cf-assert-false! "kw-miss-fast" (c-grammar-has-keyword? "nonexistent_kw" c-grammar))
      (cf-assert-false! "kw-miss-fallback" (c-grammar-has-keyword? "nonexistent_kw" g-copy))
      (cf-assert-false! "kw-empty" (c-grammar-has-keyword? "" c-grammar))
      (cf-assert-false! "kw-non-str" (c-grammar-has-keyword? 'typedef c-grammar))
      (cf-assert-false! "kw-bad-ir" (c-grammar-has-keyword? "typedef" '()))

      (for-each (lambda (r)
                  (cf-assert-true! "rule-fast-hit" (c-grammar-has-rule? r c-grammar))
                  (cf-assert-true! "rule-fallback-hit" (c-grammar-has-rule? r g-copy)))
                '(translation-unit typedef-struct-decl struct-decl static-assert-decl
                  kernel-decl inline-fn-decl shared-decl expr))
      (cf-assert-false! "rule-miss-fast" (c-grammar-has-rule? 'bogus-rule c-grammar))
      (cf-assert-false! "rule-miss-fallback" (c-grammar-has-rule? 'bogus-rule g-copy))
      (cf-assert-false! "rule-non-sym" (c-grammar-has-rule? "expr" c-grammar))
      (cf-assert-false! "rule-bad-ir" (c-grammar-has-rule? 'expr '()))

      ;; Non-canonical valid copy passes both validators
      (cf-assert-true! "copy-gir-valid" (c-grammar-ir-valid? g-copy))
      (cf-assert-true! "copy-pir-valid" (c-parser-ir-valid? c-parser-ir g-copy)))

    ;; 3. Negative mutations on forged grammar-ir / parser-ir alists
    (for-each (lambda (bad-g)
                (cf-assert-false! "bad-gir-rejected" (c-grammar-ir-valid? bad-g))
                (cf-assert-false! "bad-gir-pir-rejected" (c-parser-ir-valid? c-parser-ir bad-g)))
              (list
                '()
                'not-a-list
                (%alist-replace c-grammar 'schema "wrong.schema.v0")
                (%alist-replace c-grammar 'schema 'not-a-string)
                (%alist-replace c-grammar 'conflict-policy 'earley)
                (%alist-replace c-grammar 'case-insensitive? #t)
                (%alist-replace c-grammar 'keywords '())
                (%alist-replace c-grammar 'rules '())
                (%alist-replace c-grammar 'recoveries '())
                (%alist-replace c-grammar 'recoveries '((wrong-root "KONTINUUM-C-V1" preserve-source)))
                (%alist-replace c-grammar 'recoveries '((translation-unit "DRIFTED-TAG" preserve-source)))
                (%alist-replace c-grammar 'recoveries '((translation-unit "KONTINUUM-C-V1" drop-source)))))

    (for-each (lambda (bad-p)
                (cf-assert-false! "bad-pir-rejected" (c-parser-ir-valid? bad-p c-grammar)))
              (list
                '()
                (%alist-replace c-parser-ir 'schema "wrong.parser-ir.v0")
                (%alist-replace c-parser-ir 'root-rule 'expr)
                (%alist-replace c-parser-ir 'root-kind 'Expr)
                (%alist-replace c-parser-ir 'conflict-policy 'lr1)
                (%alist-replace c-parser-ir 'case-insensitive? #t)
                (%alist-replace c-parser-ir 'keywords (cdr (cdr (assq 'keywords c-parser-ir))))
                (%alist-replace c-parser-ir 'rules (cdr (cdr (assq 'rules c-parser-ir)))))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k  (fxmodulo (fx+ tid iter) 3))
           (kw (cond ((fx= k 0) "typedef") ((fx= k 1) "simdgroup_half8x8") (else "__global__")))
           (rl (cond ((fx= k 0) 'struct-decl) ((fx= k 1) 'shared-decl) (else 'kernel-decl))))
      (cf-assert-true! "w-spec-ok" (c-grammar-spec-valid?))
      (cf-assert-true! "w-kw-ok" (c-grammar-has-keyword? kw))
      (cf-assert-true! "w-rule-ok" (c-grammar-has-rule? rl))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((forged-g (%alist-replace
                       (%alist-replace
                         (%alist-replace c-grammar 'case-insensitive? #t)
                         'recoveries '((translation-unit "FORGED-TAG" preserve-source)))
                       'keywords '()))
           (forged-p (%alist-replace c-parser-ir 'schema "forged.parser.v0")))
      (cf-assert-eq! "attack-zero-kw" (cf-jint (cf-jref final-st "kwCount")) 0)
      (cf-assert-false! "attack-gir-rejected" (c-grammar-ir-valid? forged-g))
      (cf-assert-false! "attack-pir-rejected" (c-parser-ir-valid? forged-p c-grammar)))))

(def (main . args)
  (conformance-funflow-main! CompilerCGrammarSpec. args))
