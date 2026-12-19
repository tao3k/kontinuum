;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-symbiotic
;;;
;;; Constitutional Law 9B — Symbiotic `Machine Calibration x LLM Enrichment` Engine:
;;;   Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;   `GLOBAL_SCC = 0`, ZERO `eval`, ZERO regex, ZERO `with-catch`, ZERO hardcoded domains).
;;;
;;; Formal Proofs: `FoldedTreeIndexGqlSymbiosisAndUncompressedKvSafety.lean`
;;;   (Theorems `SYM-2a/2b/2c`, `[RED-NEG-FI-2]`) + `IcsFoldedTreeIndexSymbioticKvSpec.lean`.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss"
        "epistemic-graph-query-engine.ss"
        "epistemic-gql-org-translator.ss")

(export
  (import: "epistemic-gql-org-translator.ss")
  (struct-out llm-enrichment-proposal)
  (struct-out symbiotic-query-calibration-receipt)
  (struct-out symbiotic-enrichment-calibration-receipt)
  SymbioticMachineCalibrator.
  calibrate-query-proposal        calibrate-query-proposal$clos-generic
  calibrate-enrichment-proposal   calibrate-enrichment-proposal$clos-generic
  symbiotic-parse-llm-enrichment-lines
  symbiotic-machine-calibrate-query
  symbiotic-machine-calibrate-enrichments)

(defstruct llm-enrichment-proposal
  ((kind          : :symbol)
   (src-id        : :string)
   (dst-id-opt    : :t)       ;; string for 'add-lateral-edge, `#f` otherwise
   (rel-or-key    : :t)       ;; symbol for edge/fact-subj, string for tag/prop
   (val-opt       : :t)       ;; `#f` or string/pair `(pred . val)`
   (proposed-auth : :fixnum)  ;; defaults to `0` (`nl-lifter-hypothesis`)
   (provenance    : :string))
  transparent: #t
  final: #t)

(defstruct symbiotic-query-calibration-receipt
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (origin-language    : :symbol)  ;; 'iso-gql | 'org-sexpr
   (repaired-syntax?   : :boolean)
   (repair-notes       : :list)
   (pruned-ghost-ids   : :list)
   (canonical-sexpr    : :t)
   (canonical-gql-ast  : :t)
   (canonical-gql-text : :string)
   (matched-ids        : :list)
   (prune-stats-opt    : :t))
  transparent: #t
  final: #t)

(defstruct symbiotic-enrichment-calibration-receipt
  ((admitted-count         : :fixnum)
   (rejected-count         : :fixnum)
   (admitted-proposals     : :list)
   (rejected-with-reasons  : :list)   ;; list of `(proposal . reason-sym)`
   (active-branch          : :fixnum)
   (committed-writeback-ok? : :boolean)
   (ephemeral-quarantined? : :boolean))
  transparent: #t
  final: #t)


;; ============================================================================
;; 5. Symbiotic Machine Calibration x LLM Enrichment (`Theorems SYM-2a/2b/2c`)
;; ============================================================================

(.def SymbioticMachineCalibrator.
  feature-name:        'law9b-symbiotic-machine-calibrator-and-llm-enrichment-gate
  implementation-name: 'poo-mop-ast-repair-mvcc-scc-authority-calibrator
  zero-eval?:          #t
  zero-hardcoding?:    #t)

(.defgeneric calibrate-query-proposal (calibrator raw-proposal idx ctx))
(.defgeneric calibrate-enrichment-proposal (calibrator proposal idx ctx))

;; Auto-repair unbalanced `(` / `)` / `[` / `]` / quotes in raw LLM query proposals!
(def (%balance-delimiters (raw : :string))
  (let* ((s (string-trim raw)) (n (string-length s))
         (in-sq? #f) (in-dq? #f) (par 0) (brk 0) (notes '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          (in-sq? (when (char=? c #\') (set! in-sq? #f)))
          (in-dq? (when (char=? c #\") (set! in-dq? #f)))
          ((char=? c #\') (set! in-sq? #t))
          ((char=? c #\") (set! in-dq? #t))
          ((char=? c #\() (set! par (fx+ par 1)))
          ((char=? c #\)) (set! par (fx- par 1)))
          ((char=? c #\[) (set! brk (fx+ brk 1)))
          ((char=? c #\]) (set! brk (fx- brk 1))))))
    (let ((os (open-output-string)))
      (display s os)
      (when in-sq? (write-char #\' os) (set! notes (cons 'closed-unterminated-single-quote notes)))
      (when in-dq? (write-char #\" os) (set! notes (cons 'closed-unterminated-double-quote notes)))
      (when (fx> brk 0)
        (do ((k 0 (fx+ k 1))) ((fx>= k brk)) (write-char #\] os))
        (set! notes (cons 'closed-missing-brackets notes)))
      (when (fx> par 0)
        (do ((k 0 (fx+ k 1))) ((fx>= k par)) (write-char #\) os))
        (set! notes (cons 'closed-missing-parens notes)))
      (values (get-output-string os) (reverse notes)))))

;; Validate & prune hallucinated node/subtree IDs from an S-Expr against live `OrgGraphSearchIndex.`.
(def (%prune-ghost-ids (expr : :t) (idx : epistemic-org-graph-index))
  (using (ix idx :- epistemic-org-graph-index)
    (let ((ghosts '()))
      (def (walk e)
        (if (not (pair? e))
          e
          (let ((h (car e)) (a (cdr e)))
            (case h
              ((id)
               (if (and (pair? a) (string? (car a)) (not (hash-key? ix.id->rank (car a))))
                 (begin (set! ghosts (cons (car a) ghosts)) '(none))
                 e))
              ((id-in)
               (if (and (pair? a) (list? (car a)))
                 (let ((ok '()))
                   (for-each (lambda (s)
                               (if (and (string? s) (hash-key? ix.id->rank s))
                                 (set! ok (cons s ok))
                                 (when (string? s) (set! ghosts (cons s ghosts)))))
                             (car a))
                   (if (null? ok) '(none) (list 'id-in (reverse ok))))
                 '(none)))
              ((subtree)
               (if (and (pair? a) (string? (car a)) (not (hash-key? ix.by-subtree (car a))))
                 (begin (set! ghosts (cons (car a) ghosts)) '(none))
                 e))
              ((and or) (cons h (map walk a)))
              ((not)    (list 'not (walk (car a))))
              ((lateral-reach lateral-outgoing lateral-incoming)
               (if (fx>= (length a) 3)
                 (list h (walk (car a)) (map (lambda (r) (if (string? r) (gql-name->rel r) r)) (cadr a)) (caddr a))
                 '(none)))
              ((lateral-path)
               (if (fx>= (length a) 4)
                 (list h (walk (car a)) (walk (cadr a))
                       (map (lambda (r) (if (string? r) (gql-name->rel r) r)) (caddr a)) (cadddr a))
                 '(none)))
              (else e)))))
      (let ((cleaned (walk expr)))
        (values cleaned (reverse ghosts))))))

;; Pure deterministic S-Expr datum parser (ZERO `eval`, ZERO `read`, ZERO `with-catch`!):
;; safely parses `(op arg ...)` lists, strings, booleans `#t/#f`, fixnums, and symbols.
(def (%parse-sexpr-datum (txt : :string))
  (let ((n (string-length txt)) (pos 0))
    (def (skip-ws!)
      (let lp ()
        (when (fx< pos n)
          (let ((c (string-ref txt pos)))
            (cond
              ((char-whitespace? c) (set! pos (fx+ pos 1)) (lp))
              ((char=? c #\;)
               (let slp () (when (and (fx< pos n) (not (char=? (string-ref txt pos) #\newline)))
                             (set! pos (fx+ pos 1)) (slp)))
               (lp)))))))
    (def (parse-val)
      (skip-ws!)
      (if (fx>= pos n)
        (values #f #f)
        (let ((c (string-ref txt pos)))
          (cond
            ((char=? c #\()
             (set! pos (fx+ pos 1))
             (let lp ((acc '()))
               (skip-ws!)
               (cond
                 ((fx>= pos n) (values #t (reverse acc)))
                 ((char=? (string-ref txt pos) #\))
                  (set! pos (fx+ pos 1)) (values #t (reverse acc)))
                 (else
                  (let-values (((ok? v) (parse-val)))
                    (if ok? (lp (cons v acc)) (values #f #f)))))))
            ((char=? c #\)) (values #f #f))
            ((or (char=? c #\") (char=? c #\'))
             (let ((q c) (os (open-output-string)))
               (set! pos (fx+ pos 1))
               (let lp ()
                 (cond
                   ((fx>= pos n) (values #t (get-output-string os)))
                   ((and (char=? (string-ref txt pos) #\\) (fx< (fx+ pos 1) n))
                    (write-char (string-ref txt (fx+ pos 1)) os)
                    (set! pos (fx+ pos 2)) (lp))
                   ((char=? (string-ref txt pos) q)
                    (set! pos (fx+ pos 1)) (values #t (get-output-string os)))
                   (else (write-char (string-ref txt pos) os) (set! pos (fx+ pos 1)) (lp))))))
            (else
             (let ((start pos))
               (let lp ()
                 (when (and (fx< pos n)
                            (let ((ch (string-ref txt pos)))
                              (not (or (char-whitespace? ch) (char=? ch #\() (char=? ch #\)) (char=? ch #\;)))))
                   (set! pos (fx+ pos 1)) (lp)))
               (let ((tok (substring txt start pos)))
                 (cond
                   ((string=? tok "#t") (values #t #t))
                   ((string=? tok "#f") (values #t #f))
                   ((string->number tok) => (lambda (num) (values #t (if (fixnum? num) num tok))))
                   (else (values #t (string->symbol tok)))))))))))
    (let-values (((ok? val) (parse-val)))
      (and ok? val))))

(without-observation
  (lambda ()
    (.defmethod (calibrate-query-proposal (cal (prototype SymbioticMachineCalibrator.)) raw-proposal idx ctx)
      (let* ((is-str? (string? raw-proposal))
             (cleaned (if is-str? (gql-strip-code-fences raw-proposal) "")))
        (let-values (((repaired rnotes)
                      (if is-str? (%balance-delimiters cleaned) (values "" '()))))
          (let* ((origin
                  (cond
                    ((iso-gql-query-ast? raw-proposal) 'iso-gql)
                    ((and is-str? (gql-str-prefix-ci? repaired "MATCH")) 'iso-gql)
                    (else 'org-sexpr)))
                 (parsed-sexpr
                  (cond
                    ((iso-gql-query-ast? raw-proposal) (iso-gql-ast->sexpr raw-proposal))
                    ((eq? origin 'iso-gql) (gql-source->sexpr repaired))
                    (is-str? (%parse-sexpr-datum repaired))
                    ((pair? raw-proposal) raw-proposal)
                    (else #f))))
            (if (not (pair? parsed-sexpr))
              (make-symbiotic-query-calibration-receipt
                #f 'malformed-llm-query-rejected origin (pair? rnotes) rnotes '()
                '(none) #f "" '() #f)
              (let-values (((cal-sexpr ghosts) (%prune-ghost-ids parsed-sexpr idx)))
                (let* ((gql-ast (sexpr->iso-gql-ast cal-sexpr))
                       (gql-txt (iso-gql-ast->gql-source gql-ast)))
                  (let-values (((mids pstats) (epistemic-index-sexpr-select-with-stats idx cal-sexpr ctx)))
                    (make-symbiotic-query-calibration-receipt
                      #t 'symbiotic-query-calibrated origin
                      (or (pair? rnotes) (pair? ghosts))
                      (if (pair? ghosts) (append rnotes (list 'pruned-hallucinated-ids)) rnotes)
                      ghosts cal-sexpr gql-ast gql-txt mids pstats)))))))))))

(def (%causal-rel? (r : :symbol)) => :boolean
  (and (memq r '(causes supports mitigates depends-on after babel-var babel-noweb babel-call)) #t))

(without-observation
  (lambda ()
    (.defmethod (calibrate-enrichment-proposal (cal (prototype SymbioticMachineCalibrator.)) proposal idx ctx)
      (using ((p proposal :- llm-enrichment-proposal)
              (ix idx :- epistemic-org-graph-index)
              (c ctx :- epistemic-mvcc-query-ctx))
        (let* ((nht (epistemic-org-graph-nodes-by-id ix.graph))
               (src (hash-ref nht p.src-id #f)))
          (cond
            ((not src) (values #f 'dangling-endpoint))
            ((not (epistemic-mvcc-node-visible? src c)) (values #f 'retracted-or-invisible-endpoint))
            ((eq? p.kind 'add-lateral-edge)
             (let ((dst (and (string? p.dst-id-opt) (hash-ref nht p.dst-id-opt #f)))
                   (rel (if (symbol? p.rel-or-key) p.rel-or-key (gql-name->rel (object->string p.rel-or-key)))))
               (cond
                 ((not dst) (values #f 'dangling-endpoint))
                 ((not (epistemic-mvcc-node-visible? dst c)) (values #f 'retracted-or-invisible-endpoint))
                 ((string=? p.src-id (:- p.dst-id-opt :string)) (values #f 'scc-causal-cycle-rejected))
                 ((and (%causal-rel? rel)
                       (epistemic-index-has-causal-path? ix (:- p.dst-id-opt :string) p.src-id))
                  (values #f 'scc-causal-cycle-rejected))
                 (else (values #t 'enrichment-edge-admitted)))))
            ((eq? p.kind 'add-tag)
             (if (and (string? p.rel-or-key) (fx> (string-length (string-trim p.rel-or-key)) 0))
               (values #t 'enrichment-tag-admitted)
               (values #f 'empty-tag-rejected)))
            ((eq? p.kind 'add-prop)
             ;; Authority Dominance (`Theorem SYM-2b`): LLM proposal (`proposed-auth = 0`)
             ;; NEVER overwrites a property on a higher-authority (`>= 1`) node!
             (let ((k (if (string? p.rel-or-key) (string-trim p.rel-or-key) ""))
                   (v (if (string? p.val-opt) (string-trim p.val-opt) "")))
               (cond
                 ((or (fx= (string-length k) 0) (fx= (string-length v) 0))
                  (values #f 'empty-prop-rejected))
                 ((not (epistemic-mvcc-authority-admits-override?
                         (epistemic-org-node-authority src) p.proposed-auth))
                  (values #f 'authority-dominance-rejected))
                 (else (values #t 'enrichment-prop-admitted)))))
            ((eq? p.kind 'add-fact)
             (if (not (epistemic-mvcc-authority-admits-override?
                        (epistemic-org-node-authority src) p.proposed-auth))
               (values #f 'authority-dominance-rejected)
               (values #t 'enrichment-fact-admitted)))
            (else (values #f 'unknown-enrichment-kind))))))))

(def (symbiotic-machine-calibrate-query
       raw-proposal
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       calibrator: (calibrator SymbioticMachineCalibrator.)) => symbiotic-query-calibration-receipt
  (calibrate-query-proposal calibrator raw-proposal idx ctx))

;; Pure deterministic parser for structured LLM enrichment lines:
;;   `ENRICH EDGE <src-id> -> <dst-id> <REL>`
;;   `ENRICH TAG <node-id> <tag>`
;;   `ENRICH PROP <node-id> <key> = <val>`
(def (symbiotic-parse-llm-enrichment-lines (text : :string) provenance: (prov : :string := "llm-enriched")) => :list
  (let ((out '()))
    (for-each
      (lambda (raw-line)
        (let* ((ln (string-trim raw-line))
               (toks (filter (lambda (s) (fx> (string-length s) 0)) (string-split ln #\space))))
          (when (and (fx>= (length toks) 4) (string-ci=? (car toks) "ENRICH"))
            (let ((kind (string-upcase (cadr toks))))
              (cond
                ((and (string=? kind "EDGE") (fx>= (length toks) 6) (string=? (list-ref toks 3) "->"))
                 (set! out (cons (make-llm-enrichment-proposal
                                   'add-lateral-edge (list-ref toks 2) (list-ref toks 4)
                                   (gql-name->rel (list-ref toks 5)) #f 0 prov)
                                 out)))
                ((and (string=? kind "TAG") (fx>= (length toks) 4))
                 (set! out (cons (make-llm-enrichment-proposal
                                   'add-tag (list-ref toks 2) #f (list-ref toks 3) #f 0 prov)
                                 out)))
                ((and (string=? kind "PROP") (fx>= (length toks) 6) (string=? (list-ref toks 4) "="))
                 (set! out (cons (make-llm-enrichment-proposal
                                   'add-prop (list-ref toks 2) #f (list-ref toks 3)
                                   (string-join (list-tail toks 5) " ") 0 prov)
                                 out))))))))
      (string-split text #\newline))
    (reverse out)))

(def (%clone-node-with-enrichment (nd : epistemic-org-node) (p : llm-enrichment-proposal)) => epistemic-org-node
  (using ((n nd :- epistemic-org-node) (pr p :- llm-enrichment-proposal))
    (make-epistemic-org-node
      n.id n.parent-id n.subtree-id n.level n.stratum n.title
      (if (eq? pr.kind 'add-tag)
        (if (member pr.rel-or-key n.tags) n.tags (append n.tags (list pr.rel-or-key)))
        n.tags)
      (if (eq? pr.kind 'add-prop)
        (append n.props-alist (list (cons pr.rel-or-key pr.val-opt)))
        n.props-alist)
      n.meta-alist n.babel-langs n.babel-names n.has-materialized-results?
      n.epistemic-mode n.branch-id n.valid-start n.valid-end n.tx-time n.authority
      n.tenant n.raw-bytes n.l2-bytes n.l1-bytes
      (if (and (eq? pr.kind 'add-fact) (pair? pr.val-opt))
        (append n.fact-bindings (list (list pr.rel-or-key (car pr.val-opt) (cdr pr.val-opt))))
        n.fact-bindings))))

;; Calibrate a batch of LLM enrichments against ALL 4 constitutional gates (`SYM-2a/2b/2c`),
;; returning `(values enriched-graph updated-index calibration-receipt)`.
(def (symbiotic-machine-calibrate-enrichments
       (proposals : :list)
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       calibrator: (calibrator SymbioticMachineCalibrator.))
  (let* ((act-b    (epistemic-mvcc-query-ctx-active-branch ctx))
         (whatif?  (fx> act-b 0))
         (wb-ok?   (epistemic-mvcc-committed-writeback-admitted?
                     (if whatif? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ +EPISTEMIC-MODE-COMMITTED+)
                     act-b))
         (cur-idx  idx)
         (admitted '())
         (rejected '()))
    (for-each
      (lambda (prop)
        (let-values (((ok? why) (calibrate-enrichment-proposal calibrator prop cur-idx ctx)))
          (if (not ok?)
            (set! rejected (cons (cons prop why) rejected))
            (using (pr prop :- llm-enrichment-proposal)
              (let* ((g   (epistemic-org-graph-index-graph cur-idx))
                     (nds (epistemic-org-graph-nodes g))
                     (eds (epistemic-org-graph-edges g))
                     (new-g
                      (if (eq? pr.kind 'add-lateral-edge)
                        (let ((ne (make-epistemic-lateral-edge
                                    pr.src-id (:- pr.dst-id-opt :string)
                                    (if (symbol? pr.rel-or-key) pr.rel-or-key (gql-name->rel (object->string pr.rel-or-key)))
                                    (if whatif? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ +EPISTEMIC-MODE-COMMITTED+)
                                    (if whatif? act-b 0)
                                    0 1000000000 (epistemic-mvcc-query-ctx-query-kt ctx))))
                          (make-epistemic-org-graph nds (append eds (list ne)) (epistemic-org-graph-nodes-by-id g)))
                        (let* ((new-nds (map (lambda (n)
                                               (if (string=? (epistemic-org-node-id n) pr.src-id)
                                                 (%clone-node-with-enrichment n pr) n))
                                             nds))
                               (new-ht  (let ((ht (make-hash-table)))
                                          (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) new-nds)
                                          ht)))
                          (make-epistemic-org-graph new-nds eds new-ht)))))
                (set! cur-idx (epistemic-build-org-graph-index new-g))
                (set! admitted (cons prop admitted)))))))
      proposals)
    (values (epistemic-org-graph-index-graph cur-idx)
            cur-idx
            (make-symbiotic-enrichment-calibration-receipt
              (length admitted) (length rejected)
              (reverse admitted) (reverse rejected)
              act-b wb-ok? whatif?))))
