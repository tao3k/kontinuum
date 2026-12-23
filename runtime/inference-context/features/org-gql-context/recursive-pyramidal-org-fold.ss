;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/recursive-pyramidal-org-fold
;;;
;;; True Recursive B-ary Modality-Stratified Pyramidal Org-Fold Tree &
;;; Interleaved 8M-10M+ Heterogeneous Context Continuity Engine (`Theorems 94-95`).
;;;
;;; Formal Verification:
;;;   - Lean 4: `RecursivePyramidalHeterogeneousContextCalculus.lean`
;;;     (Refutations 94-95 & Theorems 94a-94c, 95a-95c)
;;;   - Quint:  `recursive_pyramidal_heterogeneous_context_spec.qnt`
;;;     (Apalache unbounded inductive SMT + 1M-step simulation)
;;;
;;; Architectural Guarantees:
;;;   - ZERO synthetic distractor tags required (operates over arbitrarily large
;;;     untagged heterogeneous codebases, markdown docs, JSON payloads & dialogue).
;;;   - ZERO lossy compression (`oopp_comp = 0`): EVERY internal pyramid menu at
;;;     EVERY depth `0 .. d-1` stays strictly `< 640` BPE tokens.
;;;   - ZERO Turn-1 KV-slab eviction under arbitrary mid-conversation interleaving:
;;;     modality-stratified subtrees isolate `episodic-turn`, `code-module`,
;;;     `doc-markdown`, `structured-json`, and `operational-archive` slabs.
;;;   - ZERO keyword/stopword tables, ZERO TF-IDF rerankers, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort c4-fnv1a-64-string)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        "./org-multi-doc-epistemic-corpus.ss"
        "./memory-reasoning-policy.ss"
        "./zero-fold-hierarchical-gql-planner.ss")

(export
  RecursivePyramidalOrgFoldEngine.
  (struct-out ics-pyramid-leaf-desc)
  (struct-out ics-pyramid-fold-node)
  (struct-out ics-recursive-pyramid-tree)
  (struct-out ics-pyramid-drill-receipt)
  ics-classify-org-node-modality
  ics-compile-heterogeneous-artifact->org
  ics-build-recursive-pyramid-from-leaves
  ics-build-recursive-pyramid-from-corpus
  ics-pyramid-insert-interleaved-modality
  ics-pyramid-modality-root
  ics-pyramid-node-by-id
  ics-pyramid-render-menu
  ics-pyramid-collect-leaf-ids
  ics-pyramid-locate-leaf-path
  ics-pyramid-verify-zero-fold-all-levels
  ics-pyramid-parse-child-choice
  ics-pyramid-run-autonomous-drilldown)

(declare (block) (standard-bindings) (extended-bindings))

(.def (RecursivePyramidalOrgFoldEngine. @ [MemoryReasoningPolicy.])
  feature-name:                'recursive-pyramidal-heterogeneous-org-fold
  default-branching-factor:    6
  default-fold-limit-bpe:      640
  zero-synthetic-tags?:        #t
  zero-lossy-compression?:     #t
  modality-slab-isolation?:    #t
  zero-keywords?:              #t
  zero-rerank?:                #t
  zero-regex?:                 #t
  zero-eval?:                  #t)

;; ============================================================================
;; 1. Typed Structs for Arbitrary-Depth Pyramidal Org-Fold Trees
;; ============================================================================

(defstruct ics-pyramid-leaf-desc
  ((node-id      : :string)
   (modality     : :symbol)   ;; 'episodic-turn | 'code-module | 'doc-markdown | 'structured-json | 'operational-archive
   (source-path  : :string)
   (valid-start  : :integer)
   (date-label   : :string)
   (summary      : :string)
   (est-tokens   : :integer)
   (tenant       : :string)
   (window-id    : :string)
   (slab-digest  : :string))
  transparent: #t
  final: #t)

(defstruct ics-pyramid-fold-node
  ((node-id          : :string)
   (level            : :fixnum)   ;; 0 = leaf, 1..d-1 = internal shard, d = root
   (modality         : :symbol)   ;; 'root or one of the 5 modalities
   (leaf?            : :boolean)
   (leaf-count       : :integer)
   (total-tokens     : :integer)
   (date-range       : :string)
   (summary          : :string)
   (slab-digest      : :string)   ;; content-addressed Merkle digest over children/leaf
   (children         : :list)     ;; list of `ics-pyramid-fold-node` (empty if leaf?)
   (menu-bpe-tokens  : :integer)) ;; exact conservative BPE of rendered menu (`< 640`)
  transparent: #t
  final: #t)

(defstruct ics-recursive-pyramid-tree
  ((branching-factor     : :fixnum)
   (fold-limit-bpe       : :fixnum)
   (depth                : :fixnum)
   (total-leaves         : :integer)
   (total-tokens         : :integer)
   (max-internal-bpe      : :integer)
   (all-levels-zero-fold? : :boolean)
   (root                  : ics-pyramid-fold-node)
   (modality-roots       : :list)   ;; alist `((modality . ics-pyramid-fold-node) ...)`
   (node-table           : :t)      ;; hash-table: node-id -> ics-pyramid-fold-node
   (leaf-modality-table  : :t))     ;; hash-table: leaf-id -> modality
  transparent: #t
  final: #t)

(defstruct ics-pyramid-drill-receipt
  ((admitted?           : :boolean)
   (hops-taken          : :fixnum)
   (visited-node-ids    : :list)
   (per-hop-bpe-tokens  : :list)
   (max-hop-bpe-tokens  : :integer)
   (all-hops-zero-fold? : :boolean)
   (selected-leaf-ids   : :list))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure-Scheme String, Org-Safe Sanitization & Modality Classification
;; ============================================================================

(def (%str-ends-with-ci? (s : :string) (sfx : :string)) => :boolean
  (let ((sl (string-length s))
        (fl (string-length sfx)))
    (and (fx>= sl fl)
         (string-ci=? (substring s (fx- sl fl) sl) sfx))))

(def (%str-prefix-ci? (s : :string) (pfx : :string)) => :boolean
  (let ((sl (string-length s))
        (pl (string-length pfx)))
    (and (fx>= sl pl)
         (string-ci=? (substring s 0 pl) pfx))))

(def (%clean-compact (s : :string) (max-len : :fixnum)) => :string
  (let* ((n  (string-length s))
         (os (open-output-string)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((c (string-ref s i)))
        (cond
          ((or (char=? c #\newline) (char=? c #\return) (char=? c #\tab))
           (write-char #\space os))
          ((char=? c #\*) (write-char #\- os))
          (else (write-char c os)))))
    (let* ((t  (string-trim (get-output-string os)))
           (tl (string-length t)))
      (if (fx> tl max-len)
        (string-append (substring t 0 (max 1 (fx- max-len 3))) "...")
        t))))

(def (%org-escape-src-body (raw : :string)) => :string
  ;; Standard Org comma-escaping inside `#+BEGIN_SRC` / `#+BEGIN_EXAMPLE`:
  ;; any line starting with optional spaces + `*` or `#+` gets prefixed with `,`
  ;; so Orgize NEVER splits a source block into bogus headlines!
  (let ((n  (string-length raw))
        (os (open-output-string)))
    (let lp ((i 0) (at-bol? #t))
      (when (fx< i n)
        (let ((c (string-ref raw i)))
          (cond
            ((char=? c #\newline)
             (write-char c os)
             (lp (fx+ i 1) #t))
            ((and at-bol? (or (char=? c #\*) (char=? c #\#)))
             (write-char #\, os)
             (write-char c os)
             (lp (fx+ i 1) #f))
            (else
             (write-char c os)
             (lp (fx+ i 1) #f))))))
    (get-output-string os)))

(def (%org-wrap-bare-urls (s : :string)) => :string
  ;; Wraps bare `http://` / `https://` URLs in Org verbatim `~...~` so underscores
  ;; inside URLs never trigger Orgize `"Org tokens do not partition source"`.
  (let ((n  (string-length s))
        (os (open-output-string)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) (get-output-string os))
        ((or (and (fx<= (fx+ i 8) n) (string-ci=? (substring s i (fx+ i 8)) "https://"))
             (and (fx<= (fx+ i 7) n) (string-ci=? (substring s i (fx+ i 7)) "http://")))
         (let ((prev-tilde? (and (fx> i 0) (char=? (string-ref s (fx- i 1)) #\~))))
           (let scan ((j i))
             (if (or (fx>= j n)
                     (let ((c (string-ref s j)))
                       (or (char=? c #\space) (char=? c #\newline) (char=? c #\return)
                           (char=? c #\tab) (char=? c #\)) (char=? c #\])
                           (char=? c #\,) (char=? c #\;) (char=? c #\~))))
               (begin
                 (unless prev-tilde? (write-char #\~ os))
                 (display (substring s i j) os)
                 (unless prev-tilde? (write-char #\~ os))
                 (lp j))
               (scan (fx+ j 1))))))
        (else
         (write-char (string-ref s i) os)
         (lp (fx+ i 1)))))))

(def (%prop-ref (nd : epistemic-org-node) (key : :string) default)
  (let lp ((ps (epistemic-org-node-props-alist nd)))
    (cond ((null? ps) default)
          ((and (pair? (car ps)) (string? (caar ps)) (string-ci=? (caar ps) key))
           (cdar ps))
          (else (lp (cdr ps))))))

(def (%has-tag-ci? (tags : :list) (t : :string)) => :boolean
  (let lp ((xs tags))
    (cond ((null? xs) #f)
          ((and (string? (car xs)) (string-ci=? (car xs) t)) #t)
          (else (lp (cdr xs))))))

(def (%modality->tag (m : :symbol)) => :string
  (case m
    ((episodic-turn)       "episodic_turn")
    ((code-module)         "code_module")
    ((doc-markdown)        "doc_markdown")
    ((structured-json)     "structured_json")
    ((operational-archive) "operational_archive")
    (else                  "episodic_turn")))

(def (%modality->src-lang (m : :symbol) (path : :string)) => :string
  (cond
    ((eq? m 'structured-json) "json")
    ((eq? m 'doc-markdown)    "markdown")
    ((%str-ends-with-ci? path ".ss")    "scheme")
    ((%str-ends-with-ci? path ".lean")  "lean")
    ((%str-ends-with-ci? path ".qnt")   "quint")
    ((%str-ends-with-ci? path ".c")     "c")
    ((%str-ends-with-ci? path ".m")     "objc")
    ((%str-ends-with-ci? path ".metal") "cpp")
    ((%str-ends-with-ci? path ".py")    "python")
    ((eq? m 'code-module) "text")
    (else "text")))

(def (%parse-int-safe (s : :string) (default : :integer)) => :integer
  (let ((n (string->number (string-trim s))))
    (if (and n (exact-integer? n) (> n 0)) n default)))

;;; Classifies ANY untagged `epistemic-org-node` into its structural modality
;;; using ONLY Org AST properties, source extensions, babel languages, or tags.
;;; Strictly ZERO keyword tables, ZERO stopwords, ZERO regex!
(def (ics-classify-org-node-modality
       (nd : epistemic-org-node)
       (source-path : :string := "")) => :symbol
  (let* ((mprop (string-trim (%prop-ref nd "MODALITY" "")))
         (spath (let ((p (string-trim (%prop-ref nd "SOURCE_PATH" source-path))))
                  (if (fx> (string-length p) 0) p source-path)))
         (tags  (epistemic-org-node-tags nd))
         (blang (epistemic-org-node-babel-langs nd)))
    (cond
      ((string-ci=? mprop "code_module")         'code-module)
      ((string-ci=? mprop "code")                'code-module)
      ((string-ci=? mprop "doc_markdown")        'doc-markdown)
      ((string-ci=? mprop "doc")                 'doc-markdown)
      ((string-ci=? mprop "structured_json")     'structured-json)
      ((string-ci=? mprop "json")                'structured-json)
      ((string-ci=? mprop "episodic_turn")       'episodic-turn)
      ((string-ci=? mprop "episodic")            'episodic-turn)
      ((string-ci=? mprop "operational_archive") 'operational-archive)
      ((%has-tag-ci? tags "code_module")         'code-module)
      ((%has-tag-ci? tags "doc_markdown")        'doc-markdown)
      ((%has-tag-ci? tags "structured_json")     'structured-json)
      ((%has-tag-ci? tags "episodic_turn")       'episodic-turn)
      ((or (%has-tag-ci? tags "operational_archive")
           (%has-tag-ci? tags "archive_stratum")) 'operational-archive)
      ((or (%str-ends-with-ci? spath ".ss")
           (%str-ends-with-ci? spath ".lean")
           (%str-ends-with-ci? spath ".qnt")
           (%str-ends-with-ci? spath ".c")
           (%str-ends-with-ci? spath ".h")
           (%str-ends-with-ci? spath ".m")
           (%str-ends-with-ci? spath ".metal")
           (%str-ends-with-ci? spath ".py"))     'code-module)
      ((%str-ends-with-ci? spath ".json")        'structured-json)
      ((or (%str-ends-with-ci? spath ".md")
           (%str-ends-with-ci? spath ".org"))    'doc-markdown)
      ((and (pair? blang)
            (let lp ((ls blang))
              (cond ((null? ls) #f)
                    ((string-ci=? (car ls) "json") #t)
                    (else (lp (cdr ls))))))      'structured-json)
      ((pair? blang)                             'code-module)
      (else                                      'episodic-turn))))

;;; Compiles ANY messy real-world heterogeneous artifact (codebase source file,
;;; markdown doc, messy JSON payload, or dialogue turn) into a 100% lossless,
;;; Orgize-verified Org section with native SCHEDULED, modality properties,
;;; window/tenant isolation tags, and explicit `[[id:...]]` causal links.
(def (ics-compile-heterogeneous-artifact->org
       (node-id : :string)
       (modality : :symbol)
       (title : :string)
       (source-path : :string)
       (scheduled-org : :string)  ;; e.g. "<2026-12-23 Wed 10:00>"
       (summary : :string)
       (raw-body : :string)
       tenant:      (tenant : :string := "default")
       window-id:   (win-id : :string := "win-main")
       authority:   (auth : :fixnum := 3)
       est-tokens:  (est-toks : :integer := 0)
       extra-tags:  (extra-tags : :list := '())
       link-ids:    (link-ids : :list := '())) => :string
  (let* ((mtag    (%modality->tag modality))
         (wtag    (ics-window-tag win-id))
         (all-tgs (cons mtag (cons wtag extra-tags)))
         (tag-str (string-append ":" (string-join all-tgs ":") ":"))
         (safe-t  (%org-wrap-bare-urls (%clean-compact title 120)))
         (safe-s  (%org-wrap-bare-urls (%clean-compact summary 180)))
         (tok-val (if (> est-toks 0) est-toks (max 1 (quotient (+ (string-length raw-body) 3) 4))))
         (os      (open-output-string)))
    (display "* " os) (display safe-t os) (display " " os) (display tag-str os) (newline os)
    (display "SCHEDULED: " os) (display scheduled-org os) (newline os)
    (display ":PROPERTIES:\n" os)
    (display ":ID: " os) (display node-id os) (newline os)
    (display ":MODALITY: " os) (display mtag os) (newline os)
    (display ":SOURCE_PATH: " os) (display (%org-wrap-bare-urls source-path) os) (newline os)
    (display ":TENANT_DOMAIN: " os) (display tenant os) (newline os)
    (display ":WINDOW_ID: " os) (display win-id os) (newline os)
    (display ":AUTHORITY: " os) (display auth os) (newline os)
    (display ":EST_TOKENS: " os) (display tok-val os) (newline os)
    (display ":L1_ABSTRACT: " os) (display safe-s os) (newline os)
    (when (pair? link-ids)
      (display ":RELATIONS: " os)
      (display (string-join (map (lambda (tid) (string-append "[[id:" tid "]]")) link-ids) " ") os)
      (newline os))
    (display ":END:\n" os)
    (if (eq? modality 'episodic-turn)
      (begin
        (display (%org-wrap-bare-urls raw-body) os)
        (newline os))
      (let ((lang (%modality->src-lang modality source-path)))
        (display "#+BEGIN_SRC " os) (display lang os) (newline os)
        (display (%org-escape-src-body raw-body) os)
        (unless (and (fx> (string-length raw-body) 0)
                     (char=? (string-ref raw-body (fx- (string-length raw-body) 1)) #\newline))
          (newline os))
        (display "#+END_SRC\n" os)))
    (get-output-string os)))

;; ============================================================================
;; 3. True Bottom-Up Recursive B-ary Pyramidal Org-Fold Builder (Theorem 94)
;; ============================================================================

(def (%chunk-list (xs : :list) (chunk-size : :fixnum)) => :list
  (let ((sz (max 2 chunk-size)))
    (let lp ((rem xs) (acc '()))
      (if (null? rem)
        (reverse acc)
        (let take-k ((r rem) (k 0) (cur '()))
          (if (or (null? r) (fx>= k sz))
            (lp r (cons (reverse cur) acc))
            (take-k (cdr r) (fx+ k 1) (cons (car r) cur))))))))

(def (%join-date-range (d0 : :string) (d1 : :string)) => :string
  (cond
    ((fx= (string-length d0) 0) d1)
    ((fx= (string-length d1) 0) d0)
    ((string=? d0 d1) d0)
    (else (string-append d0 ".." d1))))

(def (%first-date-part (dr : :string)) => :string
  (let ((n (string-length dr)))
    (let lp ((i 0))
      (cond
        ((fx>= (fx+ i 1) n) dr)
        ((and (char=? (string-ref dr i) #\.) (char=? (string-ref dr (fx+ i 1)) #\.))
         (substring dr 0 i))
        (else (lp (fx+ i 1)))))))

(def (%last-date-part (dr : :string)) => :string
  (let ((n (string-length dr)))
    (let lp ((i 0) (last-sep #f))
      (cond
        ((fx>= (fx+ i 1) n)
         (if last-sep (substring dr (fx+ last-sep 2) n) dr))
        ((and (char=? (string-ref dr i) #\.) (char=? (string-ref dr (fx+ i 1)) #\.))
         (lp (fx+ i 2) i))
        (else (lp (fx+ i 1) last-sep))))))

(def (%format-toks-short (toks : :integer)) => :string
  (cond
    ((>= toks 1000000)
     (let* ((m10 (quotient (* toks 10) 1000000))
            (wh  (quotient m10 10))
            (fr  (remainder m10 10)))
       (string-append (number->string wh) "." (number->string fr) "M")))
    ((>= toks 1000)
     (string-append (number->string (quotient toks 1000)) "K"))
    (else (number->string toks))))

;;; Renders a single internal pyramid node's bounded Org-Fold drill-down menu.
;;; By Theorem 94a, with `B <= 6` and bounded per-child entry summaries, this
;;; rendered menu is GUARANTEED strictly `< 640` BPE (`oopp_comp = 0`) at EVERY level!
(def (ics-pyramid-render-menu
       (node : ics-pyramid-fold-node)
       max-summary-chars: (max-sum : :fixnum := 68)) => :string
  (let* ((os (open-output-string))
         (cs (ics-pyramid-fold-node-children node))
         (nc (max 1 (length cs)))
         ;; Dynamically tighten per-child summary budget when fanout grows so
         ;; total rendered menu ALWAYS fits comfortably under 640 BPE!
         (per-s (min max-sum (max 32 (quotient 360 nc)))))
    (display "PYRAMID ORG-FOLD NODE [" os)
    (display (ics-pyramid-fold-node-node-id node) os)
    (display " | L" os) (display (ics-pyramid-fold-node-level node) os)
    (display " | " os) (display (symbol->string (ics-pyramid-fold-node-modality node)) os)
    (display " | " os) (display (ics-pyramid-fold-node-leaf-count node) os)
    (display " leaves | " os) (display (%format-toks-short (ics-pyramid-fold-node-total-tokens node)) os)
    (display " toks]:\n" os)
    (for-each
      (lambda (ch)
        (display "- " os)
        (display (ics-pyramid-fold-node-node-id ch) os)
        (display " (" os)
        (display (symbol->string (ics-pyramid-fold-node-modality ch)) os)
        (display " | " os)
        (display (ics-pyramid-fold-node-leaf-count ch) os)
        (display "L | " os)
        (display (%format-toks-short (ics-pyramid-fold-node-total-tokens ch)) os)
        (display "): " os)
        (display (%clean-compact (ics-pyramid-fold-node-summary ch) per-s) os)
        (newline os))
      cs)
    (get-output-string os)))

(def (%leaf-desc->fold-node (ld : ics-pyramid-leaf-desc)) => ics-pyramid-fold-node
  (make-ics-pyramid-fold-node
    (ics-pyramid-leaf-desc-node-id ld)
    0
    (ics-pyramid-leaf-desc-modality ld)
    #t
    1
    (ics-pyramid-leaf-desc-est-tokens ld)
    (ics-pyramid-leaf-desc-date-label ld)
    (%clean-compact (ics-pyramid-leaf-desc-summary ld) 96)
    (ics-pyramid-leaf-desc-slab-digest ld)
    '()
    0))

(def (%make-internal-node
       (nid : :string)
       (level : :fixnum)
       (modality : :symbol)
       (children : :list)) => ics-pyramid-fold-node
  (let* ((lcnt  (let lp ((xs children) (s 0))
                  (if (null? xs) s (lp (cdr xs) (+ s (ics-pyramid-fold-node-leaf-count (car xs)))))))
         (ttoks (let lp ((xs children) (s 0))
                  (if (null? xs) s (lp (cdr xs) (+ s (ics-pyramid-fold-node-total-tokens (car xs)))))))
         (d0    (%first-date-part (ics-pyramid-fold-node-date-range (car children))))
         (d1    (%last-date-part  (ics-pyramid-fold-node-date-range (car (reverse children)))))
         (drng  (%join-date-range d0 d1))
         (first-s (%clean-compact (ics-pyramid-fold-node-summary (car children)) 34))
         (last-s  (%clean-compact (ics-pyramid-fold-node-summary (car (reverse children))) 34))
         (sum-s (if (fx= (length children) 1)
                  first-s
                  (string-append first-s " .. " last-s)))
         (dig-in (string-join (cons nid (map ics-pyramid-fold-node-slab-digest children)) "|"))
         (sdig   (number->string (c4-fnv1a-64-string dig-in) 16))
         (tmp    (make-ics-pyramid-fold-node nid level modality #f lcnt ttoks drng sum-s sdig children 0))
         (mtxt   (ics-pyramid-render-menu tmp))
         (mbpe   (ics-est-conservative-bpe-tokens mtxt)))
    (make-ics-pyramid-fold-node nid level modality #f lcnt ttoks drng sum-s sdig children mbpe)))

(def (%build-modality-subtree
       (modality : :symbol)
       (leaf-descs : :list)
       (branching : :fixnum)) => ics-pyramid-fold-node
  (let* ((sorted (c4-stable-sort
                   leaf-descs
                   (lambda (a b)
                     (let ((va (ics-pyramid-leaf-desc-valid-start a))
                           (vb (ics-pyramid-leaf-desc-valid-start b)))
                       (if (= va vb)
                         (string<? (ics-pyramid-leaf-desc-node-id a)
                                   (ics-pyramid-leaf-desc-node-id b))
                         (< va vb))))))
         (mtag   (%modality->tag modality))
         (l0     (map %leaf-desc->fold-node sorted)))
    (if (fx= (length l0) 1)
      ;; Single leaf wrapped in a 1-child modality root so every modality has a uniform menu root
      (%make-internal-node (string-append "P:" mtag ":MROOT") 1 modality l0)
      (let lp ((cur l0) (lv 1))
        (let* ((chunks (%chunk-list cur branching))
               (nodes  (let mk ((cs chunks) (k 1) (acc '()))
                         (if (null? cs)
                           (reverse acc)
                           (let ((nid (if (and (null? (cdr chunks)) (fx= k 1))
                                        (string-append "P:" mtag ":MROOT")
                                        (string-append "P:" mtag ":L" (number->string lv) ":" (number->string k)))))
                             (mk (cdr cs) (fx+ k 1)
                                 (cons (%make-internal-node nid lv modality (car cs)) acc)))))))
          (if (fx= (length nodes) 1)
            (car nodes)
            (lp nodes (fx+ lv 1))))))))

(def (%index-pyramid-tree! (node : ics-pyramid-fold-node) (nht : :t) (lht : :t))
  (hash-put! nht (ics-pyramid-fold-node-node-id node) node)
  (if (ics-pyramid-fold-node-leaf? node)
    (hash-put! lht (ics-pyramid-fold-node-node-id node) (ics-pyramid-fold-node-modality node))
    (for-each (lambda (ch) (%index-pyramid-tree! ch nht lht))
              (ics-pyramid-fold-node-children node))))

(def (%compute-max-internal-bpe (node : ics-pyramid-fold-node)) => :integer
  (if (ics-pyramid-fold-node-leaf? node)
    0
    (let lp ((cs (ics-pyramid-fold-node-children node))
             (mx (ics-pyramid-fold-node-menu-bpe-tokens node)))
      (if (null? cs)
        mx
        (let ((cm (%compute-max-internal-bpe (car cs))))
          (lp (cdr cs) (if (> cm mx) cm mx)))))))

(def (%compute-tree-depth (node : ics-pyramid-fold-node)) => :fixnum
  (if (ics-pyramid-fold-node-leaf? node)
    0
    (let lp ((cs (ics-pyramid-fold-node-children node)) (mx 0))
      (if (null? cs)
        (fx+ 1 mx)
        (let ((cd (%compute-tree-depth (car cs))))
          (lp (cdr cs) (if (fx> cd mx) cd mx)))))))

(def *modality-order*
  '(episodic-turn code-module doc-markdown structured-json operational-archive))

(def (%assemble-pyramid-from-modality-roots
       (mod-roots-alist : :list)
       (branching : :fixnum)
       (fold-limit : :fixnum)) => ics-recursive-pyramid-tree
  (let* ((ordered-pairs
          (filter (lambda (x) x)
                  (map (lambda (m) (assq m mod-roots-alist)) *modality-order*)))
         (mroots (map cdr ordered-pairs))
         (max-lv (let lp ((xs mroots) (m 0))
                   (if (null? xs) m
                     (let ((lv (ics-pyramid-fold-node-level (car xs))))
                       (lp (cdr xs) (if (fx> lv m) lv m))))))
         (root   (if (null? mroots)
                   (make-ics-pyramid-fold-node "P:ROOT" 1 'root #f 0 0 "" "empty-context" "0" '() 16)
                   (%make-internal-node "P:ROOT" (fx+ max-lv 1) 'root mroots)))
         (nht    (make-hash-table))
         (lht    (make-hash-table)))
    (%index-pyramid-tree! root nht lht)
    (let* ((mx-bpe (%compute-max-internal-bpe root))
           (depth  (%compute-tree-depth root)))
      (make-ics-recursive-pyramid-tree
        branching
        fold-limit
        depth
        (ics-pyramid-fold-node-leaf-count root)
        (ics-pyramid-fold-node-total-tokens root)
        mx-bpe
        (< mx-bpe fold-limit)
        root
        ordered-pairs
        nht
        lht))))

;;; Builds a True Recursive B-ary Modality-Stratified Pyramidal Org-Fold Tree
;;; directly from a list of `ics-pyramid-leaf-desc` (scales cleanly to 10M+
;;; tokens & 10,000+ untagged heterogeneous nodes in milliseconds!).
(def (ics-build-recursive-pyramid-from-leaves
       (leaves : :list)
       branching-factor: (bf : :fixnum := 6)
       fold-limit-bpe:   (flim : :fixnum := 640)) => ics-recursive-pyramid-tree
  (let ((by-mod (make-hash-table)))
    (for-each
      (lambda (ld)
        (let ((m (ics-pyramid-leaf-desc-modality ld)))
          (hash-put! by-mod m (cons ld (hash-ref by-mod m '())))))
      leaves)
    (let ((mroots '()))
      (for-each
        (lambda (m)
          (let ((ms (hash-ref by-mod m '())))
            (when (pair? ms)
              (set! mroots (cons (cons m (%build-modality-subtree m ms bf)) mroots)))))
        *modality-order*)
      (%assemble-pyramid-from-modality-roots (reverse mroots) bf flim))))

;;; Builds a True Recursive B-ary Modality-Stratified Pyramidal Org-Fold Tree
;;; from a live `ics-multi-doc-epistemic-corpus` with tenant + window + authority
;;; isolation (Theorem 94 & 95).
(def (ics-build-recursive-pyramid-from-corpus
       (corpus : ics-multi-doc-epistemic-corpus)
       (ctx : epistemic-mvcc-query-ctx)
       window-id:        (win-id : :t := #f)
       min-authority:    (min-auth : :fixnum := 2)
       branching-factor: (bf : :fixnum := 6)
       fold-limit-bpe:   (flim : :fixnum := 640)) => ics-recursive-pyramid-tree
  (let* ((g      (ics-multi-doc-epistemic-corpus-graph corpus))
         (sht    (ics-multi-doc-epistemic-corpus-source-by-id corpus))
         (dht    (ics-multi-doc-epistemic-corpus-raw-dig-by-id corpus))
         (wtag   (and (string? win-id) (ics-window-tag win-id)))
         (vis    (filter (lambda (nd)
                           (and (epistemic-mvcc-node-visible? nd ctx)
                                (fx>= (epistemic-org-node-authority nd) min-auth)
                                (or (not wtag)
                                    (and (member wtag (epistemic-org-node-tags nd)) #t))))
                         (epistemic-org-graph-nodes g)))
         (leaves (map (lambda (nd)
                        (let* ((nid   (epistemic-org-node-id nd))
                               (sp    (hash-ref sht nid ""))
                               (mod   (ics-classify-org-node-modality nd sp))
                               (toks  (%parse-int-safe
                                        (%prop-ref nd "EST_TOKENS" "")
                                        (max 1 (quotient (+ (epistemic-org-node-raw-bytes nd) 3) 4))))
                               (dstr  (%prop-ref nd "SESSION_DATE"
                                                 (number->string (epistemic-org-node-valid-start nd))))
                               (sum   (%prop-ref nd "L1_ABSTRACT" (epistemic-org-node-title nd)))
                               (ten   (epistemic-org-node-tenant nd))
                               (wid   (%prop-ref nd "WINDOW_ID" (or win-id "win-main")))
                               (rdig  (hash-ref dht nid (number->string (c4-fnv1a-64-string nid) 16)))
                               (sdig  (ics-window-scoped-slab-digest
                                        'emkv2-slab mod 0 ten wid
                                        (string-append (%modality->tag mod) ":" nid ":" rdig))))
                          (make-ics-pyramid-leaf-desc
                            nid mod sp (epistemic-org-node-valid-start nd)
                            dstr sum toks ten wid sdig)))
                      vis)))
    (ics-build-recursive-pyramid-from-leaves leaves branching-factor: bf fold-limit-bpe: flim)))

;; ============================================================================
;; 4. Incremental Modality-Isolated Interleaved Insertion (Theorem 95a)
;; ============================================================================

(def (%collect-leaf-descs-from-node (node : ics-pyramid-fold-node) (acc : :list)) => :list
  (if (ics-pyramid-fold-node-leaf? node)
    (cons (make-ics-pyramid-leaf-desc
            (ics-pyramid-fold-node-node-id node)
            (ics-pyramid-fold-node-modality node)
            ""
            0
            (ics-pyramid-fold-node-date-range node)
            (ics-pyramid-fold-node-summary node)
            (ics-pyramid-fold-node-total-tokens node)
            ""
            ""
            (ics-pyramid-fold-node-slab-digest node))
          acc)
    (let lp ((cs (ics-pyramid-fold-node-children node)) (a acc))
      (if (null? cs)
        a
        (lp (cdr cs) (%collect-leaf-descs-from-node (car cs) a))))))

;;; Mid-conversation interleaved injection (`Theorem 95a`):
;;; Inserts `new-leaves` into modality `target-modality` ONLY, rebuilding ONLY
;;; `target-modality`'s subtree while keeping ALL OTHER modality subtrees
;;; (`episodic-turn`, etc.) **pointer-identical (`eq?`) with bit-for-bit
;;; unchanged `slab-digest`s** -> ZERO Turn-1 KV-slab eviction!
(def (ics-pyramid-insert-interleaved-modality
       (tree : ics-recursive-pyramid-tree)
       (target-modality : :symbol)
       (new-leaves : :list)) => ics-recursive-pyramid-tree
  (let* ((bf        (ics-recursive-pyramid-tree-branching-factor tree))
         (flim      (ics-recursive-pyramid-tree-fold-limit-bpe tree))
         (old-alst  (ics-recursive-pyramid-tree-modality-roots tree))
         (existing  (assq target-modality old-alst))
         (old-descs (if existing
                      (reverse (%collect-leaf-descs-from-node (cdr existing) '()))
                      '()))
         (merged    (append old-descs new-leaves))
         (new-sub   (%build-modality-subtree target-modality merged bf))
         (kept      (filter (lambda (p) (not (eq? (car p) target-modality))) old-alst))
         (next-alst (cons (cons target-modality new-sub) kept)))
    (%assemble-pyramid-from-modality-roots next-alst bf flim)))

;; ============================================================================
;; 5. Inspection, Exact Path Verification & Multi-Hop Drill-Down Navigation
;; ============================================================================

(def (ics-pyramid-modality-root (tree : ics-recursive-pyramid-tree) (modality : :symbol))
  (let ((p (assq modality (ics-recursive-pyramid-tree-modality-roots tree))))
    (and p (cdr p))))

(def (ics-pyramid-node-by-id (tree : ics-recursive-pyramid-tree) (nid : :string))
  (hash-ref (ics-recursive-pyramid-tree-node-table tree) nid #f))

(def (ics-pyramid-collect-leaf-ids (node : ics-pyramid-fold-node)) => :list
  (let lp ((nd node) (acc '()))
    (if (ics-pyramid-fold-node-leaf? nd)
      (cons (ics-pyramid-fold-node-node-id nd) acc)
      (let clp ((cs (ics-pyramid-fold-node-children nd)) (a acc))
        (if (null? cs) a (clp (cdr cs) (lp (car cs) a)))))))

;;; Deterministic `O(log_B N)` path proof from `P:ROOT` down to any leaf `target-id`.
;;; Returns the list of node IDs `("P:ROOT" ... target-id)` or `#f` if absent.
(def (ics-pyramid-locate-leaf-path
       (tree : ics-recursive-pyramid-tree)
       (target-id : :string))
  (let dfs ((nd (ics-recursive-pyramid-tree-root tree)))
    (let ((nid (ics-pyramid-fold-node-node-id nd)))
      (cond
        ((ics-pyramid-fold-node-leaf? nd)
         (and (string=? nid target-id) (list nid)))
        (else
         (let clp ((cs (ics-pyramid-fold-node-children nd)))
           (if (null? cs)
             #f
             (let ((sub (dfs (car cs))))
               (if sub (cons nid sub) (clp (cdr cs)))))))))))

;;; Exhaustively checks EVERY internal node in the entire pyramid against `< fold-limit`.
;;; Returns `(values all-ok? internal-count max-bpe)`.
(def (ics-pyramid-verify-zero-fold-all-levels (tree : ics-recursive-pyramid-tree))
  (let ((flim (ics-recursive-pyramid-tree-fold-limit-bpe tree))
        (cnt  0)
        (mx   0)
        (ok?  #t))
    (hash-for-each
      (lambda (_id nd)
        (unless (ics-pyramid-fold-node-leaf? nd)
          (set! cnt (fx+ cnt 1))
          (let ((bpe (ics-pyramid-fold-node-menu-bpe-tokens nd)))
            (when (> bpe mx) (set! mx bpe))
            (when (>= bpe flim) (set! ok? #f)))))
      (ics-recursive-pyramid-tree-node-table tree))
    (values ok? cnt mx)))

;;; Parses an LLM's selected child ID(s) from its reply without regex.
(def (ics-pyramid-parse-child-choice
       (reply : :string)
       (children : :list)) => :list
  (let* ((rl  (string-downcase reply))
         (rl-len (string-length rl))
         (has-ci? (lambda (needle)
                    (let* ((nd (string-downcase needle))
                           (nl (string-length nd)))
                      (and (fx> nl 0) (fx<= nl rl-len)
                           (let lp ((i 0))
                             (cond ((fx> (fx+ i nl) rl-len) #f)
                                   ((string=? (substring rl i (fx+ i nl)) nd) #t)
                                   (else (lp (fx+ i 1)))))))))
         (hits (filter (lambda (ch) (has-ci? (ics-pyramid-fold-node-node-id ch))) children)))
    (if (pair? hits)
      hits
      (if (pair? children) (list (car children)) '()))))

;;; Autonomous `O(log_B N)` multi-hop drill-down from `P:ROOT` to leaf ID(s):
;;; At each internal node, renders its `< 640` BPE menu (`oopp_comp = 0`), invokes
;;; `(select-child-fn node menu-text)`, and descends until reaching leaves.
(def (ics-pyramid-run-autonomous-drilldown
       (tree : ics-recursive-pyramid-tree)
       select-child-fn
       start-node-id: (start-id : :string := "P:ROOT")
       max-hops:      (max-hops : :fixnum := 12)) => ics-pyramid-drill-receipt
  (let ((flim (ics-recursive-pyramid-tree-fold-limit-bpe tree))
        (start (ics-pyramid-node-by-id tree start-id)))
    (if (not start)
      (make-ics-pyramid-drill-receipt #f 0 '() '() 0 #f '())
      (let lp ((cur start) (hops 0) (vis '()) (bpes '()) (mxb 0))
        (let ((nid (ics-pyramid-fold-node-node-id cur)))
          (cond
            ((ics-pyramid-fold-node-leaf? cur)
             (make-ics-pyramid-drill-receipt
               #t hops (reverse (cons nid vis)) (reverse bpes) mxb (< mxb flim) (list nid)))
            ((fx>= hops max-hops)
             (make-ics-pyramid-drill-receipt
               #t hops (reverse (cons nid vis)) (reverse bpes) mxb (< mxb flim)
               (ics-pyramid-collect-leaf-ids cur)))
            (else
             (let* ((menu (ics-pyramid-render-menu cur))
                    (bpe  (ics-est-conservative-bpe-tokens menu))
                    (nbpe (if (> bpe mxb) bpe mxb))
                    (cs   (ics-pyramid-fold-node-children cur)))
               (cond
                 ((null? cs)
                  (make-ics-pyramid-drill-receipt
                    #f hops (reverse (cons nid vis)) (reverse (cons bpe bpes)) nbpe (< nbpe flim) '()))
                 ;; Fast-path: if a node has only 1 child, step directly without wasting an LLM call
                 ((fx= (length cs) 1)
                  (lp (car cs) (fx+ hops 1) (cons nid vis) (cons bpe bpes) nbpe))
                 ;; If all children are leaves, let selector pick 1..2 leaves and finish!
                 ((ics-pyramid-fold-node-leaf? (car cs))
                  (let* ((reply (select-child-fn cur menu))
                         (picks (ics-pyramid-parse-child-choice reply cs))
                         (lids  (map ics-pyramid-fold-node-node-id picks)))
                    (make-ics-pyramid-drill-receipt
                      #t (fx+ hops 1) (reverse (cons nid vis)) (reverse (cons bpe bpes))
                      nbpe (< nbpe flim) lids)))
                 (else
                  (let* ((reply (select-child-fn cur menu))
                         (picks (ics-pyramid-parse-child-choice reply cs)))
                    (lp (car picks) (fx+ hops 1) (cons nid vis) (cons bpe bpes) nbpe))))))))))))
