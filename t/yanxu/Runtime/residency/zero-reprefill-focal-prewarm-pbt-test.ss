;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based Test Suite for Constitutional Law 20:
;;;   1. Zero-Reprefill 32-Token Block-Aligned Multi-Hop `Super32` Focal Switching
;;;      (`Theorems ZF-1a..1c`, `ZF-2a..2b`, `[RED-NEG-ZP-1..5]`) via pure POO/CLOS-MOP
;;;      `ZeroReprefillFocalSwitchPolicy.` + `trace-slot-dependencies`;
;;;   2. Zero-Cold-Compile `M-Cone` Antichain Wave-Width Pre-Warming
;;;      (`Theorems PW-3a..3c`, `[RED-NEG-ZP-4, 6]`) via `AntichainWavePrewarmPolicy.`;
;;;   3. Native POO inheritance of `EpistemicZeroReprefillPipeline.` extending
;;;      `EpistemicCompactFocalPipeline.`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy
        :tao3k/kontinuum/runtime/residency/epistemic-zero-reprefill-closure)

(export zero-reprefill-focal-prewarm-pbt-test)

(def zero-reprefill-focal-prewarm-pbt-test
  (test-suite "Constitutional Law 20: Zero-Reprefill Block-Aligned Focal Switch & M-Cone Prewarm"

    (test-case "ZF-1a: 32-token block-aligned resident workspace layout + zero partial tail leak"
      (let* ((ents '(("sec-delta-injector" 77 #f)
                     ("sec-reactor-spec" 95 #f)
                     ("sec-delta-optical" 41 #f)))
             (lo   (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 ents 0 #f)))
        (check (aligned-resident-layout-plan-admitted? lo) => #t)
        (check (aligned-resident-layout-plan-reason lo) => 'aligned-resident-workspace-admitted)
        (check (aligned-resident-layout-plan-spine-end-tok lo) => 32)
        ;; 32 (spine) + 96 (77->96) + 96 (95->96) + 64 (41->64) = 288 = 9 * 32
        (check (aligned-resident-layout-plan-resident-len lo) => 288)
        (check (fxmodulo (aligned-resident-layout-plan-resident-len lo) 32) => 0)
        (check (aligned-resident-layout-plan-total-blocks lo) => 9)
        (check (aligned-resident-layout-plan-defeated-mounted lo) => 0)
        (check (aligned-resident-layout-plan-unaligned-spans lo) => 0)
        (check (aligned-resident-layout-plan-shared-block-overlaps lo) => 0)
        (check (aligned-resident-layout-plan-summary-loss-tokens lo) => 0)
        (check (aligned-resident-layout-plan-prompt-injected? lo) => #f)
        (check (pair? (aligned-resident-layout-plan-observed-slots lo)) => #t)
        ;; Every non-spine entity starts at blk >= 1 and is pairwise disjoint
        (let ((spans (aligned-resident-layout-plan-spans lo)))
          (check (length spans) => 4)
          (check (aligned-resident-entity-span-blk-start (list-ref spans 0)) => 0)
          (check (aligned-resident-entity-span-blk-end   (list-ref spans 0)) => 1)
          (check (aligned-resident-entity-span-blk-start (list-ref spans 1)) => 1)
          (check (aligned-resident-entity-span-blk-end   (list-ref spans 1)) => 4)
          (check (aligned-resident-entity-span-blk-start (list-ref spans 2)) => 4)
          (check (aligned-resident-entity-span-blk-end   (list-ref spans 2)) => 7)
          (check (aligned-resident-entity-span-blk-start (list-ref spans 3)) => 7)
          (check (aligned-resident-entity-span-blk-end   (list-ref spans 3)) => 9))))

    (test-case "ZF-1b/1c: Multi-hop zero-reprefill Super32 focal switches (non-GDN 5-Global MoE)"
      (let* ((ents '(("sec-delta-injector" 77 #f)
                     ("sec-reactor-spec" 95 #f)
                     ("sec-delta-optical" 41 #f)))
             (lo   (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 ents 0 #f))
             (h1   (zero-reprefill-evaluate-switch
                     ZeroReprefillFocalSwitchPolicy. lo '("sec-delta-injector") #f #t 5 1 #f 0 0))
             (h2   (zero-reprefill-evaluate-switch
                     ZeroReprefillFocalSwitchPolicy. lo '("sec-reactor-spec") #f #t 5 1 #f 0 0))
             (h3   (zero-reprefill-evaluate-switch
                     ZeroReprefillFocalSwitchPolicy. lo '("sec-delta-optical") #f #t 5 2 #f 0 0)))
        (for-each
          (lambda (h)
            (check (zero-reprefill-switch-plan-admitted? h) => #t)
            (check (zero-reprefill-switch-plan-dispatch-mode h) => 'zero-reprefill-super32-switch)
            (check (zero-reprefill-switch-plan-spine-block0-excluded? h) => #f)
            (check (zero-reprefill-switch-plan-focal-exclude-overlap h) => 0)
            (check (zero-reprefill-switch-plan-drafter-sibling-bleed-toks h) => 0)
            (check (zero-reprefill-switch-plan-cut-reprefill-tokens h) => 0)
            (check (zero-reprefill-switch-plan-kv-resets-on-switch h) => 0)
            (check (pair? (zero-reprefill-switch-plan-observed-slots h)) => #t))
          (list h1 h2 h3))
        (check (zero-reprefill-switch-plan-focal-anchor-blocks h1) => '(1 2 3))
        (check (zero-reprefill-switch-plan-exclude-sibling-blocks h1) => '(4 5 6 7 8))
        (check (zero-reprefill-switch-plan-focal-anchor-blocks h2) => '(4 5 6))
        (check (zero-reprefill-switch-plan-exclude-sibling-blocks h2) => '(1 2 3 7 8))
        (check (zero-reprefill-switch-plan-focal-anchor-blocks h3) => '(7 8))
        (check (zero-reprefill-switch-plan-exclude-sibling-blocks h3) => '(1 2 3 4 5 6))))

    (test-case "ZF-2a/2b & RED-NEG-ZP-3: Recurrent-GDN fails closed on direct switch -> isolated fallback"
      (let* ((ents '(("sec-delta-injector" 77 #f) ("sec-reactor-spec" 95 #f)))
             (lo   (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 ents 0 #f))
             (gdn-sw (zero-reprefill-evaluate-switch
                       ZeroReprefillFocalSwitchPolicy. lo '("sec-delta-injector") #t #t 8 2 #f 0 0)))
        (check (zero-reprefill-switch-plan-admitted? gdn-sw) => #t)
        (check (zero-reprefill-switch-plan-dispatch-mode gdn-sw) => 'isolated-cut-fallback)
        (check (zero-reprefill-switch-plan-reason gdn-sw)
               => 'gdn-recurrent-soundness-fence-isolated-fallback)))

    (test-case "ZF-2c & RED-NEG-ZP-7: Hybrid SWA+Global inside swa-window -> EMUU-KV slab zero-reprefill"
      (let* ((ents '(("sec-delta-injector" 77 #f) ("sec-reactor-spec" 95 #f) ("sec-delta-optical" 41 #f)))
             (lo   (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 ents 0 #f))
             ;; Inside 1024-token SWA window (`res_len = 288 < 1024`) -> NEVER unsafe Global-only Super32!
             (swa-in (zero-reprefill-evaluate-switch
                       ZeroReprefillFocalSwitchPolicy. lo '("sec-reactor-spec") #f #t 5 1 #t 1024 0))
             ;; Outside 1024-token SWA window (excluded entity > 1024 tokens behind query) -> direct Super32!
             (lo-far (zero-reprefill-plan-aligned-layout
                       ZeroReprefillFocalSwitchPolicy. "__spine__" 19
                       '(("sec-far-sibling" 64 #f) ("sec-focal-long" 1056 #f)) 0 #f))
             (swa-out (zero-reprefill-evaluate-switch
                        ZeroReprefillFocalSwitchPolicy. lo-far '("sec-focal-long") #f #t 5 1 #t 1024 0)))
        (check (zero-reprefill-switch-plan-admitted? swa-in) => #t)
        (check (zero-reprefill-switch-plan-dispatch-mode swa-in) => 'zero-reprefill-emmu-slab-switch)
        (check (zero-reprefill-switch-plan-reason swa-in) => 'swa-window-fence-emmu-slab-zero-reprefill)
        (check (zero-reprefill-switch-plan-admitted? swa-out) => #t)
        (check (zero-reprefill-switch-plan-dispatch-mode swa-out) => 'zero-reprefill-super32-switch)))

    (test-case "RED-NEG-ZP-1/2/5: Defeated zombie, L_global<=5 cert breach, drafter bleed, Super32 off rejected"
      ;; Defeated zombie in layout -> rejected
      (let ((bad-z (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19
                     '(("sec-live" 40 #f) ("sec-zombie" 50 #t)) 0 #f)))
        (check (aligned-resident-layout-plan-admitted? bad-z) => #f)
        (check (aligned-resident-layout-plan-reason bad-z)
               => 'defeated-zombie-in-resident-workspace-rejected))
      ;; Prompt injection or summary loss -> rejected
      (let ((bad-p (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 '(("sec-live" 40 #f)) 0 #t))
            (bad-l (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 '(("sec-live" 40 #f)) 5 #f)))
        (check (aligned-resident-layout-plan-admitted? bad-p) => #f)
        (check (aligned-resident-layout-plan-admitted? bad-l) => #f))
      ;; L_global <= 5 cert rank < 1 (`BoundedKlCert. = 0`), drafter bleed > 0, or Super32 inactive -> rejected
      (let* ((lo (zero-reprefill-plan-aligned-layout
                   ZeroReprefillFocalSwitchPolicy. "__spine__" 19 '(("sec-a" 40 #f) ("sec-b" 40 #f)) 0 #f))
             (bad-cert (zero-reprefill-evaluate-switch
                         ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #t 5 0 #f 0 0))
             (bad-drft (zero-reprefill-evaluate-switch
                         ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #t 5 1 #f 0 12))
             (bad-s32  (zero-reprefill-evaluate-switch
                         ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #f 5 1 #f 0 0)))
        (check (zero-reprefill-switch-plan-dispatch-mode bad-cert) => 'rejected)
        (check (zero-reprefill-switch-plan-dispatch-mode bad-drft) => 'rejected)
        (check (zero-reprefill-switch-plan-dispatch-mode bad-s32)  => 'rejected)))

    (test-case "PW-3a..3c & RED-NEG-ZP-4/6: M-Cone dyadic prewarm planner & post-wave verdict"
      (let* ((p-moe (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '(8 4) #f 5 1 0))
             (p-gdn (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '(8 4) #t 8 1 0))
             (v-ok  (antichain-prewarm-verify-verdict
                      AntichainWavePrewarmPolicy. 8 4 256 256 0 #f #t 0 0 0 5 1 0))
             (v-kv  (antichain-prewarm-verify-verdict
                      AntichainWavePrewarmPolicy. 8 4 256 260 0 #f #t 0 0 0 5 1 0))
             (v-dum (antichain-prewarm-verify-verdict
                      AntichainWavePrewarmPolicy. 8 4 256 256 1 #f #t 0 0 0 5 1 0))
             (v-rec (antichain-prewarm-verify-verdict
                      AntichainWavePrewarmPolicy. 8 4 256 256 0 #f #t 0 4 0 5 1 0))
             (v-stl (antichain-prewarm-verify-verdict
                      AntichainWavePrewarmPolicy. 8 4 256 256 0 #f #t 1 0 0 8 1 0)))
        (check (antichain-prewarm-plan-admitted? p-moe) => #t)
        (check (antichain-prewarm-plan-dyadic-widths p-moe) => '(1 2 3 4 5 6 7 8))
        (check (antichain-prewarm-plan-requires-gdn-pool? p-moe) => #f)
        (check (antichain-prewarm-plan-admitted? p-gdn) => #t)
        (check (antichain-prewarm-plan-dyadic-widths p-gdn) => '(1 2 3 4 5 6 7 8))
        (check (antichain-prewarm-plan-requires-gdn-pool? p-gdn) => #t)
        (check (antichain-prewarm-verdict-admitted? v-ok)  => #t)
        (check (pair? (antichain-prewarm-verdict-observed-slots v-ok)) => #t)
        (check (antichain-prewarm-verdict-admitted? v-kv)  => #f)
        (check (antichain-prewarm-verdict-admitted? v-dum) => #f)
        (check (antichain-prewarm-verdict-admitted? v-rec) => #f)
        (check (antichain-prewarm-verdict-admitted? v-stl) => #f)))

    (test-case "Native POO inheritance: EpistemicZeroReprefillPipeline. inherits Laws 10-20"
      (check (.@ EpistemicZeroReprefillPipeline. zero-reprefill-multihop-focal-switch?) => #t)
      (check (.@ EpistemicZeroReprefillPipeline. gdn-recurrent-soundness-fenced?) => #t)
      (check (.@ EpistemicZeroReprefillPipeline. zero-cold-compile-mcone-prewarm?) => #t)
      (check (.@ EpistemicZeroReprefillPipeline. bank-sig-keyed-gdn-rewriter-tag?) => #t)
      ;; Inherited from Law 19 EpistemicCompactFocalPipeline. & Law 17/16 ancestors:
      (check (.@ EpistemicZeroReprefillPipeline. o-1-amortized-delta-chain?) => #t)
      (check (.@ EpistemicZeroReprefillPipeline. query-scoped-focal-isolation?) => #t)
      (check (procedure? (.@ EpistemicZeroReprefillPipeline. mount-aligned-resident-workspace!)) => #t)
      (check (procedure? (.@ EpistemicZeroReprefillPipeline. zero-reprefill-focal-switch-query!)) => #t)
      (check (procedure? (.@ EpistemicZeroReprefillPipeline. prewarm-mcone-widths!)) => #t)
      (check (procedure? (.@ EpistemicZeroReprefillPipeline. compact-delta-chain!)) => #t))))
