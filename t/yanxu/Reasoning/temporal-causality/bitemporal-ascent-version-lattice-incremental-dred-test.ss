;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Uncached CI Regression Suite for Theorems 91-93:
;;;   1. Theorem 91a-91c: Bitemporal Version-History Stratified `:gerbil-ascent`
;;;      Lattice (0 future-timestamp leaks, 100% intermediate version preservation,
;;;      exact disjoint partition `visible = latest ⊔ superseded`, unique frontier).
;;;   2. Theorem 92a-92b: Retained Epoch-Fenced `:gerbil-ascent` Unified Session
;;;      (`gerbil-ascent-update-eligible? = #t`), exact equivalence with fresh
;;;      stratified evaluation under non-monotonic tombstoning/retraction (0 zombies!),
;;;      and orthogonal component preservation without recomputation.
;;;   3. Theorem 93a-93b: Stratified `:gerbil-ascent` Gotcha-Resolution Causal
;;;      Pairing over `:CONTRADICTS:` / `:RESOLVES:` + transitive `:SUPPORTS:`
;;;      refinement chains, plus `LongMemEval-V2` `errors-gotchas` & `MEME` `Tr`
;;;      chronological witness rendering verification.

(import :std/test
        (only-in :std/list/list filter)
        :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/ascent-bitemporal-dred
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-reasoning-policy
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/interface)

(export bitemporal-ascent-version-lattice-incremental-dred-test)

(def (%has-ci? hay needle)
  (bench-ci-contains? hay needle))

(def bitemporal-ascent-version-lattice-incremental-dred-test
  (test-suite "Bitemporal :gerbil-ascent Version-History Lattice, Incremental DReD & Gotcha Pairing (Theorems 91-93)"

    (test-case "Theorem 91a-91c: 0 future leaks, 100% intermediate retention, unique chronological frontier"
      (let* ((vfacts '(("vehicle" "Zyvanta Sedan"   202303010900)
                       ("vehicle" "Therwyn Compact" 202303011246)
                       ("vehicle" "Xylorim Scooter" 202303022247)))
             ;; Cutoff BEFORE Xylorim Scooter (`202303012359`): must block Xylorim Scooter!
             (r-mid (ics-ascent-bitemporal-version-dred vfacts 202303012359))
             ;; Cutoff AFTER all 3 versions (`202303061102`): must preserve all 3 in order!
             (r-all (ics-ascent-bitemporal-version-dred vfacts 202303061102)))
        ;; Mid cutoff assertions (0 future leaks!)
        (check (map cadr (ics-ascent-bitemporal-version-receipt-visible-versions r-mid))
               => '("Zyvanta Sedan" "Therwyn Compact"))
        (check (map cadr (ics-ascent-bitemporal-version-receipt-latest-versions r-mid))
               => '("Therwyn Compact"))
        (check (map cadr (ics-ascent-bitemporal-version-receipt-superseded-versions r-mid))
               => '("Zyvanta Sedan"))
        (check (map cadr (ics-ascent-bitemporal-version-receipt-future-blocked-versions r-mid))
               => '("Xylorim Scooter"))
        ;; Full cutoff assertions (100% intermediate retention + unique latest frontier!)
        (check (map cadr (ics-ascent-bitemporal-version-receipt-visible-versions r-all))
               => '("Zyvanta Sedan" "Therwyn Compact" "Xylorim Scooter"))
        (check (map cadr (ics-ascent-bitemporal-version-receipt-latest-versions r-all))
               => '("Xylorim Scooter"))
        (check (map cadr (ics-ascent-bitemporal-version-receipt-superseded-versions r-all))
               => '("Zyvanta Sedan" "Therwyn Compact"))
        (check (null? (ics-ascent-bitemporal-version-receipt-future-blocked-versions r-all)) => #t)))

    (test-case "Theorem 92a-92b: Retained incremental :gerbil-ascent session (0 zombies on retraction + orthogonal reuse)"
      (let* ((u (create-ics-ascent-unified-dred-session))
             (deps '(("health_condition" . "diet") ("diet" . "supplement")))
             (base '(("health_condition" . "healthy")
                     ("diet" . "omnivore")
                     ("supplement" . "none")
                     ("address" . "742 Evergreen")))
             (rules '(("health_condition" "diet" "low-sodium")
                      ("diet" "supplement" "multivitamin")))
             (vfacts '(("vehicle" "Zyvanta Sedan" 10)
                       ("vehicle" "Therwyn Compact" 20)))
             ;; Epoch 1: Initial load — all 3 components computed, `address` active, `Therwyn Compact` latest
             (e1 (ics-ascent-unified-dred-advance-epoch!
                   u
                   dep-edges: deps base-facts: base cond-rules: rules
                   changed-entities: '() tombstoned-entities: '()
                   version-facts: vfacts cutoff-ts: 25
                   warning-ids: '("warn_1") resolution-ids: '("res_1" "res_2")
                   contradicts-edges: '(("warn_1" . "res_1"))
                   supports-edges: '()))
             ;; Epoch 2: Non-monotonic retraction + tombstone on DReD ONLY!
             ;; Must reuse `bitemporal-version` and `gotcha-pairing` AND emit ZERO zombie `active_atom`s!
             (e2 (ics-ascent-unified-dred-advance-epoch!
                   u
                   dep-edges: deps base-facts: base cond-rules: rules
                   changed-entities: '("health_condition")
                   tombstoned-entities: '("address")
                   version-facts: vfacts cutoff-ts: 25
                   warning-ids: '("warn_1") resolution-ids: '("res_1" "res_2")
                   contradicts-edges: '(("warn_1" . "res_1"))
                   supports-edges: '()))
             ;; Epoch 3: Add newer version `Xylorim Scooter @ 30` + shift cutoff to `35` ONLY!
             ;; Must reuse `fact-dred` and `gotcha-pairing` AND retract `Therwyn Compact` from `latest_version`!
             (e3 (ics-ascent-unified-dred-advance-epoch!
                   u
                   dep-edges: deps base-facts: base cond-rules: rules
                   changed-entities: '("health_condition")
                   tombstoned-entities: '("address")
                   version-facts: (append vfacts '(("vehicle" "Xylorim Scooter" 30)))
                   cutoff-ts: 35
                   warning-ids: '("warn_1") resolution-ids: '("res_1" "res_2")
                   contradicts-edges: '(("warn_1" . "res_1"))
                   supports-edges: '()))
             ;; Fresh oracle at Epoch 2 to verify exact semantic equivalence (`Theorem 92a`)
             (fresh-d2 (ics-ascent-stratified-fact-dred
                         deps base rules '("health_condition") '("address"))))
        ;; Program MUST be `gerbil-ascent-update-eligible?`!
        (check (ics-ascent-unified-epoch-receipt-update-eligible? e1) => #t)
        (check (ics-ascent-unified-epoch-receipt-epoch e1) => 1)
        (check (ics-ascent-unified-epoch-receipt-epoch e2) => 2)
        (check (ics-ascent-unified-epoch-receipt-epoch e3) => 3)
        ;; Epoch 2 orthogonal reuse (`Theorem 92b`): 2 untouched components reused!
        (check (ics-ascent-unified-epoch-receipt-reused-components e2)
               => '(bitemporal-version gotcha-pairing))
        (check (ics-ascent-unified-epoch-receipt-recomputed-components e2)
               => '(fact-dred))
        ;; Epoch 2 zero zombie active_atoms (`Theorem 92a`): exact equivalence with fresh DReD!
        (let ((d2 (ics-ascent-unified-epoch-receipt-fact-dred-receipt e2)))
          (check (assoc "address" (ics-ascent-fact-dred-receipt-active-atoms d2)) => #f)
          (check (assoc "diet" (ics-ascent-fact-dred-receipt-active-atoms d2))
                 => '("diet" . "low-sodium"))
          (check (assoc "supplement" (ics-ascent-fact-dred-receipt-active-atoms d2))
                 => '("supplement" . "multivitamin"))
          (check (length (ics-ascent-fact-dred-receipt-active-atoms d2))
                 => (length (ics-ascent-fact-dred-receipt-active-atoms fresh-d2))))
        ;; Epoch 3 orthogonal reuse + zero zombie `latest_version`!
        (check (ics-ascent-unified-epoch-receipt-reused-components e3)
               => '(fact-dred gotcha-pairing))
        (let ((v3 (ics-ascent-unified-epoch-receipt-version-receipt e3)))
          (check (map cadr (ics-ascent-bitemporal-version-receipt-latest-versions v3))
                 => '("Xylorim Scooter"))
          (check (map cadr (ics-ascent-bitemporal-version-receipt-superseded-versions v3))
                 => '("Zyvanta Sedan" "Therwyn Compact")))))

    (test-case "Theorem 93a-93b: Stratified Gotcha-Resolution Pairing + Transitive :SUPPORTS: Refinement"
      (let* ((grec (ics-ascent-derive-gotcha-resolution-pairs
                     '("warn_resolved" "warn_unresolved")
                     '("res_primary" "res_refined")
                     '(("warn_resolved" . "res_primary"))
                     '()
                     '(("res_primary" . "res_refined")))))
        (check (and (member '("warn_resolved" . "res_primary")
                            (ics-ascent-gotcha-pairing-receipt-gotcha-pairs grec)) #t)
               => #t)
        (check (and (member '("warn_resolved" . "res_refined")
                            (ics-ascent-gotcha-pairing-receipt-gotcha-pairs grec)) #t)
               => #t)
        (check (ics-ascent-gotcha-pairing-receipt-unresolved-gotchas grec)
               => '("warn_unresolved"))))

    (test-case "End-to-End Policy Rendering: MEME Tr Version Lattice & LongMemEval-V2 Gotcha-Resolution Pairing"
      ;; 1. Verify LongMemEval-V2 errors-gotchas automatic corpus gotcha pairing in witness render!
      (let* ((q-ht (hash ("id" "18b91103") ("domain" "enterprise") ("environment" "workarena")
                         ("question_type" "errors-gotchas")
                         ("question" "What should I watch out for when ordering Photoshop?")
                         ("answer" "Do not order Creative Cloud; select Adobe Photoshop on hardware config page.")
                         ("eval_function" "llm_gotchas_checker")))
             (trajs (list
                      (hash ("id" "traj_fail") ("domain" "enterprise") ("environment" "workarena")
                            ("goal" "Order Adobe Creative Cloud directly")
                            ("outcome" "failure")
                            ("start_url" "https://servicenow.local/problem_list.do")
                            ("states" (list (hash ("state_index" 0) ("thought" "Gotcha: do not order Creative Cloud.")))))
                      (hash ("id" "traj_succ") ("domain" "enterprise") ("environment" "workarena")
                            ("goal" "Add Adobe Photoshop via hardware configuration page")
                            ("outcome" "success")
                            ("start_url" "https://servicenow.local/nav_to.do")
                            ("states" (list (hash ("state_index" 0) ("thought" "Select Adobe Photoshop on hardware config page.")))))))
             (bcase (lme-v2-build-case-from-records q-ht trajs))
             (ctx   (make-epistemic-mvcc-query-ctx 202601010000 202601010000 0 "tenant_primary" 4)))
        (let-values (((corpus _cal) (bench-suite-compile-corpus LongMemEvalV2Suite. bcase ctx)))
          (let* ((grec (ics-ascent-derive-corpus-gotcha-pairing corpus '("traj_fail" "traj_succ")))
                 (wtxt (ics-render-chronological-causal-witnesses corpus '("traj_fail" "traj_succ"))))
            (check (ics-ascent-gotcha-pairing-receipt-gotcha-pairs grec)
                   => '(("traj_fail" . "traj_succ")))
            (check (ics-ascent-gotcha-pairing-receipt-unresolved-gotchas grec) => '())
            (check (%has-ci? wtxt "ASCENT CERTIFIED GOTCHA -> VERIFIED RESOLUTION PAIRS") => #t)
            (check (%has-ci? wtxt "VERIFIED_RESOLUTION [traj_succ]") => #t)
            ;; Verify Orgize `org-scan-projection-document` parses rendered witnesses
            ;; containing underscore URLs (`problem_list.do`, `nav_to.do`) cleanly!
            (check (begin (org-scan-projection-document wtxt) #t) => #t))))
      ;; 2. Verify MEME `version-facts` extraction & chronological lattice rendering!
      (let* ((ep-ht (hash ("episode_id" "ep_tr") ("domain" "personal_life") ("root" "health_condition")
                          ("entities"
                           (hash ("vehicle" (hash ("before" "Zyvanta Sedan")
                                                  ("after" "Xylorim Scooter")
                                                  ("history" '("Zyvanta Sedan" "Therwyn Compact" "Xylorim Scooter"))))))
                          ("sessions"
                           (list (hash ("session_id" "s1") ("timestamp" "2023/03/01 (Wed) 09:00")
                                       ("type" "evidence")
                                       ("conversation" (list (hash ("role" "user") ("content" "I drive a Zyvanta Sedan.")))))
                                 (hash ("session_id" "s2") ("timestamp" "2023/03/01 (Wed) 12:46")
                                       ("type" "evidence")
                                       ("conversation" (list (hash ("role" "user") ("content" "I switched to a Therwyn Compact.")))))
                                 (hash ("session_id" "s3") ("timestamp" "2023/03/02 (Thu) 22:47")
                                       ("type" "evidence")
                                       ("conversation" (list (hash ("role" "user") ("content" "Now I ride a Xylorim Scooter.")))))))
                          ("after_questions"
                           (hash ("timestamp" "2023/03/06 (Mon) 11:02")
                                 ("questions" (list (hash ("task_type" "Tr") ("entity" '("vehicle"))
                                                          ("question" "List all vehicles from earliest to latest.")
                                                          ("gold_answer" "Zyvanta Sedan, Therwyn Compact, Xylorim Scooter"))))))))
             (cases (meme-episode-hash->cases ep-ht checkpoint: 'after include-oracle-edb?: #t))
             (c0    (car cases))
             (vf    (cdr (assq 'version-facts (ics-bench-case-metadata-alist c0))))
             (vrec  (ics-ascent-derive-bitemporal-version-lattice vf (ics-bench-case-query-valid-ts c0)))
             (ctx   (make-epistemic-mvcc-query-ctx 202303061102 202303061102 0 "tenant_primary" 4)))
        (let-values (((corpus _cal) (bench-suite-compile-corpus MemeEvolvingSuite. c0 ctx)))
          (let ((wtxt (ics-render-chronological-causal-witnesses corpus '("s1" "s2" "s3") version-receipt: vrec)))
            (check (map cadr (ics-ascent-bitemporal-version-receipt-visible-versions vrec))
                   => '("Zyvanta Sedan" "Therwyn Compact" "Xylorim Scooter"))
            (check (%has-ci? wtxt "CHRONOLOGICAL HISTORY (earliest -> latest): Zyvanta Sedan, Therwyn Compact, Xylorim Scooter") => #t)))))))
