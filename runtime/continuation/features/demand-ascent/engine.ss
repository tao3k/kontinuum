;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Embedded `:gerbil-ascent` Semi-Naive Datalog Demand Bridge for Parked
;;; Delimited Continuations (`runtime/continuation/features/demand-ascent/engine.ss`, Scope A).
;;;
;;; Ingests zero-resume `registry-export-ascent-edb` projections directly into a
;;; compiled, lazily cached `:gerbil-ascent` program:
;;;   1. `dirty_fact(f)`           — transitive closure over cyclic `dep_edge`
;;;   2. `affected_cont(k)`        — `cont_read(k,f) ∧ dirty_fact(f)` OR `cont_opaque(k)`
;;;   3. `immune_cont(k)`          — stratified negation `(not (affected_cont k))`
;;;   4. `frontier_closed_cont(k)` — `(not (cont_opaque k))` ∧ all reads in `closed_fact`
;;;
;;; Typed AOT module: ZERO `Any`/`:t`, ZERO `(thread-sleep!`, ZERO umbrella `csrc/ffi`.

(import :std/interface
        :gerbil-ascent/program/api
        :tao3k/kontinuum/runtime/continuation/control-sync-governor
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/reasoning/temporal-causality/store
        "./types.ss")

(export (struct-out cont-ascent-demand-report)
        ascent-analyze-parked-continuations
        invalidation-decisions->json-hash
        invalidate-continuations-from-fact-response!
        fact-store-retract-and-invalidate-continuations!
        (struct-out runtime-continuation-demand-ascent-adapter)
        make-continuation-demand-ascent-iface)

(def (%make-cont-demand-datalog-program)
  (relational-program
   ;; Base EDB relations (projected from `registry-export-ascent-edb`)
   (relation cont_live (kid) '())
   (relation cont_read (kid fid) '())
   (relation cont_opaque (kid) '())
   (relation dep_edge (src dst) '())        ;; `src` derives/supports `dst` (may be cyclic)
   (relation retracted_fact (fid) '())
   (relation any_retraction (flag) '())     ;; `(1)` when at least one fact retracted
   (relation closed_fact (fid) '())

   ;; Derived IDB relations
   (relation dirty_fact (fid))
   (relation affected_cont (kid))
   (relation immune_cont (kid))
   (relation unclosed_read (kid))
   (relation frontier_closed_cont (kid))

   ;; 1. Transitive retraction reachability (handles arbitrary cyclic derivation graphs)
   (rule (dirty_fact ?f)
     (retracted_fact ?f))
   (rule (dirty_fact ?dst)
     (dirty_fact ?src)
     (dep_edge ?src ?dst))

   ;; 2. Affected parked continuations (`cone(f)` + conservative `opaque-top?` widening!)
   (rule (affected_cont ?k)
     (cont_read ?k ?f)
     (dirty_fact ?f))
   (rule (affected_cont ?k)
     (cont_opaque ?k)
     (any_retraction 1))

   ;; 3. Stratified-negation immune siblings (zero-disturbance!)
   (rule (immune_cont ?k)
     (cont_live ?k)
     (not (affected_cont ?k)))

   ;; 4. Stratified-negation frontier closure (`closed-world` Thm 5: requires `not cont_opaque`)
   (rule (unclosed_read ?k)
     (cont_read ?k ?f)
     (not (closed_fact ?f)))
   (rule (frontier_closed_cont ?k)
     (cont_live ?k)
     (not (cont_opaque ?k))
     (not (unclosed_read ?k)))

   (limits 2048 16384 65536)))

(def %cont-ascent-cache
  (create-oracle-session-cache 'kont-cont-ascent-prog %make-cont-demand-datalog-program))

(def (%open-cont-demand-session!)
  (oracle-cache-open-session! %cont-ascent-cache relational-open-program-session))

(def (%sort-fixnums (xs : :list)) => :list
  (let lp ((rest xs :- :list) (acc '() :- :list))
    => :list
    (if (null? rest)
      acc
      (let ((x (:- (car rest) :fixnum)))
        (lp (cdr rest)
            (let ins ((ys acc :- :list))
              => :list
              (cond
               ((null? ys) (list x))
               ((fx= x (:- (car ys) :fixnum)) ys)
               ((fx< x (:- (car ys) :fixnum)) (cons x ys))
               (else (cons (car ys) (ins (cdr ys)))))))))))

;;; Run live semi-naive `:gerbil-ascent` over all currently parked continuations
;;; in `reg` without resuming a single continuation!
;;; `deriv-edges` is a list of `(src . dst)` pairs.
(def (ascent-analyze-parked-continuations (reg : continuation-registry)
                                          (retracted-facts : :list := '())
                                          (closed-facts : :list := '())
                                          (deriv-edges : :list := '()))
  => cont-ascent-demand-report
  (let* ((edb       (registry-export-ascent-edb reg))
         (live-raw  (:- (cdr (assq 'cont_live edb)) :list))
         (read-raw  (:- (cdr (assq 'cont_read edb)) :list))
         (opaq-raw  (:- (cdr (assq 'cont_opaque edb)) :list))
         (fact->num (make-hash-table))
         (num->fact (make-hash-table))
         (next-fid  1)
         (intern-fact!
          (lambda (fk)
            (or (hash-get fact->num fk)
                (let ((n next-fid))
                  (set! next-fid (fx+ n 1))
                  (hash-put! fact->num fk n)
                  (hash-put! num->fact n fk)
                  n))))
         (live-rows (map (lambda (r) (list (:- (car r) :fixnum))) live-raw))
         (read-rows (map (lambda (r) (list (:- (car r) :fixnum) (intern-fact! (cadr r)))) read-raw))
         (opaq-rows (map (lambda (r) (list (:- (car r) :fixnum))) opaq-raw))
         (edge-rows (map (lambda (ed) (list (intern-fact! (car ed)) (intern-fact! (cdr ed)))) deriv-edges))
         (ret-rows  (map (lambda (f) (list (intern-fact! f))) retracted-facts))
         (any-rows  (if (pair? retracted-facts) '((1)) '()))
         (cls-rows  (map (lambda (f) (list (intern-fact! f))) closed-facts))
         (edb-cnt   (fx+ (length live-rows) (length read-rows) (length opaq-rows)
                         (length edge-rows) (length ret-rows) (length any-rows) (length cls-rows)))
         (sess      (%open-cont-demand-session!)))
    (relational-program-transaction!
      sess
      `((cont_live      . ,live-rows)
        (cont_read      . ,read-rows)
        (cont_opaque    . ,opaq-rows)
        (dep_edge       . ,edge-rows)
        (retracted_fact . ,ret-rows)
        (any_retraction . ,any-rows)
        (closed_fact    . ,cls-rows)))
    (let* ((res   (relational-program-session-run sess))
           (q-ids (lambda (rel)
                    (%sort-fixnums
                      (map (lambda (row) (:- (car row) :fixnum))
                           (relational-program-query res rel)))))
           (dirty (map (lambda (row) (hash-get num->fact (:- (car row) :fixnum)))
                       (relational-program-query res 'dirty_fact))))
      (make-cont-ascent-demand-report
        dirty
        (q-ids 'affected_cont)
        (q-ids 'immune_cont)
        (q-ids 'frontier_closed_cont)
        (%sort-fixnums (map (lambda (r) (:- (car r) :fixnum)) opaq-rows))
        edb-cnt))))

(def (%dedup-strings (xs : :list)) => :list
  (let lp ((rest xs) (acc '() :- :list))
    => :list
    (cond
     ((null? rest) (reverse acc))
     ((and (string? (car rest)) (not (member (car rest) acc)))
      (lp (cdr rest) (cons (car rest) acc)))
     (else (lp (cdr rest) acc)))))

(def (%extract-fact-invalidation-roots (fact-id : :string)
                                       (resp :~ hash-table?)
                                       (valid? : :boolean)
                                       supersedes)
  => :list
  (let* ((plan    (hash-get resp "invalidation_plan"))
         (derived (if (and (hash-table? plan)
                           (list? (hash-get plan "affected_conclusion_identities")))
                    (:- (hash-get plan "affected_conclusion_identities") :list)
                    '()))
         (raw '()))
    (when (not valid?)
      (set! raw (cons (canon-fact-id fact-id) raw)))
    (when (and (string? supersedes) (fx> (string-length supersedes) 0))
      (set! raw (cons (canon-fact-id supersedes) raw)))
    (when (pair? derived)
      (set! raw (append (reverse raw) derived))
      (set! raw (reverse raw)))
    (%dedup-strings (reverse raw))))

;;; Serialize `registry-invalidate-facts!` or `registry-invalidate-facts-fast!`
;;; results into a wire-clean JSON hash suitable for HTTP `/v1/chat/completions`
;;; (`kontinuum.continuation_invalidations`) and inline `fact_updates` receipts.
;;; `immune` may be an integer count (`O(1)` fast path) or a list of immune IDs.
(def (invalidation-decisions->json-hash (roots : :list)
                                       (decisions : :list)
                                       immune
                                       (mode : :symbol))
  (hash ("mode" (symbol->string mode))
        ("roots" roots)
        ("affected_count" (length decisions))
        ("immune_count" (if (fixnum? immune) immune (length (:- immune :list))))
        ("decisions"
         (map (lambda (item)
                (using (d item :- invalidation-decision)
                  (hash ("cont_id" d.cont-id)
                        ("branch_id" (cond ((or (string? d.branch-id) (integer? d.branch-id)) d.branch-id)
                                           ((symbol? d.branch-id) (symbol->string d.branch-id))
                                           (else #f)))
                        ("action" (symbol->string d.action))
                        ("p_min" d.p-min)
                        ("barrier_floor" d.barrier-floor)
                        ("qsa_complete_blocks" d.qsa-complete-blocks)
                        ("qsa_tail_tokens" d.qsa-tail-tokens)
                        ("marked_dirty" d.marked-dirty?)
                        ("aborted" d.aborted?)
                        ("opaque_top" d.opaque-top?))))
              decisions))))

;;; Propagate an already-persisted `fact-store-upsert!` response into `reg`
;;; whenever the update retracts (`valid? = #f`), supersedes an older fact, or
;;; produces non-empty TMS `affected_conclusion_identities`. Returns `#f` for
;;; pure additive inserts with no invalidated roots.
(def (invalidate-continuations-from-fact-response! (reg : continuation-registry)
                                                   (fact-id : :string)
                                                   (resp :~ hash-table?)
                                                   (valid? : :boolean := #f)
                                                   (supersedes #f)
                                                   (auto-abort? : :boolean := #f))
  (let ((roots (%extract-fact-invalidation-roots fact-id resp valid? supersedes)))
    (if (null? roots)
      #f
      (let-values (((decisions immune-count mode)
                    (registry-invalidate-facts-fast! reg roots auto-abort?)))
        (invalidation-decisions->json-hash roots decisions immune-count mode)))))

;;; Bridge live bi-temporal `fact-store` retraction directly into `continuation-registry`:
;;; computes upstream TMS reverse-dependency closure, persists the retraction in `fs`,
;;; and atomically flips `dirty = 1` on affected parked continuations via 60-bit CAS!
;;; Returns `(values fact-resp decisions immune-ids mode)`.
(def (fact-store-retract-and-invalidate-continuations! (fs : fact-store)
                                                       (reg : continuation-registry)
                                                       (fact-id : :string)
                                                       (auto-abort? : :boolean := #f)
                                                       (valid-time #f)
                                                       (knowledge-time #f))
  (let* ((canon (canon-fact-id fact-id))
         (resp  (fact-store-upsert! fs canon #f #f #f valid-time knowledge-time))
         (roots (%extract-fact-invalidation-roots canon resp #f #f)))
    (let-values (((decisions immune mode)
                  (registry-invalidate-facts! reg roots auto-abort?)))
      (values resp decisions immune mode))))

(defstruct runtime-continuation-demand-ascent-adapter () final: #t)

(defmethod {analyze-parked runtime-continuation-demand-ascent-adapter}
  (lambda (_self reg retracted-facts closed-facts deriv-edges)
    (ascent-analyze-parked-continuations reg retracted-facts closed-facts deriv-edges)))

(defmethod {decisions->json-hash runtime-continuation-demand-ascent-adapter}
  (lambda (_self roots decisions immune mode)
    (invalidation-decisions->json-hash roots decisions immune mode)))

(defmethod {invalidate-from-fact-response! runtime-continuation-demand-ascent-adapter}
  (lambda (_self reg fact-id resp valid? supersedes auto-abort?)
    (invalidate-continuations-from-fact-response! reg fact-id resp valid? supersedes auto-abort?)))

(defmethod {retract-and-invalidate! runtime-continuation-demand-ascent-adapter}
  (lambda (_self fs reg fact-id auto-abort? valid-time knowledge-time)
    (fact-store-retract-and-invalidate-continuations! fs reg fact-id auto-abort? valid-time knowledge-time)))

(def (make-continuation-demand-ascent-iface)
  (ContinuationDemandAscentIface (make-runtime-continuation-demand-ascent-adapter)))
