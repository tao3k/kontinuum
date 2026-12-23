;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/ascent-bitemporal-dred
;;;
;;; Unified `:gerbil-ascent` Bitemporal Version-History Lattice, Retained
;;; Epoch-Fenced Dependency-Invalidated Incremental Stratified DReD Session,
;;; and Gotcha-Resolution Causal Pairing Engine (`Theorems 91-93`).
;;;
;;; Formal Verification:
;;;   - Lean 4: `BitemporalAscentVersionLatticeAndIncrementalDredCalculus.lean`
;;;     (Refutations 91-93 & Theorems 91a-91c, 92a-92b, 93a-93b)
;;;   - Quint:  `bitemporal_ascent_version_lattice_incremental_dred_spec.qnt`
;;;     (Apalache unbounded inductive SMT + 1M-step simulation)

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        :gerbil-ascent/program/scheme-language
        (only-in :gerbil-ascent/program/update-selection
                 gerbil-ascent-update-eligible?)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        "./causal-mvcc-ascent.ss")

(export
  AscentBitemporalDredEngine.
  (struct-out ics-ascent-bitemporal-version-receipt)
  (struct-out ics-ascent-gotcha-pairing-receipt)
  (struct-out ics-ascent-unified-epoch-receipt)
  (struct-out ics-ascent-unified-dred-session)
  create-ics-ascent-unified-dred-session
  ics-ascent-unified-dred-advance-epoch!
  ics-ascent-bitemporal-version-dred
  ics-ascent-derive-gotcha-resolution-pairs)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Typed Receipts & Retained Epoch-Fenced `:gerbil-ascent` Session State
;; ============================================================================

;; Theorem 91a-91c: Stratified Bitemporal Version-History Lattice Receipt.
(defstruct ics-ascent-bitemporal-version-receipt
  ((cutoff-ts               : :integer)
   (visible-versions        : :list)   ;; sorted earliest->latest: `((ent val ts) ...)`
   (latest-versions         : :list)   ;; `((ent val ts) ...)` unique frontier per entity
   (superseded-versions     : :list)   ;; `((ent val ts) ...)`
   (future-blocked-versions : :list))  ;; `((ent val ts) ...)` strictly `ts > cutoff-ts`
  transparent: #t
  final: #t)

;; Theorem 93a-93b: Stratified Gotcha-Resolution Causal Pairing Receipt.
(defstruct ics-ascent-gotcha-pairing-receipt
  ((gotcha-pairs       : :list)   ;; `((fail-id . succ-id) ...)`
   (unresolved-gotchas : :list))  ;; `(fail-id ...)`
  transparent: #t
  final: #t)

;; Theorem 92a-92b: Retained Epoch-Fenced Unified `:gerbil-ascent` Receipt.
(defstruct ics-ascent-unified-epoch-receipt
  ((epoch                 : :fixnum)
   (update-eligible?      : :boolean)
   (reused-components     : :list)   ;; unchanged orthogonal components reused without recompute
   (recomputed-components : :list)   ;; invalidated & atomically recomputed components
   (fact-dred-receipt     : ics-ascent-fact-dred-receipt)
   (version-receipt       : ics-ascent-bitemporal-version-receipt)
   (gotcha-receipt        : ics-ascent-gotcha-pairing-receipt))
  transparent: #t
  final: #t)

(defstruct ics-ascent-unified-dred-session
  ((program            : :t)
   (ascent-session     : :t)
   (update-eligible?   : :boolean)
   (epoch-box          : :t)
   (initialized-box    : :t)
   (str->num           : :t)
   (num->str           : :t)
   (next-id-box        : :t)
   (last-dred-rows-box : :t)
   (last-ver-rows-box  : :t)
   (last-got-rows-box  : :t)
   (last-cutoff-box    : :t))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Unified Checked `:gerbil-ascent` Program (`gerbil-ascent-update-eligible?`)
;; ============================================================================

(def (%make-unified-ascent-program)
  (relational-program
    ;; --- Component 1: 4-Stratum Fact-Atom DReD (`Theorems 88 & 90`) ---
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

    (rule (reach ?a ?b) (dep_edge ?a ?b))
    (rule (reach ?a ?c) (reach ?a ?b) (dep_edge ?b ?c))
    (rule (cycle_node ?n) (reach ?n ?n))
    (rule (affected ?e) (root_changed ?e))
    (rule (affected ?t) (root_changed ?r) (reach ?r ?t))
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
    (rule (active_atom ?e ?nv) (cascaded_atom ?e ?nv))
    (rule (active_atom ?e ?v)
          (base_fact ?e ?v)
          (not (affected ?e))
          (not (tombstoned ?e)))

    ;; --- Component 2: Bitemporal Version-History Lattice (`Theorem 91`) ---
    ;; `cutoff_next(c)` stores `cutoff_ts + 1` so checked `(where (< ?ts ?c))`
    ;; enforces the exact inclusive bitemporal cutoff fence `ts <= cutoff_ts`.
    (relation version_fact (ent val ts) '())
    (relation cutoff_next (cnext) '())
    (relation visible_version (ent val ts))
    (relation has_newer (ent ts))
    (relation superseded_version (ent val ts))
    (relation latest_version (ent val ts))
    (relation future_blocked (ent val ts))

    (rule (visible_version ?e ?v ?t)
          (version_fact ?e ?v ?t)
          (cutoff_next ?cn)
          (where (< ?t ?cn)))
    (rule (has_newer ?e ?t1)
          (visible_version ?e ?_ ?t1)
          (visible_version ?e ?_ ?t2)
          (where (< ?t1 ?t2)))
    (rule (superseded_version ?e ?v ?t)
          (visible_version ?e ?v ?t)
          (has_newer ?e ?t))
    (rule (latest_version ?e ?v ?t)
          (visible_version ?e ?v ?t)
          (not (has_newer ?e ?t)))
    (rule (future_blocked ?e ?v ?t)
          (version_fact ?e ?v ?t)
          (not (visible_version ?e ?v ?t)))

    ;; --- Component 3: Gotcha-Resolution Causal Pairing (`Theorem 93`) ---
    (relation warning_node (wid) '())
    (relation resolution_node (rid) '())
    (relation edge_contradicts (src dst) '())
    (relation edge_resolves (src dst) '())
    (relation edge_supports (src dst) '())
    (relation gotcha_link (wid rid))
    (relation has_resolution (wid))
    (relation unresolved_gotcha (wid))

    (rule (gotcha_link ?w ?r)
          (warning_node ?w)
          (resolution_node ?r)
          (edge_contradicts ?w ?r))
    (rule (gotcha_link ?w ?r)
          (warning_node ?w)
          (resolution_node ?r)
          (edge_resolves ?r ?w))
    (rule (gotcha_link ?w ?r2)
          (gotcha_link ?w ?r1)
          (edge_supports ?r1 ?r2)
          (resolution_node ?r2))
    (rule (has_resolution ?w) (gotcha_link ?w ?_))
    (rule (unresolved_gotcha ?w)
          (warning_node ?w)
          (not (has_resolution ?w)))

    (limits 8192 32768 131072)))

(def (create-ics-ascent-unified-dred-session) => ics-ascent-unified-dred-session
  (let* ((prog (begin (%make-unified-ascent-program)))
         (elig? (and (gerbil-ascent-update-eligible? prog) #t))
         (sess (relational-open-program-session prog)))
    (make-ics-ascent-unified-dred-session
      prog sess elig? (box 0) (box #f)
      (make-hash-table) (make-hash-table) (box 1)
      (box #f) (box #f) (box #f) (box 0))))

(def (%session-intern! (u : ics-ascent-unified-dred-session) (s : :string)) => :fixnum
  (let ((s2n (ics-ascent-unified-dred-session-str->num u))
        (n2s (ics-ascent-unified-dred-session-num->str u))
        (nb  (ics-ascent-unified-dred-session-next-id-box u)))
    (or (hash-get s2n s)
        (let ((n (unbox nb)))
          (set-box! nb (fx+ n 1))
          (hash-put! s2n s n)
          (hash-put! n2s n s)
          n))))

(def (%sort-version-triples (xs : :list)) => :list
  (c4-stable-sort
    xs
    (lambda (a b)
      (let ((ea (car a)) (eb (car b)))
        (if (string=? ea eb)
          (< (caddr a) (caddr b))
          (string<? ea eb))))))

;;; Advances the retained `:gerbil-ascent` session to a new epoch (`Theorem 92`):
;;;   - Encodes each component's EDB using the session's monotonic interner.
;;;   - Sends ONLY changed components' EDB relations to `relational-program-transaction!`,
;;;     allowing `:gerbil-ascent`'s `gerbil-ascent-update-selection` to preserve and
;;;     reuse unchanged orthogonal components while atomically invalidating and
;;;     recomputing every stratum affected by any non-monotonic retraction/tombstone
;;;     or cutoff shift (`0` zombie tuples guaranteed!).
(def (ics-ascent-unified-dred-advance-epoch!
       (u : ics-ascent-unified-dred-session)
       dep-edges:           (dep-edges : :list := '())
       base-facts:          (base-facts : :list := '())
       cond-rules:          (cond-rules : :list := '())
       changed-entities:    (changed-entities : :list := '())
       tombstoned-entities: (tombstoned-entities : :list := '())
       version-facts:       (version-facts : :list := '())
       cutoff-ts:           (cutoff-ts : :integer := 999999999999)
       warning-ids:         (warning-ids : :list := '())
       resolution-ids:      (resolution-ids : :list := '())
       contradicts-edges:   (contradicts-edges : :list := '())
       resolves-edges:      (resolves-edges : :list := '())
       supports-edges:      (supports-edges : :list := '())) => ics-ascent-unified-epoch-receipt
  (let* ((intern! (lambda (s) (%session-intern! u s)))
         (n2s     (ics-ascent-unified-dred-session-num->str u))
         ;; Component 1 rows
         (dep-rows  (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) dep-edges))
         (bf-rows   (map (lambda (p) (list (intern! (car p)) (intern! (cdr p)))) base-facts))
         (cr-rows   (map (lambda (r) (list (intern! (car r)) (intern! (cadr r)) (intern! (caddr r))))
                         cond-rules))
         (rc-rows   (map (lambda (e) (list (intern! e))) changed-entities))
         (tb-rows   (map (lambda (e) (list (intern! e))) tombstoned-entities))
         (dred-pack (list dep-rows bf-rows cr-rows rc-rows tb-rows))
         ;; Component 2 rows
         (vf-rows   (map (lambda (v) (list (intern! (car v)) (intern! (cadr v)) (caddr v)))
                         version-facts))
         (cn-rows   (list (list (+ cutoff-ts 1))))
         (ver-pack  (list vf-rows cn-rows))
         ;; Component 3 rows
         (w-rows    (map (lambda (x) (list (intern! x))) warning-ids))
         (r-rows    (map (lambda (x) (list (intern! x))) resolution-ids))
         (ec-rows   (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) contradicts-edges))
         (er-rows   (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) resolves-edges))
         (es-rows   (map (lambda (e) (list (intern! (car e)) (intern! (cdr e)))) supports-edges))
         (got-pack  (list w-rows r-rows ec-rows er-rows es-rows))
         (init?     (unbox (ics-ascent-unified-dred-session-initialized-box u)))
         (dred-chg? (or (not init?) (not (equal? dred-pack (unbox (ics-ascent-unified-dred-session-last-dred-rows-box u))))))
         (ver-chg?  (or (not init?) (not (equal? ver-pack  (unbox (ics-ascent-unified-dred-session-last-ver-rows-box u))))))
         (got-chg?  (or (not init?) (not (equal? got-pack  (unbox (ics-ascent-unified-dred-session-last-got-rows-box u))))))
         (repls
          (append
            (if dred-chg?
              `((dep_edge . ,dep-rows) (base_fact . ,bf-rows) (cond_rule . ,cr-rows)
                (root_changed . ,rc-rows) (tombstoned . ,tb-rows))
              '())
            (if ver-chg?
              `((version_fact . ,vf-rows) (cutoff_next . ,cn-rows))
              '())
            (if got-chg?
              `((warning_node . ,w-rows) (resolution_node . ,r-rows)
                (edge_contradicts . ,ec-rows) (edge_resolves . ,er-rows)
                (edge_supports . ,es-rows))
              '())))
         (sess (ics-ascent-unified-dred-session-ascent-session u)))
    (when (pair? repls)
      (relational-program-transaction! sess repls))
    (let* ((res        (relational-program-session-run sess))
           (next-ep    (fx+ (unbox (ics-ascent-unified-dred-session-epoch-box u)) 1))
           (reused     (append (if (and init? (not dred-chg?)) '(fact-dred) '())
                               (if (and init? (not ver-chg?))  '(bitemporal-version) '())
                               (if (and init? (not got-chg?))  '(gotcha-pairing) '())))
           (recomputed (append (if dred-chg? '(fact-dred) '())
                               (if ver-chg?  '(bitemporal-version) '())
                               (if got-chg?  '(gotcha-pairing) '())))
           (decode-1   (lambda (rows) (map (lambda (r) (hash-get n2s (car r))) rows)))
           (decode-2   (lambda (rows)
                         (map (lambda (r) (cons (hash-get n2s (car r)) (hash-get n2s (cadr r))))
                              rows)))
           (decode-v   (lambda (rows)
                         (%sort-version-triples
                           (map (lambda (r) (list (hash-get n2s (car r))
                                                  (hash-get n2s (cadr r))
                                                  (caddr r)))
                                rows))))
           ;; Decode Component 1 (Fail-closed `SCC = 0` check)
           (reach-rows (relational-program-query res 'reach))
           (cycle-ents (decode-1 (relational-program-query res 'cycle_node)))
           (scc-zero?  (null? cycle-ents))
           (dred-rec
            (if (not scc-zero?)
              (make-ics-ascent-fact-dred-receipt
                #f #f (length reach-rows) cycle-ents '() '() '() '() '() '())
              (make-ics-ascent-fact-dred-receipt
                #t #t (length reach-rows) '()
                (decode-1 (relational-program-query res 'affected))
                (decode-2 (relational-program-query res 'active_atom))
                (decode-2 (relational-program-query res 'cascaded_atom))
                (decode-2 (relational-program-query res 'retracted_atom))
                (decode-1 (relational-program-query res 'absent_entity))
                (decode-1 (relational-program-query res 'tombstoned)))))
           ;; Decode Component 2 (Bitemporal Version-History Lattice)
           (ver-rec
            (make-ics-ascent-bitemporal-version-receipt
              cutoff-ts
              (decode-v (relational-program-query res 'visible_version))
              (decode-v (relational-program-query res 'latest_version))
              (decode-v (relational-program-query res 'superseded_version))
              (decode-v (relational-program-query res 'future_blocked))))
           ;; Decode Component 3 (Gotcha-Resolution Causal Pairing)
           (got-rec
            (make-ics-ascent-gotcha-pairing-receipt
              (decode-2 (relational-program-query res 'gotcha_link))
              (decode-1 (relational-program-query res 'unresolved_gotcha)))))
      (set-box! (ics-ascent-unified-dred-session-epoch-box u) next-ep)
      (set-box! (ics-ascent-unified-dred-session-initialized-box u) #t)
      (set-box! (ics-ascent-unified-dred-session-last-dred-rows-box u) dred-pack)
      (set-box! (ics-ascent-unified-dred-session-last-ver-rows-box u) ver-pack)
      (set-box! (ics-ascent-unified-dred-session-last-got-rows-box u) got-pack)
      (set-box! (ics-ascent-unified-dred-session-last-cutoff-box u) cutoff-ts)
      (make-ics-ascent-unified-epoch-receipt
        next-ep
        (ics-ascent-unified-dred-session-update-eligible? u)
        reused recomputed
        dred-rec ver-rec got-rec))))

;; ============================================================================
;; 3. One-Shot Convenience Entrypoints & POO Prototype
;; ============================================================================

(def (ics-ascent-bitemporal-version-dred
       (version-facts : :list)
       (cutoff-ts : :integer)) => ics-ascent-bitemporal-version-receipt
  (let* ((u  (create-ics-ascent-unified-dred-session))
         (ep (ics-ascent-unified-dred-advance-epoch!
               u version-facts: version-facts cutoff-ts: cutoff-ts)))
    (ics-ascent-unified-epoch-receipt-version-receipt ep)))

(def (ics-ascent-derive-gotcha-resolution-pairs
       (warning-ids : :list)
       (resolution-ids : :list)
       (contradicts-edges : :list)
       (resolves-edges : :list)
       (supports-edges : :list)) => ics-ascent-gotcha-pairing-receipt
  (let* ((u  (create-ics-ascent-unified-dred-session))
         (ep (ics-ascent-unified-dred-advance-epoch!
               u
               warning-ids: warning-ids
               resolution-ids: resolution-ids
               contradicts-edges: contradicts-edges
               resolves-edges: resolves-edges
               supports-edges: supports-edges)))
    (ics-ascent-unified-epoch-receipt-gotcha-receipt ep)))

(.def AscentBitemporalDredEngine.
  engine-id:                   'ascent-bitemporal-version-and-incremental-dred
  bitemporal-cutoff-fenced?:   #t
  incremental-update-eligible?: #t
  gotcha-resolution-pairing?:  #t
  create-unified-session:      create-ics-ascent-unified-dred-session
  advance-epoch!:              ics-ascent-unified-dred-advance-epoch!
  bitemporal-version-dred:     ics-ascent-bitemporal-version-dred
  derive-gotcha-pairs:         ics-ascent-derive-gotcha-resolution-pairs)
