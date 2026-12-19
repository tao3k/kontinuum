;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Profiles.Config
;;; Feature:   GrammarCatalogConfigDomain
;;;
;;; Canonical L1 `json-proto` Grammar Catalog Profile & Dynamic Config Domain.
;;; Unifies built-in `gerbil-parser` packs, operator/ASP/Marlin registrations,
;;; and meta-grammar self-synthesized DSLs onto one declarative POO domain
;;; (`grammars:`) with bounded compilation limits, two-stage promotion safety,
;;; turn-pinned snapshots, and zero hot-path IPC invariants.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutex, ZERO `Any`.

(import (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        "types.ss")

(export
  (struct-out grammar-catalog-desc)
  GrammarCatalogContract
  grammar-catalog-proto->desc
  GrammarCatalogJson
  GrammarCatalogProfile.
  validate-grammar-catalog-proto!
  GrammarCatalogConfigDomain.)

(define-proto-struct
  (grammar-catalog-desc
   GrammarCatalogContract
   %grammar-catalog-proto->desc-raw
   tao3k/kontinuum#grammar-catalog-desc)
  ((profile-id                        :symbol  ProtoSymbol          'grammar-catalog-default)
   (default-grammar-id                :symbol  ProtoSymbol          'json-object)
   (active-grammar-ids                :list    (ProtoList ProtoSymbol) '(json-object tool-call-json plan-dsl sexpr-code))
   ;; Cold sandbox ceiling slots (`hot-swappable? = #f`): bound LR automaton memory.
   (max-lr-states                     :fixnum  ProtoInteger         4096)
   (max-productions                   :fixnum  ProtoInteger         1024)
   ;; Hot-swappable synthesis & latency governance bounds.
   (max-compile-ms                    :fixnum  ProtoInteger         50)
   (min-seen-for-auto-synthesis       :fixnum  ProtoInteger         2)
   (cached-lr-step-max-us             :fixnum  ProtoInteger         50)
   (allow-meta-grammar-synthesis      :boolean ProtoBool            #t)
   ;; Fail-closed formal safety invariants (MUST remain `#t`).
   (require-spec-complete-for-r1-hard :boolean ProtoBool            #t)
   (require-bpe-roundtrip-for-r1-hard :boolean ProtoBool            #t)
   (turn-pin-grammar-snapshot         :boolean ProtoBool            #t)
   (zero-hot-path-ipc                 :boolean ProtoBool            #t)))

(def (%grammar-id-list-unique? syms) => :boolean
  (if (let lp ((xs syms) (seen '()))
        (cond
          ((null? xs) #t)
          ((memq (car xs) seen) #f)
          (else (lp (cdr xs) (cons (car xs) seen)))))
    #t
    #f))

(def (%safe-grammar-id-lead-char? (c : :char)) => :boolean
  (if (or (and (char>=? c #\a) (char<=? c #\z))
          (and (char>=? c #\A) (char<=? c #\Z))
          (and (char>=? c #\0) (char<=? c #\9)))
    #t
    #f))

(def (%safe-grammar-id-char? (c : :char)) => :boolean
  (if (or (%safe-grammar-id-lead-char? c)
          (char=? c #\-)
          (char=? c #\_)
          (char=? c #\.))
    #t
    #f))

(def (%valid-grammar-id-symbol? s) => :boolean
  (if (and (symbol? s)
           (let* ((str (symbol->string s))
                  (len (string-length str)))
             (and (fx> len 0)
                  (fx<= len 96)
                  (%safe-grammar-id-lead-char? (string-ref str 0))
                  (let lp ((i 0))
                    (cond
                      ((fx>= i len) #t)
                      ((not (%safe-grammar-id-char? (string-ref str i))) #f)
                      ((and (char=? (string-ref str i) #\.)
                            (fx< (fx+ i 1) len)
                            (char=? (string-ref str (fx+ i 1)) #\.))
                       #f)
                      (else (lp (fx+ i 1))))))))
    #t
    #f))

(def (validate-grammar-catalog-proto! proto)
  (unless (object? proto)
    (error "GrammarCatalog: prototype must be a POO object" proto))
  (let ((prof-id  (.@ proto profile-id))
        (def-id   (.@ proto default-grammar-id))
        (act-ids  (.@ proto active-grammar-ids))
        (max-st   (.@ proto max-lr-states))
        (max-pr   (.@ proto max-productions))
        (max-ms   (.@ proto max-compile-ms))
        (min-seen (.@ proto min-seen-for-auto-synthesis))
        (max-us   (.@ proto cached-lr-step-max-us))
        (synth?   (.@ proto allow-meta-grammar-synthesis))
        (req-sc?  (.@ proto require-spec-complete-for-r1-hard))
        (req-bpe? (.@ proto require-bpe-roundtrip-for-r1-hard))
        (pin?     (.@ proto turn-pin-grammar-snapshot))
        (no-ipc?  (.@ proto zero-hot-path-ipc)))
    (unless (%valid-grammar-id-symbol? prof-id)
      (error "GrammarCatalog: profile-id must be a safe canonical symbol" prof-id))
    (unless (%valid-grammar-id-symbol? def-id)
      (error "GrammarCatalog: default-grammar-id must be a non-empty safe symbol" def-id))
    (unless (and (list? act-ids) (pair? act-ids) (fx<= (length act-ids) 64))
      (error "GrammarCatalog: active-grammar-ids must be a non-empty list of <= 64 grammar symbols"
             act-ids))
    (unless (%grammar-id-list-unique? act-ids)
      (error "GrammarCatalog: active-grammar-ids must not contain duplicates" act-ids))
    (for-each
      (lambda (gid)
        (unless (%valid-grammar-id-symbol? gid)
          (error "GrammarCatalog: invalid grammar id in active-grammar-ids" gid)))
      act-ids)
    (unless (memq def-id act-ids)
      (error "GrammarCatalog: default-grammar-id must be included in active-grammar-ids"
             (list 'default-grammar-id def-id 'active-grammar-ids act-ids)))
    (unless (and (fixnum? max-st) (fx>= max-st 16) (fx<= max-st 4096))
      (error "GrammarCatalog: max-lr-states violates [16, 4096] sandbox bound" max-st))
    (unless (and (fixnum? max-pr) (fx>= max-pr 8) (fx<= max-pr 2048))
      (error "GrammarCatalog: max-productions violates [8, 2048] sandbox bound" max-pr))
    (unless (and (fixnum? max-ms) (fx>= max-ms 1) (fx<= max-ms 50))
      (error "GrammarCatalog: max-compile-ms violates [1, 50] ms VSync sandbox bound" max-ms))
    (unless (and (fixnum? min-seen) (fx>= min-seen 2) (fx<= min-seen 64))
      (error "GrammarCatalog: min-seen-for-auto-synthesis violates [2, 64] ROI gate bound" min-seen))
    (unless (and (fixnum? max-us) (fx>= max-us 1) (fx<= max-us 50))
      (error "GrammarCatalog: cached-lr-step-max-us violates [1, 50] us hot-path bound" max-us))
    (unless (boolean? synth?)
      (error "GrammarCatalog: allow-meta-grammar-synthesis must be boolean" synth?))
    (unless (eq? req-sc? #t)
      (error "GrammarCatalog: require-spec-complete-for-r1-hard must remain #t (promotion firewall)" req-sc?))
    (unless (eq? req-bpe? #t)
      (error "GrammarCatalog: require-bpe-roundtrip-for-r1-hard must remain #t (BPE exactness)" req-bpe?))
    (unless (eq? pin? #t)
      (error "GrammarCatalog: turn-pin-grammar-snapshot must remain #t (immutable turn pinning)" pin?))
    (unless (eq? no-ipc? #t)
      (error "GrammarCatalog: zero-hot-path-ipc must remain #t (decode-loop IPC prohibition)" no-ipc?))
    proto))

(def (grammar-catalog-proto->desc p) => grammar-catalog-desc
  (validate-grammar-catalog-proto! p)
  (%grammar-catalog-proto->desc-raw p))

(def GrammarCatalogJson
  (json-proto GrammarCatalogContract "../inference/specs/grammar-catalog-default.json"))

(.def (GrammarCatalogProfile. self [GrammarCatalogJson])
  .to-desc: (lambda () (grammar-catalog-proto->desc self))
  .to-json: (lambda () (proto->json-hash GrammarCatalogContract self))
  .extend:  (lambda (layer) (proto-compose layer self)))

(.def (GrammarCatalogConfigDomain. @ [ConfigDomainBase.])
  domain-id:      'grammars
  schema-version: 1
  contract:       GrammarCatalogContract
  base-proto:     GrammarCatalogProfile.
  validator:      grammar-catalog-proto->desc
  cold-slots:     '(max-lr-states max-productions)
  slot-aliases:   (list (cons 'default-grammar
                              (cons 'default-grammar-id #f))
                        (cons 'enabled-grammars
                              (cons 'active-grammar-ids
                                    (lambda (v)
                                      (cond
                                        ((list? v) v)
                                        ((string? v) (list v))
                                        (else v)))))
                        (cons 'synthesis-min-hits
                              (cons 'min-seen-for-auto-synthesis #f)))
  retired-slots:  (list (cons 'bounded-regex-dfa-depth
                              (cons "Removed: bounded regex DFAs are replaced by arbitrary-depth gerbil-parser LR grammars"
                                    'active-grammar-ids))
                        (cons 'direct-unverified-r1-hard
                              (cons "Removed: synthesized grammars must enter shadow soft-mode before SpecComplete promotion"
                                    'require-spec-complete-for-r1-hard))))
