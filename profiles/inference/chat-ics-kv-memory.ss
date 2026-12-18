;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; L1 Declarative JSON-Prototype Contract for 1000M-Scale ICS Multi-Turn KV
;;; Cache, Append-Only Delta Mounting, Branch Isolation & Episodic Memory
;;; (`profiles/inference/chat-ics-kv-memory.ss`).
;;;
;;; Strictly `PROFILES_IMPORTS_HIGHER=0`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/algorithms/chat-ics-kv-memory-policy)

(export
  ChatIcsKvMemoryContract
  ChatIcsKvMemorySpec.
  validate-chat-ics-kv-memory-spec!)

(def ChatIcsKvMemoryContract
  (ProtoRecord
    (list
      (list 'policy-id                   ProtoSymbol  'chat-ics-kv-memory)
      (list 'max-delta-sections-per-turn ProtoInteger +icm-default-max-delta-sections-per-turn+)
      (list 'max-branch-roots            ProtoInteger +icm-default-max-branch-roots+)
      (list 'max-episodic-turns          ProtoInteger +icm-default-max-episodic-turns+)
      (list 'max-episodic-inject         ProtoInteger +icm-default-max-episodic-inject+)
      (list 'max-episodic-summary-chars  ProtoInteger +icm-default-max-episodic-summary-chars+)
      (list 'max-cold-anchor-turns       ProtoInteger +icm-default-max-cold-anchor-turns+)
      (list 'delta-ring-headroom-pct     ProtoInteger +icm-default-delta-ring-headroom-pct+)
      (list 'max-single-slab-mib         ProtoInteger +icm-default-max-single-slab-mib+)
      (list 'max-slab-host-pool-mib      ProtoInteger +icm-default-max-slab-host-pool-mib+))))

(def (validate-chat-ics-kv-memory-spec! spec)
  (unless (chat-ics-kv-memory-spec-valid?
            (:- (.@ spec max-delta-sections-per-turn) :fixnum)
            (:- (.@ spec max-branch-roots) :fixnum)
            (:- (.@ spec max-episodic-turns) :fixnum)
            (:- (.@ spec max-episodic-inject) :fixnum)
            (:- (.@ spec max-episodic-summary-chars) :fixnum)
            (:- (.@ spec max-cold-anchor-turns) :fixnum)
            (:- (.@ spec delta-ring-headroom-pct) :fixnum)
            (:- (.@ spec max-single-slab-mib) :fixnum)
            (:- (.@ spec max-slab-host-pool-mib) :fixnum))
    (error "validate-chat-ics-kv-memory-spec!: spec out of Lean 4 proven bounds"
           (.@ spec policy-id)))
  #t)

(def ChatIcsKvMemoryDefaultJson
  (json-proto ChatIcsKvMemoryContract
              "./specs/chat-ics-kv-memory-default.json"))

(.def (ChatIcsKvMemorySpec. @ [ChatIcsKvMemoryDefaultJson]))
(force-object ChatIcsKvMemorySpec.)
(validate-chat-ics-kv-memory-spec! ChatIcsKvMemorySpec.)
