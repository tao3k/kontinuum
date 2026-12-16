;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Killer Feature: Gerbil-Parser Typed Structural LR Checkpoints
;;; + Gerbil-POO ObjectContract Incremental Semantic Verification
;;; + Delimited Continuation O(1) Rollback.

(import :clan/poo/object
        (only-in :clan/poo/type Type. Record define-type String Bool element? validate)
        :gerbil-parser/language-support/grammar
        (only-in :gerbil-parser/src/runtime/parser parse-source)
        (only-in :gerbil-parser/src/runtime/machine parser-machine-runtime parser-machine-grammar-digest)
        (only-in :gerbil-parser/src/runtime/lexer lex-source)
        (only-in :gerbil-parser/src/runtime/token token-kind token-lexeme)
        (only-in :gerbil-parser/src/runtime/lr-parser
                 lr-checkpoint?
                 lr-initial-checkpoint
                 lr-checkpoint-lexical-mode
                 lr-lexical-mode-terminals
                 lr-checkpoint-advance-shifts)
        (only-in :gerbil-parser/src/runtime/artifact
                 parse-artifact-success?
                 parse-artifact-events
                 token-event?
                 token-event-token-kind
                 token-event-lexeme)
        (only-in :tao3k/kontinuum/std/contracts/compiler-exec-capability
                 compiler-cap-kv-pool?
                 compiler-cap-reset
                 compiler-cap-backtrack!
                 compiler-cap-backtrack-effect?
                 compiler-cap-make-initial-paged-state
                 compiler-cap-state-fork
                 compiler-cap-state-append-token
                 compiler-cap-state-reclaim!
                 compiler-cap-state-tokens
                 compiler-cap-kv-pool-stats)
        "funcs.ss")

(export plan-dsl-syntax
        plan-dsl-grammar
        plan-dsl-parser-ir
        plan-dsl-parser
        PlanStepContract
        PlanBudgetContract
        parse-plan-source
        project-plan-poo
        validate-plan-poo
        lr-allowed-terminals-for-prefix
        token-allowed-by-lr?
        (struct-out decode-report)
        decode-with-structural-contract
        baseline-generate-then-retry
        run-adversarial-contract-benchmark
        validate-sql-dependent-contract
        run-dependent-sql-rollback-benchmark
        validate-json-plus-dependent-contract
        run-dependent-json-plus-rollback-benchmark
        validate-typescript-dependent-contract
        run-dependent-typescript-rollback-benchmark)

;;; ----------------------------------------------------------------------------
;;; 1. Typed Structural Grammar via Gerbil-Parser (deflanguage)
;;;    Example:
;;;      plan { budget = 100; step fetch = 30; step verify = 50; }
;;; ----------------------------------------------------------------------------
(deflanguage plan-dsl
  (syntax
    (lexical
     (root plan-file)
     (lex
      (whitespace Whitespace (whitespace+))
      (number Number (decimal-digit+))
      (identifier Identifier (identifier))
      (punctuation Punctuation (literals "{" "}" "=" ";"))
      (unknown Unknown (fallback)))
     (extras whitespace)
     (keywords "plan" "budget" "step")
     (recoveries)
     (conflicts reject)
     (case-insensitive #f)))
  (rules
    (plan-file
     (node PlanFile
           (seq
            (literal "plan")
            (literal "{")
            (field budget budget-decl)
            (field steps step-list)
            (literal "}"))))
    (budget-decl
     (node BudgetDecl
           (seq
            (literal "budget")
            (literal "=")
            (field limit number)
            (literal ";"))))
    (step-list
     (choice
      (node StepList (seq (field head step-decl) (field tail step-list)))
      step-decl))
    (step-decl
     (node StepDecl
           (seq
            (literal "step")
            (field name identifier)
            (literal "=")
            (field cost number)
            (literal ";"))))))

;;; ----------------------------------------------------------------------------
;;; 2. Gerbil-POO Structural & Dependent Semantic Contracts
;;;    (Expresses cross-field invariants JSON Schema / CFG cannot express!)
;;; ----------------------------------------------------------------------------
(define-type (PositiveBudget @ Type.)
  .element?: (lambda (v) (and (exact-integer? v) (<= 1 v 1000))))

(define-type (PositiveCost @ Type.)
  .element?: (lambda (v) (and (exact-integer? v) (<= 1 v 1000))))

(define-type (StepListType @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (pair? v)
                    (list-every (lambda (s)
                                  (and (element? PlanStepContract s)
                                       (fx> (string-length (.@ s name)) 0)))
                                v))))

(define-type PlanStepContract
  (.cc (Record name: [String]
               cost: [PositiveCost])
       identity: 'kontinuum.plan-step))

(define-type PlanBudgetContract
  (.cc (Record budget: [PositiveBudget]
               steps: [StepListType])
       identity: 'kontinuum.plan))

(for-each force-object
          (list PositiveBudget PositiveCost StepListType PlanStepContract PlanBudgetContract))

;;; Parse source using the compiled Gerbil-Parser machine and emit ParseArtifact v1.
(def (parse-plan-source (source : :string))
  (parse-source plan-dsl-parser source))

;;; Project accepted ParseArtifact v1 token events into a live Gerbil-POO object.
(def (project-plan-poo artifact)
  (unless (parse-artifact-success? artifact)
    (error "Cannot project rejected ParseArtifact" artifact))
  (let* ((events (parse-artifact-events artifact))
         (toks (filter (lambda (ev)
                         (and (token-event? ev)
                              (not (eq? (token-event-token-kind ev) 'whitespace))))
                       events))
         (budget-val #f)
         (step-acc '()))
    (let loop ((rest toks))
      (match rest
        ([]
         (.o budget: budget-val
             steps: (reverse step-acc)))
        ([ev1 ev2 ev3 . tail]
         (let ((lex1 (token-event-lexeme ev1)))
           (cond
            ((string=? lex1 "budget")
             ;; budget = <num> ;
             (set! budget-val (string->number (token-event-lexeme ev3)))
             (loop (if (pair? tail) (cdr tail) '())))
            ((string=? lex1 "step")
             ;; step <name> = <cost> ;
             (if (pair? tail)
               (let* ((step-name (token-event-lexeme ev2))
                      (cost-ev (car tail))
                      (cost-num (string->number (token-event-lexeme cost-ev))))
                 (set! step-acc (cons (.o name: step-name cost: cost-num) step-acc))
                 (loop (if (pair? (cdr tail)) (cddr tail) '())))
               (loop '())))
            (else
             (loop (cons* ev2 ev3 tail))))))
        ([_ . tail]
         (loop tail))))))

;;; Validate BOTH POO structural ObjectContract AND cross-field dependent semantics:
;;;   (a) POO PlanBudgetContract structural conformance
;;;   (b) sum(step.cost) <= budget
;;;   (c) step names are strictly unique
;;; Returns '() when valid, or a list of structured diagnostic symbols/records.
(def (validate-plan-poo plan-obj)
  => :list
  (if (not (element? PlanBudgetContract plan-obj))
    (list (list 'poo-structural-violation 1))
    (let* ((budget (.@ plan-obj budget))
           (steps (.@ plan-obj steps))
           (total-cost (foldl (lambda (s acc) (+ acc (.@ s cost))) 0 steps))
           (names (map (lambda (s) (.@ s name)) steps))
           (unique-names (list-dedup-strings names))
           (issues '()))
      (when (> total-cost budget)
        (set! issues
              (cons `(budget-exceeded (total . ,total-cost) (budget . ,budget))
                    issues)))
      (when (< (length unique-names) (length names))
        (set! issues
              (cons `(duplicate-step-name (names . ,names))
                    issues)))
      (:- (reverse issues) :list))))

;;; ----------------------------------------------------------------------------
;;; 3. Live Gerbil-Parser LR Checkpoint Next-Token Masking
;;; ----------------------------------------------------------------------------
(def (join-tokens (tokens :~ (list-of? string?) :- :list))
  => :string
  (join-space tokens))

;;; Query Gerbil-Parser's LR checkpoint for the exact allowed terminal set
;;; after shifting the current prefix.
(def (lr-allowed-terminals-for-prefix (prefix-tokens :~ (list-of? string?) :- :list))
  => :list
  (let* ((runtime (parser-machine-runtime plan-dsl-parser))
         (source (join-tokens prefix-tokens))
         (lexed (if (string=? source "")
                  '()
                  (lex-source plan-dsl-parser source)))
         (sig-tokens (filter (lambda (t) (not (eq? (token-kind t) 'whitespace))) lexed))
         ;; Drive LR checkpoint over already-accepted significant (non-trivia) tokens.
         (cp0 (lr-initial-checkpoint runtime sig-tokens)))
    (let ((cp (if (null? sig-tokens)
                cp0
                (let-values (((_status payload)
                              (lr-checkpoint-advance-shifts cp0 (length sig-tokens))))
                  payload))))
      (if (lr-checkpoint? cp)
        (:- (lr-lexical-mode-terminals (lr-checkpoint-lexical-mode cp)) :list)
        '()))))

;;; Check whether a candidate LLM token is legal under the current LR terminal set.
(def (token-allowed-by-lr? (candidate : :string) (allowed-terminals : :list))
  => :boolean
  (let* ((lexed (lex-source plan-dsl-parser candidate))
         (sig (filter (lambda (t) (not (eq? (token-kind t) 'whitespace))) lexed)))
    (and (fx= (length sig) 1)
         (let* ((tok (car sig))
                (kind (token-kind tok))
                (lexeme (token-lexeme tok)))
           (list-any
             (lambda (term)
               (match term
                 (['terminal 'literal lit]
                  (equal? (if (symbol? lit) (symbol->string lit) lit) lexeme))
                 (['terminal 'token tk]
                  (eq? tk kind))
                 (['terminal tk]
                  (eq? tk kind))
                 (['literal lit]
                  (equal? (if (symbol? lit) (symbol->string lit) lit) lexeme))
                 (['token tk]
                  (eq? tk kind))
                 (else
                  (or (equal? term lexeme)
                      (and (symbol? term) (eq? term kind))))))
             allowed-terminals)))))

;;; ----------------------------------------------------------------------------
;;; 4. Kontinuum Structural + POO Contract Guided Decoder with Continuation Rollback
;;; ----------------------------------------------------------------------------
(defstruct decode-report
  ((mode                : :symbol)
   (accepted?           : :boolean)
   (final-source        : :string)
   plan-poo
   (tokens-generated    : :fixnum)
   (tokens-wasted       : :fixnum)
   (syntax-masked-count : :fixnum)
   (contract-backtracks : :fixnum)
   (kv-blocks-reclaimed : :fixnum)
   (kv-pool-stats       : :list)
   grammar-digest)
  id: tao3k/kontinuum#decode-report
  transparent: #t
  final: #t)

;;; Extract a synthetic closed plan string from a partial prefix that ended at `;`
;;; so Gerbil-Parser + Gerbil-POO can validate incrementally after EVERY statement.
(def (incremental-check-prefix prefix-tokens)
  (let* ((rev (reverse prefix-tokens))
         (last-tok (and (pair? rev) (car rev))))
    (cond
     ;; Validate whenever a `step <name> = <cost> ;` statement closes!
     ((and last-tok (string=? last-tok ";")
           (member "step" prefix-tokens))
      (let* ((closed-source (string-append (join-tokens prefix-tokens) " }"))
             (artifact (parse-plan-source closed-source)))
        (if (parse-artifact-success? artifact)
          (let* ((poo-obj (project-plan-poo artifact))
                 (issues (validate-plan-poo poo-obj)))
            (if (null? issues)
              (values #t '() poo-obj)
              (values #f issues poo-obj)))
          (values #f '(syntax-error) #f))))
     (else
      (values #t '() #f)))))

;;; Run Kontinuum's contract-guided decoding using:
;;;   1. Gerbil-Parser LR checkpoint masking (drops illegal syntax tokens pre-sample)
;;;   2. Delimited continuation capture at statement checkpoints
;;;   3. Gerbil-POO ObjectContract + dependent semantic checks at every `;`
;;;   4. Instant continuation rollback + O(1) KV reclaim on semantic violation
;;;
;;; `model-step-fn` takes `(prefix-tokens banned-at-step)` and returns an ordered
;;; list of ranked candidate tokens (highest-probability first).
(def (decode-with-structural-contract (pool :~ compiler-cap-kv-pool?)
                                      (model-step-fn : :procedure)
                                      (max-steps : :fixnum := 64))
  => decode-report
  (when (fx<= max-steps 0)
    (error "decode-with-structural-contract requires max-steps > 0" max-steps))
  (let ((tokens-generated 0)
        (tokens-wasted 0)
        (syntax-masked 0)
        (backtracks 0)
        (kv-reclaimed 0)
        (banned-by-prefix (make-hash-table)))
    (def (prefix-key toks) (join-tokens toks))
    (def (get-banned toks) (or (hash-get banned-by-prefix (prefix-key toks)) '()))
    (def (ban-token! toks tok)
      (let ((k (prefix-key toks)))
        (hash-put! banned-by-prefix k (cons tok (or (hash-get banned-by-prefix k) '())))))

    ;; Recursive continuation-checkpointed decoder:
    ;; captures a delimited continuation at each valid statement boundary.
    (def (decode-loop st checkpoint-st checkpoint-prefix first-bad-tok-since-cp)
      (let* ((prefix (compiler-cap-state-tokens st))
             (done? (and (pair? prefix) (string=? (list-last prefix) "}"))))
        (if (or done? (>= tokens-generated max-steps))
          st
          (let* ((allowed (lr-allowed-terminals-for-prefix prefix))
                 (banned (get-banned prefix))
                 (raw-cands (model-step-fn prefix banned))
                 (valid-cands
                  (let loop-c ((cs raw-cands) (acc '()))
                    (if (null? cs)
                      (reverse acc)
                      (let ((c (car cs)))
                        (cond
                         ((member c banned) (loop-c (cdr cs) acc))
                         ((token-allowed-by-lr? c allowed) (loop-c (cdr cs) (cons c acc)))
                         (else
                          (set! syntax-masked (+ syntax-masked 1))
                          (loop-c (cdr cs) acc))))))))
            (if (null? valid-cands)
              ;; Trigger delimited continuation backtrack!
              (compiler-cap-backtrack! 'no-valid-candidate)
              (let* ((chosen (car valid-cands))
                     (next-st (compiler-cap-state-append-token st chosen))
                     (next-prefix (compiler-cap-state-tokens next-st))
                     (tracked-bad (or first-bad-tok-since-cp
                                      (and (not (equal? prefix checkpoint-prefix))
                                           #f)
                                      chosen)))
                (set! tokens-generated (+ tokens-generated 1))
                (let-values (((ok? issues _poo) (incremental-check-prefix next-prefix)))
                  (if ok?
                    ;; If a valid statement just closed, promote to new checkpoint!
                    (let ((is-boundary? (string=? chosen ";")))
                      (if is-boundary?
                        (let ((forked-cp (compiler-cap-state-fork next-st)))
                          (let ((res
                                 (compiler-cap-reset
                                   (decode-loop next-st forked-cp next-prefix #f))))
                            (if (compiler-cap-backtrack-effect? res)
                              (begin
                                (set! backtracks (+ backtracks 1))
                                (decode-loop (compiler-cap-state-fork forked-cp) forked-cp next-prefix #f))
                              (begin
                                (set! kv-reclaimed (+ kv-reclaimed (compiler-cap-state-reclaim! forked-cp)))
                                res))))
                        (decode-loop next-st checkpoint-st checkpoint-prefix
                                     (if (string=? chosen "=") #f tracked-bad))))
                    ;; POO semantic contract violated mid-stream!
                    ;; Reclaim bad statement's KV blocks, ban the offending value/step token,
                    ;; and immediately backtrack via delimited continuation!
                    (begin
                      (let* ((wasted (fxmax 0 (- (length next-prefix) (length checkpoint-prefix))))
                             ;; Ban the offending token based on which POO semantic invariant failed:
                             ;; - duplicate-step-name -> ban the step name token (4 tokens before end)
                             ;; - budget-exceeded     -> ban the cost token (2 tokens before end)
                             (dup-err? (list-any (lambda (iss) (and (pair? iss) (eq? (car iss) 'duplicate-step-name))) issues))
                             (plen (length next-prefix))
                             (ban-offset (fxmin plen (if dup-err? 4 2))))
                        (set! tokens-wasted (+ tokens-wasted wasted))
                        (when (fx>= ban-offset 1)
                          (let ((before-bad (list-drop-right next-prefix ban-offset))
                                (bad-tok (list-ref (reverse next-prefix) (fx- ban-offset 1))))
                            (ban-token! before-bad bad-tok)))
                        (set! kv-reclaimed (+ kv-reclaimed (compiler-cap-state-reclaim! next-st)))
                        (compiler-cap-backtrack! issues)))))))))))

    (let* ((init-st (compiler-cap-make-initial-paged-state pool))
           (root-cp (compiler-cap-state-fork init-st))
           (final-st
            (let retry ((cur-st init-st) (attempts 0))
              (let ((res (compiler-cap-reset (decode-loop cur-st root-cp '() #f))))
                (if (and (compiler-cap-backtrack-effect? res) (< attempts 8))
                  (begin
                    (set! backtracks (+ backtracks 1))
                    (retry (compiler-cap-state-fork root-cp) (+ attempts 1)))
                  (if (compiler-cap-backtrack-effect? res) cur-st res)))))
           (final-src (join-tokens (compiler-cap-state-tokens final-st)))
           (artifact (parse-plan-source final-src))
           (accepted? (parse-artifact-success? artifact))
           (poo-obj (and accepted? (project-plan-poo artifact)))
           (issues (if accepted? (validate-plan-poo poo-obj) '(syntax-error))))
      (set! kv-reclaimed (+ kv-reclaimed (compiler-cap-state-reclaim! root-cp)))
      (make-decode-report
       'kontinuum-structural-poo
       (and accepted? (null? issues))
       final-src
       poo-obj
       tokens-generated
       tokens-wasted
       syntax-masked
       backtracks
       kv-reclaimed
       (compiler-cap-kv-pool-stats pool)
       (parser-machine-grammar-digest plan-dsl-parser)))))

;;; Baseline comparator modeling vLLM + external post-hoc validator:
;;; Generates the full sequence blindly, validates only after `}`, and retries
;;; the ENTIRE sequence from scratch on failure.
(def (baseline-generate-then-retry (pool :~ compiler-cap-kv-pool?) (attempt-streams : :list))
  => decode-report
  (let ((tokens-generated 0)
        (tokens-wasted 0)
        (attempts 0)
        (kv-reclaimed 0))
    (let loop ((streams attempt-streams))
      (if (null? streams)
        (make-decode-report 'vllm-generate-then-retry #f "" #f
                            tokens-generated tokens-wasted 0 attempts
                            kv-reclaimed (compiler-cap-kv-pool-stats pool)
                            (parser-machine-grammar-digest plan-dsl-parser))
        (let* ((toks (car streams))
               (st (foldl (lambda (tok acc)
                           (set! tokens-generated (+ tokens-generated 1))
                           (compiler-cap-state-append-token acc tok))
                         (compiler-cap-make-initial-paged-state pool)
                         toks))
               (src (join-tokens toks))
               (artifact (parse-plan-source src))
               (accepted? (parse-artifact-success? artifact))
               (poo-obj (and accepted? (project-plan-poo artifact)))
               (issues (if accepted? (validate-plan-poo poo-obj) '(syntax-error))))
          (set! attempts (+ attempts 1))
          (if (and accepted? (null? issues))
            (make-decode-report
             'vllm-generate-then-retry
             #t
             src
             poo-obj
             tokens-generated
             tokens-wasted
             0
             (- attempts 1)
             kv-reclaimed
             (compiler-cap-kv-pool-stats pool)
             (parser-machine-grammar-digest plan-dsl-parser))
            (begin
              (set! tokens-wasted (+ tokens-wasted (length toks)))
              (set! kv-reclaimed (+ kv-reclaimed (compiler-cap-state-reclaim! st)))
              (loop (cdr streams)))))))))

;;; Multi-violation adversarial benchmark (Syntax traps + Duplicate Step Name
;;; + Cumulative Budget Overflow across a 3-step plan) comparing Kontinuum
;;; incremental rollback vs. stateless generate-then-retry.
(def (run-adversarial-contract-benchmark (kont-pool :~ compiler-cap-kv-pool?)
                                         (base-pool :~ compiler-cap-kv-pool?))
  => :list
  (let* ((model-step
          (lambda (prefix _banned)
            (case (length prefix)
              ((0) '("JUNK_HEADER" "plan"))
              ((1) '(";" "{"))
              ((2) '("budget"))
              ((3) '("="))
              ((4) '("100"))
              ((5) '(";"))
              ((6) '("step"))
              ((7) '("fetch"))
              ((8) '("="))
              ((9) '("30"))
              ((10) '(";"))
              ((11) '("step"))
              ;; Violation A: duplicate step name `fetch` (JSON Schema/CFG cannot catch!)
              ((12) '("fetch" "verify"))
              ((13) '("="))
              ((14) '("40"))
              ((15) '(";"))
              ((16) '("step"))
              ((17) '("deploy"))
              ((18) '("="))
              ;; Violation B: cumulative budget overflow 30+40+60=130 > 100!
              ((19) '("60" "25"))
              ((20) '(";"))
              ((21) '("INVALID_CLOSE" "}"))
              (else '()))))
         (kont-rep (decode-with-structural-contract kont-pool model-step 64))
         (base-rep
          (baseline-generate-then-retry
           base-pool
           '(("plan" "{" "budget" "=" "100" ";"
              "step" "fetch" "=" "30" ";"
              "step" "fetch" "=" "40" ";"
              "step" "deploy" "=" "60" ";" "}")
             ("plan" "{" "budget" "=" "100" ";"
              "step" "fetch" "=" "30" ";"
              "step" "verify" "=" "40" ";"
              "step" "deploy" "=" "60" ";" "}")
             ("plan" "{" "budget" "=" "100" ";"
              "step" "fetch" "=" "30" ";"
              "step" "verify" "=" "40" ";"
              "step" "deploy" "=" "25" ";" "}"))))
         (kont-wasted (decode-report-tokens-wasted kont-rep))
         (base-wasted (decode-report-tokens-wasted base-rep))
         (waste-reduction
          (if (> base-wasted 0)
            (- 1.0 (/ (exact->inexact kont-wasted) (exact->inexact base-wasted)))
            0.0)))
    `((kontinuum-accepted? . ,(decode-report-accepted? kont-rep))
      (kontinuum-tokens . ,(decode-report-tokens-generated kont-rep))
      (kontinuum-wasted . ,kont-wasted)
      (kontinuum-syntax-masks . ,(decode-report-syntax-masked-count kont-rep))
      (kontinuum-backtracks . ,(decode-report-contract-backtracks kont-rep))
      (baseline-tokens . ,(decode-report-tokens-generated base-rep))
      (baseline-wasted . ,base-wasted)
      (waste-reduction-pct . ,(inexact->exact (round (* 100.0 waste-reduction)))))))
