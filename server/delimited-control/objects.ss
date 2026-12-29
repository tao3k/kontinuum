;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure metadata publication for the `Server.delimited-control` Yuanxu module.
;;; Intentionally free of Actor-Fanout runtime imports so cold Yuanxu discovery and
;;; `(.get Server delimited-control __std-make-spec)` stay fast across host & fan-out Gerbil.
(export module-name
        module-runtime-plane
        control-substrate
        capabilities
        library-roots
        formal-requirements)

(def module-name 'delimited-control)
(def module-runtime-plane 'actor-plane)
(def control-substrate 'std-control-native-prompts)

(def capabilities
  '(oneshot-preemption-handoff
    oneshot-zero-slab-tool-park
    multishot-cross-model-fork
    commit-barrier-enforcement
    worker-sigkill-crash-recovery
    entropy-gated-branch-pruning
    portable-continuation-checkpoint
    desktop-interactive-cli
    streaming-token-emit
    openai-http-sse-gateway
    dynamic-config-catalog-sync
    ontology-dred-cone-revocation
    dusa-open-continuation-voi-race))

(def library-roots
  '("control-plane" "resilient-search" "checkpoint" "streaming"
    "session-timeline-dag" "session-timeline-persistence"
    "session-timeline-store" "session-timeline"
    "gateway-dynamic-config"
    "http-sse"))

(def formal-requirements
  '("REQ-IDWR-30" "REQ-IDWR-31" "REQ-IDWR-32" "REQ-IDWR-33" "REQ-IDWR-34" "REQ-IDWR-35"
    "REQ-STSL-1" "REQ-STSL-2" "REQ-STSL-3" "REQ-STSL-4" "REQ-STSL-5" "REQ-STSL-6"
    "REQ-DCDC-1" "REQ-DCDC-2" "REQ-DCDC-3" "REQ-DCDC-4" "REQ-DCDC-5" "REQ-DCDC-6"))
