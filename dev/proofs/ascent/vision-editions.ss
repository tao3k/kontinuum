;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(include "scoped-report.ss")

;; The source owner attests a COMPLETE input identity for the declared view.
;; One immutable lookup snapshot supplies at most one status per numeric key.
;; 1 is ready, 0 is a sealed miss. Absence of a lookup leaves the request pending.
(def (vision-program)
  (relational-program
    (relation request (reader grant scope edition geometry model math)
      '((1 7 3 2 0 5 8) (2 4 3 2 1 5 8) (3 6 3 2 1 5 8)))
    (relation live (reader grant scope edition) '((1 7 3 2) (2 4 3 2) (3 6 3 2)))
    (relation complete (scope edition geometry input) '((3 2 0 92) (3 2 1 41)))
    (relation lookup (scope geometry model math input status value)
      '((3 0 5 8 91 1 100) (3 1 5 8 41 1 101)))
    (relation demand (reader grant edition scope geometry model math input))
    (relation publish (reader grant edition value))
    (relation compute (scope geometry model math input))
    (rule (demand ?r ?g ?e ?s ?view ?model ?math ?input)
      (request ?r ?g ?s ?e ?view ?model ?math)
      (live ?r ?g ?s ?e) (complete ?s ?e ?view ?input))
    (rule (publish ?r ?g ?e ?v)
      (demand ?r ?g ?e ?s ?view ?model ?math ?input)
      (lookup ?s ?view ?model ?math ?input 1 ?v))
    (rule (compute ?s ?view ?model ?math ?input)
      (demand ?r ?g ?e ?s ?view ?model ?math ?input)
      (lookup ?s ?view ?model ?math ?input 0 ?v))
    (limits 128 32768 131072)))

(let (session (relational-open-program-session (vision-program)))
  (def (expect published jobs)
    (let (result (relational-program-session-run session))
      (check-rows result 'publish published)
      (check-rows result 'compute jobs)))
  (def (lookup rows) (relational-program-replace-source! session 'lookup rows))
  (expect '((2 4 2 101) (3 6 2 101)) '())
  ;; Two readers of the same absent view produce one unit of native work.
  (lookup '((3 1 5 8 41 0 0)))
  (expect '() '((3 1 5 8 41)))
  (relational-program-replace-source! session 'live '((1 7 3 2) (2 5 3 2) (3 6 3 2)))
  (expect '() '((3 1 5 8 41)))
  (lookup '((3 1 5 8 41 1 101)))
  (expect '((3 6 2 101)) '())
  ;; Wrong geometry, weights, arithmetic, scope and edition all miss the join.
  (lookup '((3 0 5 8 41 1 101) (3 1 6 8 41 1 101) (3 1 5 9 41 1 101) (7 1 5 8 41 1 101)))
  (expect '() '())
  (lookup '((3 1 5 8 41 1 101)))
  (relational-program-replace-source! session 'complete '((3 1 1 41)))
  (expect '() '()))
