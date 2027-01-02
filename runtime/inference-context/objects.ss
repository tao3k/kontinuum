;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceContext
;;; Module:    `runtime/inference-context/objects.ss`
;;;
;;; Core Scale-Free Lossless OrgContext × C4 Precedence Graph × Persistent
;;; Copy-on-Write Multi-Agent MVCC × Epoch/QSBR Slab Reclamation (RFC-0006, F7, F8b).
;;; Pure functional Gerbil Scheme: ZERO top-level `set!`, ZERO top-level hash tables,
;;; ZERO spinlocks, ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        "./types.ss")

(export
  make-empty-org-context-snapshot
  org-snapshot-find-atom
  org-snapshot-atom-count
  org-snapshot-total-bytes
  org-snapshot-edge-count
  org-snapshot-scc-zero?
  org-snapshot-has-edge?
  org-context-add-atom
  org-context-extend-causal-branch
  org-context-add-certified-edge
  org-context-retract-epoch
  org-context-mvcc-commit
  org-context-pin-reader-epoch
  org-context-release-reader-epoch
  org-context-qsbr-can-reclaim?
  org-context-qsbr-reclaim-slab
  thermodynamic-routing-drop-admissible?
  OrgContextIrEngine.)

(declare (block) (standard-bindings) (extended-bindings))

(def (make-empty-org-context-snapshot (cut-id : :string))
  => org-context-snapshot
  (org-context-snapshot cut-id 1 1 '() '() '() '() '()))

(def (org-snapshot-find-atom (snap : org-context-snapshot) (atom-id : :string))
  (using (s snap :- org-context-snapshot)
    (let ((pair (assoc atom-id s.atoms)))
      (if pair (cdr pair) #f))))

(def (org-snapshot-atom-count (snap : org-context-snapshot))
  => :fixnum
  (using (s snap :- org-context-snapshot)
    (length s.atoms)))

(def (org-snapshot-total-bytes (snap : org-context-snapshot))
  => :fixnum
  (using (s snap :- org-context-snapshot)
    (let lp ((rest s.atoms) (acc 0 :- :fixnum))
      => :fixnum
      (if (null? rest)
        acc
        (let ((a (cdar rest)))
          (using (at a :- org-context-atom)
            (lp (cdr rest) (fx+ acc (string-length at.raw-text)))))))))

(def (org-snapshot-edge-count (snap : org-context-snapshot))
  => :fixnum
  (using (s snap :- org-context-snapshot)
    (length s.edges)))

(def (org-snapshot-has-edge? (snap : org-context-snapshot)
                             (src : :string)
                             (dst : :string)
                             (rel-kind : :symbol))
  => :boolean
  (using (s snap :- org-context-snapshot)
    (let lp ((rest s.edges))
      => :boolean
      (if (null? rest)
        #f
        (let ((e (car rest)))
          (using (eg e :- org-gql-edge)
            (if (and (string=? eg.src src)
                     (string=? eg.dst dst)
                     (or (eq? rel-kind '*) (eq? eg.rel-kind rel-kind)))
              #t
              (lp (cdr rest)))))))))

;; Theorem ICS-10a: `∀ (u,v) ∈ edges, rank(u) < rank(v)` implies global `SCC = 0`.
(def (org-snapshot-scc-zero? (snap : org-context-snapshot))
  => :boolean
  (using (s snap :- org-context-snapshot)
    (let lp ((rest s.edges))
      => :boolean
      (if (null? rest)
        #t
        (let* ((e (car rest))
               (src-atom (org-snapshot-find-atom snap (org-gql-edge-src e)))
               (dst-atom (org-snapshot-find-atom snap (org-gql-edge-dst e))))
          (if (and (org-context-atom? src-atom)
                   (org-context-atom? dst-atom)
                   (fx< (org-context-atom-c4-rank src-atom)
                        (org-context-atom-c4-rank dst-atom)))
            (lp (cdr rest))
            #f))))))

(def (%alist-put (xs : :list) (key : :string) val)
  => :list
  (let lp ((rest xs) (acc '() :- :list) (replaced? #f :- :boolean))
    => :list
    (cond
      ((null? rest)
       (if replaced? (reverse acc) (cons (cons key val) (reverse acc))))
      ((string=? (caar rest) key)
       (lp (cdr rest) (cons (cons key val) acc) #t))
      (else
       (lp (cdr rest) (cons (car rest) acc) replaced?)))))

(def (%list-remove-first-fixnum (xs : :list) (target : :fixnum))
  => :list
  (let lp ((rest xs) (acc '() :- :list) (done? #f :- :boolean))
    => :list
    (cond
      ((null? rest) (reverse acc))
      ((and (not done?) (fx= (car rest) target))
       (lp (cdr rest) acc #t))
      (else
       (lp (cdr rest) (cons (car rest) acc) done?)))))

(def (org-context-add-atom (snap : org-context-snapshot) (atom : org-context-atom))
  (using ((s snap :- org-context-snapshot)
          (a atom :- org-context-atom))
    (if (org-snapshot-find-atom snap a.id)
      (values #f 'duplicate-atom-id snap)
      (let ((parents-ok?
             (let lp ((ps a.parents))
               => :boolean
               (if (null? ps)
                 #t
                 (let ((p (org-snapshot-find-atom snap (car ps))))
                   (if (and (org-context-atom? p)
                            (fx< (org-context-atom-c4-rank p) a.c4-rank))
                     (lp (cdr ps))
                     #f))))))
        (if (not parents-ok?)
          (values #f 'c4-precedence-violation snap)
          (let* ((new-edges
                  (let lp ((ps a.parents) (acc s.edges :- :list))
                    => :list
                    (if (null? ps)
                      acc
                      (lp (cdr ps)
                          (cons (org-gql-edge (car ps) a.id 'CONTAINS s.epoch 'tier0-cst)
                                acc)))))
                 (next-snap
                  (org-context-snapshot
                    s.cut-id s.epoch s.min-valid-epoch
                    (%alist-put s.atoms a.id atom)
                    new-edges
                    s.retired-slabs s.active-reader-epochs s.reclaimed-slabs)))
            (values #t 'admitted next-snap)))))))

;; Causal Answer-Feedback Extension (`Root -> Q -> A -> {Branch_1, Branch_2}`).
(def (org-context-extend-causal-branch (snap : org-context-snapshot)
                                       (parent-id : :string)
                                       (child-id : :string)
                                       (stratum : :fixnum)
                                       (raw-text : :string)
                                       (rel-kind : :symbol))
  (let ((parent (org-snapshot-find-atom snap parent-id)))
    (if (not (org-context-atom? parent))
      (values #f 'missing-parent snap)
      (using ((s snap :- org-context-snapshot)
              (p parent :- org-context-atom))
        (let* ((rank (fx+ p.c4-rank 1))
               (chash (c4-fnv1a-64-string (string-append child-id "|" raw-text)))
               (slab-id (string-append "slab:" child-id ":e" (number->string s.epoch)))
               (atom (org-context-atom
                       child-id stratum rank (list parent-id)
                       0 (string-length raw-text) raw-text chash
                       #t #t 'causal-branch slab-id 1 s.epoch
                       '() '() '() 0.0 0.0)))
          (let-values (((ok? why s1) (org-context-add-atom snap atom)))
            (if (not ok?)
              (values #f why snap)
              (org-context-add-certified-edge s1 parent-id child-id rel-kind s.epoch 'tier0-cst))))))))

;; Epoch-fenced, `SCC = 0`-certified GQL / ASCENT edge admission (Theorem ICS-11b).
(def (org-context-add-certified-edge (snap : org-context-snapshot)
                                     (src : :string)
                                     (dst : :string)
                                     (rel-kind : :symbol)
                                     (fact-epoch : :fixnum)
                                     (provenance : :symbol))
  (using (s snap :- org-context-snapshot)
    (let ((src-atom (org-snapshot-find-atom snap src))
          (dst-atom (org-snapshot-find-atom snap dst)))
      (cond
        ((or (not (org-context-atom? src-atom))
             (not (org-context-atom? dst-atom)))
         (values #f 'nonexistent-endpoint snap))
        ((fx< fact-epoch s.min-valid-epoch)
         (values #f 'stale-epoch-zombie-fact snap))
        ((not (fx< (org-context-atom-c4-rank src-atom)
                   (org-context-atom-c4-rank dst-atom)))
         (values #f 'scc-cycle-rejected snap))
        ((org-snapshot-has-edge? snap src dst rel-kind)
         (values #t 'edge-already-present snap))
        (else
         (values #t 'edge-admitted
                 (org-context-snapshot
                   s.cut-id s.epoch s.min-valid-epoch s.atoms
                   (cons (org-gql-edge src dst rel-kind fact-epoch provenance) s.edges)
                   s.retired-slabs s.active-reader-epochs s.reclaimed-slabs)))))))

(def (org-context-retract-epoch (snap : org-context-snapshot))
  => org-context-snapshot
  (using (s snap :- org-context-snapshot)
    (org-context-snapshot
      s.cut-id s.epoch s.epoch s.atoms s.edges
      s.retired-slabs s.active-reader-epochs s.reclaimed-slabs)))

;; Persistent Copy-on-Write Multi-Agent MVCC commit (Theorem ICS-10c).
(def (org-context-mvcc-commit (snap : org-context-snapshot)
                              (atom-id : :string)
                              (new-raw-text : :string))
  (let ((existing (org-snapshot-find-atom snap atom-id)))
    (if (not (org-context-atom? existing))
      (values #f 'atom-not-found snap)
      (using ((s snap :- org-context-snapshot)
              (old existing :- org-context-atom))
        (if (fx= old.stratum 0)
          (values #f 'stratum-zero-anchor-immutable snap)
          (let* ((next-ep (fx+ s.epoch 1))
                 (next-ver (fx+ old.version 1))
                 (new-slab (string-append "slab:" atom-id ":e" (number->string next-ep)))
                 (new-hash (c4-fnv1a-64-string
                             (string-append atom-id "@v" (number->string next-ver) "|" new-raw-text)))
                 (updated
                  (org-context-atom
                    old.id old.stratum old.c4-rank old.parents
                    0 (string-length new-raw-text) new-raw-text new-hash
                    old.bpe-seam-certified? old.discourse-intact? old.plugin-id
                    new-slab next-ver next-ep
                    old.envelope-min old.envelope-max old.envelope-centroid
                    old.envelope-radius old.envelope-radial-max))
                 (next-snap
                  (org-context-snapshot
                    s.cut-id next-ep s.min-valid-epoch
                    (%alist-put s.atoms atom-id updated)
                    s.edges
                    (cons (cons old.slab-id s.epoch) s.retired-slabs)
                    s.active-reader-epochs
                    s.reclaimed-slabs)))
            (values #t 'mvcc-committed next-snap)))))))

(def (org-context-pin-reader-epoch (snap : org-context-snapshot) (reader-epoch : :fixnum))
  => org-context-snapshot
  (using (s snap :- org-context-snapshot)
    (org-context-snapshot
      s.cut-id s.epoch s.min-valid-epoch s.atoms s.edges
      s.retired-slabs (cons reader-epoch s.active-reader-epochs) s.reclaimed-slabs)))

(def (org-context-release-reader-epoch (snap : org-context-snapshot) (reader-epoch : :fixnum))
  => org-context-snapshot
  (using (s snap :- org-context-snapshot)
    (org-context-snapshot
      s.cut-id s.epoch s.min-valid-epoch s.atoms s.edges
      s.retired-slabs
      (%list-remove-first-fixnum s.active-reader-epochs reader-epoch)
      s.reclaimed-slabs)))

;; Theorem ICS-10d: QSBR safe physical reclamation iff `∀ r ∈ active-readers, retire-epoch < r`.
(def (org-context-qsbr-can-reclaim? (retire-epoch : :fixnum) (active-reader-epochs : :list))
  => :boolean
  (let lp ((rs active-reader-epochs))
    => :boolean
    (cond
      ((null? rs) #t)
      ((fx< retire-epoch (car rs)) (lp (cdr rs)))
      (else #f))))

(def (org-context-qsbr-reclaim-slab (snap : org-context-snapshot) (slab-id : :string))
  (using (s snap :- org-context-snapshot)
    (let ((entry (assoc slab-id s.retired-slabs)))
      (cond
        ((not entry) (values #f 'slab-not-retired snap))
        ((member slab-id s.reclaimed-slabs) (values #f 'slab-already-reclaimed snap))
        ((not (org-context-qsbr-can-reclaim? (cdr entry) s.active-reader-epochs))
         (values #f 'qsbr-active-reader-pins-epoch snap))
        (else
         (values #t 'slab-reclaimed
                 (org-context-snapshot
                   s.cut-id s.epoch s.min-valid-epoch s.atoms s.edges
                   s.retired-slabs s.active-reader-epochs
                   (cons slab-id s.reclaimed-slabs))))))))

;; F6 (Theorem ICS-9b): Strict track rejects non-quarter-ULP background drops fail-closed.
;; Single Source of Truth in Core `Runtime.InferenceContext` (zero Core -> Feature cycle).
(def (thermodynamic-routing-drop-admissible? (track : :symbol)
                                             (dropped-mass : :real)
                                             (quarter-ulp-floor : :real))
  => :boolean
  (cond
    ((eq? track 'flat-strict-zero-ulp) (<= dropped-mass quarter-ulp-floor))
    ((eq? track 'star-causal-routed-top-m) #t)
    (else #f)))

(.def OrgContextIrEngine.
  snapshot-factory: make-empty-org-context-snapshot
  atom-lookup: org-snapshot-find-atom
  atom-count: org-snapshot-atom-count
  total-bytes: org-snapshot-total-bytes
  edge-count: org-snapshot-edge-count
  scc-zero?: org-snapshot-scc-zero?
  edge-membership: org-snapshot-has-edge?
  atom-admission: org-context-add-atom
  causal-branch-extension: org-context-extend-causal-branch
  certified-edge-admission: org-context-add-certified-edge
  epoch-retraction: org-context-retract-epoch
  mvcc-commit: org-context-mvcc-commit
  reader-epoch-pin: org-context-pin-reader-epoch
  reader-epoch-release: org-context-release-reader-epoch
  qsbr-reclaim-predicate: org-context-qsbr-can-reclaim?
  qsbr-slab-reclamation: org-context-qsbr-reclaim-slab)
