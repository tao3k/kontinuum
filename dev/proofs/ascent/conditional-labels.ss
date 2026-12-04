;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(include "scoped-report.ss")

;; Each group is an independently named observation inside one report grant.
;; The same ID may occur in several groups. Repetition within a set is ambiguous.
(def color-panels '((6303 6176 4158) (4158 17545 3691) (9834 902)))

(def (distinct-ids xs)
  (let loop ((rest xs) (seen '()))
    (cond ((null? rest) (reverse seen))
          ((memv (car rest) seen) (loop (cdr rest) seen))
          (else (loop (cdr rest) (cons (car rest) seen))))))

(def (valid-panel? xs vocab)
  (and (pair? xs) (list? xs) (= (length xs) (length (distinct-ids xs)))
       (andmap (lambda (id) (and (fixnum? id) (<= 0 id) (< id vocab))) xs)))

(def (lower-labels sets vocab observer prepared-ids live? qualified-finite?)
  (cond
   ((not live?) 'withhold)
   ((or (not (list? sets)) (null? sets) (not (andmap (lambda (xs) (valid-panel? xs vocab)) sets))) 'invalid)
   ((eq? observer 'global) 'dense)
   ((not (eq? observer 'conditional)) 'invalid)
   ((not qualified-finite?) 'dense)
   ((andmap (lambda (xs) (null? (cdr xs))) sets) 'unit)
   ((not (andmap (lambda (id) (memv id prepared-ids)) (apply append sets))) 'dense)
   (else
    ;; Merge each panel into one component. Path compression preserves the
    ;; least original ID as its root, independent of panel enumeration order.
    (let ((ids (distinct-ids (apply append sets))) (parent (make-hash-table)))
      (def (root id)
        (let (next (hash-ref parent id))
          (if (= next id) id
              (let (r (root next)) (hash-put! parent id r) r))))
      (for-each (lambda (id) (hash-put! parent id id)) ids)
      (for-each
       (lambda (xs)
         (for-each (lambda (id)
                     (let ((a (root (car xs))) (b (root id)))
                       (hash-put! parent (max a b) (min a b))))
                   (cdr xs)))
       sets)
      (list 'selected (map (lambda (id) (list id (root id))) ids) sets)))))

(def (retention-plans vocab hidden union-count)
  ;; kind: 0 recompute, 1 full row, 2 declared union, 3 residual.
  ;; scope: 0 known alphabet, 1 any token. Work classes are ordered
  ;; as direct lookup, head replay, full forward, independently of timings.
  (relational-program
    (relation representation (kind scope bytes work priority)
      (list '(0 1 0 2 3) (list 1 1 (* 4 vocab) 0 1)
            (list 2 0 (* 4 union-count) 0 0) (list 3 1 (* 4 hidden) 1 2)))
    (relation request (id scope bytes work)
      '((11 1 0 2) (42 1 607744 0) (98 0 36 0) (77 1 4096 1) (15 1 3583 1)))
    (relation eligible (id kind priority))
    (lattice best (id priority) '() min)
    (relation chosen (id kind))
    (rule (eligible ?i ?k ?p)
      (request ?i ?scope ?bytes ?work) (representation ?k ?s ?b ?w ?p)
      (compute ?scopeEnd (+ ?s 1)) (compute ?bytesEnd (+ ?bytes 1)) (compute ?workEnd (+ ?work 1))
      (where (< ?scope ?scopeEnd)) (where (< ?b ?bytesEnd)) (where (< ?w ?workEnd)))
    (rule (best ?i ?p) (eligible ?i ?k ?p))
    (rule (chosen ?i ?k) (eligible ?i ?k ?p) (best ?i ?p))
    (limits 64 16384 65536)))

(def (emit-label-plan path)
  ;; Reuse the same sealed row and scoped report rules as the bias threshold fixture.
  (let* ((plans (relational-open-program-session (report-program)))
         (allowed? (lambda () (member '(1 4 10 42)
           (relational-program-query (relational-program-session-run plans) 'planned))))
         (ids (distinct-ids (apply append color-panels)))
         (plan (lower-labels color-panels 151936 'conditional ids (allowed?) #t)))
    (unless (and (eq? (car plan) 'selected)
                 (equal? (map cadr (cadr plan)) '(3691 3691 3691 3691 3691 902 902))
                 (eq? 'unit (lower-labels '((4) (6)) 7 'conditional '() #t #t))
                 (eq? 'dense (lower-labels '((4)) 7 'conditional '(4) #t #f))
                 (eq? 'invalid (lower-labels '((4 4)) 7 'conditional '(4) #t #t))
                 (eq? 'invalid (lower-labels '((7)) 7 'conditional '(7) #t #t))
                 (eq? 'dense (lower-labels color-panels 151936 'global ids #t #t))
                 (eq? 'dense (lower-labels color-panels 151936 'conditional '(6303) #t #t)))
      (error "label plan or control mismatch" plan))
    (relational-program-replace-source! plans 'live '((1 5)))
    (unless (eq? 'withhold (lower-labels color-panels 151936 'conditional ids (allowed?) #t))
      (error "obsolete descriptor admitted"))
    (call-with-output-file path
      (lambda (out)
        (def (line xs) (for-each (lambda (x) (display x out) (display " " out)) xs) (newline out))
        (line (list (length ids) (length color-panels)))
        (for-each line (cadr plan))
        (for-each (lambda (xs) (line (cons (length xs) xs))) (caddr plan))
        (let* ((session (relational-open-program-session (retention-plans 151936 896 9)))
               (result (relational-program-session-run session)))
          (check-rows result 'chosen '((11 0) (42 1) (98 2) (77 3)))
          ;; Replan the same demand when its budget changes across the exact boundary.
          (relational-program-replace-source! session 'request '((77 1 3583 1)))
          (check-rows (relational-program-session-run session) 'chosen '())
          (relational-program-replace-source! session 'request '((77 1 3584 1)))
          (check-rows (relational-program-session-run session) 'chosen '((77 3)))
          (let (choices (relational-program-query result 'chosen))
            (line (map (lambda (id) (cadr (assoc id choices))) '(11 42 98 77)))))))))
(let (args (member "--write-plan" (command-line)))
  (when args (emit-label-plan (cadr args)) (displayln "Conditional label and retention checks passed.")))
