;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export GraphKvBridge)

(.def GraphKvBridge
  identity: 'graph-kv-bridge
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.graph-kv-bridge
          kontinuum.cap.shared-org-epoch
          kontinuum.cap.zombie-kv-reclaim)
  core:
  (.o admissions: (.o)
      scope-contract: GraphKvBridgeScopeType
      exports:
      (.o compute-optimal-epoch-period: impl.compute-optimal-epoch-period
          create-shared-org-epoch-coordinator: impl.create-shared-org-epoch-coordinator
          coordinator-current-epoch: impl.coordinator-current-epoch
          coordinator-stats: impl.coordinator-stats
          epoch-ingest-marlin-dispatch!: impl.epoch-ingest-marlin-dispatch!
          epoch-register-task!: impl.epoch-register-task!
          peer-cas-claim-task!: impl.peer-cas-claim-task!
          peer-commit-task-done!: impl.peer-commit-task-done!
          epoch-compact-backbone!: impl.epoch-compact-backbone!
          marlin-receipt->consultation-signals: impl.marlin-receipt->consultation-signals
          select-consultation-action: impl.select-consultation-action
          build-distilled-frontier-packet: impl.build-distilled-frontier-packet
          apply-frontier-feedback-writeback!: impl.apply-frontier-feedback-writeback!
          peer-read-shared-feedback: impl.peer-read-shared-feedback
          keepalive-beats-cold-write?: impl.keepalive-beats-cold-write?
          create-ttl-escalation-coalescer: impl.create-ttl-escalation-coalescer
          ttl-coalescer-enqueue-or-flush!: impl.ttl-coalescer-enqueue-or-flush!
          ttl-coalescer-keepalive-tick!: impl.ttl-coalescer-keepalive-tick!
          ttl-coalescer-stats: impl.ttl-coalescer-stats
          create-graph-kv-custody-manager: impl.create-graph-kv-custody-manager
          kv-custody-register-backbone!: impl.kv-custody-register-backbone!
          kv-custody-fork-session!: impl.kv-custody-fork-session!
          kv-custody-detach-session!: impl.kv-custody-detach-session!
          kv-custody-submit-gpu-ticket!: impl.kv-custody-submit-gpu-ticket!
          kv-custody-retire-gpu-ticket!: impl.kv-custody-retire-gpu-ticket!
          kv-custody-ingest-marlin-reconcile!: impl.kv-custody-ingest-marlin-reconcile!
          kv-custody-touch-live!: impl.kv-custody-touch-live!
          kv-custody-session-live?: impl.kv-custody-session-live?
          kv-custody-session-reclaimed?: impl.kv-custody-session-reclaimed?
          kv-custody-stats: impl.kv-custody-stats
          kv-custody-destroy!: impl.kv-custody-destroy!
          benchmark-lever-b-c11-vs-lru: impl.benchmark-lever-b-c11-vs-lru))
  features: (.o))
