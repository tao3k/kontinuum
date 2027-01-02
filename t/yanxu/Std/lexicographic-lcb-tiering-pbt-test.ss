;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Zero-Cross-Weight Lexicographic POO × Schmitt-Trigger Hysteresis ×
;;; Multi-Engine Consensus (`S2a`) × Empirical-Bayes Beta-KL Risk-LCB Policy &
;;; Live `IdwrRuntimeModuleGraph.` Integration.

(import :std/test
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        :tao3k/kontinuum/runtime/wavefront/temporal-scope-choice-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph)

(export lexicographic-lcb-tiering-pbt-test)

(def lexicographic-lcb-tiering-pbt-test
  (test-suite "Zero-Cross-Weight Lexicographic POO Schmitt Empirical-Bayes Tiering PBT"

    (test-case "Dimensionless adaptive capacity conservation & unconditional |S0|+|S1| <= cap"
      (for-each
        (lambda (cap)
          (for-each
            (lambda (flr)
              (let-values (((f s1 s2 s3)
                            (tiering-policy-dimensionless-caps
                              LexicographicLcbTieringPolicy. cap flr)))
                (check (+ f s1 s2 s3) => cap)
                (check (<= (+ f s1) cap) => #t)
                (check (and (>= s1 0) (>= s2 0) (>= s3 0)) => #t)))
            '(0 1 2 4 8 32)))
        '(0 1 4 6 8 12 16 26 32 64 128 256)))

    (test-case "Schmitt-trigger double-threshold deadband refutes single-tau ping-pong"
      ;; tau-exit = 3500, tau-enter = 5000 -> deadband [3500..4999]
      (for-each
        (lambda (mid-lcb)
          (check (tiering-policy-schmitt-core? LexicographicLcbTieringPolicy. #t mid-lcb) => #t)
          (check (tiering-policy-schmitt-core? LexicographicLcbTieringPolicy. #f mid-lcb) => #f))
        '(3500 4000 4500 4999))
      (check (tiering-policy-schmitt-core? LexicographicLcbTieringPolicy. #t 3499) => #f)
      (check (tiering-policy-schmitt-core? LexicographicLcbTieringPolicy. #f 5000) => #t))

    (test-case "Empirical-Bayes Beta-LCB refutes Cold-Start starvation & large-N freeze"
      ;; Pure online (0,0) collapses to 0 on cold-start; weak BoundedKl prior (3,1) stays > 0!
      (check (empirical-bayes-beta-lcb-bp 0 0 0 0 256) => 0)
      (let ((cold-prior (empirical-bayes-beta-lcb-bp 3 1 0 0 256))
            (after-miss (empirical-bayes-beta-lcb-bp 3 1 0 12 256)))
        (check (> cold-prior 0) => #t)
        (check (< after-miss cold-prior) => #t))
      ;; 7/8 discounted forgetting strictly decays stale counts >= 8 on zero-hit waves
      (check (< (discounted-beta-step 64 0) 64) => #t)
      (check (< (discounted-beta-step 8 0) 8) => #t))

    (test-case "S2a Multi-Engine Consensus invariance & KL-risk / cold-DMA refutations"
      (let ((cons-cand (make-lexicographic-expert-candidate
                         7 "cons" #f #f #f #f #t #t #t 3 1 10 1 6000 #t 0 1000 2)))
        ;; Consensus stays S2a identically regardless of lineage-led vs temporal-led stage flip!
        (check (tiering-policy-assign-stratum
                 LexicographicLcbTieringPolicy. cons-cand 'lineage-led 0 0 4)
               => 's2a-consensus-core)
        (check (tiering-policy-assign-stratum
                 LexicographicLcbTieringPolicy. cons-cand 'temporal-led 0 0 4)
               => 's2a-consensus-core))
      ;; Homogeneous-Bytes cold churn refuted: cold 7100 cannot beat resident 7000
      (check (< (intra-stratum-risk-lcb #f 5000 7100 #f 5000)
                (intra-stratum-risk-lcb #f 5000 7000 #t 5000))
             => #t)
      ;; Syntax-frequency illusion refuted: high-KL boundary (9000*4000) > low-KL syntax (1000*9900)
      (check (< (intra-stratum-risk-lcb #f 1000 9900 #t 5000)
                (intra-stratum-risk-lcb #f 9000 4000 #t 5000))
             => #t))

    (test-case "Stratum-A: CBF > Wave-Lease, DRed > LCB + 3-domain QSBR, Dusa Tier-2 isolation"
      (check (tiering-policy-cbf-preempts-lease? LexicographicLcbTieringPolicy. #f 1 10) => #t)
      (check (tiering-policy-cbf-preempts-lease? LexicographicLcbTieringPolicy. #t 2048 0) => #f)
      (check (intra-stratum-risk-lcb #t 10000 10000 #t 5000) => 0)
      (check (tiering-policy-dred-qsbr-reclaimable? LexicographicLcbTieringPolicy. 10 9 10 10) => #f)
      (check (tiering-policy-dred-qsbr-reclaimable? LexicographicLcbTieringPolicy. 10 10 10 10) => #t)
      (let ((dusa-ok  (make-lexicographic-expert-candidate
                        10 "dusa-ok"  #f #f #t #t #t #t #t 3 1 10 0 9000 #t 0 1000 0))
            (dusa-bad (make-lexicographic-expert-candidate
                        11 "dusa-bad" #f #f #t #t #t #t #f 1 3 1 5 2000 #f 12 1000 0)))
        (check (tiering-policy-assign-stratum
                 LexicographicLcbTieringPolicy. dusa-ok 'lineage-led 0 0 8)
               => 's3-dusa-scout-or-halo)
        (check (tiering-policy-assign-stratum
                 LexicographicLcbTieringPolicy. dusa-bad 'lineage-led 0 0 8)
               => 'tier3-ssd)))

    (test-case "Full 5-stratum Lexicographic partition under tight C_env (cap=8) & CBF deficit"
      (let* ((c-flr  (make-lexicographic-expert-candidate 0 "flr"  #t #f #f #f #f #f #t 3 1 8 0 9000 #t 0 1000 0))
             (c-drd  (make-lexicographic-expert-candidate 1 "dred" #f #t #f #t #t #t #t 3 1 8 0 9000 #t 0 1000 5))
             (c-s1   (make-lexicographic-expert-candidate 2 "s1"   #f #f #f #t #t #f #t 3 1 8 0 9000 #t 0 1000 2))
             (c-s2a  (make-lexicographic-expert-candidate 3 "s2a"  #f #f #f #f #t #t #t 3 1 8 1 8000 #t 0 1000 1))
             (c-s2b  (make-lexicographic-expert-candidate 4 "s2b"  #f #f #f #f #t #f #f 3 1 12 0 8000 #f 1 1000 0))
             (c-s2c  (make-lexicographic-expert-candidate 5 "s2c"  #f #f #f #f #f #t #t 3 1 8 1 7000 #t 0 1000 1))
             (c-s3   (make-lexicographic-expert-candidate 6 "s3"   #f #f #t #f #t #f #f 3 1 8 0 8000 #t 0 1000 0))
             (cands  (list c-flr c-drd c-s1 c-s2a c-s2b c-s2c c-s3))
             (part   (tiering-policy-partition-candidates
                       LexicographicLcbTieringPolicy. cands 8 1 'lineage-led 0))
             (pcbf   (tiering-policy-partition-candidates
                       LexicographicLcbTieringPolicy. cands 8 1 'lineage-led 512)))
        (check (length (lexicographic-tier-partition-s0-floor-spine part)) => 1)
        (check (length (lexicographic-tier-partition-evict-dred-qsbr part)) => 1)
        (check (length (lexicographic-tier-partition-s1-hard-causal part)) => 1)
        (check (length (lexicographic-tier-partition-s2a-consensus part)) => 1)
        (check (length (lexicographic-tier-partition-s2b-lead-core part)) => 1)
        (check (length (lexicographic-tier-partition-s2c-secondary part)) => 1)
        (check (length (lexicographic-tier-partition-s3-dusa-or-halo part)) => 1)
        ;; Under CBF deficit=512, ONLY S0 floor spine survives; all 6 non-floor evict!
        (check (length (lexicographic-tier-partition-s0-floor-spine pcbf)) => 1)
        (check (length (lexicographic-tier-partition-evict-cbf pcbf)) => 6)))

    (test-case "POO Contract fail-closed Schmitt validation, zero dead slots, & live Graph wiring"
      (check (element? LexicographicLcbTieringContract LexicographicLcbTieringPolicy.) => #t)
      ;; Inverted Schmitt band (tau-exit >= tau-enter) MUST fail closed!
      (check-exception
        (derive-lexicographic-lcb-tiering-policy (.o schmitt-tau-exit-bp: 5000 schmitt-tau-enter-bp: 5000))
        error?)
      (check-exception
        (derive-lexicographic-lcb-tiering-policy (.o max-observer-cost-bps: 5000))
        error?)
      (let ((deps (lexicographic-lcb-tiering-slot-dependencies LexicographicLcbTieringPolicy.)))
        (check (>= (length deps) 12) => #t))
      (let* ((plan (resolve-idwr-runtime-module-plan))
             (cls  (.@ IdwrRuntimeModuleGraph. classify-reasoning-phase)))
        (check (idwr-plan-lexicographic-lcb-tiering? plan) => #t)
        (check (cls #f #t #f #f) => 'lineage-led)
        (check (cls #f #f #t #f) => 'temporal-led)
        (check (cls #t #t #t #f) => 'balanced-hybrid)
        (check (cls #f #f #f #t) => 'abductive-scouting)))))
