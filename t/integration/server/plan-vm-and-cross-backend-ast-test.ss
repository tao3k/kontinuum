;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Integration Suite:
;;;   - Unified C11 Plan Bytecode VM (`kont_plan_vm_exec`) across CPU + Apple Metal
;;;     for Dense GQA, DeepSeek MLA-MoE, AND Hybrid DeltaNet SSM (Qwen 3.5 `SSSA`),
;;;     verifying 0-ULP bit-exact logits FNV-64 parity, fused cross-layer op tracking,
;;;     and fail-closed rejection of forged digests, non-0ULP ops, and mismatched schedules.
;;;   - Cross-Backend Single-Grammar C11/MSL/CUDA CST (`compiler/abi/c/` +
;;;     `compiler/abi/gpu-dsl.ss` + `compiler/abi/c-ast.ss` +
;;;     `kernel/tile-pipeline/features/msl-staging/cross-backend-ast.ss`):
;;;     ONE unified `gerbil-parser` `compiler/abi/c/grammar.ss` CST emits BOTH Apple Silicon
;;;     Metal MSL (live-compiled on `MTLDevice`) AND NVIDIA CUDA C++ (live
;;;     syntax-verified with `c++ -std=c++17 -fsyntax-only -Wall -Wextra -Werror`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/std/lease/profile-bundle
        :std/test
        :std/os/pid
        :std/misc/ports
        :std/sync/atomic
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/graph-ir/plan-bytecode
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/runtime/evolution/device-eval-adapter
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging)

(export plan-vm-and-cross-backend-ast-test)

(def (%run-model-trace backend model plan-or-false steps)
  (let* ((bpb  (c-kont-model-kv-block-bytes model))
         (a    (emmu-arena-create 32 bpb))
         (_    (when (= (c-kont-model-ssm-decoupled model) 1)
                 (emmu-arena-attach-ssm-pool! a 16 (c-kont-model-ssm-pool-slot-bytes model))))
         (eng  (c-kont-engine-create backend model a 8 32))
         (bctx (c-kont-batch-ctx-create model 8 32))
         (seq  (emmu-seq-create a 8)))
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
        (emmu-seq-release-all! seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)))))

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
                "struct float2 { float x, y; };\n"
                "struct float4 { float x, y, z, w; };\n"
                "struct short4 { short x, y, z, w; };\n"
                "inline float4 make_float4(float x, float y, float z, float w) { return float4{x, y, z, w}; }\n"
                "inline short4 make_short4(short x, short y, short z, short w) { return short4{x, y, z, w}; }\n"
                "extern dim3 blockIdx, threadIdx;\n"
                "inline void __syncthreads(void) {}\n"
                "inline void __threadfence(void) {}\n"
                "inline float __shfl_down_sync(uint32_t, float v, uint32_t) { return v; }\n"
                "inline float __shfl_xor_sync(uint32_t, float v, uint32_t) { return v; }\n"
                "inline float __shfl_sync(uint32_t, float v, uint32_t) { return v; }\n"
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
             (a     (emmu-arena-create 16 bpb))
             (eng   (c-kont-engine-create "cpu" m-ssm a 4 16))
             (bctx  (c-kont-batch-ctx-create m-ssm 4 16))
             (seq   (emmu-seq-create a 4))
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
            (emmu-seq-release-all! seq)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! a)
            (c-kont-model-destroy m-ssm)))))

    (test-case "3. Typed Structural Cross-Backend GPU AST emits live-compiled Metal MSL & zero-warning CUDA C++"
      (let* ((msl-suite  (stage-gpu-27b-suite 'apple-metal 5120 256 8))
             (cuda-suite (stage-gpu-27b-suite 'cuda-sm89 5120 256 8)))
        (check (length msl-suite) => 8)
        (check (length cuda-suite) => 8)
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
        ;; Construction-time CST invariants reject raw syntax strings, 0-size arrays, and duplicate buffer slots!
        (check-exception (c-tok-ident "x; system(0)") error?)
        (check-exception (c-lower-array-decl 'float 'a 0 #f) error?)
        (check-exception
          (c-translation-unit
            (list (c-lower-kernel 'dup_buf
                    '(((device float*) a (buffer 0))
                      ((device float*) b (buffer 0)))
                    '() #f)))
          error?)
        ;; Every Apple Metal MSL kernel: unified `compiler/abi/c/` CST (`TranslationUnit`), exact SRAM, live MTLDevice compile!
        (for-each
          (lambda (k)
            (using (gk k :- staged-gpu-kernel)
              (check (c-node-of? gk.ast 'TranslationUnit) => #t)
              (check gk.sram-bytes => (c-tree-static-sram-bytes gk.ast))
              (check gk.audit-0ulp? => #t)
              (check (c-tree-audit-0ulp-clean? gk.ast) => #t)
              (check (%has-sub? gk.source "kernel void ") => #t)
              (check (%has-sub? gk.source "#include <metal_stdlib>") => #t)
              (when (%has-sub? gk.op "ptq1_")
                (check gk.sram-bytes => 2560)
                (check (%has-sub? gk.source "threadgroup half4 lut4[256];") => #t)
                (check (%has-sub? gk.source "threadgroup half lut1[256];") => #t)
                (check (%has-sub? gk.source "simd_shuffle_xor(") => #t))
              (when (= (c-kont-backend-available "metal") 1)
                (check (c-kont-metal-verify-msl-compiles gk.source gk.fn-name) => 1))))
          msl-suite)
        ;; Every NVIDIA CUDA C++ kernel: unified `compiler/abi/c/grammar.ss` CST, passes strict C++17 -Werror!
        (for-each
          (lambda (k)
            (using (gk k :- staged-gpu-kernel)
              (check (c-node-of? gk.ast 'TranslationUnit) => #t)
              (check gk.sram-bytes => (c-tree-static-sram-bytes gk.ast))
              (check gk.audit-0ulp? => #t)
              (check (c-tree-audit-0ulp-clean? gk.ast) => #t)
              (check (%has-sub? gk.source "__global__ void ") => #t)
              (if (%has-sub? gk.op "ptq1_")
                (begin
                  (check gk.sram-bytes => 2560)
                  (check (%has-sub? gk.source "__shared__ short4 lut4[256];") => #t)
                  (check (%has-sub? gk.source "__shfl_xor_sync(0xFFFFFFFFu, ") => #t))
                (check (%has-sub? gk.source "__shfl_down_sync(0xFFFFFFFFu, ") => #t))
              (check (%has-sub? gk.source "__fadd_rn(") => #t)
              (check (%has-sub? gk.source "__fmul_rn(") => #t)
              (when (or (%has-sub? gk.op "q2t_") (%has-sub? gk.op "ptq1_"))
                (check (%has-sub? gk.source "__fmaf_rn(") => #t))
              (check (%cuda-syntax-check-source! gk.source gk.op) => #t)))
          cuda-suite)))

    (test-case "4. Unified Atomic C11 Profile Bundle, Ticket Pinning & O(1) Online Tuner Rollback"
      (reset-server-runtime-profile!)
      (reset-online-profile-tuner!)
      (let* ((tok-path (string-append "/tmp/kont-bundle-tok-" (number->string (getpid)) ".json"))
             (_        (call-with-output-file tok-path
                         (lambda (op)
                           (display
                             (string-append
                               "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                               "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                               "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7"
                               "},\"merges\":[]}}")
                             op))))
             (tok      (c-kont-tok-load tok-path))
             (_        (when (file-exists? tok-path) (delete-file tok-path)))
             (m        (c-kont-model-create 2 64 4 2 128 64 4 9042))
             (bpb      (c-kont-model-kv-block-bytes m))
             (a        (emmu-arena-create 16 bpb))
             (eng      (c-kont-engine-create "cpu" m a 4 16))
             (bctx     (c-kont-batch-ctx-create m 4 16))
             (bctx-pf  (c-kont-batch-ctx-create m 4 16))
             (radix    (radix-create a 32))
             (st       (make-server-state
                         "synth-bundle-test" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
                         16 16 16 bpb 4 64
                         (make-hash-table) (make-hash-table)
                         (create-fact-store) (create-graph-kv-store) #f
                         (make-completion-fifo-gate 'kont-bun-q) #f '()
                         (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         "audit" "native_0ulp" #t 1
                         '() '() (make-atomic-fxbox 0)
                         #f -1 #f
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
        (dynamic-wind
          void
          (lambda ()
            ;; Install Gen 1 unified atomic bundle under Audit0ULP=1 (`det=1`)
            (let* ((cp1  (install-server-runtime-profile! st))
                   (sw1  (compiled-runtime-profile-spec-window cp1))
                   (sw2  (if (= sw1 6) 5 6))
                   (sw3  (if (= sw1 5) 7 5))
                   (dig1 (profile-bundle-active-digest))
                   (kdt1 (c-kont-kernel-dispatch-active-digest)))
              (check (compiled-runtime-profile-generation cp1) => 1)
              (check (profile-bundle-active-generation) => 1)
              (check (> dig1 0) => #t)
              (check (> kdt1 0) => #t)
              ;; Hotswap to Gen 2 — succeeds & bumps bundle digest!
              (let-values (((ok2 cp2) (hotswap-server-runtime-profile! `((spec-window . ,sw2)))))
                (check ok2 => #t)
                (check (compiled-runtime-profile-generation cp2) => 2)
                (check (compiled-runtime-profile-spec-window cp2) => sw2)
                (check (profile-bundle-active-generation) => 2)
                (check (not (= (profile-bundle-active-digest) dig1)) => #t)
                ;; Pin a ticket on Gen 2, trigger O(1) rollback on simulated latency regression (>20%)
                (let ((tk (profile-bundle-acquire-ticket!)))
                  (check (>= tk 0) => #t)
                  (check (online-profile-tuner-rollback-if-regressed! 150 100 500 500) => #t)
                  (check (profile-bundle-active-generation) => 1)
                  (check (profile-bundle-active-digest) => dig1)
                  (check (c-kont-kernel-dispatch-active-digest) => kdt1)
                  (check (compiled-runtime-profile-spec-window (active-runtime-profile)) => sw1)
                  (check (profile-bundle-rollback-count) => 1)
                  ;; While Gen 2 slot still holds an active ticket, Gen 3 install fails closed!
                  (let-values (((ok-pin _r) (hotswap-server-runtime-profile! `((spec-window . ,sw3)))))
                    (check ok-pin => #f))
                  ;; Releasing ticket immediately unblocks Gen 3 atomic hotswap!
                  (profile-bundle-release-ticket! tk)
                  (let-values (((ok3 cp3) (hotswap-server-runtime-profile! `((spec-window . ,sw3)))))
                    (check ok3 => #t)
                    (check (compiled-runtime-profile-spec-window cp3) => sw3)
                    (check (profile-bundle-active-generation) => 2))))))
          (lambda ()
            (reset-online-profile-tuner!)
            (reset-server-runtime-profile!)
            (reset-memory-governor!)
            (actor-exec-shutdown!)
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx-pf)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! a)
            (c-kont-model-destroy m)
            (c-kont-tok-destroy tok)))))

    (test-case "5. Live Apple Metal 0-ULP Qualification & Atomic Promotion of Typed-AST 27B Q2T Kernels"
      (when (= (c-kont-backend-available "metal") 1)
        (c-kont-metal-rollback-psos)
        (let* ((evo  (create-evolution-engine 16 4))
               (cdir ".cache/msl-staging-test-q2t")
               (res  (stage-and-promote-27b-q2t-kernels! evo 512 8 cdir)))
          (dynamic-wind
            void
            (lambda ()
              (check (hash-get res "synthesized") => 2)
              (check (hash-get res "promoted") => 2)
              (check (hash-get res "rejected") => 0)
              (check (>= (hash-get res "metal_pso_generation") 2) => #t))
            (lambda ()
              (c-kont-metal-rollback-psos))))))

    (test-case "6. Live Apple Metal 0-ULP Qualification (memcmp == 0) & Atomic Promotion of Raw PTQ1_0 2.5KiB TG-LUT Kernels"
      (when (= (c-kont-backend-available "metal") 1)
        (c-kont-metal-rollback-psos)
        (let* ((evo  (create-evolution-engine 16 4))
               (cdir ".cache/msl-staging-test-ptq1")
               (res  (stage-and-promote-kernel-profile!
                       +kernel-profile-apple8-ptq1-raw+ evo '((hidden . 512)) #t cdir 8 "metal")))
          (dynamic-wind
            void
            (lambda ()
              (check (hash-get res "synthesized") => 3)
              (check (hash-get res "promoted") => 3)
              (check (hash-get res "rejected") => 0)
              (check (>= (hash-get res "metal_pso_generation") 3) => #t))
            (lambda ()
              (c-kont-metal-rollback-psos))))))))
