;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol String List)
        (only-in :clan/poo/number Integer))
(export JointCutModeString
        JointCutDecisionSymbol
        LineageItemType
        LineagePackResultType
        HttpGatewayScopeType)

(define-type JointCutModeString
  (Or (Exactly "auto")
      (Exactly "always-keep")
      (Exactly "always-replay")))

(define-type JointCutDecisionSymbol
  (Or (Exactly 'keep)
      (Exactly 'replay)))

;;; A `(item-id . lineage-key)` pair where `lineage-key` is a `(blk0 . blk1)` pair.
(define-type (LineageItemType @ Type.)
  .element?: (lambda (v) (and (pair? v) (pair? (cdr v)))))

;;; A `(packed-ids . coalesced-count)` pair.
(define-type (LineagePackResultType @ Type.)
  .element?: (lambda (v) (and (pair? v) (list? (car v)) (exact-integer? (cdr v)))))

(define-type HttpGatewayScopeType
  (.cc (Record choose-online-cut-policy:
               [(.cc Function.
                     inputs: [JointCutModeString Bool Integer Integer Integer]
                     outputs: [JointCutDecisionSymbol])]
               pack-lineage-items:
               [(.cc Function.
                     inputs: [(List LineageItemType) Bool]
                     outputs: [LineagePackResultType])]
               executable-binary-name:
               [(.cc Function. inputs: [] outputs: [String])])
       identity: 'http-gateway/scope
       sealed: #t))
