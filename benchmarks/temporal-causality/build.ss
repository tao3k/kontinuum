;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `benchmarks/temporal-causality`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec: '("types"
        "complexity-ladder"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-0-big-thinking-baseline"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-1-complex-baseline-l1"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-2-l0-orchestrator-poll"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-3-retroactive-wal-retraction"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-4-disjoint-eu-analytics-cone"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-5-cascading-hsm-lag-pareto"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-6-dynamic-config-scheduling-swap"
        "fixtures/complex-multiconstraint-big-thinking/cases/test-7-l1-l2-causal-escalation-sse"
        "fixtures/complex-multiconstraint-big-thinking/suite"
        "fixtures/openai-temporal-causality/cases/test-1-baseline-causal-decision"
        "fixtures/openai-temporal-causality/cases/test-2-l0-epistemic-collapse-hit"
        "fixtures/openai-temporal-causality/cases/test-3-surgical-fact-retraction"
        "fixtures/openai-temporal-causality/cases/test-4-disjoint-cone-preservation"
        "fixtures/openai-temporal-causality/cases/test-5-dynamic-config-hot-reload"
        "fixtures/openai-temporal-causality/cases/test-6-l2-real-llm-causal-escalation"
        "fixtures/openai-temporal-causality/suite"
        "objects"
        "interface")))
