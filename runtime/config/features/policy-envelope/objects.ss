;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime.Config Feature: Two-Tier Capability-Separated POO Policy Envelope
;;; (`runtime/config/features/policy-envelope/objects.ss`).
;;;
;;; Reusable architectural primitive decoupling runtime policy contracts from
;;; server transport and domain engines:
;;;   1. Compiled `:gerbil-parser` LALR(1) flat-JSON grammar (`flat-json-patch-parser`):
;;;      strictly accepts ONLY flat `{"key": number, ...}` objects and rejects nested
;;;      objects, arrays, strings, duplicate keys, or trailing garbage BEFORE touching
;;;      any POO contract.
;;;   2. Two-Tier Capability Separation:
;;;        - Tier 1 (`TunableFields`): bounded numeric knobs projected to LLM/client JSON
;;;        - Tier 2 (`SealedCore.`):   immutable internal safety invariants NEVER projected
;;;          and fail-closed rejected (`'sealed-key-forbidden`) on any patch attempt.
;;;   3. Coherence-Gated Admission (`coherence-ok?`):
;;;      LLM/external patches are mathematically ONLY admissible while the target session
;;;      is coherent (pre-collapse); once collapsed, LLM patch authority is revoked
;;;      (`'coherence-gate-revoked`) and only deterministic Tier-2 controllers operate.
;;;   4. Wait-free SRFI-230 `atomic-box` snapshot + monotonic `atomic-fxbox` generation +
;;;      atomic rollback + cross-module registry + pure declarative `/v1/admin/policy-envelope/*`
;;;      HTTP dispatch (ZERO hardcoded per-module routes in HTTP server cores).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/encoding/json
        (only-in :clan/poo/object .def .o .@ object?)
        (only-in :std/string/misc string-split)
        (only-in :gerbil-parser/language-support/grammar deflanguage)
        (only-in :gerbil-parser/src/runtime/lexer lex-source)
        (only-in :gerbil-parser/src/runtime/lr-parser
                 lr-parse/prepared)
        (only-in :gerbil-parser/src/runtime/machine
                 parser-machine-runtime)
        (only-in :gerbil-parser/src/runtime/token token-kind token-lexeme))

(export
  flat-json-patch-grammar
  flat-json-patch-parser
  lalr-parse-flat-json-patch
  (struct-out policy-field-spec)
  (struct-out policy-envelope-cell)
  create-policy-envelope-cell
  policy-envelope-cell-snapshot
  policy-envelope-cell-gen
  policy-envelope-cell-tunable-alist
  policy-envelope-cell-project-tunable-json
  policy-envelope-cell-apply-json-patch!
  policy-envelope-cell-rollback!
  policy-envelope-cell-reset!
  policy-envelope-register!
  policy-envelope-lookup
  policy-envelope-list-ids
  policy-envelope-try-http-route!
  PolicyEnvelopeExports
  EnableConfigPolicyEnvelope)

;; ============================================================================
;; 1. Compiled `:gerbil-parser` Conflict-Free LALR(1) Flat-JSON Patch Grammar
;; ============================================================================

(deflanguage flat-json-patch
  (syntax
    (lexical
      (root patch-doc)
      (lex
        (whitespace Whitespace  (whitespace+))
        (str        String      (quoted-string "\""))
        (num        Number      (decimal-digit+))
        (punct      Punctuation (literals "{" "}" ":" "," "." "-"))
        (unknown    Unknown     (fallback)))
      (extras whitespace)
      (keywords)
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (patch-doc
      (node PatchDoc (field body patch-obj)))
    (patch-obj
      (choice
        (node EmptyPatch (seq (literal "{") (literal "}")))
        (node NonEmptyPatch (seq (literal "{") (field members pair-list) (literal "}")))))
    (pair-list
      (choice
        (node PairCons (seq (field head kv-pair) (literal ",") (field tail pair-list)))
        kv-pair))
    (kv-pair
      (node KvPair (seq (field key str) (literal ":") (field val signed-num))))
    (signed-num
      (choice
        (node NegFloat (seq (literal "-") (field intpart num) (literal ".") (field fracpart num)))
        (node NegInt   (seq (literal "-") (field intpart num)))
        (node PosFloat (seq (field intpart num) (literal ".") (field fracpart num)))
        (node PosInt   (field intpart num))))))

(def (%strip-quotes (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx>= n 2)
             (char=? (string-ref s 0) #\")
             (char=? (string-ref s (fx- n 1)) #\"))
      (substring s 1 (fx- n 1))
      s)))

;; Validate and parse a flat JSON numeric patch using the compiled `:gerbil-parser`
;; LALR(1) automaton (`flat-json-patch-parser`).
;; Returns `(values #t alist)` on valid flat object with unique keys, or
;; `(values #f reason-sym)` on syntax violation, nested structure, or duplicate key.
(def (lalr-parse-flat-json-patch (raw-json : :string))
  (if (not (and (string? raw-json) (fx> (string-length raw-json) 0)))
    (values #f 'empty-json-patch)
    (with-catch
      (lambda (_) (values #f 'lalr-syntax-rejected))
      (lambda ()
        (let* ((rt   (parser-machine-runtime flat-json-patch-parser))
               (rawt (lex-source flat-json-patch-parser raw-json))
               (toks (let filt ((xs rawt) (acc '()))
                       (cond
                         ((null? xs) (reverse acc))
                         ((eq? (token-kind (car xs)) 'whitespace) (filt (cdr xs) acc))
                         (else (filt (cdr xs) (cons (car xs) acc))))))
               ;; Compiled conflict-free LALR(1) automaton strictly rejects nested objects,
               ;; arrays, non-numeric values, or trailing tokens before touching any POO envelope.
               (_cst (lr-parse/prepared rt toks)))
          (let lp ((xs toks) (seen (make-hash-table)) (pending-key #f) (num-buf "") (pairs '()))
            (if (null? xs)
              (values #t (reverse pairs))
              (let* ((tk (car xs))
                     (kd (token-kind tk))
                     (lx (token-lexeme tk)))
                (cond
                  ((or (eq? kd 'str) (eq? kd 'String))
                   (let ((k (%strip-quotes lx)))
                     (if (hash-get seen k)
                       (values #f 'duplicate-json-key)
                       (begin
                         (hash-put! seen k #t)
                         (lp (cdr xs) seen k "" pairs)))))
                  ((and pending-key (or (eq? kd 'num) (eq? kd 'Number)
                                        (string=? lx "-") (string=? lx ".")))
                   (lp (cdr xs) seen pending-key (string-append num-buf lx) pairs))
                  ((and pending-key (or (string=? lx ",") (string=? lx "}")))
                   (let ((v (string->number num-buf)))
                     (if (and (fx> (string-length num-buf) 0) (real? v))
                       (lp (cdr xs) seen #f "" (cons (cons pending-key v) pairs))
                       (values #f 'invalid-numeric-literal))))
                  (else
                   (lp (cdr xs) seen pending-key num-buf pairs)))))))))))

;; ============================================================================
;; 2. Two-Tier Capability-Separated POO Policy Cell (SRFI-230 Atomic Snapshot)
;; ============================================================================

;; Bounded Tier-1 field descriptor:
;;   `kind` is `'fixnum` or `'flonum`, bounds `[lo, hi]`, immutable `default`.
(defstruct policy-field-spec
  (key kind lo hi default)
  transparent: #t)

(defstruct policy-envelope-cell
  (id             ;; :symbol
   field-specs    ;; list of `policy-field-spec` (Tier-1 tunable ONLY)
   sealed-keys    ;; list of string keys in Tier-2 SealedCore (NEVER exposed/patchable)
   sealed-core    ;; immutable POO prototype object (Tier-2)
   default-alist  ;; immutable initial Tier-1 `((key . val) ...)`
   state-box      ;; SRFI-230 `atomic-box` holding current Tier-1 alist
   history-box    ;; SRFI-230 `atomic-box` holding bounded rollback stack (list of alists)
   gen-box        ;; SRFI-230 `atomic-fxbox` monotonic generation counter
   on-change-fn)  ;; optional `(lambda (alist) ...)` hook for domain sync
  transparent: #t)

(def (%default-alist-from-specs specs)
  (map (lambda (fs)
         (cons (policy-field-spec-key fs)
               (policy-field-spec-default fs)))
       specs))

(def (create-policy-envelope-cell
       (id : :symbol)
       (field-specs : :list)
       (sealed-keys : :list)
       (sealed-core :~ object?)
       on-change: (on-change-fn #f)) => policy-envelope-cell
  (let ((init-al (%default-alist-from-specs field-specs)))
    (make-policy-envelope-cell
      id field-specs sealed-keys sealed-core init-al
      (make-atomic-box init-al)
      (make-atomic-box '())
      (make-atomic-fxbox 0)
      on-change-fn)))

(def (policy-envelope-cell-snapshot (cell : policy-envelope-cell)) => :list
  (atomic-box-ref (policy-envelope-cell-state-box cell) (memory-order acquire)))

(def (policy-envelope-cell-gen (cell : policy-envelope-cell)) => :fixnum
  (atomic-fxbox-ref (policy-envelope-cell-gen-box cell) (memory-order acquire)))

(def (policy-envelope-cell-tunable-alist (cell : policy-envelope-cell)) => :list
  (policy-envelope-cell-snapshot cell))

;; Strictly project ONLY Tier-1 tunable keys into JSON (ZERO Tier-2 sealed keys ever leaked).
(def (policy-envelope-cell-project-tunable-json (cell : policy-envelope-cell)) => :string
  (let ((ht (make-hash-table)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
              (policy-envelope-cell-snapshot cell))
    (json->string ht)))

(def (%find-field-spec (specs : :list) (k : :string))
  (let lp ((xs specs))
    (cond
      ((null? xs) #f)
      ((string=? (policy-field-spec-key (car xs)) k) (car xs))
      (else (lp (cdr xs))))))

(def (%validate-field-value (fs : policy-field-spec) raw-v)
  (let ((kd (policy-field-spec-kind fs))
        (lo (policy-field-spec-lo fs))
        (hi (policy-field-spec-hi fs)))
    (cond
      ((eq? kd 'fixnum)
       (if (and (integer? raw-v) (exact? raw-v)
                (fx>= raw-v lo) (fx<= raw-v hi))
         (values #t raw-v)
         (values #f 'out-of-envelope)))
      ((eq? kd 'flonum)
       (if (real? raw-v)
         (let ((fv (exact->inexact raw-v)))
           (if (and (flfinite? fv) (fl>= fv (exact->inexact lo)) (fl<= fv (exact->inexact hi)))
             (values #t fv)
             (values #f 'out-of-envelope)))
         (values #f 'out-of-envelope)))
      (else (values #f 'unknown-field-kind)))))

(def (%alist-set al k v)
  (map (lambda (p) (if (string=? (car p) k) (cons k v) p)) al))

;; Coherence-gated, LALR(1)-parsed, all-or-nothing atomic Tier-1 JSON patch!
;;   - `coherence-ok? = #f` => mathematically revokes LLM patch authority (`'coherence-gate-revoked`).
;;   - Any Tier-2 sealed key => rejected (`'sealed-key-forbidden`).
;;   - Any unknown key => rejected (`'unknown-key-rejected`).
;;   - Any out-of-envelope numeric value => rejected (`'out-of-envelope`).
;;   - Valid patch => atomic SRFI-230 swap + history push + monotonic `gen + 1`.
(def (policy-envelope-cell-apply-json-patch!
       (cell : policy-envelope-cell)
       (patch-json : :string)
       coherence-ok?: (coherence-ok? #t))
  (if (not coherence-ok?)
    (values #f 'coherence-gate-revoked)
    (let-values (((ok? parsed-or-err) (lalr-parse-flat-json-patch patch-json)))
      (if (not ok?)
        (values #f parsed-or-err)
        (let* ((specs  (policy-envelope-cell-field-specs cell))
               (sealed (policy-envelope-cell-sealed-keys cell))
               (base   (policy-envelope-cell-snapshot cell)))
          (let lp ((xs parsed-or-err) (cur base))
            (if (null? xs)
              (let ((hist (atomic-box-ref (policy-envelope-cell-history-box cell) (memory-order acquire))))
                (atomic-box-set! (policy-envelope-cell-history-box cell)
                                 (let ((nh (cons base hist)))
                                   (if (fx> (length nh) 16)
                                     (let cut ((ys nh) (k 0) (acc '()))
                                       (if (or (null? ys) (fx>= k 16))
                                         (reverse acc)
                                         (cut (cdr ys) (fx+ k 1) (cons (car ys) acc))))
                                     nh))
                                 (memory-order release))
                (atomic-box-set! (policy-envelope-cell-state-box cell) cur (memory-order release))
                (atomic-fxbox-fetch-add! (policy-envelope-cell-gen-box cell) 1 (memory-order acquire-release))
                (let ((cb (policy-envelope-cell-on-change-fn cell)))
                  (when (procedure? cb) (cb cur)))
                (values #t cur))
              (let* ((k (caar xs))
                     (v (cdar xs)))
                (cond
                  ((member k sealed)
                   (values #f 'sealed-key-forbidden))
                  (else
                   (let ((fs (%find-field-spec specs k)))
                     (if (not fs)
                       (values #f 'unknown-key-rejected)
                       (let-values (((vok? val) (%validate-field-value fs v)))
                         (if (not vok?)
                           (values #f val)
                           (lp (cdr xs) (%alist-set cur k val))))))))))))))))

(def (policy-envelope-cell-rollback! (cell : policy-envelope-cell))
  (let ((hist (atomic-box-ref (policy-envelope-cell-history-box cell) (memory-order acquire))))
    (if (null? hist)
      (values #f 'empty-history)
      (let ((prev (car hist)))
        (atomic-box-set! (policy-envelope-cell-history-box cell) (cdr hist) (memory-order release))
        (atomic-box-set! (policy-envelope-cell-state-box cell) prev (memory-order release))
        (atomic-fxbox-fetch-add! (policy-envelope-cell-gen-box cell) 1 (memory-order acquire-release))
        (let ((cb (policy-envelope-cell-on-change-fn cell)))
          (when (procedure? cb) (cb prev)))
        (values #t prev)))))

(def (policy-envelope-cell-reset! (cell : policy-envelope-cell))
  (let ((def-al (policy-envelope-cell-default-alist cell)))
    (atomic-box-set! (policy-envelope-cell-history-box cell) '() (memory-order release))
    (atomic-box-set! (policy-envelope-cell-state-box cell) def-al (memory-order release))
    (atomic-fxbox-fetch-add! (policy-envelope-cell-gen-box cell) 1 (memory-order acquire-release))
    (let ((cb (policy-envelope-cell-on-change-fn cell)))
      (when (procedure? cb) (cb def-al)))
    def-al))

;; ============================================================================
;; 3. Cross-Module Policy Envelope Registry & Pure Declarative HTTP Dispatch
;; ============================================================================

(def +policy-envelope-registry+ (make-atomic-box '()))

(def (policy-envelope-register! (cell : policy-envelope-cell)) => policy-envelope-cell
  (let ((id (policy-envelope-cell-id cell)))
    (let lp ()
      (let* ((cur (atomic-box-ref +policy-envelope-registry+ (memory-order acquire)))
             (nxt (cons (cons id cell)
                        (let filt ((xs cur) (acc '()))
                          (cond
                            ((null? xs) (reverse acc))
                            ((eq? (caar xs) id) (filt (cdr xs) acc))
                            (else (filt (cdr xs) (cons (car xs) acc))))))))
        (if (atomic-box-compare-and-swap! +policy-envelope-registry+ cur nxt)
          cell
          (lp))))))

(def (policy-envelope-lookup (id : :symbol))
  (let ((p (assq id (atomic-box-ref +policy-envelope-registry+ (memory-order acquire)))))
    (and p (cdr p))))

(def (policy-envelope-list-ids) => :list
  (map car (atomic-box-ref +policy-envelope-registry+ (memory-order acquire))))

(def (%alist->ht al)
  (let ((ht (make-hash-table)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p))) al)
    ht))

;; Pure declarative HTTP feature handler for `/v1/admin/policy-envelope/*`:
;;   - `GET  /v1/admin/policy-envelope/list`
;;   - `GET  /v1/admin/policy-envelope/<id>/tunable`
;;   - `POST /v1/admin/policy-envelope/<id>/patch`
;;   - `POST /v1/admin/policy-envelope/<id>/rollback`
;;   - `POST /v1/admin/policy-envelope/<id>/reset`
;; Returns `(cons status-line hash-table)` if handled, `#f` if path does not match.
(def (policy-envelope-try-http-route!
       (method : :string)
       (path : :string)
       (body : :string)
       coherence-ok?: (coherence-ok? #t))
  (let ((prefix "/v1/admin/policy-envelope/"))
    (if (not (and (fx>= (string-length path) (string-length prefix))
                  (string=? (substring path 0 (string-length prefix)) prefix)))
      #f
      (let* ((tail  (substring path (string-length prefix) (string-length path)))
             (segs  (string-split tail #\/)))
        (cond
          ((and (string=? method "GET") (equal? segs '("list")))
           (cons "200 OK"
                 (list->hash-table
                   (list (cons "ok" #t)
                         (cons "policies" (map symbol->string (policy-envelope-list-ids)))))))
          ((and (pair? segs) (pair? (cdr segs)) (null? (cddr segs)))
           (let* ((id-str (car segs))
                  (act    (cadr segs))
                  (cell   (policy-envelope-lookup (string->symbol id-str))))
             (if (not (policy-envelope-cell? cell))
               (cons "404 Not Found"
                     (list->hash-table
                       (list (cons "ok" #f) (cons "error" "policy_not_found") (cons "policy" id-str))))
               (cond
                 ((and (string=? method "GET") (string=? act "tunable"))
                  (cons "200 OK"
                        (list->hash-table
                          (list (cons "ok" #t)
                                (cons "policy" id-str)
                                (cons "gen" (policy-envelope-cell-gen cell))
                                (cons "tunable" (%alist->ht (policy-envelope-cell-tunable-alist cell)))))))
                 ((and (string=? method "POST") (string=? act "patch"))
                  (let-values (((ok? res) (policy-envelope-cell-apply-json-patch!
                                            cell (if (string? body) body "")
                                            coherence-ok?: coherence-ok?)))
                    (if ok?
                      (cons "200 OK"
                            (list->hash-table
                              (list (cons "ok" #t)
                                    (cons "policy" id-str)
                                    (cons "gen" (policy-envelope-cell-gen cell))
                                    (cons "tunable" (%alist->ht res)))))
                      (cons (if (eq? res 'coherence-gate-revoked) "409 Conflict" "422 Unprocessable Entity")
                            (list->hash-table
                              (list (cons "ok" #f)
                                    (cons "policy" id-str)
                                    (cons "error" (symbol->string res))))))))
                 ((and (string=? method "POST") (string=? act "rollback"))
                  (let-values (((ok? res) (policy-envelope-cell-rollback! cell)))
                    (if ok?
                      (cons "200 OK"
                            (list->hash-table
                              (list (cons "ok" #t)
                                    (cons "policy" id-str)
                                    (cons "gen" (policy-envelope-cell-gen cell))
                                    (cons "tunable" (%alist->ht res)))))
                      (cons "409 Conflict"
                            (list->hash-table
                              (list (cons "ok" #f)
                                    (cons "policy" id-str)
                                    (cons "error" (symbol->string res))))))))
                 ((and (string=? method "POST") (string=? act "reset"))
                  (let ((res (policy-envelope-cell-reset! cell)))
                    (cons "200 OK"
                          (list->hash-table
                            (list (cons "ok" #t)
                                  (cons "policy" id-str)
                                  (cons "gen" (policy-envelope-cell-gen cell))
                                  (cons "tunable" (%alist->ht res)))))))
                 (else
                  (cons "404 Not Found"
                        (list->hash-table '(("ok" . #f) ("error" . "unknown_policy_action")))))))))
          (else
           (cons "404 Not Found"
                 (list->hash-table '(("ok" . #f) ("error" . "invalid_policy_route"))))))))))

;; ============================================================================
;; 4. Canonical Yuanxu Feature Exports
;; ============================================================================

(def PolicyEnvelopeExports
  (.o (feature := 'policy-envelope)
      (owner-module := 'config)
      (policy-envelope-registry := +policy-envelope-registry+)
      (parse-flat-json-patch := lalr-parse-flat-json-patch)
      (create-cell := create-policy-envelope-cell)
      (cell-snapshot := policy-envelope-cell-snapshot)
      (cell-gen := policy-envelope-cell-gen)
      (project-tunable-json := policy-envelope-cell-project-tunable-json)
      (apply-json-patch! := policy-envelope-cell-apply-json-patch!)
      (rollback! := policy-envelope-cell-rollback!)
      (reset! := policy-envelope-cell-reset!)
      (register! := policy-envelope-register!)
      (lookup := policy-envelope-lookup)
      (list-ids := policy-envelope-list-ids)
      (try-http-route! := policy-envelope-try-http-route!)))

(def (EnableConfigPolicyEnvelope (inherited :~ object?))
  (.o (:: self inherited)
      (policy-envelope := PolicyEnvelopeExports)))
