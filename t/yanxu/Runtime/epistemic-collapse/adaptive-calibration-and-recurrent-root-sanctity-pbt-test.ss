;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Modular Yanxu PBT bound 1-to-1 to the `LeanPoo` ProofObject module:
;;; `dev/proofs/lean/ShannonEntropyBpat/AdaptiveCalibrationAndRecurrentRootSanctity.lean`.

(import :std/test
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 create-entropy-tree-governor
                 entropy-tree-governor-t1-ms-ewma
                 entropy-tree-governor-t1-obs-count
                 entropy-governor-next-t1-ms-ewma
                 entropy-governor-calibrate-t1!
                 entropy-governor-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
                 dflash-update-diffusion-cal-q16)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
                 emit-per-expert-sliced-moe-split-ind-tiles-ast))

(export adaptive-calibration-and-recurrent-root-sanctity-pbt-test)

(def adaptive-calibration-and-recurrent-root-sanctity-pbt-test
  (test-suite "Adaptive Shannon Calibration & Recurrent GDN Row-0 Multi-Expert Sanctity PBT"

    (test-case "Obligation 1: Zero-hardcode first-observation t1 calibration survives reset & rejects >3x spikes"
      ;; First observation snaps 100% to live silicon timing regardless of prior (22.5 / 16.7 / arbitrary)
      (check (fl< (flabs (fl- (entropy-governor-next-t1-ms-ewma 22.5 91.5 0) 91.5)) 1e-6) => #t)
      (check (fl< (flabs (fl- (entropy-governor-next-t1-ms-ewma 22.5 26.1 0) 26.1)) 1e-6) => #t)
      (check (fl< (flabs (fl- (entropy-governor-next-t1-ms-ewma 16.7 8.4 0) 8.4)) 1e-6) => #t)
      ;; Post-calibration >3x thermal/OS spike rejected cleanly
      (check (fl< (flabs (fl- (entropy-governor-next-t1-ms-ewma 26.1 100.0 2) 26.1)) 1e-6) => #t)
      ;; Stateful governor retains live silicon calibration across turn resets
      (let ((gov (create-entropy-tree-governor 2380000000.0 #t #f)))
        (check (entropy-tree-governor-t1-obs-count gov) => 0)
        (entropy-governor-calibrate-t1! gov 26.4)
        (check (entropy-tree-governor-t1-obs-count gov) => 1)
        (check (fl< (flabs (fl- (entropy-tree-governor-t1-ms-ewma gov) 26.4)) 1e-6) => #t)
        (entropy-governor-reset! gov)
        (check (entropy-tree-governor-t1-obs-count gov) => 1)
        (check (fl< (flabs (fl- (entropy-tree-governor-t1-ms-ewma gov) 26.4)) 1e-6) => #t)))

    (test-case "Obligation 2: Laplace-smoothed marginal diffusion calibration refutes +1 root-dilution attenuation"
      ;; At real_acc=3, raw_el=2.0: marginal=(2+0.25)/(1+0.25)=1.80 -> clamped 1.65x (108134),
      ;; strictly exceeding +1 root-diluted total ratio (3/2=1.50x -> 73728)!
      (let ((nxt-up (dflash-update-diffusion-cal-q16 65536 3 2.0))
            (nxt-dn (dflash-update-diffusion-cal-q16 90000 1 2.0)))
        (check (fx> nxt-up 74000) => #t)
        (check (fx< nxt-dn 90000) => #t)
        (check (fx>= (dflash-update-diffusion-cal-q16 65536 1 5.0) 65536) => #t)
        (check (fx<= (dflash-update-diffusion-cal-q16 108134 8 1.2) 108134) => #t)))

    (test-case "Obligation 3: Split-Ind Row-0 AST bans single-expert collapse while preserving multi-expert bkl_mass"
      (let* ((ast (emit-per-expert-sliced-moe-split-ind-tiles-ast))
             (txt (call-with-output-string (lambda (p) (write ast p)))))
        (check (and (string-contains txt "(decl uint k_admit (?: (== b (u 0)) k_min") #t) => #t)
        (check (and (string-contains txt "(decl uint bkl_mass (?: (and (< fl (u 42598)) (>= res_k k_min)") #t) => #t)))))
