;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/uncompressed-kv-precision-search
;;;
;;; Constitutional Law 9B — Uncompressed `EMUU-KV` Real-Time Precision Block
;;; Directory & `:gerbil-parser/graph-support/syntax` (`GraphSyntaxProgram.`)
;;; Bidirectional Adapter (`uncompressed-kv-precision-search.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `FoldedTreeIndexGqlSymbiosisAndUncompressedKvSafety.lean`
;;;     (Theorems `FI-1a..3c`, `SYM-1a..2c`, `[RED-NEG-FI-1..5]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsFoldedTreeIndexSymbioticKvSpec.lean` (6/6 PASS).
;;;
;;; Solves real-time precision retrieval over 100% UNCOMPRESSED `EMUU-KV`:
;;;   1. Maps every resident Org section to exact physical token & Super32 block
;;;      coordinates `[tok-start, tok-end)` / `[blk-lo, blk-hi)` (`kv-compression-loss = 0`).
;;;   2. Bridges upstream `:gerbil-parser/graph-support/syntax` (`GraphSyntaxProgram.`)
;;;      bidirectionally with Law 9B `iso-gql-query-ast` and `OrgElementsSexprSearcher.`.
;;;   3. Plans surgical in-place `CertifiedSuper32` `anchor_mask` retargeting with
;;;      ZERO base re-prefill (`Theorem FI-3a/3b`), while failing closed to `DRed`
;;;      slab re-assembly whenever any MVCC-excised/retracted section overlaps
;;;      physically resident KV (`Theorem FI-3c`, `[RED-NEG-FI-5]`).
;;;
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO `eval`, ZERO raw I/O.

(import (only-in :clan/poo/object .def .o .ref .slot? object?)
        (only-in :std/list/list filter)
        (only-in :gerbil-parser/graph-support/syntax
                 GraphSyntaxNode.
                 GraphSyntaxStep.
                 GraphSyntaxPath.
                 GraphSyntaxProperty.
                 GraphSyntaxLiteral.
                 GraphSyntaxEquals.
                 GraphSyntaxProjection.
                 GraphSyntaxProgram.
                 graph-syntax-program?)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic)

(export
  (import: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index)
  (import: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine)
  (import: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator)
  (import: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic)
  (struct-out ics-uncompressed-kv-section-entry)
  (struct-out ics-uncompressed-kv-directory)
  (struct-out ics-uncompressed-kv-search-plan)
  UncompressedEmmuKvDirectory.
  ics-graph-syntax-program->iso-gql-ast
  ics-iso-gql-ast->graph-syntax-program
  ics-build-uncompressed-kv-directory
  ics-plan-uncompressed-kv-precision-search)

;; ============================================================================
;; 1. Records & Physical Super32 Block Directory (`kv-compression-loss = 0`)
;; ============================================================================

(defstruct ics-uncompressed-kv-section-entry
  ((section-id     : :string)
   (subtree-id     : :string)
   (stratum        : :fixnum)
   (tok-start      : :fixnum)
   (tok-end        : :fixnum)
   (blk-lo         : :fixnum)   ;; `tok-start >> 5`
   (blk-hi         : :fixnum)   ;; exclusive `(tok-end + 31) >> 5`
   (raw-bytes      : :fixnum)
   (epistemic-mode : :symbol))
  transparent: #t
  final: #t)

(defstruct ics-uncompressed-kv-directory
  ((entries             : :list)
   (entry-by-id         : :t)       ;; hash-table `section-id -> entry`
   (resident-ids        : :list)
   (total-tokens        : :fixnum)
   (total-blocks        : :fixnum)
   (kv-compression-loss : :fixnum)) ;; ALWAYS `0`
  transparent: #t
  final: #t)

(defstruct ics-uncompressed-kv-search-plan
  ((admitted?            : :boolean)
   (mode                 : :symbol)  ;; 'in-place-surgical-retarget | 'dred-slab-reassembly-required | 'query-rejected
   (reason               : :symbol)
   (calibration-receipt  : :t)       ;; `symbiotic-query-calibration-receipt`
   (focal-ids            : :list)
   (lateral-witness-ids  : :list)
   (pinned-section-ids   : :list)
   (excised-in-kv-ids    : :list)    ;; non-empty triggers fail-closed `Theorem FI-3c`!
   (anchor-blocks        : :list)    ;; sorted Super32 block IDs for `anchor_mask`
   (folded-cold-blocks   : :list)    ;; resident blocks screenable/skippable on GPU via 1/16 envelopes
   (base-re-prefill-toks : :fixnum)  ;; `0` under `'in-place-surgical-retarget`
   (kv-compression-loss  : :fixnum)) ;; ALWAYS `0`
  transparent: #t
  final: #t)

(.def UncompressedEmmuKvDirectory.
  feature-name:          'law9b-uncompressed-emmu-kv-precision-search-directory
  implementation-name:   'poo-folded-tree-monoid-and-super32-surgical-retarget
  zero-kv-compression?:  #t
  zero-base-re-prefill?: #t)

;; ============================================================================
;; 2. Upstream `:gerbil-parser/graph-support/syntax` (`GraphSyntaxProgram.`) Bridge
;; ============================================================================

(def (%gsp-field->where (fld : :symbol) (val : :t))
  (case fld
    ((id propertyId identity) (list 'gql-eq 'id val))
    ((subtree)                (list 'gql-eq 'subtree val))
    ((tag tagsCsv)            (list 'gql-eq 'tag val))
    ((title)                  (list 'gql-contains 'title val))
    ((language babel_lang)    (list 'gql-eq 'babel_lang val))
    ((blockName babel_name)   (list 'gql-eq 'babel_name val))
    ((hasResults)             (list 'gql-eq 'babel_has_results val))
    (else                     (list 'gql-prop-eq (symbol->string fld)
                                    (if (string? val) val (object->string val))))))

;; Convert an upstream `:gerbil-parser/graph-support/syntax` `GraphSyntaxProgram.` POO object
;; into a Law 9B `iso-gql-query-ast` executable directly on `OrgGraphSearchIndex.`!
(def (ics-graph-syntax-program->iso-gql-ast prog) => iso-gql-query-ast
  (unless (graph-syntax-program? prog)
    (error "ics-graph-syntax-program->iso-gql-ast: expected GraphSyntaxProgram." prog))
  (let* ((mpath  (.ref prog 'match))
         (start  (.ref mpath 'start))
         (step   (.ref mpath 'next))
         (where  (.ref prog 'where))
         (sbind  (.ref start 'binding))
         (slabel (.ref start 'label))
         (w-ast  (if where
                   (let* ((l (.ref where 'left))
                          (r (.ref where 'right)))
                     (%gsp-field->where (.ref l 'property) (.ref r 'value)))
                   '(gql-true))))
    (if (not step)
      (make-iso-gql-query-ast sbind slabel #f w-ast '((n . id) (n . title)))
      ;; Count hop chain and collect edge relations
      (:- (let lp ((st step) (rels '()) (hops 0) (last-bind sbind) (last-lbl slabel))
            (if (not st)
              (make-iso-gql-query-ast
                last-bind last-lbl
                (make-iso-gql-hop-spec
                  'reach 'outgoing (reverse rels) (fxmax 1 hops)
                  (make-iso-gql-query-ast sbind slabel #f w-ast '((s . id)))
                  #f)
                '(gql-true)
                '((n . id) (n . title)))
              (let ((tgt (.ref st 'target)))
                (lp (.ref st 'next)
                    (cons (gql-name->rel (symbol->string (.ref st 'relation))) rels)
                    (fx+ hops 1)
                    (.ref tgt 'binding)
                    (.ref tgt 'label)))))
          iso-gql-query-ast))))

;; Project a single-hop or filter Law 9B `iso-gql-query-ast` back to an upstream
;; `:gerbil-parser/graph-support/syntax` `GraphSyntaxProgram.` POO object!
(def (ics-iso-gql-ast->graph-syntax-program (ast : iso-gql-query-ast))
  (using (a ast :- iso-gql-query-ast)
    (def (mk-lit v)
      (cond
        ((string? v)  (.o (:: @ GraphSyntaxLiteral.) literal-kind: 'string value: v))
        ((boolean? v) (.o (:: @ GraphSyntaxLiteral.) literal-kind: 'boolean value: v))
        ((fixnum? v)  (.o (:: @ GraphSyntaxLiteral.) literal-kind: 'integer value: v))
        (else         (.o (:: @ GraphSyntaxLiteral.) literal-kind: 'symbol value: (if (symbol? v) v 'any)))))
    (def (where->gsp-eq bind w)
      (and (pair? w)
           (case (car w)
             ((gql-eq)
              (.o (:: @ GraphSyntaxEquals.)
                  left:  (.o (:: @ GraphSyntaxProperty.) binding: bind property: (cadr w))
                  right: (mk-lit (caddr w))))
             ((gql-prop-eq)
              (.o (:: @ GraphSyntaxEquals.)
                  left:  (.o (:: @ GraphSyntaxProperty.) binding: bind property: (string->symbol (cadr w)))
                  right: (mk-lit (caddr w))))
             (else #f))))
    (let* ((proj (.o (:: @ GraphSyntaxProjection.)
                     expression: (.o (:: @ GraphSyntaxProperty.) binding: a.binding property: 'identity)
                     next: #f)))
      (if (iso-gql-hop-spec? a.hop-opt)
        (using (h a.hop-opt :- iso-gql-hop-spec)
          (let* ((rel  (if (pair? h.relations) (string->symbol (gql-rel->gql-name (car h.relations))) 'AFTER))
                 (sn   (.o (:: @ GraphSyntaxNode.) binding: 's label: a.label))
                 (tn   (.o (:: @ GraphSyntaxNode.) binding: a.binding label: a.label))
                 (step (.o (:: @ GraphSyntaxStep.) relation: rel target: tn next: #f))
                 (mp   (.o (:: @ GraphSyntaxPath.) start: sn next: step))
                 (sw   (and (iso-gql-query-ast? h.seed-ast)
                            (where->gsp-eq 's (iso-gql-query-ast-where-expr h.seed-ast)))))
            (.o (:: @ GraphSyntaxProgram.) match: mp where: sw project: proj)))
        (let* ((nd (.o (:: @ GraphSyntaxNode.) binding: a.binding label: a.label))
               (mp (.o (:: @ GraphSyntaxPath.) start: nd next: #f))
               (wq (where->gsp-eq a.binding a.where-expr)))
          (.o (:: @ GraphSyntaxProgram.) match: mp where: wq project: proj))))))

;; ============================================================================
;; 3. Physical Uncompressed `EMUU-KV` Block Directory & Surgical Planner
;; ============================================================================

;; Build exact physical Super32 block directory from mounted section token spans:
;; `span-records`: list of `(section-id subtree-id stratum tok-start tok-end raw-bytes mode)`.
(def (ics-build-uncompressed-kv-directory (span-records : :list)) => ics-uncompressed-kv-directory
  (let ((by-id (make-hash-table))
        (ents  '())
        (rids  '())
        (max-t 0))
    (for-each
      (lambda (rec)
        (let* ((sid   (:- (list-ref rec 0) :string))
               (sub   (:- (list-ref rec 1) :string))
               (strat (:- (list-ref rec 2) :fixnum))
               (ts    (:- (list-ref rec 3) :fixnum))
               (te    (:- (list-ref rec 4) :fixnum))
               (rby   (:- (list-ref rec 5) :fixnum))
               (md    (:- (list-ref rec 6) :symbol))
               (blo   (fxarithmetic-shift-right (fxmax 0 ts) 5))
               (bhi   (if (fx> te ts)
                        (fxmax (fx+ blo 1) (fxarithmetic-shift-right (fx+ te 31) 5))
                        blo))
               (ent   (make-ics-uncompressed-kv-section-entry sid sub strat ts te blo bhi rby md)))
          (hash-put! by-id sid ent)
          (set! ents (cons ent ents))
          (set! rids (cons sid rids))
          (when (fx> te max-t) (set! max-t te))))
      span-records)
    (let ((tot-b (if (fx> max-t 0) (fxarithmetic-shift-right (fx+ max-t 31) 5) 0)))
      (make-ics-uncompressed-kv-directory
        (reverse ents) by-id (reverse rids) max-t tot-b 0))))

(def (%collect-sorted-blocks (dir : ics-uncompressed-kv-directory) (section-ids : :list)) => :list
  (let ((ht (ics-uncompressed-kv-directory-entry-by-id dir))
        (seen (make-hash-table))
        (blks '()))
    (for-each
      (lambda (sid)
        (let ((ent (hash-ref ht sid #f)))
          (when ent
            (using (e ent :- ics-uncompressed-kv-section-entry)
              (do ((b e.blk-lo (fx+ b 1))) ((fx>= b e.blk-hi))
                (unless (hash-key? seen b)
                  (hash-put! seen b #t)
                  (set! blks (cons b blks))))))))
      section-ids)
    (index-sort-dedup-ranks blks)))

;; Plan real-time precision retrieval over 100% UNCOMPRESSED `EMUU-KV` (`Theorems FI-3a/3b/3c`):
;;   - Calibrates ANY query surface (`GraphSyntaxProgram.` / ISO GQL text / `iso-gql-query-ast` /
;;     Org-Elements S-Expr / raw LLM-proposed query),
;;   - Executes sub-linear folded-tree monoid search + CSR lateral expansion,
;;   - Checks fail-closed `Theorem FI-3c` (`excised ∩ residentKv == ∅`),
;;   - Maps ALL Stratum-0 Anchor + Stage-1 focal + lateral witnesses to exact physical
;;     `CertifiedSuper32` `anchor_mask` blocks (`0` KV compression loss, `0` base re-prefill!).
(def (ics-plan-uncompressed-kv-precision-search
       (idx : epistemic-org-graph-index)
       (dir : ics-uncompressed-kv-directory)
       (ctx : epistemic-mvcc-query-ctx)
       raw-query
       lateral-rels: (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops:     (max-hops : :fixnum := 2)
       calibrator:   (calibrator SymbioticMachineCalibrator.)) => ics-uncompressed-kv-search-plan
  (let* ((norm-q (if (graph-syntax-program? raw-query)
                   (ics-graph-syntax-program->iso-gql-ast raw-query)
                   raw-query))
         (crec   (symbiotic-machine-calibrate-query norm-q idx ctx calibrator: calibrator)))
    (if (not (symbiotic-query-calibration-receipt-admitted? crec))
      (make-ics-uncompressed-kv-search-plan
        #f 'query-rejected (symbiotic-query-calibration-receipt-reason crec)
        crec '() '() '() '() '() '() 0 0)
      (let* ((focal-ids (symbiotic-query-calibration-receipt-matched-ids crec))
             (focal-ht  (let ((ht (make-hash-table))) (for-each (lambda (id) (hash-put! ht id #t)) focal-ids) ht)))
        (let-values (((reached-all _crit)
                      (epistemic-index-lateral-reach-ids idx ctx focal-ids lateral-rels max-hops direction: 'both)))
          (let* ((lat-wits  (filter (lambda (id) (not (hash-key? focal-ht id))) reached-all))
                 (nht       (epistemic-org-graph-nodes-by-id (epistemic-org-graph-index-graph idx)))
                 ;; Fail-closed `Theorem FI-3c`: check if ANY resident KV section is now MVCC-excised!
                 (exc-in-kv
                  (filter (lambda (sid)
                            (let ((nd (hash-ref nht sid #f)))
                              (or (not nd) (not (epistemic-mvcc-node-visible? nd ctx)))))
                          (ics-uncompressed-kv-directory-resident-ids dir)))
                 (anc-secs  (filter (lambda (sid)
                                      (let ((ent (hash-ref (ics-uncompressed-kv-directory-entry-by-id dir) sid #f)))
                                        (and ent (fx= (ics-uncompressed-kv-section-entry-stratum ent) 0))))
                                    (ics-uncompressed-kv-directory-resident-ids dir)))
                 (pin-secs  (let ((seen (make-hash-table)) (acc '()))
                              (for-each (lambda (id)
                                          (unless (hash-key? seen id)
                                            (hash-put! seen id #t)
                                            (set! acc (cons id acc))))
                                        (append anc-secs focal-ids lat-wits))
                              (reverse acc)))
                 (anc-blks  (%collect-sorted-blocks dir pin-secs))
                 (anc-bht   (let ((ht (make-hash-table))) (for-each (lambda (b) (hash-put! ht b #t)) anc-blks) ht))
                 (cold-blks (let lp ((b 0) (acc '()))
                              (if (fx>= b (ics-uncompressed-kv-directory-total-blocks dir))
                                (reverse acc)
                                (lp (fx+ b 1) (if (hash-key? anc-bht b) acc (cons b acc)))))))
            (if (pair? exc-in-kv)
              (make-ics-uncompressed-kv-search-plan
                #f 'dred-slab-reassembly-required 'retracted-section-present-in-resident-kv
                crec focal-ids lat-wits pin-secs exc-in-kv anc-blks cold-blks
                (ics-uncompressed-kv-directory-total-tokens dir) 0)
              (make-ics-uncompressed-kv-search-plan
                #t 'in-place-surgical-retarget 'uncompressed-kv-surgical-retarget-admitted
                crec focal-ids lat-wits pin-secs '() anc-blks cold-blks 0 0))))))))
