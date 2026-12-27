;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based verification for preemptible post-turn quiescent promotion,
;;; short-prompt 50%-mass preservation, persistent shortlist buffer reuse, and
;;; prompt-seeded Streaming-AST lexical isolation & cross-phase linear spine-tip collapse.

(import :std/test
        :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter)

(export preemptible-quiescent-and-adaptive-grammar-pbt-test)

(def preemptible-quiescent-and-adaptive-grammar-pbt-test
  (test-suite "Preemptible quiescent promotion, persistent shortlist buffer, and prompt-seeded Streaming-AST"

    (test-case "quiescent-post-turn-promote-cap yields on active turns and bounds Over-RAM cap"
      (check (quiescent-post-turn-promote-cap 1 #t 4) => 0)
      (check (quiescent-post-turn-promote-cap 3 #f 4) => 0)
      (check (quiescent-post-turn-promote-cap 0 #t 4) => 2)
      (check (quiescent-post-turn-promote-cap 0 #t 1) => 1)
      (check (quiescent-post-turn-promote-cap 0 #f 4) => 4))

    (test-case "coalesce-res-1cb-mode-bits enables sl_c4 only on Bounded-KL closed-set shortlists"
      (check (coalesce-res-1cb-mode-bits 64 32768) => 1)
      (check (coalesce-res-1cb-mode-bits 240 45430) => 1)
      ;; Short prompts (`shortlist-len == 0`) keep mode 0 (50%-mass prompt KV fidelity preserved!)
      (check (coalesce-res-1cb-mode-bits 0 45430) => 0)
      (check (coalesce-res-1cb-mode-bits 0 32768) => 0)
      ;; ArgmaxInvariant & ZeroUlpExact strictly disable sl_c4
      (check (coalesce-res-1cb-mode-bits 64 52429) => 0)
      (check (coalesce-res-1cb-mode-bits 240 65536) => 0))

    (test-case "persistent-shortlist-buf-reusable? preserves cache key stability and rejects under-sized buffers"
      (check (persistent-shortlist-buf-reusable? 12 1024 64) => #t)
      (check (persistent-shortlist-buf-reusable? 0 240 240) => #t)
      (check (persistent-shortlist-buf-reusable? -1 1024 64) => #f)
      (check (persistent-shortlist-buf-reusable? 12 64 240) => #f)
      (check (persistent-shortlist-buf-reusable? 12 1024 0) => #f))

    (test-case "streaming-ast-drafter-seed-prompt! preserves lexical turn isolation and enables 2-token cross-phase spine-tip extension"
      (let* ((d (create-streaming-ast-drafter))
             (n (streaming-ast-drafter-seed-prompt! d '(10 20 30 40 50 60) 256)))
        (check n => 6)
        ;; Turn lexical isolation: fence/code/delimiter/ring state remain cleanly reset!
        (check (streaming-ast-drafter-in-code? d) => #f)
        (check (streaming-ast-drafter-delim-depth d) => 0)
        (check (streaming-ast-drafter-ring-len d) => 0)
        ;; Cross-phase 2-token linear spine-tip continuation from seeded prompt (`(10, 20) -> (30, 40, ...)`):
        (let-values (((ext len mlen inc?) (streaming-ast-drafter-propose-from-pair! d 10 20 4)))
          (check (s32vector? ext) => #t)
          (check (fx>= len 2) => #t)
          (check (s32vector-ref ext 0) => 30)
          (check (s32vector-ref ext 1) => 40)
          (check (fx>= mlen 4) => #t)
          (check inc? => #f))))

    (test-case "streaming-ast-drafter-seed-prompt! enforces <= 256 token ceiling"
      (let* ((d (create-streaming-ast-drafter))
             (big (let lp ((i 0) (acc '())) (if (fx>= i 400) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
             (n (streaming-ast-drafter-seed-prompt! d big 512)))
        (check n => 256)
        (check (streaming-ast-drafter-ring-len d) => 0)))))
