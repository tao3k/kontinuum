;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; L1 Declarative JSON-Prototype Contract for Chat Context Folding &
;;; Zero-Swap Prefill Governance (`profiles/inference/chat-context-prefill.ss`).
;;;
;;; Binds `profiles/inference/specs/chat-context-prefill-default.json` to
;;; Tier-1 policy `chat-context-prefill-policy` and Lean 4 proofs
;;; `ChatContextAndPrefillSafety.lean`. Strictly `PROFILES_IMPORTS_HIGHER = 0`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/algorithms/chat-context-prefill-policy)

(export
  ChatContextPrefillContract
  ChatContextPrefillSpec.
  validate-chat-context-prefill-spec!)

(def ChatContextPrefillContract
  (ProtoRecord
    (list
      (list 'policy-id                          ProtoSymbol  'chat-context-prefill)
      (list 'max-seq-high-ram-mib               ProtoInteger +lcp-default-max-seq-high-ram-mib+)
      (list 'max-seq-high-cap                   ProtoInteger +lcp-default-max-seq-high-cap+)
      (list 'max-seq-low-cap                    ProtoInteger +lcp-default-max-seq-low-cap+)
      (list 'focal-budget-pct                   ProtoInteger +lcp-default-focal-budget-pct+)
      (list 'oversized-turn-fold-threshold-toks ProtoInteger +lcp-default-oversized-fold-toks+)
      (list 'max-l3-seed-sections               ProtoInteger +lcp-default-max-l3-seeds+)
      (list 'max-focal-org-toks                 ProtoInteger +lcp-default-max-focal-org-toks+)
      (list 'plain-chunk-chars                  ProtoInteger +lcp-default-plain-chunk-chars+)
      (list 'query-tail-window-chars            ProtoInteger +lcp-default-query-tail-chars+)
      (list 'coordinator-models-requires-worker ProtoBool    #f)
      (list 'plain-chunk-star-topology-only     ProtoBool    #t)
      (list 'idf-boilerplate-max-df-pct         ProtoInteger +lcp-default-idf-max-df-pct+)
      (list 'max-contiguous-l1-stubs            ProtoInteger +lcp-default-max-contiguous-l1-stubs+)
      (list 'oopp-hook-ticket-cap               ProtoInteger +lcp-default-oopp-hook-ticket-cap+)
      (list 'require-per-layer-ticket-reap      ProtoBool    #t))))

(def (validate-chat-context-prefill-spec! spec)
  (let ((hi-ram  (:- (.@ spec max-seq-high-ram-mib) :fixnum))
        (hi-cap  (:- (.@ spec max-seq-high-cap) :fixnum))
        (lo-cap  (:- (.@ spec max-seq-low-cap) :fixnum))
        (fpct    (:- (.@ spec focal-budget-pct) :fixnum))
        (fthr    (:- (.@ spec oversized-turn-fold-threshold-toks) :fixnum))
        (mseeds  (:- (.@ spec max-l3-seed-sections) :fixnum))
        (mforgs  (:- (.@ spec max-focal-org-toks) :fixnum))
        (cchars  (:- (.@ spec plain-chunk-chars) :fixnum))
        (tchars  (:- (.@ spec query-tail-window-chars) :fixnum))
        (cnw?    (and (.@ spec coordinator-models-requires-worker) #t))
        (star?   (and (.@ spec plain-chunk-star-topology-only) #t))
        (idf-pct (:- (.@ spec idf-boilerplate-max-df-pct) :fixnum))
        (mstubs  (:- (.@ spec max-contiguous-l1-stubs) :fixnum))
        (tcap    (:- (.@ spec oopp-hook-ticket-cap) :fixnum))
        (reap?   (and (.@ spec require-per-layer-ticket-reap) #t)))
    (unless (chat-context-policy-spec-bounds-valid?
              hi-ram hi-cap lo-cap fpct fthr mseeds mforgs cchars tchars cnw? star? idf-pct
              mstubs tcap reap?)
      (error "ChatContextPrefillContract violation"
             hi-ram hi-cap lo-cap fpct fthr mseeds mforgs cchars tchars cnw? star? idf-pct
             mstubs tcap reap?))
    spec))

(def ChatContextPrefillDefaultJson
  (json-proto ChatContextPrefillContract "specs/chat-context-prefill-default.json"))

(.def (ChatContextPrefillSpec. self [ChatContextPrefillDefaultJson]))

(force-object ChatContextPrefillSpec.)
(validate-chat-context-prefill-spec! ChatContextPrefillSpec.)
