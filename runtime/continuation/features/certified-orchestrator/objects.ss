;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(continuation +certified-orchestrator)`.

(import (only-in :clan/poo/object .o object?)
        "./orchestrator.ss")

(export ContinuationCertifiedOrchestratorExports
        EnableContinuationCertifiedOrchestrator)

(def ContinuationCertifiedOrchestratorExports
  (.o (feature := 'continuation-certified-orchestrator)
      (implementation := 'continuation-certified-evacuation-and-routing-orchestrator)
      (library := 'tao3k/kontinuum/runtime/continuation/features/certified-orchestrator/interface)
      (certified-orchestrator-iface := (make-certified-orchestrator-iface))
      (emmu-certified-tail-manifest := emmu-certified-tail-manifest)
      (emmu-certified-failover-guard-manifest := emmu-certified-failover-guard-manifest)
      (emmu-certified-migration-manifest := emmu-certified-migration-manifest)
      (run-emmu-certified-tail-routing := run-emmu-certified-tail-routing)
      (run-emmu-certified-failover-guard := run-emmu-certified-failover-guard)
      (start-emmu-certified-evacuation-migration := start-emmu-certified-evacuation-migration)
      (emmu-certified-evacuation-transparent? := emmu-certified-evacuation-transparent?)
      (emmu-certified-evacuation-migration-admitted? := emmu-certified-evacuation-migration-admitted?)
      (resume-emmu-certified-evacuation-migration! := resume-emmu-certified-evacuation-migration!)
      (fork-emmu-certified-evacuation-shadow! := fork-emmu-certified-evacuation-shadow!)
      (invalidate-emmu-certified-evacuation! := invalidate-emmu-certified-evacuation!)))

(def (EnableContinuationCertifiedOrchestrator (inherited :~ object?))
  (.o (:: self inherited)
      (certified-orchestrator := ContinuationCertifiedOrchestratorExports)))
