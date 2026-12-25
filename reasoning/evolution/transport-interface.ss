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
        +evolution-max-raw-slab-bytes+
        evolution-raw-slab-span-valid?
        make-evolution-raw-slab-message
        evolution-raw-slab-message?
        evolution-raw-slab-peer-did
        evolution-raw-slab-tag
        evolution-raw-slab-stream-id
        evolution-raw-slab-block-idx
        evolution-raw-slab-bytes
        make-evolution-peer-disconnected-reply
        evolution-peer-disconnected-reply?
        evolution-peer-disconnected-did)

;; Bounded raw-slab payload limit (64 MiB) preventing unbounded wire allocation.
(def +evolution-max-raw-slab-bytes+ 67108864)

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

;; Overflow-safe O(1) fixnum span check (`off >= 0`, `len >= 0`, `off <= buf-len`,
;; `len <= buf-len - off`) matching `SingleHostBpeHeapEncodeAndSpscBatchSafety.spanValid`.
(def (evolution-raw-slab-span-valid? off len buf-len) => :boolean
  (and (fixnum? off) (fixnum? len) (fixnum? buf-len)
       (fx>= off 0) (fx>= len 0) (fx>= buf-len 0)
       (fx<= buf-len +evolution-max-raw-slab-bytes+)
       (fx<= off buf-len)
       (fx<= len (fx- buf-len off))))

;; Fail-closed constructor for `#('kont-raw-slab peer-did tag stream-id block-idx raw-bytes)`.
(def (make-evolution-raw-slab-message peer-did tag stream-id block-idx raw-bytes)
  (unless (and (string? peer-did) (fx> (string-length peer-did) 0))
    (error "make-evolution-raw-slab-message: peer-did must be a non-empty string" peer-did))
  (unless (and (string? tag) (fx> (string-length tag) 0))
    (error "make-evolution-raw-slab-message: tag must be a non-empty string" tag))
  (unless (and (fixnum? stream-id) (fx>= stream-id 0))
    (error "make-evolution-raw-slab-message: stream-id must be a non-negative fixnum" stream-id))
  (unless (and (fixnum? block-idx) (fx>= block-idx 0))
    (error "make-evolution-raw-slab-message: block-idx must be a non-negative fixnum" block-idx))
  (unless (and (u8vector? raw-bytes) (fx<= (u8vector-length raw-bytes) +evolution-max-raw-slab-bytes+))
    (error "make-evolution-raw-slab-message: raw-bytes must be a bounded u8vector" raw-bytes))
  (vector 'kont-raw-slab peer-did tag stream-id block-idx raw-bytes))

;; Zero-alloc O(1) tagged-vector wire predicate validating tag + every field type & bound.
(def (evolution-raw-slab-message? msg) => :boolean
  (and (vector? msg)
       (fx= (vector-length msg) 6)
       (eq? (vector-ref msg 0) 'kont-raw-slab)
       (let ((did (vector-ref msg 1))
             (tag (vector-ref msg 2))
             (sid (vector-ref msg 3))
             (blk (vector-ref msg 4))
             (buf (vector-ref msg 5)))
         (and (string? did) (fx> (string-length did) 0)
              (string? tag) (fx> (string-length tag) 0)
              (fixnum? sid) (fx>= sid 0)
              (fixnum? blk) (fx>= blk 0)
              (u8vector? buf)
              (fx<= (u8vector-length buf) +evolution-max-raw-slab-bytes+)))))

(def (%assert-raw-slab-message! who msg)
  (unless (evolution-raw-slab-message? msg)
    (error who "invalid raw-slab wire message" msg)))

(def (evolution-raw-slab-peer-did (msg : :vector)) => :string
  (%assert-raw-slab-message! "evolution-raw-slab-peer-did" msg)
  (:- (vector-ref msg 1) :string))

(def (evolution-raw-slab-tag (msg : :vector)) => :string
  (%assert-raw-slab-message! "evolution-raw-slab-tag" msg)
  (:- (vector-ref msg 2) :string))

(def (evolution-raw-slab-stream-id (msg : :vector)) => :fixnum
  (%assert-raw-slab-message! "evolution-raw-slab-stream-id" msg)
  (:- (vector-ref msg 3) :fixnum))

(def (evolution-raw-slab-block-idx (msg : :vector)) => :fixnum
  (%assert-raw-slab-message! "evolution-raw-slab-block-idx" msg)
  (:- (vector-ref msg 4) :fixnum))

(def (evolution-raw-slab-bytes (msg : :vector)) => :u8vector
  (%assert-raw-slab-message! "evolution-raw-slab-bytes" msg)
  (:- (vector-ref msg 5) :u8vector))

(def (make-evolution-peer-disconnected-reply peer-did)
  (unless (and (string? peer-did) (fx> (string-length peer-did) 0))
    (error "make-evolution-peer-disconnected-reply: peer-did must be a non-empty string" peer-did))
  (list '__kont_peer_disconnected peer-did))

(def (evolution-peer-disconnected-reply? msg) => :boolean
  (and (pair? msg)
       (eq? (car msg) '__kont_peer_disconnected)
       (let ((tl (cdr msg)))
         (and (pair? tl)
              (null? (cdr tl))
              (let ((d (car tl)))
                (and (string? d) (fx> (string-length d) 0)))))))

(def (evolution-peer-disconnected-did msg) => :string
  (if (evolution-peer-disconnected-reply? msg)
    (:- (cadr msg) :string)
    ""))
