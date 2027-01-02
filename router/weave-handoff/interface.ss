;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Router.weave-handoff`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export WeaveHandoff)

(.def WeaveHandoff
  identity: 'weave-handoff
  tags: '(kontinuum
          kontinuum.layer.router
          kontinuum.cap.subturn-split-merkle-state-handoff
          kontinuum.cap.two-sort-cartridge-relay)
  core:
  (.o admissions: (.o)
      scope-contract: RouterWeaveHandoffScopeType
      exports:
      (export-impl-slots impl.
        RouterWeavePhysicalHandoffProto.
        router-weave-handoff-metrics
        reset-router-weave-handoff-metrics!
        router-preseed-peer-canonical-slabs!
        router-execute-subturn-weave-physical-handoff!
        router-recertify-weave-handoff-policy!))
  features: (.o))
