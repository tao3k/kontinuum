;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +federated-quorum-reconciler)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuFederatedQuorumReconcilerFeatureContract)
        (only-in "./objects.ss" EnableEmmuFederatedQuorumReconciler))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuFederatedQuorumReconciler
  contract: EmmuFederatedQuorumReconcilerFeatureContract)
