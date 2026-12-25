;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(include "scoped-report.ss")

;; The query owner seals a chain of demanded terms. A prefix is valid only
;; after a positive stamp equality for each edge, including absent terms.
;; The writer binds the lookup to the requested revision and authorized scope.
(def (history-program)
  (relational-program
    (relation request (reader grant scope query rev) '((1 4 3 9 12) (2 7 3 8 12)))
    (relation live (reader grant scope) '((1 4 3) (2 7 3)))
    (relation sealed (query scope start end oldMembership) '((9 3 0 2 5) (8 3 0 2 5)))
    (relation edge (query scope from to term stamp)
      '((9 3 0 1 17 1) (9 3 1 2 19 8) (8 3 0 1 17 1) (8 3 1 2 19 8)))
    (relation lookup (scope rev term stamp) '((3 12 17 1) (3 12 19 8)))
    (relation universe (scope rev stamp) '((3 12 6)))
    (relation positive-floor (query scope) '((9 3)))
    (relation advanced (reader grant scope query rev step))
    (relation covered (reader grant scope query rev))
    (relation deliver (reader grant query rev))
    (rule (advanced ?r ?g ?s ?q ?v ?a)
      (request ?r ?g ?s ?q ?v) (live ?r ?g ?s) (sealed ?q ?s ?a ?b ?m))
    (rule (advanced ?r ?g ?s ?q ?v ?b) (advanced ?r ?g ?s ?q ?v ?a)
      (edge ?q ?s ?a ?b ?t ?stamp) (lookup ?s ?v ?t ?stamp))
    (rule (covered ?r ?g ?s ?q ?v) (advanced ?r ?g ?s ?q ?v ?b) (sealed ?q ?s ?a ?b ?m))
    (rule (deliver ?r ?g ?q ?v) (covered ?r ?g ?s ?q ?v) (positive-floor ?q ?s))
    (rule (deliver ?r ?g ?q ?v) (covered ?r ?g ?s ?q ?v) (sealed ?q ?s ?a ?b ?m) (universe ?s ?v ?m))
    (limits 128 32768 131072)))

(let (session (relational-open-program-session (history-program)))
  (def (expect rows) (check-rows (relational-program-session-run session) 'deliver rows))
  (expect '((1 4 9 12)))
  (relational-program-replace-source! session 'universe '((3 12 5)))
  (expect '((1 4 9 12) (2 7 8 12)))
  ;; A matching stamp in another scope or from an earlier revision cannot
  ;; compensate for the missing lookup in the reader's scope and revision.
  (relational-program-replace-source! session 'lookup '((3 12 17 1) (4 12 19 8) (3 11 19 8)))
  (expect '())
  (relational-program-replace-source! session 'lookup '((3 12 17 1) (3 12 19 9)))
  (expect '())
  (relational-program-replace-source! session 'lookup '((3 12 17 1) (3 12 19 8)))
  (relational-program-replace-source! session 'live '((1 5 3) (2 7 3)))
  (expect '((2 7 8 12))))
