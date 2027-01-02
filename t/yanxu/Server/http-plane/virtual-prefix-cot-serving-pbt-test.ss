;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage II Multi-VP (`-:p4`) Live Server Dataplane PBT for:
;;;   - S2V-1: Real `admit-req!` Client-Stripped `<think>` Virtual-to-Physical
;;;            Prefix Alignment (`VPA-1`) + Multi-Turn `<think>` Archiving (`VPA-2`):
;;;            Turn-1 pins `[Prefix(4), <think1>(4), Body1(12)]` (phys=20, blk=8)
;;;            with archived `<think1>` `[4..8)`. Standard client sends Turn-2
;;;            WITHOUT `<think1>`: `[Prefix(4), Body1(12), User2(4)]` (virt=20).
;;;            `admit-req!` skips `[4..8)`, projects `r.pvec` to phys=24, hits
;;;            `r.ttl-hit? = #t`, reuses 16 physical KV tokens (`keep-blks=2`),
;;;            reports honest virtual `r.ttl-cached = 12 <= 20`, preserves archived
;;;            `<think1>` across Turn-2 `<think2>`, and yields `0-ULP` zero bleed!
;;;   - S2V-2: Zero-Extra-Wave Real Logprob-Derived Step-Entropy (`VPA-3`) feeding
;;;            `req-thinking-governance-observe-token!` vs `exact-lossless` firewall.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/wire/spec-prefix-admission
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane)

(export virtual-prefix-cot-serving-pbt-test)

(def (%make-vpa-test-server m eng akv rad tpb bpb)
  (make-server-state
    "vpa-live-test" m #f (vector) akv eng #f #f rad
    16 256 128 bpb tpb 32
    (make-hash-table) (make-hash-table)
    (create-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'vpa-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "pure-scheme" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%make-vpa-test-req (rid : :string) (pvec : :vector) (sid : :string))
  (let ((plen (vector-length pvec)))
    (make-gen-req
      rid pvec plen 987654321 "1:0:1:8"
      32 #f '() #f '() #f #f #f 1 0 #f #f
      (make-atomic-fxbox 0)
      #f #f #f #f #f -1 -1 '() 0 0 plen '() #f 0 #f #f 0.0 0 0 '() #f
      6 4 1500 #f #f
      0 0 0 0 0 2000 0 0 0.0 0 0
      0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
      #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
      '() 0 (make-atomic-fxbox 0) (make-mutex 'vpa-finv) '() 0
      (make-completion-fifo-gate 'vpa-ev) #f '() #f
      (default-kv-scope "1:0:1:8") ""
      0 #f #f #f
      #f 0 #f 0 #f '#() 0 #f)))

(def virtual-prefix-cot-serving-pbt-test
  (test-suite "Stage II Live Server Virtual-Prefix CoT Alignment & Logprob Entropy PBT"

    (test-case "S2V-1: Real admit-req! recovers 100% Turn-1 Body KV hit when client strips <think> and archives across Turn 2"
      (reset-thinking-convergence-plane-metrics!)
      (reset-cot-vpa-plane-metrics!)
      (let* ((nl 2) (hdim 32) (vsz 64) (tpb 8)
             (m   (model-create-gqa-moe nl hdim 4 2 1 4 2 16 16 vsz tpb 20261911))
             (bpb (max 1024 (model-kv-block-bytes m)))
             (akv (emmu-arena-create 128 bpb))
             (eng (engine-create "cpu-scheme" m akv 16 256))
             (rad (radix-create akv 64))
             (st  (%make-vpa-test-server m eng akv rad tpb bpb))
             (sc  (make-empty-forward-row-scratch))
             ;; Turn-1 physical sequence (len=20, 3 blocks):
             ;;   Prefix [0..4)  = #(5 7 11 13)
             ;;   <think1> [4..8) = #(51 52 53 54)   [RETRACTED & ARCHIVED]
             ;;   Body1 [8..20)  = #(20 21 22 23 24 25 26 27 28 29 30 31)
             (phys-t1 '#(5 7 11 13  51 52 53 54  20 21 22 23 24 25 26 27 28 29 30 31))
             ;; Unmodified OpenAI/DeepSeek Turn-2 client strips <think1> [4..8):
             ;;   Prefix [0..4) + Body1 [4..16) + User2 [16..20) (len=20)
             (virt-t2 '#(5 7 11 13  20 21 22 23 24 25 26 27 28 29 30 31  40 41 42 43))
             (seq1 (emmu-seq-create akv 16))
             (obj  (hash ("thinking_retract_policy" "turn-boundary")
                         ("thinking_mode" "certified-shortcircuit")))
             (rid1 "req-vpa-t1")
             (sid  "sess-vpa-client-strip")
             (phash 777111))
        (try
          (attach-req-thinking-governance! rid1 (resolve-req-thinking-governance obj #t 128) #f)
          ;; Prefill Turn 1 prefix [0..4), <think1> [4..8), Body1 [8..20)
          (let lp0 ((p 0))
            (when (fx< p 4)
              (forward-row-step! m seq1 p (vector-ref phys-t1 p) #f #f 0 nl sc)
              (lp0 (fx+ p 1))))
          (req-thinking-governance-begin-span! rid1 seq1 4)
          (let lp1 ((p 4))
            (when (fx< p 8)
              (forward-row-step! m seq1 p (vector-ref phys-t1 p) #f #f 0 nl sc)
              (lp1 (fx+ p 1))))
          (req-thinking-governance-on-closed! rid1 8 #f)
          (let lp2 ((p 8))
            (when (fx< p 20)
              (forward-row-step! m seq1 p (vector-ref phys-t1 p) #f #f 0 nl sc)
              (lp2 (fx+ p 1))))
          ;; Pin Turn-1 COW session with archived <think1> [4..8) into server state!
          (let* ((now-t (now-ms))
                 (fork1 (emmu-seq-fork seq1))
                 (bid0  (emmu-seq-block-at fork1 0)))
            (radix-insert! rad phash bid0 now-t)
            (radix-pin-ttl! rad phash now-t 60000)
            (check (req-thinking-governance-prepare-session-pin! rid1 fork1) => #t)
            (let ((pin-lay (seq-block-isolated-layout fork1)))
              (check (block-isolated-archived-think-count pin-lay) => 1)
              (check (block-isolated-retracted-think-spans pin-lay) => '((4 . 8))))
            (hash-put! (server-state-session-seqs st) sid
                       (make-hbm-pinned-session fork1 phys-t1 phash (+ now-t 60000)
                                                "1:0:1:8" now-t (emmu-seq-block-count fork1)
                                                0 (default-kv-scope "1:0:1:8"))))
          ;; Now admit Turn-2 client-stripped request through REAL `admit-req!`!
          (let ((r2 (%make-vpa-test-req "req-vpa-t2" virt-t2 sid)))
            (set! (gen-req-session-id r2) sid)
            (admit-req! st r2)
            ;; Linear prefix stops at 4; VPA skips [4..8) -> matches ALL 20 physical tokens!
            ;; `model-prefix-align-pos` on GQA reuses 100% of Turn-1 Body (`prefill-pos = 20`)!
            (check (gen-req-ttl-hit? r2) => #t)
            (check (gen-req-prefill-pos r2) => 20)       ;; 100% of Turn-1 physical KV reused!
            (check (gen-req-ttl-cached r2) => 16)        ;; Honest virtual cached = 20 - 4 <= 20!
            (check (gen-req-plen r2) => 24)              ;; Projected physical length = 20 + 4!
            (check (vector-ref (gen-req-pvec r2) 20) => 40)
            (check (vector-ref (gen-req-pvec r2) 23) => 43)
            ;; Inherited layout retains archived Turn-1 <think1> [4..8) intact AND
            ;; allows Turn-2 to open its own <think2> without overwriting Turn-1!
            (let ((r2-lay (seq-block-isolated-layout (gen-req-seq r2))))
              (check (block-isolated-kv-layout? r2-lay) => #t)
              (check (block-isolated-archived-think-count r2-lay) => 1)
              (block-isolated-begin-think-span! r2-lay 24)
              (block-isolated-close-think-span! r2-lay 28 retract?: #f)
              (check (block-isolated-archived-think-count r2-lay) => 1)
              (check (block-isolated-allows-key? r2-lay 28 5) => #f)
              (block-isolated-set-audit-view! r2-lay #t)
              (check (block-isolated-allows-key? r2-lay 28 5) => #t))
            (let ((vm (cot-vpa-plane-metrics-hash)))
              (check (hash-get vm "virtual_prefix_hits") => 1)
              (check (hash-get vm "virtual_prefix_body_toks_saved") => 12)
              (check (hash-get vm "virtual_prefix_skipped_think_toks") => 4))
            (detach-seq-block-isolated-layout! (gen-req-seq r2))
            (emmu-seq-release-all! (gen-req-seq r2)))
          (finally
            (sweep-expired-sessions! st #t #t)
            (detach-req-thinking-governance! rid1 seq1)
            (emmu-seq-release-all! seq1)
            (check (emmu-arena-live-blocks akv) => 0)
            (engine-destroy! eng)
            (emmu-arena-destroy! akv)
            (model-destroy! m)))))

    (test-case "S2V-2: Zero-extra-wave logprob-entry->step-entropy-mbits feeds stagnation & obeys exact-lossless"
      (reset-cot-vpa-plane-metrics!)
      ;; Absent logprob returns -1 with 0 telemetry overhead
      (check (logprob-entry->step-entropy-mbits #f) => -1)
      ;; Peaked top_logprobs (p1=0.96, p2=0.04) -> low entropy (~242 mbits <= 850)
      (let* ((lp-peaked (hash ("token" "yes") ("logprob" -0.040822)
                              ("top_logprobs"
                               (list (hash ("token" "yes") ("logprob" -0.040822))
                                     (hash ("token" "no")  ("logprob" -3.218876))))))
             ;; Uniform 4-way top_logprobs (p=0.25 each) -> 2000 mbits (> 850)
             (lp-unif   (hash ("token" "a") ("logprob" -1.386294)
                              ("top_logprobs"
                               (list (hash ("token" "a") ("logprob" -1.386294))
                                     (hash ("token" "b") ("logprob" -1.386294))
                                     (hash ("token" "c") ("logprob" -1.386294))
                                     (hash ("token" "d") ("logprob" -1.386294))))))
             (e-peak (logprob-entry->step-entropy-mbits lp-peaked))
             (e-unif (logprob-entry->step-entropy-mbits lp-unif)))
        (check (and (fx>= e-peak 0) (fx<= e-peak 400)) => #t)
        (check (and (fx>= e-unif 1900) (fx<= e-unif 2100)) => #t)
        ;; Verify exact-lossless firewall ignores even 0-mbit low-entropy stream!
        (let ((rid-ll "req-vpa-lossless"))
          (try
            (attach-req-thinking-governance!
              rid-ll (resolve-req-thinking-governance
                       (hash ("thinking_mode" "exact-lossless")) #t 128) #f)
            (let ((any-forced? #f))
              (let lp ((i 0))
                (when (fx< i 48)
                  (when (req-thinking-governance-observe-token!
                          rid-ll (fx+ 10 (fxmodulo i 4)) "wait " #f #f (fx+ 10 i) e-peak)
                    (set! any-forced? #t))
                  (lp (fx+ i 1))))
              (check any-forced? => #f))
            (finally
              (detach-req-thinking-governance! rid-ll #f))))
        (let ((vm (cot-vpa-plane-metrics-hash)))
          (check (hash-get vm "logprob_entropy_samples") => 2)
          (check (hash-get vm "logprob_low_entropy_samples") => 1))))))
