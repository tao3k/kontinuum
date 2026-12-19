;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
;;;
;;; Native POO/MOP Bridge connecting `tao3k/agentic-ai-lab`'s full Org Contract +
;;; Org Elements + `OrgContextLayer.` POO/L1-JSON DAG stack directly into
;;; Kontinuum's `Runtime.InferenceContext` & native `EMUU-KV`:
;;;   - Defines `InferenceContextEmmuKvContractSchema.` extending `OrgContractSchema.`
;;;     (`(:: @ OrgContractSchema.)` + `.defgeneric org-contract-schema-admit!`)
;;;     and `InferenceContextOrgContractCatalog` extending `DefaultOrgContractCatalog`.
;;;   - Resolves POO / L1-JSON `OrgContextLayer.` DAGs via `resolve-org-context-layers`
;;;     (3-color cycle detection, single-pass `prescanned-docs`, hard `error` vs
;;;     soft `warning` inline `#+begin_src scheme :org-contract` rules, global unique `:ID:`).
;;;   - Projects real Org Elements `:PROPERTIES:` drawers (`:ID:`, `:EMUU_STRATUM:`,
;;;     `:C4_RANK:`, `:AFTER:`, `:DEPENDS_ON:`, `:SUPPORTS:`, `:DISCLOSURE_LEVEL:`,
;;;     `:TENANT_DOMAIN:`) into position-independent `EMUU-KV` stratum descriptors
;;;     (eliminating positional `(car sections)` heuristics!).
;;;   - Computes exact transitive `:AFTER:` / `:DEPENDS_ON:` causal closure for
;;;     `O(blast_radius)` `emmu-dred-invalidate-direct!` (`OrgContractEmmuKvLayerSafety.lean`
;;;     Theorems OC-1..OC-5 & `[RED-NEG 102..105]`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw file I/O (caller supplies
;;; pure `read-source-fn` or `make-memory-org-source-resolver`), ZERO `eval`,
;;; ZERO `Any`, ZERO top-level mutable globals.

(import (only-in :clan/poo/object .def .o .ref .slot? object?)
        (only-in :std/error exception->string)
        (only-in :std/list/list filter find)
        (only-in :std/string/misc string-trim)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        (only-in :tao3k/yuanxu/graph/types
                 yuanxu-graph-nodes
                 yuanxu-graph-node-id
                 yuanxu-graph-node-payload)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string
                 c4-stable-sort)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-properties
                 agentic-ai-lab-ai-agentic-context-org-properties-from-entries
                 agentic-ai-lab-ai-agentic-context-org-property-key?)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-progressive-render
                 agentic-ai-lab-ai-agentic-context-render-progressive-bundle)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/schemas
                 OrgContractSchema.
                 DefaultOrgContractCatalog
                 org-contract-schema-admit!)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/paths
                 make-memory-org-source-resolver
                 normalize-confined-org-path)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/layers
                 OrgContextLayer.
                 org-context-layer?
                 make-org-context-layer
                 extend-org-context-layer
                 org-context-layer<-json
                 org-context-layer-from-json-string
                 resolve-org-context-layers))

(export
  InferenceContextEmmuKvContractSchema.
  InferenceContextEmmuKvChildContractSchema.
  InferenceContextOrgContractCatalog
  (struct-out ics-org-element-section-spec)
  (struct-out ics-org-layer-resolution)
  (struct-out ics-progressive-projection-receipt)
  ics-org-emmu-meta-key?
  ics-org-precompute-emmu-meta-strip-spans
  ics-org-emmu-meta-strip-spans-in-range
  ics-org-emmu-meta-strip-spans
  ics-org-slice-stripping-emmu-meta
  ics-canonicalize-org-section-sep
  ics-disclosure-tagged-digest
  ics-extract-org-element-sections
  ics-extract-org-element-sections-from-scanned
  ics-resolve-gql-wake-property-ids
  ics-project-progressive-org-sections
  ics-compute-org-dred-blast-radius
  ics-resolve-org-contract-layer-dag
  make-org-context-layer
  extend-org-context-layer
  org-context-layer<-json
  org-context-layer-from-json-string
  make-memory-org-source-resolver)

(def (%text? v) => :boolean
  (if (and (string? v) (fx> (string-length v) 0) (fx< (string-length v) 257)) #t #f))

(def (%drawer-val (props : :list) (key : :string))
  (let ((p (find (lambda (pr) (agentic-ai-lab-ai-agentic-context-org-property-key? pr key)) props)))
    (and p (.ref p 'value))))

(def (%valid-verify-track-text? v) => :boolean
  (and (string? v)
       (or (string=? v "strict-bit-zero-ulp")
           (string=? v "measure-conserving-splice"))))

(def (%valid-stratum-text? v) => :boolean
  (and (string? v) (or (string=? v "0") (string=? v "1") (string=? v "2"))))

;; Native POO prototype extension of `agentic-ai-lab`'s `OrgContractSchema.`
;; dispatched via `.defgeneric org-contract-schema-admit!`.
(def InferenceContextEmmuKvContractSchema.
  (let ((family "context.inference.emmu-kv")
        (required-root-any '(("EMUU_VERIFY_TRACK"))))
    (.o (:: @ OrgContractSchema. identity)
        family
        required-root-any
        .admit-properties:
        (lambda (at-root sections)
          (let ((vt (at-root "EMUU_VERIFY_TRACK")))
            (unless (%valid-verify-track-text? vt)
              (error "context.inference.emmu-kv.v1 requires valid root EMUU_VERIFY_TRACK" vt)))
          (let ((s0-count 0))
            (for-each
              (lambda (sec)
                (let ((st (%drawer-val sec "EMUU_STRATUM"))
                      (id (%drawer-val sec "ID")))
                  (when st
                    (unless (%valid-stratum-text? st)
                      (error "Invalid EMUU_STRATUM value (expected 0, 1, or 2)" st))
                    (unless (%text? id)
                      (error "EMUU_STRATUM section requires local :ID:" st))
                    (when (string=? st "0")
                      (set! s0-count (fx+ s0-count 1))))))
              sections)
            (unless (fx= s0-count 1)
              (error "context.inference.emmu-kv.v1 requires exactly one :EMUU_STRATUM: 0 Anchor"
                     s0-count)))
          #t))))

;; Native POO child-extension schema (`context.inference.emmu-kv.child.v1`):
;; inherits Stratum-0 Anchor from ancestor document layer and FORBIDS child
;; Stratum-0 shadowing (`s0-count == 0`, `MultiLayerProgressiveEmmuKvSafety.lean`
;; Theorem MLP-2 & `[RED-NEG-MLP-1]`).
(def InferenceContextEmmuKvChildContractSchema.
  (let ((family "context.inference.emmu-kv.child")
        (required-root-any '(("EMUU_VERIFY_TRACK"))))
    (.o (:: @ OrgContractSchema. identity)
        family
        required-root-any
        .admit-properties:
        (lambda (at-root sections)
          (let ((vt (at-root "EMUU_VERIFY_TRACK")))
            (unless (%valid-verify-track-text? vt)
              (error "context.inference.emmu-kv.child.v1 requires valid root EMUU_VERIFY_TRACK" vt)))
          (let ((s0-count 0) (sec-count 0))
            (for-each
              (lambda (sec)
                (let ((st (%drawer-val sec "EMUU_STRATUM"))
                      (id (%drawer-val sec "ID")))
                  (when st
                    (unless (%valid-stratum-text? st)
                      (error "Invalid EMUU_STRATUM value (expected 0, 1, or 2)" st))
                    (unless (%text? id)
                      (error "EMUU_STRATUM section requires local :ID:" st))
                    (set! sec-count (fx+ sec-count 1))
                    (when (string=? st "0")
                      (set! s0-count (fx+ s0-count 1))))))
              sections)
            (unless (fx= s0-count 0)
              (error "context.inference.emmu-kv.child.v1 forbids child Stratum-0 Anchor shadowing"
                     s0-count))
            (unless (fx>= sec-count 1)
              (error "context.inference.emmu-kv.child.v1 requires >= 1 :EMUU_STRATUM: section"
                     sec-count)))
          #t))))

;; Native POO extension of `DefaultOrgContractCatalog` registering Kontinuum's schemas.
(def InferenceContextOrgContractCatalog
  (.o (:: @ DefaultOrgContractCatalog)
      (inference-emmu-kv       := InferenceContextEmmuKvContractSchema.)
      (inference-emmu-kv-child := InferenceContextEmmuKvChildContractSchema.)))

;; Structured Org Elements section extracted directly from single-pass
;; `org-scan-projection-document` (ZERO positional heuristics!).
;; `content-digest` is disclosure-level-tagged (isolating L0/L1/L2/L3 EMUU-KV slabs);
;; `raw-content-digest` is the immutable raw CST digest driving exact Mode-3 DRed.
(defstruct ics-org-element-section-spec
  ((id                 : :string)
   (source-path        : :string)
   (title              : :string)
   (level              : :fixnum)
   (emmu-stratum       : :fixnum)  ;; 0 = Anchor, 1 = Orthogonal Slab, 2 = Ephemeral
   (c4-rank            : :fixnum)
   (after-ids          : :list)    ;; causal dependencies from `:AFTER:` / `:DEPENDS_ON:`
   (supports-ids       : :list)    ;; symbolic GQL links from `:SUPPORTS:`
   (disclosure-level   : :symbol)  ;; 'L0 | 'L1 | 'L2 | 'L3
   (tenant-domain      : :t)       ;; `#f` or explicit `:TENANT_DOMAIN:` string
   (byte-start         : :fixnum)
   (byte-end           : :fixnum)
   (content-digest     : :string)  ;; disclosure-tagged EMUU-KV slab digest
   (raw-content-digest : :string)  ;; immutable lossless CST digest
   (raw-text           : :string))
  transparent: #t
  final: #t)

;; Immutable resolution receipt for a POO / L1-JSON `OrgContextLayer.` DAG.
(defstruct ics-org-layer-resolution
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (error-detail       : :t)
   (layer-digest       : :string)
   (ordered-paths      : :list)
   (advisories         : :list)
   (anchor-sections    : :list)  ;; `:EMUU_STRATUM: 0` sections
   (sibling-sections   : :list)  ;; `:EMUU_STRATUM: 1` sections (C4-sorted)
   (ephemeral-sections : :list)  ;; `:EMUU_STRATUM: 2` sections
   (after-edges        : :list)  ;; list of `(src-id . dst-id)` meaning `dst :AFTER: src`
   (layer-graph-opt    : :t))
  transparent: #t
  final: #t)

;; Immutable Shannon-Entropy L0..L3 Progressive Disclosure & Bounded Wake-Up receipt
;; backed directly by `agentic-ai-lab`'s `funs-org-progressive-render` SSOT.
(defstruct ics-progressive-projection-receipt
  ((sections              : :list)   ;; projected `ics-org-element-section-spec` list
   (active-l3-ids         : :list)   ;; Stratum-1/2 IDs disclosed at L3 (`length <= k-cap`)
   (folded-section-ids    : :list)   ;; Stratum-1/2 IDs folded to L0/L1/L2
   (raw-org-bytes         : :fixnum)
   (disclosed-slice-bytes : :fixnum)
   (omitted-bytes         : :fixnum)
   (compression-ratio-pct : :fixnum)
   (omission-receipt      : :list)
   (progressive-bundle    : :t))
  transparent: #t
  final: #t)

;; Disclosure-level-tagged `EMUU-KV` slab identity (`Theorem MLP-5` & `[RED-NEG-MLP-4b]`):
;; guarantees `L0`/`L1`/`L2` stub slabs can NEVER alias `L3` full raw-byte slabs!
(def (ics-disclosure-tagged-digest (dlev : :symbol) (tx : :string)) => :string
  (number->string (c4-fnv1a-64-string (string-append (symbol->string dlev) "|" tx))))

;; ============================================================================
;; Org-Native Unified Metadata AST Byte-Span Stripping (`Theorems OM-1a / OM-2a`)
;; ============================================================================
;; Engine-persisted `:EMUU_META_*:` property lines and `:EMUU_META: ... :END:`
;; drawers live natively inside canonical `.org` CST for cold-start hydration
;; and ISO GQL queryability, while being stripped strictly by exact Orgize AST
;; UTF-8 byte spans before prompt tokenization (`0` token tax) and semantic raw
;; digesting (`0` spurious `EMUU-KV` `DRed` invalidations!).

(def (ics-org-emmu-meta-key? key) => :boolean
  (and (string? key)
       (fx>= (string-length key) 10)
       (string-ci=? (substring key 0 10) "EMUU_META_")))

(def (%line-start-in-bytes (bytes : :u8vector) (pos : :fixnum) (lo : :fixnum)) => :fixnum
  (let lp ((i (fxmax lo pos)))
    (if (or (fx<= i lo) (fx= (u8vector-ref bytes (fx- i 1)) 10))
      i
      (lp (fx- i 1)))))

(def (%line-end-with-nl-in-bytes (bytes : :u8vector) (pos : :fixnum) (hi : :fixnum)) => :fixnum
  (let lp ((i (fxmin hi pos)))
    (cond
      ((fx>= i hi) hi)
      ((fx= (u8vector-ref bytes i) 10) (fx+ i 1))
      ((fx= (u8vector-ref bytes i) 13)
       (if (and (fx< (fx+ i 1) hi) (fx= (u8vector-ref bytes (fx+ i 1)) 10))
         (fx+ i 2)
         (fx+ i 1)))
      (else (lp (fx+ i 1))))))

(def (%merge-sorted-byte-spans (spans : :list)) => :list
  (if (null? spans)
    '()
    (let ((sorted (c4-stable-sort
                    spans
                    (lambda (a b)
                      (or (fx< (car a) (car b))
                          (and (fx= (car a) (car b)) (fx< (cdr a) (cdr b))))))))
      (let lp ((xs (cdr sorted)) (cur (car sorted)) (acc '()))
        (if (null? xs)
          (reverse (cons cur acc))
          (let ((nxt (car xs)))
            (if (fx<= (car nxt) (cdr cur))
              (lp (cdr xs) (cons (car cur) (fxmax (cdr cur) (cdr nxt))) acc)
              (lp (cdr xs) nxt (cons cur acc)))))))))

;; Precompute ALL `:EMUU_META_*:` / `:EMUU_META:` UTF-8 byte spans across an
;; entire scanned document in one linear `O(P + D)` pass (eliminating `O(V * P)`
;; quadratic scans on `>= 5M..10M` multi-thousand-vertex Org documents).
(def (ics-org-precompute-emmu-meta-strip-spans scanned) => :vector
  (let* ((bytes   (.ref scanned 'bytes))
         (doc-len (u8vector-length bytes))
         (entries (.ref scanned 'prop-entries))
         (drawers (.ref scanned 'drawers-and-specials))
         (spans   '()))
    (for-each
      (lambda (e)
        (when (and (vector? e) (fx>= (vector-length e) 9))
          (let* ((ks (:- (vector-ref e 5) :fixnum))
                 (ke (:- (vector-ref e 6) :fixnum))
                 (ve (:- (vector-ref e 8) :fixnum)))
            (when (and (fx>= ks 0) (fx<= ve doc-len) (fx< ks ke)
                       (fx>= (fx- ke ks) 10)
                       (ics-org-emmu-meta-key? (utf8-byte-slice bytes ks ke)))
              (let ((ls (%line-start-in-bytes bytes ks 0))
                    (le (%line-end-with-nl-in-bytes bytes ve doc-len)))
                (when (fx< ls le)
                  (set! spans (cons (cons ls le) spans))))))))
      entries)
    (for-each
      (lambda (d)
        (when (and (object? d) (.slot? d 'kind) (.slot? d 'name)
                   (string-ci=? (:- (.ref d 'kind) :string) "drawer")
                   (string-ci=? (:- (.ref d 'name) :string) "EMUU_META"))
          (let* ((ds (:- (.ref d 'start) :fixnum))
                 (de (:- (.ref d 'end) :fixnum)))
            (when (and (fx>= ds 0) (fx<= de doc-len) (fx< ds de))
              (let ((le (if (and (fx< de doc-len) (fx= (u8vector-ref bytes de) 10))
                          (fx+ de 1)
                          (if (and (fx< (fx+ de 1) doc-len)
                                   (fx= (u8vector-ref bytes de) 13)
                                   (fx= (u8vector-ref bytes (fx+ de 1)) 10))
                            (fx+ de 2)
                            de))))
                (set! spans (cons (cons ds le) spans)))))))
      drawers)
    (list->vector (%merge-sorted-byte-spans spans))))

;; Binary-search precomputed `EMUU_META` spans overlapping `[bs .. be)` in `O(log M + k)`.
(def (ics-org-emmu-meta-strip-spans-in-range
       (spans-vec : :vector) (bs : :fixnum) (be : :fixnum)) => :list
  (let ((n (vector-length spans-vec)))
    (if (or (fx= n 0) (fx>= bs be))
      '()
      (let ((start-idx
             (let lp ((lo 0) (hi n))
               (if (fx>= lo hi)
                 lo
                 (let* ((mid (fxquotient (fx+ lo hi) 2))
                        (sp  (vector-ref spans-vec mid)))
                   (if (fx<= (cdr sp) bs)
                     (lp (fx+ mid 1) hi)
                     (lp lo mid)))))))
        (let lp ((i start-idx) (acc '()))
          (if (fx>= i n)
            (reverse acc)
            (let* ((sp (vector-ref spans-vec i))
                   (ls (car sp))
                   (le (cdr sp)))
              (if (fx>= ls be)
                (reverse acc)
                (let ((cs (fxmax bs ls))
                      (ce (fxmin be le)))
                  (lp (fx+ i 1)
                      (if (fx< cs ce) (cons (cons cs ce) acc) acc)))))))))))

;; Collect sorted non-overlapping UTF-8 byte spans `(start . end)` inside `[bs .. be)`
;; belonging to `:EMUU_META_*:` property lines or `:EMUU_META:` drawers from a
;; single-pass `org-scan-projection-document` object (text inside `#+BEGIN_SRC`
;; is NEVER treated as a property or drawer).
(def (ics-org-emmu-meta-strip-spans scanned (bs : :fixnum) (be : :fixnum)) => :list
  (ics-org-emmu-meta-strip-spans-in-range
    (ics-org-precompute-emmu-meta-strip-spans scanned) bs be))

;; Slice UTF-8 byte range `[bs .. be)` removing sorted disjoint `strip-spans`.
(def (ics-org-slice-stripping-emmu-meta
       (bytes : :u8vector) (bs : :fixnum) (be : :fixnum) (strip-spans : :list)) => :string
  (if (null? strip-spans)
    (utf8-byte-slice bytes bs be)
    (let lp ((rem strip-spans) (cursor bs) (parts '()))
      (if (null? rem)
        (let ((tail (if (fx< cursor be) (utf8-byte-slice bytes cursor be) "")))
          (string-join (reverse (cons tail parts)) ""))
        (let* ((sp  (car rem))
               (ss  (fxmax cursor (:- (car sp) :fixnum)))
               (se  (fxmin be (:- (cdr sp) :fixnum)))
               (pre (if (fx< cursor ss) (utf8-byte-slice bytes cursor ss) "")))
          (lp (cdr rem) (fxmax cursor se) (cons pre parts)))))))

;; Canonicalize inter-section trailing newline separator (`\n+` -> `"\n\n"`) for
;; position-independent C4-commutative `EMUU-KV` slab identity while preserving
;; 100% lossless raw UTF-8 `byte-start..byte-end` spans in the Org Elements CST.
(def (ics-canonicalize-org-section-sep (tx : :string)) => :string
  (let ((n (string-length tx)))
    (let lp ((end n))
      (if (and (fx> end 0)
               (let ((c (string-ref tx (fx- end 1))))
                 (or (char=? c #\newline) (char=? c #\return))))
        (lp (fx- end 1))
        (string-append (substring tx 0 end) "\n\n")))))

(def (%prop-assoc-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key))
       (cdar xs))
      (else (lp (cdr xs))))))

(def (%split-id-list (raw : :t)) => :list
  (if (not (string? raw))
    '()
    (let* ((parts (string-split (string-trim raw) #\space))
           (acc   '()))
      (for-each
        (lambda (tok)
          (for-each
            (lambda (sub)
              (let ((s (string-trim sub)))
                (when (fx> (string-length s) 0)
                  (set! acc (cons s acc)))))
            (string-split tok #\,)))
        parts)
      (reverse acc))))

(def (%parse-nonneg-fixnum (raw : :t) (default : :fixnum)) => :fixnum
  (if (not (string? raw))
    default
    (let ((n (string->number (string-trim raw))))
      (if (and (fixnum? n) (fx>= n 0)) n default))))

(def (%parse-disclosure-sym (raw : :t)) => :symbol
  (if (not (string? raw))
    'L3
    (let ((u (string-upcase (string-trim raw))))
      (cond
        ((string=? u "L0") 'L0)
        ((string=? u "L1") 'L1)
        ((string=? u "L2") 'L2)
        (else 'L3)))))

;; Project top-level (`level == 1`) Org Elements sections directly from an
;; already-scanned `org-scan-projection-document` object (ZERO re-parsing!).
;; Honors explicit `:EMUU_STRATUM:` & `:C4_RANK:` when declared; falls back
;; cleanly to Stratum-0 on the first headline when plain Org omits `:EMUU_STRATUM:`.
(def (ics-extract-org-element-sections-from-scanned
       scanned
       (source-path : :string := "session/inline.org")) => :list
  (let* ((bytes     (.ref scanned 'bytes))
         (meta-vec  (ics-org-precompute-emmu-meta-strip-spans scanned))
         (headlines (filter (lambda (h) (fx= (.ref h 'level) 1))
                            (.ref scanned 'headlines)))
         (any-explicit-stratum?
          (let lp ((xs headlines))
            (and (pair? xs)
                 (or (and (%prop-assoc-ci (.ref (car xs) 'properties) "EMUU_STRATUM") #t)
                     (lp (cdr xs)))))))
    (let lp ((xs headlines) (idx 0) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((h     (car xs))
               (props (.ref h 'properties))
               (bs    (.ref h 'start))
               (be    (.ref h 'end))
               (id    (or (%prop-assoc-ci props "ID")
                          (string-append "org-sec-" (number->string idx))))
               (title (.ref h 'title))
               (st-raw (%prop-assoc-ci props "EMUU_STRATUM"))
               (stratum (if any-explicit-stratum?
                          (%parse-nonneg-fixnum st-raw 1)
                          (if (fx= idx 0) 0 1)))
               (c4-rk (%parse-nonneg-fixnum (%prop-assoc-ci props "C4_RANK") stratum))
               (after (append (%split-id-list (%prop-assoc-ci props "AFTER"))
                              (%split-id-list (%prop-assoc-ci props "DEPENDS_ON"))))
               (supps (%split-id-list (%prop-assoc-ci props "SUPPORTS")))
               (dlev  (%parse-disclosure-sym (%prop-assoc-ci props "DISCLOSURE_LEVEL")))
               (tdom  (%prop-assoc-ci props "TENANT_DOMAIN"))
               (msp   (ics-org-emmu-meta-strip-spans-in-range meta-vec bs be))
               (tx    (ics-canonicalize-org-section-sep
                        (ics-org-slice-stripping-emmu-meta bytes bs be msp)))
               (rdg   (number->string (c4-fnv1a-64-string tx)))
               (dg    (ics-disclosure-tagged-digest 'L3 tx)))
          (lp (cdr xs)
              (fx+ idx 1)
              (cons (make-ics-org-element-section-spec
                      id source-path title (.ref h 'level) stratum c4-rk
                      after supps dlev tdom bs be dg rdg tx)
                    acc)))))))

;; Single-pass convenience entry point over raw UTF-8 Org text (unbounded section count).
(def (ics-extract-org-element-sections
       (org-text : :string)
       (source-path : :string := "session/inline.org")) => :list
  (ics-extract-org-element-sections-from-scanned
    (org-scan-projection-document org-text)
    source-path))

;; Map qualified `OrgElementGraph` node identities returned by
;; `agentic-ai-lab-ai-agentic-context-org-graph-hop-reachable` back to their
;; Org `:ID:` property strings (passing through bare `:ID:` strings unchanged).
(def (ics-resolve-gql-wake-property-ids elem-graph (raw-ids : :list)) => :list
  (if (or (not elem-graph) (null? raw-ids))
    raw-ids
    (let ((qid->pid (make-hash-table)))
      (for-each
        (lambda (n)
          (let* ((p   (yuanxu-graph-node-payload n))
                 (pid (and (object? p) (.slot? p 'propertyId) (.ref p 'propertyId))))
            (when (and (string? pid) (fx> (string-length pid) 0))
              (hash-put! qid->pid (yuanxu-graph-node-id n) pid))))
        (yuanxu-graph-nodes (.ref elem-graph 'graph)))
      (let ((seen (make-hash-table))
            (acc  '()))
        (for-each
          (lambda (rid)
            (let ((pid (or (hash-get qid->pid rid) rid)))
              (when (and (string? pid) (fx> (string-length pid) 0) (not (hash-key? seen pid)))
                (hash-put! seen pid #t)
                (set! acc (cons pid acc)))))
          raw-ids)
        (reverse acc)))))

(def (%disclosure-sym->depth (d : :symbol)) => :fixnum
  (case d
    ((L0) 0)
    ((L1) 1)
    ((L2) 2)
    (else 3)))

(def (%format-progressive-section-stub (s : ics-org-element-section-spec) (eff : :symbol)) => :string
  (using (sp s :- ics-org-element-section-spec)
    (let* ((stars (make-string (max 1 sp.level) #\*))
           (head  (string-append stars " " sp.title
                                 "  ;; [ID: " sp.id
                                 " | " (symbol->string eff)
                                 " | drill=(" sp.id " . 3)]\n")))
      (cond
        ((eq? eff 'L0)
         (ics-canonicalize-org-section-sep head))
        ((eq? eff 'L1)
         (let* ((deps  (if (null? sp.after-ids) ""
                         (string-append ";; AFTER: " (string-join sp.after-ids ",") "\n")))
                (supps (if (null? sp.supports-ids) ""
                         (string-append ";; SUPPORTS: " (string-join sp.supports-ids ",") "\n"))))
           (ics-canonicalize-org-section-sep (string-append head deps supps))))
        (else sp.raw-text)))))

;; Shannon-Entropy `L0..L3` Progressive Disclosure & Bounded Active GPU Residency
;; (`MultiLayerProgressiveEmmuKvSafety.lean` Theorems MLP-4..MLP-5 & `[RED-NEG-MLP-3..4]`):
;;   - Reuses `agentic-ai-lab` `agentic-ai-lab-ai-agentic-context-render-progressive-bundle`
;;     directly on the multi-cut `OrgElementGraph` to produce the authoritative Omission Receipt.
;;   - Pins Stratum-0 Anchor UNCONDITIONALLY at `L3` (`[RED-NEG-MLP-3]`).
;;   - Enforces strict bounded active `L3` Stratum-1/2 residency `<= k-cap` (`[RED-NEG-MLP-4a]`),
;;     prioritizing Pyramidal / ISO-GQL `wake-ids` before default-`L3` sections.
;;   - Tags every projected section's `content-digest` with `(effective-level, rendered-text)`
;;     while keeping `raw-content-digest` & CST spans 100% lossless (`[RED-NEG-MLP-4b]`).
(def (ics-project-progressive-org-sections
       elem-graph
       (sections : :list)
       wake-ids: (wake-ids : :list := '())
       k-cap: (k-cap : :fixnum := 8)
       progressive?: (progressive? : :boolean := #t)) => ics-progressive-projection-receipt
  (let* ((cap       (max 0 k-cap))
         (sib-ids   (map ics-org-element-section-spec-id
                         (filter (lambda (s) (not (fx= (ics-org-element-section-spec-emmu-stratum s) 0)))
                                 sections)))
         (def-l3    (map ics-org-element-section-spec-id
                         (filter (lambda (s)
                                   (and (not (fx= (ics-org-element-section-spec-emmu-stratum s) 0))
                                        (eq? (ics-org-element-section-spec-disclosure-level s) 'L3)))
                                 sections)))
         (valid-w   (filter (lambda (id) (member id sib-ids)) wake-ids))
         (l3-chosen (if (not progressive?)
                      sib-ids
                      (let ((seen (make-hash-table)))
                        (let lp ((xs (append valid-w def-l3)) (n 0) (acc '()))
                          (cond
                            ((or (null? xs) (fx>= n cap)) (reverse acc))
                            ((hash-key? seen (car xs)) (lp (cdr xs) n acc))
                            (else
                             (hash-put! seen (car xs) #t)
                             (lp (cdr xs) (fx+ n 1) (cons (car xs) acc))))))))
         (depth-by-pid (make-hash-table))
         (folded-rev   '())
         (projected
          (map (lambda (s)
                 (using (sp s :- ics-org-element-section-spec)
                   (let* ((eff (cond
                                 ((fx= sp.emmu-stratum 0) 'L3)
                                 ((not progressive?) 'L3)
                                 ((member sp.id l3-chosen) 'L3)
                                 ((eq? sp.disclosure-level 'L3) 'L1)
                                 (else sp.disclosure-level)))
                          (txt (if (eq? eff 'L3)
                                 sp.raw-text
                                 (%format-progressive-section-stub sp eff)))
                          (dg  (ics-disclosure-tagged-digest eff txt)))
                     (hash-put! depth-by-pid sp.id (%disclosure-sym->depth eff))
                     (when (and (not (fx= sp.emmu-stratum 0)) (not (eq? eff 'L3)))
                       (set! folded-rev (cons sp.id folded-rev)))
                     (make-ics-org-element-section-spec
                       sp.id sp.source-path sp.title sp.level sp.emmu-stratum sp.c4-rank
                       sp.after-ids sp.supports-ids eff sp.tenant-domain
                       sp.byte-start sp.byte-end dg sp.raw-content-digest txt))))
               sections))
         (bundle
          (and elem-graph
               (let* ((g     (.ref elem-graph 'graph))
                      (nodes (map yuanxu-graph-node-payload (yuanxu-graph-nodes g)))
                      (hdiscs
                       (let lp ((ns nodes) (acc '()))
                         (if (null? ns)
                           (reverse acc)
                           (let ((nd (car ns)))
                             (if (eq? (.ref nd 'label) 'OrgHeadline)
                               (let* ((pid (.ref nd 'propertyId))
                                      (d   (or (hash-get depth-by-pid pid) 3)))
                                 (lp (cdr ns)
                                     (cons (.o (identity := (.ref nd 'identity))
                                               (depth := d)
                                               (frontierRole := (if (fx< d 3) 'settled 'active))
                                               (ownerActor := ""))
                                           acc)))
                               (lp (cdr ns) acc))))))
                      (dgraph (.o (headlineDisclosures := hdiscs)
                                  (flashGuidancePrompt := ""))))
                 (agentic-ai-lab-ai-agentic-context-render-progressive-bundle elem-graph dgraph)))))
    (if bundle
      (make-ics-progressive-projection-receipt
        projected l3-chosen (reverse folded-rev)
        (.ref bundle 'raw-org-bytes)
        (.ref bundle 'disclosed-slice-bytes)
        (.ref bundle 'omitted-bytes)
        (.ref bundle 'compression-ratio-pct)
        (.ref bundle 'omission-receipt)
        bundle)
      (let* ((raw-b  (apply + (map (lambda (s) (u8vector-length (string->utf8 (ics-org-element-section-spec-raw-text s)))) sections)))
             (disc-b (apply + (map (lambda (s) (u8vector-length (string->utf8 (ics-org-element-section-spec-raw-text s)))) projected)))
             (omit-b (max 0 (fx- raw-b disc-b)))
             (pct    (if (fx> raw-b 0) (quotient (* omit-b 100) raw-b) 0)))
        (make-ics-progressive-projection-receipt
          projected l3-chosen (reverse folded-rev) raw-b disc-b omit-b pct '() #f)))))

;; Exact `O(blast_radius)` transitive causal closure along `:AFTER:` / `:DEPENDS_ON:`
;; edges (`edges` is a list of `(src-id . dst-id)` meaning `dst` depends on `src`).
;; Proved in `OrgContractEmmuKvLayerSafety.lean` Theorem OC-3 & `[RED-NEG 104]`.
(def (ics-compute-org-dred-blast-radius
       (after-edges : :list)
       (edited-ids : :list)) => :list
  (let ((visited (make-hash-table))
        (order   '()))
    (let expand ((queue edited-ids))
      (when (pair? queue)
        (let ((cur (car queue)))
          (if (hash-key? visited cur)
            (expand (cdr queue))
            (begin
              (hash-put! visited cur #t)
              (set! order (cons cur order))
              (let ((next (let lp ((es after-edges) (acc '()))
                            (if (null? es)
                              acc
                              (let ((e (car es)))
                                (if (and (string=? (car e) cur)
                                         (not (hash-key? visited (cdr e))))
                                  (lp (cdr es) (cons (cdr e) acc))
                                  (lp (cdr es) acc)))))))
                (expand (append (cdr queue) next))))))))
    (reverse order)))

(def (%sort-specs-c4 (specs : :list)) => :list
  (c4-stable-sort
    specs
    (lambda (a b)
      (using ((sa a :- ics-org-element-section-spec)
              (sb b :- ics-org-element-section-spec))
        (or (fx< sa.c4-rank sb.c4-rank)
            (and (fx= sa.c4-rank sb.c4-rank)
                 (string<? sa.content-digest sb.content-digest)))))))

(def (%cut-root-verify-track scanned)
  (let* ((props (agentic-ai-lab-ai-agentic-context-org-properties-from-entries
                  (.ref scanned 'bytes)
                  (.ref scanned 'prop-entries)))
         (hit   (find (lambda (p)
                        (and (eq? (.ref p 'container-kind) 'OrgFile)
                             (agentic-ai-lab-ai-agentic-context-org-property-key? p "EMUU_VERIFY_TRACK")))
                      props)))
    (and hit (.ref hit 'value))))

(def (%tracks-monotone? (tracks : :list)) => :boolean
  (let lp ((xs tracks) (strict-seen? #f))
    (cond
      ((null? xs) #t)
      ((and strict-seen? (string? (car xs)) (string=? (car xs) "measure-conserving-splice")) #f)
      (else
       (lp (cdr xs)
           (or strict-seen? (and (string? (car xs)) (string=? (car xs) "strict-bit-zero-ulp"))))))))

;; Resolve a full POO or L1-JSON `OrgContextLayer.` DAG via `agentic-ai-lab`
;; `resolve-org-context-layers` + `InferenceContextOrgContractCatalog`.
;; Fail-closed on hard `:org-contract` failures, DAG cycles, duplicate global `:ID:`s,
;; missing/shadowed Stratum-0 Anchors, or child `:EMUU_VERIFY_TRACK:` downgrades
;; (`MultiLayerProgressiveEmmuKvSafety.lean` Theorem MLP-2 & `[RED-NEG-MLP-1]`);
;; preserves non-blocking soft `warning` advisories for divergent streaming prose.
(def (ics-resolve-org-contract-layer-dag
       entry-spec
       (read-source-fn #f)
       catalog: (catalog InferenceContextOrgContractCatalog)
       generation: (generation : :fixnum := 1)
       extra-rules: (extra-rules : :list := '())) => ics-org-layer-resolution
  (with-catch
    (lambda (err)
      (make-ics-org-layer-resolution
        #f 'org-contract-violation-rejected (exception->string err)
        "" '() '() '() '() '() '() #f))
    (lambda ()
      (let* ((lg       (resolve-org-context-layers
                         entry-spec read-source-fn
                         catalog: catalog
                         generation: generation
                         extra-rules: extra-rules))
             (prescan  (.ref lg 'prescanned-docs))
             (cuts     (.ref lg 'ordered-cuts))
             (scanned-cuts
              (map (lambda (cut)
                     (let* ((sp  (.ref cut 'identity))
                            (scn (or (hash-get prescan sp)
                                     (org-scan-projection-document (.ref cut 'source)))))
                       (cons sp scn)))
                   cuts))
             (tracks   (map (lambda (p) (%cut-root-verify-track (cdr p))) scanned-cuts))
             (all-secs (apply append
                              (map (lambda (p)
                                     (ics-extract-org-element-sections-from-scanned (cdr p) (car p)))
                                   scanned-cuts)))
             (anchors  (filter (lambda (s) (fx= (ics-org-element-section-spec-emmu-stratum s) 0)) all-secs))
             (sibs     (%sort-specs-c4
                         (filter (lambda (s) (fx= (ics-org-element-section-spec-emmu-stratum s) 1)) all-secs)))
             (ephems   (filter (lambda (s) (fx>= (ics-org-element-section-spec-emmu-stratum s) 2)) all-secs))
             (edges    (apply append
                              (map (lambda (s)
                                     (let ((dst (ics-org-element-section-spec-id s)))
                                       (map (lambda (src) (cons src dst))
                                            (ics-org-element-section-spec-after-ids s))))
                                   all-secs))))
        (cond
          ((null? anchors)
           (make-ics-org-layer-resolution
             #f 'missing-stratum-zero-anchor "No :EMUU_STRATUM: 0 Anchor declared"
             (.ref lg 'layer-digest) (.ref lg 'ordered-paths)
             (.ref lg 'contract-advisories) '() sibs ephems edges lg))
          ((fx> (length anchors) 1)
           (make-ics-org-layer-resolution
             #f 'duplicate-stratum-zero-anchor-rejected
             "Multiple :EMUU_STRATUM: 0 Anchors declared across OrgContextLayer DAG"
             (.ref lg 'layer-digest) (.ref lg 'ordered-paths)
             (.ref lg 'contract-advisories) anchors sibs ephems edges lg))
          ((not (%tracks-monotone? tracks))
           (make-ics-org-layer-resolution
             #f 'verify-track-downgrade-rejected
             "Child OrgContextLayer cannot downgrade strict-bit-zero-ulp to measure-conserving-splice"
             (.ref lg 'layer-digest) (.ref lg 'ordered-paths)
             (.ref lg 'contract-advisories) anchors sibs ephems edges lg))
          (else
           (make-ics-org-layer-resolution
             #t 'org-contract-layer-admitted #f
             (.ref lg 'layer-digest) (.ref lg 'ordered-paths)
             (.ref lg 'contract-advisories) anchors sibs ephems edges lg)))))))
