;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-1 Thin Facade over Native Yuanxu `json-proto`
;;; (`:tao3k/yuanxu/modules/json-schema/json-proto`).
;;;
;;; Converges ALL `json-proto` decoding, layering (`record-defaults`,
;;; `record-extend`, `proto-compose`), and recursive serialization
;;; (`proto->json-hash`) directly onto Yuanxu's canonical implementation —
;;; keeping ZERO duplicated JSON-proto engine logic in Kontinuum while
;;; preserving Plane-1 `Proto*` strict-finite scalar contracts and
;;; `define-proto-struct` for existing Kontinuum profiles.

(import :std/sync/atomic
        (only-in :clan/poo/object
                 object? .o .ref .slot? make-object $constant-slot-spec)
        (only-in :clan/poo/type
                 Record String Bool List Union Exactly OrFalse Enum
                 validate element? TypeError?
                 <-json json<- sexp<- :sexp)
        (only-in :clan/poo/number Integer Real)
        (only-in :tao3k/yuanxu/modules/json-schema/json-proto
                 json-proto
                 json-proto-at
                 json-proto-file
                 json-proto-datum
                 json-proto-text
                 json-proto-decode
                 record-defaults
                 record-extend
                 proto-compose
                 proto->json-hash))

(export Record
        String
        Bool
        Integer
        Real
        List
        Union
        Exactly
        OrFalse
        Enum
        validate
        element?
        TypeError?
        <-json
        json<-
        sexp<-
        :sexp
        ProtoString
        ProtoNonEmptyString
        ProtoSymbol
        ProtoBool
        ProtoInteger
        ProtoReal
        ProtoEnum
        ProtoSymbolEnum
        ProtoList
        ProtoRecord
        define-proto-struct
        record-defaults
        record-extend
        json-proto
        json-proto-at
        json-proto-file
        json-proto-datum
        json-proto-text
        json-proto-decode
        proto-compose
        proto->json-hash
        json-proto-codec-fault-count
        reset-json-proto-codec-fault-count!)

(def *json-proto-codec-fault-count* (make-atomic-fxbox 0))
(def (json-proto-codec-fault-count) => :fixnum
  (atomic-fxbox-ref *json-proto-codec-fault-count* (memory-order acquire)))
(def (reset-json-proto-codec-fault-count!) => :void
  (atomic-fxbox-set! *json-proto-codec-fault-count* 0 (memory-order release))
  (void))

(def (%make-proto-scalar kind-sym base-type pred-fn decode-fn encode-fn err-msg)
  (let ((vfn (lambda (raw)
               (let ((decoded (decode-fn raw)))
                 (if (pred-fn decoded) decoded (error err-msg raw))))))
    (.o kind: kind-sym
        base: base-type
        .element?: pred-fn
        .validate: (lambda (x (ctx '())) (if (pred-fn x) x (error err-msg x ctx)))
        .<-json: vfn
        .json<-: encode-fn
        validate: vfn)))

(def ProtoString
  (%make-proto-scalar 'string String
    (lambda (v) (element? String v))
    (lambda (v) (validate String (<-json String v)))
    (lambda (v) (json<- String v))
    "json-proto: expected string"))

(def ProtoNonEmptyString
  (%make-proto-scalar 'non-empty-string String
    (lambda (v) (and (element? String v) (fx> (string-length v) 0)))
    (lambda (v) (validate String (<-json String v)))
    (lambda (v) (json<- String v))
    "json-proto: expected non-empty string"))

(def ProtoSymbol
  (%make-proto-scalar 'symbol String
    symbol?
    (lambda (v)
      (cond ((and (element? String v) (fx> (string-length v) 0))
             (string->symbol (validate String (<-json String v))))
            ((symbol? v) v)
            (else (error "json-proto: expected non-empty symbol string" v))))
    (lambda (v) (if (symbol? v) (symbol->string v) (json<- String v)))
    "json-proto: expected non-empty symbol string"))

(def ProtoBool
  (%make-proto-scalar 'bool Bool
    (lambda (v) (element? Bool v))
    (lambda (v) (validate Bool (<-json Bool v)))
    (lambda (v) (json<- Bool v))
    "json-proto: expected bool"))

(def ProtoInteger
  (%make-proto-scalar 'integer Integer
    (lambda (v) (and (element? Integer v) (exact? v)))
    (lambda (v)
      (unless (and (integer? v) (exact? v))
        (error "json-proto: expected exact integer" v))
      (validate Integer (<-json Integer v)))
    (lambda (v) (json<- Integer v))
    "json-proto: expected exact integer"))

(def ProtoReal
  (%make-proto-scalar 'real Real
    (lambda (v) (and (element? Real v) (finite? v)))
    (lambda (v)
      (unless (and (real? v) (finite? v))
        (error "json-proto: expected finite real" v))
      (validate Real (<-json Real v)))
    (lambda (v) (json<- Real v))
    "json-proto: expected finite real"))

(def (ProtoEnum allowed-vals)
  (unless (and (list? allowed-vals) (pair? allowed-vals))
    (error "json-proto: ProtoEnum requires non-empty allowed list" allowed-vals))
  (let* ((union-type (apply Union (map Exactly allowed-vals)))
         (pred (lambda (v) (and (string? v) (element? union-type v))))
         (vfn  (lambda (v)
                 (if (and (string? v) (element? union-type v))
                   (validate union-type (<-json union-type v))
                   (error "json-proto: value not in allowed enum" (list 'value v) (list 'allowed allowed-vals))))))
    (.o kind: 'enum base: union-type allowed: allowed-vals
        .element?: pred .validate: (lambda (x (ctx '())) (if (pred x) x (vfn x)))
        .<-json: vfn .json<-: (lambda (v) (json<- union-type v)) validate: vfn)))

(def (ProtoSymbolEnum allowed-entries)
  (unless (and (list? allowed-entries) (pair? allowed-entries))
    (error "json-proto: ProtoSymbolEnum requires non-empty allowed list" allowed-entries))
  (let* ((allowed-strs (map (lambda (x) (if (symbol? x) (symbol->string x) x)) allowed-entries))
         (union-type (apply Union (map Exactly allowed-strs)))
         (pred (lambda (v) (and (symbol? v) (element? union-type (symbol->string v)))))
         (vfn  (lambda (v)
                 (let ((s (cond ((string? v) v) ((symbol? v) (symbol->string v)) (else #f))))
                   (if (and s (element? union-type s))
                     (string->symbol (validate union-type (<-json union-type s)))
                     (error "json-proto: symbol value not in allowed enum" (list 'value v) (list 'allowed allowed-strs)))))))
    (.o kind: 'symbol-enum base: union-type allowed: allowed-strs
        .element?: pred .validate: (lambda (x (ctx '())) (if (pred x) x (vfn x)))
        .<-json: vfn .json<-: (lambda (v) (if (symbol? v) (symbol->string v) (json<- union-type v))) validate: vfn)))

(def (%record-type? type)
  (and (object? type) (.slot? type 'effective-slots) (.slot? type 'proto)))

(def (ProtoList elem-type)
  (let ((vfn (lambda (v)
               (unless (list? v) (error "json-proto: expected JSON array" v))
               (if (%record-type? elem-type)
                 (let ((base (record-defaults elem-type)))
                   (map (lambda (item) (proto-compose (json-proto-datum elem-type item source: "<array-element>") base)) v))
                 (map (lambda (item)
                        (if (and (object? elem-type) (.slot? elem-type 'validate))
                          ((.ref elem-type 'validate) item)
                          (validate elem-type (<-json elem-type item))))
                      v))))
        (pred (lambda (v)
                (and (list? v)
                     (let lp ((xs v))
                       (cond ((null? xs) #t)
                             ((%record-type? elem-type) (and (object? (car xs)) (lp (cdr xs))))
                             ((and (object? elem-type) (.slot? elem-type '.element?))
                              (and (element? elem-type (car xs)) (lp (cdr xs))))
                             (else #f)))))))
    (.o kind: 'list elem: elem-type
        .element?: pred .validate: (lambda (x (ctx '())) (if (pred x) x (error "json-proto: invalid list" x ctx)))
        .<-json: vfn
        .json<-: (lambda (v) (map (lambda (it) (if (%record-type? elem-type) (proto->json-hash elem-type it) it)) v))
        validate: vfn)))

(def (ProtoRecord specs)
  (let ((slot-objs
          (map (lambda (sp)
                 (cons (car sp) ($constant-slot-spec (.o type: (cadr sp) default: (caddr sp)))))
               specs)))
    (.o kind: 'record proto: #t
        effective-slots: (make-object slots: slot-objs supers: '() defaults: '()))))

(defsyntax (define-proto-struct stx)
  (syntax-case stx ()
    ((_ (sname cname lower-fn tid) (field ...))
     (let* ((parse (lambda (f)
                     (syntax-case f ()
                       ((fn gt pt dv cv) (list #'fn #'gt #'pt #'dv #'cv))
                       ((fn gt pt dv)    (list #'fn #'gt #'pt #'dv #f)))))
            (rows  (map parse (syntax->list #'(field ...))))
            (ctor  (datum->syntax #'sname
                     (string->symbol (string-append "make-" (symbol->string (syntax->datum #'sname))))))
            (pid   (datum->syntax #'lower-fn (gensym 'proto)))
            (dflds (map (lambda (r) (with-syntax ((fn (car r)) (gt (cadr r))) #'(fn : gt))) rows))
            (cflds (map (lambda (r) (with-syntax ((fn (car r)) (pt (caddr r)) (dv (cadddr r))) #'(list 'fn pt dv))) rows))
            (largs (map (lambda (r)
                          (let ((cv (car (cddddr r))))
                            (with-syntax ((fn (car r)) (gt (cadr r)) (p pid))
                              (if cv
                                (with-syntax ((conv cv)) #'(:- (conv (.ref p 'fn)) gt))
                                #'(:- (.ref p 'fn) gt)))))
                        rows)))
       (with-syntax ((ctor ctor) (p pid) ((df ...) dflds) ((cf ...) cflds) ((la ...) largs))
         #'(begin
             (defstruct sname (df ...) transparent: #t final: #t id: tid)
             (def cname (ProtoRecord (list cf ...)))
             (def (lower-fn p) => sname (ctor la ...))))))))
