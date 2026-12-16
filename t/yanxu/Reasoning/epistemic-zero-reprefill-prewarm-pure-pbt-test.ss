;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Hermetic PBT for Constitutional Law 20 Zero-Reprefill Focal Switch &
;;; M-Cone Dyadic Prewarm Policy (`epistemic-zero-reprefill-prewarm-policy.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-zero-reprefill-prewarm-policy)

(export epistemic-zero-reprefill-prewarm-pure-pbt-test)

(def epistemic-zero-reprefill-prewarm-pure-pbt-test
  (test-suite "Constitutional Law 20: Pure Zero-Reprefill Focal Switch & Prewarm Policy PBT"

    (test-case "Alignment helpers and 32-token block-aligned multi-entity workspace layout"
      (check (super32-align-up-tokens 0) => 32)
      (check (super32-align-up-tokens -5) => 32)
      (check (super32-align-up-tokens 19) => 32)
      (check (super32-align-up-tokens 32) => 32)
      (check (super32-align-up-tokens 33) => 64)
      (check (super32-pad-token-count 19) => 13)
      (check (super32-pad-token-count 32) => 0)
      (let* ((ents '(("sec-a" 77 #f) ("sec-b" 95 #f) ("sec-c" 41 #f)))
             (lo   (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 ents 0 #f)))
        (check (aligned-resident-layout-plan-admitted? lo) => #t)
        (check (aligned-resident-layout-plan-reason lo) => 'aligned-resident-workspace-admitted)
        (check (aligned-resident-layout-plan-spine-end-tok lo) => 32)
        (check (aligned-resident-layout-plan-resident-len lo) => 288)
        (check (aligned-resident-layout-plan-total-blocks lo) => 9)
        (check (aligned-resident-layout-plan-defeated-mounted lo) => 0)
        (check (aligned-resident-layout-plan-unaligned-spans lo) => 0)
        (check (aligned-resident-layout-plan-shared-block-overlaps lo) => 0)
        (check (aligned-resident-layout-plan-summary-loss-tokens lo) => 0)
        (check (aligned-resident-layout-plan-prompt-injected? lo) => #f)
        (check (pair? (aligned-resident-layout-plan-observed-slots lo)) => #t))
      ;; Defeated zombie, prompt injection, and summary loss must all fail closed
      (let ((bad-z (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19
                     '(("sec-live" 40 #f) ("sec-dead" 50 #t)) 0 #f))
            (bad-p (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 '(("sec-live" 40 #f)) 0 #t))
            (bad-l (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 '(("sec-live" 40 #f)) 3 #f)))
        (check (aligned-resident-layout-plan-admitted? bad-z) => #f)
        (check (aligned-resident-layout-plan-reason bad-z) => 'defeated-zombie-in-resident-workspace-rejected)
        (check (aligned-resident-layout-plan-admitted? bad-p) => #f)
        (check (aligned-resident-layout-plan-reason bad-p) => 'prompt-injection-rejected)
        (check (aligned-resident-layout-plan-admitted? bad-l) => #f)))

    (test-case "Multi-hop Super32 switch, GDN fence, SWA window fence, and rejection reasons"
      (let* ((ents '(("sec-a" 77 #f) ("sec-b" 95 #f) ("sec-c" 41 #f)))
             (lo   (zero-reprefill-plan-aligned-layout
                     ZeroReprefillFocalSwitchPolicy. "__spine__" 19 ents 0 #f))
             (h1   (zero-reprefill-evaluate-switch
                     ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #t 5 1 #f 0 0))
             (h2   (zero-reprefill-evaluate-switch
                     ZeroReprefillFocalSwitchPolicy. lo '("sec-b") #f #t 5 2 #f 0 0))
             (gdn  (zero-reprefill-evaluate-switch
                     ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #t #t 8 2 #f 0 0))
             (sw-in (zero-reprefill-evaluate-switch
                      ZeroReprefillFocalSwitchPolicy. lo '("sec-b") #f #t 5 1 #t 1024 0))
             (lo-far (zero-reprefill-plan-aligned-layout
                       ZeroReprefillFocalSwitchPolicy. "__spine__" 19
                       '(("sec-far" 64 #f) ("sec-near" 1056 #f)) 0 #f))
             (sw-out (zero-reprefill-evaluate-switch
                       ZeroReprefillFocalSwitchPolicy. lo-far '("sec-near") #f #t 5 1 #t 1024 0))
             (bad-foc (zero-reprefill-evaluate-switch
                        ZeroReprefillFocalSwitchPolicy. lo '("missing") #f #t 5 1 #f 0 0))
             (bad-crt (zero-reprefill-evaluate-switch
                        ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #t 5 0 #f 0 0))
             (bad-s32 (zero-reprefill-evaluate-switch
                        ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #f 5 1 #f 0 0))
             (bad-drf (zero-reprefill-evaluate-switch
                        ZeroReprefillFocalSwitchPolicy. lo '("sec-a") #f #t 5 1 #f 0 7)))
        (check (zero-reprefill-switch-plan-dispatch-mode h1) => 'zero-reprefill-super32-switch)
        (check (zero-reprefill-switch-plan-focal-anchor-blocks h1) => '(1 2 3))
        (check (zero-reprefill-switch-plan-exclude-sibling-blocks h1) => '(4 5 6 7 8))
        (check (zero-reprefill-switch-plan-spine-block0-excluded? h1) => #f)
        (check (zero-reprefill-switch-plan-dispatch-mode h2) => 'zero-reprefill-super32-switch)
        (check (zero-reprefill-switch-plan-focal-anchor-blocks h2) => '(4 5 6))
        (check (zero-reprefill-switch-plan-dispatch-mode gdn) => 'isolated-cut-fallback)
        (check (zero-reprefill-switch-plan-reason gdn) => 'gdn-recurrent-soundness-fence-isolated-fallback)
        (check (zero-reprefill-switch-plan-dispatch-mode sw-in) => 'zero-reprefill-emmu-slab-switch)
        (check (zero-reprefill-switch-plan-reason sw-in) => 'swa-window-fence-emmu-slab-zero-reprefill)
        (check (zero-reprefill-switch-plan-dispatch-mode sw-out) => 'zero-reprefill-super32-switch)
        (check (zero-reprefill-switch-plan-admitted? bad-foc) => #f)
        (check (zero-reprefill-switch-plan-reason bad-foc) => 'focal-entity-not-in-resident-workspace)
        (check (zero-reprefill-switch-plan-admitted? bad-crt) => #f)
        (check (zero-reprefill-switch-plan-reason bad-crt) => 'lglobal-le-5-argmax-cert-floor-violated)
        (check (zero-reprefill-switch-plan-admitted? bad-s32) => #f)
        (check (zero-reprefill-switch-plan-reason bad-s32) => 'super32-hardware-mask-not-attached)
        (check (zero-reprefill-switch-plan-admitted? bad-drf) => #f)
        (check (zero-reprefill-switch-plan-reason bad-drf) => 'drafter-sibling-bleed-rejected)))

    (test-case "Antichain dyadic width cover, max-cap clamp, and post-wave verdict checks"
      (let ((p-moe (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '(8 4 0 -1) #f 5 1 0))
            (p-cap (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '(12 4) #f 5 1 4))
            (p-gdn (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '(12) #t 8 1 0))
            (p-emp (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '() #f 5 1 0))
            (p-crt (antichain-prewarm-compute-plan AntichainWavePrewarmPolicy. '(4) #f 5 0 0))
            (v-ok  (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #f #t 0 0 0 5 1 0))
            (v-kv  (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 257 0 #f #t 0 0 0 5 1 0))
            (v-dum (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 1 #f #t 0 0 0 5 1 0))
            (v-prm (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #t #t 0 0 0 5 1 0))
            (v-stl (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #f #f 0 0 0 5 1 0))
            (v-rec (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #f #t 0 1 0 5 1 0))
            (v-iw  (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #f #t 0 0 2 5 1 0))
            (v-crt (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #f #t 0 0 0 5 0 0))
            (v-nan (antichain-prewarm-verify-verdict
                     AntichainWavePrewarmPolicy. 8 8 256 256 0 #f #t 0 0 0 5 1 1)))
        (check (antichain-prewarm-plan-admitted? p-moe) => #t)
        (check (antichain-prewarm-plan-dyadic-widths p-moe) => '(1 2 3 4 5 6 7 8))
        (check (antichain-prewarm-plan-max-planned-width p-cap) => 4)
        (check (antichain-prewarm-plan-dyadic-widths p-cap) => '(1 2 3 4))
        (check (antichain-prewarm-plan-max-planned-width p-gdn) => 8)
        (check (antichain-prewarm-plan-requires-gdn-pool? p-gdn) => #t)
        (check (antichain-prewarm-plan-admitted? p-emp) => #f)
        (check (antichain-prewarm-plan-reason p-emp) => 'empty-antichain-wave-widths-rejected)
        (check (antichain-prewarm-plan-admitted? p-crt) => #f)
        (check (antichain-prewarm-plan-reason p-crt) => 'lglobal-le-5-argmax-cert-floor-violated)
        (check (antichain-prewarm-verdict-admitted? v-ok) => #t)
        (check (antichain-prewarm-verdict-reason v-kv) => 'prewarm-kv-pos-mutation-rejected)
        (check (antichain-prewarm-verdict-reason v-dum) => 'prewarm-dummy-decode-tokens-rejected)
        (check (antichain-prewarm-verdict-reason v-prm) => 'prompt-injection-rejected)
        (check (antichain-prewarm-verdict-reason v-stl) => 'stale-gdn-bank-handle-aliasing-rejected)
        (check (antichain-prewarm-verdict-reason v-rec) => 'cold-tape-recompile-after-prewarm-rejected)
        (check (antichain-prewarm-verdict-reason v-iw) => 'cold-tape-recompile-after-prewarm-rejected)
        (check (antichain-prewarm-verdict-reason v-crt) => 'lglobal-le-5-argmax-cert-floor-violated)
        (check (antichain-prewarm-verdict-reason v-nan) => 'nan-abort-rejected)
        (check (.@ ZeroReprefillFocalSwitchPolicy. gdn-soundness-fenced?) => #t)
        (check (.@ AntichainWavePrewarmPolicy. zero-cold-wave0-recompiles?) => #t)))))
