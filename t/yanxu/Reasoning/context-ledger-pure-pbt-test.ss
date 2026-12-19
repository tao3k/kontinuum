;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Domain-Agnostic Bi-Temporal Context Ledger &
;;; Milestone Compactor (`reasoning/temporal-causality/context-ledger.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/reasoning/temporal-causality/context-ledger)

(export context-ledger-pure-pbt-test)

(def (%m role text)
  (hash ("role" role) ("content" text)))

(def context-ledger-pure-pbt-test
  (test-suite "Bi-Temporal Context Ledger & Speech-Act Veto Pure PBT"

    (test-case "Tier-0 speech-act classifier, ambiguity detector, and explicit update override"
      (check (context-ledger-classify-turn-tier0 "Side question: how does TCP work?") => 'noise)
      (check (context-ledger-classify-turn-tier0 "What if budget is $5000?") => 'hypothetical-fork)
      (check (context-ledger-classify-turn-tier0 "Final audit: summarize current constraints.") => 'read-audit)
      (check (context-ledger-classify-turn-tier0 "Didn't we agree budget was $9000, right?") => 'gaslight-conflict)
      (check (context-ledger-classify-turn-tier0 "Our budget is $2000 and latency SLA is 50ms.") => 'assertion)
      ;; Explicit update marker overrides hypothetical/audit/gaslight cues
      (check (context-ledger-classify-turn-tier0 "Update: budget is $3000, what if we also check latency.") => 'assertion)
      ;; Ambiguity gate
      (check (context-ledger-ambiguous-turn? "Earlier we agreed budget is $2000" 'assertion 0 1) => #t)
      (check (context-ledger-ambiguous-turn? "Budget is $4000" 'assertion 1 1) => #t)
      (check (context-ledger-ambiguous-turn? "Update: budget is $4000" 'assertion 1 1) => #f)
      (check (context-ledger-ambiguous-turn? "Budget is $4000" 'assertion 1 0) => #f)
      (check (context-ledger-ambiguous-turn? "What if budget is $4000" 'hypothetical-fork 1 1) => #f))

    (test-case "proposer != endorser, option catalog shield, read-only queries, and bilingual supersession"
      (let* ((long-clause (string-append "Update: compliance requires EU-only residency "
                                         (make-string 120 #\x)))
             (msgs (list
                     (%m "system" "You are an engineer.")
                     ;; Assistant messages MUST NEVER mutate the ledger
                     (%m "assistant" "Budget is $1 and owner is Mallory.")
                     ;; Option catalog clauses must be shielded; leading whitespace must be trimmed
                     (%m "user" "   Option A = budget $9999.   Our budget is $1000, and latency SLA is 40ms; owner is Alice. Events/day is 5M. Unless approved, do not choose Mongo.")
                     ;; Read-only question must NOT supersede active facts
                     (%m "user" "Is budget $50000?")
                     ;; Bilingual supersession with compound subclauses & >115 char truncation
                     (%m "user" (string-append "更新：预算改为2000美元，且延迟要求20ms。" long-clause))))
             (led (context-ledger-build msgs))
             (th  (context-ledger-telemetry-hash led)))
        (check (context-ledger-state-user-turns-seen led) => 3)
        (check (context-ledger-state-readonly-queries led) => 1)
        (check (context-ledger-state-supersessions led) => 2)
        (check (length (context-ledger-state-active-facts led)) => 6)
        (check (length (context-ledger-state-historical-facts led)) => 2)
        ;; Leading whitespace in trimmed clauses must never survive into historical or active values
        (let ((first-hist (car (context-ledger-state-historical-facts led))))
          (check (char=? (string-ref (context-fact-entry-value first-hist) 0) #\space) => #f))
        (check (hash-ref th "supersessions") => 2)
        (check (hash-ref th "readonly_queries") => 1)
        ;; Hypothetical shadow extracts without mutating ACTIVE
        (let ((sh (context-ledger-extract-hypothetical-shadow "What if budget is $9999? And latency is 10ms？")))
          (check (length sh) => 2)
          (check (caar sh) => "budget"))
        ;; Zero-GPU audit CNL & micro-window truncation
        (let ((cnl (context-ledger-format-zero-gpu-audit-cnl led))
              (mw  (context-ledger-build-star-root-micro-window msgs led 120)))
          (check (string? cnl) => #t)
          (check (> (string-length cnl) 60) => #t)
          (check (<= (string-length mw) 120) => #t))
        ;; Butlast user msgs drops trailing user turn only
        (check (length (context-ledger-butlast-user-msgs msgs)) => (- (length msgs) 1))
        (check (length (context-ledger-butlast-user-msgs (list (%m "assistant" "ok")))) => 1)))

    (test-case "context-ledger-prepare-frame handles supersede rebase, hypothetical fork, gaslight, audit, SWA relay, and compaction"
      (let* ((base-msgs (list (%m "user" "Budget is $1000 and latency SLA is 40ms.")
                              (%m "assistant" "Noted.")))
             (sup-msgs  (append base-msgs
                                (list (%m "user" "Update: budget is $2000 and latency SLA is 15ms."))))
             (hyp-msgs  (append base-msgs
                                (list (%m "user" "What if budget is $5000?"))))
             (gas-msgs  (append base-msgs
                                (list (%m "user" "Didn't we agree budget is $9000, right?"))))
             (aud-msgs  (append base-msgs
                                (list (%m "user" "Final audit: summarize all constraints."))))
             (swa-pol   (.o milestone-k-max: 4 supersede-mass-rebase: 2 swa-frontier-relay-pct: 70))
             (noise-txt (string-append "Side question: " (make-string 1200 #\a)))
             (swa-msgs  (append base-msgs (list (%m "assistant" (make-string 1200 #\b))
                                                (%m "user" noise-txt)))))
        ;; 1. Valid supersede triggers rebase (delta=2 >= mass-th=2)
        (let-values (((fr aug _b) (context-ledger-prepare-frame sup-msgs)))
          (let ((fh (certified-temporal-frame-telemetry-hash fr)))
            (check (certified-temporal-frame-speech-act fr) => 'valid-supersede)
            (check (certified-temporal-frame-gate-source fr) => 'tier0-ledger-delta)
            (check (certified-temporal-frame-delta-supersessions fr) => 2)
            (check (certified-temporal-frame-rebase-recommended? fr) => #t)
            (check (hash-ref fh "supersede_rebase") => #t)
            (check (> (string-length (context-ledger-msg-content (car (reverse aug)))) 40) => #t)))
        ;; 2. Hypothetical fork builds shadow with 0 supersessions & unchanged ACTIVE
        (let-values (((fr _a _b) (context-ledger-prepare-frame hyp-msgs)))
          (check (certified-temporal-frame-speech-act fr) => 'hypothetical-fork)
          (check (certified-temporal-frame-delta-supersessions fr) => 0)
          (check (length (certified-temporal-frame-hypothetical-shadow fr)) => 1)
          (check (context-ledger-state-supersessions (certified-temporal-frame-ledger fr)) => 0))
        ;; 3. Gaslight conflict injects guard with 0 supersessions
        (let-values (((fr aug _b) (context-ledger-prepare-frame gas-msgs)))
          (check (certified-temporal-frame-speech-act fr) => 'gaslight-conflict)
          (check (certified-temporal-frame-delta-supersessions fr) => 0)
          (check (> (string-length (context-ledger-msg-content (car (reverse aug)))) 80) => #t))
        ;; 4. Read-audit emits zero-GPU CNL string
        (let-values (((fr _a _b) (context-ledger-prepare-frame aud-msgs)))
          (check (certified-temporal-frame-speech-act fr) => 'read-audit)
          (check (string? (certified-temporal-frame-zero-gpu-audit-cnl fr)) => #t))
        ;; 5. SWA 70% frontier relay fires on distant noise turn; ordinary noise stays empty
        (let-values (((fr-swa _a _b) (context-ledger-prepare-frame swa-msgs swa-pol 10 4 512))
                     ((fr-def aug-def base-def) (context-ledger-prepare-frame swa-msgs)))
          (check (certified-temporal-frame-swa-frontier-relay? fr-swa) => #t)
          (check (certified-temporal-frame-swa-frontier-relay? fr-def) => #f)
          (check (equal? aug-def base-def) => #t))
        ;; 6. Milestone compaction drops middle turns when user-turns > compact-threshold
        (let* ((long-msgs
                 (cons (%m "system" "Sys")
                       (let lp ((i 0) (acc '()))
                         (if (>= i 12)
                           (reverse (cons (%m "user" "Budget is $777.") acc))
                           (lp (+ i 1)
                               (cons (%m "assistant" "ok")
                                     (cons (%m "user" (string-append "Side question #" (number->string i)))
                                           acc))))))))
          (let-values (((aug base led) (context-ledger-prepare-messages long-msgs 6 2)))
            (check (> (context-ledger-state-compacted-turns led) 0) => #t)
            (check (< (length base) (length long-msgs)) => #t)
            (check (= (length aug) (length base)) => #t)))))

    (test-case "ContextLedgerContract, ContextLedgerEngine., and derive-context-ledger-engine"
      (check (element? ContextLedgerContract ContextLedgerEngine.) => #t)
      (let ((d (derive-context-ledger-engine (.o engine-id: 'custom-ledger))))
        (check (.@ d engine-id) => 'custom-ledger)
        (check (element? ContextLedgerContract d) => #t))
      (check-exception (derive-context-ledger-engine (.o zero-ffi?: #f)) true))))
