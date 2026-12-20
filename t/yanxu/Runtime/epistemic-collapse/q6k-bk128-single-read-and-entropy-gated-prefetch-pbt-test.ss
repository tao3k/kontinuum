;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT: Q6_K BK=128 Single-Read Half-Superblock MMA Tiles, GQA D=512
;;; Barrier-Dominance Exclusion, and Beyond-Bandwidth Entropy-Gated Prefetch
;;; (`Q6kBk128SingleReadAndEntropyGatedPrefetchSafety.lean`).

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy)

(export q6k-bk128-single-read-and-entropy-gated-prefetch-pbt-test)

(def (contains-str? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (> nn hn) #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def q6k-bk128-single-read-and-entropy-gated-prefetch-pbt-test
  (test-suite "Q6_K BK=128 single-read MMA, GQA D=512 vgrp exclusion, and entropy-gated prefetch"

    (test-case "NarrowVerify8Bk128W4Schedule emits 4 Q6_K BK=128 tiles cleanly across all 5 backends"
      (let* ((bk128-ops (filter (lambda (op)
                                  (and (eq? (.@ op dtype-sym) 'q6_k)
                                       (fx= (.@ op bk) 128)))
                                +paired-k-verify-op-catalog+))
             (names (map (lambda (op) (.@ op pso-name)) bk128-ops))
             (req   (kmsl-required-batch-symbols)))
        (check (length bk128-ops) => 4)
        (for-each
          (lambda (nm)
            (check (and (member nm names) #t) => #t)
            (check (and (member nm req) #t) => #t))
          '("mg_lmhead_pk_v8_f16_q6_k_bk128"
            "mg_lmhead_pk_v8_f32_q6_k_bk128"
            "mg_qmm_pk_v8_f16_q6_k_bk128"
            "mg_qmm_pk_v8_f32_q6_k_bk128"))
        ;; SRAM <= 10,560 B (3 TGs/core on 32 KiB cores)
        (for-each
          (lambda (op)
            (check (fx<= (.@ op sram-bytes) 10560) => #t)
            (check (.@ op bn) => 32)
            (check (.@ op warps) => 4))
          bk128-ops)
        ;; Verify 5-backend lowering (Metal, CUDA, ROCm, Vulkan, Ascend)
        (for-each
          (lambda (lowering)
            (let ((asts (emit-tile-op-catalog-ast bk128-ops lowering)))
              (check (length asts) => 4)
              (let ((src (apply string-append (map (lambda (a) (object->string a)) asts))))
                (for-each
                  (lambda (nm)
                    (check (contains-str? src nm) => #t))
                  names))))
          (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
                VulkanTileLowering. AscendTileLowering.))))

    (test-case "Tile dispatch solver picks silicon-winning Q6_K MMA at B=4..8 LM-head and B=2..8 linear while preserving zshift m1/m2"
      (let* ((lm1 (spec-lmhead-q6k-plan 'q6_k 1 #t 262144 2816))
             (lm2 (spec-lmhead-q6k-plan 'q6_k 2 #t 262144 2816))
             (lm4 (spec-lmhead-q6k-plan 'q6_k 4 #t 262144 2816))
             (lm8 (spec-lmhead-q6k-plan 'q6_k 8 #t 262144 2816))
             (ln1 (spec-qmm-plan 'q6_k 1 #t 12288 2816))
             (ln2 (spec-qmm-plan 'q6_k 2 #t 12288 2816))
             (ln4 (spec-qmm-plan 'q6_k 4 #t 12288 2816))
             (ln8 (spec-qmm-plan 'q6_k 8 #t 12288 2816)))
        (check (car lm1) => "mg_lmhead_zshift_q6_k_m1")
        (check (car lm2) => "mg_lmhead_zshift_q6_k_m2")
        (check (and (member (car lm4) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")) #t) => #t)
        (check (and (member (car lm8) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")) #t) => #t)
        (check (car ln1) => "mg_qmm_zshift_q6_k_m1")
        (check (and (member (car ln2) '("mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")) #t) => #t)
        (check (and (member (car ln4) '("mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")) #t) => #t)
        (check (and (member (car ln8) '("mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")) #t) => #t)))

    (test-case "GQA grouped-verify excludes all D=512 global layers and narrow B<=15 waves"
      (check (wavefront-gqa-vgrp-admissible? 8 8 512) => #f)
      (check (wavefront-gqa-vgrp-admissible? 16 8 512) => #f)
      (check (wavefront-gqa-vgrp-admissible? 8 4 256) => #f)
      (check (wavefront-gqa-vgrp-admissible? 8 2 256) => #f)
      (check (wavefront-gqa-vgrp-admissible? 12 2 256) => #f)
      (check (wavefront-gqa-vgrp-admissible? 16 4 256) => #t)
      (check (wavefront-gqa-vgrp-admissible? 16 4 128) => #t)
      (check (wavefront-gqa-vgrp-admissible? 16 2 256) => #f))

    (test-case "Entropy-gated prefetch, monotone tau(2) pre-draft cap, and bounded In-RAM eblk pause"
      (check (dflash-fused-prefetch-entropy-admissible? #f 9999) => #t)
      (check (dflash-fused-prefetch-entropy-admissible? #t 1950) => #t)
      (check (dflash-fused-prefetch-entropy-admissible? #t 1951) => #f)
      (check (dflash-fused-prefetch-entropy-admissible? #t 2400) => #f)
      ;; Monotone non-increasing tau(2) -> H_cap
      (check (dflash-shannon-predraft-h-cap-mbits 1200) => 2100)
      (check (dflash-shannon-predraft-h-cap-mbits 1350) => 2100)
      (check (dflash-shannon-predraft-h-cap-mbits 1500) => 1750)
      (check (dflash-shannon-predraft-h-cap-mbits 1650) => 1750)
      (let lp ((t 1300))
        (when (fx< t 1550)
          (let ((c0 (dflash-shannon-predraft-h-cap-mbits t))
                (c1 (dflash-shannon-predraft-h-cap-mbits (fx+ t 5))))
            (check (and (fx>= c1 1750) (fx<= c1 c0) (fx<= c0 2100)) => #t))
          (lp (fx+ t 5))))
      ;; Bounded In-RAM eblk short pause (3 consec -> 3-wave pause, never 32)
      (let-values (((c1 p1) (dflash-inram-eblk-next-state #t 0)))
        (check c1 => 1) (check p1 => 0))
      (let-values (((c2 p2) (dflash-inram-eblk-next-state #t 1)))
        (check c2 => 2) (check p2 => 0))
      (let-values (((c3 p3) (dflash-inram-eblk-next-state #t 2)))
        (check c3 => 0) (check p3 => 3))
      (let-values (((c0 p0) (dflash-inram-eblk-next-state #f 2)))
        (check c0 => 0) (check p0 => 0))
      ;; Immediate low-entropy wakeup
      (check (dflash-inram-eblk-pause-wakeup? 3 #t 900) => #t)
      (check (dflash-inram-eblk-pause-wakeup? 3 #t 901) => #f)
      (check (dflash-inram-eblk-pause-wakeup? 0 #t 400) => #f))))
