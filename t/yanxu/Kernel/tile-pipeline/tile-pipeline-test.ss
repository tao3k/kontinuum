;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :clan/poo/object
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/mop .defmethod)
        (only-in :gerbil-parser/execution/artifact parse-artifact-success?)
        (only-in :gerbil-parser/language-support/unparse/objects UnparserPolicyClass)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/compiler/abi/c/parser
        :tao3k/kontinuum/compiler/abi/c/parser-test
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/gpu-ast-parser
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast
        :tao3k/kontinuum/profiles/platforms/tile-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/kernels
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/kernel-pipeline
        :tao3k/kontinuum/kernel/tile-pipeline/features/shader-bundles/kernel-synthesis
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/runtime/decode/tile-pipeline-runner)
(export tile-pipeline-test)

(def tile-pipeline-test
  (test-suite "Kernel.tile-pipeline"
    (test-case "Unified Scheme tile-pipeline lowers across 3 POO targets, verifies Ascent overlap & linear effects, and beats uncoalesced baseline"
      (let* ((mod (.get Kernel tile-pipeline))
             (pipe ((.get mod make-canonical-decode-pipeline)))
             (amx  ((.get mod lower-pipeline-for-target) pipe 'apple-amx))
             (metal ((.get mod lower-pipeline-for-target) pipe 'apple-metal))
             (cuda ((.get mod lower-pipeline-for-target) pipe 'cuda-sm90))
             (ana  ((.get mod analyze-tile-pipeline) pipe '(2 3)))
             (rep  (run-tile-pipeline-comparison 32 6)))
        (check (car amx) => 'amx.cblas-sgemm)
        (check (car metal) => 'metal.mps-matrix-mul)
        (check (car cuda) => 'cuda.cutlass-wgmma-tma)
        (check ((.get mod tile-pipeline-analysis-acyclic?) ana) => #t)
        (check ((.get mod tile-pipeline-analysis-wave-count) ana) => 4)
        (check (>= (length ((.get mod tile-pipeline-analysis-overlap-pairs) ana)) 2) => #t)
        (check ((.get mod tile-pipeline-analysis-illegal-replays-blocked) ana) => '(2))
        (check ((.get mod tile-pipeline-comparison-report-targets-lowered-count) rep) => 3)
        (check ((.get mod tile-pipeline-comparison-report-acyclic?) rep) => #t)
        (check (>= ((.get mod tile-pipeline-comparison-report-overlap-pairs-count) rep) 2) => #t)
        (check ((.get mod tile-pipeline-comparison-report-illegal-replays-blocked) rep) => 1)
        (check ((.get mod tile-pipeline-comparison-report-tokens-executed) rep) => 192)
        (check ((.get mod tile-pipeline-comparison-report-mask-compliant?) rep) => #t)
        (check ((.get mod tile-pipeline-comparison-report-zero-leak?) rep) => #t)
        (check (> ((.get mod tile-pipeline-comparison-report-measured-speedup-x100) rep) 120) => #t)))

    (test-case "AppleMetalTarget executes live on Metal GPU over zero-copy C11 COW arena with 0-ULP invariance and zero leaks"
      (let* ((mod (.get Kernel tile-pipeline))
             (mrep (run-metal-tile-pipeline-execution 32 4)))
        (when ((.get mod metal-tile-execution-report-metal-available?) mrep)
          (check (string? ((.get mod metal-tile-execution-report-device-name) mrep)) => #t)
          (check ((.get mod metal-tile-execution-report-zero-copy-arena?) mrep) => #t)
          (check ((.get mod metal-tile-execution-report-metal-0ulp-rmsnorm?) mrep) => #t)
          (check ((.get mod metal-tile-execution-report-metal-0ulp-gemm?) mrep) => #t)
          (check ((.get mod metal-tile-execution-report-tokens-executed) mrep) => 128)
          (check ((.get mod metal-tile-execution-report-mask-compliant?) mrep) => #t)
          (check ((.get mod metal-tile-execution-report-zero-leak?) mrep) => #t))))

    (test-case "Open POO C4 prototype algebra composes 60 Apple Silicon MSL tile kernels & rejects non-0ULP extension fail-closed"
      (let* ((d-protos (list Q4_0DequantProto. Q8_0DequantProto. F16DequantProto. BF16DequantProto. MXFP4DequantProto.))
             (a-protos (list Amx8x64AccumProto. Amx8x32AccumProto. Amx16x64AccumProto.))
             (e-protos (list IdentityEpilogueProto. SiLUEpilogueProto. ResidualAddEpilogueProto. ScaleBiasEpilogueProto.))
             (digs (make-hash-table))
             (cnt 0))
        (for-each
          (lambda (dp)
            (for-each
              (lambda (ap)
                (for-each
                  (lambda (ep)
                    (let ((k (compose-msl-tile dp ap ep AppleM2ProTargetProto. dim: 512)))
                      (check (staged-msl-kernel? k) => #t)
                      (check (<= (staged-msl-kernel-param1 k) +apple-max-tg-sram-bytes+) => #t)
                      (hash-put! digs (staged-msl-kernel-digest-hex k) #t)
                      (set! cnt (+ cnt 1))))
                  e-protos))
              a-protos))
          d-protos)
        (check cnt => 60)
        (check (hash-length digs) => 60)
        ;; Open extension: a custom non-0ULP epilogue prototype is rejected fail-closed!
        (.def (UnsafeFastEpilogueProto. @ EpilogueProto.)
          epilogue-id: 'silu
          audit-0ulp?: #f)
        (let ((v (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                    UnsafeFastEpilogueProto. AppleM2ProTargetProto.
                                    dim: 512 require-0ulp?: #t)))
          (check (tile-validation-ok? v) => #f)
          (check (tile-validation-reason v) => 'audit-0ulp-custody-violation))))

    (test-case "Stage VII..X-3 pure-AST 27B Hybrid-SSM, Q2T, Raw PTQ1_0 1.75bpw, d=256 GQA & SUPER32 Cascade kernels pass static AST custody, 32 KiB SRAM bounds, and live Apple Metal JIT compile"
      (let* ((suite (stage-msl-27b-ssm-suite))
             (digs  (make-hash-table)))
        (check (length suite) => 12)
        (for-each
          (lambda (k)
            (using (sk k :- staged-msl-kernel)
              (check (staged-msl-kernel? sk) => #t)
              (check (<= sk.param1 +apple-max-tg-sram-bytes+) => #t)
              (check (msl-sexpr-audit-0ulp-clean? sk.sexpr-ir) => #t)
              (check (> (string-length sk.msl-source) 200) => #t)
              (let ((parsed (verify-msl-staged-kernel-parsed sk +apple-max-tg-sram-bytes+)))
                (check (element? ParsedGpuUnitContract parsed) => #t)
                (check (.@ parsed roundtrip-ok?) => #t)
                (check (.@ parsed audit-0ulp-ok?) => #t)
                (check (.@ parsed shared-sram-bytes) => sk.param1))
              (hash-put! digs sk.digest-hex #t)
              (when (= (c-kont-backend-available "metal") 1)
                (check (c-kont-metal-verify-msl-compiles sk.msl-source sk.fn-name) => 1))))
          suite)
        (check (hash-length digs) => 12)
        ;; Repo-wide static 0-ULP custody audit over core CUDA & generated single-source Metal headers
        (for-each
          (lambda (path)
            (let ((rep (audit-shader-file path)))
              (check (> (cdr (assq 'kernel-entries rep)) 0) => #t)
              (check (cdr (assq 'audit-0ulp-clean? rep)) => #t)))
          '("csrc/backends/cuda/cuda_q2t_fast.cuh"
            "csrc/backends/cuda/cuda_hybrid_ssm.cuh"))
        ;; Generated single-source 0-ULP Metal headers (ADR-0071 Pillar III — 100% ZERO hand-written MSL!)
        (for-each
          (lambda (path)
            (when (file-exists? path)
              (let ((rep (audit-shader-file path)))
                (check (> (cdr (assq 'kernel-entries rep)) 0) => #t)
                (check (cdr (assq 'audit-0ulp-clean? rep)) => #t))))
          '(".gerbil/runtime/generated/shaders_ptq1_x3_strict.gen.h"
            ".gerbil/runtime/generated/shaders_looped_depth.gen.h"
            ".gerbil/runtime/generated/shaders_hybrid_ssm.gen.h"
            ".gerbil/runtime/generated/shaders_q2t_bm8_audit.gen.h"
            ".gerbil/runtime/generated/shaders_q2t.gen.h"
            ".gerbil/runtime/generated/shaders_spec_tree.gen.h"
            ".gerbil/runtime/generated/shaders_attn.gen.h"
            ".gerbil/runtime/generated/shaders_flash_gqa.gen.h"
            ".gerbil/runtime/generated/shaders_lineage_gqa.gen.h"))))

    (test-case "Contract-First Silicon Targets emit bidirectionally gerbil-parser-verified 27B MSL + CUDA C++ suites"
      (check +c-language-version+ => "c11-msl-cuda-v1")
      (check +c-syntax-contract+ => "c11-msl-cuda.v1")
      ;; Official `gerbil-parser` DevelopmentLoader + `defsyntax-corpus` conformance (accepted + rejected)
      (run-c-corpus-conformance!)
      ;; Single C grammar also parses Kontinuum's real generated C11 header (`kont_dag_flags_gen.h`)
      ;; AND roundtrips through `gerbil-parser`'s native POO/MOP `KontCUnparserPolicy.`!
      (check (element? UnparserPolicyClass KontCUnparserPolicy.) => #t)
      (let* ((hdr-src (call-with-input-file "csrc/include/kont_dag_flags_gen.h" (lambda (p) (read-line p #f))))
             (hdr-cst (parse-c->tree hdr-src #t))
             (hdr-sum (c-tree-summary hdr-cst))
             (hdr-unp (unparse-c-tree hdr-cst)))
        (check (cdr (assq 'backend hdr-sum)) => 'c11)
        (check (cdr (assq 'static-asserts hdr-sum)) => 5)
        (check (cdr (assq 'audit-0ulp-ok? hdr-sum)) => #t)
        (check (equal? hdr-cst (syntax-node->c-tree (c-tree->syntax-node hdr-cst))) => #t)
        (check (equal? hdr-cst (parse-c->tree hdr-unp #f)) => #t)
        (check (equal? hdr-cst (verify-c-tree-roundtrip! hdr-cst)) => #t))
      ;; Bidirectional CST isomorphism on BOTH bm: 4 (Stage XVI NR=4/2 + UpBias) AND bm: 8 across Metal & CUDA!
      (for-each
        (lambda (bm-val)
          (let* ((msl-ks  (stage-target-27b-suite AppleM2ProTargetProto. hidden-dim: 5120 head-dim: 256 bm: bm-val))
                 (cu89-ks (stage-target-27b-suite CudaSm89TargetProto. hidden-dim: 5120 head-dim: 256 bm: bm-val))
                 (cu90-ks (stage-target-27b-suite CudaSm90TargetProto. hidden-dim: 5120 head-dim: 256 bm: bm-val)))
            (check (length msl-ks) => 8)
            (check (length cu89-ks) => 8)
            (check (length cu90-ks) => 8)
            (for-each
              (lambda (k)
                (using (gk k :- staged-gpu-kernel)
                  (check gk.audit-0ulp? => #t)
                  (check (gpu-ast-audit-0ulp-clean? gk.ast) => #t)
                  (check gk.sram-bytes => (gpu-ast-static-sram-bytes gk.ast))
                  (let ((parsed (verify-gpu-ast-bidirectional gk)))
                    (check (element? ParsedGpuUnitContract parsed) => #t)
                    (check (.@ parsed backend) => 'apple-metal)
                    (check (.@ parsed roundtrip-ok?) => #t)
                    (check (.@ parsed audit-0ulp-ok?) => #t))
                  (when (= (c-kont-backend-available "metal") 1)
                    (check (c-kont-metal-verify-msl-compiles gk.source gk.fn-name) => 1))))
              msl-ks)
            (for-each
              (lambda (k)
                (using (gk k :- staged-gpu-kernel)
                  (check gk.audit-0ulp? => #t)
                  (check (gpu-ast-audit-0ulp-clean? gk.ast) => #t)
                  (check gk.sram-bytes => (gpu-ast-static-sram-bytes gk.ast))
                  (check (> (string-length gk.source) 250) => #t)
                  (let ((parsed (verify-gpu-ast-bidirectional gk)))
                    (check (element? ParsedGpuUnitContract parsed) => #t)
                    (check (.@ parsed backend) => 'cuda)
                    (check (.@ parsed roundtrip-ok?) => #t)
                    (check (.@ parsed audit-0ulp-ok?) => #t))))
              cu89-ks)))
        '(4 8))
      (begin
        ;; Reverse gerbil-parser CST catches tampered fast-math text (`fast::exp`, `__expf`) & broken syntax!
        (let* ((bad-msl  "kernel void bad_m(device float* X [[buffer(0)]]) { X[0] = fast::exp(X[0]); }\n")
               (bad-cuda "__global__ void bad_c(float* __restrict__ X) { X[0] = __expf(X[0]); }\n")
               (p-msl    (project-parsed-gpu-unit (parse-gpu-kernel-source bad-msl) bad-msl))
               (p-cuda   (project-parsed-gpu-unit (parse-gpu-kernel-source bad-cuda) bad-cuda))
               (broken   (parse-gpu-kernel-source "kernel void broken(device float* X {")))
          (check (.@ p-msl audit-0ulp-ok?) => #f)
          (check (.@ p-msl forbidden-calls) => '(fast::exp))
          (check (.@ p-cuda audit-0ulp-ok?) => #f)
          (check (.@ p-cuda forbidden-calls) => '(__expf))
          (check (parse-artifact-success? broken) => #f))
        ;; Negative fast-math & FP16-accumulator mutants fail structural Audit0ULP audit!
        (check (gpu-ast-audit-0ulp-clean? (stage-gpu-negative-mutant-fastmath 'cuda-sm90)) => #f)
        (check (gpu-ast-audit-0ulp-clean? (stage-gpu-negative-mutant-fp16-accum 'apple-metal)) => #f)))

    (test-case "Stage XVIII..XX Contract-First POO + Method-Combination GPU Pipeline (24 kernels, cross-backend CUDA/Metal, .defmethod-bundle)"
      (check (length +all-gpu-kernels+) => 24)
      ;; Verify 100% parity between POO lowering and AOT platform spec tables!
      (check (map lower-gpu-kernel->spec +ssm-gqa-kernels+) => +macos-apple-silicon-ssm-gqa-specs+)
      (check (map lower-gpu-kernel->spec +ptq1-amx-kernels+) => +macos-apple-silicon-ptq1-amx-specs+)
      (check (map lower-gpu-kernel->spec +ptq1-s18-roofline-kernels+) => +macos-apple-silicon-ptq1-s18-roofline-specs+)
      (check (map lower-gpu-kernel->spec +ptq1-x3-fast-kernels+) => +macos-apple-silicon-ptq1-x3-fast-specs+)
      (check (element? DequantAxisContract Ptq1DequantProto.) => #t)
      (check (element? DequantAxisContract Ptq1ClutDequantProto.) => #t)
      (check (element? AccumAxisContract Amx16x32AccumProto.) => #t)
      (check (element? AccumAxisContract Amx32x32ClutAccumProto.) => #t)
      (check (element? EpilogueAxisContract IdentityEpilogueProto.) => #t)
      (check (element? EpilogueAxisContract FusedSwiGLUUpBiasEpilogueProto.) => #t)
      ;; Verify lazy POO slot fixed-point derivation (1-line concrete kernel declarations!)
      (check (.@ Ptq1Amx16x32SwiGLU. op-key) => 'ptq1-amx-swiglu-16x32)
      (check (.@ Ptq1Amx16x32SwiGLU. eval-op) => "ptq1_amx_swiglu_16x32")
      (check (.@ Ptq1Amx16x32SwiGLU. default-bm) => 16)
      (check (.@ Ptq1Amx32x32ClutSwiGLU. op-key) => 'ptq1-amx-swiglu-32x32-clut)
      (check (.@ Ptq1FastGemmBm4Nr4. op-key) => 'ptq1-gemm-bm4-tglut-nr4)
      (check (.@ Ptq1FastSwiGLUBm8Nr1. op-key) => 'ptq1-swiglu-bm8-tglut-nr1)
      (let ((digs (make-hash-table)))
        (for-each
          (lambda (k)
            (check (validate-gpu-kernel! k) => #t)
            (let* ((dim (if (eq? (.@ k dim-role) 'head) 256 5120))
                   (sk  (synthesize-gpu-kernel k AppleM2ProTargetProto. dim: dim)))
              (using (s sk :- staged-msl-kernel)
                (check (staged-msl-kernel? s) => #t)
                (check (<= s.param1 +apple-max-tg-sram-bytes+) => #t)
                (check (> (string-length s.msl-source) 150) => #t)
                (hash-put! digs s.digest-hex #t)
                (when (= (c-kont-backend-available "metal") 1)
                  (check (c-kont-metal-verify-msl-compiles s.msl-source s.fn-name) => 1)))))
          +all-gpu-kernels+)
        (check (hash-length digs) => 24))
      ;; Verify 1-line open extensibility through `gpu-kernel-pipeline` + `cst-append` method combinations!
      ;; Brand-new BM=2 NR=4 kernel inherits ALL includes/helpers/params/SRAM/prologue/kloop/epilogue automatically!
      (def-gpu-kernel Ptq1FastGemmBm2Nr4.
        (@ Ptq1SimdBmGemmKernel.) default-bm: 2 nr-rows: 4 use-h2?: #t)
      (check (.@ Ptq1FastGemmBm2Nr4. op-key) => 'ptq1-gemm-bm2-tglut-nr4)
      (let ((k2 (synthesize-gpu-kernel Ptq1FastGemmBm2Nr4. AppleM2ProTargetProto. dim: 5120)))
        (check (staged-msl-kernel? k2) => #t)
        (check (<= (staged-msl-kernel-param1 k2) +apple-max-tg-sram-bytes+) => #t)
        (when (= (c-kont-backend-available "metal") 1)
          (check (c-kont-metal-verify-msl-compiles
                   (staged-msl-kernel-msl-source k2)
                   (staged-msl-kernel-fn-name k2))
                 => 1)))
      ;; Verify protocol-guarded `.defmethod-bundle` composition & `cst-append` most-specific-last order!
      (activate-ptq1-fast-tags-bundle!)
      (let ((tags (kernel-stage-tags Ptq1Amx64x32SwiGLU.)))
        (check (car tags) => 'gpu-kernel)
        (check (not (not (memq 'ptq1-tglut tags))) => #t)
        (check (not (not (memq 'apple-amx tags))) => #t)
        (check (not (not (memq 'fused-swiglu-upbias tags))) => #t))
      ;; Verify CrossBackendGpuKernel. MOP single-dispatch emits valid CUDA C++ for CudaSm90TargetProto.!
      (for-each
        (lambda (k)
          (let* ((dim (if (eq? (.@ k dim-role) 'head) 256 5120))
                 (sk  (synthesize-gpu-kernel k CudaSm90TargetProto. dim: dim)))
            (using (s sk :- staged-msl-kernel)
              (check (staged-msl-kernel? s) => #t)
              (check (not (not (string-contains s.msl-source "__global__"))) => #t))))
        (list Qwen35SplitQg. Qwen35SigmoidGate. Qwen35GdnVPerm.))
      ;; Open POO + CLOS-MOP multi-dispatch extensibility:
      ;; Adding a brand-new 32x32 Direct-A AMX tile requires 1 line of `.def` (ZERO edits to kernels.ss!)
      (.def (Amx32x32CustomAccumProto. @ AccumProto.)
        accum-id: 'amx-32x32-custom tile-m: 32 tile-n: 32 mt-tiles: 4 audit-0ulp?: #f)
      (def-gpu-kernel Ptq1Amx32x32CustomGemm.
        (@ Ptq1AmxKernel.) accum-proto: Amx32x32CustomAccumProto.)
      (check (.@ Ptq1Amx32x32CustomGemm. op-key) => 'ptq1-amx-gemm-32x32)
      (check (.@ Ptq1Amx32x32CustomGemm. default-bm) => 32)
      (let ((k32 (synthesize-gpu-kernel Ptq1Amx32x32CustomGemm. AppleM2ProTargetProto. dim: 5120)))
        (check (staged-msl-kernel? k32) => #t)
        (check (<= (staged-msl-kernel-param1 k32) +apple-max-tg-sram-bytes+) => #t)
        (when (= (c-kont-backend-available "metal") 1)
          (check (c-kont-metal-verify-msl-compiles
                   (staged-msl-kernel-msl-source k32)
                   (staged-msl-kernel-fn-name k32))
                 => 1)))
      ;; Cross-module open CLOS-MOP `.defmethod` extension on `tile-kernel-op-key`
      (.def (CustomBenchDequantProto. @ Ptq1DequantProto.) dtype-id: 'ptq1_bench)
      (.defmethod (tile-kernel-op-key
                    (deq (prototype CustomBenchDequantProto.))
                    (acc (prototype AccumProto.))
                    (epi (prototype IdentityEpilogueProto.)))
        'ptq1-bench-custom-gemm)
      (check (tile-kernel-op-key CustomBenchDequantProto. Amx8x32AccumProto. IdentityEpilogueProto.)
             => 'ptq1-bench-custom-gemm)
      ;; Fail-closed contract enforcement: malformed kernel violates GpuKernelContract
      (def-gpu-kernel InvalidBadGeomKernel.
        (@ GpuKernel.) op-key: 'bad-geom min-dim: -1)
      (check (element? GpuKernelContract InvalidBadGeomKernel.) => #f))))
