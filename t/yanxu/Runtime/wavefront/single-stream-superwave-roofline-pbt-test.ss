;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Single-Stream Super-Wave Execution, Double-Buffered
;;; K-Major MMA, Margin-Aware Conditional Diffusion Survival & Dual-Block Hybrid Tree Policy
;;; (`t/yanxu/Runtime/wavefront/single-stream-superwave-roofline-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy
                 SingleStreamSuperwaveRooflinePolicy.
                 kmajor-double-buffer-sram-bytes
                 kmajor-double-buffer-admissible?
                 kmajor-q40-narrow-batch-admissible?
                 superwave-coalesced-moe-admissible?
                 superwave-saturating-union-cap-pct
                 superwave-speculative-union-cap
                 superwave-max-hot-chunks-upper
                 legacy-frechet-step-milli
                 conditional-diffusion-step-milli
                 sunk-cost-flat-tile-fill-width
                 dual-block-pass-mode
                 superwave-hybrid-tree-cap
                 router-proj-amx-occupancy-admissible?
                 wide-verify-pk32-admissible?
                 compressed-cold-split-admissible?
                 compressed-cold-split-dispatch-count
                 resident-sunk-cost-rescue-width)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/acceptance-preserving-union-cap-policy
                 acp-spec-union-cap-pct)
        (only-in :tao3k/kontinuum/std/decoding/features/dflash/tree-calibration
                 conditional-diffusion-step
                 flat-tile-sunk-cost-fill-width)
        (only-in :tao3k/kontinuum/std/decoding/features/dflash/tree-builder
                 build-entropy-tree!
                 create-tree-scratch)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles
                 KMajorPrefetchQ40LinearOp.
                 KMajorPrefetchQ40GluOp.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/moe-coalesced-ind-cold-tiles
                 %emit-moe-ind-coalesce-b)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast
                 render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects
                 MetalTileLowering.))

(export single-stream-superwave-roofline-pbt-test)

(def (%str-contains? hay needle)
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nlen) hlen) #f)
            ((string=? (substring hay i (fx+ i nlen)) needle) #t)
            (else (lp (fx+ i 1)))))))

(def single-stream-superwave-roofline-pbt-test
  (test-suite "single-stream-superwave-roofline-pbt"
    (test-case "poo-prototype-inherits-control-plane-safety-and-declares-invariants"
      (check (.@ SingleStreamSuperwaveRooflinePolicy. caller-cert-floor-guarded?) => #t)
      (check (.@ SingleStreamSuperwaveRooflinePolicy. kmajor-double-buffer-sram-safe?) => #t)
      (check (.@ SingleStreamSuperwaveRooflinePolicy. kmajor-q40-narrow-batch-min) => 3)
      (check (.@ SingleStreamSuperwaveRooflinePolicy. superwave-max-batch) => 32)
      (check (.@ SingleStreamSuperwaveRooflinePolicy. superwave-max-bk-product) => 256)
      (check (.@ SingleStreamSuperwaveRooflinePolicy. superwave-union-cap-max-pct) => 500)
      (check (.@ SingleStreamSuperwaveRooflinePolicy. dual-block-overram-fail-closed?) => #t))

    (test-case "kmajor-double-buffer-sram-and-narrow-batch-q40-admission"
      (check (kmajor-double-buffer-sram-bytes 8 1) => 6784)
      (check (kmajor-double-buffer-sram-bytes 8 2) => 11392)
      (check (kmajor-double-buffer-sram-bytes 16 1) => 8960)
      (check (kmajor-double-buffer-sram-bytes 16 2) => 13568)
      (check (kmajor-double-buffer-admissible? 8 1 12288) => #t)
      (check (kmajor-double-buffer-admissible? 16 1 12288) => #t)
      (check (kmajor-double-buffer-admissible? 8 2 12288) => #t)
      (check (kmajor-double-buffer-admissible? 16 2 12288) => #f)
      (check (kmajor-double-buffer-admissible? 16 2 16384) => #t)
      ;; Q4_0 narrow-batch admits B=3..16 (lifting B=4 off scalar fallback), rejects B=1..2
      (check (kmajor-q40-narrow-batch-admissible? 1 2816 9728) => #f)
      (check (kmajor-q40-narrow-batch-admissible? 2 2816 9728) => #f)
      (check (kmajor-q40-narrow-batch-admissible? 3 2816 9728) => #t)
      (check (kmajor-q40-narrow-batch-admissible? 4 2816 9728) => #t)
      (check (kmajor-q40-narrow-batch-admissible? 16 9728 2816) => #t)
      (check (kmajor-q40-narrow-batch-admissible? 17 2816 9728) => #f))

    (test-case "superwave-b32-coalesced-moe-admission-and-hot-chunk-bounds"
      (let ((ym-26b (* 256 2816 4)))
        (check (superwave-coalesced-moe-admissible? #t 32 2816 8 ym-26b) => #t)
        (check (superwave-coalesced-moe-admissible? #t 33 2816 8 (* 264 2816 4)) => #f)
        (check (superwave-coalesced-moe-admissible? #t 32 2816 8 (- ym-26b 1)) => #f)
        (check (superwave-coalesced-moe-admissible? #f 16 2816 8 ym-26b) => #f))
      ;; Exact preservation of acp-spec-union-cap-pct on B <= 16 and monotonicity up to B = 32
      (do ((b 2 (fx+ b 1))) ((fx> b 16))
        (for-each
          (lambda (rk)
            (for-each
              (lambda (lh)
                (check (superwave-saturating-union-cap-pct b rk #t lh 250)
                       => (acp-spec-union-cap-pct b rk #t lh 250)))
              '(1000 2000 3000)))
          '(0 1 2)))
      ;; ZeroUlpExact never caps; B=32 saturates at <= 500% -> u_cap <= 40 -> hot_chunks <= 56 <= 64
      (check (superwave-saturating-union-cap-pct 32 2 #t 1200 300) => 0)
      (let* ((pct32 (superwave-saturating-union-cap-pct 32 1 #t 3000 300))
             (ucap32 (superwave-speculative-union-cap #t 45430 32 8 128 pct32)))
        (check (<= pct32 500) => #t)
        (check (<= ucap32 40) => #t)
        (check (<= (superwave-max-hot-chunks-upper ucap32 (* 32 8)) 56) => #t)))

    (test-case "conditional-diffusion-survival-and-flat-tile-fill-laws"
      ;; Clear 5:1 margin lifts premature marginal clamp (250 -> 450)
      (check (legacy-frechet-step-milli 700 250 840) => 250)
      (check (conditional-diffusion-step-milli 700 250 50 840 4 #t) => 450)
      ;; Over-RAM stays strictly identical to legacy
      (check (conditional-diffusion-step-milli 700 250 50 840 4 #f) => 250)
      ;; Genuinely bimodal slot stays strictly identical to legacy
      (check (conditional-diffusion-step-milli 700 250 200 840 4 #t) => 250)
      ;; Flat-tile quantum fill promotes only when <= 6% verify overhead AND renewal reward rises
      (check (sunk-cost-flat-tile-fill-width #t 5 16 1840 1920 4200 5000 250) => 8)
      (check (sunk-cost-flat-tile-fill-width #t 10 16 2000 2100 6200 7200 250) => 16)
      (check (sunk-cost-flat-tile-fill-width #f 5 16 1840 1920 4200 5000 250) => 5)
      (check (sunk-cost-flat-tile-fill-width #t 5 16 1840 2100 4200 5000 250) => 5))

    (test-case "dual-block-pass-and-superwave-hybrid-tree-bounds"
      ;; Over-RAM strictly fail-closed (single-pass mode 0, hybrid cap <= 4)
      (check (dual-block-pass-mode #f 16 2 400 300 600 840 200 2000 32 2000 2400) => 0)
      ;; Strong cascade extension on resident super-wave -> mode 2
      (check (dual-block-pass-mode #t 16 2 400 300 650 840 200 2000 32 2000 2300) => 2)
      ;; Bimodal fork behind depth <= 5 -> mode 1 when cascade ineligible
      (check (dual-block-pass-mode #t 10 2 450 350 100 700 200 2500 16 2500 3000) => 1)
      ;; Unified hybrid tree cap: Over-RAM <= 4, Resident Super-Wave fuses up to 32
      (check (superwave-hybrid-tree-cap #f #t 16 12 64) => 4)
      (check (superwave-hybrid-tree-cap #t #t 16 12 64) => 28)
      (check (superwave-hybrid-tree-cap #t #t 16 24 64) => 32)
      (check (superwave-hybrid-tree-cap #t #f 16 12 64) => 16))

    (test-case "tier1-dflash-tree-builder-conditional-survival-and-overram-invariance"
      ;; Pure Tier-1 functions match formal conditional survival and flat-tile quantum laws
      (check (> (conditional-diffusion-step 0.70 0.25 0.05 0.84 4 #t) 0.40) => #t)
      (check (= (conditional-diffusion-step 0.70 0.25 0.05 0.84 4 #f) 0.25) => #t)
      (check (= (conditional-diffusion-step 0.70 0.25 0.20 0.84 4 #t) 0.25) => #t)
      (check (flat-tile-sunk-cost-fill-width #t 5 16 1840 1920 4200 5000 250) => 8)
      (check (flat-tile-sunk-cost-fill-width #f 5 16 1840 1920 4200 5000 250) => 5)
      ;; End-to-end dflash-build-tree lifts marginal-decaying high-margin chain on resident
      ;; topologies while keeping Over-RAM (#f) strictly invariant!
      (let* ((B 16)
             (toks  (make-u32vector (* B 2) 0))
             (meta  (make-f32vector (* B 4) 0.0))
             (ot1   (make-s32vector 16 0)) (op1 (make-s32vector 16 -1))
             (ot2   (make-s32vector 16 0)) (op2 (make-s32vector 16 -1))
             (taufn (lambda (k) (cond ((<= k 2) 1.35) ((<= k 4) 1.65) ((<= k 8) 1.85) (else 2.45)))))
        (do ((k 1 (+ k 1))) ((>= k B))
          (u32vector-set! toks (* k 2) (+ 100 k))
          (u32vector-set! toks (+ (* k 2) 1) (+ 200 k))
          ;; p1 decays from 0.72 -> 0.28 with strong 5.6:1 margin (p2 = 0.05)
          (f32vector-set! meta (* k 4) (if (<= k 3) 0.72 0.28))
          (f32vector-set! meta (+ (* k 4) 1) 0.05))
        (let ((sc (create-tree-scratch 16 16)))
          (let-values (((vn-over _b1 _e1)
                        (build-entropy-tree! 99 toks meta B ot1 op1 16 4.0 20.0 taufn
                                             #t #f 0.02 0.85 1.0 65536 #f #t sc 0.84 65536 #f))
                       ((vn-res _b2 _e2)
                        (build-entropy-tree! 99 toks meta B ot2 op2 16 4.0 20.0 taufn
                                             #t #f 0.02 0.85 1.0 65536 #f #t sc 0.84 65536 #t)))
            (check (>= vn-res vn-over) => #t)
            (check (>= vn-res 8) => #t)))))

    (test-case "metal-msl-emits-q40-narrow-batch-double-buffer-and-b32-coalescer"
      (check (.@ KMajorPrefetchQ40LinearOp. min-batch) => 3)
      (check (.@ KMajorPrefetchQ40GluOp. min-batch) => 3)
      (check (.@ KMajorPrefetchQ40LinearOp. sram-bytes) => 6784)
      (check (.@ KMajorPrefetchQ40GluOp. sram-bytes) => 11392)
      (let ((co-src (render-msl-ast (list 'msl-unit (%emit-moe-ind-coalesce-b MetalTileLowering.)))))
        (check (%str-contains? co-src "mg_moe_ind_coalesce_b") => #t)
        (check (%str-contains? co-src "tg_eid[256]") => #t)
        (check (%str-contains? co-src "tg_cw[1024]") => #t)
        (check (%str-contains? co-src "min(nh, 64u)") => #t)))

    (test-case "high-occupancy-router-pk32-compressed-cold-split-and-rescue-width-laws"
      ;; Router AMX occupancy: E=128 only 4 TGs (< 16) -> rejects B=5..16, admits B>=17 or E>=512
      (for-each (lambda (b) (check (router-proj-amx-occupancy-admissible? b 128 2816) => #f)) '(1 4 5 8 16))
      (check (router-proj-amx-occupancy-admissible? 17 128 2816) => #t)
      (check (router-proj-amx-occupancy-admissible? 32 128 2816) => #t)
      (check (router-proj-amx-occupancy-admissible? 8 512 2816) => #t)
      (check (router-proj-amx-occupancy-admissible? 8 512 2800) => #f)
      ;; Dyadic class invariance across B=5..16 for fixed (E, H)
      (for-each
        (lambda (e)
          (let ((ref (router-proj-amx-occupancy-admissible? 8 e 2816)))
            (for-each (lambda (b) (check (router-proj-amx-occupancy-admissible? b e 2816) => ref))
                      '(5 6 7 8 9 12 16))))
        '(64 128 256 512))
      ;; Wide-verify pk_v32: admits Q4_0 super-wave B=17..32 (zero 50% row waste at B=16); ZeroUlpExact permits GLU (FP32) but rejects Linear (FP16)
      (check (wide-verify-pk32-admissible? #t #t 16 2816 2112) => #f)
      (check (wide-verify-pk32-admissible? #t #t 17 2816 2112) => #t)
      (check (wide-verify-pk32-admissible? #t #t 24 2816 2112) => #t)
      (check (wide-verify-pk32-admissible? #f #f 24 2816 4096) => #t)
      (check (wide-verify-pk32-admissible? #f #t 24 2816 4096) => #f)
      (check (wide-verify-pk32-admissible? #t #f 33 2816 2112) => #f)
      ;; Compressed cold-split 4-bucket concurrent DAG dispatch count
      (check (compressed-cold-split-admissible? #t #t #t 8) => #t)
      (check (compressed-cold-split-admissible? #t #t #t 16) => #t)
      (check (compressed-cold-split-admissible? #t #t #t 32) => #f)
      (check (compressed-cold-split-admissible? #f #t #t 8) => #f)
      (check (compressed-cold-split-admissible? #t #f #t 8) => #f)
      (check (compressed-cold-split-admissible? #t #t #f 8) => #f)
      (check (compressed-cold-split-dispatch-count #f #f #t 8) => 6)
      (check (compressed-cold-split-dispatch-count #t #f #t 8) => 6)
      (check (compressed-cold-split-dispatch-count #t #t #f 8) => 8)
      (check (compressed-cold-split-dispatch-count #t #t #t 8) => 10)
      (check (compressed-cold-split-dispatch-count #t #t #t 32) => 8)
      ;; Multi-width resident sunk-cost rescue: Over-RAM fail-closed 1; resident selects best of {1,2,4}
      (check (resident-sunk-cost-rescue-width #f #t 16 600 800 65536 1300 1550 100) => 1)
      (check (resident-sunk-cost-rescue-width #t #f 16 600 800 65536 1300 1550 100) => 1)
      (check (resident-sunk-cost-rescue-width #t #t 16 700 800 65536 1300 1550 100) => 2)
      ;; When tau2 is high (1650) so B=2 misses 2% ROI, high emp_p (820) + low tau4 (1850) rescues to B=4!
      (check (resident-sunk-cost-rescue-width #t #t 16 550 820 65536 1650 1850 100) => 4)
      ;; Low p1 (150 < 200) stays safely at 1
      (check (resident-sunk-cost-rescue-width #t #t 16 150 820 65536 1300 1550 100) => 1))))
