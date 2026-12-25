;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared POO Receipt Base & Dynamic Config Lookup Helpers
;;; (`kernel/s-tile-lang/receipt-base.ss`).
;;;
;;; Single source of truth for:
;;;   1. Polymorphic `ReceiptBase.` prototype (eliminates untyped anonymous `(.o ...)`
;;;      receipt bags and provides canonical `.to-hash` dispatch).
;;;   2. Uniform L1 Dynamic Config / JSON / WAList / alist lookup helpers
;;;      (`npu-config-obj?`, `npu-config-get`, `npu-config-sym`, `npu-round-3`)
;;;      shared across `npu-physics.ss`, `pipe-gantt.ss`, `npu-pareto.ss`, and
;;;      `pipe-dag.ss` (eliminating 3x copy-pasted boilerplate).
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :std/encoding/json/util json->alist)
        :std/list/walist
        (only-in :clan/poo/object .def .@ .call .ref .all-slots object? force-object))

(export
  ReceiptBase.
  receipt->hash
  npu-config-obj?
  npu-config-get
  npu-config-sym
  npu-round-3)

(declare (block) (standard-bindings) (extended-bindings))

(def %npu-cfg-miss (gensym 'npu-cfg-miss))

(def (npu-config-obj? v) => :boolean
  (if (or (object? v)
          (hash-table? v)
          (WAList? v)
          (and (list? v) (or (null? v) (pair? (car v)))))
    #t #f))

(def (npu-config-get tbl (kstr : :string) (ksym : :symbol) default)
  (cond
    ((object? tbl)
     (if (memq ksym (.all-slots tbl)) (.ref tbl ksym) default))
    ((WAList? tbl)
     (let* ((al (json->alist tbl)) (p1 (assoc kstr al)))
       (if p1 (cdr p1) (let ((p2 (assq ksym al))) (if p2 (cdr p2) default)))))
    ((hash-table? tbl)
     (let ((v1 (hash-ref tbl kstr %npu-cfg-miss)))
       (if (not (eq? v1 %npu-cfg-miss)) v1 (hash-ref tbl ksym default))))
    ((list? tbl)
     (let ((p1 (assoc kstr tbl)))
       (if p1 (cdr p1) (let ((p2 (assq ksym tbl))) (if p2 (cdr p2) default)))))
    (else default)))

(def (npu-config-sym v default)
  (cond ((symbol? v) v)
        ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
        (else default)))

(def (npu-round-3 (v : :flonum)) => :flonum
  (:- (fl/ (flround (fl* v 1000.0)) 1000.0) :flonum))

;; Canonical POO base prototype for all S-Tile-Lang verification, Gantt, Pareto,
;; and certification receipts. Subclasses override `.to-hash` cleanly.
(.def (ReceiptBase. self [])
  receipt-kind: 'generic
  admitted?:    #t
  reason:       'admitted
  .to-hash:
    (lambda ()
      (hash ("receipt_kind" (symbol->string (.@ self receipt-kind)))
            ("admitted"     (.@ self admitted?))
            ("reason"       (symbol->string (.@ self reason))))))

(def (receipt->hash rcpt)
  (.call rcpt .to-hash))

(force-object ReceiptBase.)
