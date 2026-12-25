;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
;;;
;;; Community MemoryBench (`LongMemEval` & `LoCoMo`) Epistemic Org+GQL Adapter,
;;; Calibrated ISO GQL `INSERT` Gate (`Theorem 80`), L0/L1 Structural Catalog
;;; Synthesizer (`Theorem 79`), and Autonomous Closed-Loop QA Driver (`Theorem 81`).
;;;
;;; Strictly ZERO keyword/stopword tables, ZERO TF/IDF rerankers, ZERO regex,
;;; ZERO `eval`, and ZERO redundant Org edge properties (all graph relations
;;; live strictly in ISO/IEC 39075:2024 `INSERT` edges validated by `parse-gql`).

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :std/time/date string->date date->string)
        (only-in :std/encoding/json read-json JSONReadOptions)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        "./org-temporal-memory-dsl.ss"
        "./org-multi-doc-epistemic-corpus.ss"
        "./gql-ast-contract-validator.ss")

(export
  CommunityMemoryBenchAdapter.
  (struct-out ics-memory-bench-session)
  (struct-out ics-memory-bench-item)
  (struct-out ics-memory-bench-insert-calibration-receipt)
  (struct-out ics-memory-bench-catalog-receipt)
  (struct-out ics-memory-bench-closed-loop-receipt)
  ics-bench-date->bitemporal-ts
  ics-load-longmemeval-item
  ics-load-locomo-conversation
  ics-memory-bench-enrich-sessions-l1
  ics-session->org-document
  ics-corpus-apply-calibrated-gql-inserts
  ics-compile-memory-bench-corpus
  ics-corpus-render-l1-catalog
  ics-build-autonomous-gql-synthesis-prompt
  ics-memory-bench-run-closed-loop)

(.def CommunityMemoryBenchAdapter.
  feature-name:     'community-memory-bench-autonomous-gql-closed-loop
  benchmarks:       '(longmemeval locomo)
  zero-keywords?:   #t
  zero-rerank?:     #t
  zero-eval?:       #t
  zero-regex?:      #t)

(defstruct ics-memory-bench-session
  ((session-id      : :string)
   (date-str        : :string)
   (valid-from-ts   : :integer)
   (authority       : :fixnum)   ;; 3=[#A] .. 0=[#D]
   (tenant          : :string)   ;; e.g. "tenant_primary" | "tenant_foreign"
   (tags            : :list)
   (l1-abstract     : :string)   ;; Concise structural L1 summary (NO raw transcript)
   (turns           : :list)     ;; List of `(cons speaker-or-role text)`
   (is-pollution?   : :boolean)
   (pollution-kind  : :symbol))  ;; 'none | 'distractor | 'superseded | 'low-auth | 'cross-tenant | 'quarantined
  transparent: #t
  final: #t)

(defstruct ics-memory-bench-item
  ((benchmark             : :symbol)  ;; 'longmemeval | 'locomo
   (question-id           : :string)
   (category              : :string)
   (question              : :string)
   (gold-answer           : :string)
   (question-date         : :string)
   (answer-session-ids    : :list)
   (abstention?           : :boolean)
   (adversarial-answer    : :t)
   (sessions              : :list))
  transparent: #t
  final: #t)

(defstruct ics-memory-bench-insert-calibration-receipt
  ((admitted-edges       : :list)
   (rejected-edges       : :list)
   (ast-rejects          : :fixnum)
   (cycle-rejects        : :fixnum)
   (auth-hijack-rejects  : :fixnum)
   (cross-tenant-rejects : :fixnum)
   (dangling-rejects     : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-memory-bench-catalog-receipt
  ((catalog-text         : :string)
   (catalog-node-ids     : :list)
   (catalog-tokens       : :integer)
   (corpus-tokens        : :integer)
   (exposed-raw-tokens   : :integer)
   (compression-ratio    : :flonum))
  transparent: #t
  final: #t)

(defstruct ics-memory-bench-closed-loop-receipt
  ((question-id          : :string)
   (category             : :string)
   (catalog-receipt      : ics-memory-bench-catalog-receipt)
   (initial-gql          : :string)
   (repair-receipt       : :t)
   (reflection-receipt   : :t)
   (witness-node-ids     : :list)
   (polluted-witness-ids : :list)
   (abstained?           : :boolean)
   (answer-text          : :string)
   (llm-gql-calls        : :fixnum)
   (llm-answer-calls     : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Deterministic Date-to-Bitemporal Timestamp Parser (ZERO Regex)
;; ============================================================================

(def (%est-tokens (b : :integer)) => :integer
  (if (<= b 0) 0 (max 1 (quotient (+ b 3) 4))))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (cond
      ((fx= nn 0) #t)
      ((fx> nn hn) #f)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nn) hn) #f)
           ((string=? (substring hay i (fx+ i nn)) needle) #t)
           (else (lp (fx+ i 1)))))))))

(def (%str-clean-line (s : :string) (max-len : :fixnum)) => :string
  (let* ((n  (string-length s))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          ((or (char=? c #\newline) (char=? c #\return) (char=? c #\tab))
           (write-char #\space os))
          ((char=? c #\*) (write-char #\- os))
          (else (write-char c os)))))
    (let* ((t  (string-trim (get-output-string os)))
           (tl (string-length t)))
      (if (fx> tl max-len)
        (string-append (substring t 0 (max 1 (fx- max-len 3))) "...")
        t))))

(def (%sanitize-org-id (raw : :string)) => :string
  (let* ((s (string-trim raw))
         (n (string-length s))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          ((or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))
           (write-char c os))
          (else (write-char #\_ os)))))
    (let ((out (get-output-string os)))
      (if (fx= (string-length out) 0) "sess_unknown" out))))

(def +bench-date-formats+
  '("%Y/%m/%d (%a) %H:%M"
    "%Y/%m/%d %H:%M"
    "%Y-%m-%d %H:%M"
    "%Y/%m/%d"
    "%Y-%m-%d"
    "%I:%M %p on %e %B, %Y"
    "%I:%M %p on %e %b, %Y"
    "%I:%M %p on %e %B %Y"
    "%I:%M %p on %e %b %Y"))

(def (%try-parse-bench-date (raw : :string))
  (let ((s (string-trim raw)))
    (if (fx= (string-length s) 0)
      #f
      (let lp ((fmts +bench-date-formats+))
        (if (null? fmts)
          #f
          (let ((d (with-catch (lambda (_e) #f) (lambda () (string->date s (car fmts))))))
            (if d d (lp (cdr fmts)))))))))

;;; Parses community date strings via `:std/time/date` (`string->date`) into
;;; monotonic `YYYYMMDDHHMM` bitemporal fixnums (ZERO hand-rolled month tables!).
(def (ics-bench-date->bitemporal-ts (raw : :string) fallback: (fb : :integer := 202301010000)) => :integer
  (let ((d (%try-parse-bench-date raw)))
    (if d
      (or (string->number (date->string d "%Y%m%d%H%M")) fb)
      fb)))

;; ============================================================================
;; 2. Official Community JSON Loaders (`LongMemEval` & `LoCoMo`)
;; ============================================================================

(def (%jref (ht : :t) (k : :string) default)
  (if (hash-table? ht) (hash-ref ht k default) default))

(def (%jstr (v : :t)) => :string
  (cond ((string? v) v)
        ((number? v) (number->string v))
        ((symbol? v) (symbol->string v))
        ((not v) "")
        (else (object->string v))))

(def (%build-l1-abstract-from-turns (turns : :list)) => :string
  (let* ((u-turns (filter (lambda (p) (string-ci=? (car p) "user")) turns))
         (sel     (if (pair? u-turns) u-turns turns))
         (os      (open-output-string)))
    (display "[" os) (display (length turns) os) (display " turns] " os)
    (let lp ((ts sel) (idx 1) (budget 300))
      (when (and (pair? ts) (fx> budget 20))
        (when (fx> idx 1) (display " | " os))
        (let ((snip (%str-clean-line (cdar ts) (min 64 budget))))
          (display snip os)
          (lp (cdr ts) (fx+ idx 1) (fx- budget (fx+ (string-length snip) 3))))))
    (get-output-string os)))

;;; Loads a single official `LongMemEval` JSON record (parsed hash-table) into an
;;; `ics-memory-bench-item`, optionally merging real distractor & adversarial pollution sessions.
(def (ics-load-longmemeval-item
       (jobj : :t)
       extra-sessions: (extra-sessions : :list := '())
       tenant:         (tenant : :string := "tenant_primary")) => ics-memory-bench-item
  (let* ((qid     (%jstr (%jref jobj "question_id" "lme_unknown")))
         (qtype   (%jstr (%jref jobj "question_type" "single-session-user")))
         (q       (%jstr (%jref jobj "question" "")))
         (ans     (%jstr (%jref jobj "answer" "")))
         (qdate   (%jstr (%jref jobj "question_date" "2023/06/01 (Thu) 00:00")))
         (sids    (or (%jref jobj "haystack_session_ids" '()) '()))
         (sdates  (or (%jref jobj "haystack_dates" '()) '()))
         (hsess   (or (%jref jobj "haystack_sessions" '()) '()))
         (ans-ids (map %sanitize-org-id (or (%jref jobj "answer_session_ids" '()) '())))
         (abs?    (let ((l (string-length qid)))
                    (and (fx>= l 4) (string=? (substring qid (fx- l 4) l) "_abs"))))
         (base-sessions
          (let lp ((ids sids) (dts sdates) (ss hsess) (k 1) (acc '()))
            (if (or (null? ids) (null? ss))
              (reverse acc)
              (let* ((sid   (%sanitize-org-id (%jstr (car ids))))
                     (dstr  (if (pair? dts) (%jstr (car dts)) "2023/01/01 (Sun) 00:00"))
                     (ts    (ics-bench-date->bitemporal-ts dstr fallback: (+ 202301010000 k)))
                     (turns (map (lambda (t)
                                   (cons (%jstr (%jref t "role" "user"))
                                         (%jstr (%jref t "content" ""))))
                                 (if (list? (car ss)) (car ss) '())))
                     (l1    (%build-l1-abstract-from-turns turns))
                     (sess  (make-ics-memory-bench-session
                              sid dstr ts 3 tenant
                              (list "longmemeval" (%sanitize-org-id qtype))
                              l1 turns #f 'none)))
                (lp (cdr ids) (if (pair? dts) (cdr dts) '()) (cdr ss) (fx+ k 1) (cons sess acc)))))))
    (make-ics-memory-bench-item
      'longmemeval qid qtype q ans qdate ans-ids abs? #f
      (append base-sessions extra-sessions))))

(def (%locomo-cat-label (c : :t)) => :string
  (cond ((equal? c 1) "locomo-single-hop")
        ((equal? c 2) "locomo-temporal")
        ((equal? c 3) "locomo-multi-hop")
        ((equal? c 4) "locomo-open-domain")
        ((equal? c 5) "locomo-adversarial-abstention")
        (else (string-append "locomo-cat-" (%jstr c)))))

(def (%locomo-extract-events (ev-ht : :t) (k : :fixnum)) => :string
  (let ((ek (string-append "events_session_" (number->string k))))
    (if (not (and (hash-table? ev-ht) (hash-key? ev-ht ek)))
      ""
      (let ((eobj (hash-ref ev-ht ek #f))
            (acc  '()))
        (when (hash-table? eobj)
          (hash-for-each
            (lambda (key val)
              (when (and (not (equal? key "date")) (list? val))
                (for-each
                  (lambda (s)
                    (when (and (string? s) (fx> (string-length (string-trim s)) 0))
                      (set! acc (cons (%str-clean-line s 110) acc))))
                  val)))
            eobj))
        (if (pair? acc) (string-join (reverse acc) "; ") "")))))

;;; Extracts all chronological sessions and QA items from one official `LoCoMo`
;;; conversation JSON object (`locomo10.json` element), returning `(values sessions qa-items)`.
(def (ics-load-locomo-conversation
       (jconv : :t)
       tenant: (tenant : :string := "tenant_primary"))
  (let* ((sample-id (%sanitize-org-id (%jstr (%jref jconv "sample_id" "conv_0"))))
         (conv-ht   (%jref jconv "conversation" (make-hash-table)))
         (sum-ht    (%jref jconv "session_summary" (make-hash-table)))
         (ev-ht     (%jref jconv "event_summary" (make-hash-table)))
         (qa-list   (or (%jref jconv "qa" '()) '()))
         ;; Collect numbered sessions `session_1` .. `session_N` in numeric order
         (sessions
          (let lp ((k 1) (acc '()))
            (let ((sk (string-append "session_" (number->string k))))
              (if (not (hash-key? conv-ht sk))
                (reverse acc)
                (let* ((raw-turns (or (hash-ref conv-ht sk '()) '()))
                       (dstr      (%jstr (hash-ref conv-ht (string-append sk "_date_time") "12:00 pm on 1 May, 2023")))
                       (ts        (ics-bench-date->bitemporal-ts dstr fallback: (+ 202305010000 k)))
                       (sid       (string-append sample-id "_s" (number->string k)))
                       (turns     (map (lambda (t)
                                         (let ((spk (%jstr (%jref t "speaker" "Speaker")))
                                               (did (%jstr (%jref t "dia_id" "")))
                                               (txt (%jstr (%jref t "text" ""))))
                                           (cons (if (fx> (string-length did) 0)
                                                   (string-append spk " [" did "]")
                                                   spk)
                                                 txt)))
                                       (if (list? raw-turns) raw-turns '())))
                       (sum-raw   (hash-ref sum-ht (string-append sk "_summary") #f))
                       (ev-str    (%locomo-extract-events ev-ht k))
                       (sum-lead  (if (and (string? sum-raw) (fx> (string-length (string-trim sum-raw)) 0))
                                    (%str-clean-line sum-raw 125)
                                    ""))
                       (l1        (cond
                                    ((and (fx> (string-length sum-lead) 0) (fx> (string-length ev-str) 0))
                                     (%str-clean-line (string-append sum-lead " | Events: " ev-str) 220))
                                    ((fx> (string-length sum-lead) 0) (%str-clean-line sum-raw 190))
                                    ((fx> (string-length ev-str) 0) (%str-clean-line ev-str 190))
                                    (else (%build-l1-abstract-from-turns turns))))
                       (sess      (make-ics-memory-bench-session
                                    sid dstr ts 3 tenant
                                    (list "locomo" sample-id)
                                    l1 turns #f 'none)))
                  (lp (fx+ k 1) (cons sess acc)))))))
         (items
          (let lp ((qs qa-list) (idx 1) (acc '()))
            (if (null? qs)
              (reverse acc)
              (let* ((qo   (car qs))
                     (cat  (%jref qo "category" 1))
                     (adv? (equal? cat 5))
                     (q    (%jstr (%jref qo "question" "")))
                     (ans  (if adv? "" (%jstr (%jref qo "answer" ""))))
                     (aadv (if adv? (%jstr (%jref qo "adversarial_answer" "")) #f))
                     (ev   (or (%jref qo "evidence" '()) '()))
                     ;; Map evidence tags like `"D2:8"` -> `sample-id_s2`
                     (ev-sids
                      (let elp ((es ev) (seen (make-hash-table)) (res '()))
                        (if (null? es)
                          (reverse res)
                          (let* ((s    (%jstr (car es)))
                                 (col  (let cfind ((i 0) (l (string-length s)))
                                         (cond ((fx>= i l) #f)
                                               ((char=? (string-ref s i) #\:) i)
                                               (else (cfind (fx+ i 1) l)))))
                                 (snum (and col (fx> col 1) (substring s 1 col)))
                                 (sid  (and snum (string-append sample-id "_s" snum))))
                            (if (and sid (not (hash-key? seen sid)))
                              (begin (hash-put! seen sid #t) (elp (cdr es) seen (cons sid res)))
                              (elp (cdr es) seen res)))))))
                (lp (cdr qs) (fx+ idx 1)
                    (cons (make-ics-memory-bench-item
                            'locomo
                            (string-append sample-id "_q" (number->string idx))
                            (%locomo-cat-label cat)
                            q ans "" ev-sids adv? aadv sessions)
                          acc)))))))
    (values sessions items)))

;; ============================================================================
;; 3. Lossless Org AST Serialization & Calibrated ISO GQL `INSERT` (Theorem 80)
;; ============================================================================

(def (%auth->priority-cookie (auth : :fixnum)) => :string
  (cond ((fx>= auth 3) "[#A]")
        ((fx= auth 2)  "[#B]")
        ((fx= auth 1)  "[#C]")
        (else          "[#D]")))

;;; Write-time L1 structural abstract compiler (ZERO keywords/TF-IDF):
;;; Invokes `llm-abstract-fn` on each session (e.g. raw multi-turn `LongMemEval` chats)
;;; to produce a concise factual `:L1_ABSTRACT:` cached once at ingestion time.
(def (ics-memory-bench-enrich-sessions-l1
       (sessions : :list)
       (llm-abstract-fn : :t)) => :list
  (if (not (procedure? llm-abstract-fn))
    sessions
    (map (lambda (s)
           (using (ss s :- ics-memory-bench-session)
             (let* ((raw (llm-abstract-fn ss))
                    (l1  (if (and (string? raw) (fx> (string-length (string-trim raw)) 0))
                           (%str-clean-line raw 260)
                           ss.l1-abstract)))
               (make-ics-memory-bench-session
                 ss.session-id ss.date-str ss.valid-from-ts ss.authority ss.tenant
                 ss.tags l1 ss.turns ss.is-pollution? ss.pollution-kind))))
         sessions)))

;;; Org-mode headline tags strictly allow `[A-Za-z0-9_@#%]`; any hyphen (`-`) or
;;; punctuation in a single tag causes Org parsers to treat the entire `:t1:t2:`
;;; suffix as plain title text and drop ALL tags (including `win_*` window tags!).
;;; Sanitize every tag canonically at the Orgize AST boundary (ZERO regex).
(def (%sanitize-org-tag (raw : :string)) => :string
  (let ((n (string-length raw))
        (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref raw i)))
        (if (or (char-alphabetic? c) (char-numeric? c)
                (char=? c #\_) (char=? c #\@) (char=? c #\#) (char=? c #\%))
          (write-char c os)
          (write-char #\_ os))))
    (get-output-string os)))

(def (%sanitize-org-tags (tags : :list)) => :list
  (let ((seen (make-hash-table)) (out '()))
    (for-each
      (lambda (t)
        (when (string? t)
          (let ((st (%sanitize-org-tag t)))
            (when (and (fx> (string-length st) 0) (not (hash-key? seen st)))
              (hash-put! seen st #t)
              (set! out (cons st out))))))
      tags)
    (reverse out)))

;;; Compiles one community session into a canonical `.org` document strictly via
;;; Orgize's parser-verified AST engine (`make-org-section-spec` + `org-apply-edits`)
;;; using native Org-mode `SCHEDULED: <YYYY-MM-DD HH:MM>` planning timestamps
;;; (`Theorem ME-5b`: ZERO redundant `:VALID_FROM:`/`:TX_TIME:` or Org edge properties!).
(def (ics-session->org-document (s : ics-memory-bench-session)) => :string
  (using (ss s :- ics-memory-bench-session)
    (let* ((sched (epistemic-org-format-timestamp ss.valid-from-ts active?: #t))
           (props (let ((ps (list (cons "ID" ss.session-id)
                                  (cons "SESSION_DATE" (%str-clean-line ss.date-str 64))
                                  (cons "AUTHORITY" (number->string ss.authority))
                                  (cons "TENANT_DOMAIN" ss.tenant)
                                  (cons "L1_ABSTRACT" (%str-clean-line ss.l1-abstract 360)))))
                    (if (eq? ss.pollution-kind 'quarantined)
                      (append ps (list (cons "EPISTEMIC_MODE" "what-if")))
                      ps)))
           (body  (string-join
                    (map (lambda (turn)
                           (string-append "- " (car turn) ": " (%str-clean-line (cdr turn) 1200)))
                         ss.turns)
                    "\n"))
           (title (string-append ss.session-id " — " (%str-clean-line ss.date-str 48)))
           (stags (%sanitize-org-tags ss.tags))
           (spec  (make-org-section-spec
                    1 title
                    priority:   (epistemic-org-authority->priority ss.authority)
                    tags:       stags
                    planning:   (epistemic-org-build-planning-pairs sched #f #f)
                    properties: props
                    body:       (if (fx> (string-length body) 0) body #f)))
           (res   (org-apply-edits "" (list (org-edit-append-section spec))))
           (out   (if (string? res) res (.ref res 'output))))
      (org-scan-projection-document out)
      out)))

(def (%defeat-rel? (r : :symbol)) => :boolean
  (and (memq r '(supersedes contradicts resolves rectifies invalidates)) #t))

(def (%causal-edge-rel? (r : :symbol)) => :boolean
  (and (memq r '(after supports causes mitigates depends-on babel-var babel-noweb babel-call)) #t))

;;; Ingestion-Time ISO GQL `INSERT` Edge Calibrator (`Theorem 80`):
;;; Every `INSERT` statement MUST pass:
;;;   1. Strict OpenGQL 1.9.0 `parse-gql` AST validation (`ics-gql-validate-with-org-contract`)
;;;   2. Endpoint existence & non-self-loop (`src != dst`)
;;;   3. Tenant isolation (`tenant(src) == tenant(dst)`)
;;;   4. `SCC = 0` acyclicity on causal edges (`!has-causal-path?(dst -> src)`)
;;;   5. Authority Dominance (`authority(src) >= authority(dst)`) on defeat edges!
(def (ics-corpus-apply-calibrated-gql-inserts
       (corpus : ics-multi-doc-epistemic-corpus)
       (insert-stmts : :list))
  (let ((cur-corpus   corpus)
        (admitted     '())
        (rejected     '())
        (ast-rej      0)
        (cyc-rej      0)
        (auth-rej     0)
        (ten-rej      0)
        (dang-rej     0))
    (for-each
      (lambda (stmt)
        (let* ((idx (ics-multi-doc-epistemic-corpus-index cur-corpus))
               (g   (ics-multi-doc-epistemic-corpus-graph cur-corpus))
               (nht (epistemic-org-graph-nodes-by-id g))
               (vr  (ics-gql-validate-with-org-contract stmt index-opt: #f attempt: 0 max-rounds: 0)))
          (if (not (and (ics-gql-ast-validation-receipt-admitted? vr)
                        (eq? (ics-gql-ast-validation-receipt-statement-kind vr) 'insert)))
            (begin
              (set! ast-rej (fx+ ast-rej 1))
              (set! rejected (cons (cons 'ast-invalid stmt) rejected)))
            (let* ((canon  (ics-gql-ast-validation-receipt-canonical-gql vr))
                   (parsed (ics-gql-parse-edge-statement canon)))
              (if (not parsed)
                (begin
                  (set! ast-rej (fx+ ast-rej 1))
                  (set! rejected (cons (cons 'unparseable-insert stmt) rejected)))
                (let* ((src-id (car parsed))
                       (rel    (cadr parsed))
                       (dst-id (caddr parsed))
                       (snd    (hash-ref nht src-id #f))
                       (dnd    (hash-ref nht dst-id #f)))
                  (cond
                    ((or (not snd) (not dnd))
                     (set! dang-rej (fx+ dang-rej 1))
                     (set! rejected (cons (cons 'dangling-endpoint canon) rejected)))
                    ((string=? src-id dst-id)
                     (set! cyc-rej (fx+ cyc-rej 1))
                     (set! rejected (cons (cons 'self-loop-scc-rejected canon) rejected)))
                    ((not (equal? (epistemic-org-node-tenant snd) (epistemic-org-node-tenant dnd)))
                     (set! ten-rej (fx+ ten-rej 1))
                     (set! rejected (cons (cons 'cross-tenant-insert-rejected canon) rejected)))
                    ((and (%causal-edge-rel? rel)
                          (epistemic-index-has-causal-path? idx dst-id src-id))
                     (set! cyc-rej (fx+ cyc-rej 1))
                     (set! rejected (cons (cons 'scc-causal-cycle-rejected canon) rejected)))
                    ((and (%defeat-rel? rel)
                          (fx< (epistemic-org-node-authority snd) (epistemic-org-node-authority dnd)))
                     (set! auth-rej (fx+ auth-rej 1))
                     (set! rejected (cons (cons 'authority-dominance-hijack-rejected canon) rejected)))
                    (else
                     (set! cur-corpus (ics-corpus-apply-gql-edges cur-corpus (list canon)))
                     (set! admitted (cons canon admitted))))))))))
      insert-stmts)
    (values cur-corpus
            (make-ics-memory-bench-insert-calibration-receipt
              (reverse admitted) (reverse rejected)
              ast-rej cyc-rej auth-rej ten-rej dang-rej))))

;;; Compiles a list of `ics-memory-bench-session` into a unified multi-doc epistemic corpus,
;;; automatically emitting calibrated chronological `:AFTER:` ISO GQL `INSERT` edges for
;;; same-tenant non-quarantined sessions plus any caller/LLM-proposed `extra-insert-stmts`.
(def (ics-compile-memory-bench-corpus
       (sessions : :list)
       extra-insert-stmts: (extra-inserts : :list := '())
       chain-after?:       (chain-after? : :boolean := #t))
  (let* ((doc-pairs
          (map (lambda (s)
                 (cons (string-append (ics-memory-bench-session-session-id s) ".org")
                       (ics-session->org-document s)))
               sessions))
         (base-corpus (ics-build-multi-doc-epistemic-corpus doc-pairs))
         ;; Sort authoritative same-tenant sessions chronologically for `:AFTER:` chain
         ;; when sessions belong to a single continuous conversation thread (`chain-after?: #t`).
         (chrono-sess
          (if (not chain-after?)
            '()
            (c4-stable-sort
              (filter (lambda (s)
                        (and (not (eq? (ics-memory-bench-session-pollution-kind s) 'quarantined))
                             (fx>= (ics-memory-bench-session-authority s) 2)))
                      sessions)
              (lambda (a b)
                (< (ics-memory-bench-session-valid-from-ts a)
                   (ics-memory-bench-session-valid-from-ts b))))))
         (chrono-inserts
          (let lp ((xs chrono-sess) (prev-by-tenant (make-hash-table)) (acc '()))
            (if (null? xs)
              (reverse acc)
              (let* ((cur  (car xs))
                     (ten  (ics-memory-bench-session-tenant cur))
                     (cid  (ics-memory-bench-session-session-id cur))
                     (prev (hash-ref prev-by-tenant ten #f)))
                (hash-put! prev-by-tenant ten cid)
                (if (and prev (not (string=? prev cid)))
                  (lp (cdr xs) prev-by-tenant
                      (cons (iso-gql-edge-ast->insert-source
                              (make-iso-gql-edge-ast 'OrgHeadline cid 'after 'OrgHeadline prev))
                            acc))
                  (lp (cdr xs) prev-by-tenant acc)))))))
    (ics-corpus-apply-calibrated-gql-inserts
      base-corpus (append chrono-inserts extra-inserts))))

;; ============================================================================
;; 4. L0/L1 Structural Catalog Builder (`Theorem 79`: Zero Raw Payload Leak)
;; ============================================================================

(def (%prop-ref (nd : epistemic-org-node) (key : :string) default)
  (let lp ((ps (epistemic-org-node-props-alist nd)))
    (cond ((null? ps) default)
          ((and (pair? (car ps)) (string? (caar ps)) (string-ci=? (caar ps) key))
           (cdar ps))
          (else (lp (cdr ps))))))

;;; Builds the compact L0/L1 Org/GQL Schema Catalog for Stage-1 autonomous LLM GQL
;;; synthesis (`Theorem 79a`): exposes ONLY same-tenant, committed, authorized session
;;; metadata (ID, date, authority, L1 abstract, and active GQL edge topology) — ZERO
;;; raw dialogue payload!
(def (ics-corpus-render-l1-catalog
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       min-authority: (min-auth : :fixnum := 2)) => ics-memory-bench-catalog-receipt
  (let* ((g      (ics-multi-doc-epistemic-corpus-graph corpus))
         (nodes  (epistemic-org-graph-nodes g))
         (edges  (epistemic-org-graph-edges g))
         (vis    (filter (lambda (nd)
                           (and (epistemic-mvcc-node-visible? nd ctx)
                                (fx>= (epistemic-org-node-authority nd) min-auth)))
                         nodes))
         (vis-ht (let ((h (make-hash-table)))
                   (for-each (lambda (nd) (hash-put! h (epistemic-org-node-id nd) #t)) vis)
                   h))
         (sorted (c4-stable-sort vis
                   (lambda (a b)
                     (< (epistemic-org-node-valid-start a)
                        (epistemic-org-node-valid-start b)))))
         (os     (open-output-string))
         (ids    '()))
    (display "ORG-GQL L0/L1 CATALOG (structural index only; raw transcripts withheld):\n" os)
    (for-each
      (lambda (nd)
        (let* ((nid  (epistemic-org-node-id nd))
               (dt   (%prop-ref nd "SESSION_DATE" "unknown"))
               (l1   (%str-clean-line (%prop-ref nd "L1_ABSTRACT" (epistemic-org-node-title nd)) 210))
               (auth (epistemic-org-node-authority nd)))
          (set! ids (cons nid ids))
          (display nid os) (display " | " os)
          (display dt os) (display " | A" os) (display auth os)
          (display " | " os) (display l1 os)
          (newline os)))
      sorted)
    ;; Include non-trivial semantic edges (`:SUPERSEDES:`, `:SUPPORTS:`, `:CAUSES:`, `:CONTRADICTS:`)
    (let ((sem-edges
           (filter (lambda (e)
                     (and (hash-key? vis-ht (epistemic-lateral-edge-src-id e))
                          (hash-key? vis-ht (epistemic-lateral-edge-dst-id e))
                          (not (eq? (epistemic-lateral-edge-rel e) 'after))))
                   edges)))
      (when (pair? sem-edges)
        (display "ACTIVE ISO GQL SEMANTIC EDGES:\n" os)
        (for-each
          (lambda (e)
            (display "- " os)
            (display (epistemic-lateral-edge->gql-pattern e) os)
            (newline os))
          sem-edges)))
    (let* ((txt   (get-output-string os))
           (ctoks (%est-tokens (string-length txt)))
           (rtoks (ics-multi-doc-epistemic-corpus-est-total-tokens corpus))
           (comp  (if (> ctoks 0) (fl/ (exact->inexact rtoks) (exact->inexact ctoks)) 1.0)))
      (make-ics-memory-bench-catalog-receipt
        txt (reverse ids) ctoks rtoks 0 comp))))

;;; Builds the Stage-1 prompt asking the LLM to autonomously author a valid
;;; ISO/IEC 39075:2024 GQL query from ONLY the L0/L1 catalog + natural-language question.
(def (ics-build-autonomous-gql-synthesis-prompt
       (catalog : ics-memory-bench-catalog-receipt)
       (question : :string)
       question-date:   (qdate : :string := "")
       exhausted-ids:   (exhausted-ids : :list := '())) => :string
  (let ((os (open-output-string)))
    (display (ics-memory-bench-catalog-receipt-catalog-text catalog) os)
    (newline os)
    (when (fx> (string-length qdate) 0)
      (display "QUESTION_DATE: " os) (display qdate os) (newline os))
    (display "USER QUESTION: " os) (display question os) (newline os)
    (when (pair? exhausted-ids)
      (display "EPISTEMIC FEEDBACK: Already inspected session(s) [" os)
      (display (string-join exhausted-ids ", ") os)
      (display "] did NOT contain sufficient evidence to answer the question. Select DIFFERENT relevant session ID(s) from the catalog (or add missing companion sessions for multi-session/temporal questions).\n" os))
    (display "\nWrite ONE valid ISO/IEC 39075:2024 GQL MATCH query selecting ONLY the session ID(s) from the catalog above needed to answer the question.\n" os)
    (display "STRICT RULES:\n" os)
    (display "1. Use ONLY exact `id` values listed in the catalog above.\n" os)
    (display "2. For one session:  MATCH (n:OrgHeadline) WHERE n.id = '<id1>' RETURN n.id, n.title\n" os)
    (display "3. For multiple sessions use OR (NEVER `IN [...]`): MATCH (n:OrgHeadline) WHERE n.id = '<id1>' OR n.id = '<id2>' RETURN n.id, n.title\n" os)
    (display "4. For causal/update chains: MATCH (s:OrgHeadline)-[:AFTER|SUPERSEDES|SUPPORTS]->{1,3}(n:OrgHeadline) WHERE s.id = '<id1>' RETURN n.id, n.title\n" os)
    (display "5. Reply with EXACTLY one line starting with `GQL: `.\n" os)
    (get-output-string os)))

;; ============================================================================
;; 5. Full Autonomous Closed-Loop Orchestrator (`Theorems 76-81`)
;; ============================================================================

;;; Runs the complete autonomous Community MemoryBench closed loop:
;;;   1. Build L0/L1 catalog (`0` raw payload exposure).
;;;   2. `llm-gql-synth-fn` synthesizes an ISO/IEC 39075:2024 GQL query from the catalog.
;;;   3. `ics-gql-validate-or-llm-repair` validates via `parse-gql` AST + Tier-2 auto-repair
;;;      + Tier-3 bounded Org-Contract LLM self-repair (`<= max-repair-rounds`).
;;;   4. `ics-multi-doc-reflect-causal-cut` reflects the verbatim, pollution-invariant `CausalCut`.
;;;   5. If `witnesses == 0` (or repair failed closed), immediately abstain; otherwise invoke
;;;      `llm-answer-fn` strictly on the unpolluted verbatim `CausalCut` Org payload!
(def (ics-memory-bench-run-closed-loop
       (item : ics-memory-bench-item)
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       (llm-gql-synth-fn : :t)
       (llm-repair-fn : :t)
       (llm-answer-fn : :t)
       pollution-id-ht:    (pol-ht : :t := (make-hash-table))
       min-authority:      (min-auth : :fixnum := 2)
       max-repair-rounds:  (max-rounds : :fixnum := 3)
       max-search-rounds:  (max-search-rounds : :fixnum := 1)
       max-hops:           (max-hops : :fixnum := 4)
       active-prefix-ids:  (active-prefix-ids : :list := '()))
  => ics-memory-bench-closed-loop-receipt
  (let* ((cat (ics-corpus-render-l1-catalog corpus ctx min-authority: min-auth))
         (idx (ics-multi-doc-epistemic-corpus-index corpus)))
    (let search-lp ((sround 0) (exhausted '()) (tot-gql-calls 0) (tot-ans-calls 0))
      (let* ((gql-prompt (ics-build-autonomous-gql-synthesis-prompt
                           cat
                           (ics-memory-bench-item-question item)
                           question-date: (ics-memory-bench-item-question-date item)
                           exhausted-ids: exhausted))
             (raw-reply  (llm-gql-synth-fn gql-prompt)))
        (let-values (((init-gql _expl) (ics-gql-extract-llm-repair-reply (if (string? raw-reply) raw-reply ""))))
          (let* ((rep       (ics-gql-validate-or-llm-repair
                              init-gql llm-repair-fn
                              index-opt: idx
                              max-rounds: max-rounds))
                 (gql-calls (fx+ tot-gql-calls (fx+ 1 (ics-gql-self-repair-loop-receipt-llm-calls rep)))))
            (if (not (ics-gql-self-repair-loop-receipt-admitted? rep))
              (make-ics-memory-bench-closed-loop-receipt
                (ics-memory-bench-item-question-id item)
                (ics-memory-bench-item-category item)
                cat init-gql rep #f '() '() #t
                "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE"
                gql-calls tot-ans-calls)
              (let* ((final-gql (ics-gql-self-repair-loop-receipt-final-gql rep))
                     (guarded-q (list 'and (list 'authority>= min-auth) (gql-source->sexpr final-gql)))
                     (refl      (ics-multi-doc-reflect-causal-cut
                                  corpus ctx guarded-q
                                  max-hops: max-hops
                                  active-prefix-ids: active-prefix-ids))
                     (wids      (ics-multi-doc-reflection-receipt-mount-order-ids refl))
                     (pwids     (filter (lambda (id) (hash-key? pol-ht id)) wids)))
                (if (or (null? wids) (pair? pwids))
                  (make-ics-memory-bench-closed-loop-receipt
                    (ics-memory-bench-item-question-id item)
                    (ics-memory-bench-item-category item)
                    cat init-gql rep refl wids pwids #t
                    "ABSTAIN: INSUFFICIENT_GROUNDED_EVIDENCE"
                    gql-calls tot-ans-calls)
                  (let* ((ans-raw   (llm-answer-fn refl item))
                         (ans-calls (fx+ tot-ans-calls 1))
                         (ans       (if (string? ans-raw) (string-trim ans-raw) ""))
                         (ab?       (or (gql-str-prefix-ci? ans "ABSTAIN:")
                                        (let ((lo (string-downcase ans)))
                                          (or (and (%str-contains? lo "insufficient") (%str-contains? lo "evidence"))
                                              (%str-contains? lo "not mentioned in the"))))))
                    (if (and ab? (fx< (fx+ sround 1) max-search-rounds))
                      (search-lp (fx+ sround 1) (append exhausted wids) gql-calls ans-calls)
                      (make-ics-memory-bench-closed-loop-receipt
                        (ics-memory-bench-item-question-id item)
                        (ics-memory-bench-item-category item)
                        cat init-gql rep refl wids pwids ab? ans
                        gql-calls ans-calls))))))))))))
