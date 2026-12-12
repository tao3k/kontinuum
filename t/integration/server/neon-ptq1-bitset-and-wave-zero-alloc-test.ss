;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration & Adversarial Parity Suite (ADR-0083):
;;;   1. 16-wide NEON finite-guarded lowest-index argmax (Qwen4 V=151,665 & Gemma-4 V=262,144)
;;;   2. Fused NEON bitset intersection non-empty & O(1) early-exit `has_any`
;;;   3. Reusable speculative-wave scratch bitset slab & O(1) step-history prepend

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime :std/test
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
)

(export neon-ptq1-bitset-and-wave-zero-alloc-test)

(def neon-ptq1-bitset-and-wave-zero-alloc-test
  (test-suite "Single-Host NEON PTQ1_0, 16-Wide Exact Bitset Argmax & Zero-Alloc Wave"
    (test-case "Gemma-4 V=262,144 bitset has_any & fused intersect_nonempty parity"
      (let* ((V 262144)
             (a (emmu-bitset-create V))
             (b (emmu-bitset-create V))
             (d (emmu-bitset-create V)))
        (check (and a b d #t) => #t)
        (check (emmu-bitset-has-any? a) => 0)
        (check (emmu-bitset-popcount a) => 0)

        ;; Single bit at very last token (tail word 4095).
        (emmu-bitset-allow! a (- V 1))
        (check (emmu-bitset-has-any? a) => 1)
        (check (emmu-bitset-popcount a) => 1)

        ;; Disjoint intersection returns 0 and clears dst.
        (emmu-bitset-allow! b 0)
        (emmu-bitset-allow! b 131072)
        (check (emmu-bitset-intersect-nonempty! d a b) => 0)
        (check (emmu-bitset-has-any? d) => 0)
        (check (emmu-bitset-popcount d) => 0)

        ;; Overlap strictly at tail token `V - 1`.
        (emmu-bitset-allow! b (- V 1))
        (check (emmu-bitset-intersect-nonempty! d a b) => 1)
        (check (emmu-bitset-popcount d) => 1)
        (check (emmu-bitset-allows? d (- V 1)) => 1)

        ;; Dense bitset population check.
        (emmu-bitset-set-all! a)
        (emmu-bitset-set-all! b)
        (emmu-bitset-ban! b 17)
        (emmu-bitset-ban! b 262143)
        (check (emmu-bitset-intersect-nonempty! d a b) => 1)
        (check (emmu-bitset-popcount d) => (- V 2))

        (emmu-bitset-destroy! a)
        (emmu-bitset-destroy! b)
        (emmu-bitset-destroy! d)))

    (test-case "Qwen4 V=151,665 adversarial argmax (lowest-index ties, NaN, +/-Inf, dense & empty masks)"
      (let* ((V 151665)
             (lg (make-f32vector V -10.0))
             (bs (emmu-bitset-create V))
             (nan-val (/ 0.0 0.0))
             (pinf (/ 1.0 0.0))
             (ninf (/ -1.0 0.0)))
        ;; Tie across 16-lane SIMD chunks & lanes: lowest index (73) MUST win.
        (f32vector-set! lg 73 4.25)
        (f32vector-set! lg 74 4.25)
        (f32vector-set! lg 89 4.25)
        (f32vector-set! lg 151664 4.25)
        ;; Non-finite traps MUST be excluded.
        (f32vector-set! lg 0 nan-val)
        (f32vector-set! lg 1 pinf)
        (f32vector-set! lg 16 pinf)
        (f32vector-set! lg 72 ninf)
        (f32vector-set! lg 151663 nan-val)
        (check (emmu-bitset-apply-and-argmax-f32 #f lg V) => 73)

        ;; Dense ban-mask (all words ~0ULL except banning 73) -> next lowest tie 74.
        (emmu-bitset-set-all! bs)
        (emmu-bitset-ban! bs 73)
        (check (emmu-bitset-apply-and-argmax-f32 bs lg V) => 74)

        ;; Ban 74 and 89 -> tail non-multiple-of-64 index 151664 wins.
        (emmu-bitset-ban! bs 74)
        (emmu-bitset-ban! bs 89)
        (check (emmu-bitset-apply-and-argmax-f32 bs lg V) => 151664)

        ;; Empty mask MUST fail-closed with -1.
        (emmu-bitset-clear-all! bs)
        (check (emmu-bitset-apply-and-argmax-f32 bs lg V) => -1)

        ;; Non-finite-only allowed subset MUST fail-closed with -1.
        (emmu-bitset-allow! bs 0)
        (emmu-bitset-allow! bs 1)
        (emmu-bitset-allow! bs 72)
        (check (emmu-bitset-apply-and-argmax-f32 bs lg V) => -1)

        ;; All-non-finite unmasked vector MUST fail-closed with -1.
        (let ((all-bad (make-f32vector 131 nan-val)))
          (f32vector-set! all-bad 3 pinf)
          (f32vector-set! all-bad 99 ninf)
          (check (emmu-bitset-apply-and-argmax-f32 #f all-bad 131) => -1))

        (emmu-bitset-destroy! bs)))

    (test-case "Reusable wave bitset slab & O(1) prepend step-history multi-wave parity"
      (let* ((V 256)
             (m (c-kont-model-create 2 64 4 2 128 V 16 12345))
             (a (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
             (e (c-kont-engine-create "cpu" m a 32 64))
             (bc (c-kont-batch-ctx-create m 32 64))
             (wave (spec-wave-create 4 8))
             (s1 (emmu-seq-create a 8))
             (s2 (emmu-seq-create a 8))
             (bm (emmu-bitset-create V))
             (drafts (make-s32vector 8 0))
             (hist (make-s32vector 16 0))
             (cfg (make-s32vector 9 0))
             (fp64-6 (make-f64vector 6 0.0))
             (bids (make-s32vector 0 0))
             (bvals (make-f64vector 0 0.0))
             (out-toks1 (make-s32vector 36 0))
             (out-cnts1 (make-u32vector 4 0))
             (out-eff1  (make-u32vector 4 0))
             (out-h1    (make-u64vector 36 0))
             (out-clp1  (make-f64vector 36 0.0))
             (out-tc1   (make-s32vector 36 0))
             (out-ti1   (make-s32vector 720 0))
             (out-tl1   (make-f64vector 720 0.0))
             (out-toks2 (make-s32vector 36 0))
             (out-cnts2 (make-u32vector 4 0))
             (out-eff2  (make-u32vector 4 0))
             (out-h2    (make-u64vector 36 0))
             (out-clp2  (make-f64vector 36 0.0))
             (out-tc2   (make-s32vector 36 0))
             (out-ti2   (make-s32vector 720 0))
             (out-tl2   (make-f64vector 720 0.0)))
        (emmu-bitset-set-all! bm)
        (emmu-bitset-ban! bm 0)
        (let lp ((i 0))
          (when (< i 8)
            (s32vector-set! drafts i (+ 10 i))
            (lp (+ i 1))))
        (let lp ((i 0))
          (when (< i 16)
            (s32vector-set! hist i (+ 5 i))
            (lp (+ i 1))))
        (s32vector-set! cfg 0 -1)
        (s32vector-set! cfg 1 -1)
        (s32vector-set! cfg 2 1)
        (s32vector-set! cfg 3 0)
        (s32vector-set! cfg 4 0)
        (s32vector-set! cfg 5 0)
        (s32vector-set! cfg 6 10)
        (s32vector-set! cfg 7 16)
        (s32vector-set! cfg 8 0)
        (f64vector-set! fp64-6 0 0.85)
        (f64vector-set! fp64-6 1 0.90)
        (f64vector-set! fp64-6 2 0.05)
        (f64vector-set! fp64-6 3 1.15)
        (f64vector-set! fp64-6 4 0.25)
        (f64vector-set! fp64-6 5 0.10)

        (let ((pos1 0) (pos2 0) (tok1 1) (tok2 1))
          (let round-lp ((rd 0))
            (when (< rd 3)
              (s32vector-set! cfg 6 (+ 10 rd))
              (spec-wave-reset! wave)
              (check (>= (spec-wave-push-coexec-ex-s32!
                           wave s1 pos1 tok1 drafts 0 6 bm
                           #f #f cfg fp64-6 777 hist bids bvals)
                         0) => #t)
              (check (engine-spec-wave-exec-ex-s32!
                       wave e bc 1 1 out-toks1 out-cnts1 out-eff1 out-h1
                       out-clp1 out-tc1 out-ti1 out-tl1) => 1)

              (spec-wave-reset! wave)
              (check (>= (spec-wave-push-coexec-ex-s32!
                           wave s2 pos2 tok2 drafts 0 6 bm
                           #f #f cfg fp64-6 777 hist bids bvals)
                         0) => #t)
              (check (engine-spec-wave-exec-ex-s32!
                       wave e bc 1 1 out-toks2 out-cnts2 out-eff2 out-h2
                       out-clp2 out-tc2 out-ti2 out-tl2) => 1)

              (let ((c1 (u32vector-ref out-cnts1 0))
                    (c2 (u32vector-ref out-cnts2 0)))
                (check (and (>= c1 1) (= c1 c2)) => #t)
                (let cmp ((k 0))
                  (when (< k c1)
                    (check (s32vector-ref out-toks1 k) => (s32vector-ref out-toks2 k))
                    (check (u64vector-ref out-h1 k) => (u64vector-ref out-h2 k))
                    (cmp (+ k 1))))
                (set! tok1 (s32vector-ref out-toks1 (- c1 1)))
                (set! tok2 (s32vector-ref out-toks2 (- c2 1)))
                (set! pos1 (+ pos1 c1))
                (set! pos2 (+ pos2 c2)))
              (round-lp (+ rd 1)))))

        (emmu-bitset-destroy! bm)
        (emmu-seq-release-all! s1)
        (emmu-seq-release-all! s2)
        (spec-wave-destroy! wave)
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy e)
        (emmu-arena-destroy! a)
        (c-kont-model-destroy m)))))
