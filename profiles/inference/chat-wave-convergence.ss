;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; L1 Declarative JSON-Prototype Contract for Live Interactive Sparse-MoE Chat
;;; Wave Convergence (`profiles/inference/chat-wave-convergence.ss`).
;;;
;;; Single source of truth for tight-UMA slab certificate decoupling,
;;; BoundedKl Single-CB indirect admission, resident-aware prefill staging-fit
;;; cold union caps, and nominal prefill chunk sizing.
;;; Strictly `PROFILES_IMPORTS_HIGHER=0`.

(import (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/std/algorithms/chat-wave-convergence-policy)

(export
  ChatWaveConvergenceContract
  ChatWaveConvergenceSpec.
  validate-chat-wave-convergence-spec!)

(def ChatWaveConvergenceContract
  (ProtoRecord
    (list
      (list 'policy-id                  ProtoSymbol  'chat-wave-convergence)
      (list 'exact-min-cap-pct          ProtoInteger +lcc-default-exact-min-cap-pct+)
      (list 'bkl-single-cb-min-cap-pct  ProtoInteger +lcc-default-bkl-single-cb-min-cap-pct+)
      (list 'prefill-cold-union-cap     ProtoInteger +lcc-default-prefill-cold-union-cap+)
      (list 'prefill-chunk-cap-prewired ProtoInteger +lcc-default-prefill-chunk-cap-prewired+)
      (list 'spec-min-draft-len-bkl     ProtoInteger +lcc-default-spec-min-draft-len-bkl+)
      (list 'envelope-clean-share-pct   ProtoInteger +lcc-default-envelope-clean-share-pct+)
      (list 'envelope-warn-share-pct    ProtoInteger +lcc-default-envelope-warn-share-pct+)
      (list 'envelope-os-safety-floor-mib ProtoInteger +lcc-default-envelope-os-safety-floor-mib+)
      (list 'breaker-headroom-mib       ProtoInteger +lcc-default-breaker-headroom-mib+))))

(def (validate-chat-wave-convergence-spec! spec)
  (unless (chat-wave-convergence-spec-valid?
            (:- (.@ spec exact-min-cap-pct) :fixnum)
            (:- (.@ spec bkl-single-cb-min-cap-pct) :fixnum)
            (:- (.@ spec prefill-cold-union-cap) :fixnum)
            (:- (.@ spec prefill-chunk-cap-prewired) :fixnum)
            (:- (.@ spec spec-min-draft-len-bkl) :fixnum)
            (:- (.@ spec envelope-clean-share-pct) :fixnum)
            (:- (.@ spec envelope-warn-share-pct) :fixnum)
            (:- (.@ spec envelope-os-safety-floor-mib) :fixnum)
            (:- (.@ spec breaker-headroom-mib) :fixnum))
    (error "validate-chat-wave-convergence-spec!: spec out of Lean 4 proven bounds"
           (.@ spec policy-id)))
  #t)

(def ChatWaveConvergenceDefaultJson
  (json-proto ChatWaveConvergenceContract
              "./specs/chat-wave-convergence-default.json"))

(.def (ChatWaveConvergenceSpec. @ [ChatWaveConvergenceDefaultJson]))
(force-object ChatWaveConvergenceSpec.)
(validate-chat-wave-convergence-spec! ChatWaveConvergenceSpec.)
