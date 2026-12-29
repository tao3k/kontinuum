;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Payload & Branch Helpers for `(http-plane +mcone-serving)`
;;; (`server/http-plane/features/mcone-serving/func.ss`, `< 80 LOC`).

(import :std/iter)

(export
  mcone-srv-ref
  mcone-srv-put*!
  mcone-srv-str
  mcone-srv-fx
  mcone-srv-flo
  mcone-srv-sum-branch-nodes
  mcone-srv-parse-round-specs)

(declare (block) (standard-bindings) (extended-bindings))

(def (mcone-srv-ref tbl (k : :string) (default #f))
  (if (hash-table? tbl) (hash-ref tbl k default) default))

(def (mcone-srv-put*! ht (kvs : :list)) => :void
  (for (kv (in-list kvs))
    (hash-put! ht (car kv) (cdr kv)))
  (void))

(def (mcone-srv-str v (fb : :string)) => :string
  (if (string? v) v fb))

(def (mcone-srv-fx v (fb : :fixnum)) => :fixnum
  (if (fixnum? v) v fb))

(def (mcone-srv-flo v (fb : :flonum)) => :flonum
  (if (real? v) (exact->inexact v) fb))

(def (mcone-srv-sum-branch-nodes (blists : :list)) => :fixnum
  (let ((acc 0))
    (for (br (in-list blists))
      (when (list? br)
        (set! acc (fx+ acc (length br)))))
    acc))

(def (mcone-srv-parse-round-specs (raw-rs : :list)) => :list
  (let ((acc '()))
    (for (e (in-list raw-rs))
      (cond
        ((hash-table? e)
         (let ((bl (mcone-srv-ref e "branch_token_lists"))
               (sb (mcone-srv-ref e "select_branch_index")))
           (set! acc (cons (cons (if (list? bl) bl '())
                                 (if (fixnum? sb) sb #f))
                           acc))))
        ((list? e)
         (set! acc (cons (cons e #f) acc)))))
    (reverse acc)))
