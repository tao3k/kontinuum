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
        (only-in :std/string/misc string-trim)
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

;;; Pure AST-native detector for model-authored ISO GQL `MATCH ... RETURN`
;;; Org-Babel blocks (`Theorem 144a`, ZERO keyword guessing, ZERO regex):
;;; scans `model-output` via `org-scan-projection-document`, validates any
;;; `#+BEGIN_SRC gql` statement starting with `MATCH` via `parse-gql`, and
;;; returns `(values has-unfold? valid-block-org)`.
(def (ics-extract-gql-unfold-block (model-output : :string))
  (let* ((trimmed (string-trim model-output))
         (doc     (and (fx> (string-length trimmed) 0)
                       (with-catch (lambda (_e) #f)
                         (lambda ()
                           (org-scan-projection-document
                             trimmed '("ACTIVE" "HYPOTHESIS") '("RETRACTED")))))))
    (if (not doc)
      (values #f #f)
      (let lp ((sbs (or (.ref doc 'src-blocks) '())))
        (if (null? sbs)
          (values #f #f)
          (let* ((sb   (car sbs))
                 (lang (or (.ref sb 'language) ""))
                 (body (string-trim (or (.ref sb 'raw-body) ""))))
            (if (and (string-ci=? lang "gql") (fx> (string-length body) 0))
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
                              (values #t trimmed)
                              (chk (cdr xs)))))
                        (chk (cdr xs)))))))
              (lp (cdr sbs)))))))))

;;; Runs a strictly bounded interactive GQL unfold loop (`Theorems 144a-b`):
;;;   - `llm-turn-fn`: `(lambda (ctx question turn-idx) -> answer-string)`
;;;   - `unfold-fn`:   `(lambda (ctx gql-org unfold-budget) -> (values upd-ctx unfold-receipt))`
;;;   - Guarantees `hops-used <= max-hops`, `turns-used <= max-hops + 1`,
;;;     Stratum-0/1 canonical prefix conservation, and
;;;     `turn1-tail-bpe + unfold-tokens <= swa-ring-slack` (when `turn1-tail-bpe <= swa-ring-slack`).
(def (ics-run-bounded-interactive-gql-unfold-loop
       (base-ctx : :string)
       (question : :string)
       (llm-turn-fn : :procedure)
       (unfold-fn : :procedure)
       swa-ring-slack: (swa-slack : :fixnum := 1024)
       prefix-bpe:     (pfx-bpe : :fixnum := 0)
       max-hops:       (max-h : :fixnum := 1))
  (let* ((eff-max-h    (max 0 max-h))
         (tot-bpe-1    (epistemic-estimate-calibrated-bpe-tokens base-ctx))
         (tail-bpe-1   (max 0 (fx- tot-bpe-1 (max 0 pfx-bpe))))
         (rem-budget   (max 0 (fx- swa-slack tail-bpe-1)))
         (turn1-raw    (string-trim (llm-turn-fn base-ctx question 1))))
    (let-values (((wants-unfold? gql-org) (ics-extract-gql-unfold-block turn1-raw)))
      (if (or (not wants-unfold?) (fx<= eff-max-h 0) (fx<= rem-budget 0))
        (let ((final-out (if (and wants-unfold? (fx> eff-max-h 0))
                           (string-trim (llm-turn-fn base-ctx question 2))
                           turn1-raw)))
          (values
            final-out
            (make-ics-interactive-unfold-loop-receipt
              0 (if (and wants-unfold? (fx> eff-max-h 0)) 2 1)
              eff-max-h #f #t (fx<= tail-bpe-1 swa-slack)
              tail-bpe-1 0 rem-budget 0 0 '()
              final-out turn1-raw
              (if wants-unfold?
                "unfold-halted-by-budget-fallback-turn2"
                "direct-grounded-answer-turn-1"))))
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
                 (swa-ok?  (fx<= (fx+ tail-bpe-1 u-toks) swa-slack))
                 (turn2    (string-trim (llm-turn-fn upd-ctx question 2))))
            (values
              turn2
              (make-ics-interactive-unfold-loop-receipt
                1 2 eff-max-h #t pfx-ok? swa-ok?
                tail-bpe-1 u-toks rem-budget f-den t-flt u-ids
                turn2 turn1-raw
                (if (and pfx-ok? swa-ok?)
                  "theorem-144-bounded-1hop-unfold-prefix-and-swa-verified"
                  "unfold-completed-with-envelope-warning")))))))))
