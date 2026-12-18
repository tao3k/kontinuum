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
        :tao3k/kontinuum/std/algorithms/wave-residency-convergence)

(export
  +chat-wave-default-exact-min-cap-pct+
  +chat-wave-default-bkl-single-cb-min-cap-pct+
  +chat-wave-default-prefill-cold-union-cap+
  +chat-wave-default-prefill-chunk-cap-prewired+
  +chat-wave-default-spec-min-draft-len-bkl+
  +chat-wave-default-envelope-clean-share-pct+
  +chat-wave-default-envelope-warn-share-pct+
  +chat-wave-default-envelope-os-safety-floor-mib+
  +chat-wave-default-breaker-headroom-mib+
  ChatWaveConvergenceContract
  ChatWaveConvergenceSpec.
  validate-chat-wave-convergence-spec!)

;; Interactive chat workload default preset bounds (profile-owned, not in Std.Algorithms).
(def +chat-wave-default-exact-min-cap-pct+             75)
(def +chat-wave-default-bkl-single-cb-min-cap-pct+     40)
(def +chat-wave-default-prefill-cold-union-cap+        6)
(def +chat-wave-default-prefill-chunk-cap-prewired+    512)
(def +chat-wave-default-spec-min-draft-len-bkl+        2)
(def +chat-wave-default-envelope-clean-share-pct+      76)
(def +chat-wave-default-envelope-warn-share-pct+       60)
(def +chat-wave-default-envelope-os-safety-floor-mib+  3072)
(def +chat-wave-default-breaker-headroom-mib+          1024)

(def ChatWaveConvergenceContract
  (ProtoRecord
    (list
      (list 'policy-id                  ProtoSymbol  'chat-wave-convergence)
      (list 'exact-min-cap-pct          ProtoInteger +chat-wave-default-exact-min-cap-pct+)
      (list 'bkl-single-cb-min-cap-pct  ProtoInteger +chat-wave-default-bkl-single-cb-min-cap-pct+)
      (list 'prefill-cold-union-cap     ProtoInteger +chat-wave-default-prefill-cold-union-cap+)
      (list 'prefill-chunk-cap-prewired ProtoInteger +chat-wave-default-prefill-chunk-cap-prewired+)
      (list 'spec-min-draft-len-bkl     ProtoInteger +chat-wave-default-spec-min-draft-len-bkl+)
      (list 'envelope-clean-share-pct   ProtoInteger +chat-wave-default-envelope-clean-share-pct+)
      (list 'envelope-warn-share-pct    ProtoInteger +chat-wave-default-envelope-warn-share-pct+)
      (list 'envelope-os-safety-floor-mib ProtoInteger +chat-wave-default-envelope-os-safety-floor-mib+)
      (list 'breaker-headroom-mib       ProtoInteger +chat-wave-default-breaker-headroom-mib+))))

(def (validate-chat-wave-convergence-spec! spec)
  (unless (wave-residency-convergence-spec-valid?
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
