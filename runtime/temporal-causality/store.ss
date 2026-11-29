;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Modules.temporal-causality` (`store.ss`)
;;;
;;; Live Resident POO-Style Indexed Bi-Temporal Fact Store, Selective Mid-Flight
;;; Branch Invalidation Engine, Bi-Temporal Causal Cone Dirtiness Evaluator, and
;;; Monotonic Idempotent External-Write Ledger.
;;;
;;; Pure domain module — zero HTTP or JSON-library coupling. Transport gateways
;;; (`server/http-gateway/`) wrap these operations thinly.
;;;
;;; Formally aligned with:
;;;   - `dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt`
;;;   - `dev/proofs/lean/ContinuationKV.lean`
;;;   - `dev/proofs/lean/MarlinCausalBypass.lean`

(export (struct-out fact-entry)
        (struct-out write-receipt)
        (struct-out fact-store)
        make-live-fact-store
        canon-fact-id
        canon-dep-key
        fact-store-upsert!
        fact-store-get
        fact-store-bind-req-dep!
        fact-store-unbind-req!
        fact-store-check-snapshot!
        fact-store-live-valid-quotes
        fact-store-commit-write!
        fact-store-list-facts
        fact-store-retracted-ids
        fact-store-list-writes
        fact-store-write-count
        fact-store-epoch
        fact-store-temporal-log-snapshot
        event-invalidates-since?
        temporal-cone-dirty?
        fact-store-cone-dirty?
        fact-store-reset!)

(def (%now-ms)
  => :integer
  (:- (inexact->exact (floor (* (time->seconds (current-time)) 1000.0))) :integer))

(defstruct fact-entry
  ((id      :  :string)
   (version :- :fixnum)
   (valid?  :- :boolean)
   (price   :? :real)
   (label   :? :string))
  final: #t)

(defstruct write-receipt
  ((write-id     :  :string)
   (request-id   :  :string)
   (session-id   :? :string)
   (tool         :  :string)
   (fact-id      :? :string)
   (committed-ms :  :integer)
   (arguments    :  :t))
  final: #t)

(defstruct fact-store
  ((mu                      :- :mutex)
   (facts                   :~ hash-table?)
   (rev-deps                :~ hash-table?)
   (req-deps                :~ hash-table?)
   (writes                  :~ hash-table?)
   (write-order             :- :list)
   (mutation-count          :- :fixnum)
   (selective-invalidations :- :fixnum)
   (temporal-log            :- :list))
  final: #t)

(def (canon-fact-id (fid : :string))
  => :string
  (let* ((n (string-length fid))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (string-set! out i (char-upcase (string-ref fid i)))
        (lp (fx+ i 1))))
    out))

(def (canon-dep-key k)
  => :string
  (cond
   ((string? k) (canon-fact-id k))
   ((fixnum? k) (number->string k))
   ((integer? k) (number->string k))
   (else "")))

(def (make-live-fact-store)
  => fact-store
  (make-fact-store
    (make-mutex 'kont-fact-store)
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    '()
    0
    0
    '()))

(def (fact-store-get (fs : fact-store) (fid : :string))
  => (Maybe fact-entry)
  (using (s fs :- fact-store)
    (let ((key (canon-fact-id fid)))
      (mutex-lock! s.mu)
      (let ((e (hash-get s.facts key)))
        (mutex-unlock! s.mu)
        (if e (:- e fact-entry) #f)))))

(def (fact-entry->hash (e : fact-entry) (dep-count : :fixnum))
  (using (fe e :- fact-entry)
    (let ((ht (hash ("id" fe.id)
                    ("version" fe.version)
                    ("valid" fe.valid?)
                    ("active_dependents" dep-count))))
      (when fe.price
        (hash-put! ht "price" fe.price))
      (when fe.label
        (hash-put! ht "label" fe.label))
      ht)))

(def (write-receipt->hash (w : write-receipt))
  (using (wr w :- write-receipt)
    (let ((ht (hash ("write_id" wr.write-id)
                    ("request_id" wr.request-id)
                    ("tool" wr.tool)
                    ("committed_ms" wr.committed-ms))))
      (when wr.session-id
        (hash-put! ht "session_id" wr.session-id))
      (when wr.arguments
        (hash-put! ht "arguments" wr.arguments))
      (when wr.fact-id
        (hash-put! ht "fact_id" wr.fact-id))
      ht)))

(def (fact-invalidates-branch? (valid? : :boolean) (price :? :real) (max-budget :? :real))
  => :boolean
  (or (not valid?)
      (and price max-budget (> price max-budget) #t)))

(def (fact-store-bind-req-dep! (fs : fact-store)
                               (req-id : :string)
                               (fid : :string)
                               (max-budget :? :real)
                               (on-invalidate! : :procedure))
  => :fixnum
  (using (s fs :- fact-store)
    (let ((key (canon-fact-id fid)))
      (mutex-lock! s.mu)
      (let* ((existing (hash-get s.facts key))
             (ver (if existing (fact-entry-version (:- existing fact-entry)) 0))
             (cur-rdeps (or (hash-get s.req-deps req-id) '()))
             (already? (assoc key cur-rdeps)))
        (unless already?
          (hash-put! s.req-deps req-id (cons (cons key ver) cur-rdeps))
          (let* ((cur-rev (or (hash-get s.rev-deps key) '()))
                 (entry (vector req-id on-invalidate! max-budget)))
            (hash-put! s.rev-deps key (cons entry cur-rev))))
        (mutex-unlock! s.mu)
        ver))))

(def (fact-store-unbind-req! (fs : fact-store) (req-id : :string))
  => :void
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((fids (hash-get s.req-deps req-id)))
      (when (pair? fids)
        (for-each
          (lambda (pair)
            (let* ((key (car pair))
                   (rev (or (hash-get s.rev-deps key) '()))
                   (kept (let lp ((xs rev :- :list) (acc '() :- :list))
                           => :list
                           (if (null? xs) (reverse acc)
                             (let ((v (car xs)))
                               (lp (cdr xs)
                                   (if (string=? (vector-ref v 0) req-id)
                                     acc
                                     (cons v acc))))))))
              (if (null? kept)
                (hash-remove! s.rev-deps key)
                (hash-put! s.rev-deps key kept))))
          fids)
        (hash-remove! s.req-deps req-id)))
    (mutex-unlock! s.mu)
    (void)))

(def (live-valid-quotes-locked (s : fact-store) (max-budget :? :real))
  => :list
  (using (st s :- fact-store)
    (let ((out '()))
      (hash-for-each
        (lambda (k (fe :- fact-entry))
          (when (and fe.valid?
                     (fx>= (string-length k) 2)
                     (string=? (substring k 0 2) "Q-")
                     (or (not max-budget) (not fe.price) (<= fe.price max-budget)))
            (set! out (cons fe.id out))))
        st.facts)
      (reverse out))))

(def (fact-store-live-valid-quotes (fs : fact-store) (max-budget :? :real))
  => :list
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((qs (live-valid-quotes-locked s max-budget)))
      (mutex-unlock! s.mu)
      qs)))

;;; Seed or mutate a live bi-temporal fact.
;;; Atomically bumps `factVersion[fid]`, updates `valid?`/`price`, appends any
;;; bi-temporal event to `s.temporal-log`, and selectively invalidates ONLY
;;; active requests in `rev-deps[fid]`.
(def (fact-store-upsert! (fs : fact-store)
                         (fid : :string)
                         (valid? : :boolean)
                         (price :? :real)
                         (label :? :string)
                         (valid-time #f)
                         (knowledge-time #f))
  (using (s fs :- fact-store)
    (let ((key (canon-fact-id fid)))
      (mutex-lock! s.mu)
      (let* ((old (hash-get s.facts key))
             (entry
              (if old
                (using (fe old :- fact-entry)
                  (set! fe.version (fx+ fe.version 1))
                  (set! fe.valid? valid?)
                  (when price (set! fe.price price))
                  (when label (set! fe.label label))
                  fe)
                (let ((created (make-fact-entry key 1 valid? price label)))
                  (hash-put! s.facts key created)
                  created)))
             (new-ver (fact-entry-version entry))
             (cur-price (fact-entry-price entry))
             (deps (or (hash-get s.rev-deps key) '()))
             (affected-ids '())
             (unaffected-ids '()))
        (set! s.mutation-count (fx+ s.mutation-count 1))
        (when (or (fixnum? valid-time) (fixnum? knowledge-time) (not valid?))
          (let ((vt (if (fixnum? valid-time) valid-time s.mutation-count))
                (kt (if (fixnum? knowledge-time) knowledge-time s.mutation-count)))
            (set! s.temporal-log
                  (cons (vector key vt kt (not valid?)) s.temporal-log))))
        (for-each
          (lambda (dep)
            (let ((rid (vector-ref dep 0))
                  (cb (vector-ref dep 1))
                  (max-b (vector-ref dep 2)))
              (when (fact-invalidates-branch? valid? cur-price max-b)
                (set! affected-ids (cons rid affected-ids))
                (set! s.selective-invalidations (fx+ s.selective-invalidations 1))
                (cb key new-ver valid? cur-price
                    (live-valid-quotes-locked s max-b)))))
          deps)
        (hash-for-each
          (lambda (rid _fids)
            (unless (member rid affected-ids)
              (set! unaffected-ids (cons rid unaffected-ids))))
          s.req-deps)
        (let ((resp (hash ("id" key)
                          ("version" new-ver)
                          ("valid" valid?)
                          ("affected_requests" (reverse affected-ids))
                          ("unaffected_active_requests" (reverse unaffected-ids))
                          ("mutation_count" s.mutation-count)
                          ("selective_invalidations_total" s.selective-invalidations)
                          ("temporal_log_len" (length s.temporal-log)))))
          (when (fixnum? valid-time)
            (hash-put! resp "valid_time" valid-time))
          (when (fixnum? knowledge-time)
            (hash-put! resp "knowledge_time" knowledge-time))
          (when cur-price
            (hash-put! resp "price" cur-price))
          (when (fact-entry-label entry)
            (hash-put! resp "label" (fact-entry-label entry)))
          (mutex-unlock! s.mu)
          resp)))))

(def (fact-store-check-snapshot! (fs : fact-store)
                                 (req-id : :string)
                                 (extra-fact-ids :~ (list-of? string?) :- :list)
                                 (max-budget :? :real))
  => :pair
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let* ((bound (or (hash-get s.req-deps req-id) '()))
           (keys (let lp ((xs extra-fact-ids :- :list) (acc (map car bound) :- :list))
                   => :list
                   (if (null? xs) acc
                     (let ((k (canon-fact-id (car xs))))
                       (lp (cdr xs) (if (member k acc) acc (cons k acc))))))))
      (let check ((ks keys :- :list))
        (cond
         ((null? ks)
          (mutex-unlock! s.mu)
          (cons #t #f))
         (else
          (let* ((k (car ks))
                 (fe-raw (hash-get s.facts k)))
            (if (not fe-raw)
              (check (cdr ks))
              (using (fe fe-raw :- fact-entry)
                (let ((obs (assoc k bound)))
                  (cond
                   ((not fe.valid?)
                    (let ((valid-qs (live-valid-quotes-locked s max-budget)))
                      (mutex-unlock! s.mu)
                      (cons #f `((rule . "live_fact_invalidated")
                                 (offending . ,fe.id)
                                 (bans . ,(list fe.id))
                                 (valid-quotes . ,valid-qs)))))
                   ((and fe.price max-budget (> fe.price max-budget))
                    (let ((valid-qs (live-valid-quotes-locked s max-budget)))
                      (mutex-unlock! s.mu)
                      (cons #f `((rule . "live_fact_budget_exceeded")
                                 (offending . ,fe.id)
                                 (bans . ,(list fe.id))
                                 (valid-quotes . ,valid-qs)))))
                   ((and obs (fx> (cdr obs) 0) (not (fx= (cdr obs) fe.version))
                         (not fe.valid?))
                    (let ((valid-qs (live-valid-quotes-locked s max-budget)))
                      (mutex-unlock! s.mu)
                      (cons #f `((rule . "live_fact_stale_version")
                                 (offending . ,fe.id)
                                 (bans . ,(list fe.id))
                                 (valid-quotes . ,valid-qs)))))
                   (else
                    (check (cdr ks))))))))))))))

(def (fact-store-commit-write! (fs : fact-store)
                               (write-id : :string)
                               (req-id : :string)
                               (session-id :? :string)
                               (tool : :string)
                               (fact-id :? :string)
                               (arguments #f))
  => :pair
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((existing (hash-get s.writes write-id)))
      (if existing
        (let ((h (write-receipt->hash (:- existing write-receipt))))
          (mutex-unlock! s.mu)
          (cons #f h))
        (let* ((canon-fid (and fact-id (canon-fact-id fact-id)))
               (wr (make-write-receipt write-id req-id session-id tool canon-fid (%now-ms) arguments))
               (h (write-receipt->hash wr)))
          (hash-put! s.writes write-id wr)
          (set! s.write-order (cons write-id s.write-order))
          (mutex-unlock! s.mu)
          (cons #t h))))))

(def (fact-store-list-facts (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((out '()))
      (hash-for-each
        (lambda (k (fe :- fact-entry))
          (let ((dep-n (length (or (hash-get s.rev-deps k) '()))))
            (set! out (cons (fact-entry->hash fe dep-n) out))))
        s.facts)
      (mutex-unlock! s.mu)
      (reverse out))))

(def (fact-store-retracted-ids (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((out '()))
      (hash-for-each
        (lambda (_k (fe :- fact-entry))
          (unless fe.valid?
            (set! out (cons fe.id out))))
        s.facts)
      (mutex-unlock! s.mu)
      out)))

(def (fact-store-list-writes (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((out (map (lambda ((wid :- :string))
                      (write-receipt->hash (:- (hash-get s.writes wid) write-receipt)))
                    (reverse s.write-order))))
      (mutex-unlock! s.mu)
      out)))

(def (fact-store-write-count (fs : fact-store))
  => :fixnum
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((n (length s.write-order)))
      (mutex-unlock! s.mu)
      n)))

(def (fact-store-epoch (fs : fact-store))
  => :fixnum
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((e s.mutation-count))
      (mutex-unlock! s.mu)
      e)))

(def (fact-store-temporal-log-snapshot (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (let ((tlog s.temporal-log))
      (mutex-unlock! s.mu)
      tlog)))

;;; Pure Bi-Temporal Causal Invalidation Predicate (`MarlinCausalBypass.lean`):
;;; An event `(ev-vt, ev-kt)` invalidates evidence sealed at `(sv, sk)` for a
;;; query cut `(qv, qk)` iff `ev-vt <= qv && ev-kt <= qk && (sv < ev-vt || sk < ev-kt)`.
(def (event-invalidates-since? (sv : :fixnum) (sk : :fixnum)
                               (qv : :fixnum) (qk : :fixnum)
                               (ev-vt : :fixnum) (ev-kt : :fixnum))
  => :boolean
  (and (fx<= ev-vt qv)
       (fx<= ev-kt qk)
       (or (fx< sv ev-vt)
           (fx< sk ev-kt))))

;;; Pure check over an explicit list of event vectors `#(key vt kt retracted?)`
;;; or event hashes `{"subject_key"|"id", "valid_time", "knowledge_time"}`.
(def (temporal-cone-dirty? dep-keys
                           (sealed-vt : :fixnum)
                           (sealed-kt : :fixnum)
                           (query-vt : :fixnum)
                           (query-kt : :fixnum)
                           (events : :list))
  => :boolean
  (let ((norm-deps (map canon-dep-key dep-keys)))
    (let lp ((xs events))
      (cond
       ((null? xs) #f)
       (else
        (let ((ev (car xs)))
          (cond
           ((vector? ev)
            (let ((ek (vector-ref ev 0))
                  (ev-vt (vector-ref ev 1))
                  (ev-kt (vector-ref ev 2)))
              (if (and (member ek norm-deps)
                       (event-invalidates-since? sealed-vt sealed-kt query-vt query-kt ev-vt ev-kt))
                #t
                (lp (cdr xs)))))
           ((hash-table? ev)
            (let* ((raw-k (or (hash-get ev "id") (hash-get ev "subject_key")))
                   (ek (canon-dep-key raw-k))
                   (vt-raw (hash-get ev "valid_time"))
                   (kt-raw (hash-get ev "knowledge_time"))
                   (ev-vt (if (fixnum? vt-raw) vt-raw 0))
                   (ev-kt (if (fixnum? kt-raw) kt-raw 0)))
              (if (and (member ek norm-deps)
                       (event-invalidates-since? sealed-vt sealed-kt query-vt query-kt ev-vt ev-kt))
                #t
                (lp (cdr xs)))))
           (else (lp (cdr xs))))))))))

(def (fact-store-cone-dirty? (fs : fact-store)
                             dep-keys
                             (sealed-vt : :fixnum)
                             (sealed-kt : :fixnum)
                             (query-vt : :fixnum)
                             (query-kt : :fixnum))
  => :boolean
  (temporal-cone-dirty? dep-keys sealed-vt sealed-kt query-vt query-kt
                        (fact-store-temporal-log-snapshot fs)))

(def (fact-store-reset! (fs : fact-store) (clear-writes? : :boolean))
  => :void
  (using (s fs :- fact-store)
    (mutex-lock! s.mu)
    (hash-clear! s.facts)
    (set! s.temporal-log '())
    (when clear-writes?
      (hash-clear! s.writes)
      (set! s.write-order '()))
    (mutex-unlock! s.mu)
    (void)))
