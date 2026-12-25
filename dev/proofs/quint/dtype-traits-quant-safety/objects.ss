;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export DtypeTraitsQuantSafetyDescriptor
        DtypeTraitsQuantSafetyFunflow)

(.def DtypeTraitsQuantSafetyDescriptor
  model-id: 'dtype-traits-quant-safety
  spec-file: "dev/proofs/quint/dtype-traits-quant-safety/dtype_traits_quant_safety.qnt"
  adversarial-file: "dev/proofs/quint/dtype-traits-quant-safety/dtype_traits_quant_safety_adversarial.qnt"
  invariants: '(invMatrixNoOverflow
                invAwqAudit0UlpSafe
                invFwhtNoWrap
                invMxfp4NoSubnormalUb
                invFanoutRowsDisjoint
                invAll))

(def DtypeTraitsQuantSafetyFunflow
  (make-formal-proof-funflow
    identity: 'dtype-traits-quant-safety
    scope-paths: '("csrc/core/dtype_traits.c"
                   "csrc/core/kont_internal.h"
                   "models/oracles/spec-batch-oracles.ss"
                   "runtime/residency/features/quant-dispatch/dispatch.ss")
    quint-spec: "dev/proofs/quint/dtype-traits-quant-safety/dtype_traits_quant_safety.qnt"
    quint-adversarial: "dev/proofs/quint/dtype-traits-quant-safety/dtype_traits_quant_safety_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/DtypeTraitsAndQuantFanoutSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/dtype-traits-quant-c11/harness.c")))
