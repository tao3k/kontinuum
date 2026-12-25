;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Verification for Zero-SRAM, Zero-Barrier 32-Lane Register-Hoisted
;;; `B = 2..8` Hot-MoE Kernels (`HotMoeZeroSramRegisterHoistLaw.lean`,
;;; `hot_moe_zero_sram_register_hoist_spec.qnt`).

(import :std/test
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree c-tree->string)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-coalesced-ind-cold-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-coalesced-ind-hot-pk-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy)

(export hot-moe-zero-sram-register-hoist-pbt-test)

(def (render-kernel bid ast)
  (c-tree->string (tile-kernel-ast->c-tree bid ast)))

(def (string-contains hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nlen) hlen) #f)
            ((string=? (substring hay i (fx+ i nlen)) needle) i)
            (else (lp (fx+ i 1)))))))

(def hot-moe-zero-sram-register-hoist-pbt-test
  (test-suite "Hot-MoE Zero-SRAM 32-Lane Register-Hoisted Kernels PBT"
    (test-case "5-backend lowering emits zero-SRAM zero-barrier hot-reg GU & DN kernels"
      (for-each
        (lambda (entry)
          (let* ((bid (car entry))
                 (L   (cdr entry))
                 (gu-src (render-kernel bid (%emit-moe-gu-ind-hot-reg-q4-k L)))
                 (dn-src (render-kernel bid (%emit-moe-dn-ind-hot-reg-q8-0 L)))
                 (co-src (render-kernel bid (%emit-moe-ind-coalesce-b L))))
            (check (string-contains gu-src "mg_moe_gu_ind_hot_reg_q4_k") ? values)
            (check (string-contains dn-src "mg_moe_down_ind_hot_reg_q8_0") ? values)
            ;; Strictly zero threadgroup/shared SRAM and zero barriers in both hot-reg kernels!
            (check (string-contains gu-src "threadgroup ") => #f)
            (check (string-contains gu-src "__shared__") => #f)
            (check (string-contains gu-src "threadgroup_barrier") => #f)
            (check (string-contains gu-src "__syncthreads") => #f)
            (check (string-contains dn-src "threadgroup ") => #f)
            (check (string-contains dn-src "__shared__") => #f)
            (check (string-contains dn-src "threadgroup_barrier") => #f)
            (check (string-contains dn-src "__syncthreads") => #f)
            ;; Metal Q8_0 hot-reg must use alignment-safe packed_char4!
            (when (string=? bid "metal")
              (check (string-contains dn-src "packed_char4") ? values))
            ;; Coalescer emits disjoint indirect slots 1608..1610 (+6432B) and 1612..1614 (+6448B)
            (check (string-contains co-src "1608") ? values)
            (check (string-contains co-src "1612") ? values)))
        (list (cons "metal"  MetalTileLowering.)
              (cons "cuda"   CudaTileLowering.)
              (cons "rocm"   RocmTileLowering.)
              (cons "vulkan" VulkanTileLowering.)
              (cons "ascend" AscendTileLowering.))))

    (test-case "Exhaustive admissibility predicates match Lean 4 theorem across B, H, ff_e"
      (for-each
        (lambda (B)
          (for-each
            (lambda (H)
              (for-each
                (lambda (ffe)
                  (let ((want-gu (and (fx>= B 2) (fx<= B 8) (fx> H 0) (fx= (fxmodulo H 256) 0) (fx> ffe 0)))
                        (want-dn (and (fx>= B 2) (fx<= B 8) (fx> H 0) (fx> ffe 0) (fx= (fxmodulo ffe 32) 0))))
                    (check (wavefront-coal-hot-reg-gu-q4k-admissible? B H ffe) => want-gu)
                    (check (wavefront-coal-hot-reg-dn-q8-admissible? B H ffe) => want-dn)))
                '(0 16 32 64 704 720)))
            '(0 64 256 2816 2880)))
        '(0 1 2 3 4 5 6 7 8 9 12 16)))

    (test-case "Canonical GPU pipeline catalog includes both hot-reg kernels"
      (let ((names (kmsl-required-batch-symbols)))
        (check (member "mg_moe_gu_ind_hot_reg_q4_k" names) ? values)
        (check (member "mg_moe_down_ind_hot_reg_q8_0" names) ? values)))

    (test-case "4-lane uint4 vectorized BK=128 Q4_K lowers cleanly and admits B=3..8"
      (let ((src (render-kernel "metal" (%emit-moe-gu-ind-hot-pk-w4-bk128-f32 MetalTileLowering.))))
        (check (string-contains src "mg_moe_gu_ind_hot_pk_w4_bk128_f32_q4_k") ? values)
        (check (string-contains src "uint4 qv") ? values)
        (check (string-contains src "ds2") => #f))
      (for-each
        (lambda (B)
          (check (wavefront-coal-hot-pk-w4-bk128-admissible? B 2816 704)
                 => (and (fx>= B 3) (fx<= B 8))))
        '(0 1 2 3 4 5 6 7 8 9 12 16)))))
