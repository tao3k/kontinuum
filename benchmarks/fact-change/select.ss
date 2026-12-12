;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;; Output is a Scheme datum consumed by the native fan-out probe.
(import :gerbil-ascent/program/api
        (prefix-in :clan/poo/graph/schedule graph.)
        (only-in :tao3k/kontinuum/compiler/contract-decoder/objects
                 plan-dsl-parser parse-plan-source project-plan-poo validate-plan-poo)
        (only-in :gerbil-parser/src/runtime/lexer lex-source)
        (only-in :gerbil-parser/src/runtime/token token-kind)
        (only-in :gerbil-parser/src/runtime/machine parser-machine-runtime)
        (only-in :gerbil-parser/src/runtime/lr-parser lr-initial-checkpoint
                 lr-checkpoint-advance-shifts lr-checkpoint-prefix-snapshot
                 lr-prefix-snapshot-rebind lr-checkpoint-resume))

;; Name, ID, quote dependency and budget. The changed quote crosses only B's limit.
(def branches '((a 1 q 300) (b 2 q 200) (c 3 r 200)))
(def (prefix branch)
  (string-append "plan { budget = " (number->string (cadddr branch)) "; "))
(def (source branch cost)
  (string-append (prefix branch) "step book = " (number->string cost) "; }"))
(def (valid? branch cost)
  (null? (validate-plan-poo (project-plan-poo (parse-plan-source (source branch cost))))))
(def (tokens text)
  (filter (lambda (token) (not (eq? (token-kind token) 'whitespace)))
          (lex-source plan-dsl-parser text)))
(def runtime (parser-machine-runtime plan-dsl-parser))
(def (checkpoint branch)
  (let* ((old (tokens (source branch 180)))
         (count (length (tokens (prefix branch)))))
    (let-values (((status state)
                  (lr-checkpoint-advance-shifts (lr-initial-checkpoint runtime old) count)))
      (unless (eq? status 'checkpoint) (error "missing clause boundary" branch status))
      (cons count (lr-checkpoint-prefix-snapshot state)))))

(def program
  (relational-program
   (relation candidate (branch) '())
   (relation budget (branch amount) '())
   (relation changed_price (amount) '())
   (relation invalid (branch))
   (relation preferred (branch quote) '())
   (relation backup (branch quote) '())
   (relation eligible (branch quote))
   (rule (invalid ?b) (candidate ?b) (budget ?b ?limit) (changed_price ?p)
         (where (< ?limit ?p)))
   (rule (eligible ?b ?q) (preferred ?b ?q) (not (invalid ?b)))
   (rule (eligible ?b ?q) (backup ?b ?q))
   (limits 32 128 512)))
(def session (relational-open-program-session program))
(def graph
  (graph.schedule
   (graph.declaration/rows '(q r a b c) '#(() () (q) (q) (r))
     (lambda _ (error "dependency lookup forced a business value")))))
(def snapshots (map checkpoint branches))
(def event (read))
(unless (equal? event '(price-changed 1 q 180 240)) (error "unexpected quoted fact" event))
(def touches? (graph.schedule-invalidate! graph (graph.schedule-invalidation graph) (list (caddr event))))
(def candidates (filter (lambda (b) (touches? (car b))) branches))
(unless (equal? (map car candidates) '(a b)) (error "incorrect inverse lookup"))
(relational-program-transaction! session
  (list (cons 'candidate (map (lambda (b) (list (cadr b))) candidates))
        (cons 'budget (map (lambda (b) (list (cadr b) (cadddr b))) branches))
        '(preferred (1 1) (2 1) (3 2))
        '(backup (1 3) (2 3) (3 3))
        (cons 'changed_price '((180)))))
(unless (null? (relational-program-query (relational-program-session-run session) 'invalid))
  (error "old fact rejected an initial plan"))
(def current-price (list-ref event 4))
(relational-program-transaction! session (list (list 'changed_price (list current-price))))
(def result (relational-program-session-run session))
(def selected (map car (relational-program-query result 'invalid)))
(def eligible (relational-program-query result 'eligible))
(def oracle
  (map cadr (filter (lambda (b) (not (valid? b (if (eq? (caddr b) (caddr event)) current-price 180)))) branches)))
(unless (and (equal? selected oracle) (equal? selected '(2))) (error "wrong branches" selected oracle))
(for-each
  (lambda (branch saved)
    (when (memv (cadr branch) selected)
      (let* ((repaired (tokens (source branch 190)))
             (state (lr-prefix-snapshot-rebind (cdr saved) repaired (list-tail repaired (car saved)))))
        (let-values (((restored tail) (lr-checkpoint-resume state))
                     ((fresh fresh-tail) (lr-checkpoint-resume (lr-initial-checkpoint runtime repaired))))
          (unless (and (equal? restored fresh) (null? tail) (null? fresh-tail) (valid? branch 190))
            (error "resumed parse disagrees with fresh parse or contract" branch))))))
  branches snapshots)
(write (list 'repair (cadr event) (map (lambda (id) (list id 190)) selected) eligible))
(newline)
