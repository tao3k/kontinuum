;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
;;;
;;; Constitutional Law 9 — Hierarchical Org-Elements Adaptive S-Expression Searcher,
;;; Surgical Folded-Tree × Lateral-Bridge Materializer, & Tri-Modal Epistemic MVCC
;;; `EMUU-KV` Slab Tagger (`org-elements-sexpr-search.ss`):
;;;   - Extracts ALL nested Org CST headlines (`level = 1, 2, 3, ...`) with exact
;;;     parent/subtree lineage and non-overlapping own UTF-8 byte spans from a
;;;     single-pass `org-scan-projection-document` scan (reusing `agentic-ai-lab`
;;;     directly, ZERO regex prose parsing, ZERO `eval`, ZERO hardcoded domains!).
;;;   - Unifies hierarchical tree structure + cross-subtree lateral edges
;;;     (`:CONTRADICTS:`, `:SUPERSEDES:`, `:CAUSES:`, `:SUPPORTS:`, `:AFTER:`,
;;;     `:DEPENDS_ON:`, `:PREMISE_IDS:`, `:ACTIVE_DEFEATERS:`, `BABEL_VAR/NOWEB/CALL`)
;;;     with `reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock`.
;;;   - Materializes Law 9 Surgical Folded-Tree × Lateral-Bridge `ics-org-element-section-spec`
;;;     projections:
;;;       * Excises `RETRACTED_SUPERSEDED` / out-of-window / cross-tenant / foreign-branch
;;;         nodes BEFORE tokenization & `EMUU-KV` mounting (`Theorem LM-2a`),
;;;       * Lifts ONLY exact MVCC-visible lateral witness leaves (`L2` / `L3`) across
;;;         folded subtrees while keeping unrelated foreign siblings strictly folded at `L1`
;;;         (`Theorem LM-1a/1b`, `projectedBytes <= rawBytes`, `extraLlmCalls = 0`),
;;;       * Emits injective MVCC-tagged `EMUU-KV` slab digests so `EPHEMERAL_WHATIF`
;;;         branches inherit `COMMITTED` base slabs zero-copy while isolating speculative
;;;         deltas (`Theorem LM-2b`),
;;;       * Pins ALL `L2`/`L3` surgical lateral witnesses into physical `CertifiedSuper32`
;;;         `anchor_mask` (`Theorem LM-1b`),
;;;       * Computes unified Tree + Lateral `O(blast_radius)` `DRed` (`Theorem LM-2c`).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def .ref .slot? object?)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string
                 c4-stable-sort)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-bridge
        "./org-contract-bridge.ss"
        "./org-babel-graph.ss"
        "./org-babel-gql-compressor.ss"
        "./org-temporal-memory-dsl.ss")

(export
  (import: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock)
  (import: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-world-bridge)
  (struct-out ics-org-sexpr-extracted-doc)
  (struct-out ics-org-sexpr-interlock-receipt)
  ics-mvcc-tagged-slab-digest
  ics-extract-org-epistemic-graph-from-scanned
  ics-extract-org-epistemic-graph
  ics-project-org-sexpr-mvcc-interlock
  ics-org-sexpr-unified-dred-blast-radius)

;; ============================================================================
;; 1. Records & Injective Tri-Modal MVCC `EMUU-KV` Slab Digest (`Theorem LM-2b`)
;; ============================================================================

;; Full single-pass CST extraction carrying both `epistemic-org-graph` (for
;; `reasoning/temporal-causality`) and own non-overlapping byte spans / stripped
;; texts (for surgical `L1/L2/L3` materialization).
(defstruct ics-org-sexpr-extracted-doc
  ((source-path     : :string)
   (scanned         : :t)
   (epistemic-graph : epistemic-org-graph)
   (babel-graph     : ics-org-babel-graph)
   (own-span-by-id  : :t)     ;; hash-table `id -> (own-start . own-end)`
   (raw-text-by-id  : :t)     ;; hash-table `id -> stripped canonical own CST text`
   (raw-dig-by-id   : :t)     ;; hash-table `id -> semantic FNV-64 raw digest`
   (c4-rank-by-id   : :t))    ;; hash-table `id -> fixnum`
  transparent: #t
  final: #t)

;; Immutable end-to-end Law 9 Surgical Interlock projection receipt.
(defstruct ics-org-sexpr-interlock-receipt
  ((admitted?               : :boolean)
   (reason                  : :symbol)
   (bridge-plan             : epistemic-surgical-bridge-plan)
   (projected-specs         : :list)     ;; visible `ics-org-element-section-spec` (`excised` omitted!)
   (committed-base-ids      : :list)     ;; IDs whose slab keys are `committed/branch=0` (zero-copy!)
   (whatif-delta-ids        : :list)     ;; IDs whose slab keys are `ephemeral-whatif/branch=B`
   (excised-ids             : :list)     ;; MVCC-excised IDs (`0` tokens emitted!)
   (lateral-witness-ids     : :list)
   (folded-sibling-ids      : :list)
   (super32-anchor-ids      : :list)
   (mcone-antichain-waves   : :list)
   (raw-bytes               : :fixnum)
   (compressed-bytes        : :fixnum)
   (compression-ratio-x     : :flonum)
   (extra-llm-calls         : :fixnum)   ;; ALWAYS `0`
   (causal-receipt-opt      : :t)        ;; `#f` or `epistemic-causal-projection-receipt`
   (belief-branch-opt       : :t)        ;; `#f` or `belief-branch` (when `active-branch > 0`)
   (extracted-doc           : ics-org-sexpr-extracted-doc))
  transparent: #t
  final: #t)

;; Injective Tri-Modal MVCC `EMUU-KV` slab digest (`Theorem LM-2b`):
;;   - `COMMITTED` nodes ALWAYS get `committed|0|<tenant>` so `EPHEMERAL_WHATIF`
;;     branches share `COMMITTED` `EMUU-KV` base slabs **zero-copy**!
;;   - `EPHEMERAL_WHATIF` nodes get `ephemeral-whatif|<branchId>|<tenant>` so they
;;     NEVER alias `COMMITTED` or any sibling branch!
(def (ics-mvcc-tagged-slab-digest
       (tier : :symbol)
       (mode : :symbol)
       (branch-id : :fixnum)
       (tenant-opt : :t)
       (tx : :string)) => :string
  (let* ((eff-branch (if (eq? mode +EPISTEMIC-MODE-COMMITTED+) 0 branch-id))
         (t-str      (if (string? tenant-opt) tenant-opt "*"))
         (key        (string-append (symbol->string tier) "|"
                                    (symbol->string mode) "|"
                                    (number->string eff-branch) "|"
                                    t-str "|" tx)))
    (number->string (c4-fnv1a-64-string key))))

;; ============================================================================
;; 2. Pure Property & Fact Parsers (ZERO Regex, ZERO Hardcoded Domains)
;; ============================================================================

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key))
       (cdar xs))
      (else (lp (cdr xs))))))

(def (%split-ids (raw : :t)) => :list
  (if (not (string? raw))
    '()
    (let ((acc '()))
      (for-each
        (lambda (tok)
          (for-each
            (lambda (sub)
              (let ((s (string-trim sub)))
                (when (fx> (string-length s) 0)
                  (set! acc (cons s acc)))))
            (string-split tok #\,)))
        (string-split (string-trim raw) #\space))
      (reverse acc))))

(def (%parse-int (raw : :t) (default : :fixnum)) => :fixnum
  (if (not (string? raw))
    default
    (let ((n (string->number (string-trim raw))))
      (if (fixnum? n) n default))))

;; Extract native Org-mode `OrgPlanning` timestamps (`SCHEDULED`, `DEADLINE`, `CLOSED`
;; plus `<start>--<end>` active ranges) into exact chronological `YYYYMMDDHHMM` fixnums!
(def (%ts-obj->start-and-end ts-obj)
  (if (not ts-obj)
    (values #f #f)
    (let* ((ys (.ref ts-obj 'years))
           (ms (.ref ts-obj 'months))
           (ds (.ref ts-obj 'days))
           (hs (.ref ts-obj 'hours))
           (ns (.ref ts-obj 'minutes))
           (rng? (.ref ts-obj 'has-range?))
           (y0 (and (pair? ys) (string->number (car ys))))
           (m0 (and (pair? ms) (string->number (car ms))))
           (d0 (and (pair? ds) (string->number (car ds))))
           (h0 (if (pair? hs) (or (string->number (car hs)) 0) 0))
           (n0 (if (pair? ns) (or (string->number (car ns)) 0) 0))
           (t0 (and (fixnum? y0) (fixnum? m0) (fixnum? d0)
                    (epistemic-org-timestamp-parts->vt y0 m0 d0 h0 n0)))
           (t1 (if (and rng? (pair? ys) (pair? (cdr ys)) (pair? ms) (pair? (cdr ms)) (pair? ds) (pair? (cdr ds)))
                 (let ((y1 (string->number (cadr ys)))
                       (m1 (string->number (cadr ms)))
                       (d1 (string->number (cadr ds)))
                       (h1 (if (and (pair? hs) (pair? (cdr hs))) (or (string->number (cadr hs)) 0) 0))
                       (n1 (if (and (pair? ns) (pair? (cdr ns))) (or (string->number (cadr ns)) 0) 0)))
                   (and (fixnum? y1) (fixnum? m1) (fixnum? d1)
                        (epistemic-org-timestamp-parts->vt y1 m1 d1 h1 n1)))
                 #f)))
      (values t0 t1))))

(def (%extract-org-planning-coords planning-obj)
  (if (not planning-obj)
    (values #f #f #f #f)
    (let ((keys (.ref planning-obj 'keys))
          (tss  (.ref planning-obj 'timestamps))
          (sched-s #f) (sched-e #f) (dead-e #f) (closed-t #f))
      (let lp ((ks keys) (ts tss))
        (when (and (pair? ks) (pair? ts))
          (let ((k (car ks)))
            (let-values (((t0 t1) (%ts-obj->start-and-end (car ts))))
              (when (and (string? k) t0)
                (cond
                  ((string-ci=? k "SCHEDULED")
                   (set! sched-s t0)
                   (when t1 (set! sched-e t1)))
                  ((string-ci=? k "DEADLINE")
                   (set! dead-e t0))
                  ((string-ci=? k "CLOSED")
                   (set! closed-t t0))))))
          (lp (cdr ks) (cdr ts))))
      (values sched-s sched-e dead-e closed-t))))

;; Derive tenant from native Org hierarchical `:tenant_<name>:` tag (`Theorem ME-5c`).
(def (%extract-tenant-from-tags (tags : :list))
  (let lp ((xs tags))
    (if (null? xs)
      #f
      (let ((t (car xs)))
        (if (and (string? t)
                 (fx> (string-length t) 7)
                 (string-ci=? (substring t 0 7) "tenant_"))
          (substring t 7 (string-length t))
          (lp (cdr xs)))))))

(def (%parse-epistemic-mode (raw : :t) (default : :symbol)) => :symbol
  (if (not (string? raw))
    default
    (let ((s (string-downcase (string-trim raw))))
      (cond
        ((or (string=? s "committed") (string=? s "active"))
         +EPISTEMIC-MODE-COMMITTED+)
        ((or (string=? s "ephemeral-whatif") (string=? s "ephemeral") (string=? s "what-if") (string=? s "whatif"))
         +EPISTEMIC-MODE-EPHEMERAL-WHATIF+)
        ((or (string=? s "retracted-superseded") (string=? s "retracted") (string=? s "superseded"))
         +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+)
        (else default)))))

(def (%parse-authority (raw : :t) (default : :fixnum)) => :fixnum
  (if (not (string? raw))
    default
    (let* ((s (string-downcase (string-trim raw)))
           (n (string->number s)))
      (cond
        ((and (fixnum? n) (fx>= n 0) (fx<= n 3)) n)
        ((string=? s "system-telemetry") +AUTHORITY-SYSTEM-TELEMETRY+)
        ((string=? s "signed-policy") +AUTHORITY-SIGNED-POLICY+)
        ((string=? s "distilled-rule") +AUTHORITY-DISTILLED-RULE+)
        ((string=? s "nl-lifter-hypothesis") +AUTHORITY-NL-LIFTER+)
        (else default)))))

;; Parse structured `:FACT:` entries (`"subj pred val"` or semicolon-separated
;; `"s1 p1 v1; s2 p2 v2"`), converting numeric values automatically.
(def (%parse-fact-val (tok : :string))
  (let ((n (string->number tok)))
    (cond
      ((number? n) n)
      ((string-ci=? tok "true") 'true)
      ((string-ci=? tok "false") 'false)
      ((string-ci=? tok "unknown") 'unknown)
      (else (string->symbol tok)))))

(def (%parse-fact-bindings (props : :list)) => :list
  (let ((acc '()))
    (for-each
      (lambda (pr)
        (when (and (pair? pr) (string? (car pr)) (string? (cdr pr))
                   (or (string-ci=? (car pr) "FACT")
                       (string-ci=? (car pr) "CAUSAL_FACT")))
          (for-each
            (lambda (clause)
              (let ((toks (filter (lambda (t) (fx> (string-length t) 0))
                                  (string-split (string-trim clause) #\space))))
                (when (fx>= (length toks) 3)
                  (let* ((subj (string->symbol (car toks)))
                         (pred (string->symbol (cadr toks)))
                         (vraw (string-join (cddr toks) " "))
                         (val  (%parse-fact-val vraw)))
                    (set! acc (cons (list subj pred val) acc))))))
            (string-split (cdr pr) #\;))))
      props)
    (reverse acc)))

(def (%format-l1-folded-stub (id : :string) (subtree-id : :string) (level : :fixnum) (title : :string)) => :string
  (let* ((stars (make-string (fxmax 1 (fxmin 6 level)) #\*))
         (line  (string-append stars " [L1-FOLDED " id "@" subtree-id "] " title "\n")))
    line))

;; ============================================================================
;; 3. Single-Pass Hierarchical Org CST -> `ics-org-sexpr-extracted-doc`
;; ============================================================================

;; Extracts EVERY headline (`level = 1, 2, 3, ...`) with exact parent/subtree lineage,
;; non-overlapping own body span `[h.start .. first-child.start)` (stripping `:EMUU_META_*:`
;; so metadata adds `0` prompt tokens!), Tri-Modal MVCC attributes, ALL lateral edges,
;; and `Org-Babel` `BABEL_VAR/NOWEB/CALL` edges!
(def (ics-extract-org-epistemic-graph-from-scanned
       scanned
       (source-path : :string := "session/inline.org")
       babel-graph-opt: (babel-graph-opt #f)) => ics-org-sexpr-extracted-doc
  (let* ((bytes     (.ref scanned 'bytes))
         (headlines (.ref scanned 'headlines))
         (meta-vec  (ics-org-precompute-emmu-meta-strip-spans scanned))
         (has-babel?
          (or (pair? (.ref scanned 'src-blocks))
              (let lp ((ks (.ref scanned 'keywords)))
                (and (pair? ks)
                     (let ((k (.ref (car ks) 'key)))
                       (or (and (string? k)
                                (or (string-ci=? k "CALL")
                                    (string-ci=? k "NAME")
                                    (string-ci=? k "TBLNAME")))
                           (lp (cdr ks))))))))
         (bgraph    (or babel-graph-opt
                        (ics-extract-org-babel-graph
                          (list (cons source-path scanned))
                          (if has-babel?
                            (ics-extract-org-element-sections-from-scanned scanned source-path)
                            '()))))
         (cst-id->sec-id (make-hash-table))
         (cst-id->level  (make-hash-table))
         (cst-id->parent (make-hash-table))
         (first-child-start (make-hash-table))
         (hl-records '()))
    ;; Pass 1: assign deterministic `:ID:` for every CST headline & find first child start
    (let lp ((xs headlines) (idx 0))
      (when (pair? xs)
        (let* ((h     (car xs))
               (cid   (.ref h 'id))
               (pcid  (.ref h 'parent-headline-id))
               (lv    (.ref h 'level))
               (hs    (.ref h 'start))
               (he    (.ref h 'end))
               (props (.ref h 'properties))
               (sid   (or (%prop-ci props "ID")
                          (string-append "org-hl-" (number->string idx)))))
          (hash-put! cst-id->sec-id cid sid)
          (hash-put! cst-id->level cid lv)
          (hash-put! cst-id->parent cid pcid)
          (when pcid
            (let ((prev (hash-ref first-child-start pcid #f)))
              (when (or (not prev) (fx< hs prev))
                (hash-put! first-child-start pcid hs))))
          (set! hl-records (cons (vector h cid pcid lv hs he sid props) hl-records))
          (lp (cdr xs) (fx+ idx 1)))))
    (let* ((ordered-hls (reverse hl-records))
           ;; Index Babel blocks by owning span (`h.start <= blk.byte-start < own-end`)
           (bblocks     (ics-org-babel-graph-blocks bgraph))
           (any-stratum?
            (let lp ((xs ordered-hls))
              (and (pair? xs)
                   (or (and (%prop-ci (vector-ref (car xs) 7) "EMUU_STRATUM") #t)
                       (lp (cdr xs))))))
           (own-span-ht (make-hash-table))
           (raw-text-ht (make-hash-table))
           (raw-dig-ht  (make-hash-table))
           (c4-rank-ht  (make-hash-table))
           (node-ht     (make-hash-table))
           (nodes-rev   '())
           (edges-rev   '()))
      ;; Resolve root level-1 subtree ID by walking `cst-id->parent`
      (def (resolve-subtree-id cid)
        (let lp ((cur cid) (guard 0))
          (let ((p (hash-ref cst-id->parent cur #f)))
            (if (or (not p) (fx> guard 64))
              (hash-ref cst-id->sec-id cur "root")
              (lp p (fx+ guard 1))))))
      ;; Pass 2: build `epistemic-org-node` for every headline (parent precedes children in document order)
      (let lp ((xs ordered-hls) (idx 0))
        (when (pair? xs)
          (let* ((rec    (car xs))
                 (h      (vector-ref rec 0))
                 (cid    (vector-ref rec 1))
                 (pcid   (vector-ref rec 2))
                 (lv     (vector-ref rec 3))
                 (hs     (vector-ref rec 4))
                 (he     (vector-ref rec 5))
                 (sid    (vector-ref rec 6))
                 (props  (vector-ref rec 7))
                 (pid    (and pcid (hash-ref cst-id->sec-id pcid #f)))
                 (pnode  (and pid (hash-ref node-ht pid #f)))
                 (subid  (resolve-subtree-id cid))
                 (child0 (hash-ref first-child-start cid #f))
                 (own-e  (if (and child0 (fx> child0 hs) (fx<= child0 he)) child0 he))
                 (msp    (ics-org-emmu-meta-strip-spans-in-range meta-vec hs own-e))
                 (tx     (ics-canonicalize-org-section-sep
                           (ics-org-slice-stripping-emmu-meta bytes hs own-e msp)))
                 (raw-b  (u8vector-length (string->utf8 tx)))
                 (title  (.ref h 'title))
                 (l1-str (%format-l1-folded-stub sid subid lv title))
                 (l1-b   (fxmin raw-b (u8vector-length (string->utf8 l1-str))))
                 (st-raw (%prop-ci props "EMUU_STRATUM"))
                 (stratum (cond
                            (st-raw (%parse-int st-raw 1))
                            (any-stratum? 1)
                            ((and (fx= idx 0) (fx= lv 1)) 0)
                            (else 1)))
                 (c4-rk  (%parse-int (%prop-ci props "C4_RANK") stratum))
                 ;; Native Org-mode headline Status (`todo-keyword`/`todo-type`),
                 ;; Priority Cookie (`[#A]`/`[#B]`/`[#C]`), Planning Timestamps
                 ;; (`SCHEDULED`/`DEADLINE`/`CLOSED`), and Hierarchical Tag Inheritance!
                 (todo-kw (.ref h 'todo-keyword))
                 (todo-tp (.ref h 'todo-type))
                 (prio    (.ref h 'priority))
                 (plan    (.ref h 'planning))
                 (p-mode (if pnode (epistemic-org-node-epistemic-mode pnode) +EPISTEMIC-MODE-COMMITTED+))
                 (p-br   (if pnode (epistemic-org-node-branch-id pnode) 0))
                 (p-ten  (if pnode (epistemic-org-node-tenant pnode) #f))
                 (p-tags (if pnode (epistemic-org-node-tags pnode) '()))
                 (own-tags (let* ((ts (.ref h 'tags))
                                  (base (if (list? ts) ts '()))
                                  (enr  (%split-ids (%prop-ci props "ENRICHED_TAGS"))))
                             (if (null? enr) base (ics-babel-dedup-strings (append base enr)))))
                 ;; Theorem ME-5c: Native Org hierarchical tag inheritance (`parentTags ++ ownTags`)!
                 (tags   (ics-babel-dedup-strings (append p-tags own-tags)))
                 (done?  (and (string? todo-tp) (string-ci=? todo-tp "done")))
                 (has-defeat-out? (or (%prop-ci props "RESOLVES") (%prop-ci props "RECTIFIES")))
                 (br-id  (let ((b-raw (%prop-ci props "MVCC_BRANCH")))
                           (if b-raw (%parse-int b-raw p-br) p-br)))
                 (tenant (or (%prop-ci props "TENANT_DOMAIN")
                             (%extract-tenant-from-tags tags)
                             p-ten))
                 (eff-props
                  (let ((ep props))
                    (when (string? todo-kw)
                      (set! ep (cons (cons "ORG_TODO_KEYWORD" todo-kw) ep)))
                    (when (string? todo-tp)
                      (set! ep (cons (cons "ORG_TODO_TYPE" todo-tp) ep)))
                    (when (string? prio)
                      (set! ep (cons (cons "ORG_PRIORITY" prio) ep)))
                    ep)))
            (let-values (((sched-s sched-e dead-e closed-t) (%extract-org-planning-coords plan)))
              (let* ((max-vt 999912312359)
                     (mode   (let ((m-raw (%prop-ci props "EPISTEMIC_MODE")))
                               (cond
                                 (m-raw (%parse-epistemic-mode m-raw p-mode))
                                 ;; Native Org `DONE`/`OBSOLETE`/`CANCELLED` without a `CLOSED:` timestamp
                                 ;; (and not an active `:RESOLVES:`/`:RECTIFIES:` record) is immediately retired!
                                 ((and done? (not closed-t) (not has-defeat-out?))
                                  +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+)
                                 (else p-mode))))
                     (vf-raw (%prop-ci props "VALID_FROM"))
                     (vt-raw (%prop-ci props "VALID_TO"))
                     (tx-raw (%prop-ci props "TX_TIME"))
                     (v-from (cond
                               (vf-raw (%parse-int vf-raw 0))
                               (sched-s sched-s)
                               (pnode (epistemic-org-node-valid-start pnode))
                               (else 0)))
                     (v-to0  (cond
                               (vt-raw (%parse-int vt-raw max-vt))
                               (pnode (epistemic-org-node-valid-end pnode))
                               (else max-vt)))
                     (v-to1  (if sched-e (fxmin v-to0 sched-e) v-to0))
                     ;; Theorem ME-5b: Native Org `DEADLINE` auto-expires temporary memory at `vt >= deadline`!
                     (v-to2  (if dead-e (fxmin v-to1 dead-e) v-to1))
                     ;; Theorem ME-5b: Native Org `DONE` + `CLOSED: [t_c]` keeps `vt < t_c` verbatim for
                     ;; bitemporal time-travel and retires headline at `vt >= t_c`!
                     (v-to   (if (and done? closed-t (not has-defeat-out?))
                               (fxmin v-to2 closed-t)
                               v-to2))
                     (tx-t   (cond
                               (tx-raw (%parse-int tx-raw 0))
                               ((and (not done?) closed-t) closed-t)
                               (sched-s sched-s)
                               (pnode (epistemic-org-node-tx-time pnode))
                               (else 0)))
                     ;; Theorem ME-5a: Native Org Priority Cookie `[#A/#B/#C/#D]` -> Authority Lattice!
                     (auth-raw (%prop-ci props "AUTHORITY"))
                     (auth   (cond
                               (auth-raw (%parse-authority auth-raw +AUTHORITY-SIGNED-POLICY+))
                               ((string? prio) (epistemic-org-priority->authority prio))
                               ((eq? mode +EPISTEMIC-MODE-EPHEMERAL-WHATIF+) +AUTHORITY-NL-LIFTER+)
                               (else +AUTHORITY-SIGNED-POLICY+)))
                     (metas  (filter (lambda (pr) (and (pair? pr) (ics-org-emmu-meta-key? (car pr)))) props))
                     (own-blks (if (null? bblocks)
                                 '()
                                 (filter (lambda (b)
                                           (let ((bs (ics-org-babel-block-byte-start b)))
                                             (and (fx>= bs hs) (fx< bs own-e))))
                                         bblocks)))
                     (blangs (ics-babel-dedup-strings (map ics-org-babel-block-language own-blks)))
                     (bnames (ics-babel-dedup-strings (map ics-org-babel-block-name own-blks)))
                     (all-mat? (let check ((bs own-blks))
                                 (or (null? bs)
                                     (and (ics-org-babel-block-has-results? (car bs))
                                          (check (cdr bs))))))
                     (l2-b   (if (and (pair? own-blks) all-mat?)
                               (fxmax l1-b (fxquotient raw-b 2))
                               raw-b))
                     (facts  (%parse-fact-bindings props))
                     (rdg    (number->string (c4-fnv1a-64-string tx)))
                     (node   (make-epistemic-org-node
                               sid pid subid lv stratum title tags eff-props metas
                               blangs bnames all-mat? mode br-id v-from v-to tx-t auth tenant
                               raw-b (fxmin raw-b l2-b) l1-b facts)))
                (hash-put! own-span-ht sid (cons hs own-e))
                (hash-put! raw-text-ht sid tx)
                (hash-put! raw-dig-ht sid rdg)
                (hash-put! c4-rank-ht sid c4-rk)
                (hash-put! node-ht sid node)
                (set! nodes-rev (cons node nodes-rev))
                ;; Collect lateral edges declared on this headline's `:PROPERTIES:`
                (let ((emit-edges!
                       (lambda (prop-key rel reverse-dir?)
                         (for-each
                           (lambda (other-id)
                             (let ((src (if reverse-dir? other-id sid))
                                   (dst (if reverse-dir? sid other-id)))
                               (set! edges-rev
                                 (cons (make-epistemic-lateral-edge
                                         src dst rel mode br-id v-from v-to tx-t)
                                       edges-rev))))
                           (%split-ids (%prop-ci props prop-key))))))
                  ;; `sid :CONTRADICTS: target`, `sid :SUPERSEDES: target`, `sid :CAUSES: target`, `sid :SUPPORTS: target`
                  ;; plus Law 11 temporal-entropy memory edges (`:RECTIFIES:`, `:RESOLVES:`, `:FIXED_BY:`,
                  ;; `:INVALIDATES:`, `:MITIGATES:`, `:WORKAROUND_FOR:`)!
                  (emit-edges! "CONTRADICTS" 'contradicts #f)
                  (emit-edges! "CONTRADICTING_EVIDENCE" 'contradicts #t)
                  (emit-edges! "ACTIVE_DEFEATERS" 'contradicts #t)
                  (emit-edges! "SUPERSEDES" 'supersedes #f)
                  (emit-edges! "RECTIFIES" 'rectifies #f)
                  (emit-edges! "RESOLVES" 'resolves #f)
                  (emit-edges! "FIXED_BY" 'resolves #t)
                  (emit-edges! "INVALIDATES" 'invalidates #f)
                  (emit-edges! "CAUSES" 'causes #f)
                  (emit-edges! "SUPPORTS" 'supports #f)
                  ;; `sid :MITIGATES: bug` / `:WORKAROUND_FOR: bug` => causal support `bug --mitigates--> sid`!
                  (emit-edges! "MITIGATES" 'mitigates #t)
                  (emit-edges! "WORKAROUND_FOR" 'mitigates #t)
                  ;; `sid :AFTER: dep` / `:DEPENDS_ON: dep` / `:PREMISE_IDS: dep` => causal flow `dep -> sid`!
                  (emit-edges! "AFTER" 'after #t)
                  (emit-edges! "DEPENDS_ON" 'depends-on #t)
                  (emit-edges! "PREMISE_IDS" 'depends-on #t))
                (lp (cdr xs) (fx+ idx 1)))))))
      ;; Pass 3: merge Org-Babel edges (`BABEL_VAR`, `BABEL_NOWEB`, `BABEL_CALL`) into lateral graph
      (for-each
        (lambda (be)
          (using (bed be :- ics-org-babel-edge)
            (let ((rel (case bed.kind
                         ((BABEL_VAR)   'babel-var)
                         ((BABEL_NOWEB) 'babel-noweb)
                         ((BABEL_CALL)  'babel-call)
                         (else #f)))
                  (snode (hash-ref node-ht bed.src-section-id #f)))
              (when (and rel snode (hash-key? node-ht bed.dst-section-id))
                (using (sn snode :- epistemic-org-node)
                  (set! edges-rev
                    (cons (make-epistemic-lateral-edge
                            bed.src-section-id bed.dst-section-id rel
                            sn.epistemic-mode sn.branch-id
                            sn.valid-start sn.valid-end sn.tx-time)
                          edges-rev)))))))
        (ics-org-babel-graph-babel-edges bgraph))
      (let ((egraph (make-epistemic-org-graph
                      (reverse nodes-rev)
                      (reverse edges-rev)
                      node-ht)))
        (make-ics-org-sexpr-extracted-doc
          source-path scanned egraph bgraph own-span-ht raw-text-ht raw-dig-ht c4-rank-ht)))))

(def (ics-extract-org-epistemic-graph
       (org-text : :string)
       (source-path : :string := "session/inline.org")) => ics-org-sexpr-extracted-doc
  (ics-extract-org-epistemic-graph-from-scanned
    (org-scan-projection-document org-text)
    source-path))

;; ============================================================================
;; 4. Law 9 Surgical Folded-Tree × Lateral-Bridge Materializer
;; ============================================================================

(def (ics-project-org-sexpr-mvcc-interlock
       (extracted : ics-org-sexpr-extracted-doc)
       (ctx : epistemic-mvcc-query-ctx)
       (focal-sexpr : :t)
       lateral-rels: (lateral-rels : :list := '(contradicts supersedes resolves rectifies invalidates mitigates causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops: (max-hops : :fixnum := 2)
       causal-world-opt: (causal-world-opt #f)
       retract-excised?: (retract-excised? #f)
       searcher: (searcher OrgElementsSexprSearcher.)
       compressor: (compressor OrgBabelGqlCompressor.)) => ics-org-sexpr-interlock-receipt
  (using (ex extracted :- ics-org-sexpr-extracted-doc)
    (let* ((plan (epistemic-plan-surgical-lateral-bridge
                   ex.epistemic-graph ctx focal-sexpr
                   lateral-rels: lateral-rels
                   max-hops: max-hops
                   searcher: searcher))
           (tier-ht (let ((ht (make-hash-table)))
                      (for-each (lambda (pr) (hash-put! ht (car pr) (cdr pr)))
                                (epistemic-surgical-bridge-plan-tier-by-id plan))
                      ht))
           (bytes   (.ref ex.scanned 'bytes))
           (bblocks (ics-org-babel-graph-blocks ex.babel-graph))
           ;; Map visible outgoing causal dependencies for each node
           (deps-by-id (let ((ht (make-hash-table)))
                         (for-each
                           (lambda (e)
                             (using (ed e :- epistemic-lateral-edge)
                               (when (and (epistemic-mvcc-edge-visible? ed ctx)
                                          (memq ed.rel '(after depends-on causes babel-var babel-noweb babel-call)))
                                 (let ((prev (hash-ref ht ed.dst-id '())))
                                   (unless (member ed.src-id prev)
                                     (hash-put! ht ed.dst-id (cons ed.src-id prev)))))))
                           (epistemic-org-graph-edges ex.epistemic-graph))
                         ht))
           (supps-by-id (let ((ht (make-hash-table)))
                          (for-each
                            (lambda (e)
                              (using (ed e :- epistemic-lateral-edge)
                                (when (and (epistemic-mvcc-edge-visible? ed ctx)
                                           (memq ed.rel '(supports contradicts supersedes)))
                                  (let ((prev (hash-ref ht ed.src-id '())))
                                    (unless (member ed.dst-id prev)
                                      (hash-put! ht ed.src-id (cons ed.dst-id prev)))))))
                            (epistemic-org-graph-edges ex.epistemic-graph))
                          ht))
           (specs-rev '())
           (com-ids   '())
           (wif-ids   '())
           (raw-sum   0)
           (comp-sum  0))
      (for-each
        (lambda (n)
          (using (nd n :- epistemic-org-node)
            (let* ((tier (hash-ref tier-ht nd.id 'excised))
                   (span (hash-ref ex.own-span-by-id nd.id (cons 0 0)))
                   (bs   (car span))
                   (be   (cdr span))
                   (rtx  (hash-ref ex.raw-text-by-id nd.id ""))
                   (rdg  (hash-ref ex.raw-dig-by-id nd.id "0"))
                   (rlen (u8vector-length (string->utf8 rtx))))
              (set! raw-sum (fx+ raw-sum rlen))
              ;; Excised nodes emit ZERO tokens and ZERO `ics-org-element-section-spec` (`Theorem LM-2a`)!
              (unless (eq? tier 'excised)
                (let* ((out-tx
                        (case tier
                          ((L3) rtx)
                          ((L2)
                           (let* ((own-blks (filter (lambda (b)
                                                      (let ((bbs (ics-org-babel-block-byte-start b)))
                                                        (and (fx>= bbs bs) (fx< bbs be))))
                                                    bblocks))
                                  (msp      (ics-org-emmu-meta-strip-spans ex.scanned bs be))
                                  (tmp-spec (make-ics-org-element-section-spec
                                              nd.id ex.source-path nd.title nd.level nd.stratum
                                              (hash-ref ex.c4-rank-by-id nd.id nd.stratum)
                                              '() '() 'L2 nd.tenant bs be rdg rdg rtx)))
                             (if (null? own-blks)
                               rtx
                               (let-values (((ftx _cnt)
                                             (ics-fold-section-babel-bodies-l2
                                               tmp-spec bytes own-blks
                                               compressor: compressor
                                               strip-spans: msp)))
                                 (if (fx<= (u8vector-length (string->utf8 ftx)) rlen) ftx rtx)))))
                          (else
                           (let ((stub (%format-l1-folded-stub nd.id nd.subtree-id nd.level nd.title)))
                             (if (fx<= (u8vector-length (string->utf8 stub)) rlen) stub rtx)))))
                       (olen (u8vector-length (string->utf8 out-tx)))
                       (cdig (ics-mvcc-tagged-slab-digest tier nd.epistemic-mode nd.branch-id nd.tenant out-tx))
                       (spec (make-ics-org-element-section-spec
                               nd.id ex.source-path nd.title nd.level nd.stratum
                               (hash-ref ex.c4-rank-by-id nd.id nd.stratum)
                               (hash-ref deps-by-id nd.id '())
                               (hash-ref supps-by-id nd.id '())
                               tier nd.tenant bs be cdig rdg out-tx)))
                  (set! comp-sum (fx+ comp-sum olen))
                  (set! specs-rev (cons spec specs-rev))
                  (if (eq? nd.epistemic-mode +EPISTEMIC-MODE-COMMITTED+)
                    (set! com-ids (cons nd.id com-ids))
                    (set! wif-ids (cons nd.id wif-ids))))))))
        (epistemic-org-graph-nodes ex.epistemic-graph))
      ;; Optionally synchronize directly into `reasoning/temporal-causality` `causal-world`
      ;; AND materialize a `belief-branch` when running in `EPHEMERAL_WHATIF` mode!
      (let* ((cw-rec (and (causal-world? causal-world-opt)
                          (epistemic-project-bridge-into-causal-world!
                            causal-world-opt ex.epistemic-graph plan ctx
                            prev-sexpr: focal-sexpr
                            retract-excised?: retract-excised?
                            searcher: searcher)))
             (bbr    (if (fx> (epistemic-mvcc-query-ctx-active-branch ctx) 0)
                       (epistemic-bridge->belief-branch
                         (string->symbol
                           (string-append "whatif-branch-"
                                          (number->string (epistemic-mvcc-query-ctx-active-branch ctx))))
                         0.5 ex.epistemic-graph plan ctx)
                       #f))
             (ratio  (if (fx> comp-sum 0)
                       (fl/ (exact->inexact raw-sum) (exact->inexact comp-sum))
                       1.0)))
        (make-ics-org-sexpr-interlock-receipt
          (epistemic-surgical-bridge-plan-admitted? plan)
          (epistemic-surgical-bridge-plan-reason plan)
          plan
          (reverse specs-rev)
          (reverse com-ids)
          (reverse wif-ids)
          (epistemic-surgical-bridge-plan-excised-mvcc-ids plan)
          (epistemic-surgical-bridge-plan-lateral-witness-ids plan)
          (epistemic-surgical-bridge-plan-folded-sibling-ids plan)
          (epistemic-surgical-bridge-plan-super32-anchor-ids plan)
          (epistemic-surgical-bridge-plan-mcone-antichain-waves plan)
          raw-sum
          comp-sum
          ratio
          0
          cw-rec
          bbr
          ex)))))

;; Unified Tree + Lateral `O(blast_radius)` `DRed` wrapper over an extracted Org doc.
(def (ics-org-sexpr-unified-dred-blast-radius
       (extracted : ics-org-sexpr-extracted-doc)
       (mutated-or-retracted-ids : :list)) => :list
  (epistemic-mvcc-unified-dred-cone
    (ics-org-sexpr-extracted-doc-epistemic-graph extracted)
    mutated-or-retracted-ids))
