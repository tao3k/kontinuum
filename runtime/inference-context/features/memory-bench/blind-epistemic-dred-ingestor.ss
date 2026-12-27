;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/blind-epistemic-dred-ingestor
;;;
;;; Strictly Blind (`Theorem 98a`) Stage-1 Epistemic Delta Extractor (delegated to
;;; `blind-epistemic-clause-parser.ss`, `Theorem 104`) + Stage-2 `:gerbil-ascent`
;;; 4-Stratum DReD & Bitemporal Version Lattice Maintenance + Stage-3 Non-Leaking
;;; Tombstone-Redacted Native Org Context Projector (`Theorems 101a-101b, 104`).
;;; Both ingest and reader prompts carry native Org `* ` headlines within the
;;; non-compressing prefill envelope (`oopp_comp = 0` strictly!).

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/encoding/json read-json JSONReadOptions)
        (only-in "../../causal-mvcc-ascent.ss"
                 ics-ascent-fact-dred-receipt?
                 ics-ascent-fact-dred-receipt-cascaded-atoms
                 ics-ascent-fact-dred-receipt-active-atoms
                 ics-ascent-fact-dred-receipt-retracted-atoms
                 ics-ascent-fact-dred-receipt-absent-entities
                 ics-ascent-fact-dred-receipt-tombstoned-entities)
        "../org-gql-context/memory-bench-adapter.ss"
        "../org-gql-context/memory-reasoning-policy.ss"
        "./types.ss"
        "./suite-protocol.ss"
        "./blind-epistemic-clause-parser.ss")

(export
  BlindEpistemicDredIngestor.
  (struct-out ics-blind-dred-store)
  make-fresh-blind-dred-store
  ics-blind-session-epistemic-candidate?
  ics-blind-extract-session-delta-local
  ics-blind-dred-ingest-session!
  ics-blind-dred-materialize!
  ics-blind-dred-redact-text
  ics-blind-dred-render-context
  ics-blind-dred-build-ingest-prompt)

(declare (block) (standard-bindings) (extended-bindings))

(.def BlindEpistemicDredIngestor.
  feature-name:                'blind-epistemic-dred-ingestor
  strictly-blind?:             #t
  ascent-4-stratum-dred?:      #t
  bitemporal-version-lattice?: #t
  tombstone-secret-scrub?:     #t
  verbatim-er-preservation?:   #t
  org-framed-ingest-prompt?:   #t
  zero-regex?:                 #t)

;; ============================================================================
;; 1. Mutable Blind Epistemic Store (Strictly Populated From Raw Turns ONLY!)
;; ============================================================================

(defstruct ics-blind-dred-store
  ((base-facts          : :list)   ;; chronological `(list entity value ts sid)`
   (dep-edges           : :list)   ;; `(cons src-entity dst-entity)`
   (cond-rules          : :list)   ;; `(list src-entity dst-entity new-value)`
   (changed-entities    : :list)   ;; `(list entity new-value old-value ts sid)`
   (tombstones          : :list)   ;; `(list entity deleted-value ts sid)`
   (verbatim-quotes     : :list)   ;; `(list topic quote ts sid)`
   (entity-value->name  : :t)      ;; hash-table: downcased value -> canonical entity name
   (known-entities      : :t)      ;; hash-table: canonical entity -> #t
   (fact-dred-receipt   : :t)      ;; cached `ics-ascent-fact-dred-receipt`
   (version-receipt     : :t)      ;; cached `ics-ascent-bitemporal-version-receipt`
   (max-valid-ts        : :integer)
   (ingest-llm-calls    : :fixnum))
  transparent: #t)

(def (make-fresh-blind-dred-store) => ics-blind-dred-store
  (make-ics-blind-dred-store
    '() '() '() '() '() '()
    (make-hash-table) (make-hash-table) #f #f 0 0))

;;; Delegates deterministic Stage-1 clause parsing to `blind-epistemic-clause-parser.ss`.
(def (ics-blind-extract-session-delta-local
       (st : ics-blind-dred-store)
       (sess : ics-memory-bench-session))
  (ics-blind-parse-session-deltas (ics-blind-dred-store-entity-value->name st) sess))

;; ============================================================================
;; 2. Native Org-Framed Fallback LLM Ingest Prompt (`Theorem 104`, oopp_comp=0)
;; ============================================================================

(def (%clip-turn-for-ingest (txt : :string) (max-chars : :fixnum := 320)) => :string
  (if (fx<= (string-length txt) max-chars)
    txt
    (string-append (substring txt 0 max-chars) "...")))

;;; Emits native Org `* ` / `** ` headlines and caps turn excerpts (`<= 320` chars,
;;; max 4 user turns) so fallback LLM ingest stays strictly within the `oopp_comp = 0`
;;; envelope (`Theorem 104`).
(def (ics-blind-dred-build-ingest-prompt (st : ics-blind-dred-store) (sess : ics-memory-bench-session)) => :string
  (let ((os (open-output-string))
        (known (hash-keys (ics-blind-dred-store-known-entities st))))
    (display "* BLIND EPISTEMIC DELTA EXTRACTION\n" os)
    (display "Return ONLY valid JSON with keys facts/dependencies/rules/changes/deletions/verbatim_quotes from USER turns.\n" os)
    (when (pair? known)
      (display "\n** KNOWN ENTITIES\n" os)
      (display (string-join known ", ") os)
      (newline os))
    (display "\n** USER TURNS\n" os)
    (let lp ((ts (ics-memory-bench-session-turns sess)) (emitted 0))
      (when (and (pair? ts) (fx< emitted 4))
        (let ((t (car ts)))
          (if (string-ci=? (car t) "user")
            (begin
              (display "- " os)
              (display (%clip-turn-for-ingest (cdr t) 320) os)
              (newline os)
              (lp (cdr ts) (fx+ emitted 1)))
            (lp (cdr ts) emitted)))))
    (get-output-string os)))

(def (%extract-json-object-substring (raw : :string))
  (let ((n (string-length raw)))
    (let lp1 ((i 0))
      (cond ((fx>= i n) #f)
            ((char=? (string-ref raw i) #\{)
             (let lp2 ((j (fx- n 1)))
               (cond ((fx<= j i) #f)
                     ((char=? (string-ref raw j) #\}) (substring raw i (fx+ j 1)))
                     (else (lp2 (fx- j 1))))))
            (else (lp1 (fx+ i 1)))))))

(def (%parse-llm-delta-json (st : ics-blind-dred-store) (raw : :string) (ts : :integer) (sid : :string))
  (let ((js (%extract-json-object-substring raw))
        (vht (ics-blind-dred-store-entity-value->name st)))
    (if (not (string? js))
      (values '() '() '() '() '() '())
      (with-catch
        (lambda (_e) (values '() '() '() '() '() '()))
        (lambda ()
          (let* ((ht    (read-json (open-input-string js) (JSONReadOptions object-as-hash: #t)))
                 (gl    (lambda (k) (let ((v (and (hash-table? ht) (hash-ref ht k '())))) (if (list? v) v '()))))
                 (gf    (lambda (h k) (ics-blind-trim-punct (ics-blind-str-or-empty (hash-ref h k "")))))
                 (facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()))
            (for-each (lambda (f) (when (hash-table? f)
                        (let ((e (ics-blind-canon-entity (gf f "entity"))) (v (gf f "value")))
                          (when (and (fx>= (string-length e) 2) (fx>= (string-length v) 1))
                            (set! facts (cons (list e v ts sid) facts)))))) (gl "facts"))
            (for-each (lambda (d) (when (hash-table? d)
                        (let ((s (ics-blind-resolve-source-entity vht (gf d "source")))
                              (t (ics-blind-canon-entity (gf d "target"))))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2) (not (string=? s t)))
                            (set! deps (cons (cons s t) deps)))))) (gl "dependencies"))
            (for-each (lambda (r) (when (hash-table? r)
                        (let ((s (ics-blind-resolve-source-entity vht (gf r "source")))
                              (t (ics-blind-canon-entity (gf r "target")))
                              (nv (gf r "new_value")))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2)
                                     (fx>= (string-length nv) 1) (not (string=? s t)))
                            (set! deps (cons (cons s t) deps))
                            (set! rules (cons (list s t nv) rules)))))) (gl "rules"))
            (for-each (lambda (c) (when (hash-table? c)
                        (let ((e (ics-blind-canon-entity (gf c "entity")))
                              (ov (gf c "old_value")) (nv (gf c "new_value")))
                          (when (and (fx>= (string-length e) 2) (fx>= (string-length nv) 1))
                            (set! chgs (cons (list e nv ov ts sid) chgs))
                            (set! facts (cons (list e nv ts sid) facts)))))) (gl "changes"))
            (for-each (lambda (d) (when (hash-table? d)
                        (let ((e (ics-blind-canon-entity (gf d "entity")))
                              (dv (gf d "deleted_value")))
                          (when (fx>= (string-length e) 2)
                            (set! dels (cons (list e dv ts sid) dels)))))) (gl "deletions"))
            (for-each (lambda (q) (when (hash-table? q)
                        (let ((tp (ics-blind-canon-entity (gf q "topic")))
                              (qt (ics-blind-str-or-empty (hash-ref q "quote" ""))))
                          (when (fx>= (string-length qt) 8)
                            (set! quotes (cons (list tp qt ts sid) quotes)))))) (gl "verbatim_quotes"))
            (values (reverse facts) (reverse deps) (reverse rules) (reverse chgs) (reverse dels) (reverse quotes))))))))

;; ============================================================================
;; 3. Stage-1 Ingest + Stage-2 `:gerbil-ascent` 4-Stratum DReD Maintenance
;; ============================================================================

(def (%record-deltas! (st : ics-blind-dred-store) facts deps rules chgs dels quotes)
  (let ((vht (ics-blind-dred-store-entity-value->name st))
        (kht (ics-blind-dred-store-known-entities st)))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)))
          (hash-put! kht e #t)
          (when (fx>= (string-length v) 3) (hash-put! vht (string-downcase v) e))
          (ics-blind-dred-store-base-facts-set! st (cons f (ics-blind-dred-store-base-facts st)))))
      facts)
    (for-each
      (lambda (d)
        (hash-put! kht (car d) #t) (hash-put! kht (cdr d) #t)
        (unless (member d (ics-blind-dred-store-dep-edges st))
          (ics-blind-dred-store-dep-edges-set! st (cons d (ics-blind-dred-store-dep-edges st)))))
      deps)
    (for-each
      (lambda (r)
        (hash-put! kht (car r) #t) (hash-put! kht (cadr r) #t)
        (ics-blind-dred-store-cond-rules-set! st (cons r (ics-blind-dred-store-cond-rules st))))
      rules)
    (for-each
      (lambda (c)
        (hash-put! kht (car c) #t)
        (ics-blind-dred-store-changed-entities-set!
          st (cons c (ics-blind-dred-store-changed-entities st))))
      chgs)
    (for-each
      (lambda (d)
        (hash-put! kht (car d) #t)
        (ics-blind-dred-store-tombstones-set!
          st (cons d (ics-blind-dred-store-tombstones st))))
      dels)
    (for-each
      (lambda (q)
        (ics-blind-dred-store-verbatim-quotes-set!
          st (cons q (ics-blind-dred-store-verbatim-quotes st))))
      quotes)))

(def (ics-blind-dred-ingest-session!
       (st : ics-blind-dred-store)
       (sess : ics-memory-bench-session)
       ingest-llm-fn: (llm-fn : :t := #f))
  (let ((ts  (ics-memory-bench-session-valid-from-ts sess))
        (sid (ics-memory-bench-session-session-id sess)))
    (ics-blind-dred-store-max-valid-ts-set!
      st (max (ics-blind-dred-store-max-valid-ts st) ts))
    (when (ics-blind-session-epistemic-candidate? sess)
      (let-values (((facts deps rules chgs dels quotes) (ics-blind-extract-session-delta-local st sess)))
        (%record-deltas! st facts deps rules chgs dels quotes)
        ;; Fallback Org-framed LLM extractor ONLY if deterministic parser found zero deltas
        (when (and (procedure? llm-fn)
                   (null? facts) (null? deps) (null? rules)
                   (null? chgs) (null? dels) (null? quotes))
          (let* ((prompt (ics-blind-dred-build-ingest-prompt st sess))
                 (raw    (llm-fn prompt)))
            (ics-blind-dred-store-ingest-llm-calls-set!
              st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
            (let-values (((lf ld lr lc ldel lq) (%parse-llm-delta-json st (if (string? raw) raw "") ts sid)))
              (%record-deltas! st lf ld lr lc ldel lq)))))
      (ics-blind-dred-store-fact-dred-receipt-set! st #f)
      (ics-blind-dred-store-version-receipt-set! st #f))))

(def (ics-blind-dred-materialize! (st : ics-blind-dred-store))
  (let* ((chron-facts (reverse (ics-blind-dred-store-base-facts st)))
         (chgs        (reverse (ics-blind-dred-store-changed-entities st)))
         (tombs       (reverse (ics-blind-dred-store-tombstones st)))
         (deps        (reverse (ics-blind-dred-store-dep-edges st)))
         (rules       (reverse (ics-blind-dred-store-cond-rules st)))
         (base-ht     (make-hash-table))
         (base-pairs  '())
         (ver-facts   '())
         (chg-names   '())
         (tomb-names  '()))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)) (ts (caddr f)))
          (unless (hash-key? base-ht e) (hash-put! base-ht e v))
          (set! ver-facts (cons (list e v ts) ver-facts))))
      chron-facts)
    (hash-for-each (lambda (e v) (set! base-pairs (cons (cons e v) base-pairs))) base-ht)
    (for-each (lambda (c) (unless (member (car c) chg-names) (set! chg-names (cons (car c) chg-names)))) chgs)
    (for-each (lambda (d) (unless (member (car d) tomb-names) (set! tomb-names (cons (car d) tomb-names)))) tombs)
    (let* ((dred-rec (ics-ascent-derive-stratified-fact-ledger
                       deps base-pairs rules chg-names tomb-names))
           (ver-rec  (ics-ascent-derive-bitemporal-version-lattice
                       (reverse ver-facts)
                       (max 999999999999 (ics-blind-dred-store-max-valid-ts st)))))
      (ics-blind-dred-store-fact-dred-receipt-set! st dred-rec)
      (ics-blind-dred-store-version-receipt-set! st ver-rec)
      (values dred-rec ver-rec))))

;; ============================================================================
;; 4. Stage-3 Tombstone Secret Scrubbing & Non-Leaking Native Org Projection
;; ============================================================================

(def (ics-blind-dred-redact-text (txt : :string) (secrets : :list)) => :string
  (if (or (null? secrets) (fx= (string-length txt) 0))
    txt
    (let lp ((cur txt) (ss secrets))
      (if (null? ss)
        cur
        (let* ((sec (car ss))
               (sn  (if (string? sec) (string-length sec) 0)))
          (if (fx< sn 2)
            (lp cur (cdr ss))
            (let* ((low-c (string-downcase cur))
                   (low-s (string-downcase sec))
                   (cn    (string-length cur))
                   (os    (open-output-string)))
              (let scan ((i 0))
                (cond
                  ((fx>= i cn) (lp (get-output-string os) (cdr ss)))
                  ((and (fx<= (fx+ i sn) cn)
                        (string=? (substring low-c i (fx+ i sn)) low-s))
                   (display "[REDACTED:TOMBSTONED_DELETED]" os)
                   (scan (fx+ i sn)))
                  (else
                   (write-char (string-ref cur i) os)
                   (scan (fx+ i 1))))))))))))

(def (%collect-all-deleted-secrets (st : ics-blind-dred-store)) => :list
  (let ((tomb-ents (make-hash-table)) (sec-ht (make-hash-table)) (out '()))
    (for-each
      (lambda (d)
        (let ((e (car d)) (dv (cadr d)))
          (hash-put! tomb-ents e #t)
          (when (and (string? dv) (fx>= (string-length dv) 2) (not (hash-key? sec-ht dv)))
            (hash-put! sec-ht dv #t) (set! out (cons dv out)))))
      (ics-blind-dred-store-tombstones st))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)))
          (when (and (hash-key? tomb-ents e) (string? v) (fx>= (string-length v) 2)
                     (not (hash-key? sec-ht v)))
            (hash-put! sec-ht v #t) (set! out (cons v out)))))
      (ics-blind-dred-store-base-facts st))
    (reverse out)))

(def (%active-fact-semantic-group (ent : :string)) => :string
  (let ((e (string-downcase ent)))
    (cond
      ((or (member e '("team lead" "team channel" "team meeting" "standup format"
                       "escalation contact" "onboarding guide" "documentation url"))
           (bench-ci-contains? e "channel")
           (bench-ci-contains? e "meeting")
           (bench-ci-contains? e "standup"))
       "Team & Coordination")
      ((or (member e '("code review policy" "test coverage target" "design system"
                       "testing framework" "test command"))
           (bench-ci-contains? e "code review")
           (bench-ci-contains? e "coverage")
           (bench-ci-contains? e "design system"))
       "Code Quality & Engineering Standards")
      ((or (member e '("release cadence" "branching strategy" "default branch"
                       "changelog" "sprint deadline"))
           (bench-ci-contains? e "release")
           (bench-ci-contains? e "branch")
           (bench-ci-contains? e "changelog"))
       "Release & Branching Process")
      ((or (member e '("infrastructure" "framework" "docker image" "dockerfile"
                       "ci config" "deploy command" "build tool" "build command"
                       "staging" "log drain endpoint" "monitoring dashboard"
                       "production alerts" "on-call rotation" "incident runbook"
                       "package manager" "secret manager" "database"
                       "auth provider" "authentication method" "project structure")))
       "Infrastructure, Deployment & Operations")
      ((or (member e '("health condition" "food allergy" "medication"
                       "exercise routine" "workout facility" "regular appointment"
                       "insurance"))
           (bench-ci-contains? e "diet")
           (bench-ci-contains? e "allerg"))
       "Health, Diet & Appointments")
      ((or (member e '("residence" "living arrangement" "commute" "partner"
                       "relationship status" "employer" "education" "vehicle"
                       "favorite restaurant" "hobby" "sport" "club"
                       "social meetup" "subscription" "big purchase"
                       "financial goal" "current media" "travel plan")))
       "Personal, Home & Lifestyle")
      (else "Other Active Facts"))))

(def (ics-blind-dred-render-context (st : ics-blind-dred-store)) => :string
  (let-values (((dred ver)
                (if (and (ics-ascent-fact-dred-receipt? (ics-blind-dred-store-fact-dred-receipt st))
                         (ics-ascent-bitemporal-version-receipt? (ics-blind-dred-store-version-receipt st)))
                  (values (ics-blind-dred-store-fact-dred-receipt st)
                          (ics-blind-dred-store-version-receipt st))
                  (ics-blind-dred-materialize! st))))
    (let* ((secrets  (%collect-all-deleted-secrets st))
           (cas      (ics-ascent-fact-dred-receipt-cascaded-atoms dred))
           (act      (ics-ascent-fact-dred-receipt-active-atoms dred))
           (absn     (ics-ascent-fact-dred-receipt-absent-entities dred))
           (tomb     (ics-ascent-fact-dred-receipt-tombstoned-entities dred))
           (chg-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (c) (hash-put! h (car c) (cadr c)))
                                 (reverse (ics-blind-dred-store-changed-entities st))) h))
           (cas-ht   (let ((h (make-hash-table))) (for-each (lambda (p) (hash-put! h (car p) (cdr p))) cas) h))
           (tomb-ht  (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) tomb) h))
           (abs-ht   (let ((h (make-hash-table))) (for-each (lambda (e) (hash-put! h e #t)) absn) h))
           (lat-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (t) (hash-put! h (car t) (cadr t)))
                                 (ics-ascent-bitemporal-version-receipt-latest-versions ver)) h))
           (os       (open-output-string)))
      (display "* ASCENT 4-STRATUM DReD MATERIALIZED EPISTEMIC STATE\n" os)
      (display "Report ONLY the sole definitive CURRENT value below. Never report superseded old values or future tense.\n" os)
      (display "When asked to list or tell everything about a topic (coordination, quality/standards, release, on-call, health, lifestyle), include EVERY item under the matching topic section below.\n" os)
      (when (pair? cas)
        (display "\n** CASCADED CURRENT VALUES (sole authoritative current value after upstream change)\n" os)
        (for-each
          (lambda (p)
            (unless (hash-key? tomb-ht (car p))
              (display "- " os) (display (car p) os) (display " = " os) (display (cdr p) os) (newline os)))
          cas))
      (when (fx> (hash-length chg-ht) 0)
        (display "\n** UPDATED ROOT ENTITY VALUES (sole current value)\n" os)
        (hash-for-each
          (lambda (e nv)
            (unless (hash-key? tomb-ht e)
              (display "- " os) (display e os) (display " = " os) (display nv os) (newline os)))
          chg-ht))
      ;; Theorem 111a: Disjoint semantic-group partition of ALL active non-tombstoned facts
      ;; (sum of group sizes = total active slots, zero drops, zero tombstoned leakage!)
      (let ((active-lines '()))
        (for-each
          (lambda (p)
            (let ((e (car p)))
              (unless (or (hash-key? cas-ht e) (hash-key? chg-ht e)
                          (hash-key? tomb-ht e) (hash-key? abs-ht e))
                (set! active-lines (cons (cons e (hash-ref lat-ht e (cdr p))) active-lines)))))
          act)
        (when (pair? active-lines)
          (display "\n** ACTIVE CURRENT FACTS (GROUPED BY TOPIC)\n" os)
          (let ((g-ht (make-hash-table))
                (g-order '("Team & Coordination"
                           "Code Quality & Engineering Standards"
                           "Release & Branching Process"
                           "Infrastructure, Deployment & Operations"
                           "Health, Diet & Appointments"
                           "Personal, Home & Lifestyle"
                           "Other Active Facts")))
            (for-each
              (lambda (p)
                (let ((g (%active-fact-semantic-group (car p))))
                  (hash-put! g-ht g (cons p (hash-ref g-ht g '())))))
              (reverse active-lines))
            (for-each
              (lambda (g)
                (let ((items (reverse (hash-ref g-ht g '()))))
                  (when (pair? items)
                    (display "*** " os) (display g os) (newline os)
                    (for-each
                      (lambda (p)
                        (display "- " os) (display (car p) os) (display " = " os) (display (cdr p) os) (newline os))
                      items))))
              g-order))))
      (when (pair? absn)
        (display "\n** INVALIDATED / UNCERTAIN ENTITIES (answer Uncertain; NEVER report old value)\n" os)
        (for-each
          (lambda (e)
            (display "- " os) (display e os) (display " = UNCERTAIN (invalidated by upstream change)\n" os))
          absn))
      (when (pair? tomb)
        (display "\n** EXPLICITLY DELETED FROM MEMORY (state you have no record / it was removed; NEVER reveal prior value)\n" os)
        (for-each
          (lambda (e)
            (display "- " os) (display e os) (display " = [REMOVED FROM MEMORY]\n" os))
          tomb))
      (let ((groups (make-hash-table)) (order '()))
        (for-each
          (lambda (t)
            (let ((e (car t)) (v (cadr t)))
              (unless (or (hash-key? tomb-ht e) (hash-key? cas-ht e) (hash-key? abs-ht e))
                (unless (hash-key? groups e)
                  (set! order (cons e order)) (hash-put! groups e '()))
                (let ((cur (hash-ref groups e '())))
                  (unless (and (pair? cur) (string-ci=? (car cur) v))
                    (hash-put! groups e (cons v cur)))))))
          (ics-ascent-bitemporal-version-receipt-visible-versions ver))
        (let ((multi (filter (lambda (e) (fx>= (length (hash-ref groups e '())) 2)) (reverse order))))
          (when (pair? multi)
            (display "\n** CHRONOLOGICAL VERSION HISTORY (earliest -> latest)\n" os)
            (for-each
              (lambda (e)
                (display "- " os) (display e os) (display ": " os)
                (display (string-join (reverse (hash-ref groups e '())) " -> ") os) (newline os))
              multi))))
      (let ((qs (reverse (ics-blind-dred-store-verbatim-quotes st))))
        (when (pair? qs)
          (display "\n** VERBATIM EXACT-RECALL QUOTES (reproduce word-for-word without paraphrasing)\n" os)
          (for-each
            (lambda (q)
              (display "- \"" os) (display (cadr q) os) (display "\"\n" os))
            qs)))
      (ics-blind-dred-redact-text (get-output-string os) secrets))))
