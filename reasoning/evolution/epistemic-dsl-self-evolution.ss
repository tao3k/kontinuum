;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
;;;
;;; Constitutional Law 12 — Live Two-Mode `Proto-Ascent-TC` Homoiconic Rule
;;; Engine (`epistemic-dsl-self-evolution.ss`):
;;;   1. Pure `epistemic-org-graph-index` -> 60-Bit Interned `ProtoSlotSlab`
;;;      Projector (`reasoning/evidence/proto-slot-slab.ss`),
;;;   2. 4-Gate Static Meta-Compiler (`StrictFourGateCompiler.`, `SE-1a`),
;;;   3. Independent `Rank-3` `Proposer != Endorser` Graduation (`SE-1b`),
;;;   4. Strict Quarantined Shadow Isolation (`0` live `DRed`/KV mutations, `SE-2a..2b`),
;;;   5. Cross-Tenant Rule Fence (`SE-6b`) + Rule-Authority Tracking (`SE-3a`),
;;;   6. Refutation & 0-Byte Probationary GC Revival (`0` ghost defeats, `SE-4a..4b`).
;;;
;;; Clean Responsibility Boundary (Rule 7 & Rule 8):
;;;   - Aligned with `docs/30-39-architecture/31.01-kontinuum-architecture-and-runtime.org`
;;;     and `docs/40-49-specs/40.01-kontinuum-unified-design-and-specification.org`.
;;;   - Lives strictly inside `Reasoning.evolution` (ZERO `runtime/*` imports,
;;;     ZERO Org syntax parsing/formatting, ZERO `eval`, ZERO C/FFI, ZERO `with-catch`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/string/misc string-trim)
        :tao3k/kontinuum/reasoning/evidence/proto-slot-slab
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        "epistemic-memory-evolution.ss"
        "epistemic-dsl-sexpr-codec.ss")

(export
  (import: "epistemic-dsl-sexpr-codec.ss")
  (struct-out homoiconic-rule-meta)
  (struct-out homoiconic-rule-eval-receipt)
  (struct-out epistemic-homoiconic-rule-engine)
  EpistemicHomoiconicRuleEngine.
  EpistemicDslSelfEvolutionContract.
  epistemic-dsl-self-evolution-sealed?
  epistemic-tenant-rule-allows?
  rule-engine-evaluate!    rule-engine-evaluate!$clos-generic
  epistemic-project-index->proto-slab
  create-epistemic-homoiconic-rule-engine
  epistemic-rule-engine-admit-sexpr!
  epistemic-rule-engine-admit-spec!
  epistemic-rule-engine-endorse!
  epistemic-rule-engine-refute!
  epistemic-rule-engine-gc!
  epistemic-rule-engine-meta
  epistemic-rule-engine-all-metas
  epistemic-rule-engine-evaluate!
  epistemic-rule-engine-telemetry)

;; ============================================================================
;; 1. Typed Records & Prototype
;; ============================================================================

(defstruct homoiconic-rule-meta
  ((rule-id         : :string)
   (proposer        : :string)
   (endorser        : :t)         ;; `#f` or independent endorser string
   (endorser-rank   : :fixnum)    ;; 0 when quarantined, >= 3 when graduated
   (rule-authority  : :fixnum)    ;; 0..3 matching [#D/#C/#B/#A]
   (tenant-scope    : :t)         ;; `#f` = global, or strict tenant domain string
   (canonical-sexpr : :string)
   (witness-digest  : :t))
  transparent: #t
  final: #t)

(defstruct homoiconic-rule-eval-receipt
  ((active-external-defeats    : :list)   ;; list of `(target-id rule-auth reason rule-id)`
   (active-rule-hits           : :fixnum)
   (shadow-rule-hits           : :fixnum)
   (shadow-candidates          : :list)   ;; telemetry-only `(target-id . rule-id)`
   (quarantined-count          : :fixnum)
   (active-count               : :fixnum)
   (excised-count              : :fixnum)
   (total-active-bytes         : :fixnum)
   (cross-tenant-blocked-count : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-homoiconic-rule-engine
  ((registry : proto-rule-registry)
   (meta-ht  : :t)               ;; hash-table `rule-id -> homoiconic-rule-meta`
   (order    : :list))           ;; insertion order of `rule-id`s
  transparent: #t
  final: #t)

(.def EpistemicHomoiconicRuleEngine.
  feature-name:             'law12-live-proto-ascent-tc-homoiconic-rule-engine
  implementation-name:      'sixty-bit-slab-shadow-isolated-cross-tenant-fenced-engine
  quarantined-shadow-only?: #t
  enforces-authority-dom?:  #t
  enforces-cross-tenant?:   #t
  zero-byte-gc-revival?:    #t)

(.defgeneric rule-engine-evaluate! (proto engine idx ctx))

;; ============================================================================
;; 2. Pure `epistemic-org-graph-index` -> 60-Bit `ProtoSlotSlab` Projector
;; ============================================================================

;; Zero-allocation case-insensitive prefix matcher.
(def (%has-ci-prefix-at? (s : :string) (idx : :fixnum) (pat : :string)) => :boolean
  (let ((n (string-length s))
        (m (string-length pat)))
    (and (fx<= (fx+ idx m) n)
         (let lp ((k 0))
           (or (fx>= k m)
               (and (char-ci=? (string-ref s (fx+ idx k)) (string-ref pat k))
                    (lp (fx+ k 1))))))))

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%primary-semantic-tag (tags : :list)) => :string
  (let lp ((xs tags))
    (cond
      ((null? xs) "")
      ((and (string? (car xs))
            (not (%has-ci-prefix-at? (car xs) 0 "tenant_")))
       (car xs))
      (else (lp (cdr xs))))))

(def (epistemic-project-index->proto-slab
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx))
  (using (ix idx :- epistemic-org-graph-index)
    (let ((slab (create-proto-slot-slab))
          (n    ix.node-count)
          (vis-ht (make-hash-table)))
      (do ((i 0 (fx+ i 1))) ((fx>= i n))
        (let ((nd (vector-ref ix.nodes-vec i)))
          (when (epistemic-mvcc-node-visible? nd ctx)
            (using (u nd :- epistemic-org-node)
              (let* ((is-rule? (and (%prop-ci u.props-alist "RULE_LIFECYCLE") #t))
                     (ptag-sym (if is-rule? 'ascent-rule-node 'memory-node))
                     (ttype    (or (%prop-ci u.props-alist "ORG_TODO_TYPE") "todo"))
                     (tkw      (or (%prop-ci u.props-alist "ORG_TODO_KEYWORD") ""))
                     (ten      (if (string? u.tenant) u.tenant "global"))
                     (ptag     (%primary-semantic-tag u.tags))
                     (slots    (list (cons 'id u.id)
                                     (cons 'todo-type ttype)
                                     (cons 'todo-keyword tkw)
                                     (cons 'authority u.authority)
                                     (cons 'stratum u.stratum)
                                     (cons 'tenant ten)
                                     (cons 'has-witness (if (epistemic-memory-node-has-witness? nd) 1 0))
                                     (cons 'tag ptag)
                                     (cons 'tags u.tags))))
                (unless is-rule?
                  (hash-put! vis-ht u.id nd))
                (proto-slab-upsert-entity!
                  slab u.id ptag-sym 'state-evidence u.authority 1 10000 slots))))))
      (values slab vis-ht))))

;; ============================================================================
;; 3. Live Two-Mode `EpistemicHomoiconicRuleEngine.` (Shadow vs Active + Fence)
;; ============================================================================

(def (create-epistemic-homoiconic-rule-engine) => epistemic-homoiconic-rule-engine
  (make-epistemic-homoiconic-rule-engine
    (create-proto-rule-registry) (make-hash-table) '()))

(def (%tenant-rule-allows? (rule-scope : :t) (node-tenant : :t)) => :boolean
  (or (not (string? rule-scope))
      (string=? rule-scope "")
      (and (string? node-tenant) (string-ci=? rule-scope node-tenant))))

(def (epistemic-tenant-rule-allows? rule-scope node-tenant) => :boolean
  (%tenant-rule-allows? rule-scope node-tenant))

(def (epistemic-rule-engine-admit-spec!
       (eng : epistemic-homoiconic-rule-engine)
       (rule : proto-causal-rule)
       (rule-authority : :fixnum)
       (tenant-scope : :t)
       witness-digest:   (witness-digest #f)
       golden-snapshots: (golden-snapshots : :list := '())
       compiler:         (compiler StrictFourGateCompiler.))
  (using (e eng :- epistemic-homoiconic-rule-engine)
    (let* ((eff-auth (fxmax 0 (fxmin 3 rule-authority)))
           (verdict  (epistemic-dsl-admit-ascent-rule!
                       e.registry rule
                       golden-snapshots: golden-snapshots
                       compiler: compiler)))
      (when (proto-rule-admission-verdict-admitted? verdict)
        (let* ((rid  (proto-causal-rule-rule-id rule))
               (cstr (epistemic-proto-rule-spec->sexpr-string rule eff-auth tenant-scope))
               (meta (make-homoiconic-rule-meta
                       rid (proto-causal-rule-author rule) #f 0
                       eff-auth tenant-scope cstr witness-digest)))
          (unless (hash-key? e.meta-ht rid)
            (set! e.order (append e.order (list rid))))
          (hash-put! e.meta-ht rid meta)))
      verdict)))

(def (epistemic-rule-engine-admit-sexpr!
       (eng : epistemic-homoiconic-rule-engine)
       (raw-text : :string)
       proposer:         (proposer : :string := "llm/self-evolve")
       witness-digest:   (witness-digest #f)
       golden-snapshots: (golden-snapshots : :list := '())
       compiler:         (compiler StrictFourGateCompiler.))
  (let ((cal (epistemic-dsl-scan-and-calibrate-sexpr raw-text)))
    (cond
      ((not (dsl-calibration-receipt-admitted? cal))
       (values #f (dsl-calibration-receipt-reason cal) cal #f #f))
      ((not (eq? (dsl-calibration-receipt-head-kind cal) 'proto-rule))
       (values #f 'not-a-proto-rule-dsl cal #f #f))
      (else
       (let-values (((ok? rsn rule rauth tscope)
                     (epistemic-sexpr->proto-rule-spec
                       (dsl-calibration-receipt-parsed-form cal)
                       default-proposer: proposer)))
         (if (not ok?)
           (values #f rsn cal #f #f)
           (let ((verdict (epistemic-rule-engine-admit-spec!
                            eng rule rauth tscope
                            witness-digest: witness-digest
                            golden-snapshots: golden-snapshots
                            compiler: compiler)))
             (if (proto-rule-admission-verdict-admitted? verdict)
               (values #t 'admitted-to-quarantine cal verdict
                       (hash-ref (epistemic-homoiconic-rule-engine-meta-ht eng)
                                 (proto-causal-rule-rule-id rule) #f))
               (values #f (or (proto-rule-admission-verdict-gate-failed verdict) 'four-gate-rejected)
                       cal verdict #f)))))))))

(def (epistemic-rule-engine-endorse!
       (eng : epistemic-homoiconic-rule-engine)
       (rule-id : :string)
       (endorser : :string)
       rank:                  (rank : :fixnum := 3)
       golden-false-prunings: (gfp : :fixnum := 0)
       compiler:              (compiler StrictFourGateCompiler.)) => :boolean
  (using (e eng :- epistemic-homoiconic-rule-engine)
    (if (or (fx< rank 3)
            (not (string? endorser)))
      #f
      (let ((trimmed (string-trim endorser)))
        (if (fx= (string-length trimmed) 0)
          #f
          (let ((ok? (proto-registry-confirm-rank3!
                       e.registry rule-id trimmed gfp compiler)))
            (when ok?
              (let ((m (hash-ref e.meta-ht rule-id #f)))
                (when (homoiconic-rule-meta? m)
                  (set! (homoiconic-rule-meta-endorser m) trimmed)
                  (set! (homoiconic-rule-meta-endorser-rank m) rank))))
            ok?))))))

(def (epistemic-rule-engine-refute!
       (eng : epistemic-homoiconic-rule-engine)
       (rule-id : :string)) => :boolean
  (proto-registry-refute-rule! (epistemic-homoiconic-rule-engine-registry eng) rule-id))

(def (epistemic-rule-engine-gc!
       (eng : epistemic-homoiconic-rule-engine)
       max-idle-epochs: (max-idle : :fixnum := +PATC-DEFAULT-MAX-IDLE-EPOCHS+)) => :fixnum
  (proto-registry-gc-epoch! (epistemic-homoiconic-rule-engine-registry eng) max-idle))

(def (epistemic-rule-engine-meta (eng : epistemic-homoiconic-rule-engine) (rule-id : :string))
  (hash-ref (epistemic-homoiconic-rule-engine-meta-ht eng) rule-id #f))

(def (epistemic-rule-engine-all-metas (eng : epistemic-homoiconic-rule-engine)) => :list
  (using (e eng :- epistemic-homoiconic-rule-engine)
    (let lp ((rids e.order) (acc '()))
      (if (null? rids)
        (reverse acc)
        (let ((m (hash-ref e.meta-ht (car rids) #f)))
          (lp (cdr rids) (if m (cons m acc) acc)))))))

(def (epistemic-rule-engine-telemetry (eng : epistemic-homoiconic-rule-engine))
  (proto-registry-telemetry (epistemic-homoiconic-rule-engine-registry eng)))

(without-observation
  (lambda ()
    (.defmethod (rule-engine-evaluate!
                  (proto (prototype EpistemicHomoiconicRuleEngine.))
                  eng idx ctx)
      (using (e eng :- epistemic-homoiconic-rule-engine)
        (let-values (((slab vis-ht) (epistemic-project-index->proto-slab idx ctx)))
          (let ((reg          e.registry)
                (act-def-r    '())
                (act-hits     0)
                (shd-cand-r   '())
                (shd-hits     0)
                (xt-blocked   0))
            (for-each
              (lambda (rid)
                (let ((ent  (proto-registry-get-entry reg rid))
                      (meta (hash-ref e.meta-ht rid #f)))
                  (when (and ent meta)
                    (using ((en ent :- proto-rule-entry)
                            (mt meta :- homoiconic-rule-meta))
                      (let ((lc   en.lifecycle)
                            (comb en.combinator))
                        (when comb
                          (cond
                            ((eq? lc 'active-persistent)
                             (let ((ems (comb slab)))
                               (for-each
                                 (lambda (em)
                                   (let ((rel (car em))
                                         (tgt (cadr em))
                                         (rsn (cadddr em)))
                                     (when (and (or (eq? rel 'derived/open-defeater)
                                                    (eq? rel 'dusa/choice-ban))
                                                (string? tgt))
                                       (let ((tnd (hash-ref vis-ht tgt #f)))
                                         (when tnd
                                           (let ((tt (epistemic-org-node-tenant tnd)))
                                             (if (%tenant-rule-allows? mt.tenant-scope tt)
                                               (begin
                                                 (set! en.fire-count (fx+ en.fire-count 1))
                                                 (set! en.idle-epochs 0)
                                                 (set! act-hits (fx+ act-hits 1))
                                                 (set! act-def-r
                                                   (cons (list tgt mt.rule-authority
                                                               (if (string? rsn) rsn "proto-ascent-defeat")
                                                               rid)
                                                         act-def-r)))
                                               (set! xt-blocked (fx+ xt-blocked 1)))))))))
                                 ems)))
                            ((eq? lc 'quarantined)
                             (let ((ems (comb slab)))
                               (for-each
                                 (lambda (em)
                                   (let ((rel (car em))
                                         (tgt (cadr em)))
                                     (when (and (or (eq? rel 'derived/open-defeater)
                                                    (eq? rel 'dusa/choice-ban))
                                                (string? tgt))
                                       (let ((tnd (hash-ref vis-ht tgt #f)))
                                         (when tnd
                                           (let ((tt (epistemic-org-node-tenant tnd)))
                                             (when (%tenant-rule-allows? mt.tenant-scope tt)
                                               (set! shd-hits (fx+ shd-hits 1))
                                               (set! shd-cand-r (cons (cons tgt rid) shd-cand-r)))))))))
                                 ems))))))))))
              e.order)
            (let ((tel (proto-registry-telemetry reg)))
              (make-homoiconic-rule-eval-receipt
                (reverse act-def-r)
                act-hits
                shd-hits
                (reverse shd-cand-r)
                (hash-ref tel "quarantined" 0)
                (hash-ref tel "active_persistent" 0)
                (hash-ref tel "excised_zero_byte" 0)
                (hash-ref tel "total_active_bytes" 0)
                xt-blocked))))))))

(def (epistemic-rule-engine-evaluate!
       (eng : epistemic-homoiconic-rule-engine)
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       proto: (proto EpistemicHomoiconicRuleEngine.)) => homoiconic-rule-eval-receipt
  (rule-engine-evaluate! proto eng idx ctx))

(.def EpistemicDslSelfEvolutionContract.
  identity: 'reasoning/evolution/epistemic-dsl-self-evolution-contract
  quarantined-shadow-only?: #t
  requires-rank3-endorsement?: #t
  enforces-cross-tenant-fence?: #t
  zero-alloc-tag-prefix?: #t)

(for-each force-object
  (list EpistemicHomoiconicRuleEngine.
        EpistemicDslSelfEvolutionContract.))

(def (epistemic-dsl-self-evolution-sealed?) => :boolean
  (if (and (object? EpistemicHomoiconicRuleEngine.)
           (object? EpistemicDslSelfEvolutionContract.)
           (.@ EpistemicHomoiconicRuleEngine. quarantined-shadow-only?)
           (.@ EpistemicDslSelfEvolutionContract. enforces-cross-tenant-fence?))
    #t #f))
