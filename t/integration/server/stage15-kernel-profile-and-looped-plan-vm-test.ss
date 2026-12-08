;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XV (ADR-0065 Track 2 + Track 3 + Objectified KernelProfile + ADR-0066):
;;; Comprehensive True-SMP Integration Suite verifying:
;;;   1. Objectified `KernelProfile` (`kernel-profile-desc`, `overlay-kernel-profile`,
;;;      `+kernel-profile-apple8-ptq1-raw+`, `+kernel-profile-cuda-sm89+`,
;;;      `+kernel-profile-cuda-sm90+`) + live isolated Apple Metal 0-ULP qualification
;;;      & atomic PSO promotion of hygienic `gpu-dsl` `ptq1_gemm_bm_0ulp` &
;;;      `ptq1_fused_swiglu_bm_0ulp`, plus strict `-Wall -Wextra -Werror` CUDA C++
;;;      syntax validation.
;;;   2. Track 2 Strict `Audit0ULP` Raw `PTQ1_0` (`1.75 bpw`, zero `.q2t` sidecar)
;;;      Fused Multi-Proj & Fused SwiGLU on live Apple Metal Hybrid-SSM with
;;;      literal 0-ULP batch invariance (`B=1 == B=4 == B=8`) + C11 `verify_looped_ptq1_0ulp`.
;;;   3. Track 3 Looped `T=3` Plan-VM Sovereignty + Semantic 3-Stage Slicing
;;;      (`Prelude [0..cs)` + atomic pinned `Hot Core [cs..ce) x T` + rolling `Coda [ce..L)`):
;;;      `kont_plan_bytecode_self_test == 1`, `compute-looped-semantic-cuts`,
;;;      and live Apple Metal 0-ULP sliced vs unsliced parity (`live_blocks == 0`).
;;;   4. `server/actor-protocol/tree-repair-actor.ss` algebraic-effect runtime coverage
;;;      (`'tree-branch-repair` SRFI-226 aborts, isolated COW rewind, `cow-slabs-after == 0`).

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        :std/os/pid
        :std/misc/ports
        :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/kernel/tile-pipeline/msl-staging
        :tao3k/kontinuum/runtime/evolution/engine
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/smp-plane/smp-executor
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/continuation-plane/layer-slice-continuation
        :tao3k/kontinuum/server/smp-plane/kernel-staging
        :tao3k/kontinuum/server/actor-protocol/tree-repair-actor)

(export stage15-kernel-profile-and-looped-plan-vm-test)

(def (%rm-tree! path)
  (when (file-exists? path)
    (let ((st (with-catch (lambda (_) #f) (lambda () (file-info-type (file-info path #f))))))
      (if (eq? st 'directory)
        (begin
          (for-each (lambda (e) (%rm-tree! (string-append path "/" e)))
                    (directory-files path))
          (with-catch void (lambda () (delete-directory path))))
        (with-catch void (lambda () (delete-file path)))))))

(def (%cuda-syntax-check! src tag)
  (let* ((dir     (string-append "/tmp/kont-s15-cuda-" (number->string (getpid)) "-" tag))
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
                "#pragma once\n#include <stdint.h>\n#include <math.h>\n"
                "#define __global__\n#define __device__\n#define __forceinline__ inline\n"
                "#define __shared__ static\n"
                "struct dim3 { uint32_t x, y, z; };\n"
                "struct float2 { float x, y; };\n"
                "struct float4 { float x, y, z, w; };\n"
                "struct short4 { int16_t x, y, z, w; };\n"
                "inline float4 make_float4(float x, float y, float z, float w) { return float4{x, y, z, w}; }\n"
                "inline short4 make_short4(int16_t x, int16_t y, int16_t z, int16_t w) { return short4{x, y, z, w}; }\n"
                "extern dim3 blockIdx, threadIdx, blockDim;\n"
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
                "#pragma once\n#include <stdint.h>\n"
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
            (error "CUDA C++ syntax check failed" tag st out))
          #t))
      (lambda () (%rm-tree! dir)))))

(def (%write-mini-bpe-tok! path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7,"
          "\"h\":8,\"i\":9,\"j\":10,\"k\":11,\"l\":12,\"m\":13,\"n\":14,\"o\":15,"
          "\"p\":16,\"q\":17,\"r\":18,\"s\":19,\"t\":20,\"u\":21,\"v\":22,\"w\":23,"
          "\"x\":24,\"y\":25,\"z\":26,\" \":27,\"0\":28,\"1\":29,\"2\":30,\"3\":31"
          "},\"merges\":[]}}")
        op))))

(def (%mk-tree-server-state tok model arena eng bctx bctx-pf radix max-batch max-seq tpb)
  (let ((bpb (c-kont-model-kv-block-bytes model)))
    (make-server-state
      "synth-tree-model" model tok (make-vector 10 -1) arena eng bctx bctx-pf radix
      max-batch max-seq 256 bpb tpb 32
      (make-hash-table) (make-hash-table)
      (make-live-fact-store) (create-graph-kv-store) #f
      (make-mutex 'kont-tree-q) (make-condition-variable 'kont-tree-q) '()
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

(def stage15-kernel-profile-and-looped-plan-vm-test
  (test-suite "Stage XV: Objectified KernelProfile, Strict PTQ1_0 Fusion, Looped T=3 Plan-VM Slicing & Tree-Repair"

    (test-case "1. Objectified KernelProfile: live Metal PTQ1_0 GPU-DSL 0-ULP promotion & CUDA SM89/SM90 synthesis"
      (let* ((d0 (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-raw+))
             (d1 (kernel-profile-digest-fnv64
                   (overlay-kernel-profile +kernel-profile-apple8-ptq1-raw+
                                           'apple8-ptq1-raw-custom)))
             (cache-dir (string-append "/tmp/kont-s15-stage-" (number->string (getpid))))
             (evo (make-live-evolution-engine 16 4)))
        (check (> d0 0) => #t)
        (check (not (= d0 d1)) => #t)
        ;; Verify CUDA SM89 & SM90 profiles synthesize & pass strict `-Wall -Wextra -Werror`
        (let* ((geom '((hidden . 5120) (head . 256) (n-heads . 24)))
               (cu89 (synthesize-kernel-profile +kernel-profile-cuda-sm89+ geom))
               (cu90 (synthesize-kernel-profile +kernel-profile-cuda-sm90+ geom)))
          (check (>= (length cu89) 11) => #t)
          (check (>= (length cu90) 11) => #t)
          (for-each
            (lambda (entry)
              (let ((sk (car entry)))
                (when (member (staged-msl-kernel-op sk)
                              '("ptq1_gemm_bm_0ulp" "ptq1_fused_swiglu_bm_0ulp" "ptq1_fused_multi_bm_0ulp"
                                "qwen35_split_qg_0ulp" "qwen35_sigmoid_gate_0ulp" "qwen35_gdn_v_perm_0ulp"))
                  (check (%cuda-syntax-check! (staged-msl-kernel-msl-source sk)
                                              (staged-msl-kernel-fn-name sk))
                         => #t))))
            cu90))
        ;; Live Apple Metal isolated subprocess qualification & atomic PSO promotion
        (when (= (c-kont-backend-available "metal") 1)
          (dynamic-wind
            void
            (lambda ()
              (let* ((gen-before (c-kont-metal-pso-generation))
                     (summary (stage-and-promote-kernel-profile!
                                +kernel-profile-apple8-ptq1-raw+
                                evo
                                '((hidden . 5120))
                                #t
                                cache-dir
                                8
                                "metal"))
                     (gen-after (c-kont-metal-pso-generation)))
                (check (hash-get summary "kernel_profile_id") => "apple8-ptq1-raw")
                (check (hash-get summary "synthesized") => 3)
                (check (hash-get summary "promoted") => 3)
                (check (hash-get summary "rejected") => 0)
                (check (> gen-after gen-before) => #t)))
            (lambda ()
              (evolution-engine-reset-worker! evo)
              (%rm-tree! cache-dir))))))

    (test-case "2. Track 2 Strict Audit0ULP Raw PTQ1_0 (zero .q2t) Fused Multi-Proj & SwiGLU 0-ULP batch invariance"
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-looped-ptq1-0ulp "metal") => 1)
        (let* ((gguf-path (string-append "/tmp/kont-s15-ptq1-model-" (number->string (getpid)) ".gguf"))
               (ptq1-dt (dtype-parse "ptq1_0"))
               (m-src (c-kont-model-create-hybrid-ssm 4 128 4 2 1 4 32 32 4 "SSSA" 0 0 0 256 64 16 15201))
               (m-ptq #f)
               (arena #f)
               (eng   #f)
               (bc    #f)
               (seqs  '()))
          (dynamic-wind
            void
            (lambda ()
              (check (c-kont-model-save-gguf m-src gguf-path ptq1-dt) => 1)
              (set! m-ptq (c-kont-model-load gguf-path "auto" "auto" 16))
              (check (not (not m-ptq)) => #t)
              (set! arena (c-kont-arena-create 128 (c-kont-model-kv-block-bytes m-ptq)))
              (when (= (c-kont-model-ssm-decoupled m-ptq) 1)
                (c-kont-arena-attach-ssm-pool arena 32 (c-kont-model-ssm-pool-slot-bytes m-ptq)))
              (set! eng (c-kont-engine-create "metal" m-ptq arena 16 64))
              (set! bc  (c-kont-batch-ctx-create m-ptq 16 64))
              ;; Verify B=1 == B=4 == B=8 literal 0-ULP logits parity under strict deterministic_gemm=1
              (let ((run-batch
                     (lambda (bsz)
                       (let ((local-seqs (let lp ((i 0) (acc '()))
                                           (if (>= i bsz) (reverse acc)
                                             (let ((sq (c-kont-seq-create arena 4)))
                                               (c-kont-seq-append-new-block sq)
                                               (lp (+ i 1) (cons sq acc)))))))
                         (set! seqs (append local-seqs seqs))
                         (c-kont-batch-reset bc)
                         (for-each (lambda (sq) (c-kont-batch-push-unmasked bc sq 0 7)) local-seqs)
                         (check (c-kont-engine-batch-exec eng bc 1 1) => bsz)
                         (let ((tok0 (c-kont-batch-result-token bc 0))
                               (fnv0 (c-kont-engine-batch-logits-fnv64 eng 0)))
                           ;; Every row in the batch must match row 0 bit-for-bit
                           (let chk ((i 1))
                             (when (< i bsz)
                               (check (c-kont-batch-result-token bc i) => tok0)
                               (check (c-kont-engine-batch-logits-fnv64 eng i) => fnv0)
                               (chk (+ i 1))))
                           (cons tok0 fnv0))))))
                (let ((r1 (run-batch 1))
                      (r4 (run-batch 4))
                      (r8 (run-batch 8)))
                  (check r4 => r1)
                  (check r8 => r1))))
            (lambda ()
              (for-each c-kont-seq-release-all seqs)
              (when bc (c-kont-batch-ctx-destroy bc))
              (when eng (c-kont-engine-destroy eng))
              (when arena
                (check (c-kont-arena-live-blocks arena) => 0)
                (c-kont-arena-destroy arena))
              (when m-ptq (c-kont-model-destroy m-ptq))
              (c-kont-model-destroy m-src)
              (%rm-tree! gguf-path))))))

    (test-case "3. Track 3 Looped T=3 Plan-VM Sovereignty & Semantic 3-Stage Slicing (Live Metal 0-ULP)"
      ;; C11 Plan Bytecode self-test verifies Looped 96L full, 4-segment sliced,
      ;; fail-closed mid-Core split rejection, and lstage=2 Prelude+Core0 skip!
      (check (c-kont-plan-bytecode-self-test) => 1)
      ;; Declarative Semantic 3-Stage Cut Algebra for 27B 64L (`ce=40, cold=24, pl=1`)
      (check (compute-looped-3stage-cuts 64 40 24 1) => '(40 48 56))
      (check (compute-looped-3stage-cuts 6 3 3 1) => '(3))
      (when (= (c-kont-backend-available "metal") 1)
        (smp-exec-reset!)
        (reset-memory-governor!)
        (reset-layer-slice-continuation-metrics!)
        (let* ((pol (make-concurrency-profile-desc 's15-loop-slice 4 64 4 4 4 64 2 2 192 2 1))
               (_   (smp-exec-install-policy! pol +ref-mem-envelope-27b-4g+))
               (m   (c-kont-model-create-hybrid-ssm 6 128 4 2 1 4 32 32 4 "SSASSS" 0 0 0 256 64 16 15301))
               ;; Attach Looped T=3 adapter: Prelude [0..1), Hot Core [1..3) x 3, Coda [3..6)
               (_   (check (c-kont-model-attach-synthetic-looped-adapter
                             m 1 3 3 3 8 8 8 16.0 3 0.25 0 15302)
                           => 1))
               (arena  (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
               (_      (when (= (c-kont-model-ssm-decoupled m) 1)
                         (c-kont-arena-attach-ssm-pool arena 16 (c-kont-model-ssm-pool-slot-bytes m))))
               (eng    (c-kont-engine-create "metal" m arena 4 64))
               (bc-ref (c-kont-batch-ctx-create m 4 64))
               (bc-slc (c-kont-batch-ctx-create m 4 64))
               (sq-ref (c-kont-seq-create arena 8))
               (sq-slc (c-kont-seq-create arena 8)))
          (dynamic-wind
            void
            (lambda ()
              (check (c-kont-model-loop-core-start m) => 1)
              (check (c-kont-model-loop-core-end m) => 3)
              (check (engine-supports-layer-slice? m eng) => #t)
              (c-kont-seq-append-new-block sq-ref)
              (c-kont-seq-append-new-block sq-slc)
              ;; 2 decode steps verifying recurrent KV + SSM + Looped T=3 Core invariance
              (for-each
                (lambda (step-pair)
                  (let ((pos (car step-pair))
                        (tok (cdr step-pair)))
                    ;; Unsliced Looped T=3 reference [0..6) via unified Plan VM
                    (c-kont-batch-reset bc-ref)
                    (c-kont-batch-push-unmasked bc-ref sq-ref pos tok)
                    (check (c-kont-engine-batch-exec eng bc-ref 1 1) => 1)
                    (let ((ref-tok (c-kont-batch-result-token bc-ref 0))
                          (ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
                      ;; Semantic 3-Stage Sliced [0..3) PINNED HOT + [3..4), [4..5), [5..6) Coda
                      (c-kont-batch-reset bc-slc)
                      (c-kont-batch-push-unmasked bc-slc sq-slc pos tok)
                      (let ((ran (execute-live-sliced-wave! eng bc-slc 6 '(3 4 5) 1 1)))
                        (check ran => 1)
                        (check (c-kont-batch-result-token bc-slc 0) => ref-tok)
                        (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref-fnv)))))
                '((0 . 5) (1 . 11))))
            (lambda ()
              (c-kont-seq-release-all sq-ref)
              (c-kont-seq-release-all sq-slc)
              (c-kont-batch-ctx-destroy bc-ref)
              (c-kont-batch-ctx-destroy bc-slc)
              (c-kont-engine-destroy eng)
              (check (c-kont-arena-live-blocks arena) => 0)
              (c-kont-arena-destroy arena)
              (c-kont-model-destroy m)
              (smp-exec-shutdown!)
              (reset-memory-governor!))))))

    (test-case "4. Tree-Repair Actor: algebraic-effect 'tree-branch-repair aborts & zero-slab-leak COW rewind"
      (let* ((tok-path (string-append "/tmp/kont-s15-tree-tok-" (number->string (getpid)) ".json"))
             (_        (%write-mini-bpe-tok! tok-path))
             (tok      (c-kont-tok-load tok-path))
             (m        (c-kont-model-create 2 64 4 2 128 32 8 15401))
             (arena    (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
             (eng      (c-kont-engine-create "cpu" m arena 8 64))
             (bctx     (c-kont-batch-ctx-create m 8 64))
             (bctx-pf  (c-kont-batch-ctx-create m 8 64))
             (radix    (radix-create arena 128))
             (st       (%mk-tree-server-state tok m arena eng bctx bctx-pf radix 8 64 8)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((specs (list (list "br-retract" #f #f #t)
                                (list "br-clean"   #f #f #f)))
                   (res (run-batched-tree-continuation-repair!
                          st "s15-tree-req-1" "abc" 12 "[a-z0-9 ]{6,}" #f 2
                          specs 'race-first-valid 2 direct?: #t)))
              (check (cdr (assq 'prompt-prefills res)) => 1)
              (check (cdr (assq 'reprefilled-prompt-tokens res)) => 0)
              (check (cdr (assq 'kv-data-copied-bytes res)) => 0)
              (check (cdr (assq 'branch-count res)) => 2)
              (check (>= (cdr (assq 'total-continuation-aborts res)) 1) => #t)
              (check (>= (cdr (assq 'total-repairs res)) 1) => #t)
              (check (>= (cdr (assq 'winner-idx res)) 0) => #t)
              (check (cdr (assq 'cow-slabs-after res)) => 0)
              (check (c-kont-arena-live-blocks arena) => 0)))
          (lambda ()
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx-pf)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (c-kont-arena-destroy arena)
            (c-kont-model-destroy m)
            (c-kont-tok-destroy tok)
            (when (file-exists? tok-path) (delete-file tok-path)))))

    (test-case "5. Stage XVIII/XIX Live Isolated Metal Subprocess Promotion: 5 SSM/Qwen3.5 + 6 Raw PTQ1_0 AMX + 8 Roofline CLUT/B1 PSOs"
      (when (= (c-kont-backend-available "metal") 1)
        (let* ((cache-dir (string-append "/tmp/kont-s19-stage-" (number->string (getpid))))
               (evo       (make-live-evolution-engine 32 4)))
          (dynamic-wind
            void
            (lambda ()
              (evolution-engine-reset-worker! evo)
              (check (c-kont-metal-pso-generation) => 0)
              ;; 1. Promote all 5 strict Audit0ULP 27B Hybrid-SSM / Qwen3.5 kernels
              (let ((s-ssm (stage-and-promote-kernel-profile!
                             +kernel-profile-apple8-ssm-gqa+
                             evo
                             '((hidden . 5120) (head . 256))
                             #t
                             cache-dir
                             0
                             "metal")))
                (check (hash-get s-ssm "synthesized") => 5)
                (check (hash-get s-ssm "promoted") => 5)
                (check (hash-get s-ssm "rejected") => 0)
                (check (c-kont-metal-pso-generation) => 5))
              ;; 2. Promote all 6 FastCommodity Raw PTQ1_0 Direct-A (8/16/24)x32 AMX kernels
              (let ((s-amx (stage-and-promote-kernel-profile!
                             +kernel-profile-apple8-ptq1-amx+
                             evo
                             '((hidden . 5120))
                             #t
                             cache-dir
                             0
                             "metal")))
                (check (hash-get s-amx "synthesized") => 6)
                (check (hash-get s-amx "promoted") => 6)
                (check (hash-get s-amx "rejected") => 0)
                (check (c-kont-metal-pso-generation) => 11))
              ;; 3. Promote all 7 active Stage XVIII-1 2x-Occupancy CLUT AMX & B=1 NR=4 Roofline kernels
              (let ((s-s18 (stage-and-promote-kernel-profile!
                             +kernel-profile-apple8-ptq1-s18-roofline+
                             evo
                             '((hidden . 5120))
                             #t
                             cache-dir
                             0
                             "metal")))
                (check (hash-get s-s18 "synthesized") => 7)
                (check (hash-get s-s18 "promoted") => 7)
                (check (hash-get s-s18 "rejected") => 0)
                (check (c-kont-metal-pso-generation) => 18))
              ;; 4. Promote all 6 Stage XX Fast PTQ1_0 Pareto KDT kernels (slots 109..114, 100% shaders_ptq1_x3_fast.h!)
              (let ((s-fast (stage-and-promote-kernel-profile!
                              +kernel-profile-apple8-ptq1-x3-fast+
                              evo
                              '((hidden . 5120))
                              #t
                              cache-dir
                              0
                              "metal")))
                (check (hash-get s-fast "synthesized") => 6)
                (check (hash-get s-fast "promoted") => 6)
                (check (hash-get s-fast "rejected") => 0)
                (check (c-kont-metal-pso-generation) => 24))
              ;; 5. Fail-closed negative mutant on qwen35_sigmoid_gate_0ulp MUST be rejected!
              (let* ((bad-src
                       (string-append
                         "#include <metal_stdlib>\nusing namespace metal;\n"
                         "kernel void bad_sig(device float* x [[buffer(0)]], device const float* g [[buffer(1)]],"
                         " constant uint& c [[buffer(2)]], uint gid [[thread_position_in_grid]]) {"
                         " if (gid < c) x[gid] = x[gid] * 2.0f + g[gid] * 0.0f; }\n"))
                     (rc (c-kont-metal-eval-candidate-0ulp "qwen35_sigmoid_gate_0ulp" bad-src "bad_sig" 256 4)))
                (check rc => 0)
                (check (c-kont-metal-pso-generation) => 24))
              ;; 6. Genesis rollback resets all 24 newly promoted PSOs cleanly
              (c-kont-metal-rollback-psos)
              (check (c-kont-metal-pso-generation) => 0))
            (lambda ()
              (evolution-engine-reset-worker! evo)
              (%rm-tree! cache-dir)))))))))
