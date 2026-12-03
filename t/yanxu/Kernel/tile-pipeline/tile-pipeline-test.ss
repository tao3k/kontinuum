;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/kernel/tile-pipeline/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/ssm-ast
        :tao3k/kontinuum/kernel/tile-pipeline/poo-tile-prototypes
        :tao3k/kontinuum/csrc/ffi)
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
             (rep  ((.get mod run-tile-pipeline-comparison) 32 6)))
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
             (mrep ((.get mod run-metal-tile-pipeline-execution) 32 4)))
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
                    (let ((k (poo-compose-msl-tile dp ap ep AppleM2ProTargetProto. dim: 512)))
                      (check (staged-msl-kernel? k) => #t)
                      (check (<= (staged-msl-kernel-param1 k) +apple-max-tg-sram-bytes+) => #t)
                      (hash-put! digs (staged-msl-kernel-digest-hex k) #t)
                      (set! cnt (+ cnt 1))))
                  e-protos))
              a-protos))
          d-protos)
        (check cnt => 60)
        (check (hash-length digs) => 60)
        ;; Open POO extension: a custom non-0ULP epilogue prototype is rejected fail-closed!
        (.def (UnsafeFastEpilogueProto. @ EpilogueProto.)
          epilogue-id: 'silu
          audit-0ulp?: #f)
        (let ((v (poo-validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                        UnsafeFastEpilogueProto. AppleM2ProTargetProto.
                                        dim: 512 require-0ulp?: #t)))
          (check (tile-validation-ok? v) => #f)
          (check (tile-validation-reason v) => 'poo-audit-0ulp-custody-violation))))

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
              (hash-put! digs sk.digest-hex #t)
              (when (= (c-kont-backend-available "metal") 1)
                (check (c-kont-metal-verify-msl-compiles sk.msl-source sk.fn-name) => 1))))
          suite)
        (check (hash-length digs) => 12)))))
