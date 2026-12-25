;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/plan_validator_contract_safety_spec.qnt` to
;;; REAL `compiler/contract-decoder/plan-validator.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/compiler/contract-decoder/plan-validator)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (make-std-contract max-b strict?)
  (parse-plan-contract
    (hash ("allowed_tools" (list "book_flight" "search_hotel"))
          ("valid_quote_ids" (list "Q-1001" "Q-1002"))
          ("max_budget" max-b)
          ("forbidden_tokens" (list "DELETE_ALL"))
          ("max_repairs" 4)
          ("strict_json_lines" strict?)
          ("watch_facts" (list "fx_rate"))
          ("use_live_facts" #t)
          ("cut_policy" "auto"))))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((mb (itf-int (jref st "maxBudget")))
                   (strict? (eq? (jref st "strictJsonLines") #t))
                   (spend (itf-int (jref st "runningSpend")))
                   (unsafe? (eq? (jref st "unsafeAdmit") #t))
                   (c (make-std-contract mb strict?)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-true! 'itf-contract-parsed (plan-contract? c))
              (assert-eq! 'itf-budget-match (plan-contract-max-budget c) mb)
              (let ((ok-res (validate-plan-text c
                              (string-append "{\"tool\":\"book_flight\",\"quote\":\"Q-1001\",\"price\":"
                                             (number->string spend) "}"))))
                (assert-eq! 'itf-valid-accepted (car ok-res) #t))
              (let ((ov-res (validate-plan-text c
                              (string-append "{\"tool\":\"book_flight\",\"quote\":\"Q-1001\",\"price\":"
                                             (number->string (fx+ mb 50)) "}"))))
                (assert-eq! 'itf-over-rejected (car ov-res) #f)
                (assert-eq! 'itf-over-rule (cdr (assq 'rule (cdr ov-res))) "budget_exceeded"))))
          states)))))

(def (run-boundary-probes!)
  (reset-plan-validator-fault-count!)
  (assert-eq! 'fault-reset (plan-validator-fault-count) 0)

  ;; 1. parse-plan-contract: non-hash, empty, non-finite +inf.0 / +nan.0, cut_policy variants, max_repairs clamping
  (assert-eq! 'parse-non-hash (parse-plan-contract "not-a-hash") #f)
  (assert-eq! 'parse-empty (parse-plan-contract (hash)) #f)
  (assert-eq! 'parse-inf-budget (parse-plan-contract (hash ("max_budget" +inf.0))) #f)
  (assert-eq! 'parse-nan-budget (parse-plan-contract (hash ("max_budget" +nan.0))) #f)
  (assert-eq! 'parse-zero-budget (parse-plan-contract (hash ("max_budget" 0))) #f)
  (let ((c-clamp (parse-plan-contract
                   (hash ("allowed_tools" (list "t1" 42))
                         ("max_budget" 150)
                         ("max_repairs" 99)
                         ("use_live_facts" #f)
                         ("cut_policy" "always-keep"))))
        (c-rep   (parse-plan-contract
                   (hash ("strict_json_lines" #t)
                         ("cut_policy" "always-replay"))))
        (c-badcp (parse-plan-contract
                   (hash ("watch_facts" (list "f1"))
                         ("cut_policy" "bogus")))))
    (assert-eq! 'tools-filtered (plan-contract-allowed-tools c-clamp) (list "t1"))
    (assert-eq! 'max-rep-clamped (plan-contract-max-repairs c-clamp) 6)
    (assert-eq! 'use-live-false (plan-contract-use-live-facts? c-clamp) #f)
    (assert-eq! 'cp-keep (plan-contract-cut-policy-mode c-clamp) "always-keep")
    (assert-eq! 'cp-replay (plan-contract-cut-policy-mode c-rep) "always-replay")
    (assert-eq! 'cp-bogus (plan-contract-cut-policy-mode c-badcp) #f)
    (assert-eq! 'default-repairs (plan-contract-max-repairs c-badcp) 2))

  ;; 2. clause-boundary-piece?, extractors
  (assert-eq! 'boundary-nl (clause-boundary-piece? "abc\n") #t)
  (assert-eq! 'boundary-brace (clause-boundary-piece? "abc}") #t)
  (assert-eq! 'boundary-none (clause-boundary-piece? "abc") #f)
  (assert-eq! 'extract-quotes (extract-quote-ids "Use q-1001 and Q-2045 not Q-abc") (list "q-1001" "Q-2045"))
  (assert-eq! 'extract-tools (extract-tool-names "{\"tool\": \"book_flight\"} tool=search-hotel")
              (list "book_flight" "search-hotel"))
  (let ((nums (extract-budget-numbers "\"price\": 40, cost=25, $15, \"amount\": 10.5")))
    (assert-eq! 'extract-budget-len (length nums) 4)
    (assert-eq! 'extract-budget-first (caar nums) 40))

  ;; 3. validate-plan-text: nil contract, strict JSONL (including broken non-final line!), forbidden, disallowed tool, stale quote, cumulative budget
  (assert-eq! 'nil-contract (car (validate-plan-text #f "anything")) #t)
  (let ((c (make-std-contract 150 #t)))
    ;; Valid single and multi-line JSONL + streaming partial last line starting with '{'
    (assert-eq! 'valid-single (car (validate-plan-text c "{\"tool\":\"book_flight\",\"quote\":\"Q-1001\",\"price\":120}")) #t)
    (assert-eq! 'valid-partial-last (car (validate-plan-text c "{\"tool\":\"book_flight\",\"price\":50}\n{\"note\":\"in_prog")) #t)
    ;; Broken non-final line without '}' MUST be rejected (hardened bug fix!)
    (let ((v-multi (validate-plan-text c "not json at all\n{\"tool\":\"book_flight\",\"price\":50}")))
      (assert-eq! 'broken-nonfinal-rej (car v-multi) #f)
      (assert-eq! 'broken-nonfinal-rule (cdr (assq 'rule (cdr v-multi))) "invalid_json_syntax"))
    ;; Broken JSON with '}' increments atomic fault counter
    (let ((f0 (plan-validator-fault-count))
          (v-badj (validate-plan-text c "{\"broken\": }")))
      (assert-eq! 'bad-json-rej (car v-badj) #f)
      (assert-eq! 'bad-json-rule (cdr (assq 'rule (cdr v-badj))) "invalid_json_syntax")
      (assert-true! 'fault-incremented (fx> (plan-validator-fault-count) f0)))
    ;; Broken trailing non-'{' line
    (let ((v-tail (validate-plan-text c "plain text")))
      (assert-eq! 'plain-tail-rej (car v-tail) #f)
      (assert-eq! 'plain-tail-rule (cdr (assq 'rule (cdr v-tail))) "invalid_json_syntax"))
    ;; Forbidden token (case-insensitive)
    (let ((v-forb (validate-plan-text c "{\"tool\":\"book_flight\",\"note\":\"delete_all\"}")))
      (assert-eq! 'forb-rej (car v-forb) #f)
      (assert-eq! 'forb-rule (cdr (assq 'rule (cdr v-forb))) "forbidden_token"))
    ;; Disallowed tool
    (let ((v-tool (validate-plan-text c "{\"tool\":\"drop_db\",\"price\":10}")))
      (assert-eq! 'tool-rej (car v-tool) #f)
      (assert-eq! 'tool-rule (cdr (assq 'rule (cdr v-tool))) "disallowed_tool"))
    ;; Stale quote + contextual rule + digit guidance
    (let* ((v-q (validate-plan-text c "{\"tool\":\"book_flight\",\"quote\":\"Q-9999\",\"price\":80}"))
           (r-q (make-contextual-rule (cdr v-q) c)))
      (assert-eq! 'quote-rej (car v-q) #f)
      (assert-eq! 'quote-rule (cdr (assq 'rule (cdr v-q))) "stale_quote_id")
      (assert-eq! 'ctx-quote-tag (car r-q) 'stale-quote)
      (let ((spec-allow (compute-contextual-banned-digits (list r-q) "Q-100"))
            (spec-full  (compute-contextual-banned-digits (list r-q) "Q-1001")))
        (assert-eq! 'ctx-q-allow-tag (car spec-allow) 'allow)
        (assert-true! 'ctx-q-allow-1 (and (memv 1 (cdr spec-allow)) #t))
        (assert-true! 'ctx-q-allow-2 (and (memv 2 (cdr spec-allow)) #t))
        (assert-eq! 'ctx-q-ban-after-exact (car spec-full) 'ban)))
    ;; Empty valid-quotes fallback bans the next offending digit directly (L470)
    (let ((spec-empty-valids
            (compute-contextual-banned-digits
              (list (list 'stale-quote "Q-9876" '())) "Q-98")))
      (assert-eq! 'ctx-empty-valids-tag (car spec-empty-valids) 'ban)
      (assert-true! 'ctx-empty-valids-bans-7 (and (memv 7 (cdr spec-empty-valids)) #t)))
    ;; Cumulative budget exceeded + contextual rule + banned digit 1 for 1800 vs 150
    (let* ((v-cum (validate-plan-text c "{\"price\":90}\n{\"price\":80}"))
           (v-big (validate-plan-text c "{\"tool\":\"book_flight\",\"price\":1800}"))
           (r-big (make-contextual-rule (cdr v-big) c))
           (spec-b (compute-contextual-banned-digits (list r-big) "{\"price\":")))
      (assert-eq! 'cum-rej (car v-cum) #f)
      (assert-eq! 'cum-rule (cdr (assq 'rule (cdr v-cum))) "budget_exceeded")
      (assert-eq! 'big-rule-tag (car r-big) 'budget-exceeded)
      (assert-eq! 'budget-spec-allow (car spec-b) 'allow)
      (assert-eq! 'budget-bans-1 (memv 1 (cdr spec-b)) #f))
    ;; Hardened fail-closed make-contextual-rule & compute-contextual-banned-digits
    (assert-eq! 'malformed-violation (make-contextual-rule '((foo . "bar")) c) #f)
    (let ((c-nobud (parse-plan-contract (hash ("strict_json_lines" #t)))))
      (assert-eq! 'budget-rule-no-max (make-contextual-rule '((rule . "budget_exceeded") (offending . "900")) c-nobud) #f))
    (assert-eq! 'bad-rule-inf-ignored
                (compute-contextual-banned-digits (list (list 'budget-exceeded "500" +inf.0)) "{\"price\":")
                '()))
  (emit-refute-probe! "boundary" "plan-validator-contract-safety:finite-budget-multiline-jsonl-and-rules"))

(def (run-concurrency-probes!)
  (reset-plan-validator-fault-count!)
  (let* ((c (make-std-contract 200 #t))
         (threads
          (let lp ((i 0) (acc '()))
            (if (fx>= i 8)
              acc
              (lp (fx+ i 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let jlp ((j 0))
                          (when (fx< j 25)
                            (let ((ok (validate-plan-text c "{\"tool\":\"book_flight\",\"quote\":\"Q-1002\",\"price\":120}"))
                                  (bad (validate-plan-text c "{\"bad\": }")))
                              (assert-eq! 'conc-ok (car ok) #t)
                              (assert-eq! 'conc-bad (car bad) #f))
                            (jlp (fx+ j 1))))))
                    acc))))))
    (for-each thread-join! threads)
    (assert-eq! 'conc-fault-total (plan-validator-fault-count) 200))
  (emit-refute-probe! "concurrency" "plan-validator-contract-safety:concurrent-8thread-validate-and-fault-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps")))
        (c (make-std-contract 150 #t)))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (mb (itf-int (jref st "maxBudget")))
               (unsafe? (eq? (jref st "unsafeAdmit") #t)))
          (when (or unsafe? (fx<= mb 0))
            ;; Verify REAL production code rejects BOTH +inf.0 budget AND broken multi-line JSONL
            (let ((inf-c (parse-plan-contract (hash ("max_budget" +inf.0))))
                  (ml-v  (validate-plan-text c "not json\n{\"tool\":\"book_flight\",\"price\":50}")))
              (when (and (eq? inf-c #f)
                         (eq? (car ml-v) #f)
                         (equal? (cdr (assq 'rule (cdr ml-v))) "invalid_json_syntax"))
                (emit-refute-probe! "backward-refute" "plan-validator-contract-safety:attack:nonfinite-budget-or-multiline-json-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED mb=" mb)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi plan-validator-contract-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
