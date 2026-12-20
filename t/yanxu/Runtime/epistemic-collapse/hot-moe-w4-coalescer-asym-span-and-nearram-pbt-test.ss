;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite mirroring `HotMoeW4CoalescerAsymSpanAndNearRamSafety.lean` and
;;; `hot_moe_w4_coalescer_asym_span_and_nearram_spec.qnt`:
;;;   1. 4-Warp (128t) BM=8 BK=64 Compact-SRAM Hot-MoE AST Emission & Dispatch Guards
;;;   2. Threadgroup-Cached Coalescer (`tg_ids`/`tg_w` + `+6400B`/`+6416B` w4 indirect structs)
;;;   3. Protected-Span Thought Exit & Asymmetric Root-Exact Margin Certification
;;;   4. Tiered Near-RAM vs Deep Over-RAM Residency & Proportional Split-Ind Miss Budget

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
        :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
        :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp
        :tao3k/kontinuum/runtime/wavefront/epistemic-collapse-moe-fastpath)

(export hot-moe-w4-coalescer-asym-span-and-nearram-pbt-test)

(def (%ast-has? form target)
  (cond
    ((equal? form target) #t)
    ((pair? form) (or (%ast-has? (car form) target)
                      (%ast-has? (cdr form) target)))
    (else #f)))

(def (%find-k ast nm)
  (find (lambda (x) (and (pair? x) (pair? (cdr x)) (eq? (cadr x) nm))) ast))

(def hot-moe-w4-coalescer-asym-span-and-nearram-pbt-test
  (test-suite "Hot-MoE w4 Compact-SRAM, TG-Cached Coalescer, Asym-Span & Near-RAM Residency"

    (test-case "Section 1: 4-warp BM=8 BK=64 Hot-MoE w4 AST emission & dispatch bounds"
      (check (wavefront-coal-hot-pk-w4-admissible? 2 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-admissible? 3 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-admissible? 4 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-admissible? 8 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-admissible? 1 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-admissible? 9 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-admissible? 16 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-admissible? 4 2800 704) => #f)
      (for-each
        (lambda (L)
          (let* ((asts (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L))
                 (coal (%find-k asts 'mg_moe_ind_coalesce_b))
                 (gu4k (%find-k asts 'mg_moe_gu_ind_hot_pk_w4_f32_q4_k))
                 (gu40 (%find-k asts 'mg_moe_gu_ind_hot_pk_w4_f32_q4_0))
                 (dn50 (%find-k asts 'mg_moe_down_ind_hot_pk_w4_f32_q5_0))
                 (dn80 (%find-k asts 'mg_moe_down_ind_hot_pk_w4_f32_q8_0))
                 (dn40 (%find-k asts 'mg_moe_down_ind_hot_pk_w4_f32_q4_0)))
            (check (fx>= (length asts) 26) => #t)
            (check (and gu4k #t) => #t)
            (check (and gu40 #t) => #t)
            (check (and dn50 #t) => #t)
            (check (and dn80 #t) => #t)
            (check (and dn40 #t) => #t)
            ;; Coalescer caches top_ids/top_w into threadgroup SRAM and writes w4 indirect headers
            (check (%ast-has? coal 'tg_ids) => #t)
            (check (%ast-has? coal 'tg_w) => #t)
            (check (%ast-has? coal 1600) => #t)
            (check (%ast-has? coal 1604) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering. AscendTileLowering. VulkanTileLowering.)))

    (test-case "Section 2: stream-span-tracker-exit-thought & asymmetric protected-span margin guard"
      (let* ((t0 (make-initial-stream-span-tracker #t))
             (t1 (stream-span-tracker-exit-thought t0)))
        (check (stream-span-tracker-protected? t0 #t #t) => #t)
        (check (stream-span-tracker-protected? t1 #t #t) => #f)
        ;; Orthogonal code-fence flag preserved when exiting thought
        (let* ((tc (stream-span-tracker-advance t0 "```python\n"))
               (te (stream-span-tracker-exit-thought tc)))
          (check (stream-span-tracker-in-thought? te) => #f)
          (check (stream-span-tracker-in-code-fence? te) => #t)
          (check (stream-span-tracker-protected? te #t #t) => #t)))
      ;; Moderate margin [250..999] inside asym protected span stays ArgmaxInvariant (no ZeroUlp cliff!)
      (for-each
        (lambda (mrg)
          (let-values (((g e d) (asymmetric-stream-next-cert-state #t 0 0 2 0 #t #t 1200 mrg)))
            (check g => +stream-cert-rank-argmax+)
            (check e => +stream-cert-rank-argmax+)
            (check d => 0)))
        '(250 400 750 999))
      ;; Extreme near-tie (< 250), high entropy (> 3500), or stale sensor snaps 0-wave to ZeroUlpExact (2)
      (let-values (((g1 e1 _d1) (asymmetric-stream-next-cert-state #t 1 0 2 0 #t #t 1200 249)))
        (check e1 => +stream-cert-rank-zero-ulp+))
      (let-values (((g2 e2 _d2) (asymmetric-stream-next-cert-state #t 1 0 2 0 #t #t 3600 2500)))
        (check e2 => +stream-cert-rank-zero-ulp+))
      (let-values (((g3 e3 _d3) (asymmetric-stream-next-cert-state #t 1 0 2 0 #t #f 500 2500)))
        (check e3 => +stream-cert-rank-zero-ulp+))
      ;; Non-asymmetric mode preserves strict 0-wave protected-span snap to ZeroUlpExact
      (let-values (((g4 e4 _d4) (asymmetric-stream-next-cert-state #f 0 0 2 0 #t #t 500 2500)))
        (check e4 => +stream-cert-rank-zero-ulp+)))

    (test-case "Section 3: tiered Near-RAM vs Deep Over-RAM residency & proportional Split-Ind misses"
      (let ((ram-32g 32768)
            (b-16g (* 16384 1048576))
            (b-22g (* 22686 1048576))
            (b-34g (* 34816 1048576)))
        ;; Monotone tiered mmap reserve: <=50% -> 0, 50%..95% -> 768, >=95% -> 3584
        (check (slab-tiered-over-ram-mmap-reserve-mib b-16g ram-32g 768 3584) => 0)
        (check (slab-tiered-over-ram-mmap-reserve-mib b-22g ram-32g 768 3584) => 768)
        (check (slab-tiered-over-ram-mmap-reserve-mib b-34g ram-32g 768 3584) => 3584)
        ;; Tiered cap clamp: Near-RAM (69%) allows up to 72% (184/256), Deep Over-RAM (>=95%) stays 50% (128/256)
        (check (slab-tiered-over-ram-cap-clamp 220 256 8 b-16g ram-32g 55 72 50) => 220)
        (check (slab-tiered-over-ram-cap-clamp 220 256 8 b-22g ram-32g 55 72 50) => 184)
        (check (slab-tiered-over-ram-cap-clamp 150 256 8 b-22g ram-32g 55 72 50) => 150)
        (check (slab-tiered-over-ram-cap-clamp 220 256 8 b-34g ram-32g 55 72 50) => 128)
        ;; Proportional Split-Ind misses: 40L -> 10, 64L -> 12, 8L -> 6
        (check (slab-split-ind-proportional-max-misses 40 4 6) => 10)
        (check (slab-split-ind-proportional-max-misses 64 4 6) => 12)
        (check (slab-split-ind-proportional-max-misses 8 4 6) => 6)
        (check (slab-split-ind-proportional-max-misses 4 4 6) => 4)
        ;; Default JSON spec validates cleanly with near-ram-max-cap-pct = 72 and large-model-mmap-reserve-mib = 768
        (check (:- (.@ EpistemicCollapseThinkOoppSpec. near-ram-max-cap-pct) :fixnum) => 72)
        (check (:- (.@ EpistemicCollapseThinkOoppSpec. large-model-mmap-reserve-mib) :fixnum) => 768)
        (check (ect-moe-split-ind-max-layer-misses 40 4) => 10)))))
