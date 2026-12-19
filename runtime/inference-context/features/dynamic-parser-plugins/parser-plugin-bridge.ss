;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/dynamic-parser-plugins/parser-plugin-bridge
;;;
;;; RFC-0006 Part 6: `DynamicParserPluginBridge` (`REQ-ICS-9`, F8, F10):
;;;   - Zero hardcoded format whitelist: dynamic wait-free CAS-COW registry of
;;;     POO `:gerbil-parser` structural plugins (Org, Markdown, Code, JSON,
;;;     Streaming Prose Discourse Subtrees, or runtime-synthesized ANTLR4/ISO-BNF
;;;     grammars via `:gerbil-parser/language-support/interface`).
;;;   - Exact contiguous lossless byte-span partition verifier (Theorem ICS-11a,
;;;     `[RED-NEG ICS-13a]` / `[RED-NEG 78]`): zero dropped bytes, zero overlaps.
;;;   - BPE merge-free seam certification (Theorem ICS-11c, `[RED-NEG ICS-13c]`):
;;;     certifies hard pre-tokenizer delimiter or `(last(A), first(B)) ∉ MergeTable`.
;;;   - Discourse-Subtree boundary alignment preserving 100% intra-paragraph
;;;     co-reference `(ant, pro]` (Theorem ICS-14b, `[RED-NEG ICS-15b]`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO SpinLocks,
;;; ZERO top-level mutable globals.

(import :std/sync/atomic
        (only-in :clan/poo/object .ref)
        (only-in :gerbil-parser/graph-support/edit utf8-byte-slice)
        (only-in :gerbil-parser/language-support/interface
                 parse-antlr4-source
                 antlr4-source?
                 parse-iso-bnf-source)
        (only-in "./plugins.ss"
                 org-discourse-coref-preserved?
                 org-bpe-seam-default-merge-free?)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-scan
                 org-scan-headlines
                 org-prop-ref)
        :tao3k/kontinuum/compiler/stratum-graph-kv/core
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        "../../ics-types.ss")

(export
  (struct-out ics-plugin-registry)
  create-ics-plugin-registry
  ics-register-parser-plugin!
  ics-lookup-parser-plugin
  ics-list-parser-plugins
  ics-verify-contiguous-byte-spans
  ics-certify-bpe-seam
  ics-discourse-coref-preserved?
  ics-make-org-subtree-plugin
  ics-make-discourse-prose-plugin
  ics-make-antlr4-grammar-plugin
  ics-make-iso-bnf-grammar-plugin
  ics-run-plugin-to-c4-atoms)

;; Instance-owned wait-free CAS-COW plugin registry (zero top-level mutable state).
(defstruct ics-plugin-registry
  ((table-box :~ atomic-box?)) ;; holds immutable hash-table `symbol -> ics-parser-plugin`
  final: #t)

(def (%copy-hash-table-with (ht :~ hash-table?) key val) => :t
  (let ((cp (make-hash-table)))
    (hash-for-each (lambda (k v) (hash-put! cp k v)) ht)
    (hash-put! cp key val)
    cp))

(def (create-ics-plugin-registry (initial-plugins '())) => ics-plugin-registry
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (p)
        (unless (ics-parser-plugin? p)
          (error "create-ics-plugin-registry: expected ics-parser-plugin" p))
        (hash-put! ht (ics-parser-plugin-name p) p))
      initial-plugins)
    (make-ics-plugin-registry (make-atomic-box ht))))

(def (ics-register-parser-plugin!
       (reg : ics-plugin-registry)
       (plugin : ics-parser-plugin)) => :symbol
  (let ((box (ics-plugin-registry-table-box reg))
        (nm  (ics-parser-plugin-name plugin)))
    (let loop ()
      (let* ((old (atomic-box-ref box (memory-order acquire)))
             (nxt (%copy-hash-table-with old nm plugin)))
        (if (eq? (atomic-box-compare-and-swap! box old nxt (memory-order acquire-release)) old)
          nm
          (loop))))))

(def (ics-lookup-parser-plugin (reg : ics-plugin-registry) (name : :symbol))
  (let ((ht (atomic-box-ref (ics-plugin-registry-table-box reg) (memory-order acquire))))
    (hash-ref ht name #f)))

(def (ics-list-parser-plugins (reg : ics-plugin-registry)) => :list
  (let ((ht (atomic-box-ref (ics-plugin-registry-table-box reg) (memory-order acquire))))
    (hash-keys ht)))

;; ============================================================================
;; 1. Exact Contiguous Lossless Byte-Span Verification (Theorem ICS-11a)
;; ============================================================================

(def (ics-verify-contiguous-byte-spans
       (spans : :list)
       (total-bytes : :fixnum)) => :boolean
  (and (fx>= total-bytes 0)
       (let loop ((rem spans) (cursor 0))
         (cond
           ((null? rem) (fx= cursor total-bytes))
           (else
            (let ((sp (car rem)))
              (and (ics-byte-span? sp)
                   (using (s sp :- ics-byte-span)
                     (and (fx= s.byte-start cursor)
                          (fx<= s.byte-start s.byte-end)
                          (fx<= s.byte-end total-bytes)
                          (loop (cdr rem) s.byte-end))))))))))

;; ============================================================================
;; 2. BPE Merge-Free Seam Certification (Theorem ICS-11c, [RED-NEG ICS-13c])
;; ============================================================================

(def (ics-certify-bpe-seam
       (left-id : :string)
       (right-id : :string)
       (left-last-tok : :string)
       (right-first-tok : :string)
       (left-len : :fixnum)
       (right-len : :fixnum)
       (hard-delimiter? : :boolean)
       (merge-table :~ hash-table?)) => ics-bpe-seam-cert
  (let* ((pair-key   (string-append left-last-tok "\x0;" right-first-tok))
         (merge-hit? (and (not hard-delimiter?)
                          (hash-key? merge-table pair-key)))
         (merge-free? (not merge-hit?))
         (certified?  (or hard-delimiter? merge-free?))
         (expected    (fx+ left-len right-len))
         (actual      (if merge-hit? (fxmax 0 (fx- expected 1)) expected)))
    (make-ics-bpe-seam-cert
      left-id right-id hard-delimiter? merge-free? certified? expected actual)))

;; ============================================================================
;; 3. Discourse-Subtree Co-Reference Boundary Guard (Theorem ICS-14b)
;; ============================================================================

(def (ics-discourse-coref-preserved?
       (ant-pos : :fixnum)
       (pro-pos : :fixnum)
       (cut-pos : :fixnum)) => :boolean
  ;; Single Source of Truth delegation to standalone `Runtime.InferenceContext`.
  (org-discourse-coref-preserved? ant-pos pro-pos cut-pos))

;; ============================================================================
;; 4. Generic Native `:gerbil-parser` Structural Plugins (Zero Format Whitelist)
;; ============================================================================

(def (%default-hard-newline-delim? (left-text : :string) (right-text : :string)) => :boolean
  (org-bpe-seam-default-merge-free? left-text right-text))

;; Split UTF-8 bytes using native Orgize single-pass event stream (`org-scan-headlines`
;; from `tao3k/agentic-ai-lab`) with exact 100% lossless contiguous byte coverage.
;; Never fooled by `*` inside `#+BEGIN_SRC` blocks; zero hand-rolled Org string scanning!
(def (%split-org-subtrees-bytes (text : :string)) => :list
  (let* ((bv  (string->utf8 text))
         (len (u8vector-length bv)))
    (if (fx= len 0)
      '()
      (let-values (((headlines _all-props _root-props) (org-scan-headlines text)))
        (let ((tops (filter (lambda (h) (not (.ref h 'parent-id))) headlines)))
          (if (null? tops)
            (list (make-ics-byte-span "org-subtree-0" 'org-subtree 0 len -1 -1))
            (let* ((first-start (.ref (car tops) 'start))
                   (init-acc (if (fx> first-start 0)
                               (list (make-ics-byte-span "org-preamble" 'org-subtree 0 first-start -1 -1))
                               '())))
              (let loop ((rest tops) (idx 0 :- :fixnum) (acc init-acc :- :list))
                => :list
                (let* ((h (car rest))
                       (s (.ref h 'start))
                       (e (if (null? (cdr rest)) len (.ref (cadr rest) 'start)))
                       (pid (org-prop-ref (.ref h 'properties) "ID"))
                       (span-id (if (and (string? pid) (fx> (string-length pid) 0))
                                  pid
                                  (string-append "org-subtree-" (number->string idx))))
                       (sp (make-ics-byte-span span-id 'org-subtree s e -1 -1)))
                  (if (null? (cdr rest))
                    (reverse (cons sp acc))
                    (loop (cdr rest) (fx+ idx 1) (cons sp acc))))))))))))

(def (ics-make-org-subtree-plugin) => ics-parser-plugin
  (make-ics-parser-plugin
    'org-subtree-cst
    'org-subtree
    %split-org-subtrees-bytes
    %default-hard-newline-delim?))

;; Split streaming prose strictly on blank-line Discourse-Subtree boundaries (`\n\n`)
;; so intra-paragraph pronoun/antecedent co-reference is NEVER severed (F10).
(def (%split-discourse-paragraphs-bytes (text : :string)) => :list
  (let* ((bv  (string->utf8 text))
         (len (u8vector-length bv)))
    (if (fx= len 0)
      '()
      (let loop ((i 0) (start 0) (idx 0) (acc '()))
        (cond
          ((fx>= i len)
           (reverse (cons (make-ics-byte-span
                            (string-append "discourse-block-" (number->string idx))
                            'discourse-subtree start len start (fxmax start (fx- len 1)))
                          acc)))
          ((and (fx> i (fx+ start 1))
                (fx= (u8vector-ref bv (fx- i 2)) 10)
                (fx= (u8vector-ref bv (fx- i 1)) 10)
                (not (fx= (u8vector-ref bv i) 10)))
           (loop (fx+ i 1) i (fx+ idx 1)
                 (cons (make-ics-byte-span
                         (string-append "discourse-block-" (number->string idx))
                         'discourse-subtree start i start (fx- i 1))
                       acc)))
          (else
           (loop (fx+ i 1) start idx acc)))))))

(def (ics-make-discourse-prose-plugin) => ics-parser-plugin
  (make-ics-parser-plugin
    'streaming-prose-discourse
    'discourse-subtree
    %split-discourse-paragraphs-bytes
    %default-hard-newline-delim?))

;; Dynamically wrap ANY runtime-provided ANTLR4 `.g4` grammar via `:gerbil-parser`
;; into a lossless contiguous structural plugin (validates grammar at registration time).
(def (ics-make-antlr4-grammar-plugin
       (plugin-name : :symbol)
       (g4-source : :string)
       (split-fn : :procedure)) => ics-parser-plugin
  (let ((parsed (parse-antlr4-source (symbol->string plugin-name) "v1" "live" g4-source)))
    (unless (antlr4-source? parsed)
      (error "ics-make-antlr4-grammar-plugin: invalid ANTLR4 grammar source" plugin-name))
    (make-ics-parser-plugin plugin-name 'antlr4-dynamic split-fn %default-hard-newline-delim?)))

;; Dynamically wrap ANY runtime-provided ISO-BNF grammar via `:gerbil-parser`
;; (reusing native ISO-BNF / ISO GQL grammar infrastructure, zero wheel reinvention).
(def (ics-make-iso-bnf-grammar-plugin
       (plugin-name : :symbol)
       (bnf-source : :string)
       (split-fn : :procedure)) => ics-parser-plugin
  (let ((parsed (parse-iso-bnf-source (symbol->string plugin-name) "v1" "live" bnf-source)))
    (unless parsed
      (error "ics-make-iso-bnf-grammar-plugin: invalid ISO-BNF grammar source" plugin-name))
    (make-ics-parser-plugin plugin-name 'iso-bnf-dynamic split-fn %default-hard-newline-delim?)))

;; ============================================================================
;; 5. Plugin Execution -> Certified Lossless `Context-C4-IR` Atoms
;; ============================================================================

(def (ics-run-plugin-to-c4-atoms
       (reg : ics-plugin-registry)
       (plugin-name : :symbol)
       (text : :string)
       (anchor-id : :string)
       (stratum : :fixnum)
       (vt-start : :fixnum)
       (kt-start : :fixnum)
       (orthogonal? : :boolean)) => :list
  (let ((plugin (ics-lookup-parser-plugin reg plugin-name)))
    (unless plugin
      (error "ics-run-plugin-to-c4-atoms: unregistered dynamic parser plugin" plugin-name))
    (let* ((bv        (string->utf8 text))
           (total-len (u8vector-length bv))
           (spans     ((ics-parser-plugin-split-fn plugin) text)))
      (unless (ics-verify-contiguous-byte-spans spans total-len)
        (error "ics-run-plugin-to-c4-atoms: plugin violated lossless contiguous byte partition"
               plugin-name total-len))
      (map
        (lambda (sp)
          (using (s sp :- ics-byte-span)
            (let* ((slice-raw (utf8-byte-slice bv s.byte-start s.byte-end))
                   (slice-str (if (u8vector? slice-raw) (utf8->string slice-raw) slice-raw))
                   (tok-est   (fxmax 1 (fxquotient (fx+ (fx- s.byte-end s.byte-start) 3) 4)))
                   (digest    (number->string (c4-fnv1a-64-string slice-str))))
              (create-context-ir-atom
                s.span-id
                stratum
                tok-est
                parents: (if (string=? anchor-id "") '() (list anchor-id))
                content-digest: digest
                orthogonal?: orthogonal?
                bitemporal: (make-open-bitemporal-interval vt-start kt-start)
                read-set: (list s.span-id)
                write-set: (list s.span-id)
                contract-handle: 'ast))))
        spans))))
