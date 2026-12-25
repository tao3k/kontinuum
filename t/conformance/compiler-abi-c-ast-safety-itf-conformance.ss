;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/c-ast.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast)

(include "conformance-funflow-runner.ss")

(def (%str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx> nn hn)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((string=? (substring hay i (fx+ i nn)) needle) #t)
          (else (lp (fx+ i 1))))))))

(.def (CompilerAbiCAstSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-abi-c-ast-safety"
  source-path:          "compiler/abi/c-ast.ss"
  boundary-probe-id:    "compiler-abi-c-ast-safety:bounds"
  concurrency-probe-id: "compiler-abi-c-ast-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) LUTs
    (cf-assert-true!  "c-ast-sealed" (c-ast-sealed?))
    (cf-assert-true!  "attr-ok"      (c-gpu-builtin-attr? 'thread_index_in_threadgroup))
    (cf-assert-false! "attr-bad"     (c-gpu-builtin-attr? 'bogus_attr))
    (cf-assert-true!  "bin-lut"      (c-binary-op-known? 'bit-and))
    (cf-assert-true!  "bin-warp"     (c-binary-op-known? 'warp-shfl-down))
    (cf-assert-false! "bin-bad"      (c-binary-op-known? 'bogus-op))
    (cf-assert-true!  "unit-ok"      (c-unit-kind-known? 'gpu-unit))
    (cf-assert-false! "unit-bad"     (c-unit-kind-known? 'bogus-unit))

    ;; 2. Float formatting & fail-closed non-finite rejection
    (cf-assert-true! "fmt-0p5"   (equal? (c-fmt-float 0.5 "f") "0.5f"))
    (cf-assert-true! "fmt-n0p5"  (equal? (c-fmt-float -0.5 "f") "-0.5f"))
    (cf-assert-true! "fmt-1p0"   (equal? (c-fmt-float 1.0 "f") "1.0f"))
    (cf-assert-true! "fmt-nan"   (cf-rejects-error? (lambda () (c-fmt-float +nan.0 "f"))))
    (cf-assert-true! "fmt-inf"   (cf-rejects-error? (lambda () (c-fmt-float +inf.0 "f"))))
    (cf-assert-true! "fmt-ninf"  (cf-rejects-error? (lambda () (c-fmt-float -inf.0 "f"))))

    ;; 3. Literals & fail-closed negative unsigned / bad kind rejections
    (cf-assert-true! "lit-u"     (equal? (c-tree->string (c-lower-lit 'u 7 #f)) "7u"))
    (cf-assert-true! "lit-ul-cu" (equal? (c-tree->string (c-lower-lit 'ul 9 #t)) "9ULL"))
    (cf-assert-true! "lit-int-n" (equal? (c-tree->string (c-lower-lit 'int -3 #f)) "- 3"))
    (cf-assert-true! "lit-h-msl" (equal? (c-tree->string (c-lower-lit 'half 0.5 #f)) "0.5h"))
    (cf-assert-true! "lit-h-cu"  (%str-contains? (c-tree->string (c-lower-lit 'half 0.5 #t)) "__float2half"))
    (cf-assert-true! "lit-u-neg" (cf-rejects-error? (lambda () (c-lower-lit 'u -1 #f))))
    (cf-assert-true! "lit-ul-ng" (cf-rejects-error? (lambda () (c-lower-lit 'ul -1 #t))))
    (cf-assert-true! "lit-i-flt" (cf-rejects-error? (lambda () (c-lower-lit 'int 1.5 #f))))
    (cf-assert-true! "lit-unk"   (cf-rejects-error? (lambda () (c-lower-lit 'bogus 1 #f))))

    ;; 4. Linear statement flattening & target types / params
    (let ((n1 (c-break)) (n2 (c-continue)))
      (cf-assert-eq! "flat-len" (length (c-flatten-stmts (list n1 (list n2 (list n1))))) 3)
      (cf-assert-true! "flat-bad" (cf-rejects-error? (lambda () (c-flatten-stmts (list 42))))))
    (cf-assert-eq! "tty-u32" (c-target-type-sym 'uint #t) 'uint32_t)
    (cf-assert-eq! "tty-u64" (c-target-type-sym 'ulong #t) 'uint64_t)
    (cf-assert-eq! "tty-msl" (c-target-type-sym 'uint #f) 'uint)
    (let-values (((sp c? v? b pr) (c-parse-type-tokens '(device const volatile float*))))
      (cf-assert-eq! "pt-sp" sp 'device) (cf-assert-true! "pt-c" c?)
      (cf-assert-true! "pt-v" v?) (cf-assert-eq! "pt-b" b 'float) (cf-assert-eq! "pt-pr" pr '*))
    (cf-assert-true! "pt-nobase" (cf-rejects-error? (lambda () (c-parse-type-tokens '(const *)))))
    (cf-assert-true! "par-bad"   (cf-rejects-error? (lambda () (c-lower-param 'float 'x '(bogus 0) #f #t))))

    ;; 5. Binary/unary/barrier/array/pragma-unroll fail-closed guards
    (let ((a (c-ident 'a)) (b (c-ident 'b)))
      (cf-assert-true! "bin-add"  (%str-contains? (c-tree->string (c-lower-binary '+ (list a b) #f)) "+"))
      (cf-assert-true! "bin-min2" (%str-contains? (c-tree->string (c-lower-binary 'min2 (list a b) #t)) "<"))
      (cf-assert-true! "bin-mt"   (cf-rejects-error? (lambda () (c-lower-binary '+ '() #f))))
      (cf-assert-true! "bin-m1"   (cf-rejects-error? (lambda () (c-lower-binary 'min2 (list a) #f))))
      (cf-assert-true! "bin-unk"  (cf-rejects-error? (lambda () (c-lower-binary 'bogus (list a b) #f))))
      (cf-assert-true! "un-f16"   (%str-contains? (c-tree->string (c-lower-unary 'f16-bits-to-f32 a #t)) "__half2float"))
      (cf-assert-true! "arr-0"    (cf-rejects-error? (lambda () (c-lower-array-decl 'float 'arr 0 #f))))
      (cf-assert-true! "csa-0"    (cf-rejects-error? (lambda () (c-lower-const-static-array 'float 't 0 '() #f))))
      (cf-assert-true! "bar-tg"   (%str-contains? (c-tree->string (c-lower-barrier 'threadgroup #t)) "__syncthreads"))
      (cf-assert-true! "bar-sg"   (%str-contains? (c-tree->string (c-lower-barrier 'simdgroup #t)) "__syncwarp"))
      (cf-assert-true! "bar-dev"  (%str-contains? (c-tree->string (c-lower-barrier 'device #t)) "__threadfence"))
      (cf-assert-true! "bar-bad"  (cf-rejects-error? (lambda () (c-lower-barrier 'bogus-scope #f))))
      (cf-assert-true! "pu-ok"    (%str-contains? (c-tree->string (c-lower-pragma-unroll 4 #f)) "#pragma unroll(4)"))
      (cf-assert-true! "pu-cu"    (%str-contains? (c-tree->string (c-lower-pragma-unroll 4 #t)) "#pragma unroll 4"))
      (cf-assert-true! "pu-0"     (cf-rejects-error? (lambda () (c-lower-pragma-unroll 0 #f))))
      (cf-assert-true! "pu-flt"   (cf-rejects-error? (lambda () (c-lower-pragma-unroll 1.5 #f))))
      (cf-assert-true! "uf-0"     (cf-rejects-error? (lambda () (c-lower-unroll-for 'i 0 '() #f)))))

    ;; 6. Full C11 header (linear macro join) & portable GPU kernel lowering (MSL + CUDA)
    (let ((hdr (render-c-ast
                 '(c-header TEST_GUARD_H ("Generated test")
                    (c-define-u32 FOO 42 "foo val")
                    (c-define-bit BIT_A 3 "bit a")
                    (c-define-mask ALL_MASK BIT_A FOO)
                    (c-define-xmacro XTAB ROW (1 2) (3 4))
                    (c-define-msl-insts MSL_I INST (1 2))
                    (c-struct pair_t (uint32_t x) (uint32_t y))))))
      (cf-assert-true! "hdr-g"    (%str-contains? hdr "#ifndef TEST_GUARD_H"))
      (cf-assert-true! "hdr-mask" (%str-contains? hdr "BIT_A |"))
      (cf-assert-true! "hdr-xmac" (%str-contains? hdr "#define XTAB(ROW)")))

    (let* ((k-ir '(gpu-unit
                    (kernel k_add
                      (((device const float*) a (buffer 0))
                       ((device float*) out (buffer 1))
                       (uint tid thread_index_in_threadgroup))
                      (decl float v (ref a tid))
                      (decl uint s tid)
                      (>>= s (u 1))
                      (set! (ref out tid) (+ v (f 1.0)))
                      (tg-barrier))))
           (msl  (render-gpu-ast k-ir 'metal))
           (cuda (render-gpu-ast k-ir 'cuda)))
      (cf-assert-true! "msl-shr"  (%str-contains? msl ">>="))
      (cf-assert-true! "msl-out"  (%str-contains? msl "threadgroup_barrier"))
      (cf-assert-true! "cuda-out" (%str-contains? cuda "__syncthreads"))
      (cf-assert-true! "cuda-tid" (%str-contains? cuda "threadIdx.x"))
      (cf-assert-true! "bad-unit" (cf-rejects-error? (lambda () (sexpr->c-tree '(bad-unit) #f))))))

  concurrency-check!:
  (lambda ()
    (let ((k-ir '(gpu-unit
                   (kernel k_p8
                     (((device float*) x (buffer 0))
                      (uint tid thread_index_in_threadgroup))
                     (set! (ref x tid) (fma (ref x tid) (f 2.0) (f 0.5)))))))
      (let ((threads
             (let lp ((i 0) (acc '()))
               (if (fx>= i 8)
                 acc
                 (lp (fx+ i 1)
                     (cons (spawn
                             (lambda ()
                               (let k ((j 0))
                                 (when (fx< j 15)
                                   (cf-assert-true! "c-sealed" (c-ast-sealed?))
                                   (cf-assert-true! "c-msl"    (%str-contains? (render-msl-ast k-ir) "fma"))
                                   (cf-assert-true! "c-cuda"   (%str-contains? (render-cuda-ast k-ir) "__fmaf_rn"))
                                   (k (fx+ j 1))))))
                           acc))))))
        (for-each thread-join! threads))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "lutCount"))
          (bad? (cf-state-bool st "nanNegUOrBadScopeAdmitted"))
          (sld? (cf-state-bool st "cAstSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 5)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! CompilerAbiCAstSafetySpec. args))
