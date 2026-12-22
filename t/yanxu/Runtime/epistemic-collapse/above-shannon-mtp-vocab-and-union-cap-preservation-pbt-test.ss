;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Above-Shannon Native MTP Optimal Vocabulary Recall,
;;; Mutual-Information-Preserving Batch-Scaled Wave-Union Expert Cap,
;;; and Zero-Cold-Spike Shortlist 1-CB Prewarm Closure
;;; (`AboveShannonMtpVocabAndUnionCapPreservationLaw.lean` Theorems 1-17).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp)

(def (assert-eq! label actual expected)
  (unless (equal? actual expected)
    (error (string-append "FAIL [" label "]: expected "
                          (object->string expected) ", got " (object->string actual)))))

(def (assert-true! label cond?)
  (unless cond?
    (error (string-append "FAIL [" label "]: expected #t"))))

(def (main . _args)
  ;; 1. Above-Shannon Native MTP Optimal Vocabulary Law (Theorems 1-7)
  (assert-eq! "mtp-default-auto" (*mtp-shortlist-cap*) -1)
  (for-each
    (lambda (v)
      (assert-eq! "mtp-overram-full-vocab" (mtp-optimal-shortlist-cap -1 v #t) 0))
    '(16384 32768 151936 248320 262144))
  (for-each
    (lambda (v)
      (assert-eq! "mtp-small-vocab-full" (mtp-optimal-shortlist-cap -1 v #f) 0))
    '(0 1024 16384 32768))
  (for-each
    (lambda (v)
      (let ((c (mtp-optimal-shortlist-cap -1 v #f)))
        (assert-eq! "mtp-inram-large-32k" c 32768)
        (assert-true! "mtp-inram-bounded-v" (<= c v))
        (assert-true! "mtp-inram-8x-legacy" (>= c (* 8 4096)))))
    '(32769 151936 248320 262144))
  (assert-eq! "mtp-explicit-zero" (mtp-optimal-shortlist-cap 0 248320 #f) 0)
  (assert-eq! "mtp-explicit-small-clamp" (mtp-optimal-shortlist-cap 16 248320 #f) 64)
  (assert-eq! "mtp-explicit-vocab-clamp" (mtp-optimal-shortlist-cap 500000 248320 #f) 248320)
  (assert-eq! "mtp-explicit-4096" (mtp-optimal-shortlist-cap 4096 248320 #t) 4096)

  ;; 1b. Over-RAM Native MTP Draft Top-K Law (`mtpOptimalDraftTopk`)
  (assert-eq! "mtp-draft-topk-default-auto" (*mtp-draft-topk*) -1)
  (assert-eq! "mtp-draft-topk-overram-k8" (mtp-optimal-draft-topk -1 8 #t) 4)
  (assert-eq! "mtp-draft-topk-overram-k4" (mtp-optimal-draft-topk -1 4 #t) 0)
  (assert-eq! "mtp-draft-topk-inram-k8" (mtp-optimal-draft-topk -1 8 #f) 0)
  (assert-eq! "mtp-draft-topk-explicit-0" (mtp-optimal-draft-topk 0 8 #t) 0)
  (assert-eq! "mtp-draft-topk-explicit-2" (mtp-optimal-draft-topk 2 8 #t) 2)
  (assert-eq! "mtp-draft-topk-explicit-clamp" (mtp-optimal-draft-topk 16 8 #t) 8)

  ;; 2. Mutual-Information-Preserving Batch-Scaled Wave-Union Cap (Theorems 8-14)
  (for-each
    (lambda (B)
      (assert-eq! "mi-zero-ulp-exact" (wavefront-inram-mi-preserving-union-cap-pct B 2 #t 500 150) 0)
      (assert-eq! "mi-base-zero" (wavefront-inram-mi-preserving-union-cap-pct B 0 #t 500 0) 0))
    '(1 2 4 8 16 32))
  (assert-eq! "mi-b1-zero" (wavefront-inram-mi-preserving-union-cap-pct 1 0 #t 500 150) 0)
  (assert-eq! "mi-b32-zero" (wavefront-inram-mi-preserving-union-cap-pct 32 0 #t 500 150) 0)

  ;; Refute 2-expert starvation on K=8, E=128 (Theorem 14)
  (assert-eq! "mi-ucap-b2-calm"
    (wavefront-inram-speculative-union-cap #t #t 39322 2 8 128
      (wavefront-inram-mi-preserving-union-cap-pct 2 0 #t 500 150))
    10)
  (assert-eq! "mi-ucap-b4-calm"
    (wavefront-inram-speculative-union-cap #t #t 39322 4 8 128
      (wavefront-inram-mi-preserving-union-cap-pct 4 0 #t 500 150))
    14)
  (assert-eq! "mi-ucap-b8-calm"
    (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128
      (wavefront-inram-mi-preserving-union-cap-pct 8 0 #t 500 150))
    16)
  (assert-eq! "mi-ucap-b8-mid"
    (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128
      (wavefront-inram-mi-preserving-union-cap-pct 8 0 #t 2000 150))
    18)
  (assert-eq! "mi-ucap-b8-hi"
    (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128
      (wavefront-inram-mi-preserving-union-cap-pct 8 0 #t 2800 150))
    20)

  ;; Exhaustive dominance + monotonicity in B and H (Theorems 10-13)
  (for-each
    (lambda (base-pct)
      (for-each
        (lambda (ck)
          (for-each
            (lambda (h)
              (let ((prev 0))
                (for-each
                  (lambda (B)
                    (let ((p   (wavefront-inram-mi-preserving-union-cap-pct B ck #t h base-pct))
                          (leg (wavefront-inram-adaptive-union-cap-pct ck #t h base-pct)))
                      (assert-true! "mi-bounded-300" (<= p 300))
                      (assert-true! "mi-dominates-legacy" (>= p leg))
                      (assert-true! "mi-monotone-in-b" (>= p prev))
                      (set! prev p)))
                  '(2 3 4 6 8 12 16))))
            '(0 500 1500 1501 2000 2500 2501 3500))
          (for-each
            (lambda (B)
              (let ((p1 (wavefront-inram-mi-preserving-union-cap-pct B ck #t 500 base-pct))
                    (p2 (wavefront-inram-mi-preserving-union-cap-pct B ck #t 2000 base-pct))
                    (p3 (wavefront-inram-mi-preserving-union-cap-pct B ck #t 3000 base-pct)))
                (assert-true! "mi-monotone-in-h-12" (<= p1 p2))
                (assert-true! "mi-monotone-in-h-23" (<= p2 p3))))
            '(2 4 8 16)))
        '(0 1)))
    '(125 150 200 250 300))

  ;; 3. Zero-Cold-Spike Shortlist 1-CB Prewarm & 32K Pareto Equilibrium (Theorems 15-17)
  (assert-eq! "sl-prewarm-reject-overram" (dflash-shortlist-prewarm-admissible? #f #t 32768 262144) #f)
  (assert-eq! "sl-prewarm-reject-bad-buf" (dflash-shortlist-prewarm-admissible? #t #f 32768 262144) #f)
  (assert-eq! "sl-prewarm-reject-small-v" (dflash-shortlist-prewarm-admissible? #t #t 32768 65536) #f)
  (assert-eq! "sl-prewarm-reject-tiny-kfr" (dflash-shortlist-prewarm-admissible? #t #t 8192 262144) #f)
  (assert-eq! "sl-prewarm-admit-32k" (dflash-shortlist-prewarm-admissible? #t #t 32768 262144) #t)
  (assert-eq! "frspec-32k-head-size" (dflash-frspec-head-size 32768 1024) 31744)
  (assert-eq! "default-spec-frspec-k-32768"
    (.@ (current-epistemic-collapse-think-oopp-spec) dflash-frspec-k) 32768)

  (displayln "[PASS] above-shannon-mtp-vocab-and-union-cap-preservation-pbt-test"))
