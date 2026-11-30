;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export EnginePluginDispatchDescriptor)

(.def EnginePluginDispatchDescriptor
  model-id: 'engine-plugin-dispatch
  spec-file: "dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt"
  adversarial-file: "dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch_adversarial.qnt"
  invariants: '(invNoUnverified0UlpDispatch
                invNoPlanUseAfterDestroy
                invFormatStateKindCompatibility
                invExactPlanRefcountConservation
                invBackendIsolation))
