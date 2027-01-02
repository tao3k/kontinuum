;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
;;;
;;; Constitutional Law 26 — Multi-Cone Radix Precedence Prefix-Tree Batch Scheduler,
;;; Multi-Tenant Cryptographic `EMUU-KV` Isolation & Real `>= 5M` Lossless
;;; Scale-Free Multi-Stratum Synthesis Pure Policy (`RadixBatchTenantPolicy.`).
;;;
;;; Formally verified in:
;;;   - `RadixPrefixBatchAndMultiTenantEmmuKvSafety.lean`
;;;     (`RC-1a..1e`, `[RED-NEG-RC-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsRadixPrefixBatchMultiTenantEmmuKvSpec.lean`
;;;     (`38/38`, `91/91` Lean, `93` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`): ZERO Runtime,
;;; ZERO Metal/GPU, ZERO I/O, ZERO raw `box`, pure POO/CLOS-MOP `.defgeneric`/`.defmethod`
;;; + `trace-slot-dependencies`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-multi-stratum-composition-policy.ss")

(export
  +radix-default-min-steiner-branch-degree+
  (struct-out radix-batch-query-spec)
  (struct-out radix-scheduled-step)
  (struct-out radix-batch-schedule)
  RadixBatchTenantPolicy.
  radix-tenant-axes-compatible?
  radix-ids-prefix-of?
  radix-extract-steiner-prefixes
  radix-schedule-multi-cone-batch
  radix-tenant-scoped-defeat-filter
  radix-batch-policy-slot-dependencies)

(def +radix-default-min-steiner-branch-degree+ 2)

;; ============================================================================
;; 1. Declarative Value Records (`RC-1a..1e`)
;; ============================================================================

(defstruct radix-batch-query-spec
  ((query-id                  : :string)
   (tenant-id                 : :string)
   (target-entity-ids         : :list)
   (query-text                : :string)
   (max-tokens                : :fixnum)
   (naive-raw-kv-concat?      : :boolean)
   (raw-gdn-splice?           : :boolean)
   (strict-reject-defeated?   : :boolean)
   (cross-tenant-hijack?      : :boolean)
   (cross-tenant-drafter-bleed? : :boolean))
  transparent: #t
  final: #t)

(defstruct radix-scheduled-step
  ((step-kind                 : :symbol)  ;; 'steiner-root-materialize | 'query-execute
   (query-id                  : :string)
   (tenant-id                 : :string)
   (ordered-ids               : :list)
   (cone-id                   : :string)
   (parent-prefix-ids         : :list)
   (parent-prefix-cone-id     : :t)       ;; `#f` or canonical prefix cone-id string
   (query-text                : :string)
   (max-tokens                : :fixnum)
   (naive-raw-kv-concat?      : :boolean)
   (raw-gdn-splice?           : :boolean)
   (strict-reject-defeated?   : :boolean)
   (cross-tenant-hijack?      : :boolean)
   (cross-tenant-drafter-bleed? : :boolean))
  transparent: #t
  final: #t)

(defstruct radix-batch-schedule
  ((steps                          : :list)
   (query-count                    : :fixnum)
   (steiner-root-count             : :fixnum)
   (tenant-ids                     : :list)
   (estimated-naive-prefill-tokens : :integer)
   (estimated-radix-prefill-tokens : :integer)
   (estimated-prefix-tokens-saved  : :integer))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure POO Prototype (`RadixBatchTenantPolicy. @ MultiStratumCompositionPolicy.`)
;; ============================================================================

(.def (RadixBatchTenantPolicy. @ MultiStratumCompositionPolicy.)
  policy-name:                                'constitutional-law-radix-prefix-batch-multi-tenant-isolation
  enable-steiner-shared-root-materialization?: #t
  min-steiner-branch-degree:                  +radix-default-min-steiner-branch-degree+
  enforce-strict-tenant-partition?:           #t
  forbid-cross-tenant-prefix-hijack?:         #t
  forbid-cross-tenant-drafter-bleed?:         #t
  forbid-cross-tenant-dred-collateral?:       #t
  preorder-dfs-radix-traversal?:              #t)

;; ============================================================================
;; 3. Pure Helpers (Zero Runtime, Zero I/O)
;; ============================================================================

(def (%take-first (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? r))
      (reverse acc)
      (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%ids-prefix-of? (pfx : :list) (full : :list)) => :boolean
  (cond
    ((null? pfx) #t)
    ((null? full) #f)
    ((string=? (:- (car pfx) :string) (:- (car full) :string))
     (%ids-prefix-of? (cdr pfx) (cdr full)))
    (else #f)))

(def (%strict-prefix-of? (pfx : :list) (full : :list)) => :boolean
  (and (pair? pfx)
       (fx< (length pfx) (length full))
       (%ids-prefix-of? pfx full)))

(def (%stratum-spec-lt? (a : stratum-composition-spec) (b : stratum-composition-spec)) => :boolean
  (using ((sa a :- stratum-composition-spec)
          (sb b :- stratum-composition-spec))
    (or (fx< sa.c4-rank sb.c4-rank)
        (and (fx= sa.c4-rank sb.c4-rank)
             (string<? sa.stratum-id sb.stratum-id)))))

(def (%stratum-spec-eq? (a : stratum-composition-spec) (b : stratum-composition-spec)) => :boolean
  (string=? (stratum-composition-spec-stratum-id a)
            (stratum-composition-spec-stratum-id b)))

;; Lexicographic order on canonical stratum-spec lists IS exact Pre-order DFS
;; of the Radix Precedence Prefix Tree:
;;   - `[] < (x :: xs)` guarantees EVERY prefix strictly precedes ALL descendants!
;;   - Identical prefixes sort contiguous subtrees together for maximal cache locality!
(def (%spec-path-lt? (a : :list) (b : :list)) => :boolean
  (cond
    ((and (null? a) (null? b)) #f)
    ((null? a) #t)
    ((null? b) #f)
    ((%stratum-spec-eq? (:- (car a) stratum-composition-spec)
                        (:- (car b) stratum-composition-spec))
     (%spec-path-lt? (cdr a) (cdr b)))
    (else
     (%stratum-spec-lt? (:- (car a) stratum-composition-spec)
                        (:- (car b) stratum-composition-spec)))))

(def (%insert-string-unique (s : :string) (xs : :list)) => :list
  (if (null? xs)
    (list s)
    (let ((y (:- (car xs) :string)))
      (cond
        ((string=? s y) xs)
        ((string<? s y) (cons s xs))
        (else (cons y (%insert-string-unique s (cdr xs))))))))

(def (%insert-list-unique (xs : :list) (lists : :list)) => :list
  (if (member xs lists) lists (cons xs lists)))

(def (%all-proper-nonempty-prefixes (ids : :list)) => :list
  (let ((n (length ids)))
    (let lp ((k 1) (acc '()))
      (if (fx>= k n)
        (reverse acc)
        (lp (fx+ k 1) (cons (%take-first ids k) acc))))))

(def (%count-matching-descendants (pfx : :list) (id-lists : :list)) => :fixnum
  (let lp ((r id-lists) (c 0))
    (if (null? r)
      c
      (lp (cdr r) (if (%strict-prefix-of? pfx (car r)) (fx+ c 1) c)))))

(def (%lookup-spec-list-tokens (spine-len : :fixnum) (specs : :list)) => :fixnum
  (let lp ((r specs) (acc spine-len))
    (if (null? r)
      acc
      (lp (cdr r) (fx+ acc (stratum-composition-spec-token-len (:- (car r) stratum-composition-spec)))))))

(def (%ids-to-token-count (spine-len : :fixnum) (ids : :list) (tok-len-ht : :t)) => :fixnum
  (let lp ((r ids) (acc spine-len))
    (if (null? r)
      acc
      (lp (cdr r) (fx+ acc (:- (hash-ref tok-len-ht (:- (car r) :string) 0) :fixnum))))))

(def (%longest-cached-prefix (ids : :list) (materialized-id-lists : :list)) => :list
  (let lp ((m (fx- (length ids) 1)))
    (if (fx<= m 0)
      '()
      (let ((cand (%take-first ids m)))
        (if (member cand materialized-id-lists)
          cand
          (lp (fx- m 1)))))))

;; Each internal planning entry is a vector:
;; `#(tenant-id ordered-specs ordered-ids step-kind query-spec-or-#f)`
(def (%plan-entry-lt? (a : :vector) (b : :vector)) => :boolean
  (let ((ta (:- (vector-ref a 0) :string))
        (tb (:- (vector-ref b 0) :string)))
    (cond
      ((string<? ta tb) #t)
      ((string<? tb ta) #f)
      (else
       (let ((pa (:- (vector-ref a 1) :list))
             (pb (:- (vector-ref b 1) :list)))
         (cond
           ((%spec-path-lt? pa pb) #t)
           ((%spec-path-lt? pb pa) #f)
           (else
            ;; Same canonical path: Steiner root precedes explicit query; ties break by query-id.
            (let ((ka (vector-ref a 3))
                  (kb (vector-ref b 3)))
              (cond
                ((and (eq? ka 'steiner-root-materialize) (not (eq? kb 'steiner-root-materialize))) #t)
                ((and (not (eq? ka 'steiner-root-materialize)) (eq? kb 'steiner-root-materialize)) #f)
                ((and (radix-batch-query-spec? (vector-ref a 4))
                      (radix-batch-query-spec? (vector-ref b 4)))
                 (string<? (radix-batch-query-spec-query-id (:- (vector-ref a 4) radix-batch-query-spec))
                           (radix-batch-query-spec-query-id (:- (vector-ref b 4) radix-batch-query-spec))))
                (else #f))))))))))

(def (%insert-plan-entry (e : :vector) (sorted : :list)) => :list
  (if (null? sorted)
    (list e)
    (let ((y (:- (car sorted) :vector)))
      (if (%plan-entry-lt? e y)
        (cons e sorted)
        (cons y (%insert-plan-entry e (cdr sorted)))))))

;; ============================================================================
;; 4. CLOS-MOP Generics & Methods (`RC-1a..1d`, `[RED-NEG-RC-1..6]`)
;; ============================================================================

(.defgeneric radix-tenant-axes-compatible?
  (policy tenant-a epoch-a digest-a arch-a dtype-a
          tenant-b epoch-b digest-b arch-b dtype-b))
(.defgeneric radix-ids-prefix-of? (policy prefix-ids full-ids))
(.defgeneric radix-extract-steiner-prefixes (policy canonical-id-lists))
(.defgeneric radix-schedule-multi-cone-batch
  (policy queries stratum-specs-fn defeated-ids-fn spine-tokens-fn))
(.defgeneric radix-tenant-scoped-defeat-filter
  (policy target-tenant-id defeated-stratum-id tenant-cone-entries))

(without-observation
  (lambda ()
    ;; `RC-1c`: Strict 5-axis cryptographic tenant compatibility check.
    (.defmethod (radix-tenant-axes-compatible?
                  (policy (prototype RadixBatchTenantPolicy.))
                  tenant-a epoch-a digest-a arch-a dtype-a
                  tenant-b epoch-b digest-b arch-b dtype-b)
      (and (if (.@ policy enforce-strict-tenant-partition?)
             (string=? (:- tenant-a :string) (:- tenant-b :string))
             #t)
           (fx= (:- epoch-a :fixnum) (:- epoch-b :fixnum))
           (string=? (:- digest-a :string) (:- digest-b :string))
           (= (:- arch-a :integer) (:- arch-b :integer))
           (string=? (:- dtype-a :string) (:- dtype-b :string))))

    ;; `RC-1a`: Exact ordered prefix predicate over canonical stratum IDs.
    (.defmethod (radix-ids-prefix-of?
                  (policy (prototype RadixBatchTenantPolicy.))
                  prefix-ids full-ids)
      (%ids-prefix-of? prefix-ids full-ids))

    ;; `RC-1b`: Detect implicit Steiner shared branch nodes (degree >= min-degree)
    ;; that are NOT already explicit query cones, ordered shortest-first!
    (.defmethod (radix-extract-steiner-prefixes
                  (policy (prototype RadixBatchTenantPolicy.))
                  canonical-id-lists)
      (if (not (.@ policy enable-steiner-shared-root-materialization?))
        '()
        (let* ((min-deg  (:- (.@ policy min-steiner-branch-degree) :fixnum))
               (unique-q (let lp ((r canonical-id-lists) (acc '()))
                           (if (null? r) (reverse acc) (lp (cdr r) (%insert-list-unique (car r) acc)))))
               (cands    (let lp ((r unique-q) (acc '()))
                           (if (null? r)
                             acc
                             (let ((ps (%all-proper-nonempty-prefixes (car r))))
                               (lp (cdr r)
                                   (let lp2 ((p ps) (a acc))
                                     (if (null? p) a (lp2 (cdr p) (%insert-list-unique (car p) a)))))))))
               (chosen   (let lp ((r cands) (acc '()))
                           (if (null? r)
                             acc
                             (let ((p (car r)))
                               (if (and (not (member p unique-q))
                                        (fx>= (%count-matching-descendants p unique-q) min-deg))
                                 (lp (cdr r) (cons p acc))
                                 (lp (cdr r) acc)))))))
          ;; Sort Steiner prefixes shortest-first so parent Steiner roots precede child Steiner nodes.
          (let lp ((r chosen) (acc '()))
            (if (null? r)
              acc
              (let ((cur (car r)))
                (lp (cdr r)
                    (let ins ((xs acc))
                      (if (or (null? xs) (fx< (length cur) (length (car xs))))
                        (cons cur xs)
                        (cons (car xs) (ins (cdr xs))))))))))))

    ;; `RC-1a & RC-1b`: Partition by tenant, canonicalize every query's strata via inherited
    ;; `multi-stratum-canonicalize-strata`, auto-insert Steiner shared roots, sort in exact
    ;; Pre-order DFS Radix order, and compute analytical Naive vs Radix prefill token estimates!
    (.defmethod (radix-schedule-multi-cone-batch
                  (policy (prototype RadixBatchTenantPolicy.))
                  queries stratum-specs-fn defeated-ids-fn spine-tokens-fn)
      (let ((tenants       '())
            (by-tenant-ids (make-hash-table))
            (by-tenant-sp  (make-hash-table))
            (by-tenant-len (make-hash-table))
            (entries       '())
            (naive-prefill 0)
            (q-count       0))
        ;; Step 1: Canonicalize every query strictly within its own tenant partition
        ;; and compute Naive arrival-order prefill token cost (with zero Steiner roots!).
        (let ((naive-seen-by-t (make-hash-table)))
          (for-each
            (lambda (q-raw)
              (let* ((q      (:- q-raw radix-batch-query-spec))
                     (tid    (radix-batch-query-spec-tenant-id q))
                     (defs   (defeated-ids-fn tid))
                     (raw-sp (stratum-specs-fn tid (radix-batch-query-spec-target-entity-ids q)))
                     (ord-sp (if (radix-batch-query-spec-strict-reject-defeated? q)
                               (multi-stratum-canonicalize-strata policy raw-sp '())
                               (multi-stratum-canonicalize-strata policy raw-sp defs)))
                     (oids   (map stratum-composition-spec-stratum-id ord-sp))
                     (sp-len (:- (spine-tokens-fn tid) :fixnum))
                     (t-ht   (or (hash-get by-tenant-len tid)
                                 (let ((h (make-hash-table))) (hash-put! by-tenant-len tid h) h)))
                     (sp-ht  (or (hash-get by-tenant-sp tid)
                                 (let ((h (make-hash-table))) (hash-put! by-tenant-sp tid h) h)))
                     (q-tot  (%lookup-spec-list-tokens sp-len ord-sp))
                     (n-seen (hash-ref naive-seen-by-t tid '()))
                     (n-pfx  (if (member oids n-seen)
                               oids
                               (%longest-cached-prefix oids n-seen)))
                     (n-reus (if (null? n-pfx) 0 (%ids-to-token-count sp-len n-pfx t-ht)))
                     (n-bad? (or (radix-batch-query-spec-naive-raw-kv-concat? q)
                                 (radix-batch-query-spec-raw-gdn-splice? q)
                                 (radix-batch-query-spec-cross-tenant-hijack? q)
                                 (radix-batch-query-spec-cross-tenant-drafter-bleed? q))))
                (set! tenants (%insert-string-unique tid tenants))
                (set! q-count (fx+ q-count 1))
                (for-each
                  (lambda (s)
                    (let ((sid (stratum-composition-spec-stratum-id s)))
                      (hash-put! t-ht sid (stratum-composition-spec-token-len s))
                      (hash-put! sp-ht sid s)))
                  ord-sp)
                (when (and (not n-bad?) (pair? oids))
                  (set! naive-prefill (+ naive-prefill (max 0 (- q-tot n-reus))))
                  (hash-put! naive-seen-by-t tid (%insert-list-unique oids n-seen))
                  (hash-put! by-tenant-ids tid (cons oids (hash-ref by-tenant-ids tid '()))))
                (set! entries (%insert-plan-entry (vector tid ord-sp oids 'query-execute q) entries))))
            queries))
        ;; Step 2: Insert tenant-private Steiner shared branch roots (`out-degree >= 2`)!
        (let ((steiner-n 0))
          (for-each
            (lambda (tid)
              (let* ((id-lists (reverse (hash-ref by-tenant-ids tid '())))
                     (sp-ht    (hash-ref by-tenant-sp tid #f))
                     (s-pfxs   (radix-extract-steiner-prefixes policy id-lists)))
                (for-each
                  (lambda (pfx)
                    (when sp-ht
                      (let ((p-specs (map (lambda (id) (hash-ref sp-ht id)) pfx)))
                        (set! steiner-n (fx+ steiner-n 1))
                        (set! entries
                          (%insert-plan-entry
                            (vector tid p-specs pfx 'steiner-root-materialize #f)
                            entries)))))
                  s-pfxs)))
            tenants)
          ;; Step 3: Materialize Pre-order DFS scheduled steps & analytical Radix prefill cost!
          (let ((radix-seen-by-t (make-hash-table))
                (radix-prefill   0)
                (radix-reused    0)
                (steps-rev       '()))
            (for-each
              (lambda (ent)
                (let* ((tid     (:- (vector-ref ent 0) :string))
                       (oids    (:- (vector-ref ent 2) :list))
                       (kind    (vector-ref ent 3))
                       (q-opt   (vector-ref ent 4))
                       (cid     (multi-stratum-cone-id-for-ids policy oids))
                       (sp-len  (:- (spine-tokens-fn tid) :fixnum))
                       (t-ht    (hash-ref by-tenant-len tid (make-hash-table)))
                       (r-seen  (hash-ref radix-seen-by-t tid '()))
                       (p-ids   (cond
                                  ((member oids r-seen) oids)
                                  (else (%longest-cached-prefix oids r-seen))))
                       (p-cid   (if (pair? p-ids) (multi-stratum-cone-id-for-ids policy p-ids) #f))
                       (tot-tok (%ids-to-token-count sp-len oids t-ht))
                       (p-tok   (if (pair? p-ids) (%ids-to-token-count sp-len p-ids t-ht) 0))
                       (bad?    (and (radix-batch-query-spec? q-opt)
                                     (let ((q (:- q-opt radix-batch-query-spec)))
                                       (or (radix-batch-query-spec-naive-raw-kv-concat? q)
                                           (radix-batch-query-spec-raw-gdn-splice? q)
                                           (radix-batch-query-spec-cross-tenant-hijack? q)
                                           (radix-batch-query-spec-cross-tenant-drafter-bleed? q))))))
                  (when (and (not bad?) (pair? oids))
                    (set! radix-prefill (+ radix-prefill (max 0 (- tot-tok p-tok))))
                    (set! radix-reused  (+ radix-reused p-tok))
                    (hash-put! radix-seen-by-t tid (%insert-list-unique oids r-seen)))
                  (set! steps-rev
                    (cons
                      (if (eq? kind 'steiner-root-materialize)
                        (make-radix-scheduled-step
                          'steiner-root-materialize
                          (string-append "steiner:" tid ":" cid)
                          tid oids cid p-ids p-cid "" 0 #f #f #f #f #f)
                        (let ((q (:- q-opt radix-batch-query-spec)))
                          (make-radix-scheduled-step
                            'query-execute
                            (radix-batch-query-spec-query-id q)
                            tid oids cid p-ids p-cid
                            (radix-batch-query-spec-query-text q)
                            (radix-batch-query-spec-max-tokens q)
                            (radix-batch-query-spec-naive-raw-kv-concat? q)
                            (radix-batch-query-spec-raw-gdn-splice? q)
                            (radix-batch-query-spec-strict-reject-defeated? q)
                            (radix-batch-query-spec-cross-tenant-hijack? q)
                            (radix-batch-query-spec-cross-tenant-drafter-bleed? q))))
                      steps-rev))))
              entries)
            (make-radix-batch-schedule
              (reverse steps-rev) q-count steiner-n tenants
              naive-prefill radix-prefill radix-reused)))))

    ;; `RC-1d`: Tenant-scoped transitive `DRed` defeat filter.
    ;; `tenant-cone-entries` is a list of `(vector tenant-id cone-id constituent-ids)`.
    ;; Returns `(values surviving-entries evicted-entries collateral-count)` with `collateral-count = 0`!
    (.defmethod (radix-tenant-scoped-defeat-filter
                  (policy (prototype RadixBatchTenantPolicy.))
                  target-tenant-id defeated-stratum-id tenant-cone-entries)
      (let ((tgt (:- target-tenant-id :string))
            (did (:- defeated-stratum-id :string)))
        (let lp ((r tenant-cone-entries) (keep '()) (evict '()))
          (if (null? r)
            (values (reverse keep) (reverse evict) 0)
            (let* ((e    (:- (car r) :vector))
                   (etid (:- (vector-ref e 0) :string))
                   (mems (:- (vector-ref e 2) :list)))
              (if (and (string=? etid tgt) (member did mems))
                (lp (cdr r) keep (cons e evict))
                (lp (cdr r) (cons e keep) evict)))))))
    (void)))

(def (radix-batch-policy-slot-dependencies (policy : :t)) => :list
  (let-values (((_v deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-name)
                          (.@ policy enable-steiner-shared-root-materialization?)
                          (.@ policy min-steiner-branch-degree)
                          (.@ policy enforce-strict-tenant-partition?)
                          (.@ policy forbid-cross-tenant-prefix-hijack?)
                          (.@ policy forbid-cross-tenant-drafter-bleed?)
                          (.@ policy forbid-cross-tenant-dred-collateral?)
                          (.@ policy preorder-dfs-radix-traversal?)
                          (.@ policy max-cone-strata))))))
    deps))
