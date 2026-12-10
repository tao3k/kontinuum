;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +audit-chain-policy-reload)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload)

(export EmmuAuditChainPolicyReloadExports
        EnableEmmuAuditChainPolicyReload)

(def EmmuAuditChainPolicyReloadExports
  (.o (feature := 'audit-chain-policy-reload)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/audit-chain-policy-reload/interface)
      (audit-chain-policy-reload-caps := audit-chain-policy-reload-caps)
      (emmu-has-audit-chain-policy-reload? := emmu-has-audit-chain-policy-reload?)
      (make-audit-chain-policy-controller := make-audit-chain-policy-controller)
      (install-emmu-sighup-handler! := install-emmu-sighup-handler!)
      (restore-emmu-sighup-handler! := restore-emmu-sighup-handler!)
      (poll-emmu-sighup-count := poll-emmu-sighup-count)
      (reset-emmu-sighup-count! := reset-emmu-sighup-count!)
      (raise-emmu-sighup-self! := raise-emmu-sighup-self!)
      (stage-pending-sighup-policy! := stage-pending-sighup-policy!)
      (append-emmu-audit-entry! := append-emmu-audit-entry!)
      (verify-emmu-audit-chain := verify-emmu-audit-chain)
      (apply-emmu-policy-reload! := apply-emmu-policy-reload!)
      (poll-and-apply-sighup-policy-reload! := poll-and-apply-sighup-policy-reload!)
      (audit-chain-policy-telemetry := audit-chain-policy-telemetry)))

(def (EnableEmmuAuditChainPolicyReload (inherited :~ object?))
  (.o (:: self inherited)
      (audit-chain-policy-reload := EmmuAuditChainPolicyReloadExports)))
