;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/c/parser.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .call)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success? parse-artifact-valid-for-source?)
        (only-in :gerbil-parser/execution/unparse
                 syntax-node? cst-structural-equal?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/parser)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def +c11-sample+
  "#ifndef K_H\n#define K_H\ntypedef struct {\n    uint32_t flags;\n} k_t;\n_Static_assert(((sizeof(k_t) & 3u) == 0u), \"a4\");\n#endif\n")

(def +msl-sample+
  "#include <metal_stdlib>\nusing namespace metal;\nstruct P { uint B; };\nkernel void k(device float* X [[buffer(0)]], constant P& p [[buffer(1)]], uint tid [[thread_index_in_threadgroup]]) {\n    if (tid < p.B) { X[tid] = 1.0f; }\n}\n")

(def +cuda-sample+
  "#include <cuda_runtime.h>\n__device__ __forceinline__ float f1(float a) { return a; }\n__global__ void k(float* X, uint32_t N) {\n    const uint32_t i = threadIdx.x;\n    if (i < N) { X[i] = f1(X[i]); }\n}\n")

(def (%sample-for-kind sk)
  (case sk
    ((1) +c11-sample+)
    ((2) +msl-sample+)
    (else +cuda-sample+)))

(def (%with-line-conts s lc)
  (if (fx<= lc 0)
    s
    (let lp ((k 0) (pfx ""))
      (if (fx>= k lc)
        (string-append "#define M_" pfx " 1\n" s)
        (lp (fx+ k 1) (string-append pfx "A\\\n"))))))

(.def (CAbiParserBijectionSpec. @ ConformanceFunflowSpec.)
  target-name:          "c-abi-parser-bijection-and-unparse-safety"
  source-path:          "compiler/abi/c/parser.ss"
  boundary-probe-id:    "c-abi-parser-bijection-and-unparse-safety:phase2-splice-nul-bijection-and-unparse-bounds"
  concurrency-probe-id: "c-abi-parser-bijection-and-unparse-safety:concurrent-8thread-parse-bijection-and-unparse-storm"
  attack-probe-id:      "c-abi-parser-bijection-and-unparse-safety:attack:embedded-nul-failed-artifact-or-bad-policy-bypass"
  worker-threads:       8
  worker-iters:         4

  replay-state!:
  (lambda (st)
    (let* ((sk   (cf-jint (cf-jref st "sourceKind")))
           (lc   (cf-jint (cf-jref st "lineConts")))
           (src  (%with-line-conts (%sample-for-kind sk) lc))
           (spl  (c-splice-line-continuations src))
           (art  (parse-c-phase2 src))
           (tree (parse-c->tree src #t))
           (rt   (verify-c-tree-roundtrip! tree))
           (unp  (unparse-c-tree tree)))
      (cf-assert-true! "replay-art-ok" (parse-artifact-success? art))
      (cf-assert-true! "replay-valid-src" (parse-artifact-valid-for-source? art spl))
      (cf-assert-true! "replay-tree-cnode" (and (c-node? tree) (c-syntax-item? tree)))
      (cf-assert-eq! "replay-rt-eq" tree rt)
      (cf-assert-true! "replay-unparse-nonempty" (and (string? unp) (fx> (string-length unp) 0)))))

  boundary-check!:
  (lambda ()
    ;; 1. Language metadata & Phase-2 line continuation splicing (LF and CRLF)
    (cf-assert-eq! "lang-version" +c-language-version+ "c11-msl-cuda-v1")
    (cf-assert-eq! "lang-contract" +c-syntax-contract+ "c11-msl-cuda.v1")
    (cf-assert-eq! "splice-lf" (c-splice-line-continuations "a\\\nb") "ab")
    (cf-assert-eq! "splice-crlf" (c-splice-line-continuations "a\\\r\nb") "ab")
    (cf-assert-eq! "splice-plain" (c-splice-line-continuations "int x;") "int x;")
    (cf-assert-rejects! "reject-nul-splice" (lambda () (c-splice-line-continuations "a\x00;b")))
    (cf-assert-rejects! "reject-nul-phase2" (lambda () (parse-c-phase2 "struct S { int x; };\x00;")))
    (cf-assert-rejects! "reject-nul-tree" (lambda () (parse-c->tree "struct S { int x; };\x00;")))
    (cf-assert-rejects! "reject-nonstring-splice" (lambda () (c-splice-line-continuations 42)))

    ;; 2. Full C11 / MSL / CUDA dual bijection & roundtrip
    (for-each
      (lambda (src)
        (let* ((art  (parse-c src))
               (tree (parse-artifact->c-tree art))
               (cst  (c-tree->syntax-node tree))
               (back (syntax-node->c-tree cst))
               (unp1 (unparse-c-tree tree))
               (unp2 (unparse-c-artifact art)))
          (cf-assert-true! "bijection-cst" (syntax-node? cst))
          (cf-assert-eq! "bijection-exact" tree back)
          (cf-assert-eq! "idempotent-to-cst" cst (c-tree->syntax-node cst))
          (cf-assert-eq! "idempotent-to-tree" tree (syntax-node->c-tree tree))
          (cf-assert-true! "unparse-tree-ok" (fx> (string-length unp1) 0))
          (cf-assert-true! "unparse-art-ok" (fx> (string-length unp2) 0))
          (cf-assert-eq! "verify-rt-ok" tree (verify-c-tree-roundtrip! tree))))
      (list +c11-sample+ +msl-sample+ +cuda-sample+))

    ;; 3. Fail-closed rejections on invalid CST items, failed artifacts, and bad policies
    (cf-assert-false! "syntax-item-rejects-int" (c-syntax-item? 123))
    (cf-assert-rejects! "c-tree->syntax-bad" (lambda () (c-tree->syntax-node 'bad)))
    (cf-assert-rejects! "syntax->c-tree-bad" (lambda () (syntax-node->c-tree 'bad)))
    (cf-assert-rejects! "parse-c->tree-broken" (lambda () (parse-c->tree "kernel void bad( {")))
    (let ((failed-art (parse-c "kernel void broken(device float* X [[buffer(0)]]) {\n")))
      (cf-assert-false! "broken-art-failed" (parse-artifact-success? failed-art))
      (cf-assert-rejects! "reject-failed-art-proj" (lambda () (parse-artifact->c-tree failed-art)))
      (cf-assert-rejects! "reject-failed-art-unparse" (lambda () (unparse-c-artifact failed-art))))
    (cf-assert-rejects! "reject-false-art-proj" (lambda () (parse-artifact->c-tree #f)))
    (cf-assert-rejects! "reject-false-art-unparse" (lambda () (unparse-c-artifact #f)))
    (let ((ok-art (parse-c +c11-sample+))
          (ok-tree (parse-c->tree +c11-sample+)))
      (cf-assert-rejects! "reject-bad-unparse-root" (lambda () (unparse-c-tree 'not-a-node)))
      (cf-assert-rejects! "reject-tok-unparse-root" (lambda () (unparse-c-tree (make-c-tok 'identifier "x"))))
      (cf-assert-rejects! "reject-bad-policy-tree" (lambda () (unparse-c-tree ok-tree 'not-a-policy)))
      (cf-assert-rejects! "reject-bad-policy-art" (lambda () (unparse-c-artifact ok-art 'not-a-policy)))))

  worker-setup:
  (lambda ()
    (list +c11-sample+ +msl-sample+ +cuda-sample+))

  worker-step!:
  (lambda (samples w i)
    (let* ((src  (list-ref samples (fxmodulo (fx+ w i) 3)))
           (tree (parse-c->tree src #t))
           (cst  (c-tree->syntax-node tree))
           (back (syntax-node->c-tree cst))
           (unp  (unparse-c-tree tree KontCUnparserPolicy.)))
      (cf-assert-eq! "conc-bijection" tree back)
      (cf-assert-true! "conc-unparse-reparses" (parse-artifact-success? (parse-c unp)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((nul (cf-jbool (cf-jref final-st "hasNulByte")))
          (art (cf-jbool (cf-jref final-st "artifactOk")))
          (pol (cf-jbool (cf-jref final-st "policyOk")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us nul (not art) (not pol))
        (cf-assert-rejects! "attack-nul-smuggle"
          (lambda () (parse-c->tree (string-append +msl-sample+ "\x00;int poison;") #t)))
        (cf-assert-rejects! "attack-failed-artifact"
          (lambda () (parse-artifact->c-tree (parse-c "kernel void broken( {"))))
        (cf-assert-rejects! "attack-bad-policy"
          (lambda () (unparse-c-tree (parse-c->tree +c11-sample+) #f)))))))

(def (main . args)
  (conformance-funflow-main! CAbiParserBijectionSpec. args))
