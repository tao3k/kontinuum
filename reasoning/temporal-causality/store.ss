;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Modules.temporal-causality` (`store.ss`)
;;;
;;; Live Resident Bi-Temporal Fact Store, Selective Mid-Flight Branch
;;; Invalidation Engine, and Monotonic Idempotent External-Write Ledger,
;;; directly powered by upstream `tao3k/agentic-ai-lab` (ASCENT + POO):
;;;   - `modules/temporal-causality/time/{objects,func,bitemporal-cone}`
;;;   - `modules/temporal-causality/truth-maintenance/{objects,func}`
;;;
;;; Pure domain module — zero HTTP or JSON-library coupling.
;;;
;;; Formally aligned with:
;;;   - `dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt`
;;;   - `dev/proofs/lean/ContinuationKV.lean`
;;;   - `dev/proofs/lean/MarlinCausalBypass.lean`

(import (only-in :clan/poo/object .ref)
        :tao3k/kontinuum/std/ops/completion-gate
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/objects
                 agentic-ai-lab-temporal-instant
                 agentic-ai-lab-temporal-axes)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/func
                 agentic-ai-lab-temporal-compare)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/bitemporal-cone
                 agentic-ai-lab-bitemporal-mutation
                 agentic-ai-lab-bitemporal-cone-assess)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/truth-maintenance/objects
                 agentic-ai-lab-temporal-derivation)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/truth-maintenance/func
                 agentic-ai-lab-temporal-dependency-index
                 agentic-ai-lab-temporal-reverse-dependency-plan)
        "./bitemporal-cone-eval.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export (struct-out fact-entry)
        (struct-out write-receipt)
        (struct-out fact-store)
        default-valid-time-domain
        default-knowledge-time-domain
        normalize-temporal-modality
        make-live-temporal-axes
        temporal-axes->hash
        make-live-fact-store
        canon-fact-id
        canon-dep-key
        fact-store-register-derivation!
        fact-store-reverse-dependency-closure
        fact-store-upsert!
        fact-store-get
        fact-invalidates-branch?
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
        fact-store-assess-bitemporal-cone
        fact-store-cone-dirty?
        fact-store-reset!)

(def default-valid-time-domain "valid-clock")
(def default-knowledge-time-domain "knowledge-clock")

(def (%now-ms)
  => :integer
  (:- (inexact->exact (floor (* (host-clock-now-s) 1000.0))) :integer))

(def (%dedup-strings (xs : :list))
  => :list
  (let ((seen (make-hash-table)))
    (let lp ((rest xs :- :list) (acc '() :- :list))
      => :list
      (if (null? rest)
        (reverse acc)
        (let ((s (car rest)))
          (if (or (not (string? s)) (= (string-length s) 0) (hash-get seen s))
            (lp (cdr rest) acc)
            (begin
              (hash-put! seen s #t)
              (lp (cdr rest) (cons s acc)))))))))

(def (normalize-temporal-modality m)
  => :symbol
  (cond
   ((or (not m) (eq? m 'observed)) 'observed)
   ((eq? m 'declared) 'declared)
   ((eq? m 'inferred) 'inferred)
   ((eq? m 'estimated) 'estimated)
   ((eq? m 'unknown) 'unknown)
   ((string? m)
    (cond
     ((string=? m "observed") 'observed)
     ((string=? m "declared") 'declared)
     ((string=? m "inferred") 'inferred)
     ((string=? m "estimated") 'estimated)
     (else 'unknown)))
   (else 'unknown)))

;;; Construct a real upstream `AgenticAILabTemporalAxes` POO object.
(def (make-live-temporal-axes (identity : :string)
                              (vt : :fixnum)
                              (kt : :fixnum)
                              (vt-domain : :string := default-valid-time-domain)
                              (kt-domain : :string := default-knowledge-time-domain)
                              (vt-modality : :symbol := 'observed)
                              (kt-modality : :symbol := 'observed))
  (let* ((ev (agentic-ai-lab-temporal-instant
               (string-append identity ":vt") vt-domain vt "kontinuum-live" vt-modality))
         (ig (agentic-ai-lab-temporal-instant
               (string-append identity ":kt") kt-domain kt "kontinuum-live" kt-modality)))
    (agentic-ai-lab-temporal-axes identity ev ig #f)))

(def (temporal-axes->hash axes)
  (let ((ev (.ref axes 'event-instant))
        (ig (.ref axes 'ingress-instant)))
    (hash ("identity" (.ref axes 'identity))
          ("valid_time" (.ref ev 'coordinate))
          ("valid_time_domain" (.ref ev 'domain-identity))
          ("valid_time_modality" (symbol->string (.ref ev 'modality)))
          ("knowledge_time" (.ref ig 'coordinate))
          ("knowledge_time_domain" (.ref ig 'domain-identity))
          ("knowledge_time_modality" (symbol->string (.ref ig 'modality))))))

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
  ((mu                      :- :object)
   (facts                   :~ hash-table?)
   (rev-deps                :~ hash-table?)
   (req-deps                :~ hash-table?)
   (writes                  :~ hash-table?)
   (write-order             :- :list)
   (mutation-count          :- :fixnum)
   (selective-invalidations :- :fixnum)
   (temporal-log            :- :list)
   ;; conclusion-id -> list of canonical premise IDs (consumed by upstream TMS index)
   (derivation-premises     :~ hash-table?)
   (invalidated-conclusions :~ hash-table?))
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
    (make-completion-fifo-gate 'kont-fact-store)
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    '()
    0
    0
    '()
    (make-hash-table)
    (make-hash-table)))

(def (%register-derivation-locked! (s : fact-store) (conclusion-id : :string) (premise-ids : :list))
  => :void
  (using (st s :- fact-store)
    (let ((conc (canon-dep-key conclusion-id))
          (norm-ps (%dedup-strings (map canon-dep-key premise-ids))))
      (when (and (fx> (string-length conc) 0) (pair? norm-ps))
        (hash-remove! st.invalidated-conclusions conc)
        (let* ((cur (or (hash-get st.derivation-premises conc) '()))
               (merged (%dedup-strings (append cur norm-ps))))
          (hash-put! st.derivation-premises conc merged))))
    (void)))

(def (fact-store-register-derivation! (fs : fact-store) (conclusion-id : :string) (premise-ids : :list))
  => :void
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (%register-derivation-locked! s conclusion-id premise-ids))
    (void)))

;;; Compute reverse-dependency invalidation plan directly via upstream
;;; `agentic-ai-lab-temporal-dependency-index` +
;;; `agentic-ai-lab-temporal-reverse-dependency-plan`.
;;; Returns `(values affected-conclusions plan-hash)`.
(def (%compute-upstream-tms-plan-locked (s : fact-store)
                                        (changed-keys : :list)
                                        (epoch : :fixnum)
                                        (reason : :string))
  (using (st s :- fact-store)
    (let ((sorted-changed (list-sort string<? (%dedup-strings changed-keys))))
      (if (or (null? sorted-changed) (fx= (hash-length st.derivation-premises) 0))
        (values '()
                (hash ("kind" "agentic-ai-lab.temporal-causality.invalidation-plan")
                      ("changed_subject_identities" sorted-changed)
                      ("affected_conclusion_identities" '())
                      ("scheduled_for_reevaluation_identities" '())
                      ("reason" reason)
                      ("status" "scoped-complete")
                      ("runtime_executed" #f)))
        (let* ((old-cut (string-append "cut:epoch-" (number->string (fxmax 0 (fx- epoch 1)))))
               (new-cut (string-append "cut:epoch-" (number->string epoch)))
               (proj    "projection:kontinuum-live")
               (known-concs st.derivation-premises)
               (derivs '()))
          (hash-for-each
            (lambda (conc premises)
              (let lp ((ps premises) (subjs '()) (cprems '()))
                (if (null? ps)
                  (let* ((s-list (%dedup-strings (reverse subjs)))
                         (c-list (%dedup-strings (reverse cprems)))
                         ;; If a changed base fact is ALSO a registered conclusion, include it
                         ;; in subject-premises too so upstream reverse-dependency-plan triggers.
                         (s-final (if (and (null? s-list) (null? c-list)) (list conc) s-list)))
                    (set! derivs
                          (cons (agentic-ai-lab-temporal-derivation
                                  conc old-cut proj "kontinuum-tms-policy" s-final c-list)
                                derivs)))
                  (let ((p (car ps)))
                    (if (and (hash-get known-concs p) (not (string=? p conc)))
                      (lp (cdr ps) (cons p subjs) (cons p cprems))
                      (lp (cdr ps) (cons p subjs) cprems))))))
            known-concs)
          (let* ((idx  (agentic-ai-lab-temporal-dependency-index
                         (string-append "tms-idx-" (number->string epoch))
                         old-cut proj #t derivs))
                 (plan (agentic-ai-lab-temporal-reverse-dependency-plan
                         idx new-cut proj sorted-changed))
                 (affected (.ref plan 'affected-conclusion-identities))
                 (sched    (.ref plan 'scheduled-for-reevaluation-identities)))
            (values affected
                    (hash ("kind" (symbol->string (.ref plan 'kind)))
                          ("index_identity" (.ref plan 'index-identity))
                          ("index_digest" (.ref plan 'index-digest))
                          ("previous_cut_digest" (.ref plan 'previous-cut-digest))
                          ("revised_cut_digest" (.ref plan 'revised-cut-digest))
                          ("changed_subject_identities" (.ref plan 'changed-subject-identities))
                          ("affected_conclusion_identities" affected)
                          ("scheduled_for_reevaluation_identities" sched)
                          ("status" (symbol->string (.ref plan 'status)))
                          ("trigger" (symbol->string (.ref plan 'trigger)))
                          ("reason" reason)
                          ("runtime_executed" (.ref plan 'runtime-executed?))))))))))

(def (fact-store-reverse-dependency-closure (fs : fact-store) (changed-ids : :list))
  => :list
  (using (s fs :- fact-store)
    (let ((norm (map canon-dep-key changed-ids)))
      (with-completion-fifo-gate s.mu
        
          (let-values (((affected _plan)
                        (%compute-upstream-tms-plan-locked s norm (fx+ s.mutation-count 1) "query")))
            (:- affected :list))))))

(def (fact-store-get (fs : fact-store) (fid : :string))
  => (Maybe fact-entry)
  (using (s fs :- fact-store)
    (let ((key (canon-fact-id fid)))
      (with-completion-fifo-gate s.mu
        
          (let ((e (hash-get s.facts key)))
            (if e (:- e fact-entry) #f))))))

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

(def (%nonfinite-real? v)
  => :boolean
  (and v (or (not (real? v)) (not (finite? v)))))

(def (fact-invalidates-branch? (valid? : :boolean) (price :? :real) (max-budget :? :real))
  => :boolean
  (or (not valid?)
      (%nonfinite-real? price)
      (%nonfinite-real? max-budget)
      (and price max-budget (> price max-budget) #t)))

(def (fact-store-bind-req-dep! (fs : fact-store)
                               (req-id : :string)
                               (fid : :string)
                               (max-budget :? :real)
                               (on-invalidate! : :procedure))
  => :fixnum
  (using (s fs :- fact-store)
    (let ((key (canon-fact-id fid)))
      (with-completion-fifo-gate s.mu
        
          (let* ((existing (hash-get s.facts key))
                 (ver (if existing (fact-entry-version (:- existing fact-entry)) 0))
                 (cur-rdeps (or (hash-get s.req-deps req-id) '()))
                 (already? (assoc key cur-rdeps)))
            (unless already?
              (hash-put! s.req-deps req-id (cons (cons key ver) cur-rdeps))
              (let* ((cur-rev (or (hash-get s.rev-deps key) '()))
                     (entry (vector req-id on-invalidate! max-budget)))
                (hash-put! s.rev-deps key (cons entry cur-rev))))
            ver)))))

(def (fact-store-unbind-req! (fs : fact-store) (req-id : :string))
  => :void
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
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
            (hash-remove! s.req-deps req-id))))
    (void)))

(def (live-valid-quotes-locked (s : fact-store) (max-budget :? :real))
  => :list
  (using (st s :- fact-store)
    (if (%nonfinite-real? max-budget)
      '()
      (let ((out '()))
        (hash-for-each
          (lambda (k (fe :- fact-entry))
            (when (and fe.valid?
                       (string-prefix? "Q-" k)
                       (not (%nonfinite-real? fe.price))
                       (or (not max-budget) (not fe.price) (<= fe.price max-budget)))
              (set! out (cons fe.id out))))
          st.facts)
        (reverse out)))))

(def (fact-store-live-valid-quotes (fs : fact-store) (max-budget :? :real))
  => :list
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (live-valid-quotes-locked s max-budget))))

;;; Seed or mutate a live bi-temporal fact.
;;; Directly delegates transitive reverse-dependency invalidation to upstream
;;; `agentic-ai-lab-temporal-reverse-dependency-plan`, records clock-domain-typed
;;; bi-temporal events in `s.temporal-log`, and selectively invalidates active
;;; requests bound to `fid`, superseded facts, and all derived conclusions.
(def (fact-store-upsert! (fs : fact-store)
                         (fid : :string)
                         (valid? : :boolean)
                         (price :? :real)
                         (label :? :string)
                         (valid-time #f)
                         (knowledge-time #f)
                         (valid-time-domain #f)
                         (knowledge-time-domain #f)
                         (modality #f)
                         (supersedes #f)
                         (derivations #f)
                         (derived-from #f))
  (using (s fs :- fact-store)
    (let ((key (canon-fact-id fid))
          (vt-dom (if (and (string? valid-time-domain) (fx> (string-length valid-time-domain) 0))
                    valid-time-domain
                    default-valid-time-domain))
          (kt-dom (if (and (string? knowledge-time-domain) (fx> (string-length knowledge-time-domain) 0))
                    knowledge-time-domain
                    default-knowledge-time-domain))
          (mod-sym (normalize-temporal-modality modality))
          (sup-key (and (string? supersedes)
                        (fx> (string-length supersedes) 0)
                        (canon-fact-id supersedes)))
          (pending-cbs '()))
      (let ((resp
             (with-completion-fifo-gate s.mu
               
                 (when (list? derived-from)
                   (%register-derivation-locked! s key derived-from))
                 (when (list? derivations)
                   (for-each
                     (lambda (d)
                       (cond
                        ((string? d)
                         (%register-derivation-locked! s d (list key)))
                        ((hash-table? d)
                         (let ((c (hash-get d "conclusion"))
                               (ps (hash-get d "premises")))
                           (when (and (string? c) (list? ps))
                             (%register-derivation-locked! s c ps))))))
                     derivations))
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
                        (changed-subjects (if sup-key (%dedup-strings (list key sup-key)) (list key)))
                        (affected-ids '())
                        (unaffected-ids '()))
                   (if valid?
                     (hash-remove! s.invalidated-conclusions key)
                     (hash-put! s.invalidated-conclusions key #t))
                   (when sup-key
                     (let ((sup-old (hash-get s.facts sup-key)))
                       (if sup-old
                         (using (sfe sup-old :- fact-entry)
                           (set! sfe.version (fx+ sfe.version 1))
                           (set! sfe.valid? #f))
                         (hash-put! s.facts sup-key (make-fact-entry sup-key 1 #f #f #f))))
                     (hash-put! s.invalidated-conclusions sup-key #t))
                   (set! s.mutation-count (fx+ s.mutation-count 1))
                   (let* ((vt (if (fixnum? valid-time) valid-time s.mutation-count))
                          (kt (if (fixnum? knowledge-time) knowledge-time s.mutation-count))
                          (mut-id (string-append "mut-" (number->string s.mutation-count) "-" key))
                          (log-event? (or (fixnum? valid-time) (fixnum? knowledge-time) (not valid?)
                                          valid-time-domain knowledge-time-domain modality sup-key))
                          (propagate-retract? (or (not valid?) (and sup-key #t))))
                     (let-values (((affected-conclusions inv-plan)
                                   (%compute-upstream-tms-plan-locked
                                     s changed-subjects s.mutation-count
                                     (if sup-key "fact-supersession" "premise-delta"))))
                       (when log-event?
                         (set! s.temporal-log
                               (cons (vector key vt kt (not valid?) mut-id vt-dom kt-dom mod-sym mod-sym)
                                     s.temporal-log)))
                       (when sup-key
                         (let ((sup-mut-id (string-append "mut-" (number->string s.mutation-count) "-sup-" sup-key)))
                           (set! s.temporal-log
                                 (cons (vector sup-key vt kt #t sup-mut-id vt-dom kt-dom mod-sym mod-sym)
                                       s.temporal-log))))
                       (for-each
                         (lambda (conc-id)
                           (when propagate-retract?
                             (hash-put! s.invalidated-conclusions conc-id #t)
                             (let ((cfe (hash-get s.facts conc-id)))
                               (when cfe
                                 (using (fe cfe :- fact-entry)
                                   (set! fe.version (fx+ fe.version 1))
                                   (set! fe.valid? #f)))))
                           (when (or log-event? propagate-retract?)
                             (let ((prop-id (string-append "mut-" (number->string s.mutation-count) "-tms-" conc-id)))
                               (set! s.temporal-log
                                     (cons (vector conc-id vt kt propagate-retract? prop-id vt-dom kt-dom mod-sym mod-sym)
                                           s.temporal-log))))
                           (let ((cdeps (or (hash-get s.rev-deps conc-id) '())))
                             (for-each
                               (lambda (dep)
                                 (let ((rid (vector-ref dep 0))
                                       (cb (vector-ref dep 1))
                                       (max-b (vector-ref dep 2)))
                                   (when (and propagate-retract? (not (member rid affected-ids)))
                                     (set! affected-ids (cons rid affected-ids))
                                     (set! s.selective-invalidations (fx+ s.selective-invalidations 1))
                                     (set! pending-cbs
                                           (cons (list cb conc-id new-ver #f #f (live-valid-quotes-locked s max-b))
                                                 pending-cbs)))))
                               cdeps)))
                         affected-conclusions)
                       (for-each
                         (lambda (subj-k)
                           (let ((deps (or (hash-get s.rev-deps subj-k) '()))
                                 (subj-valid? (if (string=? subj-k key) valid? #f))
                                 (subj-price (if (string=? subj-k key) cur-price #f)))
                             (for-each
                               (lambda (dep)
                                 (let ((rid (vector-ref dep 0))
                                       (cb (vector-ref dep 1))
                                       (max-b (vector-ref dep 2)))
                                   (when (and (fact-invalidates-branch? subj-valid? subj-price max-b)
                                              (not (member rid affected-ids)))
                                     (set! affected-ids (cons rid affected-ids))
                                     (set! s.selective-invalidations (fx+ s.selective-invalidations 1))
                                     (set! pending-cbs
                                           (cons (list cb subj-k new-ver subj-valid? subj-price
                                                       (live-valid-quotes-locked s max-b))
                                                 pending-cbs)))))
                               deps)))
                         changed-subjects)
                       (hash-for-each
                         (lambda (rid _fids)
                           (unless (member rid affected-ids)
                             (set! unaffected-ids (cons rid unaffected-ids))))
                         s.req-deps)
                       (let ((r (hash ("id" key)
                                      ("version" new-ver)
                                      ("valid" valid?)
                                      ("affected_requests" (reverse affected-ids))
                                      ("unaffected_active_requests" (reverse unaffected-ids))
                                      ("mutation_count" s.mutation-count)
                                      ("selective_invalidations_total" s.selective-invalidations)
                                      ("temporal_log_len" (length s.temporal-log))
                                      ("valid_time_domain" vt-dom)
                                      ("knowledge_time_domain" kt-dom)
                                      ("modality" (symbol->string mod-sym))
                                      ("invalidation_plan" inv-plan))))
                         (when (fixnum? valid-time)
                           (hash-put! r "valid_time" valid-time))
                         (when (fixnum? knowledge-time)
                           (hash-put! r "knowledge_time" knowledge-time))
                         (when sup-key
                           (hash-put! r "supersedes" sup-key))
                         (when cur-price
                           (hash-put! r "price" cur-price))
                         (when (fact-entry-label entry)
                           (hash-put! r "label" (fact-entry-label entry)))
                         r)))))))
        ;; Invoke invalidation callbacks strictly OUTSIDE `s.mu` (zero reentrant deadlock / lock poison).
        (for-each (lambda (c) (apply (car c) (cdr c))) (reverse pending-cbs))
        resp))))

(def (fact-store-check-snapshot! (fs : fact-store)
                                 (req-id : :string)
                                 (extra-fact-ids :~ (list-of? string?) :- :list)
                                 (max-budget :? :real))
  => :pair
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (if (%nonfinite-real? max-budget)
          (cons #f `((rule . "live_fact_budget_exceeded")
                     (offending . "max_budget")
                     (bans . ())
                     (valid-quotes . ())))
          (let* ((bound (or (hash-get s.req-deps req-id) '()))
                 (keys (let lp ((xs extra-fact-ids :- :list) (acc (map car bound) :- :list))
                         => :list
                         (if (null? xs) acc
                           (let ((k (canon-fact-id (car xs))))
                             (lp (cdr xs) (if (member k acc) acc (cons k acc))))))))
            (let check ((ks keys :- :list))
              (cond
               ((null? ks) (cons #t #f))
               (else
                (let* ((k (car ks))
                       (fe-raw (hash-get s.facts k)))
                  (if (not fe-raw)
                    (check (cdr ks))
                    (using (fe fe-raw :- fact-entry)
                      (cond
                       ((not fe.valid?)
                        (cons #f `((rule . "live_fact_invalidated")
                                   (offending . ,fe.id)
                                   (bans . ,(list fe.id))
                                   (valid-quotes . ,(live-valid-quotes-locked s max-budget)))))
                       ((%nonfinite-real? fe.price)
                        (cons #f `((rule . "live_fact_budget_exceeded")
                                   (offending . ,fe.id)
                                   (bans . ,(list fe.id))
                                   (valid-quotes . ,(live-valid-quotes-locked s max-budget)))))
                       ((and fe.price max-budget (> fe.price max-budget))
                        (cons #f `((rule . "live_fact_budget_exceeded")
                                   (offending . ,fe.id)
                                   (bans . ,(list fe.id))
                                   (valid-quotes . ,(live-valid-quotes-locked s max-budget)))))
                       (else
                        (check (cdr ks)))))))))))))))

(def (fact-store-commit-write! (fs : fact-store)
                               (write-id : :string)
                               (req-id : :string)
                               (session-id :? :string)
                               (tool : :string)
                               (fact-id :? :string)
                               (arguments #f))
  => :pair
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (let ((existing (hash-get s.writes write-id)))
          (if existing
            (cons #f (write-receipt->hash (:- existing write-receipt)))
            (let* ((canon-fid (and fact-id (canon-fact-id fact-id)))
                   (wr (make-write-receipt write-id req-id session-id tool canon-fid (%now-ms) arguments))
                   (h (write-receipt->hash wr)))
              (hash-put! s.writes write-id wr)
              (set! s.write-order (cons write-id s.write-order))
              (cons #t h)))))))

(def (fact-store-list-facts (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (let ((out '()))
          (hash-for-each
            (lambda (k (fe :- fact-entry))
              (let ((dep-n (length (or (hash-get s.rev-deps k) '()))))
                (set! out (cons (fact-entry->hash fe dep-n) out))))
            s.facts)
          (reverse out)))))

(def (fact-store-retracted-ids (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (let ((out '()))
          (hash-for-each
            (lambda (_k (fe :- fact-entry))
              (unless fe.valid?
                (set! out (cons fe.id out))))
            s.facts)
          (hash-for-each
            (lambda (cid _v)
              (unless (member cid out)
                (set! out (cons cid out))))
            s.invalidated-conclusions)
          (list-sort string<? out)))))

(def (fact-store-list-writes (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (map (lambda ((wid :- :string))
               (write-receipt->hash (:- (hash-get s.writes wid) write-receipt)))
             (reverse s.write-order)))))

(def (fact-store-write-count (fs : fact-store))
  => :fixnum
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      (length s.write-order))))

(def (fact-store-epoch (fs : fact-store))
  => :fixnum
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      s.mutation-count)))

(def (fact-store-temporal-log-snapshot (fs : fact-store))
  => :list
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      s.temporal-log)))

;;; Authoritative Bi-Temporal Cone Assessment delegating to `bitemporal-cone-eval.ss`.
(def (fact-store-assess-bitemporal-cone (fs : fact-store)
                                        (receipt-id : :string)
                                        dep-keys
                                        sealed-axes
                                        query-axes
                                        (events-override #f))
  (let ((events (if (list? events-override)
                  events-override
                  (fact-store-temporal-log-snapshot fs))))
    (assess-bitemporal-cone-events
      receipt-id dep-keys sealed-axes query-axes events
      canon-dep-key make-live-temporal-axes temporal-axes->hash
      normalize-temporal-modality default-valid-time-domain default-knowledge-time-domain)))

(def (temporal-cone-dirty? dep-keys
                           (sealed-vt : :fixnum)
                           (sealed-kt : :fixnum)
                           (query-vt : :fixnum)
                           (query-kt : :fixnum)
                           (events : :list))
  => :boolean
  (let* ((s-ax (make-live-temporal-axes "sealed" sealed-vt sealed-kt))
         (q-ax (make-live-temporal-axes "query" query-vt query-kt))
         (dummy (make-live-fact-store))
         (rcpt (fact-store-assess-bitemporal-cone dummy "cone-pure" dep-keys s-ax q-ax events)))
    (eq? (hash-get rcpt "cone_dirty") #t)))

(def (fact-store-cone-dirty? (fs : fact-store)
                             dep-keys
                             (sealed-vt : :fixnum)
                             (sealed-kt : :fixnum)
                             (query-vt : :fixnum)
                             (query-kt : :fixnum))
  => :boolean
  (let* ((s-ax (make-live-temporal-axes "sealed" sealed-vt sealed-kt))
         (q-ax (make-live-temporal-axes "query" query-vt query-kt))
         (rcpt (fact-store-assess-bitemporal-cone fs "cone-live" dep-keys s-ax q-ax)))
    (eq? (hash-get rcpt "cone_dirty") #t)))

(def (fact-store-reset! (fs : fact-store) (clear-writes? : :boolean))
  => :void
  (using (s fs :- fact-store)
    (with-completion-fifo-gate s.mu
      
        (hash-clear! s.facts)
        (hash-clear! s.req-deps)
        (hash-clear! s.rev-deps)
        (hash-clear! s.derivation-premises)
        (hash-clear! s.invalidated-conclusions)
        (set! s.temporal-log '())
        ;; Advance monotonic epoch so pre-reset sealed witnesses cannot alias post-reset state.
        (set! s.mutation-count (fx+ s.mutation-count 1))
        (when clear-writes?
          (hash-clear! s.writes)
          (set! s.write-order '())))
    (void)))
