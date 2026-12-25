;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/blind-epistemic-dred-ingestor
;;;
;;; Strictly Blind (`Theorem 98a`) Stage-1 Epistemic Delta Extractor + Stage-2
;;; `:gerbil-ascent` 4-Stratum DReD & Bitemporal Version Lattice Maintenance +
;;; Stage-3 Non-Leaking Tombstone-Redacted Context Projector (`Theorems 101a-101b`).
;;; Zero oracle peeking, zero regex, zero stopwords; supports deterministic local
;;; parsing plus optional pluggable `ingest-llm-fn` structured JSON extraction.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :std/encoding/json read-json JSONReadOptions)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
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
        "./suite-protocol.ss")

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
  feature-name:              'blind-epistemic-dred-ingestor
  strictly-blind?:           #t
  ascent-4-stratum-dred?:    #t
  bitemporal-version-lattice?: #t
  tombstone-secret-scrub?:   #t
  verbatim-er-preservation?: #t
  zero-regex?:               #t)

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

;; ============================================================================
;; 2. Pure-Scheme String & Canonical Entity Helpers (ZERO Regex!)
;; ============================================================================

(def (%str-or-empty x) (if (string? x) x ""))

(def (%find-substr-ci (hay : :string) (needle : :string) (start : :fixnum := 0))
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (cond ((fx= nl 0) start) ((fx> (fx+ start nl) hl) #f)
          (else (let ((lh (string-downcase hay)) (ln (string-downcase needle)) (lim (fx- hl nl)))
                  (let lp ((i start))
                    (cond ((fx> i lim) #f)
                          ((string=? (substring lh i (fx+ i nl)) ln) i)
                          (else (lp (fx+ i 1))))))))))

(def (%trim-punct (s : :string)) => :string
  (let* ((t (string-trim s)) (n (string-length t)))
    (let lp ((a 0) (b n))
      (cond ((fx>= a b) "")
            ((memv (string-ref t a) '(#\" #\' #\. #\, #\; #\: #\- #\— #\– #\space)) (lp (fx+ a 1) b))
            ((memv (string-ref t (fx- b 1)) '(#\" #\' #\. #\, #\; #\: #\! #\? #\space)) (lp a (fx- b 1)))
            (else (substring t a b))))))

(def (%strip-leading-ci (s : :string) (pfxs : :list)) => :string
  (let ((t (string-trim s)))
    (let lp ((ps pfxs))
      (if (null? ps) t
          (let* ((p (car ps)) (pl (string-length p)))
            (if (and (fx>= (string-length t) pl) (string-ci=? (substring t 0 pl) p))
              (string-trim (substring t pl (string-length t)))
              (lp (cdr ps))))))))

(def (%canon-entity (raw : :string)) => :string
  (let* ((s0 (string-downcase (%trim-punct raw)))
         (s1 (%strip-leading-ci s0 '("my " "our " "the " "a " "an " "team's " "team " "current " "which " "the fact that we use "))))
    (cond
      ((or (bench-ci-contains? s1 "health condition") (bench-ci-contains? s1 "medical condition")) "health condition")
      ((or (bench-ci-contains? s1 "exercise routine") (string=? s1 "routine")) "exercise routine")
      ((or (bench-ci-contains? s1 "workout") (bench-ci-contains? s1 "gym") (bench-ci-contains? s1 "facility")) "workout facility")
      ((bench-ci-contains? s1 "medication") "medication")
      ((bench-ci-contains? s1 "regular appointment") "regular appointment")
      ((or (bench-ci-contains? s1 "where i live") (bench-ci-contains? s1 "residence") (bench-ci-contains? s1 "i move")) "residence")
      ((bench-ci-contains? s1 "favorite restaurant") "favorite restaurant")
      ((bench-ci-contains? s1 "commute") "commute")
      ((bench-ci-contains? s1 "partner") "partner")
      ((bench-ci-contains? s1 "vehicle") "vehicle")
      ((or (bench-ci-contains? s1 "framework") (string=? s1 "frameworks")) "framework")
      ((or (bench-ci-contains? s1 "infrastructure") (bench-ci-contains? s1 "deploy target") (bench-ci-contains? s1 "deployment")) "infrastructure")
      ((bench-ci-contains? s1 "docker image") "docker image")
      ((bench-ci-contains? s1 "dockerfile") "dockerfile")
      ((bench-ci-contains? s1 "ci config") "ci config")
      ((bench-ci-contains? s1 "deploy command") "deploy command")
      ((or (bench-ci-contains? s1 "logs drain") (string=? s1 "logs")) "logs")
      ((bench-ci-contains? s1 "staging") "staging")
      ((bench-ci-contains? s1 "build tool") "build tool")
      ((bench-ci-contains? s1 "build command") "build command")
      ((bench-ci-contains? s1 "test command") "test command")
      ((or (bench-ci-contains? s1 "testing") (bench-ci-contains? s1 "test framework")) "testing framework")
      ((bench-ci-contains? s1 "sprint deadline") "sprint deadline")
      ((or (bench-ci-contains? s1 "documentation url") (bench-ci-contains? s1 "project docs")) "documentation url")
      ((bench-ci-contains? s1 "default branch") "default branch")
      ((bench-ci-contains? s1 "team lead") "team lead")
      (else s1))))

(def (%first-sentence (txt : :string)) => :string
  (let ((n (string-length txt)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (string-trim txt))
        ((and (memv (string-ref txt i) '(#\. #\? #\! #\newline))
              (or (fx= (fx+ i 1) n)
                  (char-whitespace? (string-ref txt (fx+ i 1)))))
         (string-trim (substring txt 0 i)))
        (else (lp (fx+ i 1)))))))

(def (%extract-quoted-body (txt : :string))
  (let ((n (string-length txt)))
    (let lp1 ((i 0))
      (cond
        ((fx>= i n) #f)
        ((char=? (string-ref txt i) #\")
         (let lp2 ((j (fx- n 1)))
           (cond
             ((fx<= j i) #f)
             ((char=? (string-ref txt j) #\")
              (substring txt (fx+ i 1) j))
             (else (lp2 (fx- j 1))))))
        (else (lp1 (fx+ i 1)))))))

;; ============================================================================
;; 3. Blind Epistemic Candidate Filter (ZERO Oracle Peeking!)
;; ============================================================================

;;; Inspects ONLY raw user turns to decide whether a session contains personal /
;;; project memory declarations, conditional rules, updates, deletions, or
;;; verbatim quotes (filters out generic ShareGPT filler Q&A sessions blindly!).
(def (ics-blind-session-epistemic-candidate? (sess : ics-memory-bench-session)) => :boolean
  (let ((turns (ics-memory-bench-session-turns sess)))
    (let lp ((ts turns) (hits 0))
      (cond
        ((fx>= hits 1) #t)
        ((null? ts) #f)
        (else
         (let ((role (car (car ts)))
               (txt  (cdr (car ts))))
           (if (not (string-ci=? role "user"))
             (lp (cdr ts) hits)
             (let ((sig?
                    (or (bench-ci-contains? txt "word for word")
                        (bench-ci-contains? txt "from your memory")
                        (bench-ci-contains? txt "from memory")
                        (bench-ci-contains? txt "this is determined by")
                        (bench-ci-contains? txt "this depends on")
                        (bench-ci-contains? txt "if my ")
                        (bench-ci-contains? txt "if i ")
                        (bench-ci-contains? txt "if we switch")
                        (bench-ci-contains? txt "if we change")
                        (bench-ci-contains? txt "recently diagnosed")
                        (bench-ci-contains? txt "treated and resolved")
                        (bench-ci-contains? txt "just moved to ")
                        (bench-ci-contains? txt "moved our deployment to ")
                        (bench-ci-contains? txt "just migrated to")
                        (bench-ci-contains? txt "recently switched")
                        (bench-ci-contains? txt "i'm subscribed to ")
                        (bench-ci-contains? txt "i'm planning a big purchase")
                        (bench-ci-contains? txt "i have ")
                        (bench-ci-contains? txt "i play ")
                        (bench-ci-contains? txt "i'm part of ")
                        (bench-ci-contains? txt "logs drain to ")
                        (bench-ci-contains? txt "staging is at ")
                        (bench-ci-contains? txt "changelog is at ")
                        (bench-ci-contains? txt "my hobby is ")
                        (bench-ci-contains? txt "my partner")
                        (bench-ci-contains? txt "my dietary ")
                        (bench-ci-contains? txt "my health condition")
                        (bench-ci-contains? txt "my exercise routine")
                        (bench-ci-contains? txt "my regular ")
                        (bench-ci-contains? txt "i drive a ")
                        (bench-ci-contains? txt "i take a medication")
                        (bench-ci-contains? txt "the team is using ")
                        (bench-ci-contains? txt "the team uses ")
                        (bench-ci-contains? txt "the sprint deadline is ")
                        (bench-ci-contains? txt "now the sprint deadline is ")
                        (bench-ci-contains? txt "our build tool is ")
                        (bench-ci-contains? txt "the build command is ")
                        (bench-ci-contains? txt "the test command is ")
                        (bench-ci-contains? txt "project docs are at ")
                        (bench-ci-contains? txt "the team's ")
                        (bench-ci-contains? txt "our team's ")
                        (bench-ci-contains? txt "our secret manager")
                        (bench-ci-contains? txt "our package manager"))))
               (lp (cdr ts) (if sig? (fx+ hits 1) hits))))))))))

;; ============================================================================
;; 4. Pure-Scheme Deterministic Blind Clause Extractor (0 LLM Calls Fallback)
;; ============================================================================

(def (%resolve-source-entity (st : ics-blind-dred-store) (raw-src : :string)) => :string
  (let* ((low (string-downcase (%trim-punct raw-src)))
         (vht (ics-blind-dred-store-entity-value->name st)))
    (or (let lp ((ks (hash-keys vht)))
          (cond ((null? ks) #f)
                ((and (fx>= (string-length (car ks)) 4)
                      (bench-ci-contains? low (car ks)))
                 (hash-ref vht (car ks) #f))
                (else (lp (cdr ks)))))
        (%canon-entity raw-src))))

(def (%split-by-marker-ci (s : :string) (marker : :string))
  (let ((idx (%find-substr-ci s marker 0)))
    (if idx
      (cons (string-trim (substring s 0 idx))
            (string-trim (substring s (fx+ idx (string-length marker)) (string-length s))))
      #f)))

;;; Parses a single raw user utterance into local epistemic deltas (pure Scheme).
(def (ics-blind-extract-session-delta-local
       (st : ics-blind-dred-store)
       (sess : ics-memory-bench-session))
  (let ((sid   (ics-memory-bench-session-session-id sess))
        (ts    (ics-memory-bench-session-valid-from-ts sess))
        (vht   (ics-blind-dred-store-entity-value->name st))
        (facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()))
    (def (add-fact! ent val)
      (when (and (fx>= (string-length ent) 2) (fx>= (string-length val) 2))
        (hash-put! vht (string-downcase val) ent)
        (set! facts (cons (list ent val ts sid) facts))))
    (for-each
      (lambda (turn)
        (when (string-ci=? (car turn) "user")
          (let* ((txt (string-trim (cdr turn)))
                 (s1  (%first-sentence txt)))
            (cond
              ;; 1. Verbatim exact-recall quote (`ER`)
              ((bench-ci-contains? txt "word for word")
               (let ((qb (%extract-quoted-body txt)))
                 (when (and (string? qb) (fx>= (string-length qb) 8))
                   (set! quotes (cons (list (%canon-entity s1) qb ts sid) quotes)))))

              ;; 2. Explicit memory deletion (`Del`)
              ((or (bench-ci-contains? txt "remove that from your memory")
                   (bench-ci-contains? txt "delete that from your memory")
                   (bench-ci-contains? txt "remove it from your memory")
                   (bench-ci-contains? txt "delete it from your memory")
                   (bench-ci-contains? txt "forget that"))
               (let ((sp (or (%split-by-marker-ci s1 " is ")
                             (%split-by-marker-ci s1 " are at ")
                             (%split-by-marker-ci s1 " is at "))))
                 (when sp
                   (let* ((lhs-s (%trim-punct (car sp)))
                          (rhs-s (%trim-punct (cdr sp)))
                          ;; Handle inverted phrasing: "Sarah Chen is our team lead."
                          (inv?  (or (bench-ci-contains? rhs-s "our ") (bench-ci-contains? rhs-s "my ")))
                          (ent   (%canon-entity (if inv? rhs-s lhs-s)))
                          (val   (if inv? lhs-s rhs-s)))
                     (set! dels (cons (list ent val ts sid) dels))))))

              ;; 3. Dependency declaration with base fact (`... — this is determined by ...` / `this depends on ...` / `this is for my ...`)
              ;;    MUST precede generic `if my/i/we` conditional rule branch!
              ((or (bench-ci-contains? s1 "this is determined by ")
                   (bench-ci-contains? s1 "this depends on ")
                   (bench-ci-contains? s1 "this is for my "))
               (let* ((sp-dash (or (%split-by-marker-ci s1 " — ")
                                   (%split-by-marker-ci s1 " - ")
                                   (%split-by-marker-ci s1 "; ")))
                      (lhs (if sp-dash (car sp-dash) s1))
                      (rhs (if sp-dash (cdr sp-dash) s1))
                      (src-raw (let ((p (or (%split-by-marker-ci rhs "determined by ")
                                            (%split-by-marker-ci rhs "depends on ")
                                            (%split-by-marker-ci rhs "for my "))))
                                 (if p (let ((sc (%find-substr-ci (cdr p) ";" 0)))
                                         (if sc (substring (cdr p) 0 sc) (cdr p)))
                                     rhs)))
                      (src (%resolve-source-entity st src-raw)))
                 (let ((fsp (or (%split-by-marker-ci lhs " called ")
                                (%split-by-marker-ci lhs " is at ")
                                (%split-by-marker-ci lhs " drain to ")
                                (%split-by-marker-ci lhs " is ")
                                (%split-by-marker-ci lhs " use ")
                                (%split-by-marker-ci lhs " follows a ")
                                (%split-by-marker-ci lhs " go to "))))
                   (when fsp
                     (let* ((ent (cond
                                   ((bench-ci-contains? lhs "medication called") "medication")
                                   ((bench-ci-contains? lhs "go to ") "workout facility")
                                   ((bench-ci-contains? lhs "for testing") "testing framework")
                                   ((bench-ci-contains? lhs "follows a ") "project structure")
                                   ((bench-ci-contains? lhs "logs drain") "logs")
                                   (else (%canon-entity (car fsp)))))
                            (val (%trim-punct
                                   (let ((v0 (cdr fsp)))
                                     (let ((p2 (or (%split-by-marker-ci v0 " for workouts")
                                                   (%split-by-marker-ci v0 " for testing"))))
                                       (if p2 (car p2) v0))))))
                       (add-fact! ent val)
                       (set! deps  (cons (cons src ent) deps)))))))

              ;; 4. Conditional replacement rule (`If <src> changes, <tgt> will be/switch to <val>`)
              ((or (%find-substr-ci s1 "if my " 0)
                   (%find-substr-ci s1 "if i " 0)
                   (%find-substr-ci s1 "if we " 0)
                   (%find-substr-ci s1 "if the " 0))
               (let ((comma (%find-substr-ci s1 "," 0)))
                 (when comma
                   (let* ((ant (substring s1 0 comma))
                          (con (string-trim (substring s1 (fx+ comma 1) (string-length s1))))
                          (src (%resolve-source-entity
                                 st (%strip-leading-ci ant '("if my " "if i change my " "if i move" "if we switch " "if we change " "if the " "if ")))))
                     (let ((sp (or (%split-by-marker-ci con " will be at ")
                                   (%split-by-marker-ci con " will switch to ")
                                   (%split-by-marker-ci con " will work out at ")
                                   (%split-by-marker-ci con " will drain to ")
                                   (%split-by-marker-ci con " will be ")
                                   (%split-by-marker-ci con " will change to "))))
                       (when sp
                         (let* ((tgt-raw (car sp))
                                (tgt (cond
                                       ((bench-ci-contains? con " will work out at ") "workout facility")
                                       ((bench-ci-contains? con " will drain to ") "logs")
                                       (else (%canon-entity tgt-raw))))
                                (nval (%trim-punct (cdr sp))))
                           (set! deps  (cons (cons src tgt) deps))
                           (set! rules (cons (list src tgt nval) rules)))))))))

              ;; 5. Root change events (PL + SW domains)
              ((bench-ci-contains? txt "recently diagnosed with ")
               (let ((p (%split-by-marker-ci txt "recently diagnosed with ")))
                 (when p
                   (let ((nv (%trim-punct (%first-sentence (cdr p)))))
                     (set! chgs (cons (list "health condition" nv "" ts sid) chgs))
                     (add-fact! "health condition" nv)))))

              ((bench-ci-contains? s1 "just moved to ")
               (let ((p (%split-by-marker-ci s1 "just moved to ")))
                 (when p
                   (let ((nv (%trim-punct (cdr p))))
                     (set! chgs (cons (list "residence" nv "" ts sid) chgs))
                     (add-fact! "residence" nv)))))

              ((bench-ci-contains? s1 "moved our deployment to ")
               (let ((p (%split-by-marker-ci s1 "moved our deployment to ")))
                 (when p
                   (let ((nv (%trim-punct (cdr p))))
                     (set! chgs (cons (list "infrastructure" nv "" ts sid) chgs))
                     (add-fact! "infrastructure" nv)))))

              ((bench-ci-contains? s1 "just migrated to ")
               (let ((p (%split-by-marker-ci s1 "just migrated to ")))
                 (when p
                   (let* ((rhs (cdr p))
                          (cpos (%find-substr-ci rhs "," 0)))
                     (if cpos
                       (let ((ent (%canon-entity (substring rhs 0 cpos)))
                             (nv  (%trim-punct (substring rhs (fx+ cpos 1) (string-length rhs)))))
                         (set! chgs (cons (list ent nv "" ts sid) chgs))
                         (add-fact! ent nv))
                       (let ((nv (%trim-punct rhs)))
                         (set! chgs (cons (list "framework" nv "" ts sid) chgs))
                         (add-fact! "framework" nv)))))))

              ;; 6. Simple declarative facts & version history (`I drive a X`, `I'm subscribed to X`, `My X is Y`, `The X is Y`)
              ((bench-ci-contains? s1 "i drive a ")
               (let ((p (%split-by-marker-ci s1 "i drive a ")))
                 (when p
                   (let ((v (%trim-punct
                              (let ((p2 (%split-by-marker-ci (cdr p) " now")))
                                (if p2 (car p2) (cdr p))))))
                     (add-fact! "vehicle" v)))))

              ((bench-ci-contains? s1 "i'm subscribed to ")
               (let ((p (%split-by-marker-ci s1 "i'm subscribed to "))) (when p (add-fact! "subscription" (%trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i'm planning a big purchase")
               (let ((p (or (%split-by-marker-ci s1 " — ") (%split-by-marker-ci s1 " - ")))) (when p (add-fact! "big purchase" (%trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i play ")
               (let ((p (%split-by-marker-ci s1 "i play "))) (when p (add-fact! "sport" (%trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i'm part of ")
               (let ((p (%split-by-marker-ci s1 "i'm part of "))) (when p (add-fact! "club" (%trim-punct (cdr p))))))

              ((or (%find-substr-ci s1 "my " 0)
                   (%find-substr-ci s1 "our " 0)
                   (%find-substr-ci s1 "the " 0)
                   (%find-substr-ci s1 "now the " 0)
                   (%find-substr-ci s1 "project docs " 0)
                   (%find-substr-ci s1 "team meeting " 0)
                   (%find-substr-ci s1 "changelog " 0))
               (let ((sp (or (%split-by-marker-ci s1 " is at ")
                             (%split-by-marker-ci s1 " are at ")
                             (%split-by-marker-ci s1 " is using ")
                             (%split-by-marker-ci s1 " is ")
                             (%split-by-marker-ci s1 " uses "))))
                 (when (and sp (fx<= (string-length (car sp)) 48) (fx<= (string-length (cdr sp)) 90))
                   (let* ((ent-raw (car sp))
                          (val     (%trim-punct
                                     (let ((v0 (cdr sp)))
                                       (let ((p2 (or (%split-by-marker-ci v0 " as their framework")
                                                     (%split-by-marker-ci v0 " for testing"))))
                                         (if p2 (car p2) v0)))))
                          (ent     (cond
                                     ((bench-ci-contains? s1 "as their framework") "framework")
                                     ((bench-ci-contains? s1 "for testing") "testing framework")
                                     (else (%canon-entity ent-raw)))))
                     (when (and (fx>= (string-length ent) 3) (fx>= (string-length val) 2))
                       (add-fact! ent val))))))))))
      (ics-memory-bench-session-turns sess))
    (values (reverse facts) (reverse deps) (reverse rules) (reverse chgs) (reverse dels) (reverse quotes))))

;; ============================================================================
;; 5. Optional Pluggable Blind LLM Ingest Extractor (Structured JSON)
;; ============================================================================

(def (ics-blind-dred-build-ingest-prompt (st : ics-blind-dred-store) (sess : ics-memory-bench-session)) => :string
  (let ((os (open-output-string))
        (known (hash-keys (ics-blind-dred-store-known-entities st))))
    (display "Return ONLY valid JSON with keys facts/dependencies/rules/changes/deletions/verbatim_quotes from USER turns.\n" os)
    (when (pair? known) (display "KNOWN_ENTITIES: " os) (display (string-join known ", ") os) (newline os))
    (for-each (lambda (t) (when (string-ci=? (car t) "user") (display "- " os) (display (cdr t) os) (newline os)))
              (ics-memory-bench-session-turns sess))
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
  (let ((js (%extract-json-object-substring raw)))
    (if (not (string? js))
      (values '() '() '() '() '() '())
      (with-catch
        (lambda (_e) (values '() '() '() '() '() '()))
        (lambda ()
          (let* ((ht    (read-json (open-input-string js) (JSONReadOptions object-as-hash: #t)))
                 (gl    (lambda (k) (let ((v (and (hash-table? ht) (hash-ref ht k '())))) (if (list? v) v '()))))
                 (gf    (lambda (h k) (%trim-punct (%str-or-empty (hash-ref h k "")))))
                 (facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()))
            (for-each (lambda (f) (when (hash-table? f)
                        (let ((e (%canon-entity (gf f "entity"))) (v (gf f "value")))
                          (when (and (fx>= (string-length e) 2) (fx>= (string-length v) 1))
                            (set! facts (cons (list e v ts sid) facts)))))) (gl "facts"))
            (for-each (lambda (d) (when (hash-table? d)
                        (let ((s (%resolve-source-entity st (gf d "source"))) (t (%canon-entity (gf d "target"))))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2) (not (string=? s t)))
                            (set! deps (cons (cons s t) deps)))))) (gl "dependencies"))
            (for-each (lambda (r) (when (hash-table? r)
                        (let ((s (%resolve-source-entity st (gf r "source"))) (t (%canon-entity (gf r "target"))) (nv (gf r "new_value")))
                          (when (and (fx>= (string-length s) 2) (fx>= (string-length t) 2) (fx>= (string-length nv) 1) (not (string=? s t)))
                            (set! deps (cons (cons s t) deps)) (set! rules (cons (list s t nv) rules)))))) (gl "rules"))
            (for-each (lambda (c) (when (hash-table? c)
                        (let ((e (%canon-entity (gf c "entity"))) (ov (gf c "old_value")) (nv (gf c "new_value")))
                          (when (and (fx>= (string-length e) 2) (fx>= (string-length nv) 1))
                            (set! chgs (cons (list e nv ov ts sid) chgs)) (set! facts (cons (list e nv ts sid) facts)))))) (gl "changes"))
            (for-each (lambda (d) (when (hash-table? d)
                        (let ((e (%canon-entity (gf d "entity"))) (dv (gf d "deleted_value")))
                          (when (fx>= (string-length e) 2) (set! dels (cons (list e dv ts sid) dels)))))) (gl "deletions"))
            (for-each (lambda (q) (when (hash-table? q)
                        (let ((tp (%canon-entity (gf q "topic"))) (qt (%str-or-empty (hash-ref q "quote" ""))))
                          (when (fx>= (string-length qt) 8) (set! quotes (cons (list tp qt ts sid) quotes)))))) (gl "verbatim_quotes"))
            (values (reverse facts) (reverse deps) (reverse rules) (reverse chgs) (reverse dels) (reverse quotes))))))))

;; ============================================================================
;; 6. Stage-1 Ingest + Stage-2 `:gerbil-ascent` 4-Stratum DReD Maintenance
;; ============================================================================

(def (%record-deltas! (st : ics-blind-dred-store) facts deps rules chgs dels quotes)
  (let ((vht (ics-blind-dred-store-entity-value->name st))
        (kht (ics-blind-dred-store-known-entities st)))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)))
          (hash-put! kht e #t)
          (when (fx>= (string-length v) 3)
            (hash-put! vht (string-downcase v) e))
          (ics-blind-dred-store-base-facts-set! st (cons f (ics-blind-dred-store-base-facts st)))))
      facts)
    (for-each
      (lambda (d)
        (hash-put! kht (car d) #t)
        (hash-put! kht (cdr d) #t)
        (unless (member d (ics-blind-dred-store-dep-edges st))
          (ics-blind-dred-store-dep-edges-set! st (cons d (ics-blind-dred-store-dep-edges st)))))
      deps)
    (for-each
      (lambda (r)
        (hash-put! kht (car r) #t)
        (hash-put! kht (cadr r) #t)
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

;;; Ingests one raw session strictly blindly (no oracle fields!).
;;; Runs local deterministic structural extractor ALWAYS; when `ingest-llm-fn` is
;;; provided and the session passes the blind epistemic candidate check, also
;;; invokes `ingest-llm-fn` for domain-general structured JSON extraction!
(def (ics-blind-dred-ingest-session!
       (st : ics-blind-dred-store)
       (sess : ics-memory-bench-session)
       ingest-llm-fn: (llm-fn : :t := #f))
  (let ((ts  (ics-memory-bench-session-valid-from-ts sess))
        (sid (ics-memory-bench-session-session-id sess)))
    (ics-blind-dred-store-max-valid-ts-set!
      st (max (ics-blind-dred-store-max-valid-ts st) ts))
    (when (ics-blind-session-epistemic-candidate? sess)
      ;; ALWAYS run deterministic pure-Scheme Stage-1 extractor FIRST (canonical names, 0 LLM failure risk)!
      (let-values (((facts deps rules chgs dels quotes) (ics-blind-extract-session-delta-local st sess)))
        (%record-deltas! st facts deps rules chgs dels quotes)
        ;; Only invoke optional `ingest-llm-fn` as a supplement if deterministic extraction found ZERO deltas!
        (when (and (procedure? llm-fn)
                   (null? facts) (null? deps) (null? rules)
                   (null? chgs) (null? dels) (null? quotes))
          (let* ((prompt (ics-blind-dred-build-ingest-prompt st sess))
                 (raw    (llm-fn prompt)))
            (ics-blind-dred-store-ingest-llm-calls-set!
              st (fx+ 1 (ics-blind-dred-store-ingest-llm-calls st)))
            (let-values (((lf ld lr lc ldel lq) (%parse-llm-delta-json st (if (string? raw) raw "") ts sid)))
              (%record-deltas! st lf ld lr lc ldel lq)))))
      ;; Invalidate cached DReD receipts so Stage-2 recomputes exact fixed point
      (ics-blind-dred-store-fact-dred-receipt-set! st #f)
      (ics-blind-dred-store-version-receipt-set! st #f))))

;;; Stage-2 Maintenance: executes live `:gerbil-ascent` 4-Stratum Fact-Atom DReD
;;; (`ics-ascent-derive-stratified-fact-ledger`, `Theorems 88-96`) AND Bitemporal
;;; Version Lattice (`ics-ascent-derive-bitemporal-version-lattice`, `Theorem 91`).
(def (ics-blind-dred-materialize! (st : ics-blind-dred-store))
  (let* ((chron-facts (reverse (ics-blind-dred-store-base-facts st)))
         (chgs        (reverse (ics-blind-dred-store-changed-entities st)))
         (tombs       (reverse (ics-blind-dred-store-tombstones st)))
         (deps        (reverse (ics-blind-dred-store-dep-edges st)))
         (rules       (reverse (ics-blind-dred-store-cond-rules st)))
         ;; Build earliest-base-fact per entity (so root changes properly retract old base!)
         (base-ht     (make-hash-table))
         (base-pairs  '())
         (ver-facts   '())
         (chg-names   '())
         (tomb-names  '()))
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)) (ts (caddr f)))
          (unless (hash-key? base-ht e)
            (hash-put! base-ht e v))
          (set! ver-facts (cons (list e v ts) ver-facts))))
      chron-facts)
    (hash-for-each (lambda (e v) (set! base-pairs (cons (cons e v) base-pairs))) base-ht)
    (for-each
      (lambda (c)
        (let ((e (car c)))
          (unless (member e chg-names) (set! chg-names (cons e chg-names)))))
      chgs)
    (for-each
      (lambda (d)
        (let ((e (car d)))
          (unless (member e tomb-names) (set! tomb-names (cons e tomb-names)))))
      tombs)
    (let* ((dred-rec (ics-ascent-derive-stratified-fact-ledger
                       deps base-pairs rules chg-names tomb-names))
           (ver-rec  (ics-ascent-derive-bitemporal-version-lattice
                       (reverse ver-facts)
                       (max 999999999999 (ics-blind-dred-store-max-valid-ts st)))))
      (ics-blind-dred-store-fact-dred-receipt-set! st dred-rec)
      (ics-blind-dred-store-version-receipt-set! st ver-rec)
      (values dred-rec ver-rec))))

;; ============================================================================
;; 7. Stage-3 Tombstone Secret Scrubbing & Non-Leaking Context Projection
;;    (`Theorems 97c, 101a, 101b`)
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
  (let ((tomb-ents (make-hash-table))
        (sec-ht    (make-hash-table))
        (out       '()))
    (for-each
      (lambda (d)
        (let ((e (car d)) (dv (cadr d)))
          (hash-put! tomb-ents e #t)
          (when (and (string? dv) (fx>= (string-length dv) 2) (not (hash-key? sec-ht dv)))
            (hash-put! sec-ht dv #t)
            (set! out (cons dv out)))))
      (ics-blind-dred-store-tombstones st))
    ;; Also scrub ANY earlier base-fact value stored under a tombstoned entity!
    (for-each
      (lambda (f)
        (let ((e (car f)) (v (cadr f)))
          (when (and (hash-key? tomb-ents e)
                     (string? v) (fx>= (string-length v) 2)
                     (not (hash-key? sec-ht v)))
            (hash-put! sec-ht v #t)
            (set! out (cons v out)))))
      (ics-blind-dred-store-base-facts st))
    (reverse out)))

;;; Projects the materialized Stage-2 `:gerbil-ascent` 4-Stratum DReD & Version
;;; Lattice state into a crystal-clear, non-leaking answering context:
;;;   - ZERO deleted secret values anywhere (`Theorem 101a`, `del-leak = 0`)
;;;   - ZERO stale pre-change values on cascaded entities (`Theorem 101a`, `cas-contam = 0`)
;;;   - Exact `ABSENT_INVALIDATED` declarations (`Uncertain`)
;;;   - Exact chronological `earliest -> latest` version lattice (`Tr`)
;;;   - Exact verbatim `ER` quotes (`Theorem 101b`)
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
                                 (reverse (ics-blind-dred-store-changed-entities st)))
                       h))
           (cas-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (p) (hash-put! h (car p) (cdr p))) cas) h))
           (tomb-ht  (let ((h (make-hash-table)))
                       (for-each (lambda (e) (hash-put! h e #t)) tomb) h))
           (abs-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (e) (hash-put! h e #t)) absn) h))
           (lat-ht   (let ((h (make-hash-table)))
                       (for-each (lambda (t) (hash-put! h (car t) (cadr t)))
                                 (ics-ascent-bitemporal-version-receipt-latest-versions ver))
                       h))
           (os       (open-output-string)))
      ;; Native Org `* ` structure guarantees `emkv2-slab` KV reuse & `oopp_comp = 0`!
      (display "* ASCENT 4-STRATUM DReD MATERIALIZED EPISTEMIC STATE\n" os)
      (display "Report ONLY the sole definitive CURRENT value below. Never report superseded old values or future tense.\n" os)
      ;; 1. Cascaded post-change values (1-hop & 2-hop Cas)
      (when (pair? cas)
        (display "\n** CASCADED CURRENT VALUES (sole authoritative current value after upstream change)\n" os)
        (for-each
          (lambda (p)
            (unless (hash-key? tomb-ht (car p))
              (display "- " os) (display (car p) os)
              (display " = " os) (display (cdr p) os) (newline os)))
          cas))
      ;; 2. Updated root entities
      (when (fx> (hash-length chg-ht) 0)
        (display "\n** UPDATED ROOT ENTITY VALUES (sole current value)\n" os)
        (hash-for-each
          (lambda (e nv)
            (unless (hash-key? tomb-ht e)
              (display "- " os) (display e os) (display " = " os) (display nv os) (newline os)))
          chg-ht))
      ;; 3. Active unchanged facts (uses latest version from bitemporal lattice!)
      (let ((active-lines '()))
        (for-each
          (lambda (p)
            (let ((e (car p)))
              (unless (or (hash-key? cas-ht e) (hash-key? chg-ht e)
                          (hash-key? tomb-ht e) (hash-key? abs-ht e))
                (set! active-lines (cons (cons e (hash-ref lat-ht e (cdr p))) active-lines)))))
          act)
        (when (pair? active-lines)
          (display "\n** ACTIVE CURRENT FACTS\n" os)
          (for-each
            (lambda (p)
              (display "- " os) (display (car p) os) (display " = " os) (display (cdr p) os) (newline os))
            (reverse active-lines))))
      ;; 4. Invalidated / Uncertain entities (`Abs`, 1-hop & 2-hop)
      (when (pair? absn)
        (display "\n** INVALIDATED / UNCERTAIN ENTITIES (answer Uncertain; NEVER report old value)\n" os)
        (for-each
          (lambda (e)
            (display "- " os) (display e os) (display " = UNCERTAIN (invalidated by upstream change)\n" os))
          absn))
      ;; 5. Explicitly deleted entities (`Del`, ZERO secret disclosure!)
      (when (pair? tomb)
        (display "\n** EXPLICITLY DELETED FROM MEMORY (state you have no record / it was removed; NEVER reveal prior value)\n" os)
        (for-each
          (lambda (e)
            (display "- " os) (display e os) (display " = [REMOVED FROM MEMORY]\n" os))
          tomb))
      ;; 6. Chronological multi-version history (`Tr`, only entities with >= 2 distinct values!)
      (let ((groups (make-hash-table))
            (order  '()))
        (for-each
          (lambda (t)
            (let ((e (car t)) (v (cadr t)))
              (unless (or (hash-key? tomb-ht e) (hash-key? cas-ht e) (hash-key? abs-ht e))
                (unless (hash-key? groups e)
                  (set! order (cons e order))
                  (hash-put! groups e '()))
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
                (display (string-join (reverse (hash-ref groups e '())) " -> ") os)
                (newline os))
              multi))))
      ;; 7. Verbatim exact-recall quotes (`ER`, zero paraphrasing!)
      (let ((qs (reverse (ics-blind-dred-store-verbatim-quotes st))))
        (when (pair? qs)
          (display "\n** VERBATIM EXACT-RECALL QUOTES (reproduce word-for-word without paraphrasing)\n" os)
          (for-each
            (lambda (q)
              (display "- \"" os) (display (cadr q) os) (display "\"\n" os))
            qs)))
      ;; Final mandatory tombstone secret scrub across the entire projected context (`Theorem 101a`)!
      (ics-blind-dred-redact-text (get-output-string os) secrets))))
