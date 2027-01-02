;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test: Forward-Causal Async Pipeline, Phase-Boundary Observer Hygiene,
;;; and Prewarm-Aligned Multi-Turn Delta Prefill Partition
;;; (`t/yanxu/Runtime/decode/forward-causal-pipeline-and-prewarm-prefill-pbt-test.ss`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/ForwardCausalPipelineAndPrewarmPrefillLaw.lean`
;;;   - Quint:  `dev/proofs/quint/forward_causal_pipeline_and_prewarm_prefill_spec.qnt`

(import :std/test
        :tao3k/kontinuum/std/cjk/objects
        (only-in :tao3k/kontinuum/std/decoding/objects
                 effective-stability-cap-n
                 paragraph-loop-effective-min-match
                 think-close-by-skeleton-admissible?
                 prewarm-aligned-small-delta-chunks)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/cjk-stability/objects
                 create-cjk-stability-observer
                 cjk-stability-observer-evaluate!
                 cjk-stability-observer-reset!
                 cjk-stability-observer-tail-len
                 cjk-stability-observer-paragraph-loop-tokens))

(export forward-causal-pipeline-and-prewarm-prefill-pbt-test)

(def (is-prewarmed-width? w)
  (or (and (fx>= w 1) (fx<= w 8)) (fx= w 12) (fx= w 16)))

(def forward-causal-pipeline-and-prewarm-prefill-pbt-test
  (test-suite "Forward-Causal Async Pipeline, Observer Hygiene & Prewarm Small-Delta Prefill PBT"
    (test-case "Section 1: Async forward-causal stability cap preserves zero drop and KV parity"
      ;; Async pipelined mode (`allow-retroactive-trunc? = #f`) NEVER drops tokens.
      (do ((n 0 (fx+ n 1))) ((fx> n 16))
        (check (effective-stability-cap-n #f #f n) => n)
        (check (effective-stability-cap-n #f #t n) => n))
      ;; Synchronous single-thread mode (`allow-retroactive-trunc? = #t`) preserves legacy veto truncation.
      (check (effective-stability-cap-n #t #t 0) => 0)
      (check (effective-stability-cap-n #t #t 1) => 1)
      (do ((n 2 (fx+ n 1))) ((fx> n 16))
        (check (effective-stability-cap-n #t #t n) => 1)
        (check (effective-stability-cap-n #t #f n) => n)))

    (test-case "Section 2: Syntax-safe paragraph-loop threshold protects ASCII/code headers and preserves CJK"
      ;; Pure threshold law
      (check (paragraph-loop-effective-min-match 10 #t) => 10)
      (check (paragraph-loop-effective-min-match 10 #f) => 24)
      (check (paragraph-loop-effective-min-match 15 #f) => 30)
      (do ((b 1 (fx+ b 1))) ((fx> b 20))
        (check (fx>= (paragraph-loop-effective-min-match b #f) 24) => #t)
        (check (fx>= (paragraph-loop-effective-min-match b #f)
                     (paragraph-loop-effective-min-match b #t)) => #t))
      ;; Sustained skeleton-loop guard never force-closes think on stall 1..2 (e.g. numbered lists),
      ;; while closing sustained consecutive skeleton loops at >= 3 stalls.
      (check (think-close-by-skeleton-admissible? #t #t 0) => #f)
      (check (think-close-by-skeleton-admissible? #t #t 1) => #f)
      (check (think-close-by-skeleton-admissible? #t #t 2) => #f)
      (check (think-close-by-skeleton-admissible? #t #t 3) => #t)
      (check (think-close-by-skeleton-admissible? #f #t 5) => #f)
      ;; Live CJK observer: 10-token CJK ideograph paragraph loop still caught immediately
      (let* ((obs-cjk (create-cjk-stability-observer
                        tok-flags-fn: (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0))))
             (p40 (make-s32vector 40 0))
             (p10 (make-s32vector 10 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 40)) (s32vector-set! p40 i (fx+ 5000 i)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 10)) (s32vector-set! p10 i (fx+ 5000 i)))
        (cjk-stability-observer-evaluate! obs-cjk p40 40)
        (check (cjk-stability-observer-paragraph-loop-tokens obs-cjk) => '())
        (cjk-stability-observer-evaluate! obs-cjk p10 10)
        (check (cjk-stability-observer-paragraph-loop-tokens obs-cjk) => '(5010))
        ;; Phase-boundary reset clears thinking history so Answer repetition never false-triggers
        (cjk-stability-observer-reset! obs-cjk)
        (check (cjk-stability-observer-tail-len obs-cjk) => 0)
        (cjk-stability-observer-evaluate! obs-cjk p10 10)
        (check (cjk-stability-observer-paragraph-loop-tokens obs-cjk) => '()))
      ;; Live ASCII/code observer: repeated 18-token Python header does NOT false-veto,
      ;; while 24-token verbatim ASCII paragraph loop IS caught!
      (let* ((obs-code (create-cjk-stability-observer tok-flags-fn: (lambda (_t) 0)))
             (blk48 (make-s32vector 48 0))
             (hdr18 (make-s32vector 18 0))
             (ext6  (make-s32vector 6 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 48)) (s32vector-set! blk48 i (fx+ 100 i)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 18)) (s32vector-set! hdr18 i (fx+ 100 i)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 6))  (s32vector-set! ext6  i (fx+ 118 i)))
        (cjk-stability-observer-evaluate! obs-code blk48 48)
        (cjk-stability-observer-evaluate! obs-code hdr18 18)
        (check (cjk-stability-observer-paragraph-loop-tokens obs-code) => '())
        (cjk-stability-observer-evaluate! obs-code ext6 6)
        (check (cjk-stability-observer-paragraph-loop-tokens obs-code) => '(124))))

    (test-case "Section 3: Prewarm-aligned small-delta prefill conserves tokens with zero cold widths"
      (check (prewarm-aligned-small-delta-chunks #t 0)  => '())
      (check (prewarm-aligned-small-delta-chunks #t 15) => '(8 7))
      (check (prewarm-aligned-small-delta-chunks #t 27) => '(16 8 3))
      (check (prewarm-aligned-small-delta-chunks #t 28) => '(16 12))
      (check (prewarm-aligned-small-delta-chunks #t 32) => '(32))
      (do ((n 1 (fx+ n 1))) ((fx> n 31))
        (let ((cs (prewarm-aligned-small-delta-chunks #t n)))
          (check (apply + cs) => n)
          (check (fx<= (length cs) 3) => #t)
          (check (andmap is-prewarmed-width? cs) => #t)
          ;; Over-RAM never splits
          (check (prewarm-aligned-small-delta-chunks #f n) => (list n)))))))
