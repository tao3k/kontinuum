;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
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
          (check ((.get mod metal-tile-execution-report-zero-leak?) mrep) => #t))))))
