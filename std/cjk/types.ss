;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Unboxed Types & Sealed POO Scope Contracts for `Std.Cjk`
;;; (`std/cjk/types.ss`, `SB-34a`).
;;;
;;; Foundational, domain-blind CJK UTF-8 / Unicode classification, punctuation
;;; boundary detection, and shortlist quota descriptors shared cleanly across
;;; `Profiles`, `Runtime.EmmuKv`, `Runtime.DynamicalStability`, and
;;; `Runtime.Residency` (zero duplication, zero C/FFI, zero `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Object)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(declare (block) (standard-bindings) (extended-bindings))

(export
  +CJK-FLAG-IDEOGRAPH+
  +CJK-FLAG-PUNCT+
  +CJK-FLAG-SENTENCE-END+
  (struct-out cjk-shortlist-quota)
  CjkShortlistQuotaType
  StdCjkCodecProtoType
  StdCjkScopeType)

;; Bitmask flags for zero-allocation per-token CJK classification (`u8vector`).
(def +CJK-FLAG-IDEOGRAPH+    1)
(def +CJK-FLAG-PUNCT+        2)
(def +CJK-FLAG-SENTENCE-END+ 4)

;; Single-char-first CJK shortlist quota partition (`SB-32a`, `SB-34a`):
;;   `cjk-single-hanzi + cjk-multi = cjk-total`
;;   `cjk-total + ascii + raw-byte <= remaining-slots`
(defstruct cjk-shortlist-quota
  ((cjk-total        : :fixnum)
   (cjk-single-hanzi : :fixnum)
   (cjk-multi        : :fixnum)
   (ascii            : :fixnum)
   (raw-byte         : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#cjk-shortlist-quota)

(define-type (CjkShortlistQuotaType @ Type.)
  identity: 'std/cjk-shortlist-quota
  .element?: cjk-shortlist-quota?)

(define-type StdCjkCodecProtoType
  (.cc (Record ideograph-codepoint?:    [ProcedureType]
               punct-codepoint?:        [ProcedureType]
               sentence-end-codepoint?: [ProcedureType]
               classify-utf8-token:     [ProcedureType]
               token-flags-from-utf8:   [ProcedureType]
               plan-shortlist-quota:    [ProcedureType])
       identity: 'std/cjk-codec-proto
       sealed: #t))

(define-type StdCjkScopeType
  (.cc (Record ideograph-codepoint?:    [ProcedureType]
               punct-codepoint?:        [ProcedureType]
               sentence-end-codepoint?: [ProcedureType]
               cjk-char?:               [ProcedureType]
               cjk-punct-char?:         [ProcedureType]
               classify-utf8-token:     [ProcedureType]
               token-flags-from-utf8:   [ProcedureType]
               plan-shortlist-quota:    [ProcedureType]
               codec:                   [StdCjkCodecProtoType])
       identity: 'std/cjk-scope
       sealed: #t))
