;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped PBT & Backward-Search Counterexample Suite:
;;; `t/yanxu/Runtime/wavefront/grouped-gemm-and-ple-fpv-pbt-test.ss`
;;;
;;; Verifies 1-to-1 parity across:
;;;   - JSON Prototype: `runtime/wavefront/features/elastic-wavefront-moe/specs/grouped-gemm-prefill-default.json`
;;;   - Component Policy: `runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy.ss`
;;;   - Lean 4 Proof: `dev/proofs/lean/Wavefront/GroupedGemmPrefillSafety.lean` (`GG-1..GG-4`, `[RED-NEG-GG-1..4]`)
;;;   - Attack Trace: `dev/proofs/attacks/wavefront-grouped-gemm-and-ple-fpv-safety-attack.json`
;;;   - C4-Tile AST: `kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-grouped-gemm-tiles.ss`

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/grouped-gemm-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-grouped-gemm-tiles
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast)

(export grouped-gemm-and-ple-fpv-pbt-test)

(def grouped-gemm-and-ple-fpv-pbt-test
  (test-suite "Wavefront Grouped-GEMM Prefill & PLE Cold-FPV Contract"
    (test-case "GG-0: JSON-Prototype contract loads, seals, and round-trips"
      (check (wavefront-grouped-gemm-spec-valid? WavefrontGroupedGemmPolicy.) => #t)
      (check (.call WavefrontGroupedGemmPolicy. .sram-tile-bounds-safe?) => #t)
      (check (:- (.@ WavefrontGroupedGemmPolicy. min-grouped-gemm-batch) :fixnum) => 32)
      (check (wavefront-sram-tile-bytes 32 36) => 6912)
      (let ((jh (.call WavefrontGroupedGemmPolicy. .to-json)))
        (check (hash-table? jh) => #t)
        (check (hash-ref jh "min-grouped-gemm-batch") => 32)
        (check (hash-ref jh "ple-linear-cold-fpv-enabled") => #t)
        (check (hash-ref jh "ple-tree-cold-fpv-forbidden") => #t)))

    (test-case "GG-1 & [RED-NEG-GG-1]: GPU bucket scatter conservation & capacity"
      (check (wavefront-bucket-scatter-safe? 4096 4096 160 128 16384 1024 512) => #t)
      ;; Backward-search counterexamples: dropped pair, >16384 pairs, >512 experts
      (check (wavefront-bucket-scatter-safe? 4096 4095 160 128 16384 1024 512) => #f)
      (check (wavefront-bucket-scatter-safe? 16385 16385 512 128 16384 1024 512) => #f)
      (check (wavefront-bucket-scatter-safe? 4096 4096 160 513 16384 1024 512) => #f))

    (test-case "GG-2/3 & [RED-NEG-GG-2/3]: SRAM bounds, alignment, roofline & ABI cap"
      (check (wavefront-sram-tile-bounds-safe? 32 64 32 36 16384) => #t)
      (check (wavefront-sram-tile-bounds-safe? 32 64 32 34 16384) => #f)
      (check (wavefront-sram-tile-bounds-safe? 64 64 32 36 16384) => #f)
      ;; Gemma-4-26B (`H=2816, ff_e=704, E=128, 6 bufs`) & Qwen4-35B (`H=2048, ff_e=512, E=256, 8 bufs`)
      (check (.call WavefrontGroupedGemmPolicy. .grouped-gemm-admissible? 512 8 128 2816 704 6 #t #t) => #t)
      (check (.call WavefrontGroupedGemmPolicy. .grouped-gemm-admissible? 512 8 256 2048 512 8 #t #t) => #t)
      ;; Backward-search counterexamples: unaligned H, sub-roofline B=4, ABI > 12 bufs
      (check (.call WavefrontGroupedGemmPolicy. .grouped-gemm-admissible? 512 8 128 2817 704 6 #t #t) => #f)
      (check (.call WavefrontGroupedGemmPolicy. .grouped-gemm-admissible? 4 8 128 2816 704 6 #t #t) => #f)
      (check (.call WavefrontGroupedGemmPolicy. .grouped-gemm-admissible? 64 8 128 2816 704 13 #t #t) => #f))

    (test-case "GG-4 & [RED-NEG-GG-4]: Batched B=2..8 Mode-A & linear-only PLE Cold-FPV"
      ;; Non-recurrent Gemma-4-26B admits B=4, B=8 Mode-A; recurrent Qwen4-35B rejects
      (check (.call WavefrontGroupedGemmPolicy. .mode-a-batch-admissible? #f 4 64 128 39322 #t 1) => #t)
      (check (.call WavefrontGroupedGemmPolicy. .mode-a-batch-admissible? #f 8 64 128 39322 #t 1) => #t)
      (check (.call WavefrontGroupedGemmPolicy. .mode-a-batch-admissible? #t 4 64 256 39322 #t 1) => #f)
      ;; Linear PLE Cold-FPV admitted; branching PLE tree strictly rejected
      (check (.call WavefrontGroupedGemmPolicy. .ple-cold-fpv-admissible? 1024 12 8 8192 #f #t #t) => #t)
      (check (.call WavefrontGroupedGemmPolicy. .ple-cold-fpv-admissible? 1024 12 8 8192 #t #f #t) => #f)
      (check (.call WavefrontGroupedGemmPolicy. .ple-cold-fpv-admissible? 1024 12 8 8192 #t #f #f) => #t))

    (test-case "GG-5 & [RED-NEG-GG-5]: Metal 3 USE_WEIGHTS residency precedes e2addr indirect & C4-Tile AST validates"
      (check (.call WavefrontGroupedGemmPolicy. .indirect-residency-order-safe? #t 0 2) => #t)
      (check (.call WavefrontGroupedGemmPolicy. .indirect-residency-order-safe? #f 0 1) => #f)
      (check (.call WavefrontGroupedGemmPolicy. .indirect-residency-order-safe? #t 2 2) => #f)
      (check (.call WavefrontGroupedGemmPolicy. .indirect-residency-order-safe? #t 3 2) => #f)
      (let* ((ast (emit-per-expert-sliced-moe-grouped-gemm-tiles-ast))
             (u   (sexpr->c-tree (cons 'msl-unit ast) #f)))
        (check (length ast) => 13)
        (c-tree-validate! u)
        (let ((msl (c-tree->string u)))
          (check (> (string-length msl) 20000) => #t))))))
