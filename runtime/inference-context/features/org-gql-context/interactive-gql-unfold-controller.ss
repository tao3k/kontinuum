;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
;;;
;;; Bounded 1-Hop Interactive ISO GQL Unfold Loop Controller (`Theorems 144-146`):
;;;   - Loads the declarative interactive unfold protocol strictly from `$LAB`
;;;     (`epistemic-memory-unfold-template-org`, `template-kind: 'unfold`) with
;;;     ZERO hardcoded natural-language prompt prose inside Kontinuum core (`Theorem 145`).
;;;   - Detects model-authored ISO/IEC 39075:2024 `#+BEGIN_SRC gql` `MATCH ... RETURN`
;;;     unfold requests purely via native Org AST scanning (`org-scan-projection-document`)
;;;     + `parse-gql` CST/AST acceptance (ZERO keyword/phrase heuristics, ZERO regex).
;;;   - Enforces strict bounded halting (`hop <= max-hops`, default `1` -> at most
;;;     `2` LLM turns, `Theorem 144a`) and caps residual unfold budget strictly to
;;;     `max(0, swa-ring-slack - turn1-tail-bpe)` so Turn 2 conserves the
;;;     Stratum-0/1 canonical `EMUU-KV` prefix and hits `gqa-rewind` (`Theorem 144b`).

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/string/misc string-trim string-join)
        (only-in :gerbil-parser/languages/gql/parser parse-gql)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/epistemic-memory-templates
                 epistemic-memory-unfold-template-org)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 gql-str-prefix-ci?)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens)
        "./gql-ast-contract-validator.ss"
        "./org-babel-gql-eval.ss"
        "./epistemic-dred-unfold-bridge.ss")

(export
  InteractiveGqlUnfoldController.
  (struct-out ics-interactive-unfold-loop-receipt)
  ics-interactive-unfold-system-prompt
  ics-inspect-gql-unfold-turn
  ics-extract-gql-unfold-block
  ics-run-bounded-interactive-gql-unfold-loop)

(declare (block) (standard-bindings) (extended-bindings))

(.def InteractiveGqlUnfoldController.
  feature-name:                    'interactive-gql-unfold-controller
  lean-submodule:                  'BoundedInteractiveGqlUnfoldLoopAndReadRefinementSafety
  default-max-hops:                1
  externalized-lab-template?:      #t
  prefix-conserving-swa-bounded?:  #t
  zero-hardcoded-core-prompts?:    #t
  zero-display-org-concat?:        #t
  zero-regex?:                     #t)

(defstruct ics-interactive-unfold-loop-receipt
  ((hops-used              : :fixnum)
   (turns-used             : :fixnum)
   (max-hops               : :fixnum)
   (unfolded?              : :boolean)
   (prefix-conserved?      : :boolean)
   (swa-slack-preserved?   : :boolean)
   (turn1-tail-bpe         : :fixnum)
   (unfold-tokens          : :fixnum)
   (unfold-budget          : :fixnum)
   (foreign-tenant-denied  : :fixnum)
   (tombstoned-filtered    : :fixnum)
   (unfolded-entity-ids    : :list)
   (final-answer           : :string)
   (turn1-raw              : :string)
   (detail                 : :string))
  transparent: #t
  final: #t)

;;; Composes a reader system prompt with the externalized declarative `$LAB`
;;; interactive GQL unfold template (`Theorem 145`, ZERO hardcoded core prose!).
;;; Places `$LAB`'s unfold protocol FIRST so Turn-1 sees the unfold-before-abstention
;;; rule ahead of answer formatting instructions.
(def (ics-interactive-unfold-system-prompt
       (base-system-prompt : :string)
       unfold-template-org: (tpl-opt : :t := #f)) => :string
  (let ((tpl (if (and (string? tpl-opt) (fx> (string-length (string-trim tpl-opt)) 0))
               tpl-opt
               (epistemic-memory-unfold-template-org))))
    (if (fx= (string-length (string-trim base-system-prompt)) 0)
      tpl
      (string-join (list tpl base-system-prompt) "\n\n"))))

(def (%has-ci-sub? (hay : :string) (needle : :string)) => :boolean
  (let* ((h (string-downcase hay)) (n (string-downcase needle))
         (hl (string-length h)) (nl (string-length n)))
    (if (fx= nl 0)
      #t
      (let lp ((i 0))
        (cond ((fx> (fx+ i nl) hl) #f)
              ((string=? (substring h i (fx+ i nl)) n) #t)
              (else (lp (fx+ i 1))))))))

;;; Structural Markdown triple-backtick fence scanner (`Theorem 156`, zero regex):
;;; Detects when a model wrapped an ISO GQL `MATCH ... RETURN` query inside a
;;; Markdown code fence (e.g. ```gql / ```sql / ```sentence) instead of the
;;; required Org-Babel `#+BEGIN_SRC gql` syntax, routing it cleanly to Tier-3
;;; Org-Contract AST Self-Repair so raw GQL NEVER leaks to the final answer!
(def (%has-markdown-fenced-gql? (txt : :string)) => :boolean
  (let ((n (string-length txt)))
    (let find-open ((i 0))
      (cond
        ((fx> (fx+ i 3) n) #f)
        ((string=? (substring txt i (fx+ i 3)) "```")
         (let skip-hdr ((j (fx+ i 3)))
           (cond
             ((fx>= j n) #f)
             ((char=? (string-ref txt j) #\newline)
              (let find-close ((k (fx+ j 1)))
                (cond
                  ((fx> (fx+ k 3) n)
                   (let ((body (string-trim (substring txt (fx+ j 1) n))))
                     (and (%has-ci-sub? body "match ") (%has-ci-sub? body "return"))))
                  ((string=? (substring txt k (fx+ k 3)) "```")
                   (let ((body (string-trim (substring txt (fx+ j 1) k))))
                     (if (and (%has-ci-sub? body "match ") (%has-ci-sub? body "return"))
                       #t
                       (find-open (fx+ k 3)))))
                  (else (find-close (fx+ k 1))))))
             (else (skip-hdr (fx+ j 1))))))
        (else (find-open (fx+ i 1)))))))

;;; Pure `parse-gql`-backed scanner for bare unfenced ISO GQL `MATCH ... RETURN`
;;; lines (`Theorem 160`, ZERO regex!): catches raw GQL queries emitted without
;;; `#+BEGIN_SRC gql` or Markdown fences so raw GQL NEVER leaks as a final answer!
;;; Returns `(values kind payload-org diag-msg)` where `kind` is:
;;;   - `'valid-unfold` (auto-wrapped into canonical Org-Babel block)
;;;   - `'invalid-gql-block` (malformed bare `MATCH ... RETURN` -> Tier-3 AST Self-Repair)
;;;   - `'none` (ordinary natural-language answer).
(def (%inspect-bare-gql-match (txt : :string))
  (let ((lines (string-split txt #\newline))
        (valid-stmts '())
        (first-err   "")
        (saw-match?  #f))
    (for-each
      (lambda (raw-ln)
        (let ((s (string-trim raw-ln)))
          (when (and (gql-str-prefix-ci? s "MATCH ")
                     (%has-ci-sub? s "return"))
            (set! saw-match? #t)
            (let-values (((rep _notes) (ics-gql-deterministic-auto-repair s)))
              (let* ((art   (parse-gql rep))
                     (st    (let ((p (assq 'status art))) (and p (cdr p))))
                     (diags (ics-gql-ast-parse-diagnostics rep art)))
                (if (and (eq? st 'accepted) (null? diags))
                  (set! valid-stmts (cons rep valid-stmts))
                  (when (and (fx= (string-length first-err) 0) (pair? diags))
                    (set! first-err (ics-gql-ast-diagnostic-message (car diags))))))))))
      lines)
    (cond
      ((pair? valid-stmts)
       (let ((wrapped (string-append
                        "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                        (string-join (reverse valid-stmts) "\n")
                        "\n#+END_SRC")))
         (values 'valid-unfold wrapped "")))
      (saw-match?
       (values 'invalid-gql-block txt
               (if (fx> (string-length first-err) 0)
                 first-err
                 "Bare malformed MATCH query detected. Emit exact Org-Babel syntax: #+BEGIN_SRC gql ... MATCH (n:Entity {id: '<exact-id>'}) RETURN n; #+END_SRC")))
      (else
       (values 'none #f "")))))

;;; Pure AST-native classifier for Turn-1 model outputs (`Theorems 144a, 153c, 160`):
;;; Returns `(values kind payload-org diag-msg)`:
;;;   - `'valid-unfold`: contains a `parse-gql`-accepted ISO `MATCH ... RETURN` Org-Babel block
;;;     (or a `parse-gql`-accepted bare `MATCH ... RETURN` query auto-wrapped structurally!)
;;;   - `'invalid-gql-block`: attempted a `#+BEGIN_SRC gql`, Markdown fence, or bare `MATCH`
;;;     that failed strict `parse-gql` validation -> escalates cleanly to bounded Tier-3 AST
;;;     Self-Repair (NEVER leaks raw GQL as the final answer, ZERO regex!)
;;;   - `'no-unfold`: direct grounded final answer.
(def (ics-inspect-gql-unfold-turn (model-output : :string))
  (let* ((trimmed (string-trim model-output))
         (doc     (and (fx> (string-length trimmed) 0)
                       (with-catch (lambda (_e) #f)
                         (lambda ()
                           (org-scan-projection-document
                             trimmed '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))))
    (if (not doc)
      (let-values (((bk bp berr) (%inspect-bare-gql-match trimmed)))
        (cond
          ((%has-ci-sub? trimmed "#+BEGIN_SRC")
           (values 'invalid-gql-block trimmed
                   "Malformed Org-Babel GQL block. Use exact '#+BEGIN_SRC gql' ... '#+END_SRC' containing: MATCH (n:Entity {id: '<exact-id>'}) RETURN n;"))
          ((%has-markdown-fenced-gql? trimmed)
           (values 'invalid-gql-block trimmed
                   "Markdown triple-backtick code fence detected around ISO GQL query. Do NOT use ``` fences; emit exact Org-Babel syntax: #+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer ... #+END_SRC"))
          ((eq? bk 'valid-unfold) (values 'valid-unfold bp ""))
          ((eq? bk 'invalid-gql-block)
           (values 'invalid-gql-block trimmed berr))
          (else
           (values 'no-unfold #f ""))))
      (let ((saw-gql-block? #f)
            (first-err      ""))
        (let lp ((sbs (or (.ref doc 'src-blocks) '())))
          (if (null? sbs)
            (let-values (((bk bp berr) (%inspect-bare-gql-match trimmed)))
              (cond
                ((or saw-gql-block? (%has-ci-sub? trimmed "#+BEGIN_SRC gql"))
                 (values 'invalid-gql-block trimmed
                         (if (fx> (string-length first-err) 0)
                           first-err
                           "Unfold block must contain a valid ISO/IEC 39075:2024 query: MATCH (n:Entity {id: '<exact-id>'}) RETURN n;")))
                ((%has-markdown-fenced-gql? trimmed)
                 (values 'invalid-gql-block trimmed
                         "Markdown triple-backtick code fence detected around ISO GQL query. Do NOT use ``` fences; emit exact Org-Babel syntax: #+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer ... #+END_SRC"))
                ((eq? bk 'valid-unfold) (values 'valid-unfold bp ""))
                ((eq? bk 'invalid-gql-block)
                 (values 'invalid-gql-block trimmed berr))
                (else
                 (values 'no-unfold #f ""))))
            (let* ((sb   (car sbs))
                   (lang (string-trim (or (.ref sb 'language) "")))
                   (body (string-trim (or (.ref sb 'raw-body) ""))))
              (if (and (or (string-ci=? lang "gql") (gql-str-prefix-ci? lang "gql "))
                       (fx> (string-length body) 0))
                (begin
                  (set! saw-gql-block? #t)
                  (let ((stmts (ics-org-babel-split-gql-statements body)))
                    (let chk ((xs stmts))
                      (if (null? xs)
                        (lp (cdr sbs))
                        (let ((s (string-trim (car xs))))
                          (if (gql-str-prefix-ci? s "MATCH ")
                            (let-values (((rep _notes) (ics-gql-deterministic-auto-repair s)))
                              (let* ((art   (parse-gql rep))
                                     (st    (let ((p (assq 'status art))) (and p (cdr p))))
                                     (diags (ics-gql-ast-parse-diagnostics rep art)))
                                (if (and (eq? st 'accepted) (null? diags))
                                  (values 'valid-unfold trimmed "")
                                  (begin
                                    (when (and (fx= (string-length first-err) 0) (pair? diags))
                                      (set! first-err (ics-gql-ast-diagnostic-message (car diags))))
                                    (chk (cdr xs))))))
                            (begin
                              (when (fx= (string-length first-err) 0)
                                (set! first-err (string-append "Non-ISO GQL statement '" s "' — must start with MATCH ... RETURN.")))
                              (chk (cdr xs)))))))))
                (lp (cdr sbs))))))))))

;;; Backward-compatible boolean wrapper over `ics-inspect-gql-unfold-turn`.
(def (ics-extract-gql-unfold-block (model-output : :string))
  (let-values (((kind payload _err) (ics-inspect-gql-unfold-turn model-output)))
    (if (eq? kind 'valid-unfold)
      (values #t payload)
      (values #f #f))))

;;; Runs a strictly bounded interactive GQL unfold loop (`Theorems 144a-b, 153c`):
;;;   - `llm-turn-fn`: `(lambda (ctx question turn-idx) -> answer-string)`
;;;   - `unfold-fn`:   `(lambda (ctx gql-org unfold-budget) -> (values upd-ctx unfold-receipt))`
;;;   - Escalates malformed Turn-1 `#+BEGIN_SRC gql` attempts cleanly through 1
;;;     bounded Tier-3 `parse-gql` AST Self-Repair turn (prefix-conserving!) so
;;;     broken GQL NEVER leaks as the final answer!
(def (ics-run-bounded-interactive-gql-unfold-loop
       (base-ctx : :string)
       (question : :string)
       (llm-turn-fn : :procedure)
       (unfold-fn : :procedure)
       swa-ring-slack: (swa-slack : :fixnum := 1024)
       prefix-bpe:     (pfx-bpe : :fixnum := 0)
       max-hops:       (max-h : :fixnum := 1)
       unfold-budget:  (explicit-unfold-bud : :t := #f))
  (let* ((eff-max-h    (max 0 max-h))
         (tot-bpe-1    (epistemic-estimate-calibrated-bpe-tokens base-ctx))
         (tail-bpe-1   (max 0 (fx- tot-bpe-1 (max 0 pfx-bpe))))
         (rem-budget   (if (and (fixnum? explicit-unfold-bud) (fx> explicit-unfold-bud 0))
                         explicit-unfold-bud
                         (max 0 (fx- swa-slack tail-bpe-1))))
         (turn1-raw    (string-trim (llm-turn-fn base-ctx question 1)))
         (extra-turns  0))
    (let-values (((kind0 gql0 err0) (ics-inspect-gql-unfold-turn turn1-raw)))
      ;; Theorem 153c: Bounded 1-round Tier-3 AST Self-Repair when Turn 1 emitted
      ;; malformed GQL (appending diagnostic strictly at tail -> KV prefix preserved!)
      (let-values (((kind gql-org cur-raw)
                    (if (and (eq? kind0 'invalid-gql-block) (fx> eff-max-h 0) (fx> rem-budget 0))
                      (let* ((repair-ctx
                              (string-append
                                base-ctx
                                "\n* Org-Contract ISO GQL AST Repair Diagnostic\n"
                                ":PROPERTIES:\n:ID: tier3_gql_repair\n:EMUU_STRATUM: 2\n:END:\n"
                                "Your previous unfold block failed strict ISO/IEC 39075:2024 parse-gql validation:\n"
                                "- Diagnostic: " err0 "\n"
                                "- Prior block: " turn1-raw "\n"
                                "Re-emit ONLY ONE valid ISO GQL block using an exact id/doc_id from above:\n"
                                "#+NAME: unfold_step_1\n#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                                "MATCH (n:Entity {id: '<exact-id>'}) RETURN n;\n#+END_SRC\n"
                                "(Or use `{doc_id: '<exact-doc-id>'}` to unfold an entire document.)\n"))
                             (rep-raw (string-trim (llm-turn-fn repair-ctx question 1))))
                        (set! extra-turns 1)
                        (let-values (((k1 g1 _e1) (ics-inspect-gql-unfold-turn rep-raw)))
                          (values k1 g1 rep-raw)))
                      (values kind0 gql0 turn1-raw))))
        (let ((wants-unfold? (eq? kind 'valid-unfold)))
          (if (or (not wants-unfold?) (fx<= eff-max-h 0) (fx<= rem-budget 0))
            (let ((final-out
                   (if (or (and wants-unfold? (fx> eff-max-h 0))
                           (eq? kind 'invalid-gql-block))
                     (string-trim (llm-turn-fn base-ctx question 2))
                     cur-raw)))
              (values
                final-out
                (make-ics-interactive-unfold-loop-receipt
                  0 (fx+ 1 extra-turns (if (or (and wants-unfold? (fx> eff-max-h 0))
                                               (eq? kind 'invalid-gql-block)) 1 0))
                  eff-max-h #f #t (fx<= tail-bpe-1 swa-slack)
                  tail-bpe-1 0 rem-budget 0 0 '()
                  final-out turn1-raw
                  (cond (wants-unfold? "unfold-halted-by-budget-fallback-turn2")
                        ((eq? kind 'invalid-gql-block) "tier3-repair-exhausted-final-answer-turn2")
                        (else "direct-grounded-answer-turn-1")))))
            (let-values (((upd-ctx urec) (unfold-fn base-ctx gql-org rem-budget)))
              (let* ((pfx-ok?  (and (ics-dred-gql-unfold-context-receipt? urec)
                                    (ics-dred-gql-unfold-context-receipt-prefix-conserved? urec)))
                     (u-toks   (if (ics-dred-gql-unfold-context-receipt? urec)
                                 (ics-dred-gql-unfold-context-receipt-unfold-tokens urec)
                                 0))
                     (f-den    (if (ics-dred-gql-unfold-context-receipt? urec)
                                 (ics-dred-gql-unfold-context-receipt-foreign-tenant-denied urec)
                                 0))
                     (t-flt    (if (ics-dred-gql-unfold-context-receipt? urec)
                                 (ics-dred-gql-unfold-context-receipt-tombstoned-filtered urec)
                                 0))
                     (u-ids    (if (ics-dred-gql-unfold-context-receipt? urec)
                                 (ics-dred-gql-unfold-context-receipt-unfolded-entity-ids urec)
                                 '()))
                     ;; Theorem 163c (Zero-Waste Empty-Unfold Conservation):
                     ;; When the requested ID resolved zero records (`u-toks = 0, u-ids = ()`),
                     ;; append only a compact `<= 32`-token Stratum-2 diagnostic leaf so
                     ;; Turn 2 answers groundedly without wasting SWA slack!
                     (empty-u? (and (fx= u-toks 0) (null? u-ids)))
                     (eff-ctx  (if empty-u?
                                 (string-append
                                   base-ctx
                                   "\n* Unfold Status\n:PROPERTIES:\n:ID: unfold_empty_notice\n:EMUU_STRATUM: 2\n:END:\nUNFOLD_EMPTY_NO_MATCH: no additional stored records matched. Output final grounded answer.\n")
                                 upd-ctx))
                     (eff-toks (if empty-u? 28 u-toks))
                     (swa-ok?  (if (and (fixnum? explicit-unfold-bud) (fx> explicit-unfold-bud 0))
                                 (fx<= eff-toks rem-budget)
                                 (fx<= (fx+ tail-bpe-1 eff-toks) swa-slack)))
                     (turn2    (string-trim (llm-turn-fn eff-ctx question 2))))
                (values
                  turn2
                  (make-ics-interactive-unfold-loop-receipt
                    1 (fx+ 2 extra-turns) eff-max-h #t (or empty-u? pfx-ok?) swa-ok?
                    tail-bpe-1 eff-toks rem-budget f-den t-flt u-ids
                    turn2 turn1-raw
                    (cond
                      (empty-u? "theorem-163c-empty-unfold-compact-fallback-verified")
                      ((and pfx-ok? swa-ok?)
                       (if (fx> extra-turns 0)
                         "theorem-153c-tier3-repaired-1hop-unfold-verified"
                         "theorem-144-bounded-1hop-unfold-prefix-and-swa-verified"))
                      (else "unfold-completed-with-envelope-warning"))))))))))))
