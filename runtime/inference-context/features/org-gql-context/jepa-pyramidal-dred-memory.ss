;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/jepa-pyramidal-dred-memory
;;; Module:    Runtime.InferenceContext (Direct Consumer of `Runtime.Jepa`)
;;;
;;; Dual-Channel Persistent `O(log_B N)` `(240-Bit Structural Monoid x 8-Point FWHT
;;; Bounding-Box Landmark)` Memory Router, State-Action Causal-Monoid Episode
;;; Folding, Three-Valued Closed-World Premise Verification, 4-Stratum `:gerbil-ascent`
;;; AGM `DRed` Tombstone Closure, and `:orgize` AST Secret-Scrubbed Projection
;;; (`< 400` LOC, zero C/FFI, zero regex, zero raw `display` Org).

(import (only-in :clan/poo/object .def .ref)
        (only-in :std/string/misc string-trim)
        (only-in :orgize/languages/org/modules/org-edit/func
                 make-org-section-spec
                 org-edit-append-section
                 org-apply-edits)
        :tao3k/kontinuum/runtime/jepa/types
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-state-action-causal-monoid
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
        "../../ics-types.ss"
        "../../causal-mvcc-ascent.ss"
        "./pyramidal-monoid-directory-router.ss")

(export
  JepaPyramidalDredMemory.
  (struct-out ics-jepa-episode-entry)
  (struct-out ics-jepa-dual-pyramidal-memory)
  (struct-out ics-jepa-dual-route-receipt)
  ics-create-jepa-dual-pyramidal-memory
  ics-ingest-jepa-causal-episode!
  ics-route-jepa-dual-pyramidal-query
  ics-retract-jepa-agm-dred-entity!
  ics-render-jepa-pyramidal-dred-org)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct ics-jepa-episode-entry
  ((episode-id          : :string)
   (scope-key           : :string)
   (clause-id           : :fixnum)
   (fact-id             : :fixnum)
   (trajectory-summary  : causal-trajectory-summary)
   (observed-predicates : :list)
   (payload             : :t))
  transparent: #t
  final: #t)

(defstruct ics-jepa-dual-pyramidal-memory
  ((jepa-rt            : jepa-world-runtime)
   (structural-pyramid : ics-monoid-pyramid)
   (landmark-pyramid   : jepa-landmark-pyramid)
   (base-facts         : :list)
   (dep-edges          : :list)
   (tombstoned-ents    : :list)
   (deleted-secrets    : :list)
   (fact-dred-receipt  : :t)
   (covered-scopes-ht  : :t)
   (entity->binding-ht : :t)
   (episode-ht         : :t)
   (retracted-ep-ht    : :t)
   (episode-count      : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-jepa-dual-route-receipt
  ((recalled-episodes         : :list)
   (structural-hit-ids        : :list)
   (latent-paraphrase-ids     : :list)
   (structural-nodes-visited  : :fixnum)
   (landmark-nodes-visited    : :fixnum)
   (landmark-subtrees-pruned  : :fixnum)
   (zombie-dred-filtered      : :fixnum)
   (all-hops-zero-fold?       : :boolean)
   (premise-receipt           : closed-world-premise-receipt))
  transparent: #t
  final: #t)

(.def JepaPyramidalDredMemory.
  feature-name:              'jepa-dual-pyramidal-dred-memory
  implementation-name:       'direct-structural-and-fwht-box-pyramidal-dred-router
  direct-coupled?:           #t
  zero-false-negatives?:     #t
  forbids-spurious-unknown?: #t
  atomic-agm-dred-closure?:  #t
  orgize-ast-owned?:         #t
  zero-regex?:               #t)

(def (ics-create-jepa-dual-pyramidal-memory
       (jrt : jepa-world-runtime)
       branching-factor: (bf : :fixnum := 4)
       fold-limit-bpe:   (flim : :fixnum := 640))
  => ics-jepa-dual-pyramidal-memory
  (make-ics-jepa-dual-pyramidal-memory
    jrt
    (ics-monoid-pyramid-build '() branching-factor: bf fold-limit-bpe: flim)
    (jepa-landmark-pyramid-build jrt '() branching-factor: bf fold-limit-bpe: flim)
    '() '() '() '() #f
    (make-hash-table) (make-hash-table) (make-hash-table) (make-hash-table) 0))

(def (%recompute-dred! (m : ics-jepa-dual-pyramidal-memory)) => ics-ascent-fact-dred-receipt
  (using (mem m :- ics-jepa-dual-pyramidal-memory)
    (let ((rcpt (ics-ascent-stratified-fact-dred
                  (reverse mem.dep-edges) (reverse mem.base-facts)
                  '() '() (reverse mem.tombstoned-ents))))
      (set! mem.fact-dred-receipt rcpt)
      rcpt)))

(def (ics-ingest-jepa-causal-episode!
       (mem : ics-jepa-dual-pyramidal-memory)
       (episode-id : :string) (scope-key : :string)
       (summary-text : :string) (latent-fvec : :f32vector)
       state-atom-lists:    (state-lists : :list := '())
       action-labels:       (act-labels : :list := '())
       outcome-polarity:    (polarity : :symbol := 'success)
       observed-predicates: (obs-preds : :list := '())
       entity-facts:        (efacts : :list := '())
       dependencies:        (deps : :list := '())
       clause-id:           (cid : :fixnum := 0)
       fact-id:             (fid : :fixnum := 0)
       provenance:          (prov : :symbol := 'authenticated-user-intent)
       valid-ts:            (_ts : :integer := 0)
       payload:             (payload #f))
  => ics-jepa-episode-entry
  (using (m mem :- ics-jepa-dual-pyramidal-memory)
    (let* ((peng   (jepa-world-runtime-provenance-engine m.jepa-rt))
           (tsum   (causal-build-trajectory-summary
                     episode-id scope-key polarity
                     (if (pair? state-lists) state-lists (list obs-preds))
                     action-labels: act-labels))
           (ndelta (causal-trajectory-summary-net-delta tsum))
           (slo    (causal-transition-delta-sig-lo ndelta))
           (shi    (causal-transition-delta-sig-hi ndelta))
           (toks   (ics-monoid-extract-identifiers summary-text))
           (bs     (ics-monoid-bitset-from-tokens toks))
           (idx    m.episode-count)
           (entry  (make-ics-jepa-episode-entry
                     episode-id scope-key cid fid tsum
                     (append obs-preds (causal-transition-delta-appeared ndelta))
                     payload))
           (s-leaf (make-ics-monoid-leaf
                     episode-id scope-key idx summary-text toks bs entry))
           (lm     (jepa-make-subgoal-landmark
                     m.jepa-rt episode-id latent-fvec
                     clause-id: cid sig-lo: slo sig-hi: shi payload: entry)))
      (when (fx> (string-length (string-trim scope-key)) 0)
        (hash-put! m.covered-scopes-ht (string-downcase (string-trim scope-key)) #t))
      (when (and (jepa-ascent-provenance-engine? peng) (fx> fid 0) (fx> cid 0))
        (jepa-ascent-record-fact! peng fid prov)
        (jepa-ascent-bind-clause-fact! peng cid fid))
      (for-each
        (lambda (f)
          (let ((ek (epistemic-normalize-multilingual-key (car f)))
                (ev (if (string? (cadr f)) (cadr f) "")))
            (set! m.base-facts (cons (cons ek ev) m.base-facts))
            (hash-put! m.entity->binding-ht ek (list episode-id cid fid ev))))
        efacts)
      (for-each
        (lambda (d)
          (set! m.dep-edges
            (cons (cons (epistemic-normalize-multilingual-key (car d))
                        (epistemic-normalize-multilingual-key (cdr d)))
                  m.dep-edges)))
        deps)
      (when (or (pair? efacts) (pair? deps)) (%recompute-dred! m))
      (hash-put! m.episode-ht episode-id entry)
      (set! m.structural-pyramid (ics-monoid-pyramid-append-leaf m.structural-pyramid s-leaf))
      (set! m.landmark-pyramid (jepa-landmark-pyramid-append m.landmark-pyramid lm))
      (set! m.episode-count (fx+ idx 1))
      entry)))

(def (%active-dred-predicates (m : ics-jepa-dual-pyramidal-memory)) => :list
  (let* ((rcpt (if (ics-ascent-fact-dred-receipt? (ics-jepa-dual-pyramidal-memory-fact-dred-receipt m))
                 (:- (ics-jepa-dual-pyramidal-memory-fact-dred-receipt m) ics-ascent-fact-dred-receipt)
                 (%recompute-dred! m)))
         (acts (ics-ascent-fact-dred-receipt-active-atoms rcpt)))
    (let lp ((xs acts) (acc '()))
      (if (null? xs) acc
          (let ((p (car xs)))
            (lp (cdr xs) (cons (car p) (cons (string-append (car p) "=" (cdr p)) acc))))))))

(def (ics-route-jepa-dual-pyramidal-query
       (mem : ics-jepa-dual-pyramidal-memory)
       (query-text : :string) (query-latent-fvec : :f32vector)
       scope-atoms:         (scope-atoms : :list := '())
       required-predicates: (req-preds : :list := '())
       fwht-radius:         (fwht-rad : :fixnum := 280)
       top-k:               (top-k : :fixnum := 8))
  => ics-jepa-dual-route-receipt
  (using (m mem :- ics-jepa-dual-pyramidal-memory)
    (let* ((peng    (jepa-world-runtime-provenance-engine m.jepa-rt))
           (q-toks  (ics-monoid-extract-identifiers query-text))
           (s-rcpt  (ics-monoid-pyramid-route-leaves
                      m.structural-pyramid q-toks top-k: top-k beam-width: top-k))
           (l-rcpt  (jepa-landmark-pyramid-route
                      m.jepa-rt m.landmark-pyramid query-latent-fvec
                      fwht-radius: fwht-rad top-k: top-k))
           (seen-ht (make-hash-table))
           (s-ids   '()) (l-ids '()) (eps-rev '()) (z-extra 0)
           (ep-live?
             (lambda (ep)
               (using (e (:- ep ics-jepa-episode-entry) :- ics-jepa-episode-entry)
                 (not (or (hash-key? m.retracted-ep-ht e.episode-id)
                          (and (jepa-ascent-provenance-engine? peng) (fx> e.clause-id 0)
                               (or (jepa-ascent-clause-dred-retracted? peng e.clause-id)
                                   (jepa-ascent-clause-unendorsed-tainted? peng e.clause-id)))))))))
      (for-each
        (lambda (pr)
          (let* ((lf (:- (car pr) ics-monoid-leaf))
                 (ep (:- (ics-monoid-leaf-payload lf) ics-jepa-episode-entry))
                 (id (ics-jepa-episode-entry-episode-id ep)))
            (if (not (ep-live? ep))
              (set! z-extra (fx+ z-extra 1))
              (begin
                (set! s-ids (cons id s-ids))
                (unless (hash-key? seen-ht id)
                  (hash-put! seen-ht id #t)
                  (set! eps-rev (cons ep eps-rev)))))))
        (ics-monoid-route-receipt-matched-leaves s-rcpt))
      (for-each
        (lambda (pr)
          (let* ((lm (:- (car pr) jepa-subgoal-landmark))
                 (ep (:- (jepa-subgoal-landmark-payload lm) ics-jepa-episode-entry))
                 (id (ics-jepa-episode-entry-episode-id ep)))
            (if (not (ep-live? ep))
              (set! z-extra (fx+ z-extra 1))
              (begin
                (set! l-ids (cons id l-ids))
                (unless (hash-key? seen-ht id)
                  (hash-put! seen-ht id #t)
                  (set! eps-rev (cons ep eps-rev)))))))
        (jepa-landmark-route-receipt-matched-landmarks l-rcpt))
      (let* ((recalled (reverse eps-rev))
             (ep-obs   (let lp ((xs recalled) (acc (%active-dred-predicates m)))
                         (if (null? xs) acc
                             (lp (cdr xs)
                                 (append (ics-jepa-episode-entry-observed-predicates (car xs)) acc)))))
             (p-rcpt   (epistemic-verify-closed-world-premise
                         scope-atoms req-preds (hash-keys m.covered-scopes-ht) ep-obs)))
        (make-ics-jepa-dual-route-receipt
          recalled (reverse s-ids) (reverse l-ids)
          (ics-monoid-route-receipt-nodes-visited s-rcpt)
          (jepa-landmark-route-receipt-nodes-visited l-rcpt)
          (jepa-landmark-route-receipt-subtrees-pruned l-rcpt)
          (fx+ z-extra (jepa-landmark-route-receipt-zombie-dred-filtered l-rcpt))
          (and (ics-monoid-route-receipt-all-hops-zero-fold? s-rcpt)
               (jepa-landmark-route-receipt-all-hops-zero-fold? l-rcpt))
          p-rcpt)))))

(def (ics-retract-jepa-agm-dred-entity!
       (mem : ics-jepa-dual-pyramidal-memory) (entity-name : :string)
       deleted-value: (deleted-val : :string := "")
       episode-id:    (ep-id-opt #f)
       clause-id:     (cid-opt #f)
       fact-id:       (fid-opt #f)
       valid-ts:      (_ts : :integer := 0)) => :boolean
  (using (m mem :- ics-jepa-dual-pyramidal-memory)
    (let* ((ek   (epistemic-normalize-multilingual-key entity-name))
           (bnd  (hash-ref m.entity->binding-ht ek #f))
           (epid (cond ((string? ep-id-opt) ep-id-opt) ((pair? bnd) (car bnd)) (else "")))
           (cid  (cond ((fixnum? cid-opt) (:- cid-opt :fixnum)) ((pair? bnd) (:- (cadr bnd) :fixnum)) (else 0)))
           (fid  (cond ((fixnum? fid-opt) (:- fid-opt :fixnum)) ((pair? bnd) (:- (caddr bnd) :fixnum)) (else 0)))
           (sval (if (fx> (string-length deleted-val) 0) deleted-val
                     (if (and (pair? bnd) (fx>= (length bnd) 4)) (cadddr bnd) "")))
           (peng (jepa-world-runtime-provenance-engine m.jepa-rt)))
      (unless (member ek m.tombstoned-ents)
        (set! m.tombstoned-ents (cons ek m.tombstoned-ents)))
      (when (and (string? sval) (fx>= (string-length sval) 2) (not (member sval m.deleted-secrets)))
        (set! m.deleted-secrets (cons sval m.deleted-secrets)))
      (%recompute-dred! m)
      (when (fx> (string-length epid) 0)
        (hash-put! m.retracted-ep-ht epid #t)
        (set! m.landmark-pyramid (jepa-landmark-pyramid-tombstone m.landmark-pyramid epid)))
      (when (fx> cid 0)
        (set! m.landmark-pyramid (jepa-landmark-pyramid-tombstone m.landmark-pyramid cid)))
      (when (and (jepa-ascent-provenance-engine? peng) (fx> fid 0))
        (jepa-ascent-retract-fact! peng fid))
      #t)))

(def (%scrub-secrets (txt : :string) (secrets : :list)) => :string
  (if (or (null? secrets) (fx= (string-length txt) 0)) txt
      (let lp ((cur txt) (ss secrets))
        (if (null? ss) cur
            (let* ((sec (car ss)) (sn (string-length sec)))
              (if (fx< sn 2) (lp cur (cdr ss))
                  (let* ((lc (string-downcase cur)) (ls (string-downcase sec))
                         (cn (string-length cur)) (os (open-output-string)))
                    (let scan ((i 0))
                      (cond
                        ((fx>= i cn) (lp (get-output-string os) (cdr ss)))
                        ((and (fx<= (fx+ i sn) cn) (string=? (substring lc i (fx+ i sn)) ls))
                         (display "[REDACTED:TOMBSTONED_DELETED]" os) (scan (fx+ i sn)))
                        (else (write-char (string-ref cur i) os) (scan (fx+ i 1))))))))))))

;; Materializes 4-Stratum `:gerbil-ascent` AGM Tombstones ahead of ACTIVE facts
;; strictly via `:orgize` AST editing (`0` raw `display` Org concatenation) and
;; scrubs all deleted secrets (`secretLeaks = 0`).
(def (ics-render-jepa-pyramidal-dred-org (mem : ics-jepa-dual-pyramidal-memory)) => :string
  (using (m mem :- ics-jepa-dual-pyramidal-memory)
    (let* ((rcpt  (if (ics-ascent-fact-dred-receipt? m.fact-dred-receipt)
                    (:- m.fact-dred-receipt ics-ascent-fact-dred-receipt)
                    (%recompute-dred! m)))
           (tombs (ics-ascent-fact-dred-receipt-tombstoned-entities rcpt))
           (acts  (ics-ascent-fact-dred-receipt-active-atoms rcpt))
           (specs (append
                    (if (pair? tombs)
                      (list (make-org-section-spec
                              2 "EXPLICITLY DELETED FROM MEMORY (AGM TOMBSTONES)"
                              todo: "RETRACTED" tags: '("@tombstone" "noexport")
                              properties: '(("ID" . "dred_retracted_tombstones"))
                              body: (string-join
                                      (map (lambda (e) (string-append "- " e " = [REMOVED FROM MEMORY]"))
                                           tombs) "\n")))
                      '())
                    (if (pair? acts)
                      (list (make-org-section-spec
                              2 "ACTIVE CURRENT FACTS"
                              todo: "ACTIVE" tags: '("@sediment")
                              properties: '(("ID" . "dred_active_facts"))
                              body: (string-join
                                      (map (lambda (p) (string-append "- " (car p) " = " (cdr p)))
                                           acts) "\n")))
                      '())))
           (upd   (if (null? specs) ""
                      (org-apply-edits "" (map org-edit-append-section specs)
                                       todo-keywords: '("ACTIVE" "HYPOTHESIS" "TODO")
                                       done-keywords: '("SUPERSEDED" "RETRACTED" "UNCERTAIN" "DONE"))))
           (raw   (if (string? upd) upd (.ref upd 'output))))
      (%scrub-secrets raw m.deleted-secrets))))
