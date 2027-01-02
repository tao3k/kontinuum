;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-schema-compiler
;;; Feature:   Pure CPU Yuanxu `(json-schema)` Normalization & `:gerbil-parser`
;;;            LALR(1) Grammar Compiler for Universal Structural Collapse.
;;;
;;; Strictly 0-MB-GPU Coordinator-Safe:
;;;   - ZERO GPU/Metal, ZERO `models/`, ZERO `runtime/epistemic-collapse/engine` imports!
;;;   - Single-authority fail-closed pipeline: Yuanxu `(json-schema)` (`$defs`/`$ref`
;;;     resolution + diagnostic check) -> `:gerbil-parser` `LrStructuralZeroDramEngine`.
;;;   - Unsupported schema nodes or unsupported regexes FAIL CLOSED (`#f`).

(import :std/sync/atomic
        :std/encoding/json
        (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :gerbil-parser/src/runtime/identity sha256-text)
        (only-in :tao3k/yuanxu/modules/json-schema/json-schema-normalize
                 yuanxu-json-schema-normalize)
        (only-in :tao3k/yuanxu/modules/json-schema/json-schema-ir
                 yuanxu-json-schema-normalization-schema
                 yuanxu-json-schema-normalization-diagnostics
                 yuanxu-json-schema-diagnostic-severity
                 yuanxu-json-schema-node-kind
                 yuanxu-json-schema-node-value
                 yuanxu-json-schema-object-properties
                 yuanxu-json-schema-property-name
                 yuanxu-json-schema-property-schema
                 yuanxu-json-schema-property-required?)
        (only-in :tao3k/kontinuum/std/algorithms/nodecode-value-refutation-policy
                 +nvpr-max-shortlist-branch+)
        "strategy-codec.ss"
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
                 grammar-turn-snapshot? pin-turn-grammar-snapshot)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/grammar-compiler-frontend
                 compile-antlr4-r1-grammar! compile-json-schema-r1-grammar!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
                 resolve-builtin-structured-ir-pack structured-ir-source-admissible?))

(export
  (import: "strategy-codec.ss")
  slot-dfa-normalize-and-compile-lr-snapshot
  structured-ir-normalize-and-compile-snapshot
  slot-dfa-compiler-cache-hits
  slot-dfa-compiler-faults
  reset-slot-dfa-compiler-stats!)

(def *dfa-compiler-cache-hits* (make-atomic-fxbox 0))
(def *dfa-compiler-faults*     (make-atomic-fxbox 0))

(def (slot-dfa-compiler-cache-hits) => :fixnum
  (atomic-fxbox-ref *dfa-compiler-cache-hits* (memory-order acquire)))

(def (slot-dfa-compiler-faults) => :fixnum
  (atomic-fxbox-ref *dfa-compiler-faults* (memory-order acquire)))

(def (reset-slot-dfa-compiler-stats!) => :void
  (atomic-fxbox-set! *dfa-compiler-cache-hits* 0 (memory-order release))
  (atomic-fxbox-set! *dfa-compiler-faults*     0 (memory-order release))
  (void))

(def (%record-compiler-fault! _e)
  (atomic-fxbox-fetch-add! *dfa-compiler-faults* 1 (memory-order relaxed))
  (void))

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((np (string-length pfx)) (ns (string-length s)))
    (and (fx<= np ns) (string=? pfx (substring s 0 np)))))

(def (%json-deep->alist v)
  (cond
    ((WAList? v) (map (lambda (p) (cons (car p) (%json-deep->alist (cdr p)))) (json->alist v)))
    ((hash-table? v) (map (lambda (p) (cons (car p) (%json-deep->alist (cdr p)))) (hash->list v)))
    ((list? v) (map %json-deep->alist v))
    (else v)))

;; Fail-closed projection from Yuanxu normalized IR to canonical WAList schema.
;; Returns `#f` on any unsupported schema node kind (ZERO silent type weakening).
(def (%yuanxu-node->schema-walist nd)
  (let ((k (yuanxu-json-schema-node-kind nd))
        (v (yuanxu-json-schema-node-value nd)))
    (cond
      ((eq? k 'all-of)
       ;; Yuanxu represents `{type: "string", enum: [...]}` as `(all-of (string) (enum (...)))`.
       (let lp ((xs v) (en #f) (base #f))
         (if (null? xs)
           (or en base)
           (let ((ck (yuanxu-json-schema-node-kind (car xs))))
             (if (or (eq? ck 'enum) (eq? ck 'const))
               (lp (cdr xs) (%yuanxu-node->schema-walist (car xs)) base)
               (lp (cdr xs) en (or base (%yuanxu-node->schema-walist (car xs)))))))))
      ((eq? k 'enum)  (and (pair? v) (walist (list (cons "enum" v)))))
      ((eq? k 'const) (walist (list (cons "const" v))))
      ((eq? k 'object)
       (let* ((props (yuanxu-json-schema-object-properties v))
              (pal   (let lp ((ps props) (acc '()))
                       (if (null? ps)
                         (reverse acc)
                         (let ((sw (%yuanxu-node->schema-walist (yuanxu-json-schema-property-schema (car ps)))))
                           (if sw
                             (lp (cdr ps) (cons (cons (yuanxu-json-schema-property-name (car ps)) sw) acc))
                             #f)))))
              (reqs  (let lp ((ps props) (acc '()))
                       (if (null? ps) (reverse acc)
                         (lp (cdr ps)
                             (if (yuanxu-json-schema-property-required? (car ps))
                               (cons (yuanxu-json-schema-property-name (car ps)) acc)
                               acc))))))
         (and pal (pair? pal)
              (walist (append (list (cons "type" "object") (cons "properties" (walist pal)))
                              (if (pair? reqs) (list (cons "required" reqs)) '()))))))
      ((eq? k 'string)  (walist (list (cons "type" "string"))))
      ((eq? k 'integer) (walist (list (cons "type" "integer"))))
      ((eq? k 'number)  (walist (list (cons "type" "number"))))
      ((eq? k 'boolean) (walist (list (cons "type" "boolean"))))
      ((eq? k 'null)    (walist (list (cons "type" "null"))))
      (else             #f))))

(def (%yuanxu-normalize-json-schema-str (schema-str : :string))
  (with-catch
    (lambda (e) (%record-compiler-fault! e) #f)
    (lambda ()
      (let* ((raw-doc (read-json (open-input-string schema-str)))
             (norm    (yuanxu-json-schema-normalize (%json-deep->alist raw-doc)))
             (diags   (yuanxu-json-schema-normalization-diagnostics norm))
             (has-err (let lp ((ds diags))
                        (and (pair? ds)
                             (or (eq? (yuanxu-json-schema-diagnostic-severity (car ds)) 'error)
                                 (lp (cdr ds))))))
             (proj    (and (not has-err)
                           (%yuanxu-node->schema-walist
                             (yuanxu-json-schema-normalization-schema norm)))))
        (and proj (:- (write-json 'string proj) :string))))))

(def (%safe-word-lit? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (and (fx> n 0)
         (let ((c0 (string-ref s 0))) (or (char-alphabetic? c0) (char=? c0 #\_)))
         (let lp ((i 1)) => :boolean
           (or (fx>= i n)
               (let ((c (string-ref s i)))
                 (and (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_) (char=? c #\-))
                      (lp (fx+ i 1)))))))))

(def (%parse-pure-literal-alternation (pat : :string))
  (let* ((n (string-length pat))
         (inner (if (and (fx>= n 2) (char=? (string-ref pat 0) #\() (char=? (string-ref pat (fx- n 1)) #\)))
                  (substring pat 1 (fx- n 1))
                  pat))
         (ni (string-length inner)))
    (and (fx> ni 0)
         (let lp ((i 0) (start 0) (acc '()))
           (cond
             ((fx>= i ni)
              (let ((parts (reverse (cons (substring inner start ni) acc))))
                (and (fx>= (length parts) 2)
                     (fx<= (length parts) +nvpr-max-shortlist-branch+)
                     (let chk ((xs parts)) (or (null? xs) (and (%safe-word-lit? (car xs)) (chk (cdr xs)))))
                     parts)))
             ((char=? (string-ref inner i) #\|)
              (lp (fx+ i 1) (fx+ i 1) (cons (substring inner start i) acc)))
             (else (lp (fx+ i 1) start acc)))))))

(def (%alternation->antlr4-source (gname : :string) (arms : :list)) => :string
  (let ((out (open-output-string)))
    (display "grammar " out) (display gname out) (display ";\nroot : " out)
    (let lp ((xs arms) (first? #t))
      (when (pair? xs)
        (unless first? (display " | " out))
        (write-char #\' out) (display (car xs) out) (write-char #\' out)
        (lp (cdr xs) #f)))
    (display " ;\n" out)
    (get-output-string out)))

(def (%digest-hex16 (s : :string)) => :string
  (let* ((raw (sha256-text s))
         (hex (if (%str-prefix? "sha256:" raw) (substring raw 7 (string-length raw)) raw)))
    (substring hex 0 (fxmin 16 (string-length hex)))))

;; Single-authority compiler: Yuanxu `(json-schema)` + `:gerbil-parser` LALR(1).
;; Fails closed (`#f`) on any unsupported schema or regex pattern.
(def (slot-dfa-normalize-and-compile-lr-snapshot (kind-str : :string) (payload : :string))
  (cond
    ((or (string=? kind-str "json-schema") (string=? kind-str "json-lines"))
     (let* ((gid (string->symbol (string-append "ecc_lr_" (%digest-hex16 (string-append "lr:" kind-str ":" payload)))))
            (hit (pin-turn-grammar-snapshot gid)))
       (if (grammar-turn-snapshot? hit)
         (begin (atomic-fxbox-fetch-add! *dfa-compiler-cache-hits* 1 (memory-order relaxed)) hit)
         (let ((norm-str (%yuanxu-normalize-json-schema-str payload)))
           (and (string? norm-str)
                (let-values (((ok? _r _e)
                              (compile-json-schema-r1-grammar!
                                gid norm-str
                                mode: (if (string=? kind-str "json-lines") 'stream 'object)
                                promote-hard?: #t)))
                  (and ok? (pin-turn-grammar-snapshot gid))))))))
    ((string=? kind-str "regex")
     (let ((arms (%parse-pure-literal-alternation payload)))
       (and arms
            (let* ((gid-s (string-append "ecc_alt_" (%digest-hex16 (string-append "lr:alt:" payload))))
                   (gid   (string->symbol gid-s))
                   (hit   (pin-turn-grammar-snapshot gid)))
              (if (grammar-turn-snapshot? hit)
                (begin (atomic-fxbox-fetch-add! *dfa-compiler-cache-hits* 1 (memory-order relaxed)) hit)
                (let-values (((ok? _r _e)
                              (compile-antlr4-r1-grammar!
                                gid (%alternation->antlr4-source gid-s arms)
                                corpus-samples: arms promote-hard?: #t)))
                  (and ok? (pin-turn-grammar-snapshot gid))))))))
    ((string=? kind-str "grammar-pack")
     (let ((snap (resolve-builtin-structured-ir-pack payload)))
       (and (structured-ir-source-admissible? #f #f #t #f (grammar-turn-snapshot? snap))
            (begin
              (atomic-fxbox-fetch-add! *dfa-compiler-cache-hits* 1 (memory-order relaxed))
              snap))))
    ((string=? kind-str "antlr4")
     (let* ((gid-s (string-append "ecc_g4_" (%digest-hex16 (string-append "lr:g4:" payload))))
            (gid   (string->symbol gid-s))
            (hit   (pin-turn-grammar-snapshot gid)))
       (if (grammar-turn-snapshot? hit)
         (begin (atomic-fxbox-fetch-add! *dfa-compiler-cache-hits* 1 (memory-order relaxed)) hit)
         (let-values (((ok? _r _e)
                       (compile-antlr4-r1-grammar! gid payload promote-hard?: #t)))
           (let ((snap (and ok? (pin-turn-grammar-snapshot gid))))
             (and (structured-ir-source-admissible? #f #f #f #t (grammar-turn-snapshot? snap))
                  snap))))))
    (else #f)))

(def structured-ir-normalize-and-compile-snapshot slot-dfa-normalize-and-compile-lr-snapshot)
