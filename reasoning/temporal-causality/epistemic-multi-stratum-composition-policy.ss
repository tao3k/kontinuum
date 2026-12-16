;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
;;;
;;; Constitutional Law 25 — Multi-Stratum Virtual `EMUU-KV` Compositional Stitching,
;;; Shared-Root Prefix Reuse, Cross-Stratum `Super32` Multi-Anchor Protection, &
;;; Transitive `DRed` Composed-Cone Invalidation Pure Policy
;;; (`MultiStratumCompositionPolicy.`).
;;;
;;; Formally verified in:
;;;   - `MultiStratumVirtualEmmuKvCompositionSafety.lean`
;;;     (`CS-1a..1e`, `[RED-NEG-CS-1..7]`, `0 sorry`, `0 axiom`)
;;;   - `IcsMultiStratumVirtualEmmuKvCompositionSpec.lean`
;;;     (`37/37`, `90/90` Lean, `92` artifacts `0`-byte drift, `9/9` Quint)
;;;
;;; Strictly pure Reasoning layer (`REASONING_IMPORTS_RUNTIME=0`): ZERO Runtime,
;;; ZERO Metal/GPU, ZERO I/O, ZERO raw `box`, pure POO/CLOS-MOP `.defgeneric`/`.defmethod`
;;; + `trace-slot-dependencies`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        "epistemic-direct-mount-fanout-policy.ss")

(export
  +multi-stratum-default-max-cone-strata+
  +multi-stratum-super32-block-tokens+
  (struct-out stratum-composition-spec)
  (struct-out composed-cone-identity)
  (struct-out composed-stratum-span)
  (struct-out multi-stratum-stitch-plan)
  MultiStratumCompositionPolicy.
  multi-stratum-canonicalize-strata
  multi-stratum-is-canonical-c4?
  multi-stratum-cone-id-for-ids
  multi-stratum-build-super32-spans
  multi-stratum-evaluate-stitch-plan
  multi-stratum-transitive-defeat-ids
  multi-stratum-policy-slot-dependencies)

(def +multi-stratum-default-max-cone-strata+ 8)
(def +multi-stratum-super32-block-tokens+   32)

;; ============================================================================
;; 1. Declarative Value Records (`CS-1a..1e`)
;; ============================================================================

(defstruct stratum-composition-spec
  ((stratum-id    : :string)
   (c4-rank       : :fixnum)
   (token-len     : :fixnum)
   (corpus-offset : :integer))
  transparent: #t
  final: #t)

(defstruct composed-cone-identity
  ((cone-id                : :string)
   (model-digest           : :string)
   (arch-fp                : :integer)
   (kv-dtype               : :string)
   (tenant-id              : :string)
   (graph-epoch            : :fixnum)
   (constituent-ids        : :list)
   (composite-tokens-sha256 : :string)
   (has-gdn?               : :boolean)
   (recur-buf-count        : :fixnum))
  transparent: #t
  final: #t)

(defstruct composed-stratum-span
  ((stratum-id  : :string)
   (start-tok   : :fixnum)
   (end-tok     : :fixnum)
   (start-block : :fixnum)
   (end-block   : :fixnum))
  transparent: #t
  final: #t)

(defstruct multi-stratum-stitch-plan
  ((strategy               : :symbol)  ;; 'exact-composed-direct-1cb | 'shared-prefix-plus-delta-suffix | 'cold-full-cone-sequential | 'reject-fail-closed
   (cone-id                : :string)
   (ordered-ids            : :list)
   (prefix-cone-id         : :t)       ;; `#f` or canonical prefix cone-id string
   (prefix-ids             : :list)
   (suffix-ids             : :list)
   (prefix-tokens-reused   : :fixnum)
   (delta-prefill-tokens   : :fixnum)
   (rope-phase-error       : :fixnum)  ;; ALWAYS 0 on any admitted plan (`CS-1b`)
   (gdn-splice-error       : :fixnum)  ;; ALWAYS 0 on any admitted plan (`CS-1b`)
   (pf1c-invalidated?      : :boolean)
   (pinned-stratum-anchors : :fixnum)
   (anchor-blocks          : :list)
   (fg-disk-read-bytes     : :integer)
   (extra-private-gpu-bytes : :integer)
   (reason                 : :symbol))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure POO Prototype (`MultiStratumCompositionPolicy. @ CausalDiamondFanoutPolicy.`)
;; ============================================================================

(.def (MultiStratumCompositionPolicy. @ CausalDiamondFanoutPolicy.)
  policy-name:                        'constitutional-law-multi-stratum-virtual-composition
  max-cone-strata:                    +multi-stratum-default-max-cone-strata+
  forbid-naive-raw-kv-concat?:        #t
  forbid-raw-gdn-splice?:             #t
  require-canonical-c4-order?:        #t
  pin-all-stratum-super32-anchors?:   #t
  transitive-dred-cone-invalidation?: #t
  shared-prefix-reuse-enabled?:       #t
  memoize-composed-cone-to-disk?:     #t)

;; ============================================================================
;; 3. Pure Helpers
;; ============================================================================

(def (%stratum-lt? (a : stratum-composition-spec) (b : stratum-composition-spec)) => :boolean
  (using ((sa a :- stratum-composition-spec)
          (sb b :- stratum-composition-spec))
    (or (fx< sa.c4-rank sb.c4-rank)
        (and (fx= sa.c4-rank sb.c4-rank)
             (string<? sa.stratum-id sb.stratum-id)))))

(def (%find-stratum-by-id (id : :string) (xs : :list))
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((string=? id (stratum-composition-spec-stratum-id (:- (car r) stratum-composition-spec)))
       (car r))
      (else (lp (cdr r))))))

(def (%remove-stratum-id (id : :string) (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      (reverse acc)
      (let ((y (:- (car r) stratum-composition-spec)))
        (if (string=? id (stratum-composition-spec-stratum-id y))
          (lp (cdr r) acc)
          (lp (cdr r) (cons y acc)))))))

(def (%insert-stratum-c4 (x : stratum-composition-spec) (sorted : :list)) => :list
  (let* ((id  (stratum-composition-spec-stratum-id x))
         (old (%find-stratum-by-id id sorted)))
    (if (and old (not (%stratum-lt? x (:- old stratum-composition-spec))))
      sorted
      (let lp ((rem (if old (%remove-stratum-id id sorted) sorted)))
        (if (null? rem)
          (list x)
          (let ((y (:- (car rem) stratum-composition-spec)))
            (if (%stratum-lt? x y)
              (cons x rem)
              (cons y (lp (cdr rem))))))))))

(def (%take-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? r))
      (reverse acc)
      (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%join-with-plus (ids : :list)) => :string
  (if (null? ids)
    ""
    (let lp ((r (cdr ids)) (acc (:- (car ids) :string)))
      (if (null? r)
        acc
        (lp (cdr r) (string-append acc "+" (:- (car r) :string)))))))

(def (%cone-id-equal? (a : composed-cone-identity) (b : composed-cone-identity)) => :boolean
  (using ((ia a :- composed-cone-identity)
          (ib b :- composed-cone-identity))
    (and (string=? ia.cone-id ib.cone-id)
         (string=? ia.model-digest ib.model-digest)
         (= ia.arch-fp ib.arch-fp)
         (string=? ia.kv-dtype ib.kv-dtype)
         (string=? ia.tenant-id ib.tenant-id)
         (fx= ia.graph-epoch ib.graph-epoch)
         (equal? ia.constituent-ids ib.constituent-ids)
         (string=? ia.composite-tokens-sha256 ib.composite-tokens-sha256)
         (eq? ia.has-gdn? ib.has-gdn?)
         (fx= ia.recur-buf-count ib.recur-buf-count))))

(def (%prefix-id-compatible? (pe : composed-cone-identity) (exp : composed-cone-identity)) => :boolean
  (using ((ip pe  :- composed-cone-identity)
          (ie exp :- composed-cone-identity))
    (and (string=? ip.model-digest ie.model-digest)
         (= ip.arch-fp ie.arch-fp)
         (string=? ip.kv-dtype ie.kv-dtype)
         (string=? ip.tenant-id ie.tenant-id)
         (fx= ip.graph-epoch ie.graph-epoch)
         (eq? ip.has-gdn? ie.has-gdn?)
         (fx= ip.recur-buf-count ie.recur-buf-count)
         (pair? ip.constituent-ids)
         (fx< (length ip.constituent-ids) (length ie.constituent-ids))
         (equal? ip.constituent-ids (%take-n ie.constituent-ids (length ip.constituent-ids))))))

(def (%any-defeated? (defeated-ids : :list) (ids : :list)) => :boolean
  (let lp ((r ids))
    (cond
      ((null? r) #f)
      ((member (car r) defeated-ids) #t)
      (else (lp (cdr r))))))

(def (%drop-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n))
    (if (or (fx<= k 0) (null? r)) r (lp (cdr r) (fx- k 1)))))

(def (%insert-fixnum-unique (x : :fixnum) (xs : :list)) => :list
  (if (null? xs)
    (list x)
    (let ((y (:- (car xs) :fixnum)))
      (cond
        ((fx= x y) xs)
        ((fx< x y) (cons x xs))
        (else (cons y (%insert-fixnum-unique x (cdr xs))))))))

(def (%reject-plan (cone-id : :string) (ordered-ids : :list) (reason : :symbol))
  => multi-stratum-stitch-plan
  (make-multi-stratum-stitch-plan
    'reject-fail-closed cone-id ordered-ids #f '() '()
    0 0 0 0 #f 0 '() 0 0 reason))

;; ============================================================================
;; 4. CLOS-MOP Generics & Methods (`CS-1a..1d`, `[RED-NEG-CS-1..6]`)
;; ============================================================================

(.defgeneric multi-stratum-canonicalize-strata (policy strata defeated-ids))
(.defgeneric multi-stratum-is-canonical-c4? (policy strata))
(.defgeneric multi-stratum-cone-id-for-ids (policy ordered-ids))
(.defgeneric multi-stratum-build-super32-spans (policy spine-tokens ordered-strata))
(.defgeneric multi-stratum-evaluate-stitch-plan
  (policy ordered-strata expected-id spine-tokens defeated-ids
          exact-hit-id-opt exact-hit-from-pool? exact-hit-bytes
          prefix-hit-id-opt prefix-tokens prefix-hit-bytes
          naive-raw-kv-concat-req? raw-gdn-splice-req?
          anchor-pin-enabled? disk-backed-for-direct?))
(.defgeneric multi-stratum-transitive-defeat-ids (policy defeated-id cached-cone-members-alist))

(without-observation
  (lambda ()
    ;; `CS-1a`: Filter defeated strata, deduplicate, sort strictly by C4 `(rank, id)`, bound by cap.
    (.defmethod (multi-stratum-canonicalize-strata
                  (policy (prototype MultiStratumCompositionPolicy.))
                  strata defeated-ids)
  (let ((max-k (:- (.@ policy max-cone-strata) :fixnum)))
    (let lp ((rem strata) (acc '()))
      (if (null? rem)
        (%take-n acc max-k)
        (let* ((s  (:- (car rem) stratum-composition-spec))
               (id (stratum-composition-spec-stratum-id s)))
          (if (member id defeated-ids)
            (lp (cdr rem) acc)
            (lp (cdr rem) (%insert-stratum-c4 s acc))))))))

;; `[RED-NEG-CS-6]`: Strictly increasing C4 `(rank, stratum-id)` predicate (zero duplicates).
(.defmethod (multi-stratum-is-canonical-c4?
              (policy (prototype MultiStratumCompositionPolicy.))
              strata)
  (let lp ((rem strata))
    (cond
      ((or (null? rem) (null? (cdr rem))) #t)
      ((%stratum-lt? (:- (car rem) stratum-composition-spec)
                     (:- (cadr rem) stratum-composition-spec))
       (lp (cdr rem)))
      (else #f))))

;; Single-stratum cones keep their bare `stratum-id` so Law 24's single-entity
;; `KONTSLB1` slabs are natively prefix-reusable without duplicate storage!
(.defmethod (multi-stratum-cone-id-for-ids
              (policy (prototype MultiStratumCompositionPolicy.))
              ordered-ids)
  (cond
    ((null? ordered-ids) "cone:empty")
    ((null? (cdr ordered-ids)) (:- (car ordered-ids) :string))
    (else (string-append "cone:" (%join-with-plus ordered-ids)))))

;; `CS-1c`: Project every constituent stratum to exact 32-token `Super32` anchor blocks!
(.defmethod (multi-stratum-build-super32-spans
              (policy (prototype MultiStratumCompositionPolicy.))
              spine-tokens ordered-strata)
  (let lp ((rem ordered-strata) (pos (:- spine-tokens :fixnum)) (spans '()) (blks '()))
    (if (null? rem)
      (values (reverse spans) blks)
      (let* ((s    (:- (car rem) stratum-composition-spec))
             (tlen (stratum-composition-spec-token-len s))
             (epos (fx+ pos tlen))
             (sblk (fxquotient pos +multi-stratum-super32-block-tokens+))
             (eblk (if (fx<= tlen 0)
                     sblk
                     (fx+ (fxquotient (fx- epos 1) +multi-stratum-super32-block-tokens+) 1)))
             (sp   (make-composed-stratum-span
                     (stratum-composition-spec-stratum-id s) pos epos sblk eblk))
             (nblks (let blp ((b sblk) (acc blks))
                      (if (fx>= b eblk) acc (blp (fx+ b 1) (%insert-fixnum-unique b acc))))))
        (lp (cdr rem) epos (cons sp spans) nblks)))))

;; `CS-1a..1d` & `[RED-NEG-CS-1..6]`: Main compositional stitch planner.
(.defmethod (multi-stratum-evaluate-stitch-plan
              (policy (prototype MultiStratumCompositionPolicy.))
              ordered-strata expected-id spine-tokens defeated-ids
              exact-hit-id-opt exact-hit-from-pool? exact-hit-bytes
              prefix-hit-id-opt prefix-tokens prefix-hit-bytes
              naive-raw-kv-concat-req? raw-gdn-splice-req?
              anchor-pin-enabled? disk-backed-for-direct?)
  (let* ((exp    (:- expected-id composed-cone-identity))
         (cids   (map stratum-composition-spec-stratum-id ordered-strata))
         (n-st   (length ordered-strata))
         (cid    (multi-stratum-cone-id-for-ids policy cids))
         (tot    (let lp ((r ordered-strata) (s (:- spine-tokens :fixnum)))
                   (if (null? r) s (lp (cdr r) (fx+ s (stratum-composition-spec-token-len (car r)))))))
         (has-g? (composed-cone-identity-has-gdn? exp)))
    (cond
      ((and (.@ policy forbid-naive-raw-kv-concat?) naive-raw-kv-concat-req?)
       (%reject-plan cid cids 'reject-naive-rope-raw-kv-concat-forbidden))
      ((and (.@ policy forbid-raw-gdn-splice?) raw-gdn-splice-req? has-g?)
       (%reject-plan cid cids 'reject-raw-gdn-state-splice-forbidden))
      ((fx= n-st 0)
       (%reject-plan cid cids 'reject-empty-multi-stratum-cone))
      ((and (.@ policy require-canonical-c4-order?)
            (not (multi-stratum-is-canonical-c4? policy ordered-strata)))
       (%reject-plan cid cids 'reject-noncanonical-c4-permutation))
      ((and (.@ policy pin-all-stratum-super32-anchors?) (not anchor-pin-enabled?))
       (%reject-plan cid cids 'reject-unpinned-cross-stratum-super32-anchor))
      ((%any-defeated? defeated-ids cids)
       (%reject-plan cid cids 'reject-defeated-constituent-stratum))
      ((or (not (string=? (composed-cone-identity-cone-id exp) cid))
           (not (equal? (composed-cone-identity-constituent-ids exp) cids)))
       (%reject-plan cid cids 'reject-cone-identity-mismatch))
      (else
       (let-values (((_spans ablks) (multi-stratum-build-super32-spans policy spine-tokens ordered-strata)))
         (cond
           ((composed-cone-identity? exact-hit-id-opt)
            (let ((eh (:- exact-hit-id-opt composed-cone-identity)))
              (if (and (%cone-id-equal? eh exp)
                       (not (%any-defeated? defeated-ids (composed-cone-identity-constituent-ids eh)))
                       disk-backed-for-direct?)
                (make-multi-stratum-stitch-plan
                  'exact-composed-direct-1cb cid cids cid cids '()
                  tot 0 0 0 #t n-st ablks
                  (if exact-hit-from-pool? 0 exact-hit-bytes)
                  0
                  (if exact-hit-from-pool?
                    'exact-composed-pool-hit-zero-fg-io
                    'exact-composed-disk-hit-direct-1cb))
                (%reject-plan cid cids 'reject-stale-or-foreign-composed-cone))))
           ((and (.@ policy shared-prefix-reuse-enabled?)
                 (composed-cone-identity? prefix-hit-id-opt)
                 disk-backed-for-direct?
                 (fx> prefix-tokens 0)
                 (fx< prefix-tokens tot)
                 (%prefix-id-compatible? (:- prefix-hit-id-opt composed-cone-identity) exp)
                 (not (%any-defeated?
                        defeated-ids
                        (composed-cone-identity-constituent-ids
                          (:- prefix-hit-id-opt composed-cone-identity)))))
            (let* ((pe   (:- prefix-hit-id-opt composed-cone-identity))
                   (pids (composed-cone-identity-constituent-ids pe))
                   (sids (%drop-n cids (length pids))))
              (make-multi-stratum-stitch-plan
                'shared-prefix-plus-delta-suffix cid cids
                (composed-cone-identity-cone-id pe) pids sids
                prefix-tokens (fx- tot prefix-tokens)
                0 0 #t n-st ablks prefix-hit-bytes 0
                'shared-prefix-direct-1cb-plus-delta-suffix)))
           (else
            (make-multi-stratum-stitch-plan
              'cold-full-cone-sequential cid cids #f '() cids
              0 tot 0 0 #t n-st ablks 0 0
              'cold-full-cone-dyadic-sequential))))))))

;; `CS-1d`: Transitive `DRed` defeat invalidation — evicts EVERY composed cone containing
;; `defeated-id` while preserving disjoint composed cones untouched!
(.defmethod (multi-stratum-transitive-defeat-ids
              (policy (prototype MultiStratumCompositionPolicy.))
              defeated-id cached-cone-members-alist)
  (let lp ((rem cached-cone-members-alist) (evict '()) (keep '()))
    (if (null? rem)
      (values (reverse evict) (reverse keep))
      (let* ((entry (car rem))
             (cid   (:- (car entry) :string))
             (mems  (cdr entry)))
        (if (member defeated-id mems)
          (lp (cdr rem) (cons cid evict) keep)
          (lp (cdr rem) evict (cons cid keep)))))))
    (void)))

(def (multi-stratum-policy-slot-dependencies (policy MultiStratumCompositionPolicy.)) => :list
  (let-values (((_val deps)
                (trace-slot-dependencies
                  (lambda ()
                    (list (.@ policy policy-name)
                          (.@ policy max-cone-strata)
                          (.@ policy forbid-naive-raw-kv-concat?)
                          (.@ policy forbid-raw-gdn-splice?)
                          (.@ policy require-canonical-c4-order?)
                          (.@ policy pin-all-stratum-super32-anchors?)
                          (.@ policy transitive-dred-cone-invalidation?)
                          (.@ policy shared-prefix-reuse-enabled?)
                          (.@ policy memoize-composed-cone-to-disk?)
                          (.@ policy max-fanout-k)
                          (.@ policy speculative-gpu-bytes-cap))))))
    deps))
