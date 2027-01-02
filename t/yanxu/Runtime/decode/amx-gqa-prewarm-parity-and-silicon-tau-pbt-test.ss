;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for `AmxGqaPrewarmParityAndSiliconTauLaw.lean`:
;;;   1. Single-Authority Pre-Submit `amx-gqa-tier` Subtag Parity
;;;   2. Complete 2D Attention-Regime Prewarm & Linear-Plan Shortlist Closure
;;;   3. Silicon-Aligned Double-Monotone In-RAM Coalesced `tau(B)` Priors

(import :std/test
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 amx-verify-gqa-pos-tier)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 inram-prewarm-decode-positions
                 inram-shortlist-prewarm-positions
                 inram-coal-init-tau-milli
                 effective-predraft-tau-milli
                 predraft-h-cap-mbits
                 prefetch-h-cap-mbits
                 +quantum-4to8-max-bps+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 new-graph-tape-encoder
                 graph-tape-run-pre-submit!
                 graph-tape-rewriter-subtags)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter
                 mimo-flash-select-splits)
        (only-in :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
                 silence-warm-linear-plan-prewarm-admissible?
                 silence-warm-shortlist-prewarm-widths
                 silence-warm-shortlist-prewarm-positions))

(export amx-gqa-prewarm-parity-and-silicon-tau-pbt-test)

(def (%subtag-ref tags key)
  (and (pair? tags)
       (let ((p (assq key tags)))
         (and p (cdr p)))))

(def amx-gqa-prewarm-parity-and-silicon-tau-pbt-test
  (test-suite "AMX-GQA pre-submit subtag parity, complete horizon closure, and silicon tau priors"

    (test-case "Section 1: graph-tape-run-pre-submit! synchronizes amx-gqa-tier without custom hooks"
      (let ((enc (new-graph-tape-encoder 0 (lambda _ #f) (lambda _ -1) (lambda _ 0) (lambda _ 0))))
        (for-each
          (lambda (pos0)
            (for-each
              (lambda (B)
                (graph-tape-run-pre-submit! enc 0 0 B pos0 #t 0)
                (let ((got (%subtag-ref (graph-tape-rewriter-subtags enc) 'amx-gqa-tier))
                      (exp (amx-verify-gqa-pos-tier B pos0)))
                  (check got => exp)
                  (when (and (fx>= B 5) (fx>= pos0 384) (fx< pos0 1536))
                    (check got => 1))
                  (when (and (fx>= B 5) (fx>= pos0 1536))
                    (check got => 2))
                  (when (or (fx< B 5) (fx< pos0 384))
                    (check got => 0))))
              '(1 2 4 5 8 10 12 16)))
          '(0 64 256 383 384 400 512 520 1024 1088 2048))))

    (test-case "Section 2: complete 2D (amx-gqa-tier x mimo-splits) prewarm & shortlist linear closure"
      ;; Mid-horizon pos=400 uniquely realizes (amxTier=1, mimoSplits=1) for all 5 <= B <= 16
      (for-each
        (lambda (B)
          (check (amx-verify-gqa-pos-tier B 400) => 1)
          (check (mimo-flash-select-splits (fx+ 400 B) 2 8 B 8 16) => 1))
        '(5 6 7 8 10 12 16))
      ;; Long-horizon pos=2048 realizes tier=2 for all 5 <= B <= 16
      (for-each
        (lambda (B)
          (check (amx-verify-gqa-pos-tier B 2048) => 2))
        '(5 6 7 8 10 12 16))
      ;; Every (pos0, B) with 2 <= B <= 16 has an exact representative in decode & shortlist sets
      (for-each
        (lambda (cs32?)
          (let ((dec-pos (inram-prewarm-decode-positions cs32? #f))
                (sl-pos  (inram-shortlist-prewarm-positions cs32?)))
            (for-each (lambda (p) (check (and (memv p sl-pos) #t) => #t)) dec-pos)
            (for-each
              (lambda (pos0)
                (for-each
                  (lambda (B)
                    (let ((aq (amx-verify-gqa-pos-tier B pos0))
                          (sp (mimo-flash-select-splits (fx+ pos0 B) 2 8 B 8 16)))
                      (check
                        (let lp ((ps dec-pos))
                          (and (pair? ps)
                               (let ((p (car ps)))
                                 (or (and (fx= (amx-verify-gqa-pos-tier B p) aq)
                                          (fx= (mimo-flash-select-splits (fx+ p B) 2 8 B 8 16) sp))
                                     (lp (cdr ps))))))
                        => #t)))
                  '(2 3 4 5 6 7 8 10 12 16)))
              '(0 64 256 384 420 496 520 640 1024 1100))))
        '(#f #t))
      ;; Shortlist widths cover B=1 plus all tree-builder candidate widths and linear 1..8
      (check (silence-warm-shortlist-prewarm-widths) => '(1 2 3 4 5 6 7 8 10 12 16))
      (check (silence-warm-shortlist-prewarm-positions) => '(0 256 400 520 1088 2048))
      (for-each
        (lambda (bw)
          (check (silence-warm-linear-plan-prewarm-admissible? bw) => #t))
        '(1 2 3 4 5 6 7 8)))

    (test-case "Section 3: silicon-aligned double-monotone tau priors, 4->8 quantum fill, and B16 bounds"
      (for-each
        (lambda (sl?)
          ;; Monotone in lane (0 <= 1 <= 2)
          (for-each
            (lambda (w)
              (check (fx<= (inram-coal-init-tau-milli sl? 0 w) (inram-coal-init-tau-milli sl? 1 w)) => #t)
              (check (fx<= (inram-coal-init-tau-milli sl? 1 w) (inram-coal-init-tau-milli sl? 2 w)) => #t))
            '(2 4 8 16))
          ;; Monotone in width (2 <= 4 <= 8 <= 16)
          (for-each
            (lambda (l)
              (check (fx<= (inram-coal-init-tau-milli sl? l 2) (inram-coal-init-tau-milli sl? l 4)) => #t)
              (check (fx<= (inram-coal-init-tau-milli sl? l 4) (inram-coal-init-tau-milli sl? l 8)) => #t)
              (check (fx<= (inram-coal-init-tau-milli sl? l 8) (inram-coal-init-tau-milli sl? l 16)) => #t))
            '(0 1 2))
          ;; 4->8 quantum fill <= 11800 bps for lanes 0 and 1
          (for-each
            (lambda (l)
              (check (<= (* (inram-coal-init-tau-milli sl? l 8) 10000)
                         (* (inram-coal-init-tau-milli sl? l 4) +quantum-4to8-max-bps+)) => #t))
            '(0 1)))
        '(#f #t))
      ;; Shortlist dominance: full-vocab <= shortlist for all (lane, w)
      (for-each
        (lambda (l)
          (for-each
            (lambda (w)
              (check (fx<= (inram-coal-init-tau-milli #f l w) (inram-coal-init-tau-milli #t l w)) => #t))
            '(2 4 8 16)))
        '(0 1 2))
      ;; Turn-1 calm pre-draft & prefetch cap unlocked + B16 ratio in [1.50x, 1.55x]
      (for-each
        (lambda (l)
          (let* ((t2  (inram-coal-init-tau-milli #t l 2))
                 (t8  (inram-coal-init-tau-milli #t l 8))
                 (t16 (inram-coal-init-tau-milli #t l 16))
                 (eff (effective-predraft-tau-milli t2 t8 16)))
            (check (fx<= eff 1350) => #t)
            (check (predraft-h-cap-mbits eff) => 2100)
            (check (prefetch-h-cap-mbits eff) => 1950)
            (check (<= (* t8 150) (* t16 100)) => #t)
            (check (<= (* t16 100) (* t8 155)) => #t)))
        '(0 1)))))
