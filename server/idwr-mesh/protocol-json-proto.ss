;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 (`mount: Server`) Transparent Re-Export of Canonical Plane-1
;;; `json-proto` Codec (`server/idwr-mesh/protocol-json-proto.ss`, `ADR-0144`,
;;; `REQ-JPROTO-24`, `REQ-IDWR-101`).
;;;
;;; Three-in-one deduplication: delegates all `:clan/poo/type` algebraic
;;; contracts and `json-proto` decoder/serializer forms directly to the single
;;; canonical `:tao3k/kontinuum/profiles/inference/json-proto-codec` module
;;; with zero `:clan/poo/mop` overhead, plus thin Plane-3 incremental POO
;;; combinators (`record-defaults`, `record-extend`, `json-proto-file`,
;;; `json-proto-decode`).

(import :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :clan/poo/object
                 object? .+ .o .ref .slot? .all-slots make-object
                 $constant-slot-spec))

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
        record-defaults
        record-extend
        json-proto
        json-proto-at
        json-proto-file
        json-proto-datum
        json-proto-text
        json-proto-decode
        proto-compose
        proto->json-hash)

;; Derive the default POO prototype directly from a `Record` / `ProtoRecord`
;; Contract's declared slot `default:` values (eliminating duplicate `*Base.`
;; prototypes across control-plane modules).
(def (record-defaults type)
  (let ((slots (.ref type 'effective-slots)))
    (make-object
     slots: (let lp ((names (.all-slots slots)) (rows '()))
              (cond
               ((null? names) (reverse rows))
               ((let ((desc (.ref slots (car names))))
                  (and (.slot? desc 'default) (not (void? (.ref desc 'default)))))
                (lp (cdr names)
                    (cons (cons (car names)
                                ($constant-slot-spec (.ref (.ref slots (car names)) 'default)))
                          rows)))
               (else (lp (cdr names) rows))))
     supers: '() defaults: '())))

;; True incremental POO `Record` Contract extension: composes `extra-contract`'s
;; `effective-slots` onto `parent-contract` via `(.+ ...)` without duplicating
;; inherited slot declarations.
(def (record-extend parent-contract extra-contract)
  (.o kind: 'record
      proto: #t
      effective-slots: (.+ (.ref parent-contract 'effective-slots)
                           (.ref extra-contract 'effective-slots))))

(def (json-proto-file contract (path : :string))
  (let ((dir (path-directory path))
        (fn  (path-strip-directory path)))
    (json-proto-at contract fn (if (string=? dir "") "." dir))))

;; Unified 3-in-1 runtime decoder: accepts hash-table datum, JSON text, or
;; file path (`file?: #t`) and incrementally composes onto `base` (defaulting
;; automatically to `(record-defaults contract)`).
(def (json-proto-decode contract input
                        base: (base #f)
                        file?: (file? #f)
                        source: (source "<decode>"))
  (let* ((parent (or base (record-defaults contract)))
         (layer  (cond
                  ((and file? (string? input)) (json-proto-file contract input))
                  ((hash-table? input) (json-proto-datum contract input source: source))
                  ((string? input)
                   (if (= (string-length input) 0)
                     (make-object slots: '() supers: '() defaults: '())
                     (json-proto-text contract input source: source)))
                  (else (error "json-proto-decode: expected hash-table, JSON text, or file path" input)))))
    (.+ parent layer)))
