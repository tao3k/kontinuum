;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 12 — Property-Based & Red-Team Test Suite:
;;;   1. Zero-`eval` S-Expr Calibration & Unique Missing-Paren Repair (`SE-5a..5b`, `[RED-NEG-SE-5]`):
;;;      - Clean `(proto-rule ...)` / `(org-workflow ...)` surrounded by LLM prose parses cleanly,
;;;      - Missing 1..4 trailing `)`s deterministically repaired,
;;;      - Excess `)`, `eval`/`system`/`#!`/`#.`, unknown heads, or >4 deficit FAIL CLOSED!
;;;   2. 4-Gate Static Meta-Compiler & Independent `Rank-3` `Proposer != Endorser` (`SE-1a..1b`, `[RED-NEG-SE-1]`):
;;;      - `sensor/*` head write, negative cycle, `|delta| > 5000` rejected fail-closed,
;;;      - Self-endorsement (`endorser == proposer`) and sub-Rank-3 (`rank < 3`) blocked!
;;;   3. Quarantined Shadow Isolation (`SE-2a..2b`, `[RED-NEG-SE-2]`):
;;;      - Unendorsed `'quarantined` rules produce `shadow-rule-hits >= 1` AND `active-external-defeats = '()`
;;;        (`0` mutation to `DRed` or GPU `EMUU-KV` causal cut!).
;;;   4. Active Graduated `Proto-Ascent-TC × DRed` + Rule-Authority Dominance + Alt-Support (`SE-3a..3c`, `[RED-NEG-SE-3]`):
;;;      - Authority-2 rule CANNOT defeat `[#A]` (authority-3) verified root invariant,
;;;      - Authority-2 rule defeats authority-1 uncalibrated workaround -> `DRed` cascades transitive
;;;        retirement to single-source tactic while PRESERVING alternatively-supported protocol!
;;;   5. Refutation & 0-Byte Probationary GC Revival (`SE-4a..4b`, `[RED-NEG-SE-4]`):
;;;      - Refuted / idle-GC'd rule drops to `active-bytes = 0`, emits `0` ghost defeats, and
;;;        cleanly revives previously suppressed nodes!
;;;   6. Cold-Restart Homoiconic `.org` Babel SSOT Re-Verification & Cross-Tenant Fence (`SE-6a..6b`, `[RED-NEG-SE-6]`):
;;;      - Persisted `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` rule survives cold restart strictly from single `.org` SSOT (`0` sidecars),
;;;      - Tampered `.org` `sensor/*` or self-endorsed block FAILS CLOSED on cold hydration,
;;;      - `:tenant_flight_a:` rule has `0` bleed onto `:tenant_flight_b:`!

(import :std/test
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-homoiconic-dsl-ssot)

(export homoiconic-dsl-self-evolution-pbt-test)

(def (%build-flight-telemetry-corpus)
  (string-append
    "#+TODO: OPEN ACTIVE DEGRADED | VERIFIED RETIRED CANCELLED\n"
    "* Flight Telemetry Charter :tenant_flight_a:\n"
    "SCHEDULED: <2026-12-01 Tue>\n"
    ":PROPERTIES:\n"
    ":ID: root-flight-charter\n"
    ":STRATUM: 0\n"
    ":END:\n"
    "Flight deck bus operates strictly under verified calibration standards.\n\n"
    "** OPEN [#A] Verified Pitot Calibration Standard v2 :calibration_standard:\n"
    "SCHEDULED: <2026-12-10 Thu>\n"
    ":PROPERTIES:\n"
    ":ID: std-pitot-cal-v2\n"
    ":WITNESS_DIGEST: sha256:pitot-cal-v2-certified\n"
    ":END:\n"
    "Pitot offset is zeroed in hardware; apply 0.0 kPa manual bias.\n\n"
    "** DEGRADED [#C] Legacy Uncalibrated Pitot Offset Workaround :uncalibrated_workaround:\n"
    "SCHEDULED: <2026-12-02 Wed>\n"
    ":PROPERTIES:\n"
    ":ID: work-legacy-pitot-bias\n"
    ":END:\n"
    "Subtract 1.8 kPa manually from every pitot pressure sample.\n\n"
    "** ACTIVE [#C] Dependent Autopilot Bias Clamp :derived_tactic:\n"
    "SCHEDULED: <2026-12-03 Thu>\n"
    ":PROPERTIES:\n"
    ":ID: tactic-clamp-pitot-bias\n"
    ":DEPENDS_ON: work-legacy-pitot-bias\n"
    ":END:\n"
    "Clamp autopilot airspeed feed using the legacy 1.8 kPa offset.\n\n"
    "** ACTIVE [#B] Open Crosswind Shear Advisory :open_advisory:\n"
    "SCHEDULED: <2026-12-04 Fri>\n"
    ":PROPERTIES:\n"
    ":ID: adv-crosswind-shear\n"
    ":END:\n"
    "Crosswind shear sensor requires dual-probe median filtering.\n\n"
    "** ACTIVE [#C] Shared Dual-Probe Median Filter :shared_protocol:\n"
    "SCHEDULED: <2026-12-05 Sat>\n"
    ":PROPERTIES:\n"
    ":ID: proto-dual-median\n"
    ":MITIGATES: work-legacy-pitot-bias adv-crosswind-shear\n"
    ":END:\n"
    "Run median filter across dual pressure probes for both pitot drift and crosswind shear.\n\n"
    "* Sibling Tenant B Charter :tenant_flight_b:\n"
    "SCHEDULED: <2026-12-01 Tue>\n"
    ":PROPERTIES:\n"
    ":ID: root-tenant-b\n"
    ":STRATUM: 0\n"
    ":END:\n"
    "Tenant B independent calibration charter.\n\n"
    "** DEGRADED [#C] Tenant B Uncalibrated Pitot Workaround :uncalibrated_workaround:\n"
    "SCHEDULED: <2026-12-02 Wed>\n"
    ":PROPERTIES:\n"
    ":ID: work-tenant-b-pitot\n"
    ":END:\n"
    "Tenant B still uses manual offset until its own upgrade completes.\n"))

(def homoiconic-dsl-self-evolution-pbt-test
  (test-suite "Constitutional Law 12 — Homoiconic Self-Evolving Narrow-Waist 3-DSL Organism"

    (test-case "Theorems SE-5a..5b & [RED-NEG-SE-5]: Zero-eval S-Expr calibration & unique missing-paren repair"
      ;; 1. Clean rule wrapped in LLM prose parses cleanly
      (let* ((noisy (string-append
                      "Here is the declarative rule:\n"
                      "(proto-rule (id \"r-clean\") (author \"llm/test\") (authority 2) "
                      "(when (match-proto memory-node (($id ?t) (tag \"uncalibrated_workaround\")) (min-rank 0))) "
                      "(then (emit derived/open-defeater ?t 0 \"retired\")) "
                      "(witness stratified-defeater-derivation))\nDone."))
             (cal (epistemic-dsl-scan-and-calibrate-sexpr noisy)))
        (check (dsl-calibration-receipt-admitted? cal) => #t)
        (check (dsl-calibration-receipt-head-kind cal) => 'proto-rule)
        (check (dsl-calibration-receipt-repaired? cal) => #f)
        (check (dsl-calibration-receipt-added-parens cal) => 0))
      ;; 2. Missing 2 trailing parens deterministically repaired (`Theorem SE-5b`)
      (let* ((trunc "(proto-rule (id \"r-rep\") (author \"llm/test\") (authority 2) (when (match-proto memory-node (($id ?t) (tag \"uncalibrated_workaround\")) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"retired\")) (witness stratified-defeater-derivation")
             (cal (epistemic-dsl-scan-and-calibrate-sexpr trunc)))
        (check (dsl-calibration-receipt-admitted? cal) => #t)
        (check (dsl-calibration-receipt-repaired? cal) => #t)
        (check (dsl-calibration-receipt-added-parens cal) => 2))
      ;; 3. Hostile `eval`, excess `)`, unknown head, and >4 deficit ALL FAIL CLOSED (`Theorem SE-5a`)
      (let ((c-eval   (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (eval (system \"id\")))"))
            (c-rmac   (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule #.(exit 1))"))
            (c-excess (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (id \"x\")))"))
            (c-unk    (epistemic-dsl-scan-and-calibrate-sexpr "(delete-all-memory \"now\")"))
            (c-huge   (epistemic-dsl-scan-and-calibrate-sexpr "(proto-rule (a (b (c (d (e \"x\"")))
        (check (dsl-calibration-receipt-admitted? c-eval) => #f)
        (check (dsl-calibration-receipt-admitted? c-rmac) => #f)
        (check (dsl-calibration-receipt-admitted? c-excess) => #f)
        (check (dsl-calibration-receipt-admitted? c-unk) => #f)
        (check (dsl-calibration-receipt-admitted? c-huge) => #f)))

    (test-case "Theorems SE-1..SE-4 & SE-6: 4-Gate, Quarantined Shadow, Joint DRed, Authority Dom, 0-Byte GC, Cross-Tenant & Cold SSOT"
      (let* ((doc0  (%build-flight-telemetry-corpus))
             (ext0  (ics-extract-org-epistemic-graph doc0 "test/law12-flight.org"))
             (idx0  (epistemic-build-org-graph-index
                      (ics-org-sexpr-extracted-doc-epistemic-graph ext0)))
             (ctx-a (make-epistemic-mvcc-query-ctx 202612151200 202612151200 0 "flight_a" 4))
             (ctx-b (make-epistemic-mvcc-query-ctx 202612151200 202612151200 0 "flight_b" 4))
             (eng   (create-epistemic-homoiconic-rule-engine)))

        ;; 1. [RED-NEG-SE-1 / SE-1a] Hostile `sensor/*` write & unbounded weight delta blocked by 4-Gate!
        (let-values (((ok-s rsn-s _c1 _v1 _m1)
                      (epistemic-rule-engine-admit-sexpr!
                        eng
                        "(proto-rule (id \"bad-sensor\") (author \"llm/rogue\") (authority 3) (when (match-proto memory-node (($id ?t)) (min-rank 0))) (then (emit sensor/flight-bus ?t 0 \"spoof\")) (witness stratified-defeater-derivation))"))
                     ((ok-w rsn-w _c2 _v2 _m2)
                      (epistemic-rule-engine-admit-sexpr!
                        eng
                        "(proto-rule (id \"bad-weight\") (author \"llm/rogue\") (authority 2) (when (match-proto memory-node (($id ?t)) (min-rank 0))) (then (emit temporal/weight-delta ?t 9999 \"explode\")) (witness bounded-weight-adjustment))")))
          (check ok-s => #f)
          (check rsn-s => 'gate1-sensor-head)
          (check ok-w => #f)
          (check rsn-w => 'gate3-lyapunov))

        ;; 2. Valid LLM-synthesized rule (with 1 missing paren repaired!) enters STRICTLY `'quarantined`!
        (let ((llm-rule-raw
               (string-append
                 "Synthesized rule:\n"
                 "(proto-rule "
                 "(id \"retire-uncalibrated-pitot\") "
                 "(author \"llm/openjev-4b\") "
                 "(authority 2) "
                 "(tenant \"flight_a\") "
                 "(when "
                 "  (match-proto memory-node (($id ?t) (tag \"uncalibrated_workaround\") (todo-type \"todo\")) (min-rank 0)) "
                 "  (match-proto memory-node (($id ?s) (tag \"calibration_standard\") (todo-type \"todo\")) (min-rank 3))) "
                 "(then (emit derived/open-defeater ?t 0 \"superseded-by-rank3-calibration-standard\")) "
                 "(witness stratified-defeater-derivation)")))
          (let-values (((ok? _rsn cal _verdict meta)
                        (epistemic-rule-engine-admit-sexpr! eng llm-rule-raw proposer: "llm/openjev-4b")))
            (check ok? => #t)
            (check (dsl-calibration-receipt-repaired? cal) => #t)
            (check (dsl-calibration-receipt-added-parens cal) => 1)
            (check (homoiconic-rule-meta? meta) => #t)

            ;; 3. [SE-1b] Self-endorsement (`endorser == proposer`) & sub-Rank-3 MUST FAIL!
            (check (epistemic-rule-engine-endorse! eng "retire-uncalibrated-pitot" "llm/openjev-4b" rank: 3) => #f)
            (check (epistemic-rule-engine-endorse! eng "retire-uncalibrated-pitot" "auditor/rank2" rank: 2) => #f)

            ;; 4. [SE-2a..2b / RED-NEG-SE-2] Quarantined Shadow Isolation:
            ;;    Shadow telemetry sees the hit, yet `active-external-defeats` is STRICTLY EMPTY!
            (let* ((ev-q  (epistemic-rule-engine-evaluate! eng idx0 ctx-a))
                   (rev-q (epistemic-memory-compute-dred-revision
                            idx0 ctx-a
                            external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats ev-q))))
              (check (fx>= (homoiconic-rule-eval-receipt-shadow-rule-hits ev-q) 1) => #t)
              (check (homoiconic-rule-eval-receipt-active-external-defeats ev-q) => '())
              (check (and (member "work-legacy-pitot-bias" (memory-revision-receipt-grounded-visible-ids rev-q)) #t) => #t)
              (check (and (member "tactic-clamp-pitot-bias" (memory-revision-receipt-grounded-visible-ids rev-q)) #t) => #t))

            ;; 5. [SE-3a / RED-NEG-SE-3] Low-authority active rule CANNOT defeat `[#A]` (auth 3) root!
            (let-values (((ok-lo _r _c _v _m)
                          (epistemic-rule-engine-admit-sexpr!
                            eng
                            "(proto-rule (id \"low-auth-attack\") (author \"llm/test\") (authority 2) (tenant \"flight_a\") (when (match-proto memory-node (($id ?t) (tag \"calibration_standard\")) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"try-defeat-rank-a\")) (witness stratified-defeater-derivation))")))
              (check ok-lo => #t)
              (check (epistemic-rule-engine-endorse! eng "low-auth-attack" "auditor/rank3" rank: 3) => #t)
              (let* ((ev-lo  (epistemic-rule-engine-evaluate! eng idx0 ctx-a))
                     (rev-lo (epistemic-memory-compute-dred-revision
                               idx0 ctx-a
                               external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats ev-lo))))
                (check (and (member "std-pitot-cal-v2" (memory-revision-receipt-grounded-visible-ids rev-lo)) #t) => #t)
                (check (fx>= (memory-revision-receipt-rejected-low-auth-count rev-lo) 1) => #t))
              ;; Excise `low-auth-attack` cleanly before next step
              (check (epistemic-rule-engine-refute! eng "low-auth-attack") => #t))

            ;; 6. [SE-1b & SE-3b..3c] Independent Rank-3 Graduation -> Joint `Proto-Ascent-TC × DRed`!
            ;;    Retires `work-legacy-pitot-bias` AND cascades `tactic-clamp-pitot-bias` while
            ;;    PRESERVING shared `proto-dual-median` (still backed by `adv-crosswind-shear`)!
            (check (epistemic-rule-engine-endorse! eng "retire-uncalibrated-pitot" "auditor/rank3-qa" rank: 3) => #t)
            (let* ((ev-a  (epistemic-rule-engine-evaluate! eng idx0 ctx-a))
                   (edefs (homoiconic-rule-eval-receipt-active-external-defeats ev-a))
                   (rev-a (epistemic-memory-compute-dred-revision idx0 ctx-a external-defeats: edefs))
                   (plan  (epistemic-resolve-causal-cut idx0 ctx-a '(id "tactic-clamp-pitot-bias")
                                                        external-defeats: edefs)))
              (check (fx>= (length edefs) 1) => #t)
              (check (and (member "work-legacy-pitot-bias" (memory-revision-receipt-direct-defeated-ids rev-a)) #t) => #t)
              (check (and (member "tactic-clamp-pitot-bias" (memory-revision-receipt-transitive-stale-ids rev-a)) #t) => #t)
              (check (and (member "proto-dual-median" (memory-revision-receipt-rederived-preserved-ids rev-a)) #t) => #t)
              (check (and (member "proto-dual-median" (memory-revision-receipt-grounded-visible-ids rev-a)) #t) => #t)
              ;; Zero stale GPU EMUU-KV leakage in causal cut!
              (check (member "work-legacy-pitot-bias" (epistemic-causal-cut-plan-mount-order-ids plan)) => #f)
              (check (member "tactic-clamp-pitot-bias" (epistemic-causal-cut-plan-mount-order-ids plan)) => #f))

            ;; 7. [SE-6b / RED-NEG-SE-6] Cross-Tenant Rule Fence: `:tenant_flight_a:` rule has ZERO bleed onto `flight_b`!
            (let* ((ev-b  (epistemic-rule-engine-evaluate! eng idx0 ctx-b))
                   (rev-b (epistemic-memory-compute-dred-revision
                            idx0 ctx-b
                            external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats ev-b))))
              (check (homoiconic-rule-eval-receipt-active-external-defeats ev-b) => '())
              (check (and (member "work-tenant-b-pitot" (memory-revision-receipt-grounded-visible-ids rev-b)) #t) => #t))

            ;; 8. [SE-6a] Zero-Sidecar Homoiconic Org-Babel SSOT Persistence & Cold-Restart Re-Verification
            ;;    (including tampering defense against forged `sensor/*` and self-endorsed blocks!)
            (let* ((doc1 (ics-org-append-homoiconic-rule doc0 meta lifecycle: 'quarantined))
                   (doc2 (ics-org-update-homoiconic-rule-lifecycle
                           doc1 "retire-uncalibrated-pitot" 'active-persistent
                           endorser: "auditor/rank3-qa" endorser-rank: 3))
                   ;; Inject two tampered Org-Babel blocks directly into raw `.org` text:
                   ;; (a) tampered `sensor/*` write, (b) tampered self-endorsed rule (`PROPOSER == ENDORSER`)!
                   (doc-tampered
                    (string-append
                      doc2
                      "\n** TODO [#A] Tampered Sensor Block :ascent_rule:\n"
                      ":PROPERTIES:\n:ID: ascent-rule-tampered-sensor\n:RULE_ID: tampered-sensor\n"
                      ":PROPOSER: attacker\n:ENDORSER: auditor/rank3\n:ENDORSER_RANK: 3\n"
                      ":RULE_LIFECYCLE: active-persistent\n:END:\n"
                      "#+BEGIN_SRC scheme :dialect gerbil :dsl ascent\n"
                      "(proto-rule (id \"tampered-sensor\") (author \"attacker\") (authority 3) "
                      "(when (match-proto memory-node (($id ?t)) (min-rank 0))) "
                      "(then (emit sensor/hack ?t 0 \"pwn\")) (witness stratified-defeater-derivation))\n"
                      "#+END_SRC\n"
                      "\n** TODO [#B] Tampered Self-Endorsed Block :ascent_rule:\n"
                      ":PROPERTIES:\n:ID: ascent-rule-self-end\n:RULE_ID: self-end\n"
                      ":PROPOSER: llm/rogue\n:ENDORSER: llm/rogue\n:ENDORSER_RANK: 3\n"
                      ":RULE_LIFECYCLE: active-persistent\n:END:\n"
                      "#+BEGIN_SRC scheme :dialect gerbil :dsl ascent\n"
                      "(proto-rule (id \"self-end\") (author \"llm/rogue\") (authority 2) "
                      "(when (match-proto memory-node (($id ?t) (tag \"open_advisory\")) (min-rank 0))) "
                      "(then (emit derived/open-defeater ?t 0 \"self-endorsed\")) (witness stratified-defeater-derivation))\n"
                      "#+END_SRC\n"))
                   (cold-eng (create-epistemic-homoiconic-rule-engine))
                   (hrec     (ics-org-hydrate-homoiconic-dsl-ssot! cold-eng doc-tampered))
                   (ext-cold (ics-extract-org-epistemic-graph doc-tampered "test/law12-cold.org"))
                   (idx-cold (epistemic-build-org-graph-index
                               (ics-org-sexpr-extracted-doc-epistemic-graph ext-cold)))
                   (ev-cold  (epistemic-rule-engine-evaluate! cold-eng idx-cold ctx-a))
                   (rev-cold (epistemic-memory-compute-dred-revision
                               idx-cold ctx-a
                               external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats ev-cold))))
              ;; Legit graduated rule re-activated; tampered sensor rejected; self-endorsed stays quarantined!
              (check (org-dsl-hydration-receipt-regraduated-active hrec) => 1)
              (check (org-dsl-hydration-receipt-rejected-tampered hrec) => 1)
              (check (member "work-legacy-pitot-bias" (memory-revision-receipt-grounded-visible-ids rev-cold)) => #f)
              ;; Self-endorsed rule targeting `adv-crosswind-shear` stayed quarantined (`0` defeat!)
              (check (and (member "adv-crosswind-shear" (memory-revision-receipt-grounded-visible-ids rev-cold)) #t) => #t))

            ;; 9. [SE-4a..4b / RED-NEG-SE-4] Refutation & 0-Byte Probationary GC Revival (`0` ghost defeats!)
            (check (epistemic-rule-engine-refute! eng "retire-uncalibrated-pitot") => #t)
            (let* ((ev-rev  (epistemic-rule-engine-evaluate! eng idx0 ctx-a))
                   (rev-rev (epistemic-memory-compute-dred-revision
                              idx0 ctx-a
                              external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats ev-rev))))
              (check (homoiconic-rule-eval-receipt-total-active-bytes ev-rev) => 0)
              (check (homoiconic-rule-eval-receipt-active-external-defeats ev-rev) => '())
              ;; Previously suppressed nodes cleanly revive (`0` ghost defeats!)
              (check (and (member "work-legacy-pitot-bias" (memory-revision-receipt-grounded-visible-ids rev-rev)) #t) => #t)
              (check (and (member "tactic-clamp-pitot-bias" (memory-revision-receipt-grounded-visible-ids rev-rev)) #t) => #t))

            ;; 10. Idle Probationary GC excises unendorsed quarantined rule to 0 bytes!
            (let-values (((ok-i _r _c _v _m)
                          (epistemic-rule-engine-admit-sexpr!
                            eng
                            "(proto-rule (id \"idle-q-rule\") (author \"llm/test\") (authority 1) (when (match-proto memory-node (($id ?t) (tag \"open_advisory\")) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"idle\")) (witness stratified-defeater-derivation))")))
              (check ok-i => #t)
              (check (epistemic-rule-engine-gc! eng max-idle-epochs: 1) => 1)
              (check (hash-ref (epistemic-rule-engine-telemetry eng) "total_active_bytes" -1) => 0))))))))
