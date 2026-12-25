;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for:
;;;   1. 4-Warp 1-Expert-Per-Thread Coalescer AST emission + argmax & prefix-sum laws
;;;   2. 8-Warp (`256t`) `BN=32, BK=128` Hot-MoE `Q4_K` Gate+Up admissibility & AST emission
;;;   3. 8-Warp (`256t`) `BN=32, BK=128` Shared-Expert `Fp32ZeroUlp` `Q4_K` SwiGLU tile
;;;      catalog registration, resource audit (`<= 32768 B` SRAM), & Pareto solver selection
;;;   4. O(1) Bijective `ind-cache` `stage-slot = 0 -> 1` handle-rebind clone predicate &
;;;      raw 256B POD tape rebind preservation

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-coalesced-ind-cold-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-coalesced-ind-hot-pk-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects)

(export fast-coalescer-wide-bk128-and-ind-cache-clone-pbt-test)

(def fast-coalescer-wide-bk128-and-ind-cache-clone-pbt-test
  (test-suite "Fast Coalescer, Wide BK=128 Hot-MoE & GLU, and O(1) ind-cache Clone PBT"

    (test-case "1. 4-warp 1-expert-per-thread coalescer & 8-warp Hot-MoE GU emit valid MSL & register in KMSL"
      (let* ((L   MetalTileLowering.)
             (c-ast (%emit-moe-ind-coalesce-b L))
             (h-ast (%emit-moe-gu-ind-hot-pk-w8-bk128-bn32-f32 L))
             (msl (emit-msl-sexpr (list 'msl-unit '(include <metal_stdlib>) '(using metal) c-ast h-ast))))
        (check (string? msl) => #t)
        (check (> (string-length msl) 4000) => #t)
        (check (and (string-contains msl "mg_moe_ind_coalesce_b") #t) => #t)
        (check (and (string-contains msl "tg_ew") #t) => #t)
        (check (and (string-contains msl "tg_wsum_c") #t) => #t)
        (check (and (string-contains msl "mg_moe_gu_ind_hot_pk_w8_bk128_bn32_f32_q4_k") #t) => #t)
        (check (and (member "mg_moe_gu_ind_hot_pk_w8_bk128_bn32_f32_q4_k" (kmsl-required-batch-symbols)) #t) => #t)
        (check (and (member "mg_glu_pk_v8_f32_q4_k_bk128_bn32" (kmsl-required-batch-symbols)) #t) => #t)))

    (test-case "2. Hot-MoE 8-warp BN=32 BK=128 admissibility matches Lean 4 bounds"
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 3 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 8 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 4 2048 640) => #t)
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 2 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 9 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 8 2816 720) => #f)
      (check (wavefront-coal-hot-pk-w8-bk128-bn32-admissible? 8 2688 704) => #f))

    (test-case "3. Shared-Expert GLU 8-warp BN=32 BK=128 Fp32ZeroUlp catalog, SRAM <= 32KB, & Pareto selection"
      (let* ((op (find (lambda (o) (string=? (.@ o pso-name) "mg_glu_pk_v8_f32_q4_k_bk128_bn32"))
                       +paired-k-verify-op-catalog+)))
        (check (and op #t) => #t)
        (check (.@ op bm) => 8)
        (check (.@ op bn) => 32)
        (check (.@ op bk) => 128)
        (check (.@ op warps) => 8)
        (check (.@ op tg-threads) => 256)
        (check (.@ op sram-bytes) => 19008)
        (check (<= (.@ op sram-bytes) 32768) => #t)
        (let* ((mach (active-machine-profile))
               (prof (.@ mach hardware))
               (sol  (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 8 2112 2816 #t #f)))
          (check (and sol #t) => #t)
          (check (tile-dispatch-plan-pso-name sol) => "mg_glu_pk_v8_f32_q4_k_bk128_bn32")
          (check (tile-dispatch-plan-rows-per-tg sol) => 32)
          (check (tile-dispatch-plan-tg-threads sol) => 256))))

    (test-case "4. O(1) ind-cache stage-slot clone predicate & raw 256B POD handle rebinding"
      ;; Admissible dyadic prefill keys (`lm? = #f` for B in {1,2,4,8,16}; `lm? = #t` for B in {1,2,4,8})
      (for-each
        (lambda (bw)
          (check (inram-ind-cache-stage-slot-clone-key-admissible? bw #f #f #t 65536 -1 10 20 10 20) => #t))
        '(1 2 4 8 16))
      (for-each
        (lambda (bw)
          (check (inram-ind-cache-stage-slot-clone-key-admissible? bw #t #f #t 65536 -1 10 20 10 20) => #t))
        '(1 2 4 8))
      ;; Fail-closed exclusions: B=16 lm=#t, shortlist sl-buf>=0, speculative fl<65536, compacted, non-linear, wrong slot
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 16 #t #f #t 65536 -1 10 20 10 20) => #f)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 8  #t #f #t 65536 5  10 20 10 20) => #f)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 8  #t #f #t 39322 -1 10 20 10 20) => #f)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 8  #f #t #t 65536 -1 10 20 10 20) => #f)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 8  #f #f #f 65536 -1 10 20 10 20) => #f)
      (check (inram-ind-cache-stage-slot-clone-key-admissible? 8  #f #f #t 65536 -1 11 20 10 20) => #f)
      ;; Bijective raw tape handle rebind: preserves source tape, rebinds tok0/plan0/oopp0, leaves other handles untouched
      (let ((src (make-u8vector 512 0)))
        ;; Record 0: normal tg dispatch with handles (10, 20, 99)
        (pack-gpu-dispatch-256b! src 0 0 7 4 1 1 128 1 1 '((0 10) (1 20) (2 99)) '())
        ;; Record 1: indirect dispatch (kind=2) with indir-buf=30 and buf handles (30, 88)
        (pack-gpu-dispatch-256b! src 1 2 9 0 0 0 256 1 1 '((0 30) (1 88)) '() 30 48)
        (let ((dst (clone-raw-tape-u8-rebind-handles src 2 '((10 . 110) (20 . 120) (30 . 130)))))
          ;; Source stays immutable
          (check (u8-ref-u32-le src 44) => 10)
          (check (u8-ref-u32-le src 48) => 20)
          (check (u8-ref-u32-le src (+ 256 32)) => 30)
          ;; Destination rebinds exactly slot0 -> slot1 and preserves non-slot handles
          (check (u8-ref-u32-le dst 44) => 110)
          (check (u8-ref-u32-le dst 48) => 120)
          (check (u8-ref-u32-le dst 52) => 99)
          (check (u8-ref-u32-le dst (+ 256 32)) => 130)
          (check (u8-ref-u32-le dst (+ 256 44)) => 130)
          (check (u8-ref-u32-le dst (+ 256 48)) => 88))))))
