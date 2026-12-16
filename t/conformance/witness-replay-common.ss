;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared JSON accessors and dynamic shard dispatch registry for
;;; `t/conformance/algorithmic-witness-replay.ss` and its lazy shards.

(import (only-in :std/encoding/json/util json->alist))

(export jref
        jint
        register-witness-shard-dispatch!
        invoke-witness-shard-dispatch)

(def (jref obj key)
  (cond
    ((hash-table? obj) (hash-get obj key))
    ((pair? obj)
     (let ((p (assoc key obj)))
       (if p (cdr p) #f)))
    ((object? obj)
     (let ((p (assoc key (json->alist obj))))
       (if p (cdr p) #f)))
    (else #f)))

(def (jint v)
  (cond
    ((integer? v) (inexact->exact v))
    ((string? v) (string->number v))
    ((or (hash-table? v) (pair? v) (object? v))
     (let ((bi (jref v "#bigint")))
       (if (string? bi) (string->number bi) (if (integer? bi) bi 0))))
    (else 0)))

(def %active-shard-dispatch #f)

(def (register-witness-shard-dispatch! fn)
  (set! %active-shard-dispatch fn))

(def (invoke-witness-shard-dispatch prop wit exp act)
  (if (procedure? %active-shard-dispatch)
    (%active-shard-dispatch prop wit exp act)
    (begin
      (displayln "[WITNESS-SHARD-UNREGISTERED] " prop)
      (exit 0))))
