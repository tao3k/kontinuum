;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/escalation-stream/types
;;; Feature:   OffLockEscalationAndSpanStream (`REQ-DELC-66`)
;;;
;;; Pure `:clan/poo` policy prototypes and wait-free CAS-drained span stream
;;; descriptors decoupling L2 autoregressive escalation and HTTP SSE span
;;; flushing from runtime/device locks and blocking `write-mu` socket locks.

(import (only-in :clan/poo/object .def .o force-object)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  EscalationStreamPolicyBase.
  UnifiedEscalationStreamPolicy.
  EscalationStreamFeatureContract
  (struct-out lock-free-span-drain))

(.def (EscalationStreamPolicyBase. @ [])
  feature-name:          'escalation-stream
  implementation-name:   'off-lock-sliced-escalation-and-cas-span-drain
  max-slice-tokens:      4
  max-escalation-tokens: 512
  default-max-buffered:  4096
  backend-tier-prefix:   "l1-device-decision-head")

(.def (UnifiedEscalationStreamPolicy. @ EscalationStreamPolicyBase.)
  policy-id:             'unified-off-lock-escalation-stream)

(def EscalationStreamFeatureContract
  (make-feature-scope-contract
    'http-plane/escalation-stream-feature
    'escalation-stream
    'escalation-stream
    'off-lock-sliced-escalation-and-cas-span-drain
    required-export-slot: 'unified-policy))

(for-each force-object
          (list EscalationStreamPolicyBase.
                UnifiedEscalationStreamPolicy.
                EscalationStreamFeatureContract))

;; Wait-free CAS-serialized single-drainer SSE span queue (ZERO mutexes!).
;; Multiple producers enqueue frames via CAS stack + `EventLatch`; an atomic
;; `draining-b` flag ensures at most one thread calls `BufferedWriter-write`/
;; `BufferedWriter-flush` at a time without blocking other producers on slow
;; TCP I/O, while enforcing exact-once `DONE` and zero post-`DONE` writes.
(defstruct lock-free-span-drain
  ((channel      : :t)     ;; `decoupled-sse-channel`
   (draining-b   : :t)     ;; atomic-fxbox (0=idle, 1=active drainer)
   (drain-runs-b : :t)     ;; atomic-fxbox telemetry
   (lock-io-b    : :t))    ;; atomic-fxbox violation counter (must stay 0)
  id: tao3k/kontinuum#lock-free-span-drain
  final: #t)
