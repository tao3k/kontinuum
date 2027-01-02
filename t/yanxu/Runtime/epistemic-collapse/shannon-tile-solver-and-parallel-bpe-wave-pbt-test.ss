;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Property-Based Tests for `ShannonTileSolverAndParallelBpeWaveLaw` (`ST-1..ST-5`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/dflash-session-lifecycle)

(export shannon-tile-solver-and-parallel-bpe-wave-pbt-test)

(def shannon-tile-solver-and-parallel-bpe-wave-pbt-test
  (test-suite "ShannonTileSolverAndParallelBpeWaveLaw (ST-1..ST-5)"

    (test-case "ST-1: Unaligned Q6_K non-matrix spill penalty forces AMX dominance at LM-Head B=3..8 and Linear B=2..8"
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'lm-head 'q6_k 2) => 1.0)
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'lm-head 'q6_k 4) => 2.20)
      (check (tile-solver-lmhead-q6k-spill-penalty #t 'lm-head 'q6_k 4) => 1.0)
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'lm-head 'q6_k 1) => 1.0)
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'linear  'q6_k 2) => 2.20)
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'linear  'q6_k 4) => 2.20)
      (let* ((mach (active-machine-profile))
             (prof (.@ mach hardware)))
        (for-each
          (lambda (B)
            (let ((plan (solve-tile-dispatch-plan prof 'lm-head 'q6_k B 262144 2816 #t #f)))
              (check (tile-dispatch-plan? plan) => #t)
              (check (and (member (tile-dispatch-plan-pso-name plan)
                                  (if (<= B 4)
                                    '("mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f32_q6_k_bk128")
                                    '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128"))) #t) => #t)))
          '(3 4 6 8))))

    (test-case "ST-2: Shannon entropy-adaptive Wave-Union cap is ZeroUlp-exact and monotone in entropy"
      ;; ZeroUlpExact (`cert-rank >= 2`) ALWAYS unbounded (0), even at low entropy
      (check (wavefront-inram-adaptive-union-cap-pct 2 #t 400 150) => 0)
      (check (wavefront-inram-adaptive-union-cap-pct 2 #f 0 250) => 0)
      ;; BoundedKl (`cert-rank = 0`) monotonically non-decreasing in live entropy
      (let ((p-lo  (wavefront-inram-adaptive-union-cap-pct 0 #t 600 200))
            (p-mid (wavefront-inram-adaptive-union-cap-pct 0 #t 1800 200))
            (p-hi  (wavefront-inram-adaptive-union-cap-pct 0 #t 2600 200)))
        (check p-lo => 125)
        (check p-mid => 150)
        (check p-hi => 200)
        (check (<= p-lo p-mid) => #t)
        (check (<= p-mid p-hi) => #t)
        (check (wavefront-inram-speculative-union-cap #t #t 39322 6 8 128 p-lo) => 10)
        (check (wavefront-inram-speculative-union-cap #t #t 39322 6 8 128 p-mid) => 12))
      ;; Policy default matches contract (no static 250% bloat)
      (check (:- (.@ WavefrontInRamStridedPolicy. speculative-union-cap-pct) :fixnum) => 150))

    (test-case "ST-3: Dynamic non-crossing SPM boundary guard & POO word-piece memo bit-exactness"
      ;; Gemma-4 counterexample: 0x3E ('>') marked in cross mask forbids split before ▁
      (let ((mask (make-u8vector 256 0)))
        (u8vector-set! mask #x3e 1)
        (u8vector-set! mask #x81 1)
        (check (bpe-spm-cut-admissible? mask #f 5 #x3e) => #f)
        (check (bpe-spm-cut-admissible? mask #f 5 #x81) => #f)
        (check (bpe-spm-cut-admissible? mask #f 5 #x61) => #t)
        (check (bpe-spm-cut-admissible? mask #t 5 #x61) => #f)
        (check (bpe-spm-cut-admissible? mask #f 0 #x61) => #f))
      (check (bpe-word-memo-admissible? 1 1) => #t)
      (check (bpe-word-memo-admissible? 64 16) => #t)
      (check (bpe-word-memo-admissible? 0 1) => #f)
      (check (bpe-word-memo-admissible? 65 1) => #f)
      (check (bpe-word-memo-admissible? 8 17) => #f)
      ;; Synthetic BPE repeat-encode determinism (cold miss -> warm POO memo hit)
      (let* ((tok (tok-create-synthetic-bpe))
             (txt "the an in the an in the an in ")
             (v1  (tok-encode-vector tok txt))
             (v2  (tok-encode-vector tok txt)))
        (check v1 => v2)))

    (test-case "ST-4 & ST-5: Prefill-overlapped FR-Spec, focal-facts deferral, and warm shortlist guards"
      (check (dflash-frspec-async-plan-admissible? 5911 1024 0) => #t)
      (check (dflash-frspec-async-plan-admissible? 5911 1024 1) => #f)
      (check (dflash-frspec-async-plan-admissible? 0 1024 0) => #f)
      (check (dflash-frspec-async-plan-admissible? 5911 0 0) => #f)
      (check (focal-facts-async-defer-admissible? 0 #t) => #t)
      (check (focal-facts-async-defer-admissible? 1 #t) => #f)
      (check (focal-facts-async-defer-admissible? 0 #f) => #f)
      (check (full-rt-wave-session-prestage-dflash-shortlist-async! #f #f #f) => #f))))
