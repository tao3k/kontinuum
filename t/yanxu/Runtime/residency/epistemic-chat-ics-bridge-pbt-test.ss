;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Red-Team Verification for Wave D11:
;;;   1. SSOT algebraic delegation equivalence between standalone
;;;      `Runtime.InferenceContext` and `Runtime.Residency +inference-context`
;;;      (`EpistemicSessionIcsBridgeSafety.lean` Theorem 2 & `[RED-NEG 81]`).
;;;   2. Closed-loop `EpistemicChatIcsBridge` multi-turn lossless byte conservation,
;;;      strict `C4` causal ordering `Root -> Q_t -> A_t` (`SCC = 0`), and Zero-LLM
;;;      observer budget (`extra-llm-calls == 0`, Theorem 3 & `[RED-NEG 82]`).
;;;   3. Wait-free CAS-COW Resonance deadband hysteresis (`[RED-NEG 84]`), F9
;;;      Dual-Channel Jump (`RESONATED_WITH` writeback), and F12 `Proposer != Endorser`
;;;      hot-turn trigger gate + primary `0-ULP` stream isolation (`[RED-NEG 85]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/inference-context/types
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/objects
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/plugins
        :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/parser-plugin-bridge
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/lattice
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/materializer
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-gql-jump
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/residency-resonance
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge)

(export epistemic-chat-ics-bridge-pbt-test)

(def epistemic-chat-ics-bridge-pbt-test
  (test-suite "Wave D11 SSOT Unification & EpistemicChatIcsBridge Closed-Loop PBT"

    (test-case "1. SSOT Algebraic Delegation Equivalence (Thm 2 & [RED-NEG 81])"
      ;; Routing admissibility delegates identically to `Runtime.InferenceContext` SSOT
      (for-each
        (lambda (pair)
          (let ((dropped (car pair))
                (floor   (cdr pair)))
            (check (ics-routing-drop-admissible? 'flat-strict-zero-ulp dropped floor)
                   => (thermodynamic-routing-drop-admissible? 'flat-strict-zero-ulp dropped floor))
            (check (ics-routing-drop-admissible? 'star-causal-routed-top-m dropped floor)
                   => (thermodynamic-routing-drop-admissible? 'star-causal-routed-top-m dropped floor))))
        '((0.0 . 1e-8) (1e-9 . 1e-8) (1e-8 . 1e-8) (2e-8 . 1e-8) (0.5 . 1e-8)))
      ;; [RED-NEG 81]: strict track rejects non-quarter-ULP drop fail-closed
      (check (ics-routing-drop-admissible? 'flat-strict-zero-ulp 2e-8 1e-8) => #f)
      ;; Discourse co-reference guard delegates identically to SSOT
      (for-each
        (lambda (cut)
          (check (ics-discourse-coref-preserved? 10 25 cut)
                 => (org-discourse-coref-preserved? 10 25 cut)))
        '(0 10 11 18 25 26 40))
      ;; QSBR safe reclamation delegates identically to SSOT
      (check (ics-qsbr-can-reclaim? 5 '(6 7 9)) => (org-context-qsbr-can-reclaim? 5 '(6 7 9)))
      (check (ics-qsbr-can-reclaim? 5 '(5 7 9)) => (org-context-qsbr-can-reclaim? 5 '(5 7 9)))
      ;; Six-guard KV numerical witness delegates identically to SSOT
      (let ((ok-r (make-ics-kv-numerical-witness #t #t #t #t #t #t))
            (bad-r (make-ics-kv-numerical-witness #t #t #t #t #f #t)))
        (check (ics-kv-numerical-witness-admissible? ok-r) => #t)
        (check (ics-kv-numerical-witness-admissible? bad-r) => #f))
      ;; Zero-LLM Maxwell gate delegates identically to SSOT
      (let ((ok-rep (ics-zero-llm-incremental-index-step 1000 400 3 100 10 20 30 0))
            (bad-rep (ics-zero-llm-incremental-index-step 1000 400 3 100 10 20 30 1)))
        (check (ics-zero-llm-index-report-maxwell-ok? ok-rep) => #t)
        (check (ics-zero-llm-index-report-maxwell-ok? bad-rep) => #f)))

    (test-case "2. Closed-Loop Multi-Turn Byte Conservation, SCC=0 & Zero-LLM (Thm 3 & [RED-NEG 82])"
      (let* ((root-txt "* Root Anchor\n")
             (br (open-epistemic-chat-ics-bridge
                   #f
                   cut-id: "cut-d11"
                   root-text: root-txt
                   budget: (.@ HighSpecClusterBudget. budget)))
             (p1 "* Turn 1 Question\nExplain C4 rank monotonicity.")
             (a1 "Strict rank(u) < rank(v) implies global SCC = 0.")
             (p2 "* Turn 2 Follow-up\nHow does Hybrid Pyramidal beat pure Box?")
             (a2 "2D radial fast norms intersect axis box without false skips."))
        (let-values (((t1 q1 r1) (epistemic-chat-ics-ingest-turn! br p1 a1)))
          (check t1 => 1)
          (check q1 => "turn-q-1")
          (check r1 => "turn-a-1"))
        (let-values (((t2 q2 r2) (epistemic-chat-ics-ingest-turn! br p2 a2)))
          (check t2 => 2)
          (check q2 => "turn-q-2")
          (check r2 => "turn-a-2"))
        (let* ((snap (epistemic-chat-ics-snapshot br))
               (expected-bytes (+ (string-length root-txt)
                                  (string-length p1) (string-length a1)
                                  (string-length p2) (string-length a2)))
               (st (epistemic-chat-ics-stats br)))
          ;; Exact lossless byte conservation across all turns
          (check (org-snapshot-total-bytes snap) => expected-bytes)
          (check (org-snapshot-atom-count snap) => 5)
          (check (org-snapshot-scc-zero? snap) => #t)
          (check (cdr (assq 'extra-llm-calls st)) => 0)
          (check (cdr (assq 'turns st)) => 2)
          ;; [RED-NEG 82]: reverse reply -> prompt edge violates C4 rank and is rejected
          (let-values (((ok? why _next)
                        (org-context-add-certified-edge snap "turn-a-1" "turn-q-1" 'DEPENDS_ON 1 'red-team)))
            (check ok? => #f)
            (check why => 'scc-cycle-rejected)))))

    (test-case "3. Resonance Hysteresis ([RED-NEG 84]), Dual-Channel Jump & F12 Trigger ([RED-NEG 85])"
      ;; [RED-NEG 84]: collapsed deadband rejected fail-closed at bridge construction
      (check-exception
        (open-epistemic-chat-ics-bridge #f fold-thresh: 50 promote-thresh: 50)
        true)
      (let* ((br (open-epistemic-chat-ics-bridge #f fold-thresh: 25 promote-thresh: 75)))
        (epistemic-chat-ics-ingest-turn! br "* Q1\nQuery one." "Answer one.")
        (epistemic-chat-ics-ingest-turn! br "* Q2\nQuery two." "Answer two.")
        ;; Dual-Channel Jump over unified SSOT snapshot
        (let ((pl (epistemic-chat-ics-dual-jump!
                    br (gql-jump-query '("root") '* 4 '() 0.0 0.0 'star-causal-routed-top-m))))
          (check (member "turn-a-2" (gql-jump-plan-symbolic-ids pl)) ? pair?)
          (check (org-snapshot-scc-zero? (epistemic-chat-ics-snapshot br)) => #t))
        ;; F12 Hot-Turn Trigger Endorsement (`Proposer != Endorser` + primary isolation)
        ;; [RED-NEG 85]: primary-stream contamination rejected fail-closed
        (let-values (((ok-bad why-bad)
                      (epistemic-chat-ics-endorse-trigger!
                        br (hot-r1-trigger-proposal #t 1 "turn-q-1" "turn-a-2" 'RESONATED_WITH #t #f 10 500))))
          (check ok-bad => #f)
          (check why-bad => 'primary-stream-contamination-rejected))
        ;; Valid high-surprisal, isolated, Maxwell-bounded, rank-ordered trigger admitted!
        (let-values (((ok-good why-good)
                      (epistemic-chat-ics-endorse-trigger!
                        br (hot-r1-trigger-proposal #t 1 "turn-q-1" "turn-a-2" 'RESONATED_WITH #t #t 10 500))))
          (check ok-good => #t)
          (check why-good => 'edge-admitted)
          (check (org-snapshot-has-edge? (epistemic-chat-ics-snapshot br) "turn-q-1" "turn-a-2" 'RESONATED_WITH) => #t))
        ;; POO prototype contract check
        (check (.@ EpistemicChatIcsBridge. zero-ulp-exact?) => #t)
        (check (.@ EpistemicChatIcsBridge. zero-llm-indexing?) => #t)))

    (test-case "4. F14 Lossless Cold Demote/Recall & F15 Selective Cone+ Retraction via Bridge"
      (let* ((br (open-epistemic-chat-ics-bridge #f fold-thresh: 25 promote-thresh: 75)))
        ;; Branch A off root: turn 1 -> turn 2
        (epistemic-chat-ics-ingest-turn! br "* A1\nSuperseded premise." "Derived A1 answer." parent-id: "root")
        (epistemic-chat-ics-ingest-turn! br "* A2\nFollow-up on A1." "Derived A2 answer.")
        ;; Orthogonal Branch B off root: turn 3
        (epistemic-chat-ics-ingest-turn! br "* B1\nOrthogonal durable fact." "B1 exact answer." parent-id: "root")
        (let* ((st0 (epistemic-chat-ics-stats br))
               (tot0 (cdr (assq 'total-durable-bytes st0))))
          ;; F14: Demote quiet turn-a-3 to Tier-3 PackStore -> total durable bytes conserved!
          (let-values (((ok-d why-d) (epistemic-chat-ics-demote-cold! br "turn-a-3")))
            (check ok-d => #t)
            (check why-d => 'demoted-to-packstore)
            (let ((st1 (epistemic-chat-ics-stats br)))
              (check (cdr (assq 'packstore-count st1)) => 1)
              (check (cdr (assq 'total-durable-bytes st1)) => tot0)
              (check (< (cdr (assq 'durable-bytes st1)) tot0) => #t)))
          ;; F14: Non-stationary wake -> 0-regret lossless recall!
          (let-values (((ok-w why-w woken) (epistemic-chat-ics-recall-cold! br "turn-a-3")))
            (check ok-w => #t)
            (check why-w => 'woken-from-packstore)
            (check (org-context-atom-raw-text woken) => "B1 exact answer.")
            (let ((st2 (epistemic-chat-ics-stats br)))
              (check (cdr (assq 'packstore-count st2)) => 0)
              (check (cdr (assq 'durable-bytes st2)) => tot0)))
          ;; F15: Selective Cone+ retraction of Branch A (`turn-q-1` -> `turn-a-1` -> `turn-q-2` -> `turn-a-2`)
          (let-values (((ok-r why-r blast ids) (epistemic-chat-ics-retract-causal-cone! br "turn-q-1")))
            (check ok-r => #t)
            (check why-r => 'causal-cone-retracted)
            (check blast => 4)
            (check (length ids) => 4)
            (let* ((snap (epistemic-chat-ics-snapshot br))
                   (st3 (epistemic-chat-ics-stats br)))
              ;; Zero ghosts from Branch A, orthogonal Branch B + Root 100% preserved!
              (check (org-snapshot-find-atom snap "turn-q-1") => #f)
              (check (org-snapshot-find-atom snap "turn-a-2") => #f)
              (check (org-context-atom-raw-text (org-snapshot-find-atom snap "turn-a-3")) => "B1 exact answer.")
              (check (org-snapshot-scc-zero? snap) => #t)
              (check (cdr (assq 'retracted-atoms st3)) => 4))
            ;; Headless audit + SuperTopM attach/detach fail-closed idempotency
            (let ((ha (epistemic-chat-ics-live-pyramidal-audit! br 0)))
              (check (epistemic-chat-ics-silicon-audit-audited-layers ha) => 0)
              (check (epistemic-chat-ics-silicon-audit-mean-box-slack ha) => 0.0)
              (check (epistemic-chat-ics-silicon-audit-mean-hybrid-slack ha) => 0.0))
            (check (epistemic-chat-ics-attach-super-topm! br) => #f)
            (check (epistemic-chat-ics-super-topm-stats br) => #f)
            (epistemic-chat-ics-detach-super-topm! br)))))))
