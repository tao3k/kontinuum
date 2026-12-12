;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Runtime Dependency-Inversion Interface for Binary Ensemble Wire &
;;; Bit-31 Raw-Slab Data Transport (`runtime/evolution/transport-interface.ss`,
;;; ADR-0181, REQ-JPROTO-105).
;;;
;;; Strictly ZERO `:tao3k/kontinuum/server/` imports (`rt_srv == 0`) and ZERO
;;; C/FFI imports (`C == 0`). `server/actor-protocol/ensemble-host.ss` implements
;;; `EnsembleWireTransport` on `ensemble-actor-host`, restoring strict downward
;;; layering (`server/ -> runtime/`, never `runtime/ -> server/`).

(import :std/interface)

(export EnsembleWireTransport
        EnsembleWireTransport?
        EnsembleWireTransport-did
        EnsembleWireTransport-actor-host
        EnsembleWireTransport-listen!
        EnsembleWireTransport-connect!
        EnsembleWireTransport-disconnect-peer!
        EnsembleWireTransport-set-disconnect-hook!
        EnsembleWireTransport-listen-data!
        EnsembleWireTransport-connect-data!
        EnsembleWireTransport-send-raw-slab!
        EnsembleWireTransport-recycle-rx-slab!
        evolution-raw-slab-message?
        evolution-raw-slab-peer-did
        evolution-raw-slab-tag
        evolution-raw-slab-stream-id
        evolution-raw-slab-block-idx
        evolution-raw-slab-bytes
        evolution-peer-disconnected-reply?
        evolution-peer-disconnected-did)

(interface EnsembleWireTransport
  (did) => :string
  (actor-host)
  (listen! (addr : :t))
  (connect! (peer-did : :string) (addrs : :list))
  (disconnect-peer! (peer-did : :string)) => :void
  (set-disconnect-hook! (hook : :t)) => :void
  (listen-data! (addr : :t) (lanes : :fixnum)) => :list
  (connect-data! (peer-did : :string) (lane-addrs : :list))
  (send-raw-slab! (peer-did : :string) (actor-name : :string) (tag : :string)
                  (stream-id : :fixnum) (block-idx : :fixnum) (raw-bytes : :u8vector)) => :void
  (recycle-rx-slab! (buf : :u8vector)) => :boolean)

;; Pure tagged-vector wire predicates/accessors matching `#('kont-raw-slab ...)`
;; delivered to local actor threads without importing `server/actor-protocol/`.
(def (evolution-raw-slab-message? msg) => :boolean
  (and (vector? msg) (fx= (vector-length msg) 6) (eq? (vector-ref msg 0) 'kont-raw-slab)))

(def (evolution-raw-slab-peer-did (msg : :vector)) => :string
  (:- (vector-ref msg 1) :string))

(def (evolution-raw-slab-tag (msg : :vector)) => :string
  (:- (vector-ref msg 2) :string))

(def (evolution-raw-slab-stream-id (msg : :vector)) => :fixnum
  (:- (vector-ref msg 3) :fixnum))

(def (evolution-raw-slab-block-idx (msg : :vector)) => :fixnum
  (:- (vector-ref msg 4) :fixnum))

(def (evolution-raw-slab-bytes (msg : :vector)) => :u8vector
  (:- (vector-ref msg 5) :u8vector))

(def (evolution-peer-disconnected-reply? msg) => :boolean
  (and (pair? msg) (eq? (car msg) '__kont_peer_disconnected) (pair? (cdr msg))))

(def (evolution-peer-disconnected-did msg) => :string
  (let ((d (and (pair? msg) (pair? (cdr msg)) (cadr msg))))
    (if (string? d) (:- d :string) "")))
