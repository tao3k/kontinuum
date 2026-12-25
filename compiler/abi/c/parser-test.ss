;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `gerbil-parser` Development Loader & Syntax Corpus for the
;;; Canonical C11 / Apple Metal MSL / NVIDIA CUDA C++ Language Pack
;;; (`compiler/abi/c/parser-test.ss`).

(import (only-in :gerbil-parser/language-support/fixture defsyntax-corpus)
        (only-in :gerbil-parser/language-support/development
                 deflanguage-development-loader run-language-test)
        ./parser)

(export c-fixtures
        c-test-language
        run-c-corpus-conformance!)

(defsyntax-corpus c-fixtures
  (identity "c" "c11-msl-cuda-v1" "c11-msl-cuda.v1")
  (accepted
    ("c/c11-header-typedef-assert" c11-header-typedef-assert
     (text "/* C11 ABI Header */\n#ifndef KONT_TEST_H\n#define KONT_TEST_H\ntypedef struct {\n    uint32_t flags;\n} kont_hdr_t;\n_Static_assert(((sizeof(kont_hdr_t) & 3u) == 0u), \"align4\");\n#endif\n")
     TranslationUnit (DirectiveItem TypedefStructDecl StaticAssertDecl SizeofExpr BinaryExpr GroupedExpr))
    ("c/metal-kernel-structured" metal-kernel-structured
     (text "#include <metal_stdlib>\nusing namespace metal;\nstruct P { uint B; };\nkernel void k(device const float* X [[buffer(0)]], constant P& p [[buffer(1)]], uint tid [[thread_index_in_threadgroup]]) {\n    threadgroup half4 lut[256];\n    const float v = (float)(tid + 1u);\n    if (tid < p.B) {\n        X[tid] = fma(v, float4(as_type<half4>(ushort4(1u, 2u, 3u, 4u))).x, 0.0f);\n    }\n}\n")
     TranslationUnit (UsingDecl StructDecl KernelDecl ParamDecl MetalAttr SharedDecl VarDeclStmt IfStmt AssignExpr CallExpr TemplateCallExpr IndexExpr MemberExpr))
    ("c/cuda-kernel-structured" cuda-kernel-structured
     (text "#include <cuda_runtime.h>\n__device__ __forceinline__ float dot1(float a, float b) { return __fmaf_rn(a, b, 0.0f); }\n__global__ void k(const float* __restrict__ X, float* __restrict__ Y, uint32_t N) {\n    __shared__ short4 lut[256];\n    const uint32_t i = threadIdx.x;\n    if (i < N) { Y[i] = dot1(X[i], (i > 0u ? X[i] : -X[i])); }\n}\n")
     TranslationUnit (InlineFnDecl KernelDecl SharedDecl VarDeclStmt IfStmt AssignExpr CallExpr ConditionalExpr UnaryExpr)))
  (rejected
    ("c/reject-token-soup" reject-token-soup
     (text "kernel void bad(device float* X [[buffer(0)]]) { a + * / == ? ; }\n"))
    ("c/reject-unclosed-block" reject-unclosed-block
     (text "kernel void broken(device float* X [[buffer(0)]]) {\n"))))

(deflanguage-development-loader c-test-language
  (grammar c-language-grammar)
  (parse parse-c-test)
  (slots metadata: '((grammar-format . concise-dsl))
         fixtures: c-fixtures))

(def (run-c-corpus-conformance!)
  (run-language-test c-test-language 'fixtures))
