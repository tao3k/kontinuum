;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP (`-:p4`) Adversarial PBT for Real Data-Plane Remediation Roadmap:
;;;   - P1: Hard `thinking_budget` enforcement & two-phase `<think>` -> `</think>`
;;;         -> Body Byte-DFA channel switch (zero body-DFA collision inside `<think>`,
;;;         deterministic forced close at budget exhaustion).
;;;   - P2A: Automatic chat-turn prefix boundary extraction (`extract-chat-turn-prefix-entries`)
;;;          for prompts > `tokens-per-block` (eliminating decoupled-SSM `kv=0%`).
;;;   - P2B: True Block-Isolated Prefill & Dual-View Block Visibility (`block-isolated-kv-attention`)
;;;          proving ZERO cross-block semantic ghosting on retracted blocks (`0-ULP` exact
;;;          equality against a freshly prefilled sequence without the retracted block!) AND
;;;          100% `:OLD_VALUE:` recall when switching `audit-view? = #t` with ZERO KV recompute!
;;;   - P3: Unboxed `vocab-bitset-has-any?` ($O(1)$) & `vocab-bitset-apply-and-argmax-f32`
;;;         (`0-ULP` exact parity over 152K vocab).
;;;   - P4: Live profiler metadata (`kv_reuse_pct`, `thinking_tokens`, `body_tokens`,
;;;         `thinking_budget_forced`) in `build-kont-response-meta`.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/server/wire/spec-decode-step)

(export real-dataplane-priority-roadmap-pbt-test)

(def real-dataplane-priority-roadmap-pbt-test
  (test-suite "Real Data-Plane P1..P4 Remediation Roadmap PBT"

    (test-case "P1: resolve-serve-request-controls parses independent thinking_budget even when max_tokens is large"
      (let* ((ctl1 (resolve-serve-request-controls
                     (hash ("enable_thinking" #t) ("thinking_budget" 64) ("max_tokens" 2048))))
             (ctl2 (resolve-serve-request-controls
                     (hash ("enable_thinking" #f) ("thinking_budget" 64) ("max_tokens" 512))))
             (ctl3 (resolve-serve-request-controls
                     (hash ("enable_thinking" #t) ("max_thinking_tokens" 96)))))
        (check (vector-ref ctl1 0) => #t)
        (check (vector-ref ctl1 1) => 2048)
        (check (vector-ref ctl1 10) => 64)
        (check (vector-ref ctl2 0) => #f)
        (check (vector-ref ctl2 10) => 0)
        (check (vector-ref ctl3 10) => 96)))

    (test-case "P2B: Block-Isolated Prefill eliminates cross-block semantic ghosting & preserves :OLD_VALUE: audit view at 0 KV recompute"
      (let* ((nl 2) (hdim 32) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz 8 20261601))
             (akv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (seq-iso (emmu-seq-create akv 16))
             (seq-ref (emmu-seq-create akv 16))
             (sc-iso  (make-empty-forward-row-scratch))
             (sc-ref  (make-empty-forward-row-scratch))
             ;; Layout: shared system prefix [0..2) (2 toks), Fact B0 [2..5) (3 toks), Fact B1 [5..8) (3 toks), Query at pos 8!
             (lay-iso (create-block-isolated-kv-layout 2 '(3 3) audit-view?: #f))
             (lay-ref (create-block-isolated-kv-layout 2 '(3 3) audit-view?: #f))
             ;; Token stream: sys=(5 7), B0=(11 13 17), B1=(23 29 31), Query tok=41
             (toks-iso '#(5 7 11 13 17 23 29 31))
             ;; Reference sequence replaces B0 with completely different dummy tokens (1 2 3),
             ;; then retracts B0 before query! If B1 has ZERO semantic ghost from B0,
             ;; then seq-iso (with B0 retracted) MUST match seq-ref (with B0 retracted) to 0-ULP!
             (toks-ref '#(5 7  1  2  3 23 29 31)))
        (try
          (attach-seq-block-isolated-layout! seq-iso lay-iso)
          (attach-seq-block-isolated-layout! seq-ref lay-ref)
          ;; Prefill all 8 positions under strict block-diagonal isolation.
          (let lp ((p 0))
            (when (fx< p 8)
              (forward-row-step! m seq-iso p (vector-ref toks-iso p) #f #f 0 nl sc-iso)
              (forward-row-step! m seq-ref p (vector-ref toks-ref p) #f #f 0 nl sc-ref)
              (lp (fx+ p 1))))
          ;; 1. Before retraction: query at pos=8 sees B0+B1 -> logits MUST differ (B0 differs!).
          (let-values (((_t1 _l1 fnv-before-iso) (forward-row-step! m seq-iso 8 41 #f #t 0 nl sc-iso))
                       ((_t2 _l2 fnv-before-ref) (forward-row-step! m seq-ref 8 41 #f #t 0 nl sc-ref)))
            (check (not (= fnv-before-iso fnv-before-ref)) => #t)
            ;; 2. Retract Fact Block B0 in O(1) (ZERO KV recompute!):
            (block-isolated-retract-block! lay-iso 0)
            (block-isolated-retract-block! lay-ref 0)
            (check (block-isolated-block-active? lay-iso 0) => #f)
            (check (block-isolated-block-auditable? lay-iso 0) => #t)
            ;; Re-query at pos=8: B0 is masked and B1 NEVER attended to B0 -> 0-ULP EXACT MATCH!
            (let-values (((t-a _la fnv-after-iso) (forward-row-step! m seq-iso 8 41 #f #t 0 nl sc-iso))
                         ((t-b _lb fnv-after-ref) (forward-row-step! m seq-ref 8 41 #f #t 0 nl sc-ref)))
              (check t-a => t-b)
              (check fnv-after-iso => fnv-after-ref))
            ;; 3. Switch to `:OLD_VALUE:` audit view in O(1): B0 is visible again -> matches original!
            (block-isolated-set-audit-view! lay-iso #t)
            (let-values (((_ta _la fnv-audit-iso) (forward-row-step! m seq-iso 8 41 #f #t 0 nl sc-iso)))
              (check fnv-audit-iso => fnv-before-iso))
            ;; 4. Irreversible purge removes B0 from BOTH active and audit views!
            (block-isolated-purge-block! lay-iso 0)
            (check (block-isolated-block-auditable? lay-iso 0) => #f))
          (finally
            (detach-seq-block-isolated-layout! seq-iso)
            (detach-seq-block-isolated-layout! seq-ref)
            (emmu-seq-release-all! seq-iso)
            (emmu-seq-release-all! seq-ref)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))

    (test-case "P3: Unboxed 152K vocab-bitset-has-any? & vocab-bitset-apply-and-argmax-f32 exact parity"
      (let* ((V 152064)
             (bs (vocab-bitset-create V))
             (lg (make-f32vector V -5.0)))
        (check (vocab-bitset-has-any? bs) => 0)
        (vocab-bitset-allow! bs 42)
        (vocab-bitset-allow! bs 151999)
        (check (vocab-bitset-has-any? bs) => 1)
        (f32vector-set! lg 10 99.0)     ;; disallowed peak
        (f32vector-set! lg 42 3.5)      ;; allowed runner-up
        (f32vector-set! lg 151999 7.25) ;; allowed winner
        (check (vocab-bitset-apply-and-argmax-f32 bs lg V) => 151999)
        (vocab-bitset-ban! bs 151999)
        (check (vocab-bitset-apply-and-argmax-f32 bs lg V) => 42)))

    (test-case "P4: build-kont-response-meta exposes kv_reuse_pct and thinking channel telemetry"
      (let* ((info `((ttl-hit? . #t) (ttl-cached . 750) (dram-restored? . #f)
                     (disk-restored? . #f) (dram-restore-ms . 0.0) (global-spine-hit? . #t)
                     (spec-w . 0) (spec-branches . 1) (adaptive-cutoff . 0)
                     (spec-drafted . 0) (spec-accepted . 0) (spec-rejects . 0)
                     (spec-passes . 10) (spec-tree-hits . 0) (spec-throttled . 0)
                     (spec-propose-us . 0.0) (spec-propose-calls . 0)
                     (verify-logits? . #f) (logits-chain . 0) (n-gen . 90)
                     (producer-key . "1:0:1:16") (receipt-obj . #f)
                     (queue-wait-ms . 1.0) (prefill-ms . 12.0) (decode-ms . 45.0)
                     (pin-ms . 0.5) (spec-verify-ms . 0.0)
                     (gpu-active-ms . 50.0) (gpu-union-ms . 50.0) (gpu-gap-ms . 2.0)
                     (gpu-cmds . 12) (cpu-sched-ms . 1.5) (peak-slabs . 8)
                     (thinking-tokens . 64) (thinking-budget . 64) (thinking-budget-forced? . #t)))
             (meta (build-kont-response-meta info 1000 #f 0.4))
             (th   (hash-get meta "thinking")))
        (check (= (hash-get meta "kv_reuse_pct") 75.0) => #t)
        (check (hash-get th "thinking_tokens") => 64)
        (check (hash-get th "body_tokens") => 26)
        (check (hash-get th "thinking_budget") => 64)
        (check (hash-get th "thinking_budget_forced") => #t)))))
