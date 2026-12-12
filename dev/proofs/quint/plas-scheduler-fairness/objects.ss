;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export PlasSchedulerFairnessDescriptor
        PlasSchedulerFairnessFunflow)

(.def PlasSchedulerFairnessDescriptor
  model-id: 'plas-scheduler-fairness
  spec-file: "dev/proofs/quint/plas-scheduler-fairness/plas_scheduler_fairness.qnt"
  adversarial-file: "dev/proofs/quint/plas-scheduler-fairness/plas_scheduler_fairness_adversarial.qnt"
  invariants: '(invNoDupActiveProg
                invAttainedMonotone
                invRemainingConserved
                invRadixU64MaxEvictable
                invFanoutShardsDisjoint
                invAll))

(def PlasSchedulerFairnessFunflow
  (make-formal-proof-funflow
    identity: 'plas-scheduler-fairness
    scope-paths: '("csrc/core/scheduler.c"
                   "models/oracles/spec-batch-oracles.ss"
                   "server/compute-plane/batch-prep.ss")
    quint-spec: "dev/proofs/quint/plas-scheduler-fairness/plas_scheduler_fairness.qnt"
    quint-adversarial: "dev/proofs/quint/plas-scheduler-fairness/plas_scheduler_fairness_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/PlasSchedulerAndFairnessSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/plas-scheduler-c11/harness.c")))
