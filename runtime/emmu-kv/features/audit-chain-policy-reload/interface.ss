;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +audit-chain-policy-reload)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuAuditChainPolicyReloadFeatureContract)
        (only-in "./objects.ss" EnableEmmuAuditChainPolicyReload))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuAuditChainPolicyReload
  contract: EmmuAuditChainPolicyReloadFeatureContract)
