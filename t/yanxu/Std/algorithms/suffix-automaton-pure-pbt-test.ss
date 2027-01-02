;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for Unboxed Suffix Automaton &
;;; Multi-Branch Causal Speculative Tree Drafter (`std/algorithms/suffix-automaton.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/suffix-automaton)

(export suffix-automaton-pure-pbt-test)

(def suffix-automaton-pure-pbt-test
  (test-suite "Std.Algorithms.suffix-automaton Pure PBT"
    (test-case "Constructor clamping, ingest, longest-match-first, min-n-floor, and reset"
      (let* ((sd (make-suffix-drafter 0 32 64))
             (out (make-s32vector 8 -1)))
        (check (suffix-drafter? sd) => #t)
        (check (suffix-drafter-size sd) => 0)
        ;; Empty / short buffer returns 0
        (check (suffix-drafter-propose-into! sd 4 out 0 0) => 0)
        (check (suffix-drafter-last-match-len sd) => 0)
        ;; With min-n=2, max-n=8, len=3 (< mx=8), a 1-gram repeat `[10 99 10]` MUST NOT match
        ;; (kills both min-n clamp `fxmax->fxmin` and `find-n` initial `(fxmin mx len)->(fxmax mx len)`).
        (let ((sd2 (make-suffix-drafter 2 8 256)))
          (suffix-drafter-ingest-list! sd2 '(10 99 10))
          (check (suffix-drafter-propose-into! sd2 4 out 0 0) => 0)
          (check (suffix-drafter-last-match-len sd2) => 0))
        ;; Ingest history containing both a 4-gram match `[5 6 10 20] -> [77 78]`
        ;; and a more recent 2-gram match `[99 98 10 20] -> [88 89]`
        (suffix-drafter-ingest-list! sd '(5 6 10 20 77 78 99 98 10 20 88 89 5 6 10 20))
        (check (suffix-drafter-size sd) => 16)
        ;; Longest-match-first MUST match n=4 `[5 6 10 20]` -> `[77 78]`, NOT n=2 `[88 89]`!
        (let ((k (suffix-drafter-propose-into! sd 4 out 1 0)))
          (check k => 4)
          (check (suffix-drafter-last-match-len sd) => 4)
          (check (s32vector-ref out 1) => 77)
          (check (s32vector-ref out 2) => 78))
        ;; min-n-floor=5 exceeds available 4-gram match -> rejects cleanly with 0
        (check (suffix-drafter-propose-into! sd 4 out 0 5) => 0)
        (check (suffix-drafter-last-match-len sd) => 0)
        ;; Zero/negative cap clipped cleanly
        (check (suffix-drafter-propose-into! sd 0 out 0 0) => 0)
        (check (suffix-drafter-propose-into! sd 4 out 8 0) => 0)
        ;; Reset clears length and index
        (suffix-drafter-reset! sd)
        (check (suffix-drafter-size sd) => 0)
        (check (suffix-drafter-last-match-len sd) => 0)
        (check (suffix-drafter-propose-into! sd 4 out 0 0) => 0)))

    (test-case "Multi-branch propose-tree deduplicates shared trie prefixes and caps nodes <= 64"
      (let* ((sd (make-suffix-drafter 2 6 256))
             (toks (make-s32vector 64 -1))
             (pars (make-s32vector 64 -1)))
        ;; Feed 5 occurrences of `[10 20]` (tests 4-hit cap in %push-hit!)
        ;; The 2 most recent continuations share prefix `[30 40]` then diverge to `50` vs `60`
        (suffix-drafter-ingest-list! sd
          '(10 20 101 102
            10 20 103 104
            10 20 105 106
            10 20 30 40 50
            10 20 30 40 60
            10 20))
        ;; max-nodes=1 returns root only
        (check (suffix-drafter-propose-tree sd 20 1 4 toks pars) => 1)
        (check (s32vector-ref toks 0) => 20)
        (check (s32vector-ref pars 0) => -1)
        ;; max-branches=2 merges the 2 most recent continuations (`30 40 60` and `30 40 50`)
        ;; Deduplicated nodes under root 0: `30` (1), `40` (2), `60` (3), `50` (4) -> plus any tail!
        (let ((n (suffix-drafter-propose-tree sd 20 12 2 toks pars)))
          (check (> n 4) => #t)
          (check (<= n 12) => #t)
          (check (s32vector-ref toks 0) => 20)
          (check (s32vector-ref pars 0) => -1)
          ;; Check parent invariants (`0 <= par < i`) and NO duplicate `(par, tok)` siblings!
          (let lp ((i 1))
            (when (fx< i n)
              (let ((pi (s32vector-ref pars i))
                    (ti (s32vector-ref toks i)))
                (check (and (fx>= pi 0) (fx< pi i)) => #t)
                (let dup ((j 1))
                  (when (fx< j i)
                    (check (and (fx= (s32vector-ref pars j) pi)
                                (fx= (s32vector-ref toks j) ti)) => #f)
                    (dup (fx+ j 1)))))
              (lp (fx+ i 1))))
          ;; Verify shared prefix `30` appears ONLY ONCE directly under root `0`
          (let ((root-30-cnt
                 (let lp ((i 1) (c 0))
                   (if (fx>= i n) c
                     (lp (fx+ i 1)
                         (if (and (fx= (s32vector-ref pars i) 0)
                                  (fx= (s32vector-ref toks i) 30))
                           (fx+ c 1) c))))))
            (check root-30-cnt => 1)))))

    (test-case "Ring compaction on buffer overflow preserves suffix matching and POO slots"
      (let* ((sd (make-suffix-drafter 2 4 256))
             (out (make-s32vector 4 -1)))
        ;; Fill 260 tokens (> cap=256) with a repeated marker near the end of the first 256
        (let lp ((i 0))
          (when (fx< i 240)
            (suffix-drafter-ingest! sd (fx+ 1000 i))
            (lp (fx+ i 1))))
        ;; Place `[7 8 9 777 888]` inside the upper half `[128..256)` so compaction retains it
        (suffix-drafter-ingest-list! sd '(7 8 9 777 888 1 2 3 4 5 6 11 12 13 14 15 7 8 9))
        (check (fx< (suffix-drafter-size sd) 256) => #t)
        (check (fx> (suffix-drafter-size sd) 128) => #t)
        (let ((k (suffix-drafter-propose-into! sd 2 out 0 3)))
          (check k => 2)
          (check (suffix-drafter-last-match-len sd) => 3)
          (check (s32vector-ref out 0) => 777)
          (check (s32vector-ref out 1) => 888))
        (check (.@ SuffixTreeDrafter. feature-name) => 'suffix-tree-drafter)
        (check (.@ SuffixTreeDrafter. zero-ulp-exact?) => #t)))))
