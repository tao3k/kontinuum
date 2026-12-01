;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical control-plane wire schema helpers (`server/wire-schema.ss`):
;;; typed JSON extraction, optional field validation predicates, symbol-to-wire
;;; error-code normalization, and case-normalized bi-temporal retraction checks.

(import :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json)

(export wire-opt-str
        wire-opt-bool
        wire-opt-fx
        wire-str-list-val
        wire-str-list
        wire-opt-str-field?
        wire-opt-bool-field?
        wire-opt-fx-field?
        wire-opt-list-field?
        wire-opt-hash-field?
        wire-sym->code
        wire-premise-retracted?)

(def (wire-opt-str (ht :~ hash-table?) (k : :string) (defv : :string))
  => :string
  (let ((v (json-get ht k)))
    (if (and (string? v) (fx> (string-length v) 0)) v defv)))

(def (wire-opt-bool (ht :~ hash-table?) (k : :string) (defv : :boolean))
  => :boolean
  (if (hash-key? ht k)
    (let ((v (hash-get ht k)))
      (if (boolean? v) v defv))
    defv))

(def (wire-opt-fx (ht :~ hash-table?) (k : :string) (defv : :fixnum))
  => :fixnum
  (let ((v (json-get ht k)))
    (if (fixnum? v) v defv)))

(def (wire-str-list-val v)
  => :list
  (if (list? v)
    (let lp ((xs v :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (lp (cdr xs) (if (string? (car xs)) (cons (car xs) acc) acc))))
    '()))

(def (wire-str-list (ht :~ hash-table?) (k : :string))
  => :list
  (wire-str-list-val (json-get ht k)))

(def (wire-opt-str-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (string? (hash-get ht k)) #t))

(def (wire-opt-bool-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (boolean? (hash-get ht k)) #t))

(def (wire-opt-fx-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (fixnum? (hash-get ht k)) #t))

(def (wire-opt-list-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (list? (hash-get ht k)) #t))

(def (wire-opt-hash-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (hash-table? (hash-get ht k)) #t))

(def (wire-sym->code (s : :symbol))
  => :string
  (let* ((raw (symbol->string s))
         (n (string-length raw))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((c (string-ref raw i)))
          (string-set! out i (if (char=? c #\-) #\_ c)))
        (lp (fx+ i 1))))
    out))

(def (wire-premise-retracted? (pid : :string) (retracted-ids : :list))
  => :boolean
  (if (or (member pid retracted-ids)
          (member (canon-fact-id pid) retracted-ids))
    #t
    #f))
