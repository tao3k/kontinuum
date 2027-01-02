;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component PBT for In-RAM Zero-Copy 1-CB Strided MoE (`IR-1..IR-4`) &
;;; Real Multi-Tap DFlash Speculative Roofline (`DF-1..DF-4`) + 8 Backward-Search
;;; Counterexample Refutations (`[RED-NEG-IR-1..4]`, `[RED-NEG-DF-1..4]`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 WavefrontInRamStridedPolicy.
                 wavefront-inram-strided-spec-valid?
                 wavefront-inram-strided-admissible?
                 wavefront-inram-strided-dispatch-mode
                 wavefront-strided-expert-addr
                 wavefront-inram-zero-deficit-authorities)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
                 DFlashDrafterPolicy.
                 dflash-effective-max-ram-mb
                 dflash-ram-budget-admissible?
                 dflash-net-gain-admissible?))

(export inram-strided-and-dflash-roofline-pbt-test)

(def inram-strided-and-dflash-roofline-pbt-test
  (test-suite "Wavefront In-RAM 1-CB Strided MoE & DFlash Roofline PBT"
    (test-case "IR-1..4: JSON prototype defaults & In-RAM vs Over-RAM bifurcation"
      (let ((pol WavefrontInRamStridedPolicy.))
        (check (wavefront-inram-strided-spec-valid?
                 (.@ pol inram-max-file-ram-pct)
                 (.@ pol min-prefill-1cb-batch)
                 (.@ pol min-verify-grouped-gemm-batch)
                 (.@ pol prefill-chunk-target)
                 (.@ pol max-moe-tmp-mib)) => #t)
        ;; Gemma-4-26B (16.4 GiB on 32 GiB) admitted; RED-NEG-IR-1: 34 GiB Qwen4-35B rejected!
        (check (wavefront-inram-strided-admissible? 16800 32768 30 128 #f #t #t (.@ pol inram-max-file-ram-pct)) => #t)
        (check (wavefront-inram-strided-admissible? 34816 32768 40 256 #f #t #t (.@ pol inram-max-file-ram-pct)) => #f)
        ;; IR-2: Pure-Scheme strided 64-bit e2addr injectivity across all 128 experts
        (let ((base #x100000000) (stride 1146880))
          (do ((e 0 (fx+ e 1))) ((fx>= e 127))
            (check (< (wavefront-strided-expert-addr base e stride)
                      (wavefront-strided-expert-addr base (fx+ e 1) stride)) => #t)))
        ;; IR-3: Active In-RAM strided routes B=1..7 -> indirect-1cb, B=8..512 -> grouped-gemm-1cb
        (check (wavefront-inram-strided-dispatch-mode #t 1 #t (.@ pol min-verify-grouped-gemm-batch)) => 'indirect-1cb)
        (check (wavefront-inram-strided-dispatch-mode #t 4 #t (.@ pol min-verify-grouped-gemm-batch)) => 'indirect-1cb)
        (check (wavefront-inram-strided-dispatch-mode #t 8 #t (.@ pol min-verify-grouped-gemm-batch)) => 'grouped-gemm-1cb)
        (check (wavefront-inram-strided-dispatch-mode #t 16 #t (.@ pol min-verify-grouped-gemm-batch)) => 'grouped-gemm-1cb)
        (check (wavefront-inram-strided-dispatch-mode #t 512 #t (.@ pol min-verify-grouped-gemm-batch)) => 'grouped-gemm-1cb)
        (check (wavefront-inram-strided-dispatch-mode #f 512 #t (.@ pol min-verify-grouped-gemm-batch)) => 'disabled)
        ;; IR-4: Zero-deficit authorities = 0 when In-RAM active, 1 when Over-RAM
        (check (wavefront-inram-zero-deficit-authorities #t) => 0)
        (check (wavefront-inram-zero-deficit-authorities #f) => 1)))

    (test-case "DF-1..4: DFlash JSON prototype host-RAM cap & AR-7 net-gain refutations"
      (let ((dpol DFlashDrafterPolicy.))
        ;; RED-NEG-DF-1: 290 MiB Gemma-4 DFlash admitted on 32 GiB (512 MiB cap), rejected on 16 GiB (257 MiB adaptive cap)
        (check (dflash-effective-max-ram-mb 32768) => 512)
        (check (dflash-effective-max-ram-mb 16384) => 257)
        (check (dflash-ram-budget-admissible? 290 32768 (.@ dpol high-mem-host-ram-mib) (.@ dpol max-ram-mb-high-mem) (.@ dpol max-ram-mb-low-mem)) => #t)
        (check (dflash-ram-budget-admissible? 290 16384 (.@ dpol high-mem-host-ram-mib) (.@ dpol max-ram-mb-high-mem) (.@ dpol max-ram-mb-low-mem)) => #f)
        (check (dflash-ram-budget-admissible? 600 32768 (.@ dpol high-mem-host-ram-mib) (.@ dpol max-ram-mb-high-mem) (.@ dpol max-ram-mb-low-mem)) => #f)
        ;; RED-NEG-DF-4: Unprofitable wave rejected; profitable wave (E[L]=5.5, tau=1.35, obs=0.28) admitted!
        (check (dflash-net-gain-admissible? 11000 13000 2000 (.@ dpol min-net-gain-bps) (.@ dpol max-obs-frac-bps)) => #f)
        (check (dflash-net-gain-admissible? 55000 13500 (+ (.@ dpol max-obs-frac-bps) 500) (.@ dpol min-net-gain-bps) (.@ dpol max-obs-frac-bps)) => #f)
        (check (dflash-net-gain-admissible? 55000 13500 2800 (.@ dpol min-net-gain-bps) (.@ dpol max-obs-frac-bps)) => #t)))))
