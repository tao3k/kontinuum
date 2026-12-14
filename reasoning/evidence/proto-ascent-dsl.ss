;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XL: Dual-Surface Homoiconic `Proto-Ascent-TC` Dynamic Prototype DSL,
;;; 4-Gate Static Meta-Compiler & Probationary Rule Quarantine / 0-Byte GC
;;; (`reasoning/evidence/proto-ascent-dsl.ss`):
;;;   - Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Formal anchors: `ProtoAscentTCDynamicPrototypeSafety.lean` (16/16 theorems),
;;;     `proto_ascent_tc_dynamic_prototype_spec.qnt` (12 invariants), `REQ-PATC-4..6`.
;;;   - Features:
;;;       * 1:1 lossless bijection between Scheme S-expr rules and JSON
;;;         `dsl/proto-causal-rule-v1` objects (`Lean 4 Thm 10`).
;;;       * 4-gate microsecond static meta-compiler (`Lean 4 Thm 11..13`):
;;;           Gate 1: `sensor/*` head write prohibition (`rank-3` host-only).
;;;           Gate 2: Stratified negation acyclicity (zero negative cycles).
;;;           Gate 3: Bounded Lyapunov termination witness (`|delta| <= 5000`).
;;;           Gate 4: Historical Lineage golden `ProofCert` zero-regression replay.
;;;       * Pure-Scheme combinator-closure hot mounting (`0 gsc`, 1-cycle 60-bit
;;;         `fxand` Bloom pre-filter via `proto-slot-slab`).
;;;       * Probationary Rule Quarantine, independent `rank-3` CLI graduation
;;;         (`proposer != endorser`), and 0-byte active GC (`Lean 4 Thm 14..15`).

(import :std/format
        (only-in :clan/poo/object .cc .def .mix .o .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        "proto-slot-slab.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +PATC-MAX-WEIGHT-DELTA-BP+
  +PATC-DEFAULT-MAX-IDLE-EPOCHS+
  ;; Structs
  (struct-out proto-rule-clause)
  (struct-out proto-rule-head)
  (struct-out proto-causal-rule)
  (struct-out proto-rule-entry)
  (struct-out proto-rule-admission-verdict)
  (struct-out proto-ascent-eval-result)
  (struct-out proto-rule-registry)
  ;; Dual-Surface Homoiconic Projection (`REQ-PATC-4`)
  proto-rule->json-hash
  json-hash->proto-rule
  ;; Registry, 4-Gate Meta-Compiler & Combinator Evaluator (`REQ-PATC-5 & 6`)
  create-proto-rule-registry
  proto-registry-admit-rule!
  proto-registry-admit-json-rule!
  proto-registry-confirm-rank3!
  proto-registry-refute-rule!
  proto-registry-gc-epoch!
  proto-registry-get-entry
  proto-ascent-evaluate!
  proto-registry-telemetry
  ;; CLOS-MOP Meta-Compiler & Probationary Policy Hierarchy
  RuleMetaCompilerBase.
  StrictFourGateCompiler.
  meta-compiler-check-gates
  meta-compiler-check-gates$clos-generic
  probationary-rule-can-graduate?
  probationary-rule-can-graduate?$clos-generic
  ;; Sealed Zero-`Any` `:clan/poo/type` Contract
  ProtoRuleRegistryType
  ProtoAscentDSLContract
  ProtoAscentDSLEngine.
  derive-proto-ascent-dsl-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def +PATC-MAX-WEIGHT-DELTA-BP+     5000)
(def +PATC-DEFAULT-MAX-IDLE-EPOCHS+ 8)

(def +VALID-LYAPUNOV-WITNESSES+
  '(monotone-action-set-shrinkage
    bounded-weight-adjustment
    stratified-defeater-derivation))

;; ============================================================================
;; Data Structures
;; ============================================================================

;; Body clause: either positive `match-proto` (with row-polymorphic `...` bindings & guard)
;; or stratified negative `not-exists`.
(defstruct proto-rule-clause
  ((kind        : :symbol)  ;; `'match-proto | 'not-exists`
   (proto-tag   : :symbol)
   (bindings    : :list)    ;; alist of `(slot-sym . var-sym)` or `(slot-sym . const)`
   (guard       : :t)       ;; `#f` or `(op arg1 arg2)` where op in `>=, <=, >, <, =, !=, member?`
   (min-rank    : :fixnum))
  final: #t)

;; Rule head emission target.
(defstruct proto-rule-head
  ((target-relation : :symbol)  ;; e.g. `'dusa/choice-ban`, `'temporal/weight-delta`, `'derived/open-defeater`
   (target-var      : :symbol)  ;; bound variable identifying action/entity (e.g. `'?act`)
   (weight-delta    : :fixnum)  ;; bounded delta in bp for `'temporal/weight-delta`
   (reason          : :string))
  final: #t)

;; Dual-surface homoiconic rule IR (`REQ-PATC-4`).
(defstruct proto-causal-rule
  ((rule-id          : :string)
   (author           : :string)
   (when-all         : :list)   ;; list of `proto-rule-clause`
   (then-emit        : proto-rule-head)
   (lyapunov-witness : :symbol))
  final: #t)

;; Mounted rule entry in the Probationary Rule Registry (`REQ-PATC-6`).
(defstruct proto-rule-entry
  ((rule                : proto-causal-rule)
   (lifecycle           : :symbol)  ;; `'quarantined | 'active-persistent | 'excised-zero-byte`
   (proposer            : :string)
   (endorser            : :t)       ;; `#f` or independent endorser string
   (rank3-confirmations : :fixnum)
   (rank3-refutations   : :fixnum)
   (idle-epochs         : :fixnum)
   (fire-count          : :fixnum)
   (active-bytes        : :fixnum)  ;; `0` when excised!
   (combinator          : :t))      ;; `#f` when excised, else compiled closure `(lambda (slab) -> list-of-emissions)`
  final: #t)

(defstruct proto-rule-admission-verdict
  ((admitted?   : :boolean)
   (rule-id     : :string)
   (gate-failed : :t)       ;; `#f` or `'gate1-sensor-head | 'gate2-unstratified | 'gate3-lyapunov | 'gate4-lineage-regression`
   (reason      : :string)
   (compile-us  : :fixnum))
  final: #t)

(defstruct proto-ascent-eval-result
  ((banned-actions    : :list)  ;; alist `((act-id . reason) ...)`
   (weight-deltas     : :list)  ;; alist `((act-id . delta-bp) ...)`
   (derived-defeaters : :list)  ;; list of `(target . reason)`
   (fired-rules       : :list)  ;; list of `(rule-id . lifecycle)`
   (quarantined-hits  : :fixnum)
   (active-hits       : :fixnum))
  final: #t)

(defstruct proto-rule-registry
  ((entries           : :t)      ;; hash table: rule-id string -> `proto-rule-entry`
   (rule-order        : :list)   ;; list of rule-id strings
   (admitted-count    : :fixnum)
   (rejected-count    : :fixnum)
   (graduated-count   : :fixnum)
   (gc-excised-count  : :fixnum))
  final: #t)

;; ============================================================================
;; Helpers: Variables, Symbol Conversion & Dotted Slot Extraction
;; ============================================================================

(def (%var-sym? x)
  (and (symbol? x)
       (let ((s (symbol->string x)))
         (and (fx> (string-length s) 1)
              (char=? (string-ref s 0) #\?)))))

(def (%ensure-sym x)
  (cond ((symbol? x) x)
        ((string? x) (string->symbol x))
        (else (string->symbol (format "%a" x)))))

(def (%sensor-head? (rel : :symbol))
  (let ((s (symbol->string rel)))
    (and (fx>= (string-length s) 7)
         (string=? (substring s 0 7) "sensor/"))))

(def (%resolve-val val env)
  (if (%var-sym? val)
    (let ((p (assq val env)))
      (if p (cdr p) val))
    val))

(def (%eval-guard guard env)
  (if (not guard)
    #t
    (let* ((op (%ensure-sym (car guard)))
           (a  (%resolve-val (cadr guard) env))
           (b  (%resolve-val (caddr guard) env)))
      (case op
        ((>=)      (and (number? a) (number? b) (>= a b)))
        ((<=)      (and (number? a) (number? b) (<= a b)))
        ((>)       (and (number? a) (number? b) (> a b)))
        ((<)       (and (number? a) (number? b) (< a b)))
        ((=)       (equal? a b))
        ((!=)      (not (equal? a b)))
        ((member?) (and (list? b) (and (member a b) #t)))
        (else      #f)))))

;; ============================================================================
;; Dual-Surface Homoiconic Bijection: Scheme Rule IR <-> JSON Hash (`REQ-PATC-4`)
;; ============================================================================

(def (%clause->json-hash (c : proto-rule-clause))
  (using (cl c :- proto-rule-clause)
    (let ((bind-ht (make-hash-table)))
      (for-each
        (lambda (kv)
          (hash-put! bind-ht (symbol->string (car kv))
                     (if (symbol? (cdr kv)) (symbol->string (cdr kv)) (cdr kv))))
        cl.bindings)
      (if (eq? cl.kind 'not-exists)
        (hash ("not_exists" (symbol->string cl.proto-tag))
              ("where" bind-ht))
        (let ((h (hash ("match_proto" (symbol->string cl.proto-tag))
                       ("bind" bind-ht)
                       ("min_rank" cl.min-rank))))
          (when cl.guard
            (hash-put! h "guard"
                       (map (lambda (x) (if (symbol? x) (symbol->string x) x)) cl.guard)))
          h)))))

(def (%json-hash->clause h)
  (let ((ne (hash-get h "not_exists")))
    (if ne
      (let* ((where-ht (or (hash-get h "where") (hash)))
             (binds (map (lambda (kv)
                           (cons (%ensure-sym (car kv))
                                 (let ((v (cdr kv)))
                                   (if (and (string? v) (fx> (string-length v) 0)
                                            (char=? (string-ref v 0) #\?))
                                     (string->symbol v)
                                     v))))
                         (hash->list where-ht))))
        (proto-rule-clause 'not-exists (%ensure-sym ne) binds #f 0))
      (let* ((mp (%ensure-sym (hash-ref h "match_proto")))
             (bind-ht (or (hash-get h "bind") (hash)))
             (binds (map (lambda (kv)
                           (cons (%ensure-sym (car kv))
                                 (let ((v (cdr kv)))
                                   (if (and (string? v) (fx> (string-length v) 0)
                                            (char=? (string-ref v 0) #\?))
                                     (string->symbol v)
                                     v))))
                         (hash->list bind-ht)))
             (raw-g (hash-get h "guard"))
             (guard (and (list? raw-g) (fx= (length raw-g) 3)
                         (map (lambda (x)
                                (if (and (string? x)
                                         (or (member x '(">=" "<=" ">" "<" "=" "!=" "member?"))
                                             (and (fx> (string-length x) 0)
                                                  (char=? (string-ref x 0) #\?))))
                                  (string->symbol x)
                                  x))
                              raw-g)))
             (mrank (or (hash-get h "min_rank") 0)))
        (proto-rule-clause 'match-proto mp binds guard mrank)))))

(def (proto-rule->json-hash (rule : proto-causal-rule))
  (using (r rule :- proto-causal-rule)
    (using (hd r.then-emit :- proto-rule-head)
      (hash ("$proto" "dsl/proto-causal-rule-v1")
            ("rule_id" r.rule-id)
            ("author" r.author)
            ("when_all" (map %clause->json-hash r.when-all))
            ("then_emit"
             (hash ("target_relation" (symbol->string hd.target-relation))
                   ("target_var" (symbol->string hd.target-var))
                   ("weight_delta" hd.weight-delta)
                   ("unsat_witness_reason" hd.reason)))
            ("lyapunov_termination_witness" (symbol->string r.lyapunov-witness))))))

(def (json-hash->proto-rule h)
  (let* ((proto-v (hash-get h "$proto"))
         (_ (unless (equal? proto-v "dsl/proto-causal-rule-v1")
              (error "json-hash->proto-rule: unsupported $proto" proto-v)))
         (rid (hash-ref h "rule_id"))
         (author (or (hash-get h "author") "unknown-agent"))
         (clauses (map %json-hash->clause (hash-ref h "when_all")))
         (emit-h (hash-ref h "then_emit"))
         (trel (%ensure-sym (hash-ref emit-h "target_relation")))
         (tvar (%ensure-sym (or (hash-get emit-h "target_var")
                                (hash-get emit-h "action_none_of")
                                "?act")))
         (wdelta (or (hash-get emit-h "weight_delta") 0))
         (reason (or (hash-get emit-h "unsat_witness_reason") "dynamic-rule-triggered"))
         (wit (%ensure-sym (or (hash-get h "lyapunov_termination_witness") "none"))))
    (proto-causal-rule rid author clauses
                       (proto-rule-head trel tvar wdelta reason)
                       wit)))

;; ============================================================================
;; Pure-Scheme Combinator Closure Compiler (`0 gsc`, 1-cycle Bloom pre-filter!)
;; ============================================================================

(def (%compile-rule-combinator (rule : proto-causal-rule))
  (using (r rule :- proto-causal-rule)
    (let* ((clauses r.when-all)
           (pos-clauses (filter (lambda (c) (eq? (proto-rule-clause-kind c) 'match-proto)) clauses))
           (neg-clauses (filter (lambda (c) (eq? (proto-rule-clause-kind c) 'not-exists)) clauses))
           (head r.then-emit)
           (trel (proto-rule-head-target-relation head))
           (tvar (proto-rule-head-target-var head))
           (wdelta (proto-rule-head-weight-delta head))
           (reason (proto-rule-head-reason head)))
      (lambda (slab)
        ;; Step 1: Join positive `match-proto` clauses via 60-bit `fxand` Bloom pre-filter!
        (let ((envs
               (let join-lp ((cs pos-clauses) (cur-envs '(())))
                 (if (or (null? cs) (null? cur-envs))
                   cur-envs
                   (let* ((cl (car cs))
                          (ptag (proto-rule-clause-proto-tag cl))
                          (binds (proto-rule-clause-bindings cl))
                          (req-slots (filter (lambda (s) (not (eq? s '$id))) (map car binds)))
                          (mrank (proto-rule-clause-min-rank cl))
                          (guard (proto-rule-clause-guard cl))
                          ;; 1-cycle 60-bit `fxand` Bloom scan on the flat `u64vector` slab!
                          (cand-eids (proto-slab-row-match-entities slab ptag req-slots mrank))
                          (next-envs '()))
                     (for-each
                       (lambda (env)
                         (for-each
                           (lambda (eid)
                             (let bind-lp ((bs binds) (e env) (ok? #t))
                               (if (not ok?)
                                 #f
                                 (if (null? bs)
                                   (when (%eval-guard guard e)
                                     (set! next-envs (cons e next-envs)))
                                   (let* ((slot-sym (caar bs))
                                          (pat      (cdar bs))
                                          (val (if (eq? slot-sym '$id)
                                                 (proto-slab-entity-ext-id slab eid)
                                                 (proto-slab-get-slot slab eid slot-sym))))
                                     (cond
                                       ((%var-sym? pat)
                                        (let ((bound (assq pat e)))
                                          (if bound
                                            (bind-lp (cdr bs) e (equal? (cdr bound) val))
                                            (bind-lp (cdr bs) (cons (cons pat val) e) #t))))
                                       (else
                                        (bind-lp (cdr bs) e (equal? pat val)))))))))
                           cand-eids))
                       cur-envs)
                     (join-lp (cdr cs) (reverse next-envs)))))))
          ;; Step 2: Filter environments through stratified `not-exists` clauses
          (let ((surviving
                 (filter
                   (lambda (env)
                     (let neg-lp ((ncs neg-clauses))
                       (if (null? ncs)
                         #t
                         (let* ((nc (car ncs))
                                (ptag (proto-rule-clause-proto-tag nc))
                                (where-binds (proto-rule-clause-bindings nc))
                                (req-slots (map car where-binds))
                                (cands (proto-slab-row-match-entities slab ptag req-slots 0))
                                (exists-match?
                                 (let chk ((eids cands))
                                   (if (null? eids)
                                     #f
                                     (let* ((eid (car eids))
                                            (all-eq?
                                             (let blp ((bs where-binds))
                                               (or (null? bs)
                                                   (let* ((s (caar bs))
                                                          (expected (%resolve-val (cdar bs) env))
                                                          (actual (proto-slab-get-slot slab eid s)))
                                                     (and (equal? actual expected)
                                                          (blp (cdr bs))))))))
                                       (or all-eq? (chk (cdr eids))))))))
                           (if exists-match? #f (neg-lp (cdr ncs)))))))
                   envs)))
            ;; Step 3: Project emissions
            (map (lambda (env)
                   (list trel (%resolve-val tvar env) wdelta reason))
                 surviving)))))))

;; ============================================================================
;; 4-Gate Static Meta-Compiler & CLOS-MOP Policies (`REQ-PATC-5 & 6`)
;; ============================================================================

;; Stratified negation acyclicity checker (`Gate 2`):
;; Builds directed graph `head-rel -> body-rel` labeled `'pos` or `'neg` across all active
;; rules + candidate rule, and rejects any cycle containing at least one `'neg` edge!
(def (%negation-stratified? (reg : proto-rule-registry) (cand : proto-causal-rule))
  (using (rg reg :- proto-rule-registry)
    (let ((edges (make-hash-table-eq)))
      (def (add-rule-edges! r)
        (let ((hrel (proto-rule-head-target-relation (proto-causal-rule-then-emit r))))
          (for-each
            (lambda (cl)
              (let ((btag (proto-rule-clause-proto-tag cl))
                    (neg? (eq? (proto-rule-clause-kind cl) 'not-exists)))
                (hash-put! edges hrel
                           (cons (cons btag neg?) (hash-ref edges hrel '())))))
            (proto-causal-rule-when-all r))))
      (for-each
        (lambda (rid)
          (let ((ent (hash-get rg.entries rid)))
            (when (and ent (not (eq? (proto-rule-entry-lifecycle ent) 'excised-zero-byte)))
              (add-rule-edges! (proto-rule-entry-rule ent)))))
        rg.rule-order)
      (add-rule-edges! cand)
      ;; For every negative edge `(u -> v)`, check if `u` is reachable from `v`!
      (let ((has-neg-cycle? #f))
        (for-each
          (lambda (kv)
            (let ((u (car kv)))
              (for-each
                (lambda (e)
                  (when (cdr e) ;; negative edge `u ->~ v`
                    (let ((start (car e))
                          (visited (make-hash-table-eq)))
                      (let dfs ((node start))
                        (cond
                          ((eq? node u) (set! has-neg-cycle? #t))
                          ((hash-get visited node) #f)
                          (else
                           (hash-put! visited node #t)
                           (for-each (lambda (ne) (dfs (car ne)))
                                     (hash-ref edges node '()))))))))
                (cdr kv))))
          (hash->list edges))
        (not has-neg-cycle?)))))

;; Golden historical Lineage replay gate (`Gate 4`, `REQ-LECQC-2`):
;; `golden-snapshots` is a list of `(slab . expected-legal-action-list)`.
(def (%lineage-golden-false-prunings comb (golden-snapshots : :list))
  (let lp ((snaps golden-snapshots) (fp 0))
    (if (null? snaps)
      fp
      (let* ((snap (car snaps))
             (slab (car snap))
             (legal-acts (cdr snap))
             (emissions (comb slab))
             (bad-bans
              (let blp ((ems emissions) (c 0))
                (if (null? ems)
                  c
                  (let ((em (car ems)))
                    (if (and (eq? (car em) 'dusa/choice-ban)
                             (member (cadr em) legal-acts))
                      (blp (cdr ems) (fx+ c 1))
                      (blp (cdr ems) c)))))))
        (lp (cdr snaps) (fx+ fp bad-bans))))))

(.def RuleMetaCompilerBase.
  compiler-id: 'rule-meta-compiler-base
  max-weight-delta-bp: +PATC-MAX-WEIGHT-DELTA-BP+)

(.def (StrictFourGateCompiler. self [RuleMetaCompilerBase.])
  compiler-id: 'strict-four-gate-static-meta-compiler
  max-weight-delta-bp: +PATC-MAX-WEIGHT-DELTA-BP+)

;; CLOS-MOP Generic 1: Check all 4 static gates (`Lean 4 Thm 11..13`).
;; Returns `(values ok? failed-gate-or-#f reason comb-or-#f)`.
(.defgeneric meta-compiler-check-gates (compiler reg rule golden-snapshots))

(.defmethod (meta-compiler-check-gates (compiler (prototype StrictFourGateCompiler.))
                                       reg rule golden-snapshots)
  (let* ((hd (proto-causal-rule-then-emit rule))
         (trel (proto-rule-head-target-relation hd))
         (wdelta (abs (proto-rule-head-weight-delta hd)))
         (wit (proto-causal-rule-lyapunov-witness rule))
         (max-d (.@ compiler max-weight-delta-bp)))
    (cond
      ;; Gate 1: `sensor/*` head write forbidden (`Lean 4 Thm 11`)
      ((%sensor-head? trel)
       (values #f 'gate1-sensor-head
               (format "Gate 1 blocked: dynamic rule cannot write rank-3 sensor head %a" trel)
               #f))
      ;; Gate 2: Stratified negation acyclicity (`Lean 4 Thm 12`)
      ((not (%negation-stratified? reg rule))
       (values #f 'gate2-unstratified
               "Gate 2 blocked: cyclic negative dependency violates stratification"
               #f))
      ;; Gate 3: Bounded Lyapunov termination witness (`Lean 4 Thm 12`)
      ((or (not (memq wit +VALID-LYAPUNOV-WITNESSES+))
           (fx> wdelta max-d))
       (values #f 'gate3-lyapunov
               (format "Gate 3 blocked: invalid Lyapunov witness=%a or |delta|=%a > %a"
                       wit wdelta max-d)
               #f))
      (else
       ;; Compile pure-Scheme combinator closure & run Gate 4 historical Lineage replay (`Lean 4 Thm 13`)
       (let* ((comb (%compile-rule-combinator rule))
              (fp (%lineage-golden-false-prunings comb golden-snapshots)))
         (if (fx> fp 0)
           (values #f 'gate4-lineage-regression
                   (format "Gate 4 blocked: %a false prunings on golden Lineage ProofCerts" fp)
                   #f)
           (values #t #f "all-4-gates-passed" comb)))))))

;; CLOS-MOP Generic 2: Probationary Rule Graduation Policy (`Lean 4 Thm 14`).
(.defgeneric probationary-rule-can-graduate? (compiler entry endorser golden-false-prunings))

(.defmethod (probationary-rule-can-graduate? (compiler (prototype StrictFourGateCompiler.))
                                             entry endorser golden-false-prunings)
  (using (e entry :- proto-rule-entry)
    (and (eq? e.lifecycle 'quarantined)
         (string? endorser)
         (not (string=? e.proposer endorser))
         (fx>= e.rank3-confirmations 1)
         (fx= e.rank3-refutations 0)
         (fx= golden-false-prunings 0))))

;; ============================================================================
;; Probationary Rule Registry & Execution API (`REQ-PATC-5 & 6`)
;; ============================================================================

(def (create-proto-rule-registry)
  (proto-rule-registry (make-hash-table) '() 0 0 0 0))

(def (proto-registry-get-entry (reg : proto-rule-registry) (rule-id : :string))
  (using (rg reg :- proto-rule-registry)
    (hash-get rg.entries rule-id)))

(def (proto-registry-admit-rule! (reg : proto-rule-registry)
                                 (rule : proto-causal-rule)
                                 (golden-snapshots : :list := '())
                                 (compiler : :t := StrictFourGateCompiler.))
  (using (rg reg :- proto-rule-registry)
    (let* ((t0 (host-clock-now-s))
           (rid (proto-causal-rule-rule-id rule)))
      (let-values (((ok? failed-gate reason comb)
                    (meta-compiler-check-gates compiler reg rule golden-snapshots)))
        (let* ((t1 (host-clock-now-s))
               (us (inexact->exact (round (* (- t1 t0) 1000000.0)))))
          (if (not ok?)
            (begin
              (set! rg.rejected-count (fx+ rg.rejected-count 1))
              (proto-rule-admission-verdict #f rid failed-gate reason us))
            (let ((entry (proto-rule-entry
                           rule 'quarantined (proto-causal-rule-author rule) #f
                           0 0 0 0 256 comb)))
              (unless (hash-get rg.entries rid)
                (set! rg.rule-order (append rg.rule-order (list rid))))
              (hash-put! rg.entries rid entry)
              (set! rg.admitted-count (fx+ rg.admitted-count 1))
              (proto-rule-admission-verdict #t rid #f reason us))))))))

(def (proto-registry-admit-json-rule! (reg : proto-rule-registry)
                                      json-hash
                                      (golden-snapshots : :list := '())
                                      (compiler : :t := StrictFourGateCompiler.))
  (proto-registry-admit-rule! reg (json-hash->proto-rule json-hash) golden-snapshots compiler))

;; Independent `rank-3` CLI positive confirmation -> attempts graduation (`Lean 4 Thm 14`).
(def (proto-registry-confirm-rank3! (reg : proto-rule-registry)
                                    (rule-id : :string)
                                    (endorser : :string)
                                    (golden-false-prunings : :fixnum := 0)
                                    (compiler : :t := StrictFourGateCompiler.))
  (using (rg reg :- proto-rule-registry)
    (let ((ent (hash-get rg.entries rule-id)))
      (if (not ent)
        #f
        (using (e ent :- proto-rule-entry)
          (if (or (not (eq? e.lifecycle 'quarantined))
                  (string=? e.proposer endorser))
            #f ;; Self-endorsement blocked (`REQ-LECQC-4`, `Lean 4 Thm 14`)!
            (begin
              (set! e.rank3-confirmations (fx+ e.rank3-confirmations 1))
              (set! e.endorser endorser)
              (if (probationary-rule-can-graduate? compiler ent endorser golden-false-prunings)
                (begin
                  (set! e.lifecycle 'active-persistent)
                  (set! rg.graduated-count (fx+ rg.graduated-count 1))
                  #t)
                #f))))))))

;; Refute a probationary rule via `rank-3` counter-evidence -> immediate 0-byte GC (`Lean 4 Thm 15`)!
(def (proto-registry-refute-rule! (reg : proto-rule-registry) (rule-id : :string))
  (using (rg reg :- proto-rule-registry)
    (let ((ent (hash-get rg.entries rule-id)))
      (if (not ent)
        #f
        (using (e ent :- proto-rule-entry)
          (set! e.rank3-refutations (fx+ e.rank3-refutations 1))
          (unless (eq? e.lifecycle 'excised-zero-byte)
            (set! e.lifecycle 'excised-zero-byte)
            (set! e.active-bytes 0)
            (set! e.combinator #f)
            (set! rg.gc-excised-count (fx+ rg.gc-excised-count 1)))
          #t)))))

;; Advance epoch and run 0-byte Probationary Rule GC on idle quarantined rules (`Lean 4 Thm 15`).
(def (proto-registry-gc-epoch! (reg : proto-rule-registry)
                               (max-idle-epochs : :fixnum := +PATC-DEFAULT-MAX-IDLE-EPOCHS+))
  (using (rg reg :- proto-rule-registry)
    (let ((excised 0))
      (for-each
        (lambda (rid)
          (let ((ent (hash-get rg.entries rid)))
            (when ent
              (using (e ent :- proto-rule-entry)
                (when (eq? e.lifecycle 'quarantined)
                  (set! e.idle-epochs (fx+ e.idle-epochs 1))
                  (when (or (fx> e.rank3-refutations 0)
                            (fx>= e.idle-epochs max-idle-epochs))
                    (set! e.lifecycle 'excised-zero-byte)
                    (set! e.active-bytes 0)
                    (set! e.combinator #f)
                    (set! rg.gc-excised-count (fx+ rg.gc-excised-count 1))
                    (set! excised (fx+ excised 1))))))))
        rg.rule-order)
      excised)))

;; Evaluate all mounted combinators over `slab`.
;; `include-quarantined?`: when `#f`, only `'active-persistent` rules enforce hard bans/weights;
;; when `#t`, probationary rules also fire (for shadow verification & hit-rate tracking).
(def (proto-ascent-evaluate! (reg : proto-rule-registry)
                             (slab : proto-slot-slab)
                             (include-quarantined? : :boolean := #t))
  (using (rg reg :- proto-rule-registry)
    (let ((bans '()) (wdels '()) (defs '()) (fired '()) (q-hits 0) (a-hits 0))
      (for-each
        (lambda (rid)
          (let ((ent (hash-get rg.entries rid)))
            (when ent
              (using (e ent :- proto-rule-entry)
                (let ((lc e.lifecycle)
                      (comb e.combinator))
                  (when (and comb
                             (or (eq? lc 'active-persistent)
                                 (and include-quarantined? (eq? lc 'quarantined))))
                    (let ((ems (comb slab)))
                      (unless (null? ems)
                        (set! e.fire-count (fx+ e.fire-count (length ems)))
                        (set! e.idle-epochs 0)
                        (set! fired (cons (cons rid lc) fired))
                        (if (eq? lc 'quarantined)
                          (set! q-hits (fx+ q-hits (length ems)))
                          (set! a-hits (fx+ a-hits (length ems))))
                        (for-each
                          (lambda (em)
                            (let ((rel (car em))
                                  (tgt (cadr em))
                                  (wd  (caddr em))
                                  (rsn (cadddr em)))
                              (case rel
                                ((dusa/choice-ban)
                                 (set! bans (cons (cons tgt rsn) bans)))
                                ((temporal/weight-delta)
                                 (set! wdels (cons (cons tgt wd) wdels)))
                                ((derived/open-defeater)
                                 (set! defs (cons (cons tgt rsn) defs))))))
                          ems)))))))))
        rg.rule-order)
      (proto-ascent-eval-result
        (reverse bans) (reverse wdels) (reverse defs) (reverse fired) q-hits a-hits))))

(def (proto-registry-telemetry (reg : proto-rule-registry))
  (using (rg reg :- proto-rule-registry)
    (let ((q 0) (a 0) (x 0) (active-bytes 0))
      (for-each
        (lambda (rid)
          (let ((ent (hash-get rg.entries rid)))
            (when ent
              (using (e ent :- proto-rule-entry)
                (set! active-bytes (fx+ active-bytes e.active-bytes))
                (case e.lifecycle
                  ((quarantined)       (set! q (fx+ q 1)))
                  ((active-persistent) (set! a (fx+ a 1)))
                  ((excised-zero-byte) (set! x (fx+ x 1))))))))
        rg.rule-order)
      (hash ("admitted" rg.admitted-count)
            ("rejected" rg.rejected-count)
            ("quarantined" q)
            ("active_persistent" a)
            ("excised_zero_byte" x)
            ("total_active_bytes" active-bytes)))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type (ProtoRuleRegistryType @ Type.)
  .element?: proto-rule-registry?)

(define-type ProtoAscentDSLContract
  (.cc (Record engine-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               max-weight-delta-bp: [Integer]
               default-compiler: [Object]
               make-registry: [(.cc Function. inputs: [] outputs: [ProtoRuleRegistryType])]
               admit-json-rule!: [(.cc Function. inputs: [ProtoRuleRegistryType Object] optional: [List Object] outputs: [Object])]
               evaluate!: [(.cc Function. inputs: [ProtoRuleRegistryType ProtoSlotSlabType] optional: [Bool] outputs: [Object])]
               telemetry: [(.cc Function. inputs: [ProtoRuleRegistryType] outputs: [Object])])
       identity: 'reasoning/temporal-causality/proto-ascent-dsl-contract
       sealed: #t))

(.def ProtoAscentDSLEngine.
  engine-id: 'proto-ascent-tc-dynamic-prototype-dsl-engine
  zero-ffi?: #t
  max-weight-delta-bp: +PATC-MAX-WEIGHT-DELTA-BP+
  default-compiler: StrictFourGateCompiler.
  make-registry: create-proto-rule-registry
  admit-json-rule!: proto-registry-admit-json-rule!
  evaluate!: proto-ascent-evaluate!
  telemetry: proto-registry-telemetry)

(def (derive-proto-ascent-dsl-engine (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay ProtoAscentDSLEngine.)))
    (unless (element? ProtoAscentDSLContract derived)
      (error "derive-proto-ascent-dsl-engine: violates ProtoAscentDSLContract" derived))
    derived))
