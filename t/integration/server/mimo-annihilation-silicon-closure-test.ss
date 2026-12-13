;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Closure Test for MIMO `8x8` Dark-Slot Multiplexing,
;;; Ordered-Spine Fused `RMSNorm + Q4_0_GPU`, and Super-Block IEEE-754 Machine-Epsilon
;;; Annihilation (`t/integration/server/mimo-annihilation-silicon-closure-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/kernel/tile-crucible/mimo-annihilation-silicon-crucible)

(export mimo-annihilation-silicon-closure-test)

(def mimo-annihilation-silicon-closure-test
  (test-suite "Live Metal 3 MIMO Dark-Slot, Fused RMSNorm & Super-Block IEEE-754 Annihilation"
    (test-case "MIMO 8x8 dark-slot multiplexing + MoE subset gate + ticket handoff (N=2048, K=2048)"
      (let ((res (run-mimo-dark-slot-live-metal-eval N: 2048 K: 2048 B-pri: 2 B-tot: 8 iters: 25)))
        (displayln "MIMO_DARK_SLOT ok=" (hash-ref res 'ok? #f)
                   " pri_0ulp=" (hash-ref res 'primary-zero-ulp? #f)
                   " dark_0ulp=" (hash-ref res 'dark-zero-ulp? #f)
                   " pri_max_diff=" (hash-ref res 'primary-max-diff -1.0)
                   " pri_us=" (hash-ref res 'pri-us -1.0)
                   " mimo_us=" (hash-ref res 'mimo-us -1.0)
                   " lat_ratio=" (hash-ref res 'latency-ratio -1.0)
                   " eff_row_gain=" (hash-ref res 'effective-row-gain -1.0) "x"
                   " moe_pri_ok=" (hash-ref res 'moe-pri-exact? #f)
                   " moe_off_zero=" (hash-ref res 'moe-off-spine-zero? #f)
                   " moe_drops=" (hash-ref res 'moe-dropped-off-spine -1)
                   " ticket=" (hash-ref res 'ticket-final -1))
        (check (hash-ref res 'ok? #f) => #t)
        (check (hash-ref res 'primary-zero-ulp? #f) => #t)
        (check (hash-ref res 'dark-zero-ulp? #f) => #t)
        (check (hash-ref res 'primary-max-diff 1.0) => 0.0)
        (check (hash-ref res 'moe-pri-exact? #f) => #t)
        (check (hash-ref res 'moe-off-spine-zero? #f) => #t)
        (check (hash-ref res 'ticket-ok? #f) => #t)))

    (test-case "Ordered-spine fused RMSNorm + Q4_0_GPU 0-ULP parity and speedup (N=2048, K=2048, B=8)"
      (let ((res (run-fused-rmsnorm-q4gpu-live-metal-eval N: 2048 K: 2048 B: 8 iters: 25)))
        (displayln "FUSED_RMSNORM_Q4GPU ok=" (hash-ref res 'ok? #f)
                   " zero_ulp=" (hash-ref res 'zero-ulp? #f)
                   " max_diff=" (hash-ref res 'max-abs-diff -1.0)
                   " ref_us=" (hash-ref res 'ref-us -1.0)
                   " fused_us=" (hash-ref res 'fused-us -1.0)
                   " speedup=" (hash-ref res 'speedup -1.0) "x")
        (check (hash-ref res 'ok? #f) => #t)
        (check (hash-ref res 'zero-ulp? #f) => #t)
        (check (hash-ref res 'max-abs-diff 1.0) => 0.0)))

    (test-case "Batched Super32 directed-affine IEEE-754 annihilation (B=4, N_kv=4096, D=128)"
      (let ((res (run-super-affine-annihilation-live-metal-eval 4 4096 128 1 1 2 10)))
        (displayln "SUPER_ANNIHILATION ok=" (hash-ref res 'ok? #f)
                   " zero_ulp=" (hash-ref res 'zero-ulp? #f)
                   " max_diff=" (hash-ref res 'max-diff -1.0)
                   " skipped=" (hash-ref res 'skipped-blocks -1)
                   " evaluated=" (hash-ref res 'evaluated-blocks -1)
                   " skip_pct=" (hash-ref res 'skip-pct -1.0) "%"
                   " ref_us=" (hash-ref res 'ref-us -1.0)
                   " ann_us=" (hash-ref res 'ann-us -1.0)
                   " speedup=" (hash-ref res 'speedup -1.0) "x")
        (check (hash-ref res 'ok? #f) => #t)
        (check (hash-ref res 'zero-ulp? #f) => #t)
        (check (hash-ref res 'max-diff 1.0) => 0.0)
        (check (> (hash-ref res 'skip-pct 0.0) 90.0) => #t)))

    (test-case "Long-context multi-head GQA Super32 IEEE-754 annihilation (H_q=16, H_kv=2, N_kv=16384, D=128)"
      (let ((res (run-gqa-super-affine-annihilation-live-metal-eval
                   H-q: 16 H-kv: 2 N-kv: 16384 D: 128 iters: 3)))
        (displayln "GQA_LONG_SUPER_ANNIHILATION ok=" (hash-ref res 'ok? #f)
                   " zero_ulp=" (hash-ref res 'zero-ulp? #f)
                   " max_diff=" (hash-ref res 'max-abs-diff -1.0)
                   " skipped=" (hash-ref res 'skipped-blocks -1)
                   " evaluated=" (hash-ref res 'evaluated-blocks -1)
                   " skip_pct=" (hash-ref res 'skip-pct -1.0) "%"
                   " ref_us=" (hash-ref res 'ref-us -1.0)
                   " ann_us=" (hash-ref res 'ann-us -1.0)
                   " speedup=" (hash-ref res 'speedup -1.0) "x")
        (check (hash-ref res 'ok? #f) => #t)
        (check (hash-ref res 'zero-ulp? #f) => #t)
        (check (hash-ref res 'max-abs-diff 1.0) => 0.0)
        (check (> (hash-ref res 'skip-pct 0.0) 90.0) => #t)))

    (test-case "Multi-lane D=256 GQA Super32 IEEE-754 annihilation (H_q=8, H_kv=2, N_kv=2048, D=256)"
      (let ((res (run-gqa-super-affine-annihilation-live-metal-eval
                   H-q: 8 H-kv: 2 N-kv: 2048 D: 256 iters: 3)))
        (displayln "GQA_D256_SUPER_ANNIHILATION ok=" (hash-ref res 'ok? #f)
                   " zero_ulp=" (hash-ref res 'zero-ulp? #f)
                   " max_diff=" (hash-ref res 'max-abs-diff -1.0)
                   " skipped=" (hash-ref res 'skipped-blocks -1)
                   " evaluated=" (hash-ref res 'evaluated-blocks -1)
                   " skip_pct=" (hash-ref res 'skip-pct -1.0) "%")
        (check (hash-ref res 'ok? #f) => #t)
        (check (hash-ref res 'zero-ulp? #f) => #t)
        (check (hash-ref res 'max-abs-diff 1.0) => 0.0)
        (check (> (hash-ref res 'skip-pct 0.0) 80.0) => #t)))))
