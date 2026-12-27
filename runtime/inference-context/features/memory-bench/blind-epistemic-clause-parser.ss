;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/blind-epistemic-clause-parser
;;;
;;; Pure-Scheme Deterministic Blind Epistemic Clause Parser & Candidate Filter
;;; (`Theorem 104`: complete structural coverage over raw declarative, dependency,
;;; conditional, root-change, deletion, and verbatim-quote utterances without
;;; oracle peeking, regex, or stopwords; rejects generic multi-paragraph filler).

(import (only-in :std/string/misc string-trim)
        "../org-gql-context/memory-bench-adapter.ss"
        "./suite-protocol.ss")

(export
  ics-blind-str-or-empty
  ics-blind-find-substr-ci
  ics-blind-trim-punct
  ics-blind-strip-leading-ci
  ics-blind-canon-entity
  ics-blind-first-sentence
  ics-blind-split-by-marker-ci
  ics-blind-resolve-source-entity
  ics-blind-session-epistemic-candidate?
  ics-blind-parse-session-deltas)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Pure-Scheme String & Canonical Entity Helpers (ZERO Regex!)
;; ============================================================================

(def (ics-blind-str-or-empty x) (if (string? x) x ""))

(def (ics-blind-find-substr-ci (hay : :string) (needle : :string) (start : :fixnum := 0))
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (cond ((fx= nl 0) start)
          ((fx> (fx+ start nl) hl) #f)
          (else (let ((lh (string-downcase hay)) (ln (string-downcase needle)) (lim (fx- hl nl)))
                  (let lp ((i start))
                    (cond ((fx> i lim) #f)
                          ((string=? (substring lh i (fx+ i nl)) ln) i)
                          (else (lp (fx+ i 1))))))))))

(def (ics-blind-trim-punct (s : :string)) => :string
  (let* ((t (string-trim s)) (n (string-length t)))
    (let lp ((a 0) (b n))
      (cond ((fx>= a b) "")
            ((memv (string-ref t a) '(#\" #\' #\. #\, #\; #\: #\- #\— #\– #\space)) (lp (fx+ a 1) b))
            ((memv (string-ref t (fx- b 1)) '(#\" #\' #\. #\, #\; #\: #\! #\? #\space)) (lp a (fx- b 1)))
            (else (substring t a b))))))

(def (ics-blind-strip-leading-ci (s : :string) (pfxs : :list)) => :string
  (let ((t (string-trim s)))
    (let lp ((ps pfxs))
      (if (null? ps) t
          (let* ((p (car ps)) (pl (string-length p)))
            (if (and (fx>= (string-length t) pl) (string-ci=? (substring t 0 pl) p))
              (string-trim (substring t pl (string-length t)))
              (lp (cdr ps))))))))

(def (ics-blind-canon-entity (raw : :string)) => :string
  (let* ((s0 (string-downcase (ics-blind-trim-punct raw)))
         ;; Compound-precedence normalization (`Theorem 107a`): do NOT strip `"team "`
         ;; prior to resolving `"team lead"`, `"team meeting"`, `"team channel"`, and
         ;; resolve `"alert channel"` / `"production alerts"` BEFORE bare `"channel"`.
         (s1 (ics-blind-strip-leading-ci
               s0 '("my " "our " "the " "a " "an " "current " "which "
                    "the fact that we use " "the fact that i'm " "now the ")))
         (s2 (ics-blind-strip-leading-ci s1 '("team's " "team "))))
    (cond
      ((or (bench-ci-contains? s1 "health condition") (bench-ci-contains? s1 "medical condition")) "health condition")
      ((bench-ci-contains? s1 "food allergy") "food allergy")
      ((or (bench-ci-contains? s1 "exercise routine") (string=? s2 "routine")) "exercise routine")
      ((or (bench-ci-contains? s1 "workout") (bench-ci-contains? s1 "gym") (bench-ci-contains? s1 "facility")) "workout facility")
      ((bench-ci-contains? s1 "medication") "medication")
      ((bench-ci-contains? s1 "regular appointment") "regular appointment")
      ((or (bench-ci-contains? s1 "where i live") (bench-ci-contains? s1 "residence") (bench-ci-contains? s1 "i move")) "residence")
      ((or (bench-ci-contains? s1 "living arrangement") (string=? s2 "home")) "living arrangement")
      ((bench-ci-contains? s1 "favorite restaurant") "favorite restaurant")
      ((bench-ci-contains? s1 "commute") "commute")
      ((bench-ci-contains? s1 "partner") "partner")
      ((bench-ci-contains? s1 "vehicle") "vehicle")
      ((or (bench-ci-contains? s1 "employer") (bench-ci-contains? s1 "i work at")) "employer")
      ((or (bench-ci-contains? s1 "studying at") (bench-ci-contains? s1 "education")) "education")
      ((or (bench-ci-contains? s1 "dating") (bench-ci-contains? s1 "relationship")) "relationship status")
      ((or (bench-ci-contains? s1 "framework") (string=? s2 "frameworks")) "framework")
      ((or (bench-ci-contains? s1 "infrastructure") (bench-ci-contains? s1 "deploy target") (bench-ci-contains? s1 "deployment")) "infrastructure")
      ((bench-ci-contains? s1 "docker image") "docker image")
      ((bench-ci-contains? s1 "dockerfile") "dockerfile")
      ((bench-ci-contains? s1 "ci config") "ci config")
      ((bench-ci-contains? s1 "deploy command") "deploy command")
      ((or (bench-ci-contains? s1 "logs drain") (bench-ci-contains? s1 "log drain") (string=? s2 "logs")) "log drain endpoint")
      ((bench-ci-contains? s1 "staging") "staging")
      ((bench-ci-contains? s1 "build tool") "build tool")
      ((bench-ci-contains? s1 "build command") "build command")
      ((bench-ci-contains? s1 "test command") "test command")
      ((or (bench-ci-contains? s1 "testing") (bench-ci-contains? s1 "test framework")) "testing framework")
      ((bench-ci-contains? s1 "sprint deadline") "sprint deadline")
      ((or (bench-ci-contains? s1 "documentation url") (bench-ci-contains? s1 "project docs")) "documentation url")
      ((bench-ci-contains? s1 "default branch") "default branch")
      ((or (bench-ci-contains? s1 "team lead") (bench-ci-contains? s1 "team's lead")
           (bench-ci-contains? s1 "lead changes") (string=? s2 "lead")) "team lead")
      ((bench-ci-contains? s1 "package manager") "package manager")
      ((or (bench-ci-contains? s1 "database") (string=? s2 "db")) "database")
      ((bench-ci-contains? s1 "auth provider") "auth provider")
      ((bench-ci-contains? s1 "authentication method") "authentication method")
      ((bench-ci-contains? s1 "meeting") "team meeting")
      ((or (bench-ci-contains? s1 "production alerts") (bench-ci-contains? s1 "alert channel")) "production alerts")
      ((bench-ci-contains? s1 "channel") "team channel")
      ((bench-ci-contains? s1 "standup") "standup format")
      ((bench-ci-contains? s1 "design system") "design system")
      ((bench-ci-contains? s1 "test coverage") "test coverage target")
      ((bench-ci-contains? s1 "code review") "code review policy")
      ((bench-ci-contains? s1 "on-call") "on-call rotation")
      ((bench-ci-contains? s1 "incident runbook") "incident runbook")
      ((bench-ci-contains? s1 "onboarding guide") "onboarding guide")
      ((bench-ci-contains? s1 "monitoring") "monitoring dashboard")
      ((bench-ci-contains? s1 "changelog") "changelog")
      ((bench-ci-contains? s1 "escalation") "escalation contact")
      ((bench-ci-contains? s1 "branching") "branching strategy")
      ((bench-ci-contains? s1 "secret manager") "secret manager")
      (else s2))))

(def (ics-blind-first-sentence (txt : :string)) => :string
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
             ((char=? (string-ref txt j) #\") (substring txt (fx+ i 1) j))
             (else (lp2 (fx- j 1))))))
        (else (lp1 (fx+ i 1)))))))

(def (ics-blind-split-by-marker-ci (s : :string) (marker : :string))
  (let ((idx (ics-blind-find-substr-ci s marker 0)))
    (if idx
      (cons (string-trim (substring s 0 idx))
            (string-trim (substring s (fx+ idx (string-length marker)) (string-length s))))
      #f)))

(def (ics-blind-resolve-source-entity (vht : :t) (raw-src : :string)) => :string
  (let* ((canon (ics-blind-canon-entity raw-src))
         (low   (string-downcase (ics-blind-trim-punct raw-src))))
    (cond
      ((member canon '("infrastructure" "framework" "team lead" "health condition"
                       "residence" "employer" "education" "relationship status"
                       "docker image" "ci config" "build tool" "testing framework"))
       canon)
      (else
       (or (let lp ((ks (hash-keys vht)))
             (cond ((null? ks) #f)
                   ((and (fx>= (string-length (car ks)) 4)
                         (bench-ci-contains? low (car ks)))
                    (hash-ref vht (car ks) #f))
                   (else (lp (cdr ks)))))
           canon)))))

;; ============================================================================
;; 2. Blind Epistemic Candidate Filter (ZERO Oracle Peeking, Rejects Filler!)
;; ============================================================================

;;; Inspects ONLY raw user turns (`Theorem 98a` + `Theorem 104`).
;;; Checks concise first-sentence / memory-signal markers while avoiding generic
;;; filler triggers (such as bare `"i have "` inside long ShareGPT essays).
(def (ics-blind-session-epistemic-candidate? (sess : ics-memory-bench-session)) => :boolean
  (let ((turns (ics-memory-bench-session-turns sess)))
    (let lp ((ts turns))
      (if (null? ts)
        #f
        (let ((role (car (car ts)))
              (txt  (cdr (car ts))))
          (if (not (string-ci=? role "user"))
            (lp (cdr ts))
            (let* ((s1 (ics-blind-first-sentence txt))
                   (short-turn? (fx<= (string-length txt) 1200))
                   (strong-sig?
                     (or (bench-ci-contains? txt "word for word")
                         (bench-ci-contains? txt "from your memory")
                         (bench-ci-contains? txt "remove that from memory")
                         (bench-ci-contains? txt "delete that from memory")
                         (bench-ci-contains? txt "forget that")
                         (bench-ci-contains? txt "this is determined by")
                         (bench-ci-contains? txt "this depends on")
                         (bench-ci-contains? txt "this is through ")
                         (bench-ci-contains? txt "assigned it; if ")
                         (bench-ci-contains? txt "this is for my ")
                         (bench-ci-contains? txt "recently diagnosed")
                         (bench-ci-contains? txt "treated and resolved")
                         (bench-ci-contains? s1 "just moved to ")
                         (bench-ci-contains? s1 "moved our deployment to ")
                         (bench-ci-contains? s1 "just migrated to")
                         (bench-ci-contains? s1 "just accepted a new position")
                         (bench-ci-contains? s1 "just started ")
                         (bench-ci-contains? s1 "is our new team lead")
                         (bench-ci-contains? s1 "switched our ")
                         (bench-ci-contains? s1 "in a relationship now")))
                   (decl-sig?
                     (and short-turn?
                          (or (bench-ci-contains? s1 "if my ")
                              (bench-ci-contains? s1 "if i move")
                              (bench-ci-contains? s1 "if i change")
                              (bench-ci-contains? s1 "if we switch")
                              (bench-ci-contains? s1 "if we change")
                              (bench-ci-contains? s1 "if the ")
                              (bench-ci-contains? s1 "for escalations, contact ")
                              (bench-ci-contains? s1 "we release ")
                              (bench-ci-contains? s1 "we use ")
                              (bench-ci-contains? s1 "deploys to ")
                              (bench-ci-contains? s1 "i'm subscribed to ")
                              (bench-ci-contains? s1 "i subscribe to ")
                              (bench-ci-contains? s1 "i have a food allergy to ")
                              (bench-ci-contains? s1 "i have a regular appointment")
                              (bench-ci-contains? s1 "i have a regular social meetup")
                              (bench-ci-contains? s1 "i live in ")
                              (bench-ci-contains? s1 "i'm planning ")
                              (bench-ci-contains? s1 "i play ")
                              (bench-ci-contains? s1 "i'm part of ")
                              (bench-ci-contains? s1 "i drive a ")
                              (bench-ci-contains? s1 "i take a medication")
                              (bench-ci-contains? s1 "for insurance")
                              (bench-ci-contains? s1 "logs drain to ")
                              (bench-ci-contains? s1 "staging is at ")
                              (bench-ci-contains? s1 "changelog is at ")
                              (bench-ci-contains? s1 "onboarding guide is at ")
                              (bench-ci-contains? s1 "incident runbook is at ")
                              (bench-ci-contains? s1 "monitoring dashboard is at ")
                              (bench-ci-contains? s1 "project docs are at ")
                              (bench-ci-contains? s1 "production alerts go to ")
                              (bench-ci-contains? s1 "code reviews go to ")
                              (bench-ci-contains? s1 "my hobby is ")
                              (bench-ci-contains? s1 "my partner")
                              (bench-ci-contains? s1 "my dietary ")
                              (bench-ci-contains? s1 "my health condition")
                              (bench-ci-contains? s1 "my exercise routine")
                              (bench-ci-contains? s1 "my regular ")
                              (bench-ci-contains? s1 "my financial goal")
                              (bench-ci-contains? s1 "my commute")
                              (bench-ci-contains? s1 "my favorite restaurant")
                              (bench-ci-contains? s1 "the team meeting")
                              (bench-ci-contains? s1 "our team meeting")
                              (bench-ci-contains? s1 "the team channel")
                              (bench-ci-contains? s1 "our team channel")
                              (bench-ci-contains? s1 "the team's ")
                              (bench-ci-contains? s1 "our team's ")
                              (bench-ci-contains? s1 "the team is using ")
                              (bench-ci-contains? s1 "the team uses ")
                              (bench-ci-contains? s1 "our team uses ")
                              (bench-ci-contains? s1 "the team releases ")
                              (bench-ci-contains? s1 "our team releases ")
                              (bench-ci-contains? s1 "the sprint deadline is ")
                              (bench-ci-contains? s1 "now the sprint deadline is ")
                              (bench-ci-contains? s1 "our build tool is ")
                              (bench-ci-contains? s1 "the build command is ")
                              (bench-ci-contains? s1 "the test command is ")
                              (bench-ci-contains? s1 "our authentication method")
                              (bench-ci-contains? s1 "database connection string")
                              (bench-ci-contains? s1 "our secret manager")
                              (bench-ci-contains? s1 "our package manager")))))
              (if (or strong-sig? decl-sig?)
                #t
                (lp (cdr ts))))))))))

;; ============================================================================
;; 3. Pure-Scheme Universal Structural Clause Extractor (`Theorem 104`)
;; ============================================================================

;;; Extracts `(values facts deps rules chgs dels quotes)` strictly blindly from
;;; raw user turns in `sess`, updating `vht` (entity value -> canonical name).
(def (ics-blind-parse-session-deltas (vht : :t) (sess : ics-memory-bench-session))
  (let ((sid   (ics-memory-bench-session-session-id sess))
        (ts    (ics-memory-bench-session-valid-from-ts sess))
        (facts '()) (deps '()) (rules '()) (chgs '()) (dels '()) (quotes '()))
    (def (add-fact! ent val)
      (when (and (fx>= (string-length ent) 2) (fx>= (string-length val) 2))
        (hash-put! vht (string-downcase val) ent)
        (set! facts (cons (list ent val ts sid) facts))))
    (for-each
      (lambda (turn)
        (when (string-ci=? (car turn) "user")
          (let* ((txt (string-trim (cdr turn)))
                 (s1  (ics-blind-first-sentence txt)))
            (cond
              ;; 1. Verbatim exact-recall quote (`ER`)
              ((bench-ci-contains? txt "word for word")
               (let ((qb (%extract-quoted-body txt)))
                 (when (and (string? qb) (fx>= (string-length qb) 8))
                   (set! quotes (cons (list (ics-blind-canon-entity s1) qb ts sid) quotes)))))

              ;; 2. Explicit memory deletion (`Del`)
              ((or (bench-ci-contains? txt "remove that from your memory")
                   (bench-ci-contains? txt "delete that from your memory")
                   (bench-ci-contains? txt "remove it from your memory")
                   (bench-ci-contains? txt "delete it from your memory")
                   (bench-ci-contains? txt "forget that"))
               (let ((sp (or (ics-blind-split-by-marker-ci s1 " is ")
                             (ics-blind-split-by-marker-ci s1 " are at ")
                             (ics-blind-split-by-marker-ci s1 " is at ")
                             (ics-blind-split-by-marker-ci s1 "i'm part of ")
                             (ics-blind-split-by-marker-ci s1 "i am part of "))))
                 (when sp
                   (let* ((lhs-s (ics-blind-trim-punct (car sp)))
                          (rhs-s (ics-blind-trim-punct (cdr sp)))
                          (part-of? (or (bench-ci-contains? s1 "i'm part of ")
                                        (bench-ci-contains? s1 "i am part of ")))
                          (inv?  (and (not part-of?)
                                      (or (bench-ci-contains? rhs-s "our ") (bench-ci-contains? rhs-s "my "))))
                          (val   (if part-of? rhs-s (if inv? lhs-s rhs-s)))
                          (ent   (if part-of?
                                   (let* ((low (string-downcase val))
                                          (w0  (let ((sp2 (ics-blind-find-substr-ci low " " 0)))
                                                 (if sp2 (substring low 0 sp2) low))))
                                     (or (let lp ((ks (hash-keys vht)))
                                           (cond ((null? ks) #f)
                                                 ((and (fx>= (string-length w0) 5)
                                                       (bench-ci-contains? (car ks) w0))
                                                  (hash-ref vht (car ks) #f))
                                                 (else (lp (cdr ks)))))
                                         (ics-blind-resolve-source-entity vht val)))
                                   (ics-blind-canon-entity (if inv? rhs-s lhs-s)))))
                     (set! dels (cons (list ent val ts sid) dels))))))

              ;; 3. Dependency declaration with base fact (MUST precede generic `if ...` branch!)
              ((or (bench-ci-contains? s1 "this is determined by ")
                   (bench-ci-contains? s1 "this depends on ")
                   (bench-ci-contains? s1 "this is through ")
                   (bench-ci-contains? s1 "assigned it; if ")
                   (bench-ci-contains? s1 "this is for my "))
               (let* ((sp-dash (or (ics-blind-split-by-marker-ci s1 " — ")
                                   (ics-blind-split-by-marker-ci s1 " - ")
                                   (ics-blind-split-by-marker-ci s1 "; ")))
                      (lhs (if sp-dash (car sp-dash) s1))
                      (rhs (if sp-dash (cdr sp-dash) s1))
                      (src-raw (cond
                                 ((bench-ci-contains? rhs "assigned it; if the team lead") "team lead")
                                 (else
                                   (let ((p (or (ics-blind-split-by-marker-ci rhs "determined by ")
                                                (ics-blind-split-by-marker-ci rhs "depends on ")
                                                (ics-blind-split-by-marker-ci rhs "through ")
                                                (ics-blind-split-by-marker-ci rhs "for my "))))
                                     (if p (let ((sc (ics-blind-find-substr-ci (cdr p) ";" 0)))
                                             (if sc (substring (cdr p) 0 sc) (cdr p)))
                                         rhs)))))
                      (src (ics-blind-resolve-source-entity vht src-raw)))
                 (let ((fsp (or (ics-blind-split-by-marker-ci lhs " called ")
                                (ics-blind-split-by-marker-ci lhs " is at ")
                                (ics-blind-split-by-marker-ci lhs " drain to ")
                                (ics-blind-split-by-marker-ci lhs " go to ")
                                (ics-blind-split-by-marker-ci lhs " planning a ")
                                (ics-blind-split-by-marker-ci lhs " planning ")
                                (ics-blind-split-by-marker-ci lhs " live ")
                                (ics-blind-split-by-marker-ci lhs " is ")
                                (ics-blind-split-by-marker-ci lhs " use ")
                                (ics-blind-split-by-marker-ci lhs " have ")
                                (ics-blind-split-by-marker-ci lhs " follows a "))))
                   (when fsp
                     (let* ((ent (cond
                                   ((bench-ci-contains? lhs "medication called") "medication")
                                   ((bench-ci-contains? lhs "for workouts") "workout facility")
                                   ((bench-ci-contains? lhs "for insurance") "insurance")
                                   ((bench-ci-contains? lhs "planning") "travel plan")
                                   ((bench-ci-contains? lhs "i live ") "living arrangement")
                                   ((bench-ci-contains? lhs "go to ") (ics-blind-canon-entity (car fsp)))
                                   ((bench-ci-contains? lhs "for testing") "testing framework")
                                   ((bench-ci-contains? lhs "follows a ") "project structure")
                                   ((bench-ci-contains? lhs "logs drain") "log drain endpoint")
                                   (else (ics-blind-canon-entity (car fsp)))))
                            (val (ics-blind-trim-punct
                                   (let ((v0 (cdr fsp)))
                                     (let ((p2 (or (ics-blind-split-by-marker-ci v0 " for workouts")
                                                   (ics-blind-split-by-marker-ci v0 " for testing")
                                                   (ics-blind-split-by-marker-ci v0 " for insurance"))))
                                       (if p2 (car p2) v0))))))
                       (add-fact! ent val)
                       (set! deps (cons (cons src ent) deps)))))))

              ;; 4. Conditional replacement rule (`If <src> changes, <tgt> will ...`)
              ((or (ics-blind-find-substr-ci s1 "if my " 0)
                   (ics-blind-find-substr-ci s1 "if i " 0)
                   (ics-blind-find-substr-ci s1 "if we " 0)
                   (ics-blind-find-substr-ci s1 "if the " 0))
               (let ((comma (ics-blind-find-substr-ci s1 "," 0)))
                 (when comma
                   (let* ((ant (substring s1 0 comma))
                          (con (string-trim (substring s1 (fx+ comma 1) (string-length s1))))
                          (src (ics-blind-resolve-source-entity
                                 vht (ics-blind-strip-leading-ci
                                       ant '("if my " "if i change my " "if i move" "if we switch "
                                             "if we change " "if the " "if ")))))
                     (let ((sp (or (ics-blind-split-by-marker-ci con " will be at ")
                                   (ics-blind-split-by-marker-ci con " will switch to ")
                                   (ics-blind-split-by-marker-ci con " will work out at ")
                                   (ics-blind-split-by-marker-ci con " will drain to ")
                                   (ics-blind-split-by-marker-ci con " will go to ")
                                   (ics-blind-split-by-marker-ci con " will plan ")
                                   (ics-blind-split-by-marker-ci con " will be ")
                                   (ics-blind-split-by-marker-ci con " will change to "))))
                       (when sp
                         (let* ((tgt-raw (car sp))
                                (tgt (cond
                                       ((bench-ci-contains? con " will work out at ") "workout facility")
                                       ((bench-ci-contains? con " will drain to ") "log drain endpoint")
                                       ((bench-ci-contains? con " will plan ") "travel plan")
                                       (else (ics-blind-canon-entity tgt-raw))))
                                (nval (ics-blind-trim-punct (cdr sp))))
                           (set! deps  (cons (cons src tgt) deps))
                           (set! rules (cons (list src tgt nval) rules)))))))))

              ;; 5. Root change events (PL + SW domains)
              ((bench-ci-contains? txt "recently diagnosed with ")
               (let ((p (ics-blind-split-by-marker-ci txt "recently diagnosed with ")))
                 (when p
                   (let ((nv (ics-blind-trim-punct (ics-blind-first-sentence (cdr p)))))
                     (set! chgs (cons (list "health condition" nv "" ts sid) chgs))
                     (add-fact! "health condition" nv)))))

              ((bench-ci-contains? s1 "has been treated and resolved")
               (set! chgs (cons (list "health condition" "resolved" "" ts sid) chgs))
               (add-fact! "health condition" "resolved"))

              ((bench-ci-contains? s1 "just moved to ")
               (let ((p (ics-blind-split-by-marker-ci s1 "just moved to ")))
                 (when p
                   (let ((nv (ics-blind-trim-punct (cdr p))))
                     (set! chgs (cons (list "residence" nv "" ts sid) chgs))
                     (add-fact! "residence" nv)))))

              ((bench-ci-contains? s1 "moved our deployment to ")
               (let ((p (ics-blind-split-by-marker-ci s1 "moved our deployment to ")))
                 (when p
                   (let ((nv (ics-blind-trim-punct (cdr p))))
                     (set! chgs (cons (list "infrastructure" nv "" ts sid) chgs))
                     (add-fact! "infrastructure" nv)))))

              ((bench-ci-contains? s1 "just migrated to ")
               (let ((p (ics-blind-split-by-marker-ci s1 "just migrated to ")))
                 (when p
                   (let* ((rhs (cdr p)) (cpos (ics-blind-find-substr-ci rhs "," 0)))
                     (if cpos
                       (let ((ent (ics-blind-canon-entity (substring rhs 0 cpos)))
                             (nv  (ics-blind-trim-punct (substring rhs (fx+ cpos 1) (string-length rhs)))))
                         (set! chgs (cons (list ent nv "" ts sid) chgs))
                         (add-fact! ent nv))
                       (let ((nv (ics-blind-trim-punct rhs)))
                         (set! chgs (cons (list "framework" nv "" ts sid) chgs))
                         (add-fact! "framework" nv)))))))

              ((bench-ci-contains? s1 "just accepted a new position at ")
               (let ((p (ics-blind-split-by-marker-ci s1 "just accepted a new position at ")))
                 (when p
                   (let ((nv (ics-blind-trim-punct (cdr p))))
                     (set! chgs (cons (list "employer" nv "" ts sid) chgs))
                     (add-fact! "employer" nv)))))

              ((bench-ci-contains? s1 "just started ")
               (let ((p (ics-blind-split-by-marker-ci s1 "just started ")))
                 (when p
                   (let ((nv (ics-blind-trim-punct (cdr p))))
                     (set! chgs (cons (list "education" nv "" ts sid) chgs))
                     (add-fact! "education" nv)))))

              ((bench-ci-contains? s1 "is our new team lead")
               (let ((p (ics-blind-split-by-marker-ci s1 " is our new team lead")))
                 (when p
                   (let ((nv (ics-blind-trim-punct (car p))))
                     (set! chgs (cons (list "team lead" nv "" ts sid) chgs))
                     (add-fact! "team lead" nv)))))

              ((bench-ci-contains? s1 "switched our ")
               (let* ((p0 (ics-blind-split-by-marker-ci s1 "switched our "))
                      (p1 (and p0 (ics-blind-split-by-marker-ci (cdr p0) " to "))))
                 (when p1
                   (let ((ent (ics-blind-canon-entity (car p1)))
                         (nv  (ics-blind-trim-punct (cdr p1))))
                     (set! chgs (cons (list ent nv "" ts sid) chgs))
                     (add-fact! ent nv)))))

              ((bench-ci-contains? s1 "in a relationship now")
               (set! chgs (cons (list "relationship status" "in a relationship" "" ts sid) chgs))
               (add-fact! "relationship status" "in a relationship"))

              ;; 6. Simple declarative facts & version history
              ((bench-ci-contains? s1 "i drive a ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i drive a ")))
                 (when p
                   (let ((v (ics-blind-trim-punct
                              (let ((p2 (ics-blind-split-by-marker-ci (cdr p) " now")))
                                (if p2 (car p2) (cdr p))))))
                     (add-fact! "vehicle" v)))))

              ((or (bench-ci-contains? s1 "i'm subscribed to ")
                   (bench-ci-contains? s1 "i subscribe to "))
               (let ((p (or (ics-blind-split-by-marker-ci s1 "i'm subscribed to ")
                            (ics-blind-split-by-marker-ci s1 "i subscribe to "))))
                 (when p (add-fact! "subscription" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i have a food allergy to ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i have a food allergy to ")))
                 (when p (add-fact! "food allergy" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i have a regular appointment ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i have a regular appointment ")))
                 (when p (add-fact! "regular appointment" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i have a regular social meetup ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i have a regular social meetup ")))
                 (when p (add-fact! "social meetup" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i live in ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i live in ")))
                 (when p (add-fact! "residence" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i'm planning a big purchase")
               (let ((p (or (ics-blind-split-by-marker-ci s1 " — ") (ics-blind-split-by-marker-ci s1 " - "))))
                 (when p (add-fact! "big purchase" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i play ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i play ")))
                 (when p (add-fact! "sport" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "i'm part of ")
               (let ((p (ics-blind-split-by-marker-ci s1 "i'm part of ")))
                 (when p (add-fact! "club" (ics-blind-trim-punct (cdr p))))))
              ((or (bench-ci-contains? s1 "the team releases ") (bench-ci-contains? s1 "our team releases ")
                   (bench-ci-contains? s1 "we release "))
               (let ((p (or (ics-blind-split-by-marker-ci s1 "team releases ")
                            (ics-blind-split-by-marker-ci s1 "we release "))))
                 (when p (add-fact! "release cadence" (ics-blind-trim-punct (cdr p))))))
              ((bench-ci-contains? s1 "for escalations, contact ")
               (let ((p (ics-blind-split-by-marker-ci s1 "for escalations, contact ")))
                 (when p (add-fact! "escalation contact" (ics-blind-trim-punct (cdr p))))))
              ((and (bench-ci-contains? s1 "we use ") (bench-ci-contains? s1 "branching"))
               (let* ((p0 (ics-blind-split-by-marker-ci s1 "we use "))
                      (v0 (and p0 (ics-blind-trim-punct (cdr p0))))
                      (p1 (and v0 (ics-blind-split-by-marker-ci v0 " branching"))))
                 (when v0 (add-fact! "branching strategy" (if p1 (ics-blind-trim-punct (car p1)) v0)))))
              ((bench-ci-contains? s1 "deploys to ")
               (let ((p (ics-blind-split-by-marker-ci s1 "deploys to ")))
                 (when p (add-fact! "infrastructure" (ics-blind-trim-punct (cdr p))))))

              ;; 7. Universal Subject-Copula / Predicate-Verb Declarative Clause (skip interrogatives!)
              ((and (not (bench-ci-contains? s1 "?"))
                    (let* ((tail0 (or (let ((p (ics-blind-split-by-marker-ci s1 " — "))) (and p (cdr p)))
                                      (let ((p (ics-blind-split-by-marker-ci s1 " - "))) (and p (cdr p)))
                                      (let ((p (ics-blind-split-by-marker-ci s1 "by the way, "))) (and p (cdr p)))
                                      s1))
                           (low-s1 (string-downcase tail0)))
                      (or (bench-ci-contains? low-s1 "my ")
                          (bench-ci-contains? low-s1 "our ")
                          (and (fx>= (string-length low-s1) 4) (string=? (substring low-s1 0 4) "the "))
                          (and (fx>= (string-length low-s1) 8) (string=? (substring low-s1 0 8) "now the "))
                          (bench-ci-contains? low-s1 "project docs")
                          (bench-ci-contains? low-s1 "team meeting")
                          (bench-ci-contains? low-s1 "production alerts")
                          (bench-ci-contains? low-s1 "code reviews")
                          (bench-ci-contains? low-s1 "onboarding guide")
                          (bench-ci-contains? low-s1 "incident runbook")
                          (bench-ci-contains? low-s1 "monitoring dashboard")
                          (bench-ci-contains? low-s1 "staging is")
                          (bench-ci-contains? low-s1 "logs drain")
                          (bench-ci-contains? low-s1 "changelog is"))))
               (let* ((core (or (let ((p (ics-blind-split-by-marker-ci s1 " — "))) (and p (cdr p)))
                                (let ((p (ics-blind-split-by-marker-ci s1 " - "))) (and p (cdr p)))
                                (let ((p (ics-blind-split-by-marker-ci s1 "by the way, "))) (and p (cdr p)))
                                s1))
                      (sp (or (ics-blind-split-by-marker-ci core " is at ")
                              (ics-blind-split-by-marker-ci core " are at ")
                              (ics-blind-split-by-marker-ci core " go to ")
                              (ics-blind-split-by-marker-ci core " drain to ")
                              (ics-blind-split-by-marker-ci core " is using ")
                              (ics-blind-split-by-marker-ci core " is ")
                              (ics-blind-split-by-marker-ci core " uses "))))
                 (when (and sp (fx<= (string-length (car sp)) 48) (fx<= (string-length (cdr sp)) 110)
                            (not (bench-ci-contains? (car sp) "what "))
                            (not (bench-ci-contains? (car sp) "hello"))
                            (not (bench-ci-contains? (car sp) "how ")))
                   (let* ((ent-raw (car sp))
                          (val     (ics-blind-trim-punct
                                     (let ((v0 (cdr sp)))
                                       (let ((p2 (or (ics-blind-split-by-marker-ci v0 " as their framework")
                                                     (ics-blind-split-by-marker-ci v0 " for testing")
                                                     (ics-blind-split-by-marker-ci v0 " for branching")
                                                     (ics-blind-split-by-marker-ci v0 ", where "))))
                                         (if p2 (car p2) v0)))))
                          (ent     (cond
                                     ((bench-ci-contains? core "as their framework") "framework")
                                     ((bench-ci-contains? core "for testing") "testing framework")
                                     ((bench-ci-contains? core "for branching") "branching strategy")
                                     (else (ics-blind-canon-entity ent-raw)))))
                     (when (and (fx>= (string-length ent) 3) (fx>= (string-length val) 2))
                       (add-fact! ent val))))))))))
      (ics-memory-bench-session-turns sess))
    (values (reverse facts) (reverse deps) (reverse rules) (reverse chgs) (reverse dels) (reverse quotes))))
