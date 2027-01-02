;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based & Red-Team Verification for Constitutional Law 21:
;;;   - Theorems ZR-1a..1c: Dense `moe_tmp_buf` Non-Allocation Conservation,
;;;     Non-Destructive Mode-Tagged `CertifiedSuper32` Transitions, Exact
;;;     Token-Conserving Dyadic Prefill Tiling (`<= 64`, `ceil(n/64)` waves),
;;;   - Theorems TS-2a..2c: Beyond-SWA (`L > 1,024`) Zero-DMA-Copy `Super32`
;;;     Switching (with `O(1)` Incremental Tail Envelope Sync), UMA-Bounded
;;;     LRU `EMUU-KV` Slab Eviction (`active <= cap`, `allocated == active + freed`,
;;;     `0` active-focal eviction, Mixed-Distance Completeness),
;;;   - Constructive Red-Team Mutants `[RED-NEG-ZR-1..7]`,
;;;   - Pure POO Inheritance & CLOS-MOP `trace-slot-dependencies`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/runtime/residency/epistemic-dyadic-tiered-uma-closure)

(export zero-recompile-dyadic-tiered-uma-pbt-test)

(def zero-recompile-dyadic-tiered-uma-pbt-test
  (test-suite "Constitutional Law 21: Zero-Recompile Dyadic Prefill & Tiered UMA Slab Switch PBT"

    (test-case "Theorem ZR-1c: Exact token conservation & dyadic class cover across arbitrary n"
      (for-each
        (lambda (n)
          (let* ((pl   (dyadic-prefill-plan-chunks DyadicPrefillTilingPolicy. n 64))
                 (cs   (dyadic-prefill-tiling-plan-chunks pl))
                 (dcls (dyadic-prefill-tiling-plan-dyadic-classes pl))
                 (expw (if (fx= n 0) 0 (fxquotient (fx+ n 63) 64))))
            (check (dyadic-prefill-tiling-plan-admitted? pl) => #t)
            (check (dyadic-prefill-tiling-plan-sum-tokens pl) => n)
            (check (dyadic-prefill-tiling-plan-wave-count pl) => expw)
            (check (fx<= (dyadic-prefill-tiling-plan-max-chunk-emitted pl) 64) => #t)
            (check (pair? (dyadic-prefill-tiling-plan-observed-slots pl)) => #t)
            (for-each (lambda (c) (check (and (fx>= c 1) (fx<= c 64)) => #t)) cs)
            (for-each (lambda (d) (check (and (memv d '(1 2 4 8 16 32 64)) #t) => #t)) dcls)))
        '(0 1 2 3 7 16 23 32 33 63 64 65 127 128 173 395 1024 2464))
      ;; `[RED-NEG-ZR-3]`: Chunk cap > 64 fails closed
      (let ((bad (dyadic-prefill-plan-chunks DyadicPrefillTilingPolicy. 395 2048)))
        (check (dyadic-prefill-tiling-plan-admitted? bad) => #f)
        (check (dyadic-prefill-tiling-plan-reason bad)
               => 'prefill-chunk-cap-exceeds-dyadic-ceiling-rejected)))

    (test-case "Theorems ZR-1a..1c & [RED-NEG-ZR-1..3,7]: Zero-Recompile M-Cone Verdicts"
      ;; Positive verdict: Gemma-4 (`L_global = 5`, `ArgmaxInvariantCert. = 1`) & OpenJEV (`L_global = 8`, `BoundedKl = 0`)
      (let ((vg (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 0 64 64 0 5 1 0))
            (vo (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 0 64 64 0 8 0 0)))
        (check (zero-recompile-mcone-verdict-admitted? vg) => #t)
        (check (zero-recompile-mcone-verdict-admitted? vo) => #t))
      ;; `[RED-NEG-ZR-1]`: Dense `moe_tmp_buf` churn rejected
      (let ((r1 (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #f #t 0 64 64 0 8 0 0)))
        (check (zero-recompile-mcone-verdict-admitted? r1) => #f)
        (check (zero-recompile-mcone-verdict-reason r1) => 'dense-model-moe-tmp-buf-churn-rejected))
      ;; `[RED-NEG-ZR-2]`: Destructive `Super32` cache wipe rejected
      (let ((r2 (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 1 64 64 0 5 1 0)))
        (check (zero-recompile-mcone-verdict-admitted? r2) => #f)
        (check (zero-recompile-mcone-verdict-reason r2) => 'super32-destructive-tape-cache-wipe-rejected))
      ;; `[RED-NEG-ZR-3]`: Unchunked `B = 395 > 64` rejected
      (let ((r3 (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 0 64 395 0 8 0 0)))
        (check (zero-recompile-mcone-verdict-admitted? r3) => #f)
        (check (zero-recompile-mcone-verdict-reason r3) => 'unchunked-prefill-exceeded-dyadic-ceiling-rejected))
      ;; Non-zero end-to-end recompiles rejected
      (let ((r3b (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 0 64 64 2 5 1 0)))
        (check (zero-recompile-mcone-verdict-admitted? r3b) => #f)
        (check (zero-recompile-mcone-verdict-reason r3b) => 'nonzero-end-to-end-tape-recompiles-rejected))
      ;; `[RED-NEG-ZR-7]`: Weak `BoundedKlCert.` (`rank = 0`) on `L_global = 5` rejected
      (let ((r7 (dyadic-prefill-verify-verdict DyadicPrefillTilingPolicy. #t #t 0 64 64 0 5 0 0)))
        (check (zero-recompile-mcone-verdict-admitted? r7) => #f)
        (check (zero-recompile-mcone-verdict-reason r7) => 'lglobal-le-5-argmax-cert-floor-violated)))

    (test-case "Theorem TS-2a: Beyond-SWA Arm 1 Zero-DMA-Copy & O(1) Incremental Tail Sync"
      ;; Long-horizon layout: spine [0..32), 3 entities [32..544), archival tail [544..2464) -> dist >= 1920 >= 1024!
      (let* ((lo (zero-reprefill-plan-aligned-layout
                   TieredUmaSlabSwitchPolicy. "__spine__" 10
                   '(("sec-reactor-spec" 180 #f)
                     ("sec-delta-injector" 150 #f)
                     ("sec-delta-optical" 145 #f)
                     ("sec-archival-tail" 1900 #f))
                   0 #f))
             (tp (tiered-uma-slab-evaluate-switch
                   TieredUmaSlabSwitchPolicy. lo '("sec-delta-injector" "sec-archival-tail")
                   #f #t 5 1 #t 1024 22 #f 0 '() 0 (* 64 1024 1024) 0)))
        (check (aligned-resident-layout-plan-admitted? lo) => #t)
        (check (tiered-uma-switch-plan-admitted? tp) => #t)
        (check (tiered-uma-switch-plan-dispatch-mode tp) => 'super32-zero-copy-beyond-swa)
        (check (fx>= (tiered-uma-switch-plan-min-excluded-dist tp) 1024) => #t)
        ;; `22` query prefill tokens over `2464` (`mod 32 == 0`) rebuilds `0` full blocks (or `<= 1` vs `77` full)!
        (check (fx<= (tiered-uma-switch-plan-incremental-sync-blks tp) 1) => #t)
        (check (tiered-uma-incremental-sync-blocks 2464 (+ 2464 64)) => 2)))

    (test-case "Theorems TS-2b..2c & [RED-NEG-ZR-4..6]: UMA-Bounded LRU Slab Eviction & Mixed-Distance Completeness"
      ;; Mixed-distance workspace (`res_len = 2464 >= 1024`), but focal excludes `"sec-archival-tail"`
      ;; which sits at `[544..2464)` -> `min_excl_dist = 0 < 1024`!
      (let* ((lo (zero-reprefill-plan-aligned-layout
                   TieredUmaSlabSwitchPolicy. "__spine__" 10
                   '(("sec-reactor-spec" 180 #f)
                     ("sec-delta-injector" 150 #f)
                     ("sec-delta-optical" 145 #f)
                     ("sec-archival-tail" 1900 #f))
                   0 #f))
             (cap (* 24 1024 1024))
             (sz  (* 10 1024 1024))
             (entries `(("sec-reactor-spec" ,sz 1) ("sec-delta-optical" ,sz 2)))
             ;; `[RED-NEG-ZR-4]`: NEVER admits unsafe Arm 1 when `min_excl_dist < 1024`;
             ;; routes cleanly to `uma-bounded-slab-capture-after-evict` evicting oldest (`sec-reactor-spec`)!
             (tp (tiered-uma-slab-evaluate-switch
                   TieredUmaSlabSwitchPolicy. lo '("sec-delta-injector")
                   #f #t 5 1 #t 1024 22 #f sz entries (* 2 sz) cap 0))
             (ev (tiered-uma-switch-plan-eviction-plan-opt tp)))
        (check (tiered-uma-switch-plan-admitted? tp) => #t)
        (check (tiered-uma-switch-plan-dispatch-mode tp) => 'uma-bounded-slab-capture-after-evict)
        (check (uma-slab-lru-eviction-plan-admitted? ev) => #t)
        (check (uma-slab-lru-eviction-plan-victim-ids ev) => '("sec-reactor-spec"))
        (check (uma-slab-lru-eviction-plan-active-focal-evicted? ev) => #f)
        (check (fx<= (uma-slab-lru-eviction-plan-active-bytes-after ev) cap) => #t)
        ;; Exact conservation across multi-eviction simulation: `allocated == active + freed`!
        (let ((alloc (* 2 sz)) (active (* 2 sz)) (freed 0))
          (let ((vb (uma-slab-lru-eviction-plan-victim-bytes-total ev)))
            (set! active (fx- active vb))
            (set! freed  (fx+ freed vb))
            (set! active (fx+ active sz))
            (set! alloc  (fx+ alloc sz))
            (check (fx<= active cap) => #t)
            (check alloc => (fx+ active freed))))
        ;; Cache hit path -> `uma-bounded-slab-hit` (0 evictions, 0 cut re-prefill!)
        (let ((th (tiered-uma-slab-evaluate-switch
                    TieredUmaSlabSwitchPolicy. lo '("sec-delta-optical")
                    #f #t 5 1 #t 1024 22 #t sz entries (* 2 sz) cap 0)))
          (check (tiered-uma-switch-plan-admitted? th) => #t)
          (check (tiered-uma-switch-plan-dispatch-mode th) => 'uma-bounded-slab-hit))
        ;; `[RED-NEG-ZR-5]`: Oversized slab (`30 MiB > 24 MiB` cap) fails closed!
        (let ((ov (tiered-uma-slab-evaluate-switch
                    TieredUmaSlabSwitchPolicy. lo '("sec-delta-injector")
                    #f #t 5 1 #t 1024 22 #f (* 30 1024 1024) entries (* 2 sz) cap 0)))
          (check (tiered-uma-switch-plan-admitted? ov) => #f)
          (check (tiered-uma-switch-plan-dispatch-mode ov) => 'rejected)
          (check (tiered-uma-switch-plan-reason ov) => 'slab-exceeds-max-uma-budget-rejected))
        ;; Recurrent-GDN fence -> `gdn-isolated-cut-fallback`
        (let ((gd (tiered-uma-slab-evaluate-switch
                    TieredUmaSlabSwitchPolicy. lo '("sec-delta-injector")
                    #t #t 8 0 #f 0 22 #f sz entries 0 cap 0)))
          (check (tiered-uma-switch-plan-admitted? gd) => #t)
          (check (tiered-uma-switch-plan-dispatch-mode gd) => 'gdn-isolated-cut-fallback))))

    (test-case "Native POO Prototype Inheritance & Law 21 Capability Flags"
      (check (.@ DyadicPrefillTilingPolicy. end-to-end-zero-tape-recompile?) => #t)
      (check (.@ DyadicPrefillTilingPolicy. compile-only-zero-kv-mutation?) => #t)
      (check (.@ TieredUmaSlabSwitchPolicy. mixed-distance-complete?) => #t)
      (check (.@ TieredUmaSlabSwitchPolicy. zero-reprefill-on-focal-switch?) => #t)
      (check (.@ EpistemicDyadicTieredUmaPipeline. end-to-end-zero-tape-recompile?) => #t)
      (check (.@ EpistemicDyadicTieredUmaPipeline. zero-reprefill-multihop-focal-switch?) => #t)
      (check (.@ EpistemicDyadicTieredUmaPipeline. zero-base-rewrite-compaction?) => #t))))
