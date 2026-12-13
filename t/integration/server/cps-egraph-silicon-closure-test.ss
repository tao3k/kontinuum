;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Closure Test for CPS Persistent Multi-Layer FFN
;;; Megakernel (SRAM-Resident + Chunked Large-Hidden) & In-Process Ordered-Spine
;;; `0-ULP` E-Graph Evolution (`t/integration/server/cps-egraph-silicon-closure-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        :tao3k/kontinuum/kernel/tile-crucible/cps-egraph-silicon-crucible)

(export cps-egraph-silicon-closure-test)

(def cps-egraph-silicon-closure-test
  (test-suite "Live Metal 3 CPS Persistent FFN Megakernel & Ordered E-Graph Evolution"
    (test-case "CPS SRAM-resident multi-layer Q4_0 FFN megakernel 0-ULP & speedup (B=2*cores, H=256, F=512, L=8)"
      (let* ((cores (crucible-active-gpu-cores))
             (B     (fx* cores 2))
             (r     (run-cps-megakernel-live-metal-eval B 256 512 8 cores 2 8 3 20)))
        (displayln "CPS_MEGAKERNEL ok=" (hash-ref r 'ok? #f)
                   " zero_ulp=" (hash-ref r 'zero-ulp? #f)
                   " max_diff=" (hash-ref r 'max-diff -1.0)
                   " dispatches=" (hash-ref r 'dispatches-ref -1) "->" (hash-ref r 'dispatches-cps -1)
                   " ref_us=" (hash-ref r 'ref-us -1.0)
                   " cps_us=" (hash-ref r 'cps-us -1.0)
                   " speedup=" (hash-ref r 'speedup -1.0) "x"
                   " active_tgs=" (hash-ref r 'active-tgs -1)
                   " n_warps=" (hash-ref r 'n-warps -1)
                   " compile_us=" (hash-ref r 'compile-us -1))
        (check (hash-ref r 'ok? #f) => #t)
        (check (hash-ref r 'zero-ulp? #f) => #t)
        (check (hash-ref r 'max-diff 1.0) => 0.0)
        (check (> (hash-ref r 'speedup 0.0) 1.0) => #t)))

    (test-case "Chunked SRAM-tiled large-hidden CPS FFN megakernel 0-ULP + 5x repeatability (H=2048, F=2048, L=2)"
      (let* ((cores (crucible-active-gpu-cores))
             (B     (fx* cores 2))
             (r     (run-chunked-cps-megakernel-live-metal-eval
                      B: B H: 2048 F: 2048 L: 2 chunk-f: 1024 n-warps: 8 iters: 3)))
        (displayln "CHUNKED_CPS_SCALE ok=" (hash-ref r 'ok? #f)
                   " zero_ulp=" (hash-ref r 'zero-ulp? #f)
                   " max_diff=" (hash-ref r 'max-diff -1.0)
                   " dispatches=" (hash-ref r 'dispatches-ref -1) "->" (hash-ref r 'dispatches-cps -1)
                   " H=" (hash-ref r 'H 0) " F=" (hash-ref r 'F 0) " L=" (hash-ref r 'L 0)
                   " sram_bytes=" (hash-ref r 'sram-bytes 0)
                   " ref_us=" (hash-ref r 'ref-us -1.0)
                   " cps_us=" (hash-ref r 'cps-us -1.0)
                   " speedup=" (hash-ref r 'speedup -1.0) "x")
        (check (hash-ref r 'ok? #f) => #t)
        (check (hash-ref r 'zero-ulp? #f) => #t)
        (check (hash-ref r 'max-diff 1.0) => 0.0)
        (check (<= (hash-ref r 'sram-bytes 999999) 32768) => #t)
        ;; 2*H SRAM elimination of tg_d_acc unlocks H=2560 (OpenJEV-4B/Gemma-4) inside 32 KiB
        ;; AND dynamic persistent work-stealing (B=12 > active-tgs=4) preserves literal 0-ULP!
        (let ((r2560 (run-chunked-cps-megakernel-live-metal-eval
                       B: 12 H: 2560 F: 2048 L: 2 chunk-f: 1024 n-warps: 8 iters: 2 active-tgs: 4)))
          (displayln "CHUNKED_CPS_H2560_STEAL ok=" (hash-ref r2560 'ok? #f)
                     " zero_ulp=" (hash-ref r2560 'zero-ulp? #f)
                     " max_diff=" (hash-ref r2560 'max-diff -1.0)
                     " H=" (hash-ref r2560 'H 0) " B=" (hash-ref r2560 'B 0)
                     " active_tgs=" (hash-ref r2560 'active-tgs 0)
                     " sram_bytes=" (hash-ref r2560 'sram-bytes 0))
          (check (hash-ref r2560 'ok? #f) => #t)
          (check (hash-ref r2560 'zero-ulp? #f) => #t)
          (check (hash-ref r2560 'max-diff 1.0) => 0.0)
          (check (<= (hash-ref r2560 'sram-bytes 999999) 32768) => #t)
          (check (hash-ref r2560 'active-tgs 0) => 4))
        ;; 5x deterministic repeatability verification on live Metal 3
        (let lp ((k 0))
          (when (fx< k 5)
            (let ((rk (run-cps-megakernel-live-metal-eval B 256 512 4 cores 2 8 1 4)))
              (check (hash-ref rk 'ok? #f) => #t)
              (check (hash-ref rk 'zero-ulp? #f) => #t)
              (check (hash-ref rk 'max-diff 1.0) => 0.0)
              (lp (fx+ k 1)))))))

    (test-case "In-process ordered-spine 0-ULP E-Graph hot-compile & auto-lock on live Metal"
      (let* ((cores (crucible-active-gpu-cores))
             (B     (fx* cores 2))
             (r     (evolve-cps-megakernel-on-device! B 256 512 8 cores))
             (w     (hash-ref r 'winner #f)))
        (displayln "EGRAPH_EVOLVE ok=" (hash-ref r 'ok? #f)
                   " merges=" (hash-ref r 'egraph-merges 0)
                   " admitted=" (hash-ref r 'egraph-admitted '())
                   " rejected=" (hash-ref r 'egraph-rejected '())
                   " tested=" (hash-ref r 'candidates-tested 0)
                   " certified_0ulp=" (hash-ref r 'candidates-0ulp 0)
                   " wall_ms=" (hash-ref r 'evolve-wall-ms -1.0)
                   " winner_nw=" (and w (hash-ref w 'n-warps -1))
                   " winner_cps_us=" (and w (hash-ref w 'cps-us -1.0))
                   " winner_speedup=" (and w (hash-ref w 'speedup -1.0)) "x")
        (check (hash-ref r 'ok? #f) => #t)
        (check (hash-ref r 'egraph-fused-plan? #f) => #t)
        (check (hash-ref r 'candidates-0ulp 0) => 3)
        (check (and w (hash-ref w 'zero-ulp? #f)) => #t)))))
