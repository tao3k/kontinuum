;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT Suite for RFC-0007 (`SC-1..SC-5`):
;;;   - `SC-1a`: Dual-Horizon Zero-Stall Warm-Prime Closure (`dflash-warm-prime-block-sizes`)
;;;   - `SC-1b`: Deterministic Split-K `Q4_0_GPU` Linear MMA (`dflash-splitk-linear-splits`)
;;;   - `SC-4`:  Fused Dual QK-RMSNorm Kernel (`DFlashDualHeadRmsNormOp.`, `dflash-dual-qknorm-admissible?`)
;;;   - `SC-5`:  6-Layer Purity (`kernel/tile-crucible` zero upward imports, `std/lease` model-agnostic `ext-sess`)

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/dflash-fused-norm-tiles
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/wave-runner
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/std/lease/emmu-slab-storage)

(export dflash-dual-horizon-splitk-and-sensor-pbt-test)

(def dflash-dual-horizon-splitk-and-sensor-pbt-test
  (test-suite "RFC-0007 SC-1..SC-5: Dual-Horizon Warm-Prime, Split-K S=4, Dual QK-Norm & Layer Purity"

    (test-case "SC-1a: dflash-warm-prime-block-sizes covers {8, 16} when max-bd >= 16 and never exceeds max-bd"
      (check (dflash-warm-prime-block-sizes 8 16) => '(8 16))
      (check (dflash-warm-prime-block-sizes 16 16) => '(8 16))
      (check (dflash-warm-prime-block-sizes 4 16) => '(4 8 16))
      (check (dflash-warm-prime-block-sizes 8 8) => '(8))
      (check (dflash-warm-prime-block-sizes 4 8) => '(4 8))
      (check (dflash-warm-prime-block-sizes 4 4) => '(4))
      (for-each
        (lambda (pr)
          (let* ((cur (car pr)) (mx (cdr pr))
                 (bds (dflash-warm-prime-block-sizes cur mx)))
            (check (pair? bds) => #t)
            (for-each
              (lambda (b)
                (check (and (fx>= b 1) (fx<= b (fxmax 1 mx))) => #t))
              bds)))
        '((1 . 4) (4 . 4) (4 . 8) (8 . 8) (4 . 16) (8 . 16) (16 . 16) (32 . 16))))

    (test-case "SC-1b: dflash-splitk-linear-splits enforces 4x occupancy on tall-K narrow-N and <= 1 MiB SLC conservation"
      (let ((slc 1048576))
        ;; Gemma-4-26B + DFlash tall-K narrow-N projections -> S=4
        (check (dflash-splitk-linear-splits #t #t slc 2816 16896 1)  => 4)
        (check (dflash-splitk-linear-splits #t #t slc 2816 16896 16) => 4)
        (check (dflash-splitk-linear-splits #t #t slc 2816 4096  8)  => 4)
        (check (dflash-splitk-linear-splits #t #t slc 2816 5632  16) => 4)
        (check (dflash-splitk-linear-splits #t #t slc 2048 2816  4)  => 4)
        ;; Tight scratch budget degrades cleanly 4 -> 2 -> 1 (ZERO OOB!)
        (check (dflash-splitk-linear-splits #t #t 400000 2816 4096 16) => 2)
        (check (dflash-splitk-linear-splits #t #t 200000 2816 4096 16) => 1)
        ;; Wide-N (`w-qkv` N=6144 gx=96 > 48), prefill `g=64 > 16`, unaligned K, or missing PSO -> S=1
        (check (dflash-splitk-linear-splits #t #t slc 6144 2816  8)  => 1)
        (check (dflash-splitk-linear-splits #t #t slc 2816 16896 64) => 1)
        (check (dflash-splitk-linear-splits #t #t slc 2816 4097  8)  => 1)
        (check (dflash-splitk-linear-splits #f #t slc 2816 4096  8)  => 1)
        (check (dflash-splitk-linear-splits #t #f slc 2816 4096  8)  => 1)
        (check (dflash-splitk-linear-splits #t #t slc 2816 1024  8)  => 1)))

    (test-case "SC-4: DFlashDualHeadRmsNormOp lowers cleanly and enforces admission bounds"
      (check (.@ DFlashDualHeadRmsNormOp. pso-name) => "mg_dflash_qk_rmsnorm_dual_b")
      (let ((asts (emit-dflash-fused-norm-tiles-ast MetalTileLowering.)))
        (check (length asts) => 1)
        (check (pair? (car asts)) => #t))
      (check (dflash-dual-qknorm-admissible? 0 1 2 16 4 256) => #t)
      (check (dflash-dual-qknorm-admissible? -1 1 2 16 4 256) => #f)
      (check (dflash-dual-qknorm-admissible? 0 -1 2 16 4 256) => #f)
      (check (dflash-dual-qknorm-admissible? 0 1 -1 16 4 256) => #f)
      (check (dflash-dual-qknorm-admissible? 0 1 2 16 4 512) => #f)
      (check (dflash-dual-qknorm-admissible? 0 1 2 0 4 128) => #f))

    (test-case "SC-2 & SC-5: Default entropy hook helper, wave-runner layer move, and model-agnostic emmu-seq"
      (check (procedure? epistemic-session-attach-default-entropy-hook!) => #t)
      (check (epistemic-session-attach-default-entropy-hook! #f #f #f #f #f) => #f)
      (check (s-tile-lang-operator-specs-sealed?) => #t)
      (check (procedure? run-s-tile-operator-optimization!) => #t)
      (check (procedure? run-s-tile-operator-parallel-wave!) => #t)
      (check (procedure? emmu-seq-ext-sess) => #t)
      (check (procedure? emmu-seq-ext-free-fn) => #t))))
