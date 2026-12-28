;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Phase 2 (`Tier2DirectSplitIndAndBatch1CbLaw.lean`):
;;;   - P2-1: Unified Tier-1 ∪ Tier-2 ring direct addressing exports & API
;;;   - P2-2: Miss-flag-gated B <= 64 recurrent 1-CB admission & AST emission
;;;   - P2-3: Generalized meta_pack root_b bijection & prefill spine protection

(import :std/test
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-wy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
        :tao3k/kontinuum/runtime/wavefront/pre-wired-split-moe-ops
        :tao3k/kontinuum/runtime/wavefront/wavefront-residency-algebra
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/models/mtl-graph/compiler-hc-mtp
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-overram-safe-hcap-mib
                 slab-direct-nocache-session-credit-mib
                 slab-direct-nocache-overlay-credit-mib
                 slab-mid-decode-evict-defer-to-quiescent?
                 slab-mid-decode-free-fill-admissible?
                 slab-free-fill-route-admissible?))

(export tier2-direct-split-ind-and-batch-1cb-pbt-test)

(def tier2-direct-split-ind-and-batch-1cb-pbt-test
  (test-suite "Phase 2: Tier-2 Direct Split-Ind 1-CB & Gated Batch-64 Recurrent 1-CB"

    (test-case "P2-2: Batch-64 admission gate honors max-ind-b <= 64 and gated-batch-rec-ready?"
      ;; Standard batch admission scales to B <= 64 when max-ind-b = 64, fail-closed on B > 64 or B > max-ind-b
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 40 64 100 256 39322 0 28 75) => #t)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 64 64 100 256 39322 0 28 75) => #t)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 65 64 100 256 39322 0 28 75) => #f)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 9 8 100 256 39322 0 28 75) => #f)
      ;; Over-RAM checkpointed Mode-B: B > 1 with gdn-ro = 0 REQUIRES gated-batch-rec-ready? = #t
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 40 64 0 100 256 8 100 0 28 50 #f) => #f)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 40 64 0 100 256 8 100 0 28 50 #t) => #t)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 64 64 0 100 256 8 100 0 28 50 #t) => #t)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 65 64 0 100 256 8 100 0 28 50 #t) => #f)
      ;; Read-only GDN (gdn-ro = 1) admitted up to 64 without mutating gated-batch kernel
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 40 64 1 100 256 8 100 0 28 50 #f) => #t))

    (test-case "P2-3: split-ind-root-row & meta_pack bitfield bijection"
      ;; B = 1 and read-only speculative decode (gdn-ro > 0) always pin root_b = 0
      (check (split-ind-root-row 1 0 0) => 0)
      (check (split-ind-root-row 8 1 0) => 0)
      ;; Causal forward/prefix waves (gdn-ro = 0, B >= 2) protect tail spine row B - 1
      (check (split-ind-root-row 2 0 0) => 1)
      (check (split-ind-root-row 5 0 64) => 4)
      (check (split-ind-root-row 40 0 64) => 39)
      (check (split-ind-root-row 40 0 0) => 39)
      (check (split-ind-root-row 64 0 0) => 63)
      ;; Exhaustive bitfield bijection across strata
      (for-each
        (lambda (li)
          (for-each
            (lambda (kmin)
              (for-each
                (lambda (rb)
                  (for-each
                    (lambda (act)
                      (let ((mp (fxior (fxarithmetic-shift-left li 16)
                                       (fxior (fxarithmetic-shift-left (fxand kmin 255) 8)
                                              (fxior (fxarithmetic-shift-left (fxand rb 63) 2)
                                                     (fxand act 3))))))
                        (check (fxand mp 3) => act)
                        (check (fxand (fxarithmetic-shift-right mp 2) 63) => rb)
                        (check (fxand (fxarithmetic-shift-right mp 8) 255) => kmin)
                        (check (fxarithmetic-shift-right mp 16) => li)))
                    '(0 1 2 3)))
                '(0 1 7 39 63)))
            '(1 2 3 8)))
        '(0 19 39 63)))

    (test-case "P2-2/P2-3: Metal AST emits gated batch GDN kernels & generalized root_b split-ind"
      (let* ((wy-ast (emit-hc-ssm-gdn-wy-ast))
             (names  (map cadr wy-ast))
             (sp-ast (emit-per-expert-sliced-moe-split-ind-tiles-ast)))
        (check (and (memq 'mg_gdn_recurrence_b names) #t) => #t)
        (check (and (memq 'mg_gdn_recurrence_b_gated names) #t) => #t)
        (check (and (memq 'mg_gdn_recurrence_c16_b names) #t) => #t)
        (check (and (memq 'mg_gdn_recurrence_c16_b_gated names) #t) => #t)
        (check (and (member "mg_gdn_recurrence_b_gated" (kmsl-required-batch-symbols)) #t) => #t)
        (check (and (member "mg_gdn_recurrence_c16_b_gated" (kmsl-required-batch-symbols)) #t) => #t)
        (check (and (member "mg_moe_coalesce_res_1cb" (kmsl-required-batch-symbols)) #t) => #t)
        (check (and (member "mg_moe_reduce_k_renorm_f32" (kmsl-required-batch-symbols)) #t) => #t)
        (check (pair? sp-ast) => #t)))

    (test-case "P2-1: Tier-2 direct Split-Ind attachment & S4 unbind/bind fail closed on #f"
      (check (expert-slab-split-ind-attach-t2-ring! #f #f 16 0 1 2 1024 1024 1024) => #f)
      (check (pre-wired-split-attach-t2-ring! #f #f #f) => #f)
      (expert-slab-split-ind-t2-unbind-slot! #f #f #f 0)
      (expert-slab-split-ind-t2-bind-slot! #f #f #f 0 0 0)
      (check #t => #t))

    (test-case "P2-5 & P2-7: Gated narrow-b / iq4xs symbols & spec-row zero-cold pruning"
      (check (and (member "mg_gdn_recurrence_narrow_b_gated" (kmsl-required-batch-symbols)) #t) => #t)
      (check (and (member "mg_moe_dn_camx_wave_iq4xs" (kmsl-required-batch-symbols)) #t) => #t)
      (check (and (member "mg_moe_coalesce_res_1cb" (kmsl-required-batch-symbols)) #t) => #t)
      (check (and (member "mg_moe_reduce_k_renorm_f32" (kmsl-required-batch-symbols)) #t) => #t)
      ;; Speculative row with >= 1 resident expert drops all cold experts (0 cold DMA) and preserves weight mass
      (let ((e2s (s32vector 0 -1 1 -1 -1 -1 -1 -1)))
        (let-values (((ke kw zw cd ren?) (ect-moe-spec-row-resident-prune '(0 1 2 3) '(0.2 0.5 0.1 0.2) e2s)))
          (check ke => '(0 2))
          (check cd => 2)
          (check ren? => #t)
          (check (< (abs (- (+ (car kw) (cadr kw)) 1.0)) 1e-5) => #t))
        ;; Speculative row with 0 resident experts falls back to Top-1 (non-degenerate)
        (let-values (((ke kw zw cd ren?) (ect-moe-spec-row-resident-prune '(1 3 4) '(0.2 0.5 0.3) e2s)))
          (check ke => '(3))
          (check cd => 2)
          (check (< (abs (- (car kw) 1.0)) 1e-5) => #t))))

    (test-case "SMH-2g Mid-Decode Tier-2 Bypass, OR-CBF-2 45% hcap, OR-CBF-3 Self-RSS Credit & OR-L2-2 Tier-2 Expansion"
      ;; SMH-2g: Active decode with GPU-direct Tier-2 defers Tier-1 evictions to quiescent promoter
      (check (slab-mid-decode-evict-defer-to-quiescent? #t #f) => #t)
      (check (slab-mid-decode-evict-defer-to-quiescent? #t #t) => #f)
      (check (slab-mid-decode-evict-defer-to-quiescent? #f #f) => #f)
      (check (slab-mid-decode-evict-defer-to-quiescent? #f #t) => #f)
      (check (pre-wired-split-t2-direct-ready? #f) => #f)
      ;; OR-CBF-2: Over-RAM safe hcap ceiling preserves 55% non-slab wired headroom while leaving In-RAM untouched
      (check (slab-overram-safe-hcap-mib 21300 #t) => 9585)
      (check (slab-overram-safe-hcap-mib 21300 #f) => 21300)
      (check (slab-overram-safe-hcap-mib 10650 #t) => 4792)
      (check (slab-overram-safe-hcap-mib 0 #t) => 0)
      ;; OR-CBF-3: Bounded self-RSS session credit fails closed on pressure, swap, or non-direct mode
      (check (slab-direct-nocache-session-credit-mib 3253 5589 0 0 #t) => 4789)
      (check (slab-direct-nocache-session-credit-mib 3253 4000 0 0 #t) => 4000)
      (check (slab-direct-nocache-session-credit-mib 3253 5589 1 0 #t) => 3253)
      (check (slab-direct-nocache-session-credit-mib 3253 5589 0 1 #t) => 3253)
      (check (slab-direct-nocache-session-credit-mib 3253 5589 0 0 #f) => 3253)
      ;; OR-L2-2 + SMH-5a: Generous Over-RAM (`slack >= 6500` AND `est-cap >= 50% E`) expands
      ;; Tier-2 ring to `480` slots; tight `< 50%` Over-RAM (32 GiB Qwen4-35B-A3B `81..89 / 256`)
      ;; preserves `320` Tier-2 slots so permanent per-layer Tier-1 Zipf-head slots are never stolen.
      (check (pre-wired-select-overram-l2-stage-cap 3150 13000 40 128 256 8 1856000 2250000 min-sc: 48) => 480)
      (check (pre-wired-select-overram-l2-stage-cap 3150 10224 40 89 256 8 1856000 2250000 min-sc: 48) => 320)
      (check (pre-wired-select-overram-l2-stage-cap 3070 9585 40 81 256 8 1856000 2250000 min-sc: 48) => 320)
      (check (pre-wired-select-overram-l2-stage-cap 3150 9225 40 84 256 8 1856000 2250000 min-sc: 48) => 320))

    (test-case "SMH-3a: Multi-bonus batched MTP KV closure preserves base-pos + 1 == main-pos"
      ;; SMH-3a: linear spine-tail acceptance (`n-acc >= dr + 2`) syncs all `n-acc - dr` remaining entries
      (for-each
        (lambda (dr)
          (do ((na 1 (+ na 1))) ((> na 6))
            (let* ((bp0   100)
                   (main1 (+ (+ bp0 1) na))
                   (keep  (min na dr))
                   (bonus (mtp-advance-bonus-count na dr (- na 1)))
                   (bp1   (+ bp0 keep bonus)))
              (check (+ bp1 1) => main1))))
        '(1 2 3))
      ;; B=1 (`dr = 0`) never triggers bonus sync; non-compact multi-token rejects unsafe linear copy
      (check (mtp-advance-bonus-count 2 0 1) => 0)
      (check (mtp-advance-bonus-count 4 2 5) => 0)
      (check (mtp-advance-bonus-count 3 2 5) => 1))

    (test-case "SMH-4a: Zero-CB cooldown hidden-state stash & batched canary catchup"
      ;; Contiguous 16-wave cooldown starting from bp=3863, mp=3864 restores exact alignment
      (let ((bp 3863) (cd-start -1) (cd-len 0))
        (do ((k 0 (+ k 1))) ((>= k 16))
          (let* ((mp (+ bp 1 k))
                 (nl (mtp-cooldown-stash-next-len bp mp cd-start cd-len +mtp-cooldown-stash-cap+)))
            (check nl => (+ k 1))
            (when (= k 0) (set! cd-start bp))
            (set! cd-len nl)))
        (check cd-len => 16)
        (check (mtp-cooldown-catchup-admissible? bp (+ bp 1 16) cd-start cd-len 8192) => #t)
        (check (+ (+ bp cd-len) 1) => (+ bp 1 16))
        ;; Non-contiguous gap or overflow fails closed
        (check (mtp-cooldown-stash-next-len bp (+ bp 5) -1 0 128) => 0)
        (check (mtp-cooldown-stash-next-len bp (+ bp 1 128) bp 128 128) => 0)
        (check (mtp-cooldown-catchup-admissible? bp (+ bp 1 16) (+ bp 1) 16 8192) => #f)
        (check (mtp-cooldown-catchup-admissible? bp (+ bp 1 16) bp 16 (+ bp 1 16)) => #f)
        ;; SMH-4a-fix: Final cooldown wave (`skip-rem: 1 -> 0` with `cd-len = 15`) appends
        ;; instead of wiping the pending stash; aligned non-cooldown syncs; gaps fail closed.
        (check (mtp-sync-b1-pre-action bp (+ bp 1 15) 0 bp 15 128) => 'append-stash)
        (check (mtp-sync-b1-pre-action bp (+ bp 1) 0 -1 0 128) => 'sync-aligned)
        (check (mtp-sync-b1-pre-action bp (+ bp 1 15) 1 bp 15 128) => 'clear-desync)
        (check (mtp-sync-b1-pre-action bp (+ bp 1 20) 0 bp 15 128) => 'clear-desync)))

    (test-case "SMH-5b: Short-prompt 1-CB GG admits pos0=0 B<64 & shortlists, excludes multi-chunk B=64/pos0>0"
      ;; Warmed single-wave short prompt (pos0=0, B<64) and shortlist hops (sl>0, any pos0) remain admitted
      (check (split-ind-short-prompt-gg-admissible? 38 0 76 60 45430 #t #t 0) => #t)
      (check (split-ind-short-prompt-gg-admissible? 40 128 76 60 45430 #t #t 64) => #t)
      ;; Pressure-throttled multi-chunk 4K prefill (B=64 or pos0>0, sl=0) stays on compaction
      (check (split-ind-short-prompt-gg-admissible? 64 0 76 60 45430 #t #t 0) => #f)
      (check (split-ind-short-prompt-gg-admissible? 32 64 76 60 45430 #t #t 0) => #f)
      ;; Cold pool or exact cert still fails closed
      (check (split-ind-short-prompt-gg-admissible? 38 0 76 20 45430 #t #t 0) => #f)
      (check (split-ind-short-prompt-gg-admissible? 38 0 76 60 65536 #t #t 0) => #f))

    (test-case "SMH-6a/6c: Bounded calm-compressor overlay credit and persistence-gated free-slot fill"
      ;; SMH-6a: Calm compressor/swap admits <= 512 MiB overlay credit; hot compressor/swap or pressure fails closed to 0
      (check (slab-direct-nocache-overlay-credit-mib 1330 2000 1000 32768 0 0 #t) => 512)
      (check (slab-direct-nocache-overlay-credit-mib 300 2000 1000 32768 0 0 #t) => 300)
      (check (slab-direct-nocache-overlay-credit-mib 1330 4500 1000 32768 0 0 #t) => 0)
      (check (slab-direct-nocache-overlay-credit-mib 1330 2000 8126 32768 0 0 #t) => 0)
      (check (slab-direct-nocache-overlay-credit-mib 1330 2000 1000 32768 1 0 #t) => 0)
      (check (slab-direct-nocache-session-credit-mib 4284 (max 4448 (+ 4284 512)) 0 0 #t) => 4796)
      ;; SMH-6c + SMH-10b: Warm Tier-1 + T2-direct blocks 1-shot outlier pollution (wtc=1), admits recurring (wtc>=2)
      (check (slab-mid-decode-free-fill-admissible? #t #f 50 81 1) => #f)
      (check (slab-mid-decode-free-fill-admissible? #t #f 50 81 2) => #t)
      (check (slab-mid-decode-free-fill-admissible? #t #f 22 81 1) => #t)
      (check (slab-mid-decode-free-fill-admissible? #f #f 50 81 1) => #t)
      (check (slab-mid-decode-free-fill-admissible? #t #t 50 81 1) => #t)
      (check (slab-free-fill-route-admissible? #f #t 1 60 81 4 0 4 1) => #f)
      (check (slab-free-fill-route-admissible? #f #t 1 60 81 4 0 4 2) => #t)
      (check (slab-free-fill-route-admissible? #t #t 2 60 81 4 0 16 1) => #t)
      (check (slab-free-fill-route-admissible? #t #t 1 60 81 4 0 16 1) => #f))

    (test-case "SMH-9e + SMH-10a: Specialized GDN recurrent replay kernel & Stage-4 concurrent gate"
      (check (recur-replay-kernel-kind 1 128 #t #t) => 'b1)
      (check (recur-replay-kernel-kind 1 128 #f #t) => 'wide-b)
      (for-each
        (lambda (na)
          (check (recur-replay-kernel-kind na 128 #t #t) => 'narrow-b)
          (check (recur-replay-kernel-kind na 128 #t #f) => 'wide-b))
        '(2 3 4 8 16))
      (check (recur-replay-kernel-kind 17 128 #t #t) => 'wide-b)
      (check (recur-replay-kernel-kind 2 64 #t #t) => 'wide-b)
      (check (recur-replay-stage4-concurrent-admissible? 30 1 4 #t) => #t)
      (check (recur-replay-stage4-concurrent-admissible? 30 2 4 #t) => #t)
      (check (recur-replay-stage4-concurrent-admissible? 30 4 4 #t) => #t)
      (check (recur-replay-stage4-concurrent-admissible? 30 5 4 #t) => #f)
      (check (recur-replay-stage4-concurrent-admissible? 30 5 8 #t) => #t)
      (check (recur-replay-stage4-concurrent-admissible? 30 7 8 #t) => #t)
      (check (recur-replay-stage4-concurrent-admissible? 30 8 8 #t) => #t)
      (check (recur-replay-stage4-concurrent-admissible? 30 9 8 #t) => #f)
      (check (recur-replay-stage4-concurrent-admissible? 30 2 4 #f) => #f)
      (check (recur-replay-stage4-concurrent-admissible? 0 1 4 #t) => #f))

    (test-case "Demand-driven dyadic adaptive recurrent scratch width (zero hardcoded caps)"
      ;; 24L OpenJEV-4B on 4 MiB unified budget (`plat-cap = 8`): dyadic 0->1->2->4->8, 9->0
      (check (recur-replay-adaptive-scratch-width 0 1 8 24 16384 4194304) => 1)
      (check (recur-replay-adaptive-scratch-width 1 2 8 24 16384 4194304) => 2)
      (check (recur-replay-adaptive-scratch-width 2 3 8 24 16384 4194304) => 4)
      (check (recur-replay-adaptive-scratch-width 4 5 8 24 16384 4194304) => 8)
      (check (recur-replay-adaptive-scratch-width 8 4 8 24 16384 4194304) => 8)
      (check (recur-replay-adaptive-scratch-width 8 9 8 24 16384 4194304) => 0)
      ;; 30L Qwen4-35B on 4 MiB unified budget (`plat-cap = 8`): 5..8 fits (3.75 MiB <= 4 MiB)
      (check (recur-replay-adaptive-scratch-width 0 5 8 30 16384 4194304) => 8)
      ;; 64L large model on 4 MiB unified budget: auto-capped to mem-cap = 4, fail-closed on 5
      (check (recur-replay-adaptive-scratch-width 0 4 8 64 16384 4194304) => 4)
      (check (recur-replay-adaptive-scratch-width 4 5 8 64 16384 4194304) => 0)
      ;; Discrete 16 MiB HBM GPU (`plat-cap = 16`): auto-scales beyond 8 to 16
      (check (recur-replay-adaptive-scratch-width 0 12 16 24 16384 16777216) => 16)
      ;; CPU-SIMD (`plat-cap = 4`): auto-capped by platform capability
      (check (recur-replay-adaptive-scratch-width 0 5 4 24 16384 4194304) => 0)
      ;; Zero/invalid geometry fails closed
      (check (recur-replay-adaptive-scratch-width 0 0 8 24 16384 4194304) => 0)
      (check (recur-replay-adaptive-scratch-width 0 2 8 0 16384 4194304) => 0))))
