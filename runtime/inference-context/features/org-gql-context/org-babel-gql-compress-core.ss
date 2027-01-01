;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-compress-core
;;;
;;; Constitutional Core: `OrgContext` × `Org-Babel` × `ISO GQL` Four-Tier Lossless
;;; Context Compression (`L0 / L1 / L2 / L3`) + `CertifiedSuper32` Anchor Projection
;;; + Orgize Parser-Verified `#+RESULTS:` Upsert (`OrgBabelGqlCompressor.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Lean 4: `OrgBabelGqlLosslessCompressionSafety.lean` (OB-1a..4b & `[RED-NEG-OB-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsOrgBabelGqlCompressionSpec.lean` (6/6 PASS).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `Any`, ZERO globals.

(import (only-in :clan/poo/object .def .ref .slot? object?)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter find)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-stable-sort)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-gql
                 agentic-ai-lab-ai-agentic-context-org-elements-select
                 agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        "./org-contract.ss"
        "./org-babel-graph.ss")

(export
  (import: "./org-babel-graph.ss")
  OrgBabelGqlCompressor.
  (struct-out ics-babel-gql-compression-receipt)
  babel-render-l2-fold-stub
  ics-fold-section-babel-bodies-l2
  ics-format-babel-l1-stub
  ics-explicit-org-properties-doc?
  ics-has-hierarchical-canonical-prefix?
  ics-prefolded-org-turn-budget
  ics-turn-needs-folding?
  ics-format-omitted-range-stub
  ics-compress-org-babel-gql)

;; ============================================================================
;; 1. Lossless Compression Receipt & Open POO/CLOS-MOP Compressor Protocol
;; ============================================================================

(defstruct ics-babel-gql-compression-receipt
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (projected-specs        : :list)      ;; list of `ics-org-element-section-spec`
   (l3-ids                 : :list)
   (l2-babel-folded-ids    : :list)
   (l1-stub-ids            : :list)
   (l0-stub-ids            : :list)
   (super32-anchor-ids     : :list)      ;; ALL `L3` + `L2` section IDs (`Theorem OB-3a`)
   (raw-bytes              : :fixnum)
   (compressed-bytes       : :fixnum)
   (omitted-bytes          : :fixnum)
   (compression-ratio-x    : :flonum)
   (compression-ratio-pct  : :fixnum)
   (babel-blocks-total     : :fixnum)
   (babel-blocks-folded-l2 : :fixnum)
   (babel-edges-total      : :fixnum)
   (unified-causal-edges   : :list)
   (extra-llm-calls        : :fixnum)    ;; ALWAYS `0` (`Law 1` / `Law 4`)
   (babel-graph            : ics-org-babel-graph))
  transparent: #t
  final: #t)

(.def OrgBabelGqlCompressor.
  feature-name:        'inference-context-org-babel-iso-gql-compressor
  implementation-name: 'poo-mop-four-tier-lossless-org-babel-gql-compress-core
  zero-llm-calls?:     #t
  zero-hardcoding?:    #t)

(.defgeneric babel-render-l2-fold-stub (compressor block section-id))

(def (%short-hex-digest (dec-str : :string)) => :string
  (let ((n (string->number dec-str)))
    (if (exact-integer? n)
      (let* ((hx (number->string (bitwise-and n #xffffffff) 16))
             (ln (string-length hx)))
        (if (fx>= ln 8) (substring hx 0 8) hx))
      (substring dec-str 0 (min 8 (string-length dec-str))))))

(without-observation
  (lambda ()
    (.defmethod (babel-render-l2-fold-stub (c (prototype OrgBabelGqlCompressor.)) blk sec-id)
      (using ((b blk :- ics-org-babel-block) (sid sec-id :- :string))
        (let ((nm (if (fx> (string-length b.name) 0) b.name "src")))
          (string-append
            "#+BEGIN_SRC " b.language
            " [folded-L2 " nm "#" (%short-hex-digest b.source-digest)
            " " sid "]\n#+END_SRC"))))))

;; ============================================================================
;; 2. Orgize AST Byte-Span `L2` Folding & `L1` / `L0` Babel Stub Renderers
;; ============================================================================

;; Fold verified `#+BEGIN_SRC ... #+END_SRC` bodies at `L2` strictly via Orgize AST
;; UTF-8 byte spans while preserving 100% verbatim prose, properties, tables, AND
;; verified `#+RESULTS:` outputs (`Theorems OB-1c/1d`).
(def (ics-fold-section-babel-bodies-l2
       (sec : ics-org-element-section-spec)
       (doc-bytes : :u8vector)
       (sec-blocks : :list)
       compressor: (compressor OrgBabelGqlCompressor.)
       strip-spans: (strip-spans : :list := '()))
  (using (sp sec :- ics-org-element-section-spec)
    (let* ((foldable
            (c4-stable-sort
              (filter (lambda (b)
                        (using (blk b :- ics-org-babel-block)
                          (and blk.src-block? blk.has-results?
                               (fx>= blk.byte-start sp.byte-start)
                               (fx<= blk.byte-end sp.byte-end)
                               (fx< blk.byte-start blk.byte-end))))
                      sec-blocks)
              (lambda (a b) (fx< (ics-org-babel-block-byte-start a)
                                 (ics-org-babel-block-byte-start b))))))
      (if (null? foldable)
        (values sp.raw-text 0)
        (let* ((ops
                (c4-stable-sort
                  (append
                    (map (lambda (m) (list (car m) (cdr m) 'strip)) strip-spans)
                    (map (lambda (b)
                           (list (ics-org-babel-block-byte-start b)
                                 (ics-org-babel-block-byte-end b)
                                 b))
                         foldable))
                  (lambda (a b) (fx< (car a) (car b))))))
          (let lp ((rem ops) (cursor sp.byte-start) (parts '()) (folded 0))
            (if (null? rem)
              (let* ((tail   (if (fx< cursor sp.byte-end)
                               (utf8-byte-slice doc-bytes cursor sp.byte-end) ""))
                     (joined (ics-canonicalize-org-section-sep
                               (string-join (reverse (cons tail parts)) "")))
                     (raw-b  (u8vector-length (string->utf8 sp.raw-text)))
                     (new-b  (u8vector-length (string->utf8 joined))))
                (if (fx<= new-b raw-b) (values joined folded) (values sp.raw-text 0)))
              (let* ((op   (car rem))
                     (bs   (fxmax cursor (:- (list-ref op 0) :fixnum)))
                     (be   (fxmin sp.byte-end (:- (list-ref op 1) :fixnum)))
                     (tag  (list-ref op 2))
                     (pre  (if (fx< cursor bs) (utf8-byte-slice doc-bytes cursor bs) "")))
                (if (eq? tag 'strip)
                  (lp (cdr rem) (fxmax cursor be) (cons pre parts) folded)
                  (let* ((blk  (:- tag ics-org-babel-block))
                         (orig (utf8-byte-slice doc-bytes bs be))
                         (stub (babel-render-l2-fold-stub compressor blk sp.id)))
                    (if (fx< (u8vector-length (string->utf8 stub))
                             (u8vector-length (string->utf8 orig)))
                      (lp (cdr rem) be (cons stub (cons pre parts)) (fx+ folded 1))
                      (lp (cdr rem) be (cons orig (cons pre parts)) folded))))))))))))

;; `L1` Org-Babel Interface & Result-Digest Skeleton (100% topology + GQL drill pointer).
(def (ics-format-babel-l1-stub
       (sec : ics-org-element-section-spec)
       (sec-blocks : :list)
       (dep-ids : :list)) => :string
  (using (sp sec :- ics-org-element-section-spec)
    (let* ((stars (make-string (max 1 sp.level) #\*))
           (head  (string-append stars " " sp.title
                                 "  ;; [ID: " sp.id " | L1 | drill=(" sp.id " . 3)]\n"))
           (deps  (if (null? dep-ids) ""
                    (string-append ";; DEPS: " (string-join dep-ids ",") "\n")))
           (blines
            (map (lambda (b)
                   (using (blk b :- ics-org-babel-block)
                     (string-append
                       ";; BABEL: " blk.name "(" blk.language
                       (if (null? blk.var-refs) "" (string-append " vars=" (string-join blk.var-refs ",")))
                       (if (null? blk.noweb-refs) "" (string-append " noweb=" (string-join blk.noweb-refs ",")))
                       " src#" blk.source-digest
                       (if blk.has-results? (string-append " res#" blk.results-digest) " res=none")
                       ")\n")))
                 sec-blocks))
           (stub  (ics-canonicalize-org-section-sep
                    (string-append head deps (string-join blines "")))))
      (if (fx<= (u8vector-length (string->utf8 stub))
                (u8vector-length (string->utf8 sp.raw-text)))
        stub sp.raw-text))))

(def (%format-babel-l0-stub (sec : ics-org-element-section-spec) (n-blocks : :fixnum)) => :string
  (using (sp sec :- ics-org-element-section-spec)
    (let* ((stars (make-string (max 1 sp.level) #\*))
           (stub  (ics-canonicalize-org-section-sep
                    (string-append stars " " sp.title
                                   " [" sp.id "|L0|b=" (number->string n-blocks) "]\n"))))
      (if (fx<= (u8vector-length (string->utf8 stub))
                (u8vector-length (string->utf8 sp.raw-text)))
        stub sp.raw-text))))

;; ============================================================================
;; 3. Four-Tier Lossless `ISO GQL` × `Org-Babel` Compressor (`OB-1a..1d`, `OB-3a..3b`)
;; ============================================================================

(def (%backward-closure (edges : :list) (seed-ids : :list) (allowed-kinds : :list)) => :list
  (let ((vis (make-hash-table)) (acc '()))
    (let bfs ((q seed-ids))
      (when (pair? q)
        (let* ((dst (car q))
               (preds
                (let lp ((es edges) (ps '()))
                  (if (null? es) ps
                    (let ((e (:- (car es) ics-org-babel-edge)))
                      (if (and (string=? (ics-org-babel-edge-dst-section-id e) dst)
                               (or (null? allowed-kinds) (memq (ics-org-babel-edge-kind e) allowed-kinds))
                               (not (hash-key? vis (ics-org-babel-edge-src-section-id e))))
                        (let ((u (ics-org-babel-edge-src-section-id e)))
                          (hash-put! vis u #t) (set! acc (cons u acc))
                          (lp (cdr es) (cons u ps)))
                        (lp (cdr es) ps)))))))
          (bfs (append (cdr q) preds)))))
    (ics-babel-dedup-strings (reverse acc))))

(def (%section-all-babel-materialized? (sec-blocks : :list)) => :boolean
  (let lp ((bs sec-blocks))
    (cond ((null? bs) #t)
          ((not (ics-org-babel-block-has-results? (car bs))) #f)
          (else (lp (cdr bs))))))

(def (%section-has-foldable-src-block? (sec-blocks : :list)) => :boolean
  (and (find (lambda (b) (and (ics-org-babel-block-src-block? b)
                              (ics-org-babel-block-has-results? b)))
             sec-blocks)
       #t))

(def (%select-gql-language-section-ids elem-graph (languages : :list)) => :list
  (if (or (not elem-graph) (null? languages))
    '()
    (let ((ids '()))
      (for-each
        (lambda (lang)
          (let* ((sel  (agentic-ai-lab-ai-agentic-context-org-elements-select
                         elem-graph 'src-block (list 'property "language" lang)))
                 (rows (and (object? sel) (.slot? sel 'rows) (.ref sel 'rows))))
            (when (list? rows)
              (for-each
                (lambda (row)
                  (let ((pid (and (object? row) (.slot? row 'headlinePropertyId)
                                  (.ref row 'headlinePropertyId))))
                    (when (and (string? pid) (fx> (string-length pid) 0))
                      (set! ids (cons pid ids)))))
                rows))))
        languages)
      (ics-babel-dedup-strings (reverse ids)))))

(def (ics-compress-org-babel-gql
       elem-graph
       (scanned-pairs : :list)
       (section-specs : :list)
       gql-seed-ids:       (gql-seed-ids : :list := '())
       gql-block-names:    (gql-block-names : :list := '())
       gql-languages:      (gql-languages : :list := '())
       gql-relations:      (gql-relations : :t := '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops:       (gql-max-hops : :fixnum := 2)
       prefer-l0-outside?: (prefer-l0? : :boolean := #f)
       strict-refs?:       (strict-refs? : :boolean := #f)
       compressor:         (compressor OrgBabelGqlCompressor.)) => ics-babel-gql-compression-receipt
  (let ((bgraph (ics-extract-org-babel-graph scanned-pairs section-specs strict-refs?: strict-refs?)))
    (if (not (ics-org-babel-graph-admitted? bgraph))
      (make-ics-babel-gql-compression-receipt
        #f (ics-org-babel-graph-reason bgraph) '() '() '() '() '() '()
        0 0 0 1.0 0 (length (ics-org-babel-graph-blocks bgraph)) 0
        (length (ics-org-babel-graph-babel-edges bgraph))
        (ics-org-babel-graph-unified-causal-edges bgraph) 0 bgraph)
      (let* ((scanned-by-path (let ((ht (make-hash-table)))
                                (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) scanned-pairs) ht))
             (bytes-by-path (let ((ht (make-hash-table)))
                              (for-each (lambda (p) (hash-put! ht (car p) (.ref (cdr p) 'bytes))) scanned-pairs) ht))
             (by-sec-ht     (let ((ht (make-hash-table)))
                              (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv)))
                                        (ics-org-babel-graph-blocks-by-section bgraph)) ht))
             (by-name-ht    (let ((ht (make-hash-table)))
                              (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv)))
                                        (ics-org-babel-graph-blocks-by-name bgraph)) ht))
             (all-edges     (ics-org-babel-graph-babel-edges bgraph))
             (unif-edges    (ics-org-babel-graph-unified-causal-edges bgraph))
             (blk-seeds     (let lp ((ns gql-block-names) (acc '()))
                              (if (null? ns) (reverse acc)
                                (let ((b (hash-get by-name-ht (car ns))))
                                  (lp (cdr ns) (if b (cons (ics-org-babel-block-section-id b) acc) acc))))))
             (direct-seeds  (ics-babel-dedup-strings
                              (append gql-seed-ids blk-seeds (%select-gql-language-section-ids elem-graph gql-languages))))
             (gql-hop-ids   (if (and elem-graph (pair? direct-seeds))
                              (ics-resolve-gql-wake-property-ids
                                elem-graph
                                (agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable
                                  elem-graph direct-seeds gql-relations gql-max-hops))
                              '()))
             (noweb-provs   (%backward-closure all-edges direct-seeds '(BABEL_NOWEB)))
             (var-call-provs (%backward-closure all-edges (ics-babel-dedup-strings (append direct-seeds noweb-provs))
                                                '(BABEL_VAR BABEL_CALL)))
             (after-provs   (%backward-closure all-edges
                                               (ics-babel-dedup-strings (append direct-seeds noweb-provs var-call-provs))
                                               '(AFTER DEPENDS_ON)))
             (extra-noweb   (%backward-closure all-edges
                                               (filter (lambda (sid)
                                                         (not (%section-all-babel-materialized?
                                                                (or (hash-get by-sec-ht sid) '()))))
                                                       var-call-provs)
                                               '(BABEL_NOWEB)))
             (all-noweb     (ics-babel-dedup-strings (append noweb-provs extra-noweb)))
             (cone-ids      (ics-babel-dedup-strings (append direct-seeds gql-hop-ids all-noweb var-call-provs after-provs)))
             (deps-by-dst   (let ((ht (make-hash-table)))
                              (for-each (lambda (e) (hash-put! ht (cdr e) (cons (car e) (or (hash-get ht (cdr e)) '()))))
                                        unif-edges) ht))
             (l3-rev '()) (l2-rev '()) (l1-rev '()) (l0-rev '()) (s32-rev '())
             (raw-tot 0) (comp-tot 0) (folded-blk-tot 0))
        (let ((projected
               (map (lambda (s)
                      (using (sp s :- ics-org-element-section-spec)
                        (let* ((sblks      (or (hash-get by-sec-ht sp.id) '()))
                               (merged-dep (ics-babel-dedup-strings
                                             (append sp.after-ids (or (hash-get deps-by-dst sp.id) '()))))
                               (raw-b      (u8vector-length (string->utf8 sp.raw-text)))
                               (mat?       (%section-all-babel-materialized? sblks))
                               (foldable?  (%section-has-foldable-src-block? sblks))
                               (tier
                                (cond
                                  ((fx= sp.emmu-stratum 0) 'L3)
                                  ((null? direct-seeds) (if (and mat? foldable?) 'L2 'L3))
                                  ((or (member sp.id direct-seeds) (member sp.id all-noweb)) 'L3)
                                  ((or (member sp.id var-call-provs) (member sp.id cone-ids))
                                   (if (and mat? foldable?) 'L2 'L3))
                                  (prefer-l0? 'L0)
                                  (else 'L1))))
                          (set! raw-tot (fx+ raw-tot raw-b))
                          (let-values (((rendered eff-tier n-fold)
                                        (case tier
                                          ((L3) (values sp.raw-text 'L3 0))
                                          ((L2)
                                           (let ((dbv (hash-get bytes-by-path sp.source-path))
                                                 (scn (hash-get scanned-by-path sp.source-path)))
                                             (if dbv
                                               (let-values (((txt nf)
                                                             (ics-fold-section-babel-bodies-l2
                                                               sp dbv sblks
                                                               compressor: compressor
                                                               strip-spans: (if scn
                                                                              (ics-org-emmu-meta-strip-spans
                                                                                scn sp.byte-start sp.byte-end)
                                                                              '()))))
                                                 (values txt (if (fx> nf 0) 'L2 'L3) nf))
                                               (values sp.raw-text 'L3 0))))
                                          ((L1) (values (ics-format-babel-l1-stub sp sblks merged-dep) 'L1 0))
                                          (else (values (%format-babel-l0-stub sp (length sblks)) 'L0 0)))))
                            (let* ((cb  (u8vector-length (string->utf8 rendered)))
                                   (tdg (ics-disclosure-tagged-digest eff-tier rendered)))
                              (set! comp-tot (fx+ comp-tot cb))
                              (set! folded-blk-tot (fx+ folded-blk-tot n-fold))
                              (case eff-tier
                                ((L3) (set! l3-rev (cons sp.id l3-rev)) (set! s32-rev (cons sp.id s32-rev)))
                                ((L2) (set! l2-rev (cons sp.id l2-rev)) (set! s32-rev (cons sp.id s32-rev)))
                                ((L1) (set! l1-rev (cons sp.id l1-rev)))
                                (else (set! l0-rev (cons sp.id l0-rev))))
                              (make-ics-org-element-section-spec
                                sp.id sp.source-path sp.title sp.level sp.emmu-stratum sp.c4-rank
                                merged-dep sp.supports-ids eff-tier sp.tenant-domain
                                sp.byte-start sp.byte-end tdg sp.raw-content-digest rendered))))))
                    section-specs)))
          (let* ((omit-b (max 0 (fx- raw-tot comp-tot)))
                 (pct    (if (fx> raw-tot 0) (quotient (* omit-b 100) raw-tot) 0))
                 (rat-x  (if (fx> comp-tot 0) (fl/ (exact->inexact raw-tot) (exact->inexact comp-tot)) 1.0)))
            (make-ics-babel-gql-compression-receipt
              #t 'org-babel-gql-compressed projected
              (reverse l3-rev) (reverse l2-rev) (reverse l1-rev) (reverse l0-rev)
              (reverse s32-rev) raw-tot comp-tot omit-b rat-x pct
              (length (ics-org-babel-graph-blocks bgraph)) folded-blk-tot
              (length all-edges) unif-edges 0 bgraph)))))))

;; ============================================================================
;; 5. Authoritative ICS Prompt-Integrity Folding Admission (`SB-56a`)
;; ============================================================================

;; True strictly for structured Org documents carrying `:PROPERTIES:` drawers.
(def (ics-explicit-org-properties-doc? (text : :string)) => :boolean
  (and (or (and (fx>= (string-length text) 2) (string=? (substring text 0 2) "* "))
           (let ((p (str-find-sub text "\n* "))) (and (fixnum? p) (fx>= p 0))))
       (let ((d (str-find-sub text ":PROPERTIES:"))) (and (fixnum? d) (fx>= d 0)))))

;; O(1) structural predicate: does this Org turn already carry explicit
;; `:EMUU_PREFIX_LEVEL:` hierarchical canonical prefix boundaries (`Theorems 118-119`)?
;; Such turns are already projected by `Runtime.InferenceContext` and MUST NOT be
;; destructively re-folded while `total-est <= focal-budget`.
(def (ics-has-hierarchical-canonical-prefix? (text : :string)) => :boolean
  (let ((p (str-find-sub text ":EMUU_PREFIX_LEVEL:")))
    (and (fixnum? p) (fx>= p 0))))

;; Effective pass-through ceiling for already client-folded `:EMUU_PREFIX_LEVEL:`
;; Org-Fold documents: preserves decode headroom (`min(1536, max-seq/5)`) inside
;; `continue-encoded-cap(max-seq)` while preventing destructive server-side
;; double-folding when multi-wave `:unfold:` sections push `total-est` slightly
;; above `focal-budget` (`70%` of `max-seq`).
(def (ics-prefolded-org-turn-budget (max-seq : :fixnum) (focal-budget : :fixnum)) => :fixnum
  (let* ((ring-cap (fxmax 64 (fx- max-seq 64)))
         (decode-reserve (fxmin 1536 (fxquotient max-seq 5))))
    (fxmax focal-budget (fx- ring-cap decode-reserve))))

;; Authoritative ICS folding admission (`RED-NEG-SB-67` + `Theorems 118-119`):
;;   - Never slice or mutate `assistant` turns into synthetic stubs;
;;   - Plain-text turns inside physical KV `focal-budget` pass through 100% verbatim;
;;   - Pre-projected `:EMUU_PREFIX_LEVEL:` Star-Causal Org turns inside `focal-budget`
;;     pass through verbatim so Beyond-SWA canonical prefix boundaries stay intact;
;;   - Fold strictly on physical overflow (`total-est > focal-budget`) or explicit
;;     oversized raw Org `:PROPERTIES:` documents (`turn-est > fold-thresh`).
(def (ics-turn-needs-folding?
       (role : :string) (body : :string) (turn-est : :fixnum)
       (total-est : :fixnum) (focal-budget : :fixnum) (fold-thresh : :fixnum)) => :boolean
  (and (fx> turn-est fold-thresh)
       (not (string=? role "assistant"))
       (or (fx> total-est focal-budget)
           (and (ics-explicit-org-properties-doc? body)
                (not (ics-has-hierarchical-canonical-prefix? body))))))

;; Format coalesced folded range without leaking noisy internal IDs (`L1`/`t0-s29`)
;; into plain-text LLM prose (`RED-NEG-SB-67`).
(def (ics-format-omitted-range-stub
       (first-id : :string) (last-id : :string) (count : :fixnum) (plain? : :boolean)) => :string
  (if plain?
    (string-append "\n[... " (number->string count) " earlier passages omitted ...]\n")
    (string-append "* [Folded L1 Range " first-id ".." last-id " ("
                   (number->string count) " sections archived in EMUU-KV)]\n")))
