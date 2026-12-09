;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Refinement for `+counterfactual-causal-refutation` (Ceiling X).

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../counterfactual-causal-refutation.ss")

(export counterfactual-causal-refutation-feature EnableCounterfactualCausalRefutation)

(def %cccr-engine CounterfactualCausalRefutationEngine.)

(.def counterfactual-causal-refutation-feature
  feature: 'counterfactual-causal-refutation
  implementation: 'still-bitset-counterfactual-causal-refutation-lyapunov
  CounterfactualCausalRefutationEngine.: %cccr-engine)

(def (EnableCounterfactualCausalRefutation (inherited :~ object?))
  (.mix (.o counterfactual-causal-refutation: counterfactual-causal-refutation-feature)
        inherited))
