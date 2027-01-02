;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Helpers for `Server.ActorProtocol` (`server/actor-protocol/func.ss`).

(export
  actor-quorum-majority-count
  actor-quorum-reached?)

(declare (block) (standard-bindings) (extended-bindings))

(def (actor-quorum-majority-count (peers : :fixnum)) => :fixnum
  (if (fx<= peers 0) 1 (fx+ (fxquotient peers 2) 1)))

(def (actor-quorum-reached? (acks : :fixnum) (peers : :fixnum)) => :boolean
  (fx>= acks (actor-quorum-majority-count peers)))
