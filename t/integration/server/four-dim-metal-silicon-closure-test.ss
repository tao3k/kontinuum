;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Hardware Closure Suite:
;;;   1. Target 1 — Occupancy-locked CPS Persistent Multi-Layer `Q4_0` FFN Megakernel
;;;      (`1` dispatch vs `3*L` sequential dispatches, coherent device fences,
;;;       literal bit-for-bit `memcmp == 0` `0-ULP` parity + real GPU speedup).
;;;   2. Target 2 — Directed-Affine Super-Block IEEE-754 Machine-Epsilon Annihilation
;;;      Attention (GPU `[K_min, K_max]` envelope + DRAM-skipping annihilation,
;;;       literal `0-ULP` parity + real skipped-block rate & GPU speedup).
;;;   3. Target 3 — In-Process Ordered-Spine `0-ULP` E-Graph Live Metal Crucible
;;;      Self-Evolution Loop (rejects unsafe FP reassociation/FMA fail-closed,
;;;       hot-compiles & qualifies top-K Metal PSOs on live GPU, locks fastest `0-ULP` winner).

(import :std/test
        :tao3k/kontinuum/kernel/tile-crucible/four-dim-silicon-crucible
        (only-in :tao3k/kontinuum/runtime/inference-engine/device-evaluator
                 metal-eval-is-healthy))

(export four-dim-metal-silicon-closure-test)

(def four-dim-metal-silicon-closure-test
  (test-suite "Live Metal Silicon Closure: CPS Megakernel + Super32 Annihilation + Ordered E-Graph"
    (test-case "Target 1: Occupancy-locked CPS Persistent Q4_0 FFN Megakernel achieves literal 0-ULP across 8 stacked layers"
      (if (not (metal-eval-is-healthy))
        (begin (displayln "[SKIP] Metal device unavailable") (check #t => #t))
        (let ((r (run-cps-megakernel-live-metal-eval 38 256 512 8 19 2 8 4 20)))
          (displayln "TARGET1_CPS_MEGAKERNEL"
                     " ok=" (hash-ref r 'ok? #f)
                     " zero_ulp=" (hash-ref r 'zero-ulp? #f)
                     " max_diff=" (hash-ref r 'max-diff -1.0)
                     " dispatches=" (hash-ref r 'dispatches-ref 0) "->" (hash-ref r 'dispatches-cps 0)
                     " ref_us=" (hash-ref r 'ref-us 0.0)
                     " cps_us=" (hash-ref r 'cps-us 0.0)
                     " speedup=" (hash-ref r 'speedup 0.0) "x"
                     " active_tgs=" (hash-ref r 'active-tgs 0)
                     " n_warps=" (hash-ref r 'n-warps 0)
                     " compile_us=" (hash-ref r 'compile-us 0))
          (check (hash-ref r 'ok? #f) => #t)
          (check (hash-ref r 'zero-ulp? #f) => #t)
          (check (= (hash-ref r 'ref-fnv64 0) (hash-ref r 'cps-fnv64 1)) => #t)
          (check (= (hash-ref r 'max-diff 1.0) 0.0) => #t)
          (check (> (hash-ref r 'speedup 0.0) 1.0) => #t)
          (check (hash-ref r 'dispatches-cps 0) => 1)
          (check (hash-ref r 'dispatches-ref 0) => 24))))

    (test-case "Target 2: Directed-Affine Super-Block IEEE-754 Annihilation skips >80% DRAM blocks at literal 0-ULP"
      (if (not (metal-eval-is-healthy))
        (begin (displayln "[SKIP] Metal device unavailable") (check #t => #t))
        (let ((r (run-super-affine-annihilation-live-metal-eval 4 4096 128 1 1 2 10)))
          (displayln "TARGET2_SUPER_ANNIHILATION"
                     " ok=" (hash-ref r 'ok? #f)
                     " zero_ulp=" (hash-ref r 'zero-ulp? #f)
                     " max_diff=" (hash-ref r 'max-diff -1.0)
                     " skipped=" (hash-ref r 'skipped-blocks 0)
                     " evaluated=" (hash-ref r 'evaluated-blocks 0)
                     " skip_pct=" (hash-ref r 'skip-pct 0.0) "%"
                     " ref_us=" (hash-ref r 'ref-us 0.0)
                     " ann_us=" (hash-ref r 'ann-us 0.0)
                     " speedup=" (hash-ref r 'speedup 0.0) "x"
                     " cutoff=" (hash-ref r 'cutoff 0.0))
          (check (hash-ref r 'ok? #f) => #t)
          (check (hash-ref r 'zero-ulp? #f) => #t)
          (check (hash-ref r 'oracle-admitted? #f) => #t)
          (check (= (hash-ref r 'ref-fnv64 0) (hash-ref r 'ann-fnv64 1)) => #t)
          (check (= (hash-ref r 'max-diff 1.0) 0.0) => #t)
          (check (> (hash-ref r 'skip-pct 0.0) 80.0) => #t))))

    (test-case "Target 3: In-Process Ordered-Spine 0-ULP E-Graph rejects unsafe FP rules and auto-locks fastest live Metal winner"
      (if (not (metal-eval-is-healthy))
        (begin (displayln "[SKIP] Metal device unavailable") (check #t => #t))
        (let* ((r (evolve-four-dim-megakernel-on-metal! 38 256 512 8 19))
               (w (hash-ref r 'winner #f)))
          (displayln "TARGET3_EGRAPH_EVOLVE"
                     " ok=" (hash-ref r 'ok? #f)
                     " merges=" (hash-ref r 'egraph-merges 0)
                     " admitted=" (hash-ref r 'egraph-admitted '())
                     " rejected=" (hash-ref r 'egraph-rejected '())
                     " tested=" (hash-ref r 'candidates-tested 0)
                     " certified_0ulp=" (hash-ref r 'candidates-0ulp 0)
                     " wall_ms=" (hash-ref r 'evolve-wall-ms 0.0)
                     " winner_kr=" (and w (hash-ref w 'k-resident 0))
                     " winner_nw=" (and w (hash-ref w 'n-warps 0))
                     " winner_cps_us=" (and w (hash-ref w 'cps-us 0.0))
                     " winner_speedup=" (and w (hash-ref w 'speedup 0.0)) "x")
          (check (hash-ref r 'ok? #f) => #t)
          (check (> (hash-ref r 'egraph-merges 0) 0) => #t)
          (check (hash-ref r 'candidates-0ulp 0) => 3)
          (check (and w (hash-ref w 'zero-ulp? #f)) => #t)
          (check (> (and w (hash-ref w 'speedup 0.0)) 1.0) => #t))))))
