;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True-SMP Server Integration Suite:
;;;   - Unified C11 Plan Bytecode VM (`kont_plan_vm_exec`) across CPU + Apple Metal
;;;     for Dense GQA, DeepSeek MLA-MoE, AND Hybrid DeltaNet SSM (Qwen 3.5 `SSSA`),
;;;     verifying 0-ULP bit-exact logits FNV-64 parity, fused cross-layer op tracking,
;;;     and fail-closed rejection of forged digests, non-0ULP ops, and mismatched schedules.
;;;   - Cross-Backend Typed Structural GPU Kernel AST (`compiler/abi/gpu-ast.ss` +
;;;     `compiler/abi/c-ast.ss` + `kernel/tile-pipeline/cross-backend-ast.ss`):
;;;     ONE shared closed `defstruct` AST emits BOTH Apple Silicon Metal MSL
;;;     (live-compiled on `MTLDevice`) AND NVIDIA CUDA C++ (live syntax-verified
;;;     with `c++ -std=c++17 -fsyntax-only -Wall -Wextra -Werror`).

(import :std/test
        :std/os/pid
        :std/misc/ports
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/abi/gpu-ast
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/kernel/tile-pipeline/cross-backend-ast)

(export plan-vm-and-cross-backend-ast-test)

(def (%run-model-trace backend model plan-or-false steps)
  (let* ((bpb  (c-kont-model-kv-block-bytes model))
         (a    (c-kont-arena-create 32 bpb))
         (_    (when (= (c-kont-model-ssm-decoupled model) 1)
                 (c-kont-arena-attach-ssm-pool a 16 (c-kont-model-ssm-pool-slot-bytes model))))
         (eng  (c-kont-engine-create backend model a 8 32))
         (bctx (c-kont-batch-ctx-create model 8 32))
         (seq  (c-kont-seq-create a 8)))
    (dynamic-wind
      void
      (lambda ()
        (when plan-or-false
          (using (p plan-or-false :- compiled-plan)
            (let ((rc (c-kont-engine-install-plan-bytecode-u32
                        eng 2 (if p.audit-0ulp? 1 0) p.u32-words p.op-count
                        p.n-layers p.generation p.fused-saved-ops p.digest)))
              (check rc => 1)
              (check (c-kont-engine-active-plan-digest eng) => p.digest))))
        (let lp ((pos 0) (tok 1) (acc '()))
          (if (>= pos steps)
            (values (reverse acc) (c-kont-batch-spec-op-dispatches bctx))
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (let ((rc (c-kont-engine-batch-exec eng bctx 1 1)))
                (unless (= rc 1)
                  (error "engine-batch-exec failed in Plan VM test" backend rc pos))
                (let ((next-tok (c-kont-batch-result-token bctx 0))
                      (lhash    (c-kont-engine-batch-logits-fnv64 eng 0)))
                  (lp (+ pos 1) next-tok (cons (cons next-tok lhash) acc))))))))
      (lambda ()
        (c-kont-seq-release-all seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (c-kont-arena-destroy a)))))

(def (%cuda-syntax-check-source! src fn-tag)
  (let* ((dir     (string-append "/tmp/kont-p4-cuda-chk-" (number->string (getpid)) "-" fn-tag))
         (inc-dir (string-append dir "/inc"))
         (cu-path (string-append dir "/kernel.cpp"))
         (rt-h    (string-append inc-dir "/cuda_runtime.h"))
         (fp16-h  (string-append inc-dir "/cuda_fp16.h")))
    (dynamic-wind
      void
      (lambda ()
        (create-directory* inc-dir)
        (call-with-output-file rt-h
          (lambda (op)
            (display
              (string-append
                "#pragma once\n"
                "#include <stdint.h>\n"
                "#include <math.h>\n"
                "#define __global__\n"
                "#define __device__\n"
                "#define __forceinline__ inline\n"
                "#define __shared__ static\n"
                "struct dim3 { uint32_t x, y, z; };\n"
                "extern dim3 blockIdx, threadIdx;\n"
                "inline void __syncthreads(void) {}\n"
                "inline void __threadfence(void) {}\n"
                "inline float __shfl_down_sync(uint32_t, float v, uint32_t) { return v; }\n"
                "inline float __shfl_xor_sync(uint32_t, float v, uint32_t) { return v; }\n"
                "inline float __fmaf_rn(float a, float b, float c) { return a * b + c; }\n"
                "inline float __fadd_rn(float a, float b) { return a + b; }\n"
                "inline float __fmul_rn(float a, float b) { return a * b; }\n"
                "inline float rsqrtf(float x) { return 1.0f / sqrtf(x); }\n")
              op)))
        (call-with-output-file fp16-h
          (lambda (op)
            (display
              (string-append
                "#pragma once\n"
                "#include <stdint.h>\n"
                "struct __half { uint16_t raw; };\n"
                "inline __half __ushort_as_half(uint16_t u) { return __half{u}; }\n"
                "inline float __half2float(__half h) { return (float)h.raw; }\n")
              op)))
        (call-with-output-file cu-path (lambda (op) (display src op)))
        (let* ((proc (open-process
                       (list path: "c++"
                             arguments: (list "-std=c++17" "-fsyntax-only" "-Wall" "-Wextra" "-Werror"
                                              "-Wno-unused-command-line-argument"
                                              (string-append "-I" inc-dir) cu-path)
                             stderr-redirection: #t)))
               (out  (read-all-as-string proc))
               (st   (process-status proc)))
          (unless (= st 0)
            (error "CUDA C++ syntax check failed" fn-tag st out))
          #t))
      (lambda ()
        (for-each (lambda (p) (when (file-exists? p) (with-catch void (lambda () (delete-file p)))))
                  (list cu-path rt-h fp16-h))
        (for-each (lambda (d) (when (file-exists? d) (with-catch void (lambda () (delete-directory d)))))
                  (list inc-dir dir))))))

(def (%has-sub? hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (if (or (= nl 0) (> nl hl))
      #f
      (let ((lim (- hl nl)))
        (let outer ((i 0))
          (if (> i lim)
            #f
            (let inner ((j 0))
              (cond
               ((= j nl) #t)
               ((char=? (string-ref hay (+ i j)) (string-ref needle j)) (inner (+ j 1)))
               (else (outer (+ i 1)))))))))))

(def plan-vm-and-cross-backend-ast-test
  (test-suite "P3 Unified Plan Bytecode VM & P4 Cross-Backend S-Expr Kernel AST Emitter"
    (test-case "1. P3 Unified Plan Bytecode VM 0-ULP parity across CPU & Metal (Dense GQA, MLA-MoE, Hybrid DeltaNet SSM)"
      (check (c-kont-plan-bytecode-self-test) => 1)
      (let* ((backends (if (= (c-kont-backend-available "metal") 1) '("cpu" "metal") '("cpu")))
             (m-gqa    (c-kont-model-create 2 64 4 2 128 64 4 8101))
             (m-mla    (c-kont-model-create-mla-moe 2 128 4 48 32 16 8 2 96 64 64 8 8102))
             (m-ssm    (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 64 4 8103)))
        (dynamic-wind
          void
          (lambda ()
            (for-each
              (lambda (bname)
                (let* ((bsym     (if (string=? bname "metal") 'apple-metal 'cpu-portable))
                       (p-gqa    (compile-plan-bytecode 'gqa-dense 2 bsym #t 'mixed 1 #f '()))
                       (p-mla    (compile-plan-bytecode 'mla-moe 2 bsym #t 'mixed 1 #f '()))
                       (p-ssm    (compile-sexpr-model-plan
                                   '(model-plan
                                      (arch qwen35-hybrid-dense)
                                      (n-layers 4)
                                      (unroll? #t)
                                      (layer-schedule (ssm ssm ssm gqa))
                                      (qk-norm? #t)
                                      (ffn dense-swiglu)
                                      (hadamard? #f)
                                      (looped? #f))
                                   bsym #t 'mixed 1)))
                  ;; 1a. Dense GQA baseline == Plan Bytecode VM (bit-exact FNV-64 logits!)
                  (let-values (((tr-base _d0) (%run-model-trace bname m-gqa #f 4))
                               ((tr-plan d1)  (%run-model-trace bname m-gqa p-gqa 4)))
                    (check tr-plan => tr-base)
                    (check (> d1 0) => #t))
                  ;; 1b. DeepSeek MLA-MoE baseline == Plan Bytecode VM
                  (let-values (((tr-base _d0) (%run-model-trace bname m-mla #f 4))
                               ((tr-plan d1)  (%run-model-trace bname m-mla p-mla 4)))
                    (check tr-plan => tr-base)
                    (check (> d1 0) => #t))
                  ;; 1c. Hybrid DeltaNet SSM (Qwen 3.5 `SSSA` unrolled 4L + fused cross-layer ops!)
                  (let-values (((tr-base _d0) (%run-model-trace bname m-ssm #f 4))
                               ((tr-plan d1)  (%run-model-trace bname m-ssm p-ssm 4)))
                    (check tr-plan => tr-base)
                    (check (> d1 0) => #t)
                    (check (compiled-plan-unrolled? p-ssm) => #t)
                    (when (eq? bsym 'apple-metal)
                      (check (> (compiled-plan-fused-saved-ops p-ssm) 0) => #t)))))
              backends))
          (lambda ()
            (when m-gqa (c-kont-model-destroy m-gqa))
            (when m-mla (c-kont-model-destroy m-mla))
            (when m-ssm (c-kont-model-destroy m-ssm))))))

    (test-case "2. P3 Fail-closed VM custody rejects mismatched unrolled Hybrid SSM layer schedule"
      (let* ((m-ssm (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 64 4 8104))
             (bpb   (c-kont-model-kv-block-bytes m-ssm))
             (a     (c-kont-arena-create 16 bpb))
             (eng   (c-kont-engine-create "cpu" m-ssm a 4 16))
             (bctx  (c-kont-batch-ctx-create m-ssm 4 16))
             (seq   (c-kont-seq-create a 4))
             ;; Deliberately invert layer 0 (SSM) to `gqa` and layer 3 (GQA) to `ssm`!
             (bad-p (compile-plan-bytecode 'hybrid-ssm-moe 4 'cpu-portable #t 'mixed 1 #f '(gqa ssm ssm ssm))))
        (dynamic-wind
          void
          (lambda ()
            (using (p bad-p :- compiled-plan)
              (check (c-kont-engine-install-plan-bytecode-u32
                       eng 2 1 p.u32-words p.op-count p.n-layers p.generation p.fused-saved-ops p.digest) => 1))
            (c-kont-batch-reset bctx)
            (c-kont-batch-push-unmasked bctx seq 0 1)
            ;; VM MUST fail closed (rc == 0) when unrolled schedule disagrees with physical layer kind!
            (check (c-kont-engine-batch-exec eng bctx 1 1) => 0))
          (lambda ()
            (c-kont-seq-release-all seq)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (c-kont-arena-destroy a)
            (c-kont-model-destroy m-ssm)))))

    (test-case "3. Typed Structural Cross-Backend GPU AST emits live-compiled Metal MSL & zero-warning CUDA C++"
      (let* ((msl-suite  (stage-gpu-27b-suite 'apple-metal 5120 256 8))
             (cuda-suite (stage-gpu-27b-suite 'cuda-sm89 5120 256 8)))
        (check (length msl-suite) => 5)
        (check (length cuda-suite) => 5)
        ;; Negative fast-math & FP16-accumulator mutants MUST fail structural Audit0ULP audit!
        (check (gpu-ast-audit-0ulp-clean? (stage-gpu-negative-mutant-fastmath 'cuda-sm89)) => #f)
        (check (gpu-ast-audit-0ulp-clean? (stage-gpu-negative-mutant-fp16-accum 'apple-metal)) => #f)
        (check-exception
          (finalize-staged-gpu-kernel 'cuda-sm89 "bad" "kont_bad_fastmath" 256
                                      (stage-gpu-negative-mutant-fastmath 'cuda-sm89) #t)
          error?)
        (check-exception
          (finalize-staged-gpu-kernel 'apple-metal "bad_fp16" "kont_bad_fp16_accum" 256
                                      (stage-gpu-negative-mutant-fp16-accum 'apple-metal) #t)
          error?)
        ;; Construction-time invariants reject raw syntax strings and duplicate buffer slots!
        (check-exception (gpu-ident "x; system(0)") error?)
        (check-exception (gpu-array-decl (gpu-type 'float) 'a 0) error?)
        (check-exception
          (gpu-unit 'portable
            (list (gpu-kernel 'dup_buf
                    (list (gpu-param (gpu-type 'float space: 'device ptr?: #t) 'a '(buffer 0))
                          (gpu-param (gpu-type 'float space: 'device ptr?: #t) 'b '(buffer 0)))
                    '())))
          error?)
        ;; Every Apple Metal MSL kernel: typed `gpu-unit-form`, exact AST-derived SRAM, live MTLDevice compile!
        (for-each
          (lambda (k)
            (using (gk k :- staged-gpu-kernel)
              (check (gpu-unit-form? gk.ast) => #t)
              (check gk.sram-bytes => (gpu-ast-static-sram-bytes gk.ast))
              (check gk.audit-0ulp? => #t)
              (check (gpu-ast-audit-0ulp-clean? gk.ast) => #t)
              (check (%has-sub? gk.source "kernel void ") => #t)
              (check (%has-sub? gk.source "#include <metal_stdlib>") => #t)
              (when (= (c-kont-backend-available "metal") 1)
                (check (c-kont-metal-verify-msl-compiles gk.source gk.fn-name) => 1))))
          msl-suite)
        ;; Every NVIDIA CUDA C++ kernel: emitted from the EXACT SAME typed AST, passes strict C++17 -Werror!
        (for-each
          (lambda (k)
            (using (gk k :- staged-gpu-kernel)
              (check (gpu-unit-form? gk.ast) => #t)
              (check gk.sram-bytes => (gpu-ast-static-sram-bytes gk.ast))
              (check gk.audit-0ulp? => #t)
              (check (gpu-ast-audit-0ulp-clean? gk.ast) => #t)
              (check (%has-sub? gk.source "__global__ void ") => #t)
              (check (%has-sub? gk.source "__shfl_down_sync(0xFFFFFFFFu, ") => #t)
              (check (%has-sub? gk.source "__fmaf_rn(") => #t)
              (check (%cuda-syntax-check-source! gk.source gk.op) => #t)))
          cuda-suite)))))
