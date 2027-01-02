;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceContext
;;; Module:    `runtime/inference-context/lifecycle.ss`
;;;
;;; Operational RFC-0006 F14 / F15 / F16 Lifecycle Algebra (`OrgContextLifecycleEngine.`):
;;;   - F14 (`[REFUTE-LIT-2]`, Theorem ICS-17b, `SelectiveConeRetractionAndPackStoreRecall.lean`
;;;     Theorems 2-3 & `[RED-NEG 86..87]`): Non-destructive Tier-3 lossless PackStore
;;;     demotion & exact 0-regret cold wake (`hotBytes' + packBytes' == hotBytes + packBytes`,
;;;     Stratum-0 anchors strictly immutable).
;;;   - F15 (`[REFUTE-LIT-3b]`, Theorem ICS-17c, Theorems 4a & `[RED-NEG 88..89]`):
;;;     Selective Copy-on-Write MVCC `Cone+(u)` causal retraction (`O(blast_radius)`),
;;;     zero ghost atoms/edges, 100% orthogonal sibling branch preservation, QSBR slab
;;;     retirement strictly scoped to `Cone+(u)`, and Stratum-0 immutability.
;;;   - F16 (`[REFUTE-LIT-4]`, Theorem ICS-17d, Theorem 5b): Active-vs-Flat CXL/HBM
;;;     block transfer ratio accounting.
;;;
;;; Strictly pure functional Gerbil Scheme: ZERO `set!`, ZERO top-level globals,
;;; ZERO spinlocks, ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        "./types.ss"
        "./objects.ss")

(export
  (struct-out org-packstore-entry)
  (struct-out org-packstore)
  make-empty-org-packstore
  org-packstore-count
  org-packstore-total-bytes
  org-packstore-find
  org-packstore-contains?
  org-context-demote-atom-to-packstore
  org-context-wake-atom-from-packstore
  org-context-compute-causal-cone
  org-context-retract-causal-cone
  org-context-cxl-transfer-ratio
  OrgContextLifecycleEngine.)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct org-packstore-entry
  ((atom           : org-context-atom)
   (demoted-epoch  : :fixnum)
   (incident-edges : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-packstore-entry)

(defstruct org-packstore
  ((entries : :list))  ;; alist `((atom-id . org-packstore-entry) ...)`
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-context#org-packstore)

(def (make-empty-org-packstore) => org-packstore
  (org-packstore '()))

(def (org-packstore-count (pack : org-packstore)) => :fixnum
  (using (p pack :- org-packstore)
    (length p.entries)))

(def (org-packstore-find (pack : org-packstore) (atom-id : :string))
  (using (p pack :- org-packstore)
    (let ((kv (assoc atom-id p.entries)))
      (if kv (cdr kv) #f))))

(def (org-packstore-contains? (pack : org-packstore) (atom-id : :string)) => :boolean
  (and (org-packstore-find pack atom-id) #t))

(def (org-packstore-total-bytes (pack : org-packstore)) => :fixnum
  (using (p pack :- org-packstore)
    (let lp ((rest p.entries) (acc 0 :- :fixnum)) => :fixnum
      (if (null? rest)
        acc
        (let* ((ent (cdar rest))
               (a   (org-packstore-entry-atom ent)))
          (lp (cdr rest) (fx+ acc (string-length (org-context-atom-raw-text a)))))))))

(def (%alist-remove-id (xs : :list) (target : :string)) => :list
  (let lp ((rest xs) (acc '() :- :list)) => :list
    (cond
      ((null? rest) (reverse acc))
      ((string=? (caar rest) target) (lp (cdr rest) acc))
      (else (lp (cdr rest) (cons (car rest) acc))))))

(def (%alist-put-id (xs : :list) (key : :string) val) => :list
  (cons (cons key val) (%alist-remove-id xs key)))

(def (%string-member? (xs : :list) (target : :string)) => :boolean
  (let lp ((rest xs)) => :boolean
    (cond
      ((null? rest) #f)
      ((string=? (car rest) target) #t)
      (else (lp (cdr rest))))))

;; ============================================================================
;; 1. F14: Non-Destructive Tier-3 Lossless PackStore Demotion & 0-Regret Wake
;; ============================================================================

;; Demote a quiet-past non-Stratum-0 atom from hot Tier-1 residency into lossless
;; Tier-3 PackStore:
;;   - `total_durable_bytes` is strictly conserved (`hot_bytes' + pack_bytes' == hot_bytes + pack_bytes`)
;;   - `hot_bytes'` shrinks by `(string-length atom.raw-text)` (`0` GPU HBM retention)
;;   - Retires `atom.slab-id` at `snap.epoch` for QSBR safe physical reclamation
;;   - Fails closed on `Stratum-0` anchors (`[RED-NEG 87]`).
(def (org-context-demote-atom-to-packstore
       (snap : org-context-snapshot)
       (pack : org-packstore)
       (atom-id : :string))
  (let ((found (org-snapshot-find-atom snap atom-id)))
    (if (not (org-context-atom? found))
      (values #f 'atom-not-found snap pack)
      (using ((s snap :- org-context-snapshot)
              (p pack :- org-packstore)
              (a found :- org-context-atom))
        (if (fx= a.stratum 0)
          (values #f 'stratum-zero-anchor-immutable snap pack)
          (let* ((next-ep (fx+ s.epoch 1))
                 (inc-edges
                  (filter (lambda (e)
                            (using (eg e :- org-gql-edge)
                              (or (string=? eg.src atom-id)
                                  (string=? eg.dst atom-id))))
                          s.edges))
                 (rem-edges
                  (filter (lambda (e)
                            (using (eg e :- org-gql-edge)
                              (and (not (string=? eg.src atom-id))
                                   (not (string=? eg.dst atom-id)))))
                          s.edges))
                 (entry (org-packstore-entry a s.epoch inc-edges))
                 (next-snap
                  (org-context-snapshot
                    s.cut-id next-ep s.min-valid-epoch
                    (%alist-remove-id s.atoms atom-id)
                    rem-edges
                    (cons (cons a.slab-id s.epoch) s.retired-slabs)
                    s.active-reader-epochs
                    s.reclaimed-slabs))
                 (next-pack
                  (org-packstore (%alist-put-id p.entries atom-id entry))))
            (values #t 'demoted-to-packstore next-snap next-pack)))))))

;; Wake a dormant atom from lossless Tier-3 PackStore back into hot Tier-1 residency
;; with exact 0-regret byte & content-hash recovery (`[REFUTE-LIT-2]` / Theorem ICS-17b).
;; Re-attaches all saved incident edges whose peer atom is currently active in `snap`
;; while enforcing strict `SCC = 0` C4 rank ordering.
(def (org-context-wake-atom-from-packstore
       (snap : org-context-snapshot)
       (pack : org-packstore)
       (atom-id : :string))
  (let ((ent (org-packstore-find pack atom-id)))
    (if (not (org-packstore-entry? ent))
      (values #f 'packstore-atom-not-found #f snap pack)
      (if (org-snapshot-find-atom snap atom-id)
        (values #f 'atom-already-hot #f snap pack)
        (using ((s snap :- org-context-snapshot)
                (p pack :- org-packstore)
                (e ent :- org-packstore-entry))
          (let* ((a (:- e.atom org-context-atom))
                 (next-ep (fx+ s.epoch 1))
                 (fresh-slab (string-append "slab:" atom-id ":e" (number->string next-ep)))
                 (woken-atom
                  (using (at a :- org-context-atom)
                    (org-context-atom
                      at.id at.stratum at.c4-rank at.parents
                      at.byte-start at.byte-end at.raw-text at.content-hash
                      at.bpe-seam-certified? at.discourse-intact? at.plugin-id
                      fresh-slab (fx+ at.version 1) next-ep
                      at.envelope-min at.envelope-max at.envelope-centroid
                      at.envelope-radius at.envelope-radial-max)))
                 (base-snap
                  (org-context-snapshot
                    s.cut-id next-ep s.min-valid-epoch
                    (%alist-put-id s.atoms atom-id woken-atom)
                    s.edges
                    s.retired-slabs
                    s.active-reader-epochs
                    s.reclaimed-slabs))
                 (restored-snap
                  (let lp ((es e.incident-edges) (cur base-snap :- org-context-snapshot))
                    => org-context-snapshot
                    (if (null? es)
                      cur
                      (let ((eg (car es)))
                        (using (g eg :- org-gql-edge)
                          (let-values (((_ok _w ns)
                                        (org-context-add-certified-edge
                                          cur g.src g.dst g.rel-kind
                                          next-ep g.provenance)))
                            (lp (cdr es) ns)))))))
                 (next-pack (org-packstore (%alist-remove-id p.entries atom-id))))
            (values #t 'woken-from-packstore woken-atom restored-snap next-pack)))))))

;; ============================================================================
;; 2. F15: Selective Copy-on-Write MVCC `Cone+(u)` Retraction (`O(blast_radius)`)
;; ============================================================================

;; Compute deterministic forward causal cone `Cone+(target-id)` over active edges
;; (`fact-epoch >= min-valid-epoch`). Always returns sorted unique atom IDs.
(def (org-context-compute-causal-cone (snap : org-context-snapshot) (target-id : :string))
  => :list
  (if (not (org-snapshot-find-atom snap target-id))
    '()
    (using (s snap :- org-context-snapshot)
      (let lp ((frontier (list target-id) :- :list)
               (visited  (list target-id) :- :list))
        => :list
        (if (null? frontier)
          (:- (c4-stable-sort visited string<?) :list)
          (let ((next-f
                 (let lp-e ((es s.edges) (acc '() :- :list)) => :list
                   (if (null? es)
                     acc
                     (let ((eg (car es)))
                       (using (g eg :- org-gql-edge)
                         (if (and (fx>= g.fact-epoch s.min-valid-epoch)
                                  (%string-member? frontier g.src)
                                  (not (%string-member? visited g.dst))
                                  (not (%string-member? acc g.dst)))
                           (lp-e (cdr es) (cons g.dst acc))
                           (lp-e (cdr es) acc))))))))
            (let ((next-v
                   (let lp-v ((xs next-f) (acc visited :- :list)) => :list
                     (if (null? xs) acc (lp-v (cdr xs) (cons (car xs) acc))))))
              (lp next-f next-v))))))))

;; Selective CoW MVCC `Cone+(target-id)` retraction (`[REFUTE-LIT-3b]` / Theorem ICS-17c):
;;   - Refuses immutable `Stratum-0` anchors fail-closed (`[RED-NEG 89]`).
;;   - Removes strictly `Cone+(target-id)` from active atoms and purges ALL edges
;;     incident on `Cone+(target-id)` (Zero-Ghost `[RED-NEG 88]`).
;;   - Retires strictly `|Cone+(target-id)|` slabs at old epoch into `retired-slabs`
;;     for QSBR reclamation (`O(blast_radius)`).
;;   - Preserves ALL orthogonal sibling branches and `SCC = 0` 100% intact!
;; Returns `(values ok? reason blast-radius retracted-ids next-snap)`.
(def (org-context-retract-causal-cone (snap : org-context-snapshot) (target-id : :string))
  (let ((target (org-snapshot-find-atom snap target-id)))
    (if (not (org-context-atom? target))
      (values #f 'atom-not-found 0 '() snap)
      (using ((s snap :- org-context-snapshot)
              (t target :- org-context-atom))
        (if (fx= t.stratum 0)
          (values #f 'stratum-zero-anchor-immutable 0 '() snap)
          (let* ((cone (org-context-compute-causal-cone snap target-id))
                 (cone-has-stratum-zero?
                  (let lp ((ids cone)) => :boolean
                    (if (null? ids)
                      #f
                      (let ((a (org-snapshot-find-atom snap (car ids))))
                        (if (and (org-context-atom? a)
                                 (fx= (org-context-atom-stratum a) 0))
                          #t
                          (lp (cdr ids))))))))
            (if cone-has-stratum-zero?
              (values #f 'stratum-zero-anchor-in-cone 0 '() snap)
              (let* ((next-ep (fx+ s.epoch 1))
                     (kept-atoms
                      (filter (lambda (kv) (not (%string-member? cone (car kv)))) s.atoms))
                     (kept-edges
                      (filter (lambda (e)
                                (using (g e :- org-gql-edge)
                                  (and (not (%string-member? cone g.src))
                                       (not (%string-member? cone g.dst)))))
                              s.edges))
                     (new-retired
                      (let lp ((ids cone) (acc s.retired-slabs :- :list)) => :list
                        (if (null? ids)
                          acc
                          (let ((a (org-snapshot-find-atom snap (car ids))))
                            (if (org-context-atom? a)
                              (lp (cdr ids) (cons (cons (org-context-atom-slab-id a) s.epoch) acc))
                              (lp (cdr ids) acc))))))
                     (next-snap
                      (org-context-snapshot
                        s.cut-id next-ep s.min-valid-epoch
                        kept-atoms kept-edges
                        new-retired s.active-reader-epochs s.reclaimed-slabs)))
                (values #t 'causal-cone-retracted (length cone) cone next-snap)))))))))

;; ============================================================================
;; 3. F16: Active-vs-Flat CXL/HBM Block Transfer Ratio Telemetry
;; ============================================================================

(def (org-context-cxl-transfer-ratio (total-blocks : :fixnum) (active-blocks : :fixnum))
  => :flonum
  (if (fx<= total-blocks 0)
    1.0
    (fl/ (exact->inexact total-blocks)
         (exact->inexact (fxmax 1 (fxmin total-blocks active-blocks))))))

(.def OrgContextLifecycleEngine.
  create-packstore:         make-empty-org-packstore
  packstore-count:          org-packstore-count
  packstore-total-bytes:    org-packstore-total-bytes
  packstore-find:           org-packstore-find
  packstore-contains?:      org-packstore-contains?
  demote-to-packstore:      org-context-demote-atom-to-packstore
  wake-from-packstore:      org-context-wake-atom-from-packstore
  compute-causal-cone:      org-context-compute-causal-cone
  retract-causal-cone:      org-context-retract-causal-cone
  cxl-transfer-ratio:       org-context-cxl-transfer-ratio)
