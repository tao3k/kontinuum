;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Compile-Time `defstaged-json-codec` Syntax Macro
;;; (`std/codec/syntax.ss`, ADR-0202 Wave-15).
;;;
;;; Genuine Gerbil high-level syntax (`defsyntax` + `syntax-case` + `with-syntax`
;;; + `stx-identifier`) compiling a purely declarative `:std/list/walist` schema
;;; into BOTH:
;;;   1. A native extensible POO prototype (`<name>Proto. @ StagedJsonCodecBase.`)
;;;   2. A compiled Plane-3 `staged-json-plan` (`<name>-plan`) implementing
;;;      Gerbil `interface StagedWireCodec` & `{:json ...}`
;;;   3. Zero-allocation (`0 B/op`) positional-argument unboxed encoders
;;;      (`<name>-encode-into!` and `<name>-encode-u8`) using compile-time
;;;      unrolled slot dispatch (ZERO `vector` / `list` / `hash` / `string` boxing!).
;;;
;;; Strictly ZERO C/FFI imports and ZERO raw JSON string literals.

(import (only-in :clan/poo/object .def .call)
        :tao3k/kontinuum/std/protocols/types
        "types.ss"
        "staged-json.ss")

(export defstaged-json-codec)

(begin-syntax
  (def (%stx-id ctx . parts)
    (datum->syntax ctx
      (string->symbol
        (apply string-append
               (map (lambda (p)
                      (cond ((string? p) p)
                            ((symbol? p) (symbol->string p))
                            (else (symbol->string (syntax->datum p)))))
                    parts))))))

;; Syntax:
;;   (defstaged-json-codec <name>
;;     format: 'json            ;; or 'sse
;;     [include-done?: #t|#f]   ;; optional for 'sse (defaults to #t)
;;     slots: ((arg1 :str) (arg2 :fx) (arg3 :bool) ...)
;;     schema: (lambda (slot-ref) ...))
(defsyntax (defstaged-json-codec stx)
  (syntax-case stx ()
    ((_ name format: fmt-expr slots: ((sname skind) ...) schema: schema-fn)
     #'(defstaged-json-codec name
         format: fmt-expr
         include-done?: #t
         slots: ((sname skind) ...)
         schema: schema-fn))
    ((_ name format: fmt-expr include-done?: done-expr slots: ((sname skind) ...) schema: schema-fn)
     (let* ((slot-names  (syntax->list #'(sname ...)))
            (slot-kinds  (syntax->list #'(skind ...)))
            (proto-id    (%stx-id #'name #'name "Proto."))
            (plan-id     (%stx-id #'name #'name "-plan"))
            (enc-into-id (%stx-id #'name #'name "-encode-into!"))
            (enc-u8-id   (%stx-id #'name #'name "-encode-u8"))
            (iface-id    (%stx-id #'name #'name "-wire-codec"))
            (slot-alist-items
              (map (lambda (sn sk)
                     (with-syntax ((sn sn) (sk sk))
                       #'(cons 'sn 'sk)))
                   slot-names slot-kinds))
            ;; Compile-time balanced `##fx<` binary decision tree (O(log K) unboxed
            ;; fixnum branches, ZERO `eqv?` linear `case` scan, ZERO vector allocation!).
            (build-fx-tree
              (lambda (items default-stx)
                (let rec ((vec (list->vector items)) (lo 0) (hi (length items)))
                  (cond
                    ((>= lo hi) default-stx)
                    ((= (+ lo 1) hi) (cdr (vector-ref vec lo)))
                    (else
                     (let* ((mid (quotient (+ lo hi) 2))
                            (piv (car (vector-ref vec mid))))
                       (with-syntax ((piv-stx (datum->syntax #'name piv))
                                     (left    (rec vec lo mid))
                                     (right   (rec vec mid hi)))
                         #'(if (##fx< si piv-stx) left right))))))))
            (write-items
              (let lp ((ns slot-names) (ks slot-kinds) (idx 0) (acc '()))
                (if (null? ns)
                  (reverse acc)
                  (let* ((k-sym (syntax->datum (car ks)))
                         (wfn   (cond
                                  ((memq k-sym '(str :str))   #'staged-write-json-escaped-str!)
                                  ((memq k-sym '(fx :fx))     #'staged-write-fixnum-decimal!)
                                  ((memq k-sym '(bool :bool)) #'staged-write-json-bool!)
                                  (else (raise-syntax-error 'defstaged-json-codec
                                          "unsupported slot kind (expected :str, :fx, or :bool)"
                                          stx (car ks))))))
                    (with-syntax ((sn (car ns)) (wfn wfn))
                      (lp (cdr ns) (cdr ks) (+ idx 1)
                          (cons (cons idx #'(wfn dst p cap sn)) acc)))))))
            (len-items
              (let lp ((ns slot-names) (ks slot-kinds) (idx 0) (acc '()))
                (if (null? ns)
                  (reverse acc)
                  (let* ((k-sym (syntax->datum (car ks)))
                         (lfn   (cond
                                  ((memq k-sym '(str :str))   #'staged-escaped-string-byte-len)
                                  ((memq k-sym '(fx :fx))     #'staged-fixnum-decimal-len)
                                  (else                       #'staged-bool-byte-len))))
                    (with-syntax ((sn (car ns)) (lfn lfn))
                      (lp (cdr ns) (cdr ks) (+ idx 1)
                          (cons (cons idx #'(lfn sn)) acc)))))))
            (write-dispatch (build-fx-tree write-items #'-1))
            (len-dispatch   (build-fx-tree len-items   #'0)))
       (with-syntax ((name           #'name)
                     (fmt-expr       #'fmt-expr)
                     (done-expr      #'done-expr)
                     (schema-fn      #'schema-fn)
                     (proto-id       proto-id)
                     (plan-id        plan-id)
                     (enc-into-id    enc-into-id)
                     (enc-u8-id      enc-u8-id)
                     (iface-id       iface-id)
                     ((sn ...)       slot-names)
                     ((sa ...)       slot-alist-items)
                     (write-dispatch write-dispatch)
                     (len-dispatch   len-dispatch))
         #'(begin
             (.def (proto-id @ StagedJsonCodecBase.)
               component-id: 'name
               codec-id: 'name
               wire-format: fmt-expr
               include-sse-done?: done-expr
               slot-specs: (list sa ...)
               .build-schema: schema-fn)
             (def plan-id (.call proto-id .lowered))
             (def iface-id (StagedWireCodec plan-id))
             ;; Zero-allocation (`0 B/op`) unboxed splice into caller `still` `dst` at `off`!
             ;; Static `still` slices are moved inline via `##subu8vector-move!` (0 cross-module calls!).
             (def (enc-into-id (dst : :u8vector) (off : :fixnum) sn ...) => :fixnum
               (let* ((slices  (staged-json-plan-template-slices plan-id))
                      (h-idxs  (staged-json-plan-hole-slot-idxs plan-id))
                      (n-holes (##s64vector-length h-idxs))
                      (cap     (##u8vector-length dst))
                      (s0      (##vector-ref slices 0))
                      (n0      (##u8vector-length s0))
                      (p0      (##fx+ off n0)))
                 (if (##fx> p0 cap)
                   -1
                   (begin
                     (when (##fx> n0 0) (##subu8vector-move! s0 0 n0 dst off))
                     (let lp ((h 0) (p p0))
                       (if (##fx>= h n-holes)
                         (##fx- p off)
                         (let* ((si (:- (##s64vector-ref h-idxs h) :fixnum))
                                (p1 write-dispatch))
                           (if (##fx< p1 0)
                             -1
                             (let* ((sc (##vector-ref slices (##fx+ h 1)))
                                    (nc (##u8vector-length sc))
                                    (p2 (##fx+ p1 nc)))
                               (if (##fx> p2 cap)
                                 -1
                                 (begin
                                   (when (##fx> nc 0) (##subu8vector-move! sc 0 nc dst p1))
                                   (lp (##fx+ h 1) p2))))))))))))
             ;; Exact-sized single-allocation `u8vector` encoder (0 intermediate vector/hash/string)!
             (def (enc-u8-id sn ...) => :u8vector
               (let* ((h-idxs  (staged-json-plan-hole-slot-idxs plan-id))
                      (n-holes (##s64vector-length h-idxs))
                      (tot     (let lp ((h 0) (acc (staged-json-plan-min-bytes plan-id)))
                                 (if (##fx>= h n-holes)
                                   acc
                                   (let ((si (:- (##s64vector-ref h-idxs h) :fixnum)))
                                     (lp (##fx+ h 1) (##fx+ acc len-dispatch))))))
                      (out     (make-u8vector tot 0)))
                 (enc-into-id out 0 sn ...)
                 out))))))))
