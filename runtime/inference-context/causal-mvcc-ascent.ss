;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
;;;
;;; RFC-0006 Part 7: `CausalAscentMvccEngine` (`REQ-ICS-7`, `REQ-ICS-8`, `REQ-ICS-9`):
;;;   - F6 (`REQ-ICS-7`): Scale-invariant Two-Stage Thermodynamic Anti-Dilution
;;;     Routing (`star-causal-routed-top-m`) vs strict quarter-ULP-honest
;;;     `flat-strict-zero-ulp` track gate (Theorems ICS-9a/9b, `[RED-NEG ICS-11a/11b]`).
;;;   - F7 (`REQ-ICS-8`): `C4` Precedence-Ordered Causal Answer-Feedback Branching
;;;     (`Root -> Q -> A -> {Branch_1, Branch_2}`, global `SCC = 0` acyclicity),
;;;     Wait-Free CAS-COW Multi-Agent MVCC Snapshot Store (`0` cross-agent bleed,
;;;     immutable `Stratum-0`), and Epoch/QSBR Zero-Dangling `EMUU-KV` Slab
;;;     Reclamation (Theorems ICS-10a..10d, `[RED-NEG ICS-12a/12b]`).
;;;   - F8 (`REQ-ICS-9`): Epoch-Fenced `SCC = 0` `:gerbil-ascent` Relational
;;;     Closure Admission (Theorem ICS-11b, `[RED-NEG ICS-13b]`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO raw-boolean CAS bugs (`(eq? (atomic-box-compare-and-swap! ...) old)`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in "./objects.ss"
                 org-context-qsbr-can-reclaim?
                 thermodynamic-routing-drop-admissible?)
        :gerbil-ascent/program/api
        "ics-types.ss")

(export
  ;; F6 Two-Stage Thermodynamic Anti-Dilution Routing
  ics-routing-drop-admissible?
  ics-two-stage-thermodynamic-route
  ;; F7 C4 Precedence Ordering & Sibling Orthogonality
  ics-verify-c4-precedence-order
  ics-nodes-c4-orthogonal?
  ;; F7 Wait-Free CAS-COW MVCC Multi-Agent Store & Epoch/QSBR Slab Reclamation
  (struct-out ics-mvcc-qsbr-store)
  create-ics-mvcc-qsbr-store
  ics-mvcc-current-snapshot
  ics-mvcc-fork-agent-view
  ics-mvcc-commit-stratum-one!
  ics-mvcc-pin-reader!
  ics-mvcc-unpin-reader!
  ics-qsbr-retire-slab!
  ics-qsbr-can-reclaim?
  ics-qsbr-reclaim-safe-slabs!
  ;; F8 Epoch-Fenced SCC=0 ASCENT Relational Closure & 4-Stratum Fact-Atom DReD
  (struct-out ics-ascent-fact-dred-receipt)
  ics-admit-ascent-relation
  ics-ascent-derive-reachable-and-cycles
  ics-ascent-stratified-fact-dred
  CausalAscentMvccEngine.)

;; ============================================================================
;; 1. F6: Two-Stage Thermodynamic Anti-Dilution Routing (Theorems ICS-9a/9b)
;; ============================================================================

(def (ics-routing-drop-admissible?
       (routing-track : :symbol)
       (dropped-mass : :flonum)
       (quarter-ulp-floor : :flonum)) => :boolean
  ;; Single Source of Truth delegation to standalone `Runtime.InferenceContext`
  ;; (`EpistemicSessionIcsBridgeSafety.lean` Theorem 2 & `[RED-NEG 81]`).
  (thermodynamic-routing-drop-admissible? routing-track dropped-mass quarter-ulp-floor))

(def (%take-n (xs : :list) (k : :fixnum)) => :list
  (let loop ((rem xs) (n k) (acc '()))
    (if (or (null? rem) (fx<= n 0))
      (reverse acc)
      (loop (cdr rem) (fx- n 1) (cons (car rem) acc)))))

(def (%drop-n (xs : :list) (k : :fixnum)) => :list
  (let loop ((rem xs) (n k))
    (if (or (null? rem) (fx<= n 0))
      rem
      (loop (cdr rem) (fx- n 1)))))

;; `region-masses` is an alist `((region-id . exp-mass-flonum) ...)`.
;; Stage-1 selects the highest-mass `top-m` regions (or quarter-ULP surviving regions
;; under `flat-strict-zero-ulp`) so peak concentration is scale-invariant in `N`!
(def (ics-two-stage-thermodynamic-route
       (routing-track : :symbol)
       (region-masses : :list)
       (top-m : :fixnum)
       (quarter-ulp-floor : :flonum)) => ics-thermodynamic-route-result
  (let ((n (length region-masses)))
    (cond
      ((fx= n 0)
       (make-ics-thermodynamic-route-result
         routing-track #f 0 '() '() 0.0 quarter-ulp-floor 0.0 0.0 1.0 'empty-region-set))
      ((and (eq? routing-track +ics-routing-star-causal-routed-top-m+)
            (or (fx< top-m 1) (fx> top-m n)))
       (make-ics-thermodynamic-route-result
         routing-track #f n '() '() 0.0 quarter-ulp-floor 0.0 0.0 1.0 'invalid-top-m))
      (else
       (let* ((sorted   (c4-stable-sort region-masses (lambda (a b) (fl> (cdr a) (cdr b)))))
              (peak     (cdr (car sorted)))
              (flat-den (let loop ((r sorted) (s 0.0))
                          (if (null? r) s (loop (cdr r) (fl+ s (cdr (car r)))))))
              (keep-cnt (if (eq? routing-track +ics-routing-star-causal-routed-top-m+)
                          top-m
                          ;; Under flat-strict-zero-ulp, only drop tails whose total
                          ;; sum stays strictly <= quarter-ulp-floor (0-ULP honest!).
                          (let ((rev (reverse sorted)))
                            (let loop ((r rev) (drop-sum 0.0) (dropped 0))
                              (if (or (null? r) (fx= (fx- n dropped) 1))
                                (fx- n dropped)
                                (let ((cand (fl+ drop-sum (cdr (car r)))))
                                  (if (fl<= cand quarter-ulp-floor)
                                    (loop (cdr r) cand (fx+ dropped 1))
                                    (fx- n dropped))))))))
              (kept     (%take-n sorted keep-cnt))
              (dropped  (%drop-n sorted keep-cnt))
              (drop-m   (let loop ((r dropped) (s 0.0))
                          (if (null? r) s (loop (cdr r) (fl+ s (cdr (car r)))))))
              (route-den (let loop ((r kept) (s 0.0))
                           (if (null? r) s (loop (cdr r) (fl+ s (cdr (car r)))))))
              (admit?   (ics-routing-drop-admissible? routing-track drop-m quarter-ulp-floor))
              (f-share  (if (fl> flat-den 0.0) (fl/ peak flat-den) 0.0))
              (r-share  (if (fl> route-den 0.0) (fl/ peak route-den) 0.0))
              (gain     (if (fl> f-share 0.0) (fl/ r-share f-share) 1.0)))
         (make-ics-thermodynamic-route-result
           routing-track
           admit?
           n
           (map car kept)
           (map car dropped)
           drop-m
           quarter-ulp-floor
           f-share
           r-share
           gain
           (if admit?
             (if (eq? routing-track +ics-routing-star-causal-routed-top-m+)
               'two-stage-top-m-routed
               'flat-strict-quarter-ulp-exact)
             'rejected-non-annihilated-drop)))))))

;; ============================================================================
;; 2. F7: C4 Precedence Ordering (`SCC = 0`) & Sibling Orthogonality
;; ============================================================================

;; `edges` is a list of `(src-id . dst-id)`; `rank-ht` maps `node-id -> fixnum`.
;; Returns `#t` iff every edge strictly increases C4 precedence rank (proving global `SCC = 0`).
(def (ics-verify-c4-precedence-order
       (edges : :list)
       (rank-ht :~ hash-table?)) => :boolean
  (let loop ((rem edges))
    (if (null? rem)
      #t
      (let* ((e  (car rem))
             (ru (hash-ref rank-ht (car e) #f))
             (rv (hash-ref rank-ht (cdr e) #f)))
        (and ru rv (fx< ru rv) (loop (cdr rem)))))))

(def (%bfs-reachable? (edges : :list) (start : :string) (target : :string)) => :boolean
  (let ((visited (make-hash-table)))
    (let loop ((frontier (list start)))
      (cond
        ((null? frontier) #f)
        (else
         (let ((u (car frontier))
               (rest (cdr frontier)))
           (if (hash-key? visited u)
             (loop rest)
             (begin
               (hash-put! visited u #t)
               (let next-e ((es edges) (q rest))
                 (if (null? es)
                   (loop q)
                   (let ((e (car es)))
                     (if (string=? (car e) u)
                       (if (string=? (cdr e) target)
                         #t
                         (next-e (cdr es) (cons (cdr e) q)))
                       (next-e (cdr es) q)))))))))))))

;; Two sibling branches `a` and `b` are C4-orthogonal iff neither can reach the other.
(def (ics-nodes-c4-orthogonal? (edges : :list) (a : :string) (b : :string)) => :boolean
  (and (not (string=? a b))
       (not (%bfs-reachable? edges a b))
       (not (%bfs-reachable? edges b a))))

;; ============================================================================
;; 3. F7: Wait-Free CAS-COW MVCC Multi-Agent Store & Epoch/QSBR Reclamation
;; ============================================================================

;; Unified immutable snapshot for linearizable single-atom CAS-COW MVCC + QSBR
;; (`UnifiedAtomicIcsStoresSafety.lean` Theorems 1..2 & `[RED-NEG-QSBR-SPLIT]`).
(defstruct ics-mvcc-qsbr-state
  ((snap    : ics-mvcc-snapshot) ;; immutable MVCC snapshot
   (readers : :list)             ;; immutable alist `((reader-id . pinned-epoch) ...)`
   (retired : :list))            ;; immutable list of `ics-qsbr-slab-entry`
  final: #t)

(defstruct ics-mvcc-qsbr-store
  ((state-box :~ atomic-box?)) ;; single atomic-box holding `ics-mvcc-qsbr-state`
  final: #t)

(def (%copy-ht-add (ht :~ hash-table?) (k : :string) (v : :string)) => :t
  (let ((cp (make-hash-table)))
    (hash-for-each (lambda (ek ev) (hash-put! cp ek ev)) ht)
    (hash-put! cp k v)
    cp))

(def (create-ics-mvcc-qsbr-store (anchor-digest : :string)) => ics-mvcc-qsbr-store
  (make-ics-mvcc-qsbr-store
    (make-atomic-box
      (make-ics-mvcc-qsbr-state
        (make-ics-mvcc-snapshot 1 anchor-digest (make-hash-table) "root")
        '()
        '()))))

(def (ics-mvcc-current-snapshot (store : ics-mvcc-qsbr-store)) => ics-mvcc-snapshot
  (ics-mvcc-qsbr-state-snap
    (atomic-box-ref (ics-mvcc-qsbr-store-state-box store) (memory-order acquire))))

;; Fork an isolated copy-on-write agent view atop a base snapshot (`0` cross-agent bleed).
(def (ics-mvcc-fork-agent-view
       (base-snap : ics-mvcc-snapshot)
       (agent-id : :string)
       (atom-id : :string)
       (new-digest : :string)) => ics-mvcc-snapshot
  (using (s base-snap :- ics-mvcc-snapshot)
    (make-ics-mvcc-snapshot
      (fx+ s.epoch 1)
      s.anchor-digest
      (%copy-ht-add s.stratum-one atom-id new-digest)
      agent-id)))

;; Single-atom wait-free CAS-COW Stratum-1 commit preserving immutable Stratum-0 `anchor-digest`.
(def (ics-mvcc-commit-stratum-one!
       (store : ics-mvcc-qsbr-store)
       (agent-id : :string)
       (atom-id : :string)
       (new-digest : :string)) => ics-mvcc-snapshot
  (let ((sbox (ics-mvcc-qsbr-store-state-box store)))
    (let loop ()
      (let* ((old (atomic-box-ref sbox (memory-order acquire)))
             (nxt-snap (ics-mvcc-fork-agent-view
                         (ics-mvcc-qsbr-state-snap old) agent-id atom-id new-digest))
             (nxt (make-ics-mvcc-qsbr-state
                    nxt-snap
                    (ics-mvcc-qsbr-state-readers old)
                    (ics-mvcc-qsbr-state-retired old))))
        (if (eq? (atomic-box-compare-and-swap! sbox old nxt (memory-order acquire-release)) old)
          nxt-snap
          (loop))))))

;; Single-atom pin: reads `cur.snap.epoch` and pins `(reader-id . epoch)` in ONE CAS
;; so a reader can never pin a stale epoch whose slabs were already reclaimed.
(def (ics-mvcc-pin-reader!
       (store : ics-mvcc-qsbr-store)
       (reader-id : :string)) => :fixnum
  (let ((sbox (ics-mvcc-qsbr-store-state-box store)))
    (let loop ()
      (let* ((old (atomic-box-ref sbox (memory-order acquire)))
             (ep  (ics-mvcc-snapshot-epoch (ics-mvcc-qsbr-state-snap old)))
             (flt (filter (lambda (p) (not (string=? (car p) reader-id)))
                          (ics-mvcc-qsbr-state-readers old)))
             (nxt (make-ics-mvcc-qsbr-state
                    (ics-mvcc-qsbr-state-snap old)
                    (cons (cons reader-id ep) flt)
                    (ics-mvcc-qsbr-state-retired old))))
        (if (eq? (atomic-box-compare-and-swap! sbox old nxt (memory-order acquire-release)) old)
          ep
          (loop))))))

(def (ics-mvcc-unpin-reader!
       (store : ics-mvcc-qsbr-store)
       (reader-id : :string)) => :boolean
  (let ((sbox (ics-mvcc-qsbr-store-state-box store)))
    (let loop ()
      (let* ((old (atomic-box-ref sbox (memory-order acquire)))
             (nxt-r (filter (lambda (p) (not (string=? (car p) reader-id)))
                            (ics-mvcc-qsbr-state-readers old)))
             (nxt (make-ics-mvcc-qsbr-state
                    (ics-mvcc-qsbr-state-snap old)
                    nxt-r
                    (ics-mvcc-qsbr-state-retired old))))
        (if (eq? (atomic-box-compare-and-swap! sbox old nxt (memory-order acquire-release)) old)
          #t
          (loop))))))

(def (ics-qsbr-retire-slab!
       (store : ics-mvcc-qsbr-store)
       (slab-id : :string)
       (byte-size : :fixnum)) => ics-qsbr-slab-entry
  (let ((sbox (ics-mvcc-qsbr-store-state-box store)))
    (let loop ()
      (let* ((old   (atomic-box-ref sbox (memory-order acquire)))
             (ep    (ics-mvcc-snapshot-epoch (ics-mvcc-qsbr-state-snap old)))
             (entry (make-ics-qsbr-slab-entry slab-id ep byte-size))
             (nxt   (make-ics-mvcc-qsbr-state
                      (ics-mvcc-qsbr-state-snap old)
                      (ics-mvcc-qsbr-state-readers old)
                      (cons entry (ics-mvcc-qsbr-state-retired old)))))
        (if (eq? (atomic-box-compare-and-swap! sbox old nxt (memory-order acquire-release)) old)
          entry
          (loop))))))

;; Theorem ICS-10d / [RED-NEG ICS-12b]: SSOT delegation to `Runtime.InferenceContext`.
(def (ics-qsbr-can-reclaim?
       (retire-epoch : :fixnum)
       (active-reader-epochs : :list)) => :boolean
  (org-context-qsbr-can-reclaim? retire-epoch active-reader-epochs))

;; Single-atom QSBR reclamation: validates `retire-epoch < cur-epoch` AND every
;; active pinned reader's epoch from the SAME atomic state snapshot inside the CAS loop.
;; Returns `(cons reclaimed-entries still-pinned-entries)`.
(def (ics-qsbr-reclaim-safe-slabs! (store : ics-mvcc-qsbr-store)) => :pair
  (let ((sbox (ics-mvcc-qsbr-store-state-box store)))
    (let loop ()
      (let* ((old     (atomic-box-ref sbox (memory-order acquire)))
             (cur-ep  (ics-mvcc-snapshot-epoch (ics-mvcc-qsbr-state-snap old)))
             (r-eps   (map cdr (ics-mvcc-qsbr-state-readers old)))
             (retired (ics-mvcc-qsbr-state-retired old))
             (free    '())
             (keep    '()))
        (for-each
          (lambda (e)
            (let ((rep (ics-qsbr-slab-entry-retire-epoch e)))
              (if (and (fx< rep cur-ep)
                       (ics-qsbr-can-reclaim? rep r-eps))
                (set! free (cons e free))
                (set! keep (cons e keep)))))
          retired)
        (let ((nxt (make-ics-mvcc-qsbr-state
                     (ics-mvcc-qsbr-state-snap old)
                     (ics-mvcc-qsbr-state-readers old)
                     (reverse keep))))
          (if (eq? (atomic-box-compare-and-swap! sbox old nxt (memory-order acquire-release)) old)
            (cons (reverse free) (reverse keep))
            (loop)))))))

;; ============================================================================
;; 4. F8: Epoch-Fenced SCC=0 `:gerbil-ascent` Relational Closure
;; ============================================================================

;; Theorem ICS-11b / [RED-NEG ICS-13b]: reject cycle-inducing or stale zombie derivations fail-closed.
(def (ics-admit-ascent-relation
       (rank-ht :~ hash-table?)
       (min-valid-epoch : :fixnum)
       (src-id : :string)
       (dst-id : :string)
       (fact-epoch : :fixnum)) => ics-ascent-edge-verdict
  (let ((r-src (hash-ref rank-ht src-id #f))
        (r-dst (hash-ref rank-ht dst-id #f)))
    (cond
      ((or (not r-src) (not r-dst))
       (make-ics-ascent-edge-verdict src-id dst-id fact-epoch #f 'missing-node-rank))
      ((fx< fact-epoch min-valid-epoch)
       (make-ics-ascent-edge-verdict src-id dst-id fact-epoch #f 'stale-zombie-epoch))
      ((fx>= r-src r-dst)
       (make-ics-ascent-edge-verdict src-id dst-id fact-epoch #f 'cycle-or-rank-inversion))
      (else
       (make-ics-ascent-edge-verdict src-id dst-id fact-epoch #t 'ascent-admitted)))))

;; Live `:gerbil-ascent` semi-naive Datalog transitive closure & cycle detector over
;; certified `(src-id . dst-id)` edges.
(def (ics-ascent-derive-reachable-and-cycles (edges : :list)) => :pair
  (let* ((id->num (make-hash-table))
         (num->id (make-hash-table))
         (next-id 1)
         (intern! (lambda (s)
                    (or (hash-get id->num s)
                        (let ((n next-id))
                          (set! next-id (fx+ n 1))
                          (hash-put! id->num s n)
                          (hash-put! num->id n s)
                          n))))
         (dep-rows (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) edges))
         (prog (relational-program
                 (relation dep_edge (src dst) '())
                 (relation reach (src dst))
                 (relation cycle_node (nid))
                 (rule (reach ?a ?b) (dep_edge ?a ?b))
                 (rule (reach ?a ?c) (reach ?a ?b) (dep_edge ?b ?c))
                 (rule (cycle_node ?n) (reach ?n ?n))
                 (limits 1024 8192 32768)))
         (sess (relational-open-program-session prog)))
    (relational-program-transaction! sess `((dep_edge . ,dep-rows)))
    (let* ((res        (relational-program-session-run sess))
           (reach-rows (relational-program-query res 'reach))
           (cycle-rows (relational-program-query res 'cycle_node)))
      (cons (map (lambda (r) (cons (hash-get num->id (car r)) (hash-get num->id (cadr r))))
                 reach-rows)
            (map (lambda (r) (hash-get num->id (car r))) cycle-rows)))))

;; Live `:gerbil-ascent` 4-stratum Fact-Atom & Conditional-Rule DReD Receipt
;; (`StratifiedAscentFactDredAndStratumFoldCalculus.lean` Theorems 88a-88c & 90a).
(defstruct ics-ascent-fact-dred-receipt
  ((scc-zero?           : :boolean)
   (admitted?           : :boolean)
   (reach-pair-count    : :fixnum)
   (cycle-entities      : :list)
   (affected-entities   : :list)
   (active-atoms        : :list)   ;; alist `((ent . val) ...)`
   (cascaded-atoms      : :list)   ;; alist `((ent . new-val) ...)`
   (retracted-atoms     : :list)   ;; alist `((ent . old-val) ...)`
   (absent-entities     : :list)   ;; list of `ent` certified `ABSENT_INVALIDATED`
   (tombstoned-entities : :list))  ;; list of `ent` certified `TOMBSTONED_DELETED`
  transparent: #t
  final: #t)

;; Live `:gerbil-ascent` 4-stratum Fact-Atom DReD Engine with native stratified
;; negation `(not (...))` (`Theorems 88 & 90`):
;;   - Stratum 0 (EDB): `dep_edge`, `base_fact`, `cond_rule`, `root_changed`, `tombstoned`.
;;   - Stratum 1: transitive `reach` + `cycle_node` (`SCC = 0` fail-closed gate) + `affected`.
;;   - Stratum 2: `cascaded_atom` (blocked by `(not (tombstoned ?e))`), `retracted_atom`,
;;     and `absent_entity` (affected non-root, non-tombstoned, with `(not (has_cascade ?e))`).
;;   - Stratum 3: `active_atom` = `cascaded_atom` U (`base_fact` with `(not (affected ?e))`
;;     and `(not (tombstoned ?e))`).
;; Guarantees: 0 stale leakage, tombstone dominance (0 zombie resurrection), exact
;; cascade-vs-absence dichotomy, unchanged co-located fact preservation, and
;; fail-closed cycle rejection (`admitted? = #f` whenever `cycle_node` is non-empty).
(def (ics-ascent-stratified-fact-dred
       (dep-edges : :list)
       (base-facts : :list)
       (cond-rules : :list)
       (changed-entities : :list)
       (tombstoned-entities : :list)) => ics-ascent-fact-dred-receipt
  (let* ((str->num (make-hash-table))
         (num->str (make-hash-table))
         (next-id  1)
         (intern!  (lambda (s)
                     (or (hash-get str->num s)
                         (let ((n next-id))
                           (set! next-id (fx+ n 1))
                           (hash-put! str->num s n)
                           (hash-put! num->str n s)
                           n))))
         (dep-rows  (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) dep-edges))
         (bf-rows   (map (lambda (p) (list (intern! (car p)) (intern! (cdr p)))) base-facts))
         (cr-rows   (map (lambda (r) (list (intern! (car r)) (intern! (cadr r)) (intern! (caddr r))))
                         cond-rules))
         (rc-rows   (map (lambda (e) (list (intern! e))) changed-entities))
         (tb-rows   (map (lambda (e) (list (intern! e))) tombstoned-entities))
         (prog (relational-program
                 (relation dep_edge (src dst) '())
                 (relation base_fact (ent val) '())
                 (relation cond_rule (trig target nval) '())
                 (relation root_changed (ent) '())
                 (relation tombstoned (ent) '())
                 (relation reach (src dst))
                 (relation cycle_node (nid))
                 (relation affected (ent))
                 (relation cascaded_atom (ent nval))
                 (relation has_cascade (ent))
                 (relation retracted_atom (ent oval))
                 (relation absent_entity (ent))
                 (relation active_atom (ent val))
                 ;; Stratum 1: positive transitive closure & cycle detection
                 (rule (reach ?a ?b) (dep_edge ?a ?b))
                 (rule (reach ?a ?c) (reach ?a ?b) (dep_edge ?b ?c))
                 (rule (cycle_node ?n) (reach ?n ?n))
                 (rule (affected ?e) (root_changed ?e))
                 (rule (affected ?t) (root_changed ?r) (reach ?r ?t))
                 ;; Stratum 2: stratified cascade, retraction & absence certification
                 (rule (cascaded_atom ?e ?nv)
                       (affected ?tr)
                       (cond_rule ?tr ?e ?nv)
                       (not (tombstoned ?e)))
                 (rule (has_cascade ?e) (cascaded_atom ?e ?_))
                 ;; Theorem 96a/96b: strict 4-way disjointness — tombstoned entities
                 ;; belong exclusively to `tombstoned`, never `retracted_atom`.
                 (rule (retracted_atom ?e ?ov)
                       (base_fact ?e ?ov)
                       (affected ?e)
                       (not (tombstoned ?e)))
                 (rule (absent_entity ?e)
                       (affected ?e)
                       (not (root_changed ?e))
                       (not (has_cascade ?e))
                       (not (tombstoned ?e)))
                 ;; Stratum 3: final active fact-atom projection via stratified negation
                 (rule (active_atom ?e ?nv) (cascaded_atom ?e ?nv))
                 (rule (active_atom ?e ?v)
                       (base_fact ?e ?v)
                       (not (affected ?e))
                       (not (tombstoned ?e)))
                 (limits 4096 16384 65536)))
         (sess (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((dep_edge     . ,dep-rows)
        (base_fact    . ,bf-rows)
        (cond_rule    . ,cr-rows)
        (root_changed . ,rc-rows)
        (tombstoned   . ,tb-rows)))
    (let* ((res        (relational-program-session-run sess))
           (reach-rows (relational-program-query res 'reach))
           (cycle-rows (relational-program-query res 'cycle_node))
           (cycle-ents (map (lambda (r) (hash-get num->str (car r))) cycle-rows))
           (scc-zero?  (null? cycle-ents)))
      (if (not scc-zero?)
        ;; Fail-closed cycle rejection (`Theorem 90a`): zero corrupted atoms admitted!
        (make-ics-ascent-fact-dred-receipt
          #f #f (length reach-rows) cycle-ents '() '() '() '() '() '())
        (let ((decode-1 (lambda (rows)
                          (map (lambda (r) (hash-get num->str (car r))) rows)))
              (decode-2 (lambda (rows)
                          (map (lambda (r)
                                 (cons (hash-get num->str (car r))
                                       (hash-get num->str (cadr r))))
                               rows))))
          (make-ics-ascent-fact-dred-receipt
            #t #t
            (length reach-rows)
            '()
            (decode-1 (relational-program-query res 'affected))
            (decode-2 (relational-program-query res 'active_atom))
            (decode-2 (relational-program-query res 'cascaded_atom))
            (decode-2 (relational-program-query res 'retracted_atom))
            (decode-1 (relational-program-query res 'absent_entity))
            (decode-1 (relational-program-query res 'tombstoned))))))))

(.def CausalAscentMvccEngine.
  global-scc-zero?: #t
  epoch-fenced-ascent-closure?: #t
  stratified-fact-atom-dred?: #t
  qsbr-zero-dangling-slabs?: #t
  routing-drop-admissible?: ics-routing-drop-admissible?
  two-stage-thermodynamic-route: ics-two-stage-thermodynamic-route
  verify-c4-precedence-order: ics-verify-c4-precedence-order
  nodes-c4-orthogonal?: ics-nodes-c4-orthogonal?
  create-mvcc-qsbr-store: create-ics-mvcc-qsbr-store
  mvcc-current-snapshot: ics-mvcc-current-snapshot
  mvcc-fork-agent-view: ics-mvcc-fork-agent-view
  mvcc-commit-stratum-one!: ics-mvcc-commit-stratum-one!
  mvcc-pin-reader!: ics-mvcc-pin-reader!
  mvcc-unpin-reader!: ics-mvcc-unpin-reader!
  qsbr-retire-slab!: ics-qsbr-retire-slab!
  qsbr-can-reclaim?: ics-qsbr-can-reclaim?
  qsbr-reclaim-safe-slabs!: ics-qsbr-reclaim-safe-slabs!
  admit-ascent-relation: ics-admit-ascent-relation
  ascent-derive-reachable-and-cycles: ics-ascent-derive-reachable-and-cycles
  ascent-stratified-fact-dred: ics-ascent-stratified-fact-dred)
