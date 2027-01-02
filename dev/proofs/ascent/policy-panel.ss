;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(include "scoped-report.ss")

;; The immutable row identity covers weights, adapter, input, position and
;; producing math mode. Mode qualifies the consumer's complete observation.
;; Rights are issued separately for each waiting continuation incarnation.
(def (panel-program
      (demands '((1 4 10 7 2 1 100) (2 9 10 7 2 1 200) (3 3 10 7 2 1 200)
                 (4 1 10 8 2 1 400) (5 1 10 7 1 1 500) (6 1 10 7 2 2 600)))
      (grants '((1 4) (2 9) (3 3) (4 1) (5 1) (6 1))))
  (relational-program
    (relation sealed (row scope revision) '((10 7 2)))
    (relation supports (mode) '((1)))
    (relation demand (branch epoch row scope revision mode token) demands)
    (relation live (branch epoch) grants)
    (relation eligible (row scope revision branch epoch token))
    (relation summary (row scope revision))
    (relation gather (row scope revision token))
    (rule (eligible ?r ?s ?v ?b ?e ?t)
      (demand ?b ?e ?r ?s ?v ?m ?t) (sealed ?r ?s ?v) (supports ?m) (live ?b ?e))
    (rule (summary ?r ?s ?v) (eligible ?r ?s ?v ?b ?e ?t))
    (rule (gather ?r ?s ?v ?t) (eligible ?r ?s ?v ?b ?e ?t))
    (limits 64 16384 65536)))

(let* ((session (relational-open-program-session (panel-program)))
       (snapshot (relational-program-session-run session)))
  (check-rows snapshot 'summary '((10 7 2)))
  (check-rows snapshot 'gather '((10 7 2 100) (10 7 2 200)))
  (check-rows snapshot 'eligible '((10 7 2 1 4 100) (10 7 2 2 9 200) (10 7 2 3 3 200)))
  ;; Cancellation and branch number reuse retract only the affected demands.
  (relational-program-replace-source! session 'live '((1 5) (2 9) (3 4)))
  (let (replacement (relational-program-session-run session))
    (check-rows replacement 'summary '((10 7 2)))
    (check-rows replacement 'gather '((10 7 2 200)))
    (check-rows replacement 'eligible '((10 7 2 2 9 200))))
  (relational-program-replace-source! session 'sealed '((10 7 3)))
  (let (replacement (relational-program-session-run session))
    (check-rows replacement 'summary '())
    (check-rows replacement 'eligible '()))
  (displayln "Policy panel passed scope, revision, mode, cancellation and replacement checks."))

(let (session (relational-open-program-session (report-program)))
  (check-rows (relational-program-session-run session) 'planned '((1 4 10 42)))
  (relational-program-replace-source! session 'live '((1 5)))
  (check-rows (relational-program-session-run session) 'planned '()))

(def (measure-plans size)
  (let (ids (list->vector (for/collect (i (in-range size)) i)))
    (def (now) (* 1000.0 (time->seconds (current-time))))
    (def warm (relational-open-program-session (report-program)))
    (def (validate-ids)
      (for (id (in-vector ids))
        (unless (and (fixnum? id) (<= 0 id) (< id 151936)) (error "invalid target"))))
    (def (measure-warm descriptor)
      (let (start (now))
        (validate-ids)
        (relational-program-replace-source! warm 'qualified (list (list descriptor)))
        (relational-program-replace-source! warm 'report (list (list 1 4 10 7 2 descriptor)))
        (check-rows (relational-program-session-run warm) 'planned (list (list 1 4 10 descriptor)))
        (- (now) start)))
    (def (plan report?)
      (let (start (now))
        (if report?
          (begin
            ;; The descriptor belongs to this one scope and is immutable during
            ;; the measurement. Check every input ID before issuing qualification.
            (validate-ids)
            (let (snap (relational-program-session-run
                         (relational-open-program-session (report-program))))
              (check-rows snap 'planned '((1 4 10 42)))))
          (let* ((demands (for/collect (id (in-vector ids)) (list id 1 10 7 2 1 id)))
                 (grants (for/collect (id (in-vector ids)) (list id 1)))
                 (snap (relational-program-session-run
                         (relational-open-program-session (panel-program demands grants)))))
            (check-rows snap 'summary '((10 7 2)))
            (unless (and (= size (length (relational-program-query snap 'eligible)))
                         (= size (length (relational-program-query snap 'gather))))
              (error "incomplete scalar plan"))))
        (- (now) start)))
    (def (scalar-or-report report?)
      (if (and (not report?) (> (+ 2 (* size 2)) 64))
        'over-input-limit
        (plan report?)))
    (check-rows (relational-program-session-run warm) 'planned '((1 4 10 42)))
    (for (i (in-range 6))
      (let* ((report-first? (even? i))
             (t1 (scalar-or-report report-first?))
             (t2 (scalar-or-report (not report-first?)))
             (changed (measure-warm (+ 1000 i))))
        (when (> i 0)
          (displayln "plan," size "," i "," (if report-first? t2 t1) "," (if report-first? t1 t2) "," changed))))))

(when (member "--measure" (command-line))
  (for-each measure-plans '(1 16 64 256 1024)))
