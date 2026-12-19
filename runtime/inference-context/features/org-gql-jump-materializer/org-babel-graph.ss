;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-babel-graph
;;;
;;; Org-Babel Semantic Dependency Graph Extractor (`#+NAME:`, `#+TBLNAME:`,
;;; `#+BEGIN_SRC`, `:var`, `:noweb` `<<ref>>`, `#+CALL:`, `#+RESULTS:`),
;;; Fail-Closed `SCC = 0` Acyclicity & Cross-Tenant Isolation Gate, and
;;; Unified `O(blast_radius)` Babel `DRed` (`OrgBabelGqlLosslessCompressionSafety.lean`
;;; Theorems OB-2a..2c, OB-4b & `[RED-NEG-OB-1, 3]`).
;;;
;;; Reuses `tao3k/agentic-ai-lab`'s single-pass `org-scan-projection-document` AST
;;; directly (Rule 4d). Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO globals.

(import (only-in :clan/poo/object .ref)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string
                 c4-stable-sort)
        "./org-contract-bridge.ss")

(export
  (struct-out ics-org-babel-block)
  (struct-out ics-org-babel-edge)
  (struct-out ics-org-babel-graph)
  babel-extract-var-refs
  babel-extract-noweb-refs
  ics-babel-tenant-compatible?
  ics-babel-dedup-strings
  ics-extract-org-babel-graph
  ics-babel-compute-dred-blast-radius)

;; ============================================================================
;; 1. Immutable Org-Babel Block, Edge, and Certified DAG Records
;; ============================================================================

(defstruct ics-org-babel-block
  ((name           : :string)   ;; `#+NAME:` / `#+TBLNAME:` or deterministic fallback
   (language       : :string)   ;; source language or `"org-table"` for named data tables
   (section-id     : :string)   ;; owning top-level Org section `:ID:`
   (source-path    : :string)
   (tenant-domain  : :t)        ;; `#f` or `:TENANT_DOMAIN:` string
   (var-refs       : :list)     ;; upstream block/table names from `:var`
   (noweb-refs     : :list)     ;; upstream block names from `<<ref>>`
   (header-args    : :list)     ;; list of `(key-lower . val-str)`
   (src-block?     : :boolean)  ;; `#t` for `#+BEGIN_SRC`, `#f` for standalone named table
   (byte-start     : :fixnum)   ;; Orgize UTF-8 byte start within owning document
   (byte-end       : :fixnum)   ;; Orgize UTF-8 byte end (`#+BEGIN_SRC..#+END_SRC`)
   (has-results?   : :boolean)  ;; `#t` iff verified `#+RESULTS:` (or data table) exists
   (results-start  : :fixnum)   ;; `-1` when absent
   (results-end    : :fixnum)   ;; `-1` when absent
   (results-text   : :string)
   (source-digest  : :string)   ;; FNV-64 of `raw-body`
   (results-digest : :string))  ;; FNV-64 of `results-text`
  transparent: #t
  final: #t)

(defstruct ics-org-babel-edge
  ((src-section-id : :string)   ;; upstream provider section `:ID:`
   (dst-section-id : :string)   ;; downstream consumer section `:ID:`
   (src-block-name : :string)
   (dst-block-name : :string)
   (kind           : :symbol))  ;; `'BABEL_VAR | 'BABEL_NOWEB | 'BABEL_CALL | 'AFTER | 'DEPENDS_ON | 'SUPPORTS`
  transparent: #t
  final: #t)

(defstruct ics-org-babel-graph
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (blocks                  : :list)     ;; list of `ics-org-babel-block`
   (blocks-by-name          : :list)     ;; alist `(name . ics-org-babel-block)`
   (blocks-by-section       : :list)     ;; alist `(sec-id . (block ...))`
   (babel-edges             : :list)     ;; list of `ics-org-babel-edge`
   (unified-causal-edges    : :list)     ;; list of `(src-sec-id . dst-sec-id)` (`:AFTER:` U Babel)
   (cross-tenant-rejections : :list)
   (unresolved-refs         : :list))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure Org-Babel Header-Arg, `:var`, `<<noweb>>`, and `#+CALL:` Parsers
;; ============================================================================

(def (%ident-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c)
      (char=? c #\-) (char=? c #\_) (char=? c #\.) (char=? c #\:)))

(def (%numeric-literal? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx> n 0)
         (let ((c0 (string-ref s 0)))
           (or (char-numeric? c0)
               (and (or (char=? c0 #\-) (char=? c0 #\+))
                    (fx> n 1) (char-numeric? (string-ref s 1))))))))

(def (%strip-ref-suffix (raw : :string)) => :string
  (let* ((s (string-trim raw))
         (n (string-length s)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) s)
        ((let ((c (string-ref s i)))
           (or (char=? c #\() (char=? c #\[) (char=? c #\space)
               (char=? c #\tab) (char=? c #\,) (char=? c #\;)))
         (substring s 0 i))
        (else (lp (fx+ i 1)))))))

(def (ics-babel-dedup-strings (xs : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (s)
        (when (and (string? s) (fx> (string-length s) 0) (not (hash-key? seen s)))
          (hash-put! seen s #t)
          (set! acc (cons s acc))))
      xs)
    (reverse acc)))

(def (ics-babel-tenant-compatible? (t1 : :t) (t2 : :t)) => :boolean
  (cond
    ((or (not t1) (not t2)) #t)
    ((and (string? t1) (string? t2)) (string=? t1 t2))
    (else #f)))

(def (%parse-header-arg-pairs (keys : :list) (raws : :list)) => :list
  (let lp ((ks keys) (rs raws) (acc '()))
    (if (or (null? ks) (null? rs))
      (reverse acc)
      (let* ((k   (string-downcase (string-trim (:- (car ks) :string))))
             (r   (string-trim (:- (car rs) :string)))
             (pfx (string-append ":" k))
             (val (if (and (fx>= (string-length r) (string-length pfx))
                           (string-ci=? (substring r 0 (string-length pfx)) pfx))
                    (string-trim (substring r (string-length pfx) (string-length r)))
                    r)))
        (lp (cdr ks) (cdr rs) (cons (cons k val) acc))))))

;; Extract upstream Babel block/table names from `:var` header arguments.
;; Supports `:var x=tbl :var y=calc[0,1] z=fn(2)` while skipping quoted/numeric literals.
(def (babel-extract-var-refs (hdr-pairs : :list)) => :list
  (let ((refs '()))
    (for-each
      (lambda (kv)
        (when (string=? (car kv) "var")
          (for-each
            (lambda (tok)
              (let* ((t  (string-trim tok))
                     (eq (string-index t #\=)))
                (when (and eq (fx< (fx+ eq 1) (string-length t)))
                  (let* ((rhs (string-trim (substring t (fx+ eq 1) (string-length t))))
                         (c0  (and (fx> (string-length rhs) 0) (string-ref rhs 0))))
                    (when (and c0
                               (not (char=? c0 #\"))
                               (not (char=? c0 #\'))
                               (not (%numeric-literal? rhs)))
                      (let ((nm (%strip-ref-suffix rhs)))
                        (when (fx> (string-length nm) 0)
                          (set! refs (cons nm refs)))))))))
            (string-split (string-trim (cdr kv)) #\space))))
      hdr-pairs)
    (ics-babel-dedup-strings (reverse refs))))

;; Extract `<<ref-name>>` Noweb transclusion identifiers from a `#+BEGIN_SRC` raw body.
;; Respects `:noweb no` by returning `'()`.
(def (babel-extract-noweb-refs (raw-body : :string) (noweb-mode : :string := "")) => :list
  (if (string-ci=? (string-trim noweb-mode) "no")
    '()
    (let ((n (string-length raw-body)) (refs '()))
      (let lp ((i 0))
        (if (fx>= (fx+ i 3) n)
          (ics-babel-dedup-strings (reverse refs))
          (if (and (char=? (string-ref raw-body i) #\<)
                   (char=? (string-ref raw-body (fx+ i 1)) #\<))
            (let scan ((j (fx+ i 2)))
              (cond
                ((fx>= (fx+ j 1) n) (lp (fx+ i 2)))
                ((and (char=? (string-ref raw-body j) #\>)
                      (char=? (string-ref raw-body (fx+ j 1)) #\>))
                 (let ((nm (string-trim (substring raw-body (fx+ i 2) j))))
                   (when (and (fx> (string-length nm) 0)
                              (let chk ((k 0))
                                (or (fx>= k (string-length nm))
                                    (and (%ident-char? (string-ref nm k)) (chk (fx+ k 1))))))
                     (set! refs (cons nm refs))))
                 (lp (fx+ j 2)))
                ((or (char=? (string-ref raw-body j) #\newline)
                     (char=? (string-ref raw-body j) #\<))
                 (lp (fx+ i 2)))
                (else (scan (fx+ j 1)))))
            (lp (fx+ i 1))))))))

;; ============================================================================
;; 3. Single-Pass Org-Babel Graph Extraction & Fail-Closed SCC = 0 Gate
;; ============================================================================

(def (%owner-section-for-span (specs : :list) (source-path : :string) (bstart : :fixnum))
  (find (lambda (s)
          (using (sp s :- ics-org-element-section-spec)
            (and (string=? sp.source-path source-path)
                 (fx<= sp.byte-start bstart)
                 (fx< bstart sp.byte-end))))
        specs))

(def (%fnv-str (s : :string)) => :string
  (number->string (c4-fnv1a-64-string s)))

;; Deterministic 3-color DFS `SCC = 0` acyclicity verifier over directed edges `((u . v) ...)`.
(def (%edges-acyclic-scc-zero? (ids : :list) (edges : :list)) => :boolean
  (let ((adj (make-hash-table)) (color (make-hash-table)) (self? #f))
    (for-each (lambda (id) (hash-put! adj id '())) ids)
    (for-each
      (lambda (e)
        (let ((u (car e)) (v (cdr e)))
          (when (string=? u v) (set! self? #t))
          (when (and (hash-key? adj u) (hash-key? adj v))
            (hash-put! adj u (cons v (hash-get adj u))))))
      edges)
    (if self?
      #f
      (letrec ((dfs (lambda (u)
                      (hash-put! color u 1)
                      (let lp ((ns (or (hash-get adj u) '())))
                        (cond
                          ((null? ns) (hash-put! color u 2) #t)
                          (else
                           (let* ((v (car ns)) (c (or (hash-get color v) 0)))
                             (cond ((fx= c 1) #f)
                                   ((fx= c 2) (lp (cdr ns)))
                                   ((dfs v) (lp (cdr ns)))
                                   (else #f)))))))))
        (let chk ((rem ids))
          (cond ((null? rem) #t)
                ((fx= (or (hash-get color (car rem)) 0) 2) (chk (cdr rem)))
                ((dfs (car rem)) (chk (cdr rem)))
                (else #f)))))))

;; Locate `#+RESULTS:` span (`(values has-res? r-start r-end r-text)`) from Orgize AST nodes.
(def (%locate-babel-results
       (bytes : :u8vector) (block-name : :string)
       (blk-end : :fixnum) (sec-end : :fixnum) (next-blk-start : :fixnum)
       (keywords : :list) (drawers : :list))
  (let* ((limit (min sec-end next-blk-start))
         (res-kw
          (find (lambda (kw)
                  (let ((ks (.ref kw 'start))
                        (kv (string-trim (or (.ref kw 'value) ""))))
                    (and (string-ci=? (.ref kw 'key) "RESULTS")
                         (fx>= ks blk-end) (fx< ks limit)
                         (or (and (fx> (string-length block-name) 0) (string=? kv block-name))
                             (and (string-empty? kv)
                                  (string-empty? (string-trim (utf8-byte-slice bytes blk-end ks))))))))
                keywords)))
    (if (not res-kw)
      (values #f -1 -1 "")
      (let* ((kw-start (.ref res-kw 'start))
             (kw-end   (.ref res-kw 'end))
             (res-dr
              (find (lambda (dr)
                      (and (string-ci=? (.ref dr 'name) "RESULTS")
                           (fx>= (.ref dr 'start) kw-end) (fx<= (.ref dr 'end) limit)
                           (string-empty? (string-trim (utf8-byte-slice bytes kw-end (.ref dr 'start))))))
                    drawers)))
        (if res-dr
          (let* ((de (.ref res-dr 'end))
                 (raw (utf8-byte-slice bytes (.ref res-dr 'start) de)))
            (values #t kw-start de (string-trim raw)))
          (let* ((tail (utf8-byte-slice bytes kw-end limit))
                 (tn   (string-length tail))
                 (end-rel
                  (let lp ((i 0) (seen-body? #f))
                    (cond
                      ((fx>= i tn) tn)
                      ((char=? (string-ref tail i) #\newline)
                       (let ((nxt (fx+ i 1)))
                         (if (and seen-body?
                                  (or (fx>= nxt tn)
                                      (char=? (string-ref tail nxt) #\newline)
                                      (char=? (string-ref tail nxt) #\*)))
                           i (lp nxt seen-body?))))
                      ((not (or (char=? (string-ref tail i) #\space)
                                (char=? (string-ref tail i) #\tab)
                                (char=? (string-ref tail i) #\return)))
                       (lp (fx+ i 1) #t))
                      (else (lp (fx+ i 1) seen-body?)))))
                 (res-txt (string-trim (substring tail 0 end-rel)))
                 (res-end (fx+ kw-end (u8vector-length (string->utf8 (substring tail 0 end-rel))))))
            (if (fx> (string-length res-txt) 0)
              (values #t kw-start res-end res-txt)
              (values #f -1 -1 ""))))))))

;; Single-pass extraction of ALL Org-Babel blocks, named tables, `:var`/`<<noweb>>`/`#+CALL:`
;; dependencies, unified causal DAG edges, cross-tenant checks, and `SCC = 0` certification.
(def (ics-extract-org-babel-graph
       (scanned-pairs : :list)
       (section-specs : :list)
       strict-refs?: (strict-refs? : :boolean := #f)) => ics-org-babel-graph
  (let ((all-blocks-rev '())
        (block-by-name  (make-hash-table))
        (call-sites-rev '()))
    (for-each
      (lambda (spair)
        (let* ((spath      (car spair))
               (scanned    (cdr spair))
               (bytes      (.ref scanned 'bytes))
               (keywords   (.ref scanned 'keywords))
               (drawers    (.ref scanned 'drawers-and-specials))
               (src-blocks (c4-stable-sort
                             (.ref scanned 'src-blocks)
                             (lambda (a b) (fx< (.ref a 'start) (.ref b 'start)))))
               (used-name-kw (make-hash-table-eqv)))
          (let lp ((bs src-blocks) (bidx 0))
            (when (pair? bs)
              (let* ((r       (car bs))
                     (rs      (.ref r 'start))
                     (re      (.ref r 'end))
                     (nxt-bs  (if (pair? (cdr bs)) (.ref (cadr bs) 'start) (u8vector-length bytes)))
                     (owner   (%owner-section-for-span section-specs spath rs))
                     (sec-id  (if owner (ics-org-element-section-spec-id owner) ""))
                     (sec-end (if owner (ics-org-element-section-spec-byte-end owner) (u8vector-length bytes)))
                     (tdom    (and owner (ics-org-element-section-spec-tenant-domain owner)))
                     (name-kw (find (lambda (kw)
                                      (and (or (string-ci=? (.ref kw 'key) "NAME")
                                               (string-ci=? (.ref kw 'key) "TBLNAME"))
                                           (fx<= (.ref kw 'end) rs)
                                           (string-empty? (string-trim (utf8-byte-slice bytes (.ref kw 'end) rs)))))
                                    keywords))
                     (bname   (if name-kw (string-trim (or (.ref name-kw 'value) "")) ""))
                     (bstart  (if name-kw (.ref name-kw 'start) rs))
                     (lang    (string-trim (or (.ref r 'language) "")))
                     (hdrs    (%parse-header-arg-pairs (.ref r 'argument-keys) (.ref r 'argument-raws)))
                     (noweb-m (let ((pr (assoc "noweb" hdrs))) (if pr (cdr pr) "")))
                     (body    (or (.ref r 'raw-body) "")))
                (when name-kw (hash-put! used-name-kw (.ref name-kw 'start) #t))
                (when (fx> (string-length sec-id) 0)
                  (let-values (((has-r? r-st r-en r-txt)
                                (%locate-babel-results bytes bname re sec-end nxt-bs keywords drawers)))
                    (let* ((eff-name (if (fx> (string-length bname) 0)
                                       bname
                                       (string-append sec-id "#src-" (number->string bidx))))
                           (blk (make-ics-org-babel-block
                                  eff-name lang sec-id spath tdom
                                  (babel-extract-var-refs hdrs)
                                  (babel-extract-noweb-refs body noweb-m)
                                  hdrs #t bstart re has-r? r-st r-en r-txt
                                  (%fnv-str body) (%fnv-str r-txt))))
                      (set! all-blocks-rev (cons blk all-blocks-rev))
                      (when (fx> (string-length bname) 0)
                        (hash-put! block-by-name bname blk))))))
              (lp (cdr bs) (fx+ bidx 1))))
          (for-each
            (lambda (kw)
              (let ((k (.ref kw 'key)) (ks (.ref kw 'start)) (ke (.ref kw 'end))
                    (kv (string-trim (or (.ref kw 'value) ""))))
                (cond
                  ((and (or (string-ci=? k "NAME") (string-ci=? k "TBLNAME"))
                        (not (hash-key? used-name-kw ks))
                        (fx> (string-length kv) 0))
                   (let ((owner (%owner-section-for-span section-specs spath ks)))
                     (when owner
                       (let* ((sec-id (ics-org-element-section-spec-id owner))
                              (tdom   (ics-org-element-section-spec-tenant-domain owner))
                              (blk    (make-ics-org-babel-block
                                        kv "org-table" sec-id spath tdom '() '() '() #f
                                        ks ke #t ks ke kv (%fnv-str kv) (%fnv-str kv))))
                         (set! all-blocks-rev (cons blk all-blocks-rev))
                         (hash-put! block-by-name kv blk)))))
                  ((and (string-ci=? k "CALL") (fx> (string-length kv) 0))
                   (let ((owner (%owner-section-for-span section-specs spath ks)))
                     (when owner
                       (let ((callee (%strip-ref-suffix kv)))
                         (when (fx> (string-length callee) 0)
                           (set! call-sites-rev
                             (cons (list (ics-org-element-section-spec-id owner)
                                         (ics-org-element-section-spec-tenant-domain owner)
                                         callee)
                                   call-sites-rev))))))))))
            keywords)))
      scanned-pairs)
    (let* ((blocks      (reverse all-blocks-rev))
           (edges-rev   '()) (seen-edge (make-hash-table))
           (unified-rev '()) (seen-unif (make-hash-table))
           (xtenant-rev '()) (unres-rev '())
           (by-sec-ht   (make-hash-table)))
      (def (record-unified! u v)
        (let ((k (string-append u "->" v)))
          (unless (hash-key? seen-unif k)
            (hash-put! seen-unif k #t)
            (set! unified-rev (cons (cons u v) unified-rev)))))
      (def (record-babel-edge! src-sec dst-sec src-blk dst-blk kind)
        (let ((k (list src-sec dst-sec src-blk dst-blk kind)))
          (unless (hash-key? seen-edge k)
            (hash-put! seen-edge k #t)
            (set! edges-rev (cons (make-ics-org-babel-edge src-sec dst-sec src-blk dst-blk kind) edges-rev))
            (unless (string=? src-sec dst-sec) (record-unified! src-sec dst-sec)))))
      (for-each
        (lambda (s)
          (using (sp s :- ics-org-element-section-spec)
            (for-each
              (lambda (dep)
                (record-unified! dep sp.id)
                (let ((k (list dep sp.id "" "" 'AFTER)))
                  (unless (hash-key? seen-edge k)
                    (hash-put! seen-edge k #t)
                    (set! edges-rev (cons (make-ics-org-babel-edge dep sp.id "" "" 'AFTER) edges-rev)))))
              sp.after-ids)))
        section-specs)
      (for-each
        (lambda (b)
          (using (blk b :- ics-org-babel-block)
            (hash-put! by-sec-ht blk.section-id (cons blk (or (hash-get by-sec-ht blk.section-id) '())))
            (for-each
              (lambda (ref-pair)
                (let* ((kind (car ref-pair)) (ref-nm (cdr ref-pair))
                       (prov (hash-get block-by-name ref-nm)))
                  (cond
                    ((not prov)
                     (set! unres-rev (cons (list blk.section-id blk.name kind ref-nm) unres-rev)))
                    ((not (ics-babel-tenant-compatible? (ics-org-babel-block-tenant-domain prov) blk.tenant-domain))
                     (set! xtenant-rev (cons (list blk.section-id ref-nm kind) xtenant-rev)))
                    (else
                     (record-babel-edge! (ics-org-babel-block-section-id prov) blk.section-id
                                         ref-nm blk.name kind)))))
              (append (map (lambda (r) (cons 'BABEL_VAR r)) blk.var-refs)
                      (map (lambda (r) (cons 'BABEL_NOWEB r)) blk.noweb-refs)))))
        blocks)
      (for-each
        (lambda (cs)
          (let* ((caller-sec (list-ref cs 0)) (caller-tdom (list-ref cs 1)) (callee-nm (list-ref cs 2))
                 (prov (hash-get block-by-name callee-nm)))
            (cond
              ((not prov) (set! unres-rev (cons (list caller-sec "CALL" 'BABEL_CALL callee-nm) unres-rev)))
              ((not (ics-babel-tenant-compatible? (ics-org-babel-block-tenant-domain prov) caller-tdom))
               (set! xtenant-rev (cons (list caller-sec callee-nm 'BABEL_CALL) xtenant-rev)))
              (else
               (record-babel-edge! (ics-org-babel-block-section-id prov) caller-sec
                                   callee-nm "CALL" 'BABEL_CALL)))))
        (reverse call-sites-rev))
      (let* ((sec-ids       (map ics-org-element-section-spec-id section-specs))
             (unified-edges (reverse unified-rev))
             (babel-edges   (reverse edges-rev))
             (blk-names     (map ics-org-babel-block-name blocks))
             (blk-dep-edges (filter (lambda (p) (and (fx> (string-length (car p)) 0)
                                                     (fx> (string-length (cdr p)) 0)))
                                    (map (lambda (e) (cons (ics-org-babel-edge-src-block-name e)
                                                           (ics-org-babel-edge-dst-block-name e)))
                                         (filter (lambda (e) (memq (ics-org-babel-edge-kind e)
                                                                   '(BABEL_VAR BABEL_NOWEB BABEL_CALL)))
                                                 babel-edges))))
             (sec-acyclic?  (%edges-acyclic-scc-zero? sec-ids unified-edges))
             (blk-acyclic?  (%edges-acyclic-scc-zero? blk-names blk-dep-edges))
             (xten-list     (reverse xtenant-rev))
             (unres-list    (reverse unres-rev))
             (name-al       (let ((al '())) (hash-for-each (lambda (k v) (set! al (cons (cons k v) al))) block-by-name) al))
             (sec-al        (let ((al '())) (hash-for-each (lambda (k v) (set! al (cons (cons k (reverse v)) al))) by-sec-ht) al)))
        (cond
          ((pair? xten-list)
           (make-ics-org-babel-graph #f 'cross-tenant-babel-ref-rejected blocks name-al sec-al
                                     babel-edges unified-edges xten-list unres-list))
          ((not (and sec-acyclic? blk-acyclic?))
           (make-ics-org-babel-graph #f 'org-babel-causal-cycle-rejected blocks name-al sec-al
                                     babel-edges unified-edges xten-list unres-list))
          ((and strict-refs? (pair? unres-list))
           (make-ics-org-babel-graph #f 'unresolved-babel-ref-rejected blocks name-al sec-al
                                     babel-edges unified-edges xten-list unres-list))
          (else
           (make-ics-org-babel-graph #t 'org-babel-graph-certified blocks name-al sec-al
                                     babel-edges unified-edges xten-list unres-list)))))))

;; Unified `O(blast_radius)` `DRed` causal invalidation (`Theorems OB-2a..2b` & `[RED-NEG-OB-3]`):
;; propagates through `:AFTER:` U `:DEPENDS_ON:` U `BABEL_VAR` U `BABEL_NOWEB` U `BABEL_CALL`.
(def (ics-babel-compute-dred-blast-radius
       (bgraph : ics-org-babel-graph)
       (edited-section-ids : :list)) => :list
  (ics-compute-org-dred-blast-radius
    (ics-org-babel-graph-unified-causal-edges bgraph)
    edited-section-ids))
