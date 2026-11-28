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
             (cuda ((.get mod lower-pipeline-for-target) pipe 'cuda-sm90))
             (ana  ((.get mod analyze-tile-pipeline) pipe '(2 3)))
             (rep  ((.get mod run-tile-pipeline-comparison) 32 6)))
        ;; POO prototype extensibility produces distinct target-specific lowerings from 1 Scheme IR
        (check (car amx) => 'amx.cblas-sgemm)
        (check (car cuda) => 'cuda.cutlass-wgmma-tma)
        ;; Ascent verifies acyclicity, discovers cross-device overlap, and blocks linear replay (task 2)
        (check ((.get mod tile-pipeline-analysis-acyclic?) ana) => #t)
        (check ((.get mod tile-pipeline-analysis-wave-count) ana) => 4)
        (check (>= (length ((.get mod tile-pipeline-analysis-overlap-pairs) ana)) 2) => #t)
        (check ((.get mod tile-pipeline-analysis-illegal-replays-blocked) ana) => '(2))
        ;; Live C11/AMX quantitative comparison vs sequential uncoalesced baseline
        (check ((.get mod tile-pipeline-comparison-report-targets-lowered-count) rep) => 3)
        (check ((.get mod tile-pipeline-comparison-report-acyclic?) rep) => #t)
        (check (>= ((.get mod tile-pipeline-comparison-report-overlap-pairs-count) rep) 2) => #t)
        (check ((.get mod tile-pipeline-comparison-report-illegal-replays-blocked) rep) => 1)
        (check ((.get mod tile-pipeline-comparison-report-tokens-executed) rep) => 192)
        (check ((.get mod tile-pipeline-comparison-report-mask-compliant?) rep) => #t)
        (check ((.get mod tile-pipeline-comparison-report-zero-leak?) rep) => #t)
        ;; Coalesced AMX tile-pipeline must be measurably faster than uncoalesced sequential baseline
        (check (> ((.get mod tile-pipeline-comparison-report-measured-speedup-x100) rep) 120) => #t)))))
