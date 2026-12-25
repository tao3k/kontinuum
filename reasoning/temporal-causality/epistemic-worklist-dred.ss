;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
;;;
;;; Constitutional Law 14 — Linear-Time Flat `u32vector` CSR/CSC Worklist `DRed`
;;; Belief-Revision & Causal-Cut Traversal Engine (`epistemic-worklist-dred.ss`).
;;;
;;; Eliminates `O(|V| * D)` full-graph hash-table rescans and linked-list pointer
;;; chasing on the hot inference path by executing directly over the contiguous
;;; numeric arrays of `micro-graphar-projection` (`ordered_by_source` CSR +
;;; `ordered_by_dest` CSC + Hot Structural columns), touching strictly `0` bytes
;;; of the Cold Verbatim property column group.
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `PhysicalGraphArPersistenceAndWorklistDredSafety.lean`
;;;     (Theorems `WG-1a..1e` exact Kleene LFP equivalence, cyclic zombie
;;;      elimination, disjunctive mitigation preservation, linear `<= |E|`
;;;      CSR relaxation bound, exact multi-edge decrement conservation;
;;;      `[RED-NEG-WG-1..2]`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsPhysicalGraphArWorklistDredSpec.lean` (8/8 PASS).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;; ZERO Org syntax, ZERO host I/O, ZERO raw `box`, ZERO `eval`, ZERO `with-catch`.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss"
        "epistemic-memory-belief-revision.ss"
        "epistemic-micro-graphar.ss")

(export
  (struct-out worklist-dred-telemetry)
  ColumnarWorklistDredEngine.
  worklist-dred-compute-revision      worklist-dred-compute-revision$clos-generic
  worklist-dred-compute-standalone    worklist-dred-compute-standalone$clos-generic
  epistemic-worklist-dred-compute
  epistemic-worklist-dred-compute-standalone
  epistemic-worklist-dred-causal-parents-and-shadows)

;; Exact linear-complexity execution telemetry (`Theorem WG-1d`).
(defstruct worklist-dred-telemetry
  ((vertex-count         : :fixnum)
   (edge-count           : :fixnum)
   (visible-vertices     : :fixnum)
   (vertices-popped      : :fixnum)
   (csr-edges-relaxed    : :fixnum)
   (cold-reads-touched   : :fixnum)
   (cold-bytes-touched   : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Pure Numeric Relation-Code & Authority-Dominance Predicates
;; ============================================================================

(def (%rel-code-defeat? (rc : :fixnum)) => :boolean
  (and (fx>= rc 1) (fx<= rc 5)))

(def (%rel-code-dep? (rc : :fixnum)) => :boolean
  (or (fx= rc 7) (fx= rc 8)))

(def (%rel-code-mit? (rc : :fixnum)) => :boolean
  (fx= rc 6))

;; Exact numeric mirror of `epistemic-memory-belief-revision.ss` `%eval-direct-defeat`
;; operating strictly on Hot Structural columns (`auth-col` + `flags-col`).
(def (%flat-eval-direct-defeat
       (rc : :fixnum) (c-auth : :fixnum) (t-auth : :fixnum) (c-wit? : :boolean))
  (case rc
    ((1) ;; resolves
     (cond
       ((fx< c-auth t-auth)
        (values #f 'low-authority-defeat-blocked))
       ((not (or c-wit? (fx>= c-auth 2)))
        (values #f 'unwitnessed-upstream-fix-blocked))
       (else
        (values #t 'upstream-fix-resolved))))
    ((2) ;; rectifies
     (if (fx< c-auth t-auth)
       (values #f 'low-authority-defeat-blocked)
       (values #t 'rectified-by-evidence-or-user)))
    ((3) ;; invalidates
     (if (fx< c-auth t-auth)
       (values #f 'low-authority-defeat-blocked)
       (values #t 'invalidated-by-counter-evidence)))
    ((4) ;; supersedes
     (if (fx< c-auth t-auth)
       (values #f 'low-authority-defeat-blocked)
       (values #t 'superseded-by-newer-memory)))
    ((5) ;; contradicts
     (if (fx> c-auth t-auth)
       (values #t 'overridden-by-higher-authority-contradiction)
       (values #f 'equal-or-lower-authority-contradiction-kept-for-tension)))
    (else
     (values #f 'non-defeat-relation))))

;; ============================================================================
;; 2. Flat Contiguous `u32vector` CSR/CSC Worklist LFP Kernel (`Theorems WG-1a..1e`)
;; ============================================================================

;; Core linear-time monotone worklist engine over contiguous typed vectors:
;;   - ZERO hash tables in the fixed-point loop,
;;   - ZERO string comparisons or linked lists,
;;   - ZERO cold-verbatim cell dereferences,
;;   - Exact multi-edge multiplicity accounting (`Theorem WG-1e`),
;;   - Every vertex popped at most once -> `csr-edges-relaxed <= |E|` (`Theorem WG-1d`).
(def (%run-u32-worklist-core
       (proj : micro-graphar-projection)
       (vis-mask : :u8vector)
       (present-mask : :u8vector)
       (def-mask : :u8vector)
       (edge-vis : :u8vector))
  (let* ((vidx      (micro-graphar-projection-vertex-index proj))
         (vcount    (micro-graphar-vertex-index-vertex-count vidx))
         (csr-off   (micro-graphar-projection-csr-offsets proj))
         (csr-dst   (micro-graphar-projection-csr-dst proj))
         (csr-rel   (micro-graphar-projection-csr-rel-code proj))
         (csr-eidx  (micro-graphar-projection-csr-edge-idx proj))
         (csc-off   (micro-graphar-projection-csc-offsets proj))
         (csc-src   (micro-graphar-projection-csc-src proj))
         (csc-rel   (micro-graphar-projection-csc-rel-code proj))
         (csc-eidx  (micro-graphar-projection-csc-edge-idx proj))
         (dep-rem   (make-u32vector vcount 0))
         (has-mit   (make-u8vector vcount 0))
         (mit-sat   (make-u8vector vcount 0))
         (gnd-mask  (make-u8vector vcount 0))
         (queue     (make-u32vector vcount 0))
         (q-head    0)
         (q-tail    0)
         (popped    0)
         (relaxed   0))
    ;; Pass A: Single linear CSC scan computing exact incoming support multiplicity (`WG-1e`).
    (do ((v 0 (fx+ v 1))) ((fx>= v vcount))
      (when (and (fx= (u8vector-ref vis-mask v) 1)
                 (fx= (u8vector-ref def-mask v) 0))
        (let ((lo (u32vector-ref csc-off v))
              (hi (u32vector-ref csc-off (fx+ v 1)))
              (dr 0)
              (hm 0))
          (do ((i lo (fx+ i 1))) ((fx>= i hi))
            (when (fx= (u8vector-ref edge-vis (u32vector-ref csc-eidx i)) 1)
              (let ((src (u32vector-ref csc-src i))
                    (rc  (u8vector-ref csc-rel i)))
                (when (and (not (fx= src v))
                           (fx= (u8vector-ref present-mask src) 1))
                  (cond
                    ((%rel-code-dep? rc) (set! dr (fx+ dr 1)))
                    ((%rel-code-mit? rc) (set! hm 1)))))))
          (u32vector-set! dep-rem v dr)
          (u8vector-set! has-mit v hm)
          (when (and (fx= dr 0) (fx= hm 0))
            (u8vector-set! gnd-mask v 1)
            (u32vector-set! queue q-tail v)
            (set! q-tail (fx+ q-tail 1))))))
    ;; Pass B: Flat `u32vector` worklist propagation over contiguous CSR slices (`WG-1a..1d`).
    (let lp ()
      (when (fx< q-head q-tail)
        (let* ((u  (u32vector-ref queue q-head))
               (lo (u32vector-ref csr-off u))
               (hi (u32vector-ref csr-off (fx+ u 1))))
          (set! q-head (fx+ q-head 1))
          (set! popped (fx+ popped 1))
          (do ((i lo (fx+ i 1))) ((fx>= i hi))
            (when (fx= (u8vector-ref edge-vis (u32vector-ref csr-eidx i)) 1)
              (let ((w  (u32vector-ref csr-dst i))
                    (rc (u8vector-ref csr-rel i)))
                (when (and (not (fx= w u))
                           (fx= (u8vector-ref vis-mask w) 1)
                           (fx= (u8vector-ref def-mask w) 0)
                           (fx= (u8vector-ref gnd-mask w) 0))
                  (cond
                    ((%rel-code-dep? rc)
                     (set! relaxed (fx+ relaxed 1))
                     (let ((rem (fx- (u32vector-ref dep-rem w) 1)))
                       (u32vector-set! dep-rem w rem)
                       (when (and (fx= rem 0)
                                  (or (fx= (u8vector-ref has-mit w) 0)
                                      (fx= (u8vector-ref mit-sat w) 1)))
                         (u8vector-set! gnd-mask w 1)
                         (u32vector-set! queue q-tail w)
                         (set! q-tail (fx+ q-tail 1)))))
                    ((%rel-code-mit? rc)
                     (set! relaxed (fx+ relaxed 1))
                     (when (fx= (u8vector-ref mit-sat w) 0)
                       (u8vector-set! mit-sat w 1)
                       (when (fx= (u32vector-ref dep-rem w) 0)
                         (u8vector-set! gnd-mask w 1)
                         (u32vector-set! queue q-tail w)
                         (set! q-tail (fx+ q-tail 1))))))))))
          (lp))))
    (values gnd-mask popped relaxed)))

;; Flat `u32vector` over-delete cone over CSR support edges (for `rederived-preserved-ids`
;; reporting parity with `epistemic-memory-belief-revision.ss`).
(def (%run-u32-overdelete-cone
       (proj : micro-graphar-projection)
       (seed-mask : :u8vector)
       (vis-mask : :u8vector)
       (edge-vis : :u8vector)) => :u8vector
  (let* ((vcount   (micro-graphar-vertex-index-vertex-count
                     (micro-graphar-projection-vertex-index proj)))
         (csr-off  (micro-graphar-projection-csr-offsets proj))
         (csr-dst  (micro-graphar-projection-csr-dst proj))
         (csr-rel  (micro-graphar-projection-csr-rel-code proj))
         (csr-eidx (micro-graphar-projection-csr-edge-idx proj))
         (over     (make-u8vector vcount 0))
         (queue    (make-u32vector vcount 0))
         (q-head   0)
         (q-tail   0))
    (do ((s 0 (fx+ s 1))) ((fx>= s vcount))
      (when (fx= (u8vector-ref seed-mask s) 1)
        (let ((lo (u32vector-ref csr-off s))
              (hi (u32vector-ref csr-off (fx+ s 1))))
          (do ((i lo (fx+ i 1))) ((fx>= i hi))
            (when (fx= (u8vector-ref edge-vis (u32vector-ref csr-eidx i)) 1)
              (let ((rc (u8vector-ref csr-rel i))
                    (w  (u32vector-ref csr-dst i)))
                (when (and (or (%rel-code-dep? rc) (%rel-code-mit? rc))
                           (not (fx= w s))
                           (fx= (u8vector-ref vis-mask w) 1)
                           (fx= (u8vector-ref over w) 0))
                  (u8vector-set! over w 1)
                  (u32vector-set! queue q-tail w)
                  (set! q-tail (fx+ q-tail 1)))))))))
    (let lp ()
      (when (fx< q-head q-tail)
        (let* ((u  (u32vector-ref queue q-head))
               (lo (u32vector-ref csr-off u))
               (hi (u32vector-ref csr-off (fx+ u 1))))
          (set! q-head (fx+ q-head 1))
          (do ((i lo (fx+ i 1))) ((fx>= i hi))
            (when (fx= (u8vector-ref edge-vis (u32vector-ref csr-eidx i)) 1)
              (let ((rc (u8vector-ref csr-rel i))
                    (w  (u32vector-ref csr-dst i)))
                (when (and (or (%rel-code-dep? rc) (%rel-code-mit? rc))
                           (not (fx= w u))
                           (fx= (u8vector-ref vis-mask w) 1)
                           (fx= (u8vector-ref over w) 0))
                  (u8vector-set! over w 1)
                  (u32vector-set! queue q-tail w)
                  (set! q-tail (fx+ q-tail 1))))))
          (lp))))
    over))

;; Shared assembly of `memory-revision-receipt` + `worklist-dred-telemetry`
;; from precomputed `vis-mask`, `present-mask`, `edge-vis`, and `external-defeats`.
(def (%assemble-worklist-dred-receipt
       (proj : micro-graphar-projection)
       (q-vt : :fixnum)
       (q-kt : :fixnum)
       (vis-mask : :u8vector)
       (present-mask : :u8vector)
       (edge-vis : :u8vector)
       (external-defeats : :list))
  (let-values (((cold-r0 cold-b0) (micro-graphar-cold-touch-telemetry proj)))
    (let* ((vidx      (micro-graphar-projection-vertex-index proj))
           (vcount    (micro-graphar-vertex-index-vertex-count vidx))
           (ecount    (micro-graphar-projection-edge-count proj))
           (ents      (micro-graphar-vertex-index-entities-vec vidx))
           (hot       (micro-graphar-projection-hot-cols proj))
           (auth-col  (micro-graphar-hot-columns-authority-col hot))
           (flg-col   (micro-graphar-hot-columns-flags-col hot))
           (csr-off   (micro-graphar-projection-csr-offsets proj))
           (csr-dst   (micro-graphar-projection-csr-dst proj))
           (csr-rel   (micro-graphar-projection-csr-rel-code proj))
           (csr-eidx  (micro-graphar-projection-csr-edge-idx proj))
           (def-mask  (make-u8vector vcount 0))
           (chal-mask (make-u8vector vcount 0))
           (reason-ht (make-hash-table))
           (rej-r     '())
           (rej-low   0)
           (rej-unwit 0)
           (vis-cnt   0))
      ;; Step 1: Evaluate direct defeats strictly over contiguous CSR + Hot columns.
      (do ((c 0 (fx+ c 1))) ((fx>= c vcount))
        (when (fx= (u8vector-ref vis-mask c) 1)
          (set! vis-cnt (fx+ vis-cnt 1))
          (let* ((c-auth (u8vector-ref auth-col c))
                 (c-wit? (not (fx= (bitwise-and (u32vector-ref flg-col c)
                                                +GRAPHAR-FLAG-WITNESSED+)
                                   0)))
                 (lo     (u32vector-ref csr-off c))
                 (hi     (u32vector-ref csr-off (fx+ c 1))))
            (do ((i lo (fx+ i 1))) ((fx>= i hi))
              (let ((rc (u8vector-ref csr-rel i)))
                (when (and (%rel-code-defeat? rc)
                           (fx= (u8vector-ref edge-vis (u32vector-ref csr-eidx i)) 1))
                  (let ((t (u32vector-ref csr-dst i)))
                    (when (and (not (fx= t c))
                               (fx= (u8vector-ref vis-mask t) 1))
                      (let-values (((ok? reason)
                                    (%flat-eval-direct-defeat
                                      rc c-auth (u8vector-ref auth-col t) c-wit?)))
                        (if ok?
                          (begin
                            (u8vector-set! chal-mask c 1)
                            (when (fx= (u8vector-ref def-mask t) 0)
                              (u8vector-set! def-mask t 1)
                              (hash-put! reason-ht (vector-ref ents t)
                                         (cons reason (vector-ref ents c)))))
                          (begin
                            (set! rej-r
                              (cons (list (vector-ref ents c)
                                          (vector-ref ents t)
                                          (micro-graphar-code->rel rc)
                                          reason)
                                    rej-r))
                            (when (eq? reason 'low-authority-defeat-blocked)
                              (set! rej-low (fx+ rej-low 1)))
                            (when (eq? reason 'unwitnessed-upstream-fix-blocked)
                              (set! rej-unwit (fx+ rej-unwit 1))))))))))))))
      ;; Step 2: Apply Law-12 graduated external rule defeats (`Theorem SE-3a`).
      (for-each
        (lambda (ext)
          (when (and (pair? ext) (string? (car ext)))
            (let* ((tid    (car ext))
                   (r-auth (if (and (pair? (cdr ext)) (fixnum? (cadr ext))) (cadr ext) 1))
                   (r-why  (if (and (pair? (cdr ext)) (pair? (cddr ext)) (symbol? (caddr ext)))
                             (caddr ext) 'homoiconic-rule-defeat))
                   (r-id   (if (and (pair? (cdr ext)) (pair? (cddr ext)) (pair? (cdddr ext))
                                    (string? (cadddr ext)))
                             (cadddr ext) "proto-rule"))
                   (tvid   (micro-graphar-entity->vid vidx tid)))
              (when (and (fixnum? tvid) (fx= (u8vector-ref vis-mask tvid) 1))
                (if (fx< r-auth (u8vector-ref auth-col tvid))
                  (begin
                    (set! rej-r (cons (list r-id tid 'homoiconic-rule 'low-authority-defeat-blocked) rej-r))
                    (set! rej-low (fx+ rej-low 1)))
                  (when (fx= (u8vector-ref def-mask tvid) 0)
                    (u8vector-set! def-mask tvid 1)
                    (hash-put! reason-ht tid (cons r-why r-id))))))))
        external-defeats)
      ;; Step 3: Execute linear-time worklist LFP & over-delete cone (`WG-1a..1e`).
      (let-values (((gnd-mask popped relaxed)
                    (%run-u32-worklist-core proj vis-mask present-mask def-mask edge-vis)))
        (let* ((over-mask (%run-u32-overdelete-cone proj def-mask vis-mask edge-vis))
               (direct-r  '())
               (trans-r   '())
               (reder-r   '())
               (gnd-r     '())
               (chal-r    '()))
          (do ((v 0 (fx+ v 1))) ((fx>= v vcount))
            (when (fx= (u8vector-ref chal-mask v) 1)
              (set! chal-r (cons (vector-ref ents v) chal-r)))
            (when (fx= (u8vector-ref vis-mask v) 1)
              (let ((eid (vector-ref ents v)))
                (cond
                  ((fx= (u8vector-ref def-mask v) 1)
                   (set! direct-r (cons eid direct-r)))
                  ((fx= (u8vector-ref gnd-mask v) 1)
                   (set! gnd-r (cons eid gnd-r))
                   (when (fx= (u8vector-ref over-mask v) 1)
                     (set! reder-r (cons eid reder-r))))
                  (else
                   (set! trans-r (cons eid trans-r))
                   (hash-put! reason-ht eid
                              (cons 'transitive-support-collapsed "dred-worklist-lfp")))))))
          (let-values (((cold-r1 cold-b1) (micro-graphar-cold-touch-telemetry proj)))
            (let* ((direct (reverse direct-r))
                   (trans  (reverse trans-r))
                   (rec    (make-memory-revision-receipt
                             q-vt q-kt vis-cnt
                             direct trans (reverse reder-r)
                             (append direct trans)
                             (reverse gnd-r)
                             (reverse chal-r)
                             (reverse rej-r)
                             rej-low rej-unwit 1 reason-ht))
                   (tel    (make-worklist-dred-telemetry
                             vcount ecount vis-cnt popped relaxed
                             (fx- cold-r1 cold-r0) (fx- cold-b1 cold-b0))))
              (values rec tel))))))))

;; ============================================================================
;; 3. Dual Public Modes: Live Index + Standalone Cold-Restart Micro-GraphAr
;; ============================================================================

;; Mode A: Live index + precompiled `micro-graphar-projection` (exact MVCC branch &
;; tenant parity with `epistemic-memory-compute-dred-revision`, `0` cold touches!).
(def (epistemic-worklist-dred-compute
       (proj : micro-graphar-projection)
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       external-defeats: (ext-defeats : :list := '()))
  (let* ((vidx         (micro-graphar-projection-vertex-index proj))
         (vcount       (micro-graphar-vertex-index-vertex-count vidx))
         (ents         (micro-graphar-vertex-index-entities-vec vidx))
         (g            (epistemic-org-graph-index-graph idx))
         (node-ht      (epistemic-org-graph-nodes-by-id g))
         (id->rk       (epistemic-org-graph-index-id->rank idx))
         (evec         (micro-graphar-projection-edges-vec proj))
         (ecount       (micro-graphar-projection-edge-count proj))
         (orig-edges   (list->vector (epistemic-org-graph-edges g)))
         (orig-ecount  (vector-length orig-edges))
         (vis-mask     (make-u8vector vcount 0))
         (present-mask (make-u8vector vcount 0))
         (edge-vis     (make-u8vector ecount 0))
         (q-vt         (epistemic-mvcc-query-ctx-query-vt ctx))
         (q-kt         (epistemic-mvcc-query-ctx-query-kt ctx)))
    (do ((v 0 (fx+ v 1))) ((fx>= v vcount))
      (let* ((eid (vector-ref ents v))
             (nd  (hash-ref node-ht eid #f)))
        (when (hash-key? id->rk eid)
          (u8vector-set! present-mask v 1))
        (when (and (epistemic-org-node? nd)
                   (epistemic-mvcc-node-visible? nd ctx))
          (u8vector-set! vis-mask v 1))))
    (do ((ei 0 (fx+ ei 1))) ((fx>= ei ecount))
      (if (fx< ei orig-ecount)
        (when (epistemic-mvcc-edge-visible? (vector-ref orig-edges ei) ctx)
          (u8vector-set! edge-vis ei 1))
        (let ((er (vector-ref evec ei)))
          (when (and (not (eq? (micro-graphar-edge-record-validity er) 'defeated))
                     (fx<= (micro-graphar-edge-record-vt-start er) q-vt)
                     (fx< q-vt (micro-graphar-edge-record-vt-end er))
                     (fx<= (micro-graphar-edge-record-kt er) q-kt))
            (u8vector-set! edge-vis ei 1)))))
    (%assemble-worklist-dred-receipt
      proj q-vt q-kt vis-mask present-mask edge-vis ext-defeats)))

;; Mode B: Standalone Cold-Restart Micro-GraphAr (ZERO `epistemic-org-graph-index`,
;; ZERO cold-verbatim chunk decoding — operates strictly on Hot columns + CSR/CSC!).
(def (epistemic-worklist-dred-compute-standalone
       (proj : micro-graphar-projection)
       (query-vt : :fixnum)
       (query-kt : :fixnum)
       defeated-closure-ids: (def-closure : :list := '())
       external-defeats: (ext-defeats : :list := '()))
  (let* ((vidx         (micro-graphar-projection-vertex-index proj))
         (vcount       (micro-graphar-vertex-index-vertex-count vidx))
         (hot          (micro-graphar-projection-hot-cols proj))
         (vts-col      (micro-graphar-hot-columns-vt-start-col hot))
         (vte-col      (micro-graphar-hot-columns-vt-end-col hot))
         (kt-col       (micro-graphar-hot-columns-kt-col hot))
         (flg-col      (micro-graphar-hot-columns-flags-col hot))
         (evec         (micro-graphar-projection-edges-vec proj))
         (ecount       (micro-graphar-projection-edge-count proj))
         (vis-mask     (make-u8vector vcount 0))
         (present-mask (make-u8vector vcount 1))
         (edge-vis     (make-u8vector ecount 0))
         (ext-from-dc
           (map (lambda (eid) (list eid 255 'monotonic-defeat-closure "defeat-closure"))
                def-closure)))
    (do ((v 0 (fx+ v 1))) ((fx>= v vcount))
      (let ((flgs (u32vector-ref flg-col v)))
        (when (and (not (fx= (bitwise-and flgs +GRAPHAR-FLAG-COMMITTED+) 0))
                   (fx= (bitwise-and flgs +GRAPHAR-FLAG-DEFEATED+) 0)
                   (fx<= (s64vector-ref vts-col v) query-vt)
                   (fx< query-vt (s64vector-ref vte-col v))
                   (fx<= (s64vector-ref kt-col v) query-kt))
          (u8vector-set! vis-mask v 1))))
    (do ((ei 0 (fx+ ei 1))) ((fx>= ei ecount))
      (let ((er (vector-ref evec ei)))
        (when (and (not (eq? (micro-graphar-edge-record-validity er) 'defeated))
                   (fx<= (micro-graphar-edge-record-vt-start er) query-vt)
                   (fx< query-vt (micro-graphar-edge-record-vt-end er))
                   (fx<= (micro-graphar-edge-record-kt er) query-kt))
          (u8vector-set! edge-vis ei 1))))
    (%assemble-worklist-dred-receipt
      proj query-vt query-kt vis-mask present-mask edge-vis
      (append ext-from-dc ext-defeats))))

;; Flat CSC/CSR causal-parent & shadow discovery for `CausalCut` (`O(deg)`, `0` cold reads!).
(def (epistemic-worklist-dred-causal-parents-and-shadows
       (proj : micro-graphar-projection)
       (uid : :string)
       (query-vt : :fixnum)
       (query-kt : :fixnum)
       allowed-rels: (allowed-rels : :list := +MEMORY-ALL-LATERAL-RELS+))
  (let* ((vidx (micro-graphar-projection-vertex-index proj))
         (u    (micro-graphar-entity->vid vidx uid)))
    (if (not (fixnum? u))
      (values '() '() '())
      (let* ((ents     (micro-graphar-vertex-index-entities-vec vidx))
             (hot      (micro-graphar-projection-hot-cols proj))
             (auth-col (micro-graphar-hot-columns-authority-col hot))
             (vts-col  (micro-graphar-hot-columns-vt-start-col hot))
             (vte-col  (micro-graphar-hot-columns-vt-end-col hot))
             (kt-col   (micro-graphar-hot-columns-kt-col hot))
             (flg-col  (micro-graphar-hot-columns-flags-col hot))
             (evec     (micro-graphar-projection-edges-vec proj))
             (csc-off  (micro-graphar-projection-csc-offsets proj))
             (csc-src  (micro-graphar-projection-csc-src proj))
             (csc-rel  (micro-graphar-projection-csc-rel-code proj))
             (csc-eidx (micro-graphar-projection-csc-edge-idx proj))
             (csr-off  (micro-graphar-projection-csr-offsets proj))
             (csr-dst  (micro-graphar-projection-csr-dst proj))
             (csr-rel  (micro-graphar-projection-csr-rel-code proj))
             (csr-eidx (micro-graphar-projection-csr-edge-idx proj))
             (u-auth   (u8vector-ref auth-col u))
             (pseen    (make-hash-table))
             (parents  '())
             (shadows  '())
             (pairs    '()))
        (def (vid-vis? v)
          (let ((flgs (u32vector-ref flg-col v)))
            (and (not (fx= (bitwise-and flgs +GRAPHAR-FLAG-COMMITTED+) 0))
                 (fx= (bitwise-and flgs +GRAPHAR-FLAG-DEFEATED+) 0)
                 (fx<= (s64vector-ref vts-col v) query-vt)
                 (fx< query-vt (s64vector-ref vte-col v))
                 (fx<= (s64vector-ref kt-col v) query-kt))))
        (def (edge-vis? ei)
          (let ((er (vector-ref evec ei)))
            (and (not (eq? (micro-graphar-edge-record-validity er) 'defeated))
                 (fx<= (micro-graphar-edge-record-vt-start er) query-vt)
                 (fx< query-vt (micro-graphar-edge-record-vt-end er))
                 (fx<= (micro-graphar-edge-record-kt er) query-kt))))
        ;; 1. Incoming CSC non-defeat causal premises `p -> u`
        (let ((lo (u32vector-ref csc-off u))
              (hi (u32vector-ref csc-off (fx+ u 1))))
          (do ((i lo (fx+ i 1))) ((fx>= i hi))
            (let* ((rc  (u8vector-ref csc-rel i))
                   (rel (micro-graphar-code->rel rc))
                   (p   (u32vector-ref csc-src i)))
              (when (and (not (fx= p u))
                         (not (%rel-code-defeat? rc))
                         (memq rel allowed-rels)
                         (edge-vis? (u32vector-ref csc-eidx i))
                         (vid-vis? p))
                (let ((pid (vector-ref ents p)))
                  (unless (hash-key? pseen pid)
                    (hash-put! pseen pid #t)
                    (set! parents (cons pid parents))
                    (set! pairs (cons (cons pid uid) pairs))))))))
        ;; 2. Outgoing CSR shadowing edges (`supersedes` / higher-authority `contradicts`)
        (let ((lo (u32vector-ref csr-off u))
              (hi (u32vector-ref csr-off (fx+ u 1))))
          (do ((i lo (fx+ i 1))) ((fx>= i hi))
            (let* ((rc (u8vector-ref csr-rel i))
                   (w  (u32vector-ref csr-dst i)))
              (when (and (not (fx= w u))
                         (edge-vis? (u32vector-ref csr-eidx i)))
                (cond
                  ((fx= rc 4) ;; supersedes
                   (set! shadows (cons (vector-ref ents w) shadows)))
                  ((and (fx= rc 5) (fx> u-auth (u8vector-ref auth-col w)))
                   (set! shadows (cons (vector-ref ents w) shadows))))))))
        (values (reverse parents) (reverse shadows) (reverse pairs))))))

;; ============================================================================
;; 4. CLOS-MOP Protocol Prototype (`ColumnarWorklistDredEngine.`)
;; ============================================================================

(.def ColumnarWorklistDredEngine.
  feature-name:                'law14-columnar-worklist-dred-engine
  implementation-name:         'contiguous-u32-csr-csc-linear-worklist-dred
  exact-lfp-equivalence?:      #t
  linear-edge-relaxation?:     #t
  zero-cold-verbatim-touches?: #t
  compute-live:                epistemic-worklist-dred-compute
  compute-standalone:          epistemic-worklist-dred-compute-standalone
  causal-parents-and-shadows:  epistemic-worklist-dred-causal-parents-and-shadows)

(.defgeneric worklist-dred-compute-revision (engine proj idx ctx external-defeats))
(.defgeneric worklist-dred-compute-standalone (engine proj query-vt query-kt def-closure ext-defeats))

(without-observation
  (lambda ()
    (.defmethod (worklist-dred-compute-revision
                  (engine (prototype ColumnarWorklistDredEngine.))
                  proj idx ctx external-defeats)
      (epistemic-worklist-dred-compute proj idx ctx external-defeats: external-defeats))

    (.defmethod (worklist-dred-compute-standalone
                  (engine (prototype ColumnarWorklistDredEngine.))
                  proj query-vt query-kt def-closure ext-defeats)
      (epistemic-worklist-dred-compute-standalone
        proj query-vt query-kt
        defeated-closure-ids: def-closure
        external-defeats: ext-defeats))))
