;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/suite-protocol
;;;
;;; Thin `:clan/poo` + CLOS-MOP Benchmark Suite & Difficulty Escalator Protocol.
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
  bench-suite-load-case
  bench-suite-load-case$clos-generic
  bench-suite-compile-corpus
  bench-suite-compile-corpus$clos-generic
  bench-suite-evaluate-answer
  bench-suite-evaluate-answer$clos-generic
  bench-escalator-apply
  bench-escalator-apply$clos-generic
  bench-apply-escalator-pipeline
  bench-case->memory-item
  bench-ci-contains?
  bench-normalize-phrase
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

(.defgeneric bench-suite-load-case (suite raw-record))
(.defgeneric bench-suite-compile-corpus (suite bcase ctx))
(.defgeneric bench-suite-evaluate-answer (suite bcase answer-text abstained?))
(.defgeneric bench-escalator-apply (escalator bcase))

(.defmethod (bench-escalator-apply (esc (prototype MemoryBenchEscalator.)) bcase)
  bcase)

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

;; ============================================================================
;; Pure Deterministic Answer Normalization Helpers (ZERO Regex)
;; ============================================================================

(def (bench-ci-contains? (hay : :string) (needle : :string)) => :boolean
  (let* ((h  (string-downcase hay))
         (nd (string-downcase needle))
         (hn (string-length h))
         (nn (string-length nd)))
    (cond ((fx= nn 0) #t)
          ((fx> nn hn) #f)
          (else
           (let lp ((i 0))
             (cond ((fx> (fx+ i nn) hn) #f)
                   ((string=? (substring h i (fx+ i nn)) nd) #t)
                   (else (lp (fx+ i 1)))))))))

(def (bench-normalize-phrase (s : :string)
                             normalize-hyphen?: (norm-h? : :boolean := #t)
                             strip-punct?:      (strip-p? : :boolean := #t)) => :string
  (let* ((low (string-downcase (string-trim s)))
         (n   (string-length low))
         (os  (open-output-string))
         (prev-sp? #t))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref low i)))
        (cond
          ((or (char-alphabetic? c) (char-numeric? c))
           (write-char c os) (set! prev-sp? #f))
          ((and norm-h? (char=? c #\-))
           (unless prev-sp? (write-char #\space os) (set! prev-sp? #t)))
          ((or (char=? c #\space) (char=? c #\tab) (char=? c #\newline) (char=? c #\return))
           (unless prev-sp? (write-char #\space os) (set! prev-sp? #t)))
          ((not strip-p?)
           (write-char c os) (set! prev-sp? #f))
          (else
           (unless prev-sp? (write-char #\space os) (set! prev-sp? #t))))))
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
                   (string-trim (substring trimmed start j))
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
