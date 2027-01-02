;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Counterexample Tests for 1000M-Scale ICS
;;; Multi-Turn KV Cache Preservation, Append-Only Delta Mounting, O(|qterms|)
;;; Inverted Postings Retrieval, Multi-Branch LRU Isolation, Clean Pre-Thinking
;;; SWA Slab Spilling & EF-9 Episodic Reasoning Memory (`ICM-1..6`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-kv-memory-policy
                 ics-kv-continue-ring-cap
                 ics-delta-append-admissible?
                 ics-delta-select-new-ids
                 ics-delta-preserve-turn0-mode
                 ics-inverted-term-idf-weight
                 ics-branch-cache-key-match?
                 ics-branch-lru-evict-needed?
                 ics-kv-clean-spill-prefix-len
                 ics-episodic-memory-mode
                 ics-stratum-boundary-retokenize-needed?
                 ics-prompt-is-folded-archive?
                 ics-anchor-turn-index
                 ics-hysteresis-low-budget
                 ics-hysteresis-select-keep-watermark
                 chat-ics-kv-memory-spec-valid?
                 ChatIcsKvMemorySpec.
                 validate-chat-ics-kv-memory-spec!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 ics-bkl-mode-b-max-layer-misses)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl mg-parse-turns-wire)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/ics-inverted-index
                 ics-utf8-byte-length ics-fast-est-toks ics-extract-query-terms)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding
                 create-slot-emmu-org-gql-state
                 slot-emmu-org-gql-close!
                 slot-emmu-org-gql-prepare-turns!
                 slot-emmu-encode-turns-wire
                 slot-emmu-org-gql-stats))

(export chat-ics-kv-memory-pbt-test)

(def (%make-three-needle-doc (n-sections : :fixnum))
  (let lp ((i 0) (acc '()))
    (if (fx>= i n-sections)
      (apply string-append (reverse acc))
      (let ((body
              (cond
                ((fx= i 5)
                 "Quarterly vault rotation protocol: the primary alpha authorization cipher is EMERALD-FALCON-9472 for enclave zero.\n")
                ((fx= i 25)
                 "Cryogenic cooling telemetry audit: the secondary beta pressure interlock code is SAPPHIRE-ORCA-3819 in manifold B.\n")
                ((fx= i 45)
                 "Orbital beacon synchronization manifest: the tertiary gamma recovery token is OBSIDIAN-LYNX-6104 on relay seven.\n")
                (else
                 (string-append
                   "Routine operational telemetry log entry " (number->string i)
                   ": nominal thermal baseline, standard packet forwarding, periodic heartbeat verified, zero anomalies observed across subsystems.\n")))))
        (lp (fx+ i 1)
            (cons (string-append "* Section " (number->string i) " Operational Log\n"
                                 body body body "\n")
                  acc))))))

(def chat-ics-kv-memory-pbt-test
  (test-suite "chat-ics-kv-memory-pbt-test"
    (test-case "L1 JSON-Prototype ChatIcsKvMemorySpec valid within Lean 4 bounds"
      (check (validate-chat-ics-kv-memory-spec! ChatIcsKvMemorySpec.) => #t)
      (check (chat-ics-kv-memory-spec-valid?
               (.@ ChatIcsKvMemorySpec. max-delta-sections-per-turn)
               (.@ ChatIcsKvMemorySpec. max-branch-roots)
               (.@ ChatIcsKvMemorySpec. max-episodic-turns)
               (.@ ChatIcsKvMemorySpec. max-episodic-inject)
               (.@ ChatIcsKvMemorySpec. max-episodic-summary-chars)
               (.@ ChatIcsKvMemorySpec. max-cold-anchor-turns)
               (.@ ChatIcsKvMemorySpec. delta-ring-headroom-pct)
               (.@ ChatIcsKvMemorySpec. max-single-slab-mib)
               (.@ ChatIcsKvMemorySpec. max-slab-host-pool-mib))
             => #t)
      ;; Out-of-bounds spec rejected
      (check (chat-ics-kv-memory-spec-valid? 0 8 8 2 96 6 15 384 768) => #f)
      (check (chat-ics-kv-memory-spec-valid? 2 8 8 5 96 6 15 384 768) => #f)
      (check (chat-ics-kv-memory-spec-valid? 2 8 8 2 96 6 15 64 768) => #f)
      ;; ICM-7a/7d guards
      (check (ics-prompt-is-folded-archive? "* [Folded L1 Range s0..s10 (10 sections archived in EMUU-KV)]") => #t)
      (check (ics-prompt-is-folded-archive? "Write 3 sections: 1. Intro 2. Body 3. Conclusion") => #f)
      (check (ics-bkl-mode-b-max-layer-misses 30 53 128 39322 3) => 6)
      (check (ics-bkl-mode-b-max-layer-misses 30 53 128 52431 3) => 3))

    (test-case "RED-NEG-ICM-2 & ICM-3 & ICM-4 & ICM-5 & ICM-6 pure policy refutations"
      ;; [RED-NEG-ICM-2]: Deduplicated delta selection & boilerplate IDF=0
      (check (ics-delta-select-new-ids '("s0" "s5") '("s5" "s25" "s25" "s45" "s60") 2)
             => '("s25" "s45"))
      (check (ics-inverted-term-idf-weight 80 100 7 60) => 0)
      (check (fx> (ics-inverted-term-idf-weight 1 100 7 60) 0) => #t)
      ;; [RED-NEG-ICM-3]: Clean pre-thinking SWA spill boundary
      (check (ics-kv-clean-spill-prefix-len #f 1700 1500 1024 96 2 32) => 1500)
      (check (ics-kv-clean-spill-prefix-len #t 1700 1500 1024 96 2 32) => 1700)
      (check (ics-kv-clean-spill-prefix-len #f 800 700 1024 96 2 32) => 800)
      ;; [RED-NEG-ICM-4]: Episodic zero-bloat when live, bounded <= 2 when evicted
      (let-values (((m0 n0) (ics-episodic-memory-mode #f 8 #t 4 2)))
        (check m0 => 'live-kv-sufficient)
        (check n0 => 0))
      (let-values (((m1 n1) (ics-episodic-memory-mode #t 8 #t 0 5)))
        (check m1 => 'anaphoric-inject)
        (check n1 => 2))
      (let-values (((m2 n2) (ics-episodic-memory-mode #t 8 #f 0 2)))
        (check m2 => 'cut-sufficient-skip)
        (check n2 => 0))
      ;; [RED-NEG-ICM-5]: Ring ceiling overflow triggers atomic compaction
      (check (ics-kv-continue-ring-cap 8192 15) => 6964)
      (check (ics-delta-preserve-turn0-mode #t #f 1 6850 200 128 8192 0 2 15) => 'atomic-reproject-compact)
      (check (ics-delta-preserve-turn0-mode #t #f 1 2000 200 128 8192 0 2 15) => 'append-only-delta)
      (check (ics-delta-preserve-turn0-mode #t #f 0 2000 0 128 8192 0 2 15) => 'exact-prefix-reuse)
      ;; [RED-NEG-ICM-6]: Cross-epoch / cross-tenant branch isolation & warm anchor skip
      (check (ics-branch-cache-key-match? "rootA" 1 0 "rootA" 2 0) => #f)
      (check (ics-branch-cache-key-match? "rootA" 1 0 "rootA" 1 3) => #f)
      (check (ics-branch-cache-key-match? "rootA" 1 0 "rootA" 1 0) => #t)
      (check (ics-stratum-boundary-retokenize-needed? 1200 6 6) => #f)
      (check (ics-stratum-boundary-retokenize-needed? 0 4 6) => #t))

    (test-case "ICM-1/2/3/4 End-to-End Multi-Turn 3-Needle Append-Only KV Preservation & Branch Switch"
      (let* ((st  (create-slot-emmu-org-gql-state 128))
             (doc (%make-three-needle-doc 55))
             (t0  (string-append doc "\nWhat is the primary alpha authorization cipher in the vault rotation protocol?"))
             (a1  "The primary alpha authorization cipher is EMERALD-FALCON-9472.")
             (q2  "Repeat the exact alpha authorization cipher and explain why enclave zero rotates it.")
             (a2  "EMERALD-FALCON-9472 protects enclave zero via periodic vault rotation.")
             (q3  "Now check the cryogenic cooling telemetry audit: what is the secondary beta pressure interlock code?")
             (a3  "The secondary beta pressure interlock code is SAPPHIRE-ORCA-3819.")
             (q4  "Combine both the alpha cipher and the beta interlock code, and now also find the orbital beacon tertiary gamma recovery token."))
        (dynamic-wind
          void
          (lambda ()
            ;; Turn 1 (Cold Fold): must mount Needle A (EMERALD-FALCON-9472) and preserve question verbatim.
            (let-values (((w1 _f1 _m1)
                          (slot-emmu-org-gql-prepare-turns!
                            st (slot-emmu-encode-turns-wire (list (cons "user" t0))) 8192 #f)))
              (let ((ts1 (mg-parse-turns-wire w1)))
                (check (length ts1) => 1)
                (check (and (str-find-sub (cdar ts1) "EMERALD-FALCON-9472") #t) => #t)
                (let ((turn0-folded (cdar ts1)))
                  ;; Turn 2 (Same-Cut Follow-Up): Turn 0 MUST be 100% byte-identical -> 100% KV LCP!
                  (let-values (((w2 _f2 _m2)
                                (slot-emmu-org-gql-prepare-turns!
                                  st (slot-emmu-encode-turns-wire
                                       (list (cons "user" t0) (cons "assistant" a1) (cons "user" q2)))
                                  8192 #f)))
                    (let ((ts2 (mg-parse-turns-wire w2)))
                      (check (length ts2) => 3)
                      (check (string=? (cdar ts2) turn0-folded) => #t)))
                  ;; Turn 3 (Cross-Section Drill-Down for Needle B):
                  ;; Turn 0 MUST STILL be 100% byte-identical (`ICM-1`), while Needle B arrives as `[ICS Focal Delta]` on Turn 3!
                  (let-values (((w3 _f3 _m3)
                                (slot-emmu-org-gql-prepare-turns!
                                  st (slot-emmu-encode-turns-wire
                                       (list (cons "user" t0) (cons "assistant" a1)
                                             (cons "user" q2) (cons "assistant" a2)
                                             (cons "user" q3)))
                                  8192 #f)))
                    (let ((ts3 (mg-parse-turns-wire w3)))
                      (check (length ts3) => 5)
                      (check (string=? (cdar ts3) turn0-folded) => #t)
                      (check (and (str-find-sub (cdr (list-ref ts3 4)) "[ICS Focal Delta]") #t) => #t)
                      (check (and (str-find-sub (cdr (list-ref ts3 4)) "SAPPHIRE-ORCA-3819") #t) => #t)
                      (let ((turn3-rendered (cdr (list-ref ts3 4))))
                        ;; Turn 4 (Topic Switch to unrelated OS chat, then RETURN to Doc A with Turn 4 asking Needle C!):
                        ;; Branch pool (`ICM-3`) MUST preserve Doc A's exact Turn 0 + Turn 3 delta journal!
                        (slot-emmu-org-gql-prepare-turns!
                          st (slot-emmu-encode-turns-wire (list (cons "user" "Explain Linux epoll vs kqueue."))) 8192 #f)
                        (let-values (((w4 _f4 _m4)
                                      (slot-emmu-org-gql-prepare-turns!
                                        st (slot-emmu-encode-turns-wire
                                             (list (cons "user" t0) (cons "assistant" a1)
                                                   (cons "user" q2) (cons "assistant" a2)
                                                   (cons "user" q3) (cons "assistant" a3)
                                                   (cons "user" q4)))
                                        8192 #f)))
                          (let* ((ts4 (mg-parse-turns-wire w4))
                                 (stats (slot-emmu-org-gql-stats st)))
                            (check (length ts4) => 7)
                            ;; Turn 0 AND Turn 3 replayed 100% byte-identically across full topic switch!
                            (check (string=? (cdar ts4) turn0-folded) => #t)
                            (check (string=? (cdr (list-ref ts4 4)) turn3-rendered) => #t)
                            ;; Needle C arrives as fresh delta on Turn 4 without duplicating Needle B!
                            (check (and (str-find-sub (cdr (list-ref ts4 6)) "OBSIDIAN-LYNX-6104") #t) => #t)
                            (check (not (str-find-sub (cdr (list-ref ts4 6)) "SAPPHIRE-ORCA-3819")) => #t)
                            ;; Telemetry confirms append-only mounts, branch cache hits, inverted index & 1000M v2p bounds
                            (check (fx> (cdr (assq 'delta-append-mounts stats)) 0) => #t)
                            (check (fx> (cdr (assq 'branch-cache-hits stats)) 0) => #t)
                            (check (fx> (cdr (assq 'inverted-queries stats)) 0) => #t)
                            (check (cdr (assq 'v2p-bounded? stats)) => #t))))))))))
          (lambda () (slot-emmu-org-gql-close! st)))))

    (test-case "Zero-allocation UTF-8 byte length matches string->utf8 on ASCII and CJK"
      (let ((samples '("hello world" "审计日志 EMERALD-FALCON-9472" "αβγδε 1000M EMMU-KV 🚀")))
        (for-each
          (lambda (s)
            (check (ics-utf8-byte-length s) => (u8vector-length (string->utf8 s)))
            (check (fx>= (ics-fast-est-toks s) 1) => #t))
          samples)
        (let ((ts (ics-extract-query-terms "EMERALD-FALCON-9472 审计日志")))
          (check (and (member "emerald-falcon-9472" ts) #t) => #t)
          (check (and (member "falcon" ts) #t) => #t)
          (check (and (member "审计" ts) #t) => #t))))

    (test-case "ICM-7: Anchor-Pinned Hysteresis Compaction Prevents S1 Turn 4..6 Prefix Thrashing (Lean Thm 23)"
      ;; 1. Anchor turn index pins Turn 1 under system prompts, Turn 0 otherwise!
      (check (ics-anchor-turn-index "system" 8) => 1)
      (check (ics-anchor-turn-index "user" 8) => 0)
      (check (ics-anchor-turn-index "system" 1) => 0)
      ;; 2. Hysteresis low-budget = 60% of budget (5734 -> 3440), leaving 40% free append headroom!
      (check (ics-hysteresis-low-budget 5734 60) => 3440)
      ;; 3. Exact live Wave 6 S1 Turn 4 overflow -> compaction jump once, then Turns 5 & 6 hit ZERO eviction!
      (let ((tv4 (vector 160 1400 40 1600 40 1600 40 1680)))
        (let-values (((wm4 comp4?) (ics-hysteresis-select-keep-watermark 0 1 8 tv4 5734 60)))
          (check comp4? => #t)
          ;; Watermark jumps past early middle turns (`wm4 = 6`), keeping sys(160)+anchor(1400)+tail(1720)=3280 <= 3440!
          (check wm4 => 6)
          ;; Turn 5 appends (+40 asst, +750 delta) -> active = 3280 + 790 = 4070 <= 5734 -> ZERO eviction (`comp5? = #f`)!
          (let ((tv5 (vector 160 1400 40 1600 40 1600 40 1680 40 750)))
            (let-values (((wm5 comp5?) (ics-hysteresis-select-keep-watermark wm4 1 10 tv5 5734 60)))
              (check comp5? => #f)
              (check wm5 => wm4)
              ;; Turn 6 appends another (+40, +750) -> active = 4860 <= 5734 -> STILL ZERO eviction (`comp6? = #f`)!
              (let ((tv6 (vector 160 1400 40 1600 40 1600 40 1680 40 750 40 750)))
                (let-values (((wm6 comp6?) (ics-hysteresis-select-keep-watermark wm5 1 12 tv6 5734 60)))
                  (check comp6? => #f)
                  (check wm6 => wm4))))))))))
