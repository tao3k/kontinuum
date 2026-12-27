;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
;;;
;;; Thin `:clan/poo` + CLOS-MOP Benchmark Suite, Strict Blind Memory-System Under Test
;;; (`Insert(h)` / `Query(q)` — `Theorem 98a`), & Difficulty Escalator Protocol.
;;; Delegates ALL Reasoning Policies (`MultiWindowTenantIsolationPolicy.`,
;;; `AscentDatalogCausalPolicy.`, `TemporalCausalityPolicy.`, `LosslessOrgFold1000MPolicy.`)
;;; directly to Memory (`features/org-gql-context/memory-reasoning-policy.ss`)!

(import (only-in :clan/poo/object .def .@ .ref .mix .o)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :std/string/misc string-trim)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/memory-reasoning-policy.ss"
        "./types.ss")

(export
  (import: "../org-gql-context/memory-reasoning-policy.ss")
  MemoryBenchSuite.
  MemoryBenchEscalator.
  MemorySystemUnderTest.
  bench-suite-load-case
  bench-suite-load-case$clos-generic
  bench-suite-compile-corpus
  bench-suite-compile-corpus$clos-generic
  bench-suite-evaluate-answer
  bench-suite-evaluate-answer$clos-generic
  bench-escalator-apply
  bench-escalator-apply$clos-generic
  mem-sys-reset!
  mem-sys-reset!$clos-generic
  mem-sys-insert!
  mem-sys-insert!$clos-generic
  mem-sys-query
  mem-sys-query$clos-generic
  mem-sys-answer
  mem-sys-answer$clos-generic
  bench-apply-escalator-pipeline
  bench-case->memory-item
  bench-truncate-context-to-budget
  bench-ci-contains?
  bench-word-boundary-contains?
  bench-normalize-phrase
  bench-collapse-ws-lower
  bench-extract-boxed-or-trim
  bench-looks-like-abstention?)

(declare (block) (standard-bindings) (extended-bindings))

(.def MemoryBenchSuite.
  suite-id:              'base-memory-bench-suite
  paper-arxiv:           "none"
  default-min-authority: 2
  default-fold-limit:    640
  zero-keywords?:        #t
  zero-rerank?:          #t
  zero-prompt-hacks?:    #t)

(.def MemoryBenchEscalator.
  escalator-id:    'identity-escalator
  difficulty-tier: 1)

;;; Strict Blind Memory System Protocol (`LME-V2 Section 3.3` & `MEME Section 4.1`,
;;; `Theorem 98a` Blind-Ingest Non-Interference):
;;;   - `mem-sys-reset!` clears per-episode/per-question state
;;;   - `mem-sys-insert!` accepts ONLY raw blind `ics-memory-bench-session` objects
;;;   - `mem-sys-query` returns `(values context-text retrieved-ids telemetry-alist)`
;;;   - `mem-sys-answer` produces `(values answer-text abstained? telemetry-alist)`
;;;     strictly from `(question, Trunc(context, budget))`.
(.def MemorySystemUnderTest.
  system-id:          'abstract-blind-memory-system
  blind-ingest-only?: #t
  default-ctx-budget: 200000)

(.defgeneric bench-suite-load-case (suite raw-record))
(.defgeneric bench-suite-compile-corpus (suite bcase ctx))
(.defgeneric bench-suite-evaluate-answer (suite bcase answer-text abstained?))
(.defgeneric bench-escalator-apply (escalator bcase))

(.defgeneric mem-sys-reset! (sys config))
(.defgeneric mem-sys-insert! (sys session))
(.defgeneric mem-sys-query (sys question query-opts))
(.defgeneric mem-sys-answer (sys question context-text reader-opts))

(.defmethod (bench-escalator-apply (esc (prototype MemoryBenchEscalator.)) bcase)
  bcase)

(.defmethod (mem-sys-reset! (sys (prototype MemorySystemUnderTest.)) config)
  (void))

(.defmethod (mem-sys-insert! (sys (prototype MemorySystemUnderTest.)) session)
  (error "MemorySystemUnderTest. subclass must implement mem-sys-insert!"))

(.defmethod (mem-sys-query (sys (prototype MemorySystemUnderTest.)) question query-opts)
  (values "" '() '((context-tokens . 0))))

(.defmethod (mem-sys-answer (sys (prototype MemorySystemUnderTest.)) question context-text reader-opts)
  (let ((reader-fn (and (list? reader-opts)
                        (let ((p (assq 'reader-fn reader-opts))) (and p (cdr p))))))
    (if (procedure? reader-fn)
      (reader-fn question context-text reader-opts)
      (values "\\boxed{UNKNOWN}" #t '((answer-tokens . 2))))))

(def (%ensure-session-window-tag (s : ics-memory-bench-session) (default-win : :string))
  => ics-memory-bench-session
  (let* ((tags (ics-memory-bench-session-tags s))
         (has-win? (let lp ((xs tags))
                     (cond ((null? xs) #f)
                           ((and (string? (car xs))
                                 (fx>= (string-length (car xs)) 4)
                                 (string=? (substring (car xs) 0 4) "win_"))
                            #t)
                           (else (lp (cdr xs)))))))
    (if has-win?
      s
      (make-ics-memory-bench-session
        (ics-memory-bench-session-session-id s)
        (ics-memory-bench-session-date-str s)
        (ics-memory-bench-session-valid-from-ts s)
        (ics-memory-bench-session-authority s)
        (ics-memory-bench-session-tenant s)
        (cons (ics-window-tag default-win) tags)
        (ics-memory-bench-session-l1-abstract s)
        (ics-memory-bench-session-turns s)
        (ics-memory-bench-session-is-pollution? s)
        (ics-memory-bench-session-pollution-kind s)))))

(.defmethod (bench-suite-compile-corpus (suite (prototype MemoryBenchSuite.)) bcase ctx)
  (using (bc bcase :- ics-bench-case)
    (let ((tagged-sess (map (lambda (s) (%ensure-session-window-tag s bc.window-id))
                            bc.sessions)))
      (ics-compile-memory-bench-corpus
        tagged-sess
        extra-insert-stmts: bc.extra-gql-inserts
        chain-after?: #f))))

(def (bench-apply-escalator-pipeline (bcase : ics-bench-case) (escalators : :list))
  => ics-bench-case
  (let lp ((es escalators) (cur bcase))
    (if (null? es)
      cur
      (lp (cdr es) (bench-escalator-apply (car es) cur)))))

;;; Zero-copy view adapting any `ics-bench-case` directly into Memory's existing
;;; `ics-memory-bench-item` for direct `ics-zero-fold-run-closed-loop` invocation!
(def (bench-case->memory-item (bcase : ics-bench-case)) => ics-memory-bench-item
  (using (bc bcase :- ics-bench-case)
    (make-ics-memory-bench-item
      bc.benchmark bc.case-id bc.category bc.question bc.gold-answer
      bc.question-date '() bc.abstention? #f bc.sessions)))

;;; Conservative `Trunc(c_i, budget)` enforcing `tokens(Trunc(c_i, B)) <= B`
;;; (`LME-V2 Section 3.3` & `Theorem 99b`, 4 chars/tok conservative bound).
(def (bench-truncate-context-to-budget (ctx-text : :string)
                                       (budget-toks : :integer))
  (let* ((max-chars (max 0 (* budget-toks 4)))
         (raw-len   (string-length ctx-text))
         (raw-toks  (if (fx= raw-len 0) 0 (quotient (+ raw-len 3) 4))))
    (if (<= raw-len max-chars)
      (values ctx-text raw-toks raw-toks)
      (values (substring ctx-text 0 max-chars) raw-toks budget-toks))))

;; ============================================================================
;; Pure Deterministic Answer Normalization Helpers (ZERO Regex!)
;; ============================================================================

;;; Zero-allocation case-insensitive substring search (`Theorem 120`):
;;; direct `char-ci=?` scan with ZERO `string-downcase` or `substring` allocations!
(def (bench-ci-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond ((fx= nn 0) #t)
          ((fx> nn hn) #f)
          (else
           (let ((lim (fx- hn nn))
                 (c0  (string-ref needle 0)))
             (let lp ((i 0))
               (cond
                 ((fx> i lim) #f)
                 ((char-ci=? (string-ref hay i) c0)
                  (let chk ((j 1))
                    (cond
                      ((fx>= j nn) #t)
                      ((char-ci=? (string-ref hay (fx+ i j)) (string-ref needle j))
                       (chk (fx+ j 1)))
                      (else (lp (fx+ i 1))))))
                 (else (lp (fx+ i 1))))))))))

(def (%word-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)))

;;; Exact pure-Scheme word-boundary search matching Python `re.search(r"\b...\b", hay)`
;;; (`lmev2_qa_eval_metrics.py` `norm_phrase_set_match` parity, ZERO regex!).
;;; Returns start index (fixnum) of first match at or after `start-pos`, or `#f`.
(def (bench-word-boundary-contains? (hay : :string)
                                    (needle : :string)
                                    start-pos: (start-pos : :fixnum := 0))
  (let* ((hn (string-length hay))
         (nn (string-length needle)))
    (cond
      ((fx= nn 0) start-pos)
      ((fx> (fx+ start-pos nn) hn) #f)
      (else
       (let ((first-wc? (%word-char? (string-ref needle 0)))
             (last-wc?  (%word-char? (string-ref needle (fx- nn 1)))))
         (let lp ((i start-pos))
           (cond
             ((fx> (fx+ i nn) hn) #f)
             ((and (string=? (substring hay i (fx+ i nn)) needle)
                   (or (not first-wc?)
                       (fx= i 0)
                       (not (%word-char? (string-ref hay (fx- i 1)))))
                   (or (not last-wc?)
                       (fx= (fx+ i nn) hn)
                       (not (%word-char? (string-ref hay (fx+ i nn))))))
              i)
             (else (lp (fx+ i 1))))))))))

;;; Exact `meme_judge.py` ER normalizer: `' '.join(text.lower().split())`
(def (bench-collapse-ws-lower (s : :string)) => :string
  (let* ((low (string-downcase s))
         (n   (string-length low))
         (os  (open-output-string))
         (prev-sp? #t))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref low i)))
        (if (or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return))
          (unless prev-sp? (write-char #\space os) (set! prev-sp? #t))
          (begin (write-char c os) (set! prev-sp? #f)))))
    (string-trim (get-output-string os))))

;;; Exact `lmev2_qa_eval_metrics.py` `normalize_phrase` parity (ZERO regex!).
(def (bench-normalize-phrase (s : :string)
                             lower?:            (lower? : :boolean := #t)
                             normalize-hyphen?: (norm-h? : :boolean := #t)
                             strip-punct?:      (strip-p? : :boolean := #t)) => :string
  (let* ((base (if lower? (string-downcase (string-trim s)) (string-trim s)))
         (n    (string-length base))
         (os   (open-output-string))
         (prev-sp? #t))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref base i)))
        (cond
          ((or (char-alphabetic? c) (char-numeric? c))
           (write-char c os) (set! prev-sp? #f))
          ((and norm-h? (or (char=? c #\-) (char=? c #\_)))
           (unless prev-sp? (write-char #\space os) (set! prev-sp? #t)))
          ((or (char=? c #\,) (char=? c #\;)
               (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return))
           (unless prev-sp? (write-char #\space os) (set! prev-sp? #t)))
          ((and (not norm-h?) (char=? c #\_))
           (write-char c os) (set! prev-sp? #f))
          ((not strip-p?)
           (write-char c os) (set! prev-sp? #f))
          (else
           ;; `re.sub(r"[^\w\s]", "", text)` removes punctuation without inserting space
           (void)))))
    (string-trim (get-output-string os))))

(def (bench-extract-boxed-or-trim (s : :string)) => :string
  (let* ((trimmed (string-trim (gql-strip-code-fences s)))
         (needle  "\\boxed{")
         (nn      (string-length needle))
         (tn      (string-length trimmed)))
    (let lp ((i 0) (last-pos #f))
      (if (fx> (fx+ i nn) tn)
        (if (not last-pos)
          trimmed
          (let ((start (fx+ last-pos nn)))
            (let depth-lp ((j start) (depth 1))
              (cond
                ((fx>= j tn) (string-trim (substring trimmed start tn)))
                ((char=? (string-ref trimmed j) #\{) (depth-lp (fx+ j 1) (fx+ depth 1)))
                ((char=? (string-ref trimmed j) #\})
                 (if (fx= depth 1)
                   (let ((res (string-trim (substring trimmed start j))))
                     (if (fx> (string-length res) 0) res trimmed))
                   (depth-lp (fx+ j 1) (fx- depth 1))))
                (else (depth-lp (fx+ j 1) depth))))))
        (if (string=? (substring trimmed i (fx+ i nn)) needle)
          (lp (fx+ i 1) i)
          (lp (fx+ i 1) last-pos))))))

(def (bench-looks-like-abstention? (ans : :string)) => :boolean
  (let ((t (string-trim ans)))
    (or (fx= (string-length t) 0)
        (gql-str-prefix-ci? t "ABSTAIN:")
        (bench-ci-contains? t "insufficient grounded evidence")
        (bench-ci-contains? t "i don't know")
        (bench-ci-contains? t "i do not know")
        (bench-ci-contains? t "don't have that information")
        (bench-ci-contains? t "do not have that information")
        (bench-ci-contains? t "not sure")
        (bench-ci-contains? t "no longer available")
        (bench-ci-contains? t "not mentioned in the")
        (bench-ci-contains? t "no such")
        (bench-ci-contains? t "does not exist")
        (bench-ci-contains? t "does not use")
        (bench-ci-contains? t "there is no")
        (bench-ci-contains? t "there are no")
        (bench-ci-contains? t "cannot determine")
        (bench-ci-contains? t "uncertain")
        (bench-ci-contains? t "explicitly removed")
        (bench-ci-contains? t "removed from memory"))))
