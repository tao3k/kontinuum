;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export ContinuationKvLifecycleDescriptor)

(.def ContinuationKvLifecycleDescriptor
  model-id: 'continuation-kv-lifecycle
  spec-file: "dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt"
  invariants: '(invNoUseAfterFree invExactRefcountConservation invReadyResidentInHbm invReadyCoLocatedOnNode))
