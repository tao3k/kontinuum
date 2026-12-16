;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Constitutional Law 21 Zero-Recompile Dyadic Prefill
;;; Tiling & Tiered Beyond-SWA UMA-Bounded LRU Slab Switching Policy
;;; (`epistemic-dyadic-tiered-uma-policy.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy)

(export epistemic-dyadic-tiered-uma-pure-pbt-test)

(def epistemic-dyadic-tiered-uma-pure-pbt-test
  (test-suite "Constitutional Law 21: Pure Dyadic Prefill & Tiered UMA Slab Switch PBT"

    (test-case "Dyadic batch class ladder & incremental tail envelope sync blocks"
      (check (dyadic-prefill-batch-class 0) => 1)
      (check (dyadic-prefill-batch-class 1) => 1)
      (check (dyadic-prefill-batch-class 2) => 2)
      (check (dyadic-prefill-batch-class 3) => 4)
      (check (dyadic-prefill-batch-class 4) => 4)
      (check (dyadic-prefill-batch-class 5) => 8)
      (check (dyadic-prefill-batch-class 8) => 8)
      (check (dyadic-prefill-batch-class 9) => 16)
      (check (dyadic-prefill-batch-class 16) => 16)
      (check (dyadic-prefill-batch-class 17) => 32)
      (check (dyadic-prefill-batch-class 32) => 32)
      (check (dyadic-prefill-batch-class 33) => 64)
      (check (dyadic-prefill-batch-class 64) => 64)
      (check (dyadic-prefill-batch-class 120) => 64)
      (check (tiered-uma-incremental-sync-blocks 256 320) => 2)
      (check (tiered-uma-incremental-sync-blocks 320 256) => 0)
      (check (tiered-uma-incremental-sync-blocks -32 64) => 2)
      (check (tiered-uma-incremental-sync-blocks 64 -10) => 0))

    (test-case "Exact token-conserving dyadic prefill tiling & zero-recompile verdict gates"
      (let ((p195 (dyadic-prefill-plan-chunks DyadicPrefillTilingPolicy. 195 64))
            (p32  (dyadic-prefill-compute-chunks 70 chunk-cap: 32))
            (p0   (dyadic-prefill-compute-chunks 0 chunk-cap: 64))
            (pneg (dyadic-prefill-compute-chunks -5 chunk-cap: 64))
            (pcap0 (dyadic-prefill-compute-chunks 64 chunk-cap: 0))
            (pcap96 (dyadic-prefill-compute-chunks 195 chunk-cap: 96)))
        (check (dyadic-prefill-tiling-plan-admitted? p195) => #t)
        (check (dyadic-prefill-tiling-plan-reason p195) => 'dyadic-prefill-tiling-admitted)
        (check (dyadic-prefill-tiling-plan-chunks p195) => '(64 64 64 3))
        (check (dyadic-prefill-tiling-plan-dyadic-classes p195) => '(64 64 64 4))
        (check (dyadic-prefill-tiling-plan-wave-count p195) => 4)
        (check (dyadic-prefill-tiling-plan-sum-tokens p195) => 195)
        (check (dyadic-prefill-tiling-plan-max-chunk-emitted p195) => 64)
        (check (pair? (dyadic-prefill-tiling-plan-observed-slots p195)) => #t)
        (check (dyadic-prefill-tiling-plan-admitted? p32) => #t)
        (check (dyadic-prefill-tiling-plan-chunks p32) => '(32 32 6))
        (check (dyadic-prefill-tiling-plan-admitted? p0) => #t)
        (check (dyadic-prefill-tiling-plan-wave-count p0) => 0)
        (check (dyadic-prefill-tiling-plan-admitted? pneg) => #f)
        (check (dyadic-prefill-tiling-plan-reason pneg) => 'negative-prefill-tokens-rejected)
        (check (dyadic-prefill-tiling-plan-admitted? pcap0) => #f)
        (check (dyadic-prefill-tiling-plan-reason pcap0) => 'prefill-chunk-cap-exceeds-dyadic-ceiling-rejected)
        (check (dyadic-prefill-tiling-plan-admitted? pcap96) => #f)
        (check (dyadic-prefill-tiling-plan-reason pcap96) => 'prefill-chunk-cap-exceeds-dyadic-ceiling-rejected))
      ;; Verdict checks: valid + all 6 fail-closed rejection branches
      (let ((v-ok   (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 0 64 64 0 5 1 0))
            (v-dns  (dyadic-prefill-check-zero-recompile #f #t 0 64 64 0 5 1 0))
            (v-wipe (dyadic-prefill-check-zero-recompile #t #t 1 64 64 0 5 1 0))
            (v-tag  (dyadic-prefill-check-zero-recompile #t #f 0 64 64 0 5 1 0))
            (v-cap  (dyadic-prefill-check-zero-recompile #t #t 0 96 64 0 5 1 0))
            (v-sub  (dyadic-prefill-check-zero-recompile #t #t 0 32 64 0 5 1 0))
            (v-rec  (dyadic-prefill-check-zero-recompile #t #t 0 64 64 1 5 1 0))
            (v-crt  (dyadic-prefill-check-zero-recompile #t #t 0 64 64 0 5 0 0))
            (v-nan  (dyadic-prefill-check-zero-recompile #t #t 0 64 64 0 5 1 1)))
        (check (zero-recompile-mcone-verdict-admitted? v-ok) => #t)
        (check (zero-recompile-mcone-verdict-reason v-ok) => 'end-to-end-zero-recompile-verified)
        (check (zero-recompile-mcone-verdict-reason v-dns) => 'dense-model-moe-tmp-buf-churn-rejected)
        (check (zero-recompile-mcone-verdict-reason v-wipe) => 'super32-destructive-tape-cache-wipe-rejected)
        (check (zero-recompile-mcone-verdict-reason v-tag) => 'super32-destructive-tape-cache-wipe-rejected)
        (check (zero-recompile-mcone-verdict-reason v-cap) => 'unchunked-prefill-exceeded-dyadic-ceiling-rejected)
        (check (zero-recompile-mcone-verdict-reason v-sub) => 'unchunked-prefill-exceeded-dyadic-ceiling-rejected)
        (check (zero-recompile-mcone-verdict-reason v-rec) => 'nonzero-end-to-end-tape-recompiles-rejected)
        (check (zero-recompile-mcone-verdict-reason v-crt) => 'lglobal-le-5-argmax-cert-floor-violated)
        (check (zero-recompile-mcone-verdict-reason v-nan) => 'nan-abort-rejected)))

    (test-case "UMA-bounded LRU slab eviction with active-focal immunity & deterministic tie-break"
      (let* ((entries '(("focal-sec" 2048 1)
                        ("cold-b"    2048 2)
                        ("cold-a"    2048 2)
                        ("cold-new"  2048 9)))
             (ev-fit (tiered-uma-slab-plan-eviction TieredUmaSlabSwitchPolicy. "focal-sec" 2048 entries 4096 8192))
             (ev-lru (tiered-uma-slab-plan-eviction TieredUmaSlabSwitchPolicy. "focal-sec" 4096 entries 6144 8192))
             (ev-neg (tiered-uma-compute-lru-eviction "focal-sec" 0 entries 2048 8192))
             (ev-ovr (tiered-uma-compute-lru-eviction "focal-sec" 9000 entries 2048 8192))
             (ev-ins (tiered-uma-compute-lru-eviction "focal-sec" 7000 '(("focal-sec" 2048 1)) 2048 8192)))
        (check (uma-slab-lru-eviction-plan-admitted? ev-fit) => #t)
        (check (uma-slab-lru-eviction-plan-reason ev-fit) => 'uma-slab-admitted-within-budget)
        (check (uma-slab-lru-eviction-plan-victim-ids ev-fit) => '())
        ;; Must evict cold-a BEFORE cold-b on seq=2 tie, and NEVER evict focal-sec despite seq=1!
        (check (uma-slab-lru-eviction-plan-admitted? ev-lru) => #t)
        (check (uma-slab-lru-eviction-plan-reason ev-lru) => 'uma-slab-admitted-after-lru-eviction)
        (check (uma-slab-lru-eviction-plan-victim-ids ev-lru) => '("cold-a"))
        (check (uma-slab-lru-eviction-plan-victim-bytes-total ev-lru) => 2048)
        (check (uma-slab-lru-eviction-plan-active-bytes-after ev-lru) => 8192)
        (check (uma-slab-lru-eviction-plan-active-focal-evicted? ev-lru) => #f)
        (check (uma-slab-lru-eviction-plan-admitted? ev-neg) => #f)
        (check (uma-slab-lru-eviction-plan-reason ev-neg) => 'non-positive-slab-bytes-rejected)
        (check (uma-slab-lru-eviction-plan-admitted? ev-ovr) => #f)
        (check (uma-slab-lru-eviction-plan-reason ev-ovr) => 'slab-exceeds-max-uma-budget-rejected)
        (check (uma-slab-lru-eviction-plan-admitted? ev-ins) => #f)
        (check (uma-slab-lru-eviction-plan-reason ev-ins) => 'insufficient-evictable-uma-budget-rejected)))

    (test-case "Unified 3-tier beyond-SWA Super32, UMA slab hit/evict, GDN fallback & POO prototypes"
      (let* ((lo-far (zero-reprefill-plan-aligned-layout
                       ZeroReprefillFocalSwitchPolicy. "__spine__" 19
                       '(("sec-far" 64 #f) ("sec-near" 1056 #f)) 0 #f))
             (lo-in  (zero-reprefill-plan-aligned-layout
                       ZeroReprefillFocalSwitchPolicy. "__spine__" 19
                       '(("sec-a" 77 #f) ("sec-b" 95 #f)) 0 #f))
             (res-entries '(("sec-old" 4096 1)))
             (sw-arm1 (tiered-uma-slab-evaluate-switch
                        TieredUmaSlabSwitchPolicy. lo-far '("sec-near") #f #t 5 1 #t 1024 64 #f 4096 res-entries 4096 8192 0))
             (sw-hit  (tiered-uma-slab-evaluate-switch
                        TieredUmaSlabSwitchPolicy. lo-in '("sec-b") #f #t 5 1 #t 1024 32 #t 4096 res-entries 4096 8192 0))
             (sw-ev   (tiered-uma-slab-evaluate-switch
                        TieredUmaSlabSwitchPolicy. lo-in '("sec-b") #f #t 5 1 #t 1024 32 #f 6144 res-entries 4096 8192 0))
             (sw-rej  (tiered-uma-slab-evaluate-switch
                        TieredUmaSlabSwitchPolicy. lo-in '("sec-b") #f #t 5 1 #t 1024 32 #f 9000 res-entries 4096 8192 0))
             (sw-gdn  (tiered-uma-slab-evaluate-switch
                        TieredUmaSlabSwitchPolicy. lo-in '("sec-a") #t #t 8 2 #f 0 0 #f 4096 res-entries 4096 8192 0))
             (sw-crt  (tiered-uma-slab-evaluate-switch
                        TieredUmaSlabSwitchPolicy. lo-in '("sec-a") #f #t 5 0 #t 1024 0 #t 4096 res-entries 4096 8192 0)))
        (check (tiered-uma-switch-plan-admitted? sw-arm1) => #t)
        (check (tiered-uma-switch-plan-dispatch-mode sw-arm1) => 'super32-zero-copy-beyond-swa)
        (check (tiered-uma-switch-plan-incremental-sync-blks sw-arm1) => 2)
        (check (fx>= (tiered-uma-switch-plan-min-excluded-dist sw-arm1) 1024) => #t)
        (check (tiered-uma-switch-plan-admitted? sw-hit) => #t)
        (check (tiered-uma-switch-plan-dispatch-mode sw-hit) => 'uma-bounded-slab-hit)
        (check (tiered-uma-switch-plan-admitted? sw-ev) => #t)
        (check (tiered-uma-switch-plan-dispatch-mode sw-ev) => 'uma-bounded-slab-capture-after-evict)
        (check (tiered-uma-switch-plan-admitted? sw-rej) => #f)
        (check (tiered-uma-switch-plan-dispatch-mode sw-rej) => 'rejected)
        (check (tiered-uma-switch-plan-admitted? sw-gdn) => #t)
        (check (tiered-uma-switch-plan-dispatch-mode sw-gdn) => 'gdn-isolated-cut-fallback)
        (check (tiered-uma-switch-plan-admitted? sw-crt) => #f)
        (check (.@ DyadicPrefillTilingPolicy. dyadic-prefill-max-chunk) => 64)
        (check (.@ TieredUmaSlabSwitchPolicy. zero-gpu-slab-leak?) => #t)))))
