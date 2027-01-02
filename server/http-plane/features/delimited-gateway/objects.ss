;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(http-plane +delimited-gateway)`.

(import (only-in :clan/poo/object .def .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 ShannonSourceChannelContractMixin.))

(export DelimitedGatewayPolicy.
        DelimitedGatewayExports
        EnableDelimitedGateway
        control-substrate
        capabilities
        formal-requirements)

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
    dynamic-config-catalog-sync))

(def formal-requirements
  '("REQ-IDWR-29" "REQ-IDWR-30" "REQ-IDWR-31" "REQ-IDWR-32" "REQ-IDWR-33" "REQ-IDWR-34" "REQ-IDWR-35"
    "REQ-STSL-1" "REQ-STSL-2" "REQ-STSL-3" "REQ-STSL-4" "REQ-STSL-5" "REQ-STSL-6"
    "REQ-DCDC-1" "REQ-DCDC-2" "REQ-DCDC-3" "REQ-DCDC-4" "REQ-DCDC-5" "REQ-DCDC-6"))

(.def (DelimitedGatewayPolicy. self [ShannonSourceChannelContractMixin.])
  feature-name:        'http-delimited-gateway
  implementation-name: 'delimited-continuation-openai-sse-gateway
  zero-ulp-exact?:     #t
  control-substrate:   control-substrate)

(def DelimitedGatewayExports
  (force-object
    (.o (feature := 'delimited-gateway)
        (implementation := 'delimited-continuation-openai-sse-gateway)
        (policy := DelimitedGatewayPolicy.)
        (control-substrate := control-substrate)
        (capabilities := capabilities)
        (formal-requirements := formal-requirements))))

(def (EnableDelimitedGateway (inherited :~ object?))
  (.o (:: self inherited)
                 (delimited-gateway := DelimitedGatewayExports)))
