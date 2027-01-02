;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal `:gerbil-parser` Grammar-Driven Structural AST Scope Projector.
;;; Delegates grammar quarantine and lossless byte-span AST parsing strictly to
;;; upstream `agentic-ai-lab` (`ast-grammar-parser.ss`):
;;;   - ZERO hardcoded UI/ARIA/domain syntax-kind lists in core Scheme,
;;;   - Strict plain-prose identity (`()` on unstructured prose/chat),
;;;   - Emits native `OrgTable` (`#+NAME: ast_inventory`) and universal
;;;     `:gerbil-ascent` closed-scope relations (`closed-scopes`, `scope-members`,
;;;     `active-members`, `next-siblings`).

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        "./org-fold-atomic-store.ss"
        (prefix-in "./memory-math-kernel.ss" math.)
        "./open-ontology-gql-contract.ss")

(export StructuralAstScopeProjector.
        ics-project-stream-to-closed-scope-facts
        ics-extract-structural-ast-inventory
        ics-render-structural-ast-inventory
        ics-extract-aria-ast-role-inventory
        ics-render-aria-ast-role-inventory)

(declare (block) (standard-bindings) (extended-bindings))

(.def StructuralAstScopeProjector.
  feature-name:                  'structural-ast-scope-projector
  lean-submodule:                'HierarchicalAstScopeClosureSafety
  gerbil-parser-grammar-driven?: #t
  indentation-container-scoped?: #t
  plain-prose-identity?:         #t
  zero-modality-hardcoding?:     #t
  zero-nl-phrase-hardcoding?:    #t
  zero-regex?:                   #t)

(def (%canonical-content-slice (lines : :list)) => :list
  (let scan ((xs lines))
    (match xs
      ([] lines)
      ([hd . tail]
       (if (string=? (string-trim hd) "FULL_L2_CONTENT:") tail (scan tail))))))

(def (%receipt-from-projection-rules (rules : :list)) => dynamic-grammar-quarantine-receipt
  (let* ((kinds (filter (lambda (s) (fx> (string-length s) 0))
                        (map (lambda (r) (if (ast-ontology-projection-rule? r)
                                           (string-trim (ast-ontology-projection-rule-syntax-kind r))
                                           ""))
                             rules)))
         (rhs   (string-join (map (lambda (k) (string-join ["\"" k "\""] "")) kinds) " | "))
         (g-org (string-join
                  ["#+BEGIN_SRC bnf :gerbil-parser-grammar dynamic-rules"
                   (string-join ["<node> ::= " (if (fx> (string-length rhs) 0) rhs "\"item\"")] "")
                   "#+END_SRC"
                   "#+BEGIN_SRC scheme :ast-ontology-projection"
                   (string-join
                     (map (lambda (r)
                            (string-join
                              ["(ast-projection-rule \"" (ast-ontology-projection-rule-syntax-kind r) "\" "
                               (symbol->string (ast-ontology-projection-rule-algebraic-role r))
                               " ordered-children: #t)"] ""))
                          (filter ast-ontology-projection-rule? rules))
                     "\n")
                   "#+END_SRC"]
                  "\n")))
    (quarantine-org-dynamic-grammar g-org)))

(def (%resolve-grammar-receipt (grec-opt : :t) (rules-opt : :t := #f)) => dynamic-grammar-quarantine-receipt
  (cond
    ((dynamic-grammar-quarantine-receipt? grec-opt) grec-opt)
    ((string? grec-opt) (ics-default-structural-grammar-receipt grec-opt))
    ((pair? rules-opt) (%receipt-from-projection-rules rules-opt))
    (else (ics-default-structural-grammar-receipt))))

(def (%node-state-tags (raw : :string)) => :string
  (def parts (string-split raw #\,))
  (def kept
    (filter (lambda (t)
              (or (org-fold-ci-contains? t "checked=")
                  (and (not (org-fold-ci-contains? t "false"))
                       (ormap (cut org-fold-ci-contains? t <>)
                              '("selected=" "disabled=" "value=" "current=" "active=")))))
            (map string-trim (if (pair? parts) (cdr parts) []))))
  (if (pair? kept) (string-join [" [" (string-join kept ",") "]"] "") ""))

(def (%container-header-entry? (it : :string)) => :boolean
  (def n (string-length it))
  (and (fx>= n 4)
       (char=? (string-ref it 0) #\[)
       (char=? (string-ref it (fx1- n)) #\])
       (let scan ((i 1))
         (cond ((fx>= i (fx1- n)) #f)
               ((char=? (string-ref it i) #\:) #t)
               (else (scan (fx1+ i)))))))

(def (%parse-lines-with-grammar (lines : :list) (stream-id : :string) (grec-opt : :t) (rules-opt : :t := #f))
  (def slice (%canonical-content-slice lines))
  (if (null? slice)
    #f
    (let* ((grec (with-catch (lambda (_e) #f) (lambda () (%resolve-grammar-receipt grec-opt rules-opt))))
           (txt  (string-join slice "\n")))
      (if (and grec (dynamic-grammar-quarantine-receipt-admitted? grec))
        (with-catch (lambda (_e) #f)
          (lambda () (parse-stream-to-ontology-ast grec stream-id txt)))
        #f))))

;;; Universal Grammar -> `:gerbil-ascent` Closed-Scope Relation Projection:
;;; Returns `(values closed-scopes scope-members active-members next-siblings projection)`.
(def (ics-project-stream-to-closed-scope-facts
       (lines : :list)
       stream-id:        (sid : :string := "stream")
       grammar-receipt:  (grec-opt : :t := #f)
       projection-rules: (rules-opt : :t := #f))
  (let ((proj (%parse-lines-with-grammar lines sid grec-opt rules-opt)))
    (if (not (ontology-ast-projection? proj))
      (values [] [] [] [] #f)
      (let-values (((cs sm am ns) (ontology-ast->closed-scope-facts proj scope-prefix: sid)))
        (values cs sm am ns proj)))))

(def (%algebraic-role-rank (role : :symbol)) => :fixnum
  (case role
    ((quote)       300)
    ((subsumes)    160)
    ((transitions) 140)
    ((contrasts)   140)
    ((assert)       80)
    (else           40)))

;;; Extracts a structured role inventory strictly from a quarantined `:gerbil-parser`
;;; grammar projection (`()` on plain unstructured prose).
(def (ics-extract-structural-ast-inventory
       (lines : :list)
       max-per-role:     (cap : :fixnum := 256)
       projection-rules: (rules-opt : :t := #f)
       grammar-receipt:  (grec-opt : :t := #f)) => :list
  (let ((proj (%parse-lines-with-grammar lines "ast_inv" grec-opt rules-opt)))
    (if (not (ontology-ast-projection? proj))
      []
      (let* ((nht    (ontology-ast-projection-node-by-id proj))
             (root-id (string-append (ontology-ast-projection-stream-id proj) "::root"))
             (bht    (make-hash-table))
             (rht    (make-hash-table))
             (aht    (make-hash-table))
             (order  []))
        (def (push-b! bkt role atomic? entry)
          (when (fx> (string-length entry) 0)
            (let ((cur (hash-ref bht bkt [])))
              (unless (hash-key? rht bkt)
                (hash-put! rht bkt role)
                (set! order (cons bkt order)))
              (when atomic? (hash-put! aht bkt #t))
              (when (and (fx< (length cur) cap) (not (member entry cur)))
                (hash-put! bht bkt (cons entry cur))))))
        (for-each
          (lambda (nd)
            (using (n nd :- ontology-ast-node)
              (let ((sk (string-downcase n.syntax-kind))
                    (lb (string-trim n.label)))
                (unless (or (string=? sk "streamroot")
                            (string=? sk "discourseline")
                            (string=? sk "codesignaturespec")
                            (string=? sk "verbatimblock"))
                  (let* ((stgs (%node-state-tags n.value))
                         (bkt  (string->symbol sk))
                         (has-ch? (pair? n.child-ids))
                         (top-envelope?
                          (and (string? n.parent-id) (string=? n.parent-id root-id) has-ch?
                               (ormap (lambda (cid)
                                        (let ((ch (hash-ref nht cid #f)))
                                          (and (ontology-ast-node? ch)
                                               (eq? (ontology-ast-node-algebraic-role ch) 'subsumes))))
                                      n.child-ids))))
                    (cond
                      ((and (eq? n.algebraic-role 'subsumes) (fx> (string-length lb) 0))
                       ;; Non-atomic leaf containers (no children) emit their clean label directly;
                       ;; atomic or non-leaf containers emit `[kind:label]` (skipping root envelopes)
                       ;; plus direct non-container leaf child kinds.
                       (if (and (not has-ch?) (not n.atomic-verbatim?))
                         (push-b! bkt n.algebraic-role n.atomic-verbatim?
                                  (org-fold-clip-str (string-join [lb stgs] "") 96))
                         (let ((hdr (org-fold-clip-str (string-join ["[" sk ":" lb stgs "]"] "") 84)))
                           (unless top-envelope?
                             (push-b! bkt n.algebraic-role n.atomic-verbatim? hdr))
                           (when (and has-ch? (not top-envelope?) (fx<= (length n.child-ids) 24))
                             (let ((child-kinds (make-hash-table)))
                               (for-each
                                 (lambda (cid)
                                   (alet (ch (hash-ref nht cid #f))
                                     (when (and (ontology-ast-node? ch)
                                                (not (eq? (ontology-ast-node-algebraic-role ch) 'subsumes))
                                                (not (string-ci=? (ontology-ast-node-syntax-kind ch) "DiscourseLine")))
                                       (let ((ck (string->symbol (string-downcase (ontology-ast-node-syntax-kind ch)))))
                                         (unless (or (eq? ck bkt) (hash-key? child-kinds ck))
                                           (hash-put! child-kinds ck #t)
                                           (push-b! ck (ontology-ast-node-algebraic-role ch)
                                                    (ontology-ast-node-atomic-verbatim? ch) hdr))))))
                                 n.child-ids))))))
                      ((fx> (string-length lb) 0)
                       (let* ((ecap  (if (eq? n.algebraic-role 'quote) 240 160))
                              (entry (org-fold-clip-str (string-join [lb stgs] "") ecap)))
                         (push-b! bkt n.algebraic-role n.atomic-verbatim? entry)))))))))
          (ontology-ast-projection-nodes proj))
        (filter pair?
          (map (lambda (k)
                 (let ((vs (reverse (hash-ref bht k []))))
                   (if (pair? vs) (cons k vs) [])))
               (c4-stable-sort (reverse order)
                 (lambda (a b)
                   (let ((ra (fx+ (%algebraic-role-rank (hash-ref rht a 'assert)) (if (hash-key? aht a) 180 0)))
                         (rb (fx+ (%algebraic-role-rank (hash-ref rht b 'assert)) (if (hash-key? aht b) 180 0))))
                     (if (fx= ra rb)
                       (string<? (symbol->string a) (symbol->string b))
                       (fx> ra rb)))))))))))

(def (%select-best-container-subtree (its : :list) (win-idf : :t) (phs : :list)) => :list
  (let scan ((xs its) (cur []) (cur-h? #f) (blks []) (any-h? #f))
    (match xs
      ([]
       (let ((all-blks (reverse (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks))))
         (if (not any-h?)
           its
           (let ((best-it #f) (best-sc 0) (named-it #f))
             (for-each
               (lambda (blk)
                 (with ([h? . bs] blk)
                   (let* ((hdr-s  (if (and h? (pair? bs)) (car bs) ""))
                          (joined (string-join bs " ; "))
                          (sc     0)
                          (seen   (make-hash-table)))
                     (when (and h? (not named-it) (fx>= (length bs) 2))
                       (set! named-it bs))
                     (for-each (lambda (p)
                                 (when (and h? (org-fold-ci-contains? hdr-s p)) (set! sc (fx+ sc 800)))
                                 (when (org-fold-ci-contains? joined p) (set! sc (fx+ sc 300))))
                               phs)
                     (when (hash-table? win-idf)
                       (for-each (lambda (w)
                                   (when (and (hash-key? win-idf w) (not (hash-key? seen w)))
                                     (hash-put! seen w #t)
                                     (set! sc (fx+ sc (hash-ref win-idf w 0)))))
                                 (epistemic-extract-multilingual-atoms joined)))
                     (when (and (fx> sc best-sc) (fx>= (length bs) 2))
                       (set! best-sc sc)
                       (set! best-it bs)))))
               all-blks)
             (or best-it named-it its)))))
      ([x . tail]
       (if (%container-header-entry? x)
         (scan tail [x] #t (if (pair? cur) (cons (cons cur-h? (reverse cur)) blks) blks) #t)
         (scan tail (cons x cur) cur-h? blks any-h?))))))

;;; Renders grammar-projected structural AST inventory as a native `OrgTable`
;;; (`#+NAME: ast_inventory`) using strictly domain-agnostic Shannon-IDF + phrase scoring.
(def (ics-render-structural-ast-inventory
       (inv : :list)
       max-bpe:              (cap : :fixnum := 240)
       idf-ht:               (idf-opt : :t := #f)
       phrases:              (phs : :list := [])
       projection-rules:     (_rules-opt : :t := #f)
       scope-label:          (_sc : :string := "")
       compact-high-signal?: (_compact-hi? : :boolean := #f)) => :string
  (if (null? inv)
    ""
    (let ()
      ;; Grammar-metadata-driven structural ranking + multi-role fair waterfilling:
      ;; reserve balanced per-role slices so high-signal grammar roles never starve behind 1 giant row!
      (def (role-score pr idx)
        (with ([_rk . its] pr)
          (def joined (string-join its " ; "))
          (def ph-hit (fx* 600 (length (filter (cut org-fold-ci-contains? joined <>) phs))))
          (def prior  (fxmax 0 (fx- 180 (fx* idx 25))))
          (def idf-s
            (if (not (hash-table? idf-opt)) 0
              (let ((sc 0) (seen (make-hash-table)))
                (for-each
                  (lambda (it)
                    (for-each
                      (lambda (w)
                        (when (and (hash-key? idf-opt w) (not (hash-key? seen w)))
                          (hash-put! seen w #t)
                          (set! sc (fx+ sc (hash-ref idf-opt w 0)))))
                      (epistemic-extract-multilingual-atoms it)))
                  its)
                (fxquotient sc (min 5 (fxmax 2 (length its)))))))
          (cons (fx+ ph-hit (fx+ prior idf-s)) pr)))
      (def ord-inv
        (map cdr
             (c4-stable-sort
               (let tag ((xs inv) (i 0) (acc []))
                 (if (null? xs) (reverse acc) (tag (cdr xs) (fx1+ i) (cons (role-score (car xs) i) acc))))
               (lambda (a b) (fx> (car a) (car b))))))
      (def win-idf (make-hash-table))
      (def nr (fxmax 1 (length ord-inv)))
      (def top-cap (min (fxmax 44 (fx- cap 20)) (fxmax 64 (fxquotient (fx* cap 68) 100))))
      (def oth-cap (min (fxmax 32 (fx- cap 18)) (fxmax 42 (fxquotient (fx* cap 45) 100))))
      (def (pack-cell its rc)
        (def full (string-join its " ; "))
        (def tot-cnt (length (filter (lambda (it) (not (%container-header-entry? it))) its)))
        (if (fx<= (epistemic-estimate-calibrated-bpe-tokens full) rc)
          (values full (fxmax 1 tot-cnt))
          (let* ((sc-its  (%select-best-container-subtree its win-idf phs))
                 (sc-full (string-join sc-its " ; ")))
            (if (fx<= (epistemic-estimate-calibrated-bpe-tokens sc-full) rc)
              (values sc-full (fxmax 1 tot-cnt))
              (let ((padded (map (lambda (it) (string-join [it " ; "] "")) sc-its)))
                (let-values (((win0 _l _r _v _c)
                              (math.optimal-density-window-select
                                padded (fxmax 18 (fx- rc 4)) idf-table: win-idf phrases: phs)))
                  (let* ((win (map (lambda (s) (substring s 0 (fx- (string-length s) 3))) win0))
                         (sel (if (pair? win) win sc-its)))
                    (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe (string-join sel " ; ") rc)))
                      (values cl (fxmax 1 tot-cnt))))))))))
      (when (hash-table? idf-opt)
        (hash-for-each (lambda (k v) (hash-put! win-idf k v)) idf-opt))
      (for-each (lambda (p)
                  (for-each (lambda (a) (hash-put! win-idf a (fx+ 400 (hash-ref win-idf a 0))))
                            (epistemic-extract-multilingual-atoms p)))
                phs)
      (let ((rows
             (let build ((xs ord-inv) (idx 0) (used 14) (acc []))
               (match xs
                 ([] (reverse acc))
                 ([[rk . its] . tail]
                  (if (fx>= used cap)
                    (reverse acc)
                    (let ((rc (min (if (fx= idx 0) top-cap oth-cap) (fxmax 20 (fx- cap used 6)))))
                      (let-values (((cell cnt) (pack-cell its rc)))
                        (let ((row  [(symbol->string rk) (number->string cnt) cell])
                              (rbpe (fx+ 5 (epistemic-estimate-calibrated-bpe-tokens cell))))
                          (if (or (null? acc) (fx<= (fx+ used rbpe) cap))
                            (build tail (fx1+ idx) (fx+ used rbpe) (cons row acc))
                            (reverse acc)))))))))))
        (if (null? rows)
          ""
          (string-trim
            (format-org-table
              (make-org-table-spec
                headers: '("ast_role" "n" "items")
                rows: rows
                name: "ast_inventory"))))))))

(def ics-extract-aria-ast-role-inventory ics-extract-structural-ast-inventory)
(def ics-render-aria-ast-role-inventory ics-render-structural-ast-inventory)
