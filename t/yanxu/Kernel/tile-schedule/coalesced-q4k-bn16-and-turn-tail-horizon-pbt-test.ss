;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT: High-Occupancy 16-Lane Coalesced `BN=16, BK=128` `Q4_K` Dense Verify
;;; Tiling across all 5 GPU/NPU backends & Turn-Tail `room`-Invariant
;;; Diffusion Horizon Conservation.

(import :std/test
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree c-tree->string)
        (only-in :clan/poo/object .@ .call))

(export coalesced-q4k-bn16-and-turn-tail-horizon-pbt-test)

(def (%str-contains? hay needle) => :boolean
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (fx> nl hl)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((string=? (substring hay i (fx+ i nl)) needle) #t)
          (else (lp (fx+ i 1))))))))

(def coalesced-q4k-bn16-and-turn-tail-horizon-pbt-test
  (test-suite "Coalesced Q4_K BN=16 BK=128 & Turn-Tail Horizon Conservation PBT"

    (test-case "Q4_K BK=128 linear verify tiles use BN=16 (6,336 B SRAM -> 5 TGs/core) and lower on all 5 backends"
      (let ((q4k-ops (filter (lambda (op)
                               (or (string=? (.@ op pso-name) "mg_qmm_pk_v8_f16_q4_k_bk128")
                                   (string=? (.@ op pso-name) "mg_qmm_pk_v8_f32_q4_k_bk128")))
                             +paired-k-verify-op-catalog+))
            (backends (list (cons "metal"  MetalTileLowering.)
                            (cons "cuda"   CudaTileLowering.)
                            (cons "rocm"   RocmTileLowering.)
                            (cons "vulkan" VulkanTileLowering.)
                            (cons "ascend" AscendTileLowering.))))
        (check (length q4k-ops) => 2)
        (for-each
          (lambda (op)
            (check (.@ op bn) => 16)
            (check (.@ op bk) => 128)
            (check (.@ op sram-bytes) => 6336)
            (check (fxquotient 32768 (.@ op sram-bytes)) => 5)
            (for-each
              (lambda (bp)
                (let* ((bid (car bp))
                       (L   (cdr bp))
                       (src (c-tree->string (tile-kernel-ast->c-tree bid (.call op .emit-ast L)))))
                  (check (%str-contains? src (.@ op pso-name)) => #t)
                  (check (%str-contains? src "sg_w") => #t)
                  (check (%str-contains? src "sub_r") => #t)
                  (check (%str-contains? src "q32") => #t)))
              backends))
          q4k-ops)))

    (test-case "horizon-commit-verify-cap ignores turn-tail room and prevents 8 -> 4 block-size collapse"
      (check (dec.horizon-commit-verify-cap 16 16) => 16)
      (check (dec.horizon-commit-verify-cap 8 16) => 8)
      (check (dec.horizon-commit-verify-cap 16 8) => 8)
      ;; Even at turn-tail room=1..7, commit cap stays >= 8 so dead-token-horizon-cap >= 8!
      (for-each
        (lambda (cap)
          (let ((hc (dec.horizon-commit-verify-cap cap 16)))
            (check (fx>= (dec.dead-token-horizon-cap 16 hc) 8) => #t)))
        '(8 12 16)))

    (test-case "turn-horizon-preserved-block-size recovers collapsed 4-token horizon while preserving healthy 8/16"
      (check (dflash-turn-horizon-preserved-block-size 8 16) => 8)
      (check (dflash-turn-horizon-preserved-block-size 16 16) => 16)
      (check (dflash-turn-horizon-preserved-block-size 0 16) => 16)
      (check (dflash-turn-horizon-preserved-block-size 4 16) => 8)
      (check (dflash-turn-horizon-preserved-block-size 4 8) => 8)
      (check (dflash-turn-horizon-preserved-block-size 4 4) => 4))))
