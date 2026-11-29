;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Resident owner of published plans. Only the serving actor has the other
;;; end of these pipes. Checkpoints and POO objects never cross the wire.
(import (only-in :clan/poo/object .o .@)
        (prefix-in :clan/poo/graph/schedule graph.)
        :gerbil-ascent/program/scheme-language
        (only-in :gerbil-parser/src/runtime/lexer lex-source)
        (only-in :gerbil-parser/src/runtime/token token-kind)
        (only-in :gerbil-parser/src/runtime/machine parser-machine-runtime)
        (only-in :gerbil-parser/src/runtime/lr-parser lr-initial-checkpoint
                 lr-checkpoint-advance-shifts lr-checkpoint-prefix-snapshot
                 lr-prefix-snapshot-rebind lr-checkpoint-resume)
        (only-in :tao3k/kontinuum/compiler/contract-decoder/objects plan-dsl-parser)
        :std/encoding/json)

(def json-options (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
(def (send! obj) (displayln (json->string obj)) (force-output))
(def (receive!) (string->json (read-line) json-options))
(defstruct rejection (status message))
(def (reject status message) (raise (make-rejection status message)))
(def (field obj key) (and (hash-table? obj) (hash-get obj key)))
(def (name? name) (and (string? name) (<= 1 (string-length name) 128)))
(def (amount? n) (and (exact-integer? n) (<= 1 n 1000)))

;; Numeric ordinals are private to a plan. Each candidate supplies the two
;; policy prices and its last published choice (1 = preferred, 2 = backup).
(def policy
  (relational-program
   (relation options (branch cap primary backup) '())
   (relation published (branch choice) '())
   (relation primary_over (branch))
   (relation backup_over (branch))
   (relation allowed (branch choice))
   (relation changed (branch choice))
   (rule (primary_over ?b) (options ?b ?limit ?p ?s) (where (< ?limit ?p)))
   (rule (backup_over ?b) (options ?b ?limit ?p ?s) (where (< ?limit ?s)))
   (rule (allowed ?b 1) (options ?b ?limit ?p ?s) (not (primary_over ?b)))
   (rule (allowed ?b 2) (primary_over ?b) (not (backup_over ?b)))
   (rule (changed ?b ?q) (allowed ?b ?q) (not (published ?b ?q)))
   (limits 512 512 1024)))

(def machine (parser-machine-runtime plan-dsl-parser))
(def (tokens source)
  (filter (lambda (t) (not (eq? (token-kind t) 'whitespace)))
          (lex-source plan-dsl-parser source)))

;; The public authorization observes supplier identity and a ceiling. Keep
;; the exact market price out of both the LR prefix and the published clause.
(def (capture-prefix budget)
  (def prefix (string-append "plan { budget = " (number->string budget) "; "))
  (def ts (tokens prefix))
  (let-values (((status state)
                (lr-checkpoint-advance-shifts (lr-initial-checkpoint machine ts) (length ts))))
    (unless (eq? status 'checkpoint) (error "missing budget boundary" status))
    (.o text: prefix shifts: (length ts) snapshot: (lr-checkpoint-prefix-snapshot state))))

(def (parse-choice! branch ordinal)
  (def cut (.@ branch cut))
  (def source
    (string-append (.@ cut text) "step offer" (number->string ordinal) " = "
                   (number->string (.@ branch cap)) "; }"))
  (def ts (tokens source))
  (let-values (((root rest)
                (lr-checkpoint-resume
                 (lr-prefix-snapshot-rebind (.@ cut snapshot) ts
                                            (list-tail ts (.@ cut shifts))))))
    (unless (and root (null? rest)) (error "incomplete authorization" source))))

(def (make-policy-plan id prices clauses)
  (unless (and (hash-table? prices) (<= 1 (hash-length prices) 256)
               (list? clauses) (<= 1 (length clauses) 128))
    (reject 400 "provide 1..256 quotes and 1..128 clauses"))
  (def fact-keys (make-hash-table))
  (def fact-ordinals (make-hash-table))
  (def inverse (make-hash-table-eq))
  (def branches (make-hash-table-eq))
  (def names (make-hash-table))
  (hash-for-each
   (lambda (name price)
     (unless (and (name? name) (amount? price)) (reject 400 "invalid quote name or price"))
     (hash-put! fact-keys name (gensym 'quote))
     (hash-put! fact-ordinals name (1+ (hash-length fact-ordinals)))) prices)
  (def ordered
    (map (lambda (spec)
           (def name (field spec "id"))
           (def preferred (field spec "preferred"))
           (def backup (field spec "fallback"))
           (def budget (field spec "budget"))
           (unless (and (name? name) (not (hash-key? names name))
                        (amount? budget) (name? preferred) (hash-key? prices preferred)
                        (or (not backup) (and (name? backup) (hash-key? prices backup)
                                              (not (equal? preferred backup)))))
             (reject 400 "invalid clause, duplicate id or unknown supplier"))
           (hash-put! names name #t)
           (let* ((key (gensym 'clause)) (index (hash-length names))
                  (branch (.o clause-id: name ordinal: index
                              first-quote: preferred second-quote: backup cap: budget
                              cut: (capture-prefix budget))))
             (hash-put! branches key branch)
             (for-each (lambda (q)
                         (let (f (hash-ref fact-keys q))
                           (hash-put! inverse f (cons key (hash-ref inverse f '())))))
                       (if backup (list preferred backup) (list preferred)))
             key)) clauses))
  ;; Materialize fact -> reader edges once. schedule-reads then returns the
  ;; entire indexed bucket without a membership test on unrelated clauses.
  (def keys (append ordered (hash-values fact-keys)))
  (def readers
    (graph.schedule
     (graph.declaration/rows keys
       (list->vector (map (lambda (k) (reverse (hash-ref inverse k '()))) keys))
       (lambda _ (error "dependency lookup forced a clause")))))
  (.o plan-id: id reader-graph: readers fact-nodes: fact-keys fact-ordinals-map: fact-ordinals
      clause-table: branches clause-keys: ordered session: (relational-open-program-session policy)
      revisions: (make-hash-table-eqv) events: (make-hash-table)))

(def (stage plan prices candidates previous)
  (def (branch k) (hash-ref (.@ plan clause-table) k))
  (def options
    (map (lambda (k)
           (let (b (branch k))
             (list (.@ b ordinal) (.@ b cap) (hash-ref prices (.@ b first-quote))
                   (if (.@ b second-quote) (hash-ref prices (.@ b second-quote)) 1001)))) candidates))
  (def published
    (if previous
      (map (lambda (k)
             (let* ((b (branch k)) (row (hash-ref (.@ previous results) (.@ b clause-id))))
               (list (.@ b ordinal)
                     (if (equal? (hash-ref row "quote") (.@ b first-quote)) 1 2)))) candidates)
      '()))
  (def session (.@ plan session))
  (relational-program-transaction! session
    (list (cons 'options options) (cons 'published published)))
  (def run (relational-program-session-run session))
  (unless (= (length candidates) (length (relational-program-query run 'allowed)))
    (reject 409 "a clause has no affordable authorized supplier"))
  (def changes (make-hash-table-eqv))
  (for-each (lambda (r) (hash-put! changes (car r) (cadr r)))
            (relational-program-query run 'changed))
  (filter-map
   (lambda (k)
     (let* ((b (branch k)) (choice (hash-get changes (.@ b ordinal))))
       (and choice
            (let (q (if (= choice 1) (.@ b first-quote) (.@ b second-quote)))
              (parse-choice! b (hash-ref (.@ plan fact-ordinals-map) q))
              (hash ("id" (.@ b clause-id)) ("quote" q) ("budget" (.@ b cap))))))) candidates))

(def (public plan rev)
  (hash ("plan_id" (.@ plan plan-id)) ("revision" (.@ rev version)) ("quotes" (.@ rev quotes))
        ("clauses" (.@ rev results)) ("readers" (.@ rev candidate-names))
        ("changed_clauses" (.@ rev changed)) ("tool_calls" (.@ rev tool-calls))))

(def (publish! plan prices candidates previous)
  (def work (stage plan prices candidates previous))
  (def number (if previous (1+ (.@ previous version)) 1))
  (send! (hash ("op" (if previous "resume" "start")) ("plan_id" (.@ plan plan-id))
               ("revision" number) ("work" work)))
  (def reply (receive!))
  (def rows (if previous (hash-copy (.@ previous results)) (make-hash-table)))
  (def results (hash-ref reply "results"))
  (unless (= (length results) (length work)) (error "missing clause acknowledgements"))
  (for-each (lambda (spec row)
              (unless (and (equal? (field spec "id") (field row "id"))
                           (equal? (field row "quote") (field spec "quote"))
                           (= number (field row "checkpoint_revision")))
                (error "invalid clause acknowledgement"))
              (hash-put! rows (field row "id") row)) work results)
  (def rev (.o version: number quotes: prices results: rows
               candidate-names: (map (lambda (k) (.@ (hash-ref (.@ plan clause-table) k) clause-id)) candidates)
               changed: (map (cut field <> "id") work) tool-calls: (hash-ref reply "tool_calls")))
  (hash-put! (.@ plan revisions) number rev)
  rev)

(def plans (make-hash-table))
(def (dispatch req)
  (def op (field req "action"))
  (def id (field req "id"))
  (def body (field req "body"))
  (if (equal? op "create")
    (let* ((prices (field body "quotes"))
           (plan (make-policy-plan id prices (field body "clauses")))
           (first (publish! plan prices (.@ plan clause-keys) #f)))
      (hash-put! plans id plan)
      (public plan first))
    (let (plan (hash-get plans id))
      (unless plan (reject 404 "unknown plan"))
      (def revisions (.@ plan revisions))
      (def head (hash-length revisions))
      (cond
       ((equal? op "read")
        (let (rev (hash-get revisions (or (field body "revision") head)))
          (unless rev (reject 404 "unknown revision"))
          (public plan rev)))
       ((equal? op "close")
        (send! (hash ("op" "close") ("plan_id" id)))
        (receive!)
        (hash-remove! plans id)
        (hash ("closed" id)))
       (else
        (def event (field body "event_id"))
        (def base (field body "base_revision"))
        (def fact (field body "fact"))
        (def price (field body "price"))
        (unless (and (name? event) (exact-integer? base) (> base 0)
                     (name? fact) (amount? price)) (reject 400 "invalid fact update"))
        (def signature (list base fact price))
        (def seen (hash-get (.@ plan events) event))
        (cond
         (seen (unless (equal? signature (car seen)) (reject 409 "event_id already used"))
               (public plan (cdr seen)))
         ((not (= base head)) (reject 409 "stale base_revision"))
         (else
          (def key (hash-get (.@ plan fact-nodes) fact))
          (unless key (reject 404 "unknown quote"))
          (def prior (hash-ref revisions head))
          (def prices (hash-copy (.@ prior quotes)))
          (hash-put! prices fact price)
          (def candidates ((graph.schedule-reads (.@ plan reader-graph)) key))
          (def next (publish! plan prices candidates prior))
          (hash-put! (.@ plan events) event (cons signature next))
          (public plan next))))))))

(let loop ()
  (let (line (read-line))
    (unless (eof-object? line)
      (with-catch
       (lambda (e)
         (if (rejection? e)
           (send! (hash ("status" (rejection-status e))
                        ("body" (hash ("error" (rejection-message e))))))
           (raise e)))
       (lambda ()
         (send! (hash ("status" 200) ("body" (dispatch (string->json line json-options)))))))
      (loop))))
