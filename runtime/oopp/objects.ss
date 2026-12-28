;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core Root Engine for `Runtime.oopp` (`runtime/oopp/objects.ss`).
;;; Owns the base `OoppProto.` Shannon Source-Channel contract; `prefill`
;;; (`+prefill`) and `block-isolated-attention` (`+block-isolated-attention`)
;;; mount underneath as composable Yuanxu features.

(import (only-in :clan/poo/object .def force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?))

(export OoppProto.
        oopp-engine-admissible?
        oopp-supported-features)

(declare (block) (standard-bindings) (extended-bindings))

(.def (OoppProto. self [ShannonSourceChannelContractMixin.])
  feature-name:        'oopp-wave-and-attention-substrate
  implementation-name: 'oopp-modular-feature-substrate
  zero-ulp-exact?:     #t)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype OoppProto.)) _ctx)
      (qualifier (contract-and))
      (shannon-source-channel-contract-valid? m))
    (.defmethod (engine-capabilities (m (prototype OoppProto.)))
      (qualifier (policy-append))
      '(oopp-out-of-order-wave-substrate
        oopp-modular-prefill-and-block-isolated-attention-features))))

(force-object OoppProto.)

(def (oopp-engine-admissible? (ctx 'runtime-oopp)) => :boolean
  (and (engine-contract-admissible? OoppProto. ctx) #t))

(def (oopp-supported-features) => :list
  '(prefill block-isolated-attention))
