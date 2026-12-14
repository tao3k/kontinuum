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
;;;     `O(blast_radius)` `emmu-dred-invalidate-native!` (`OrgContractEmmuKvLayerSafety.lean`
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
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string
                 c4-stable-sort)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-properties
                 agentic-ai-lab-ai-agentic-context-org-property-key?)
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
  InferenceContextOrgContractCatalog
  (struct-out ics-org-element-section-spec)
  (struct-out ics-org-layer-resolution)
  ics-canonicalize-org-section-sep
  ics-extract-org-element-sections
  ics-extract-org-element-sections-from-scanned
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

;; Native POO extension of `DefaultOrgContractCatalog` registering Kontinuum's schema.
(def InferenceContextOrgContractCatalog
  (.o (:: @ DefaultOrgContractCatalog)
      (inference-emmu-kv := InferenceContextEmmuKvContractSchema.)))

;; Structured Org Elements section extracted directly from single-pass
;; `org-scan-projection-document` (ZERO positional heuristics!).
(defstruct ics-org-element-section-spec
  ((id               : :string)
   (source-path      : :string)
   (title            : :string)
   (level            : :fixnum)
   (emmu-stratum     : :fixnum)  ;; 0 = Anchor, 1 = Orthogonal Slab, 2 = Ephemeral
   (c4-rank          : :fixnum)
   (after-ids        : :list)    ;; causal dependencies from `:AFTER:` / `:DEPENDS_ON:`
   (supports-ids     : :list)    ;; symbolic GQL links from `:SUPPORTS:`
   (disclosure-level : :symbol)  ;; 'L0 | 'L1 | 'L2 | 'L3
   (tenant-domain    : :t)       ;; `#f` or explicit `:TENANT_DOMAIN:` string
   (byte-start       : :fixnum)
   (byte-end         : :fixnum)
   (content-digest   : :string)
   (raw-text         : :string))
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
               (tx    (ics-canonicalize-org-section-sep (utf8-byte-slice bytes bs be)))
               (dg    (number->string (c4-fnv1a-64-string tx))))
          (lp (cdr xs)
              (fx+ idx 1)
              (cons (make-ics-org-element-section-spec
                      id source-path title (.ref h 'level) stratum c4-rk
                      after supps dlev tdom bs be dg tx)
                    acc)))))))

;; Single-pass convenience entry point over raw UTF-8 Org text (unbounded section count).
(def (ics-extract-org-element-sections
       (org-text : :string)
       (source-path : :string := "session/inline.org")) => :list
  (ics-extract-org-element-sections-from-scanned
    (org-scan-projection-document org-text)
    source-path))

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

;; Resolve a full POO or L1-JSON `OrgContextLayer.` DAG via `agentic-ai-lab`
;; `resolve-org-context-layers` + `InferenceContextOrgContractCatalog`.
;; Fail-closed on hard `:org-contract` failures, DAG cycles, or duplicate global `:ID:`s;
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
             (all-secs (apply append
                              (map (lambda (cut)
                                     (let* ((sp  (.ref cut 'identity))
                                            (scn (or (hash-get prescan sp)
                                                     (org-scan-projection-document (.ref cut 'source)))))
                                       (ics-extract-org-element-sections-from-scanned scn sp)))
                                   cuts)))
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
        (if (null? anchors)
          (make-ics-org-layer-resolution
            #f 'missing-stratum-zero-anchor "No :EMUU_STRATUM: 0 Anchor declared"
            (.ref lg 'layer-digest) (.ref lg 'ordered-paths)
            (.ref lg 'contract-advisories) '() sibs ephems edges lg)
          (make-ics-org-layer-resolution
            #t 'org-contract-layer-admitted #f
            (.ref lg 'layer-digest) (.ref lg 'ordered-paths)
            (.ref lg 'contract-advisories) anchors sibs ephems edges lg))))))
