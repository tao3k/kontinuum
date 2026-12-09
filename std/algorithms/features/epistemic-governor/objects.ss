;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../epistemic-governor.ss")

(export epistemic-governor-feature EnableEpistemicGovernor)

(.def epistemic-governor-feature
  feature: 'epistemic-governor
  implementation: 'post-bandwidth-vcv-nsr-framebank-elevator-governor
  (EpistemicGovernor. := EpistemicGovernor.)
  (epistemic-vcv := epistemic-vcv)
  (epistemic-nsr := epistemic-nsr)
  (jit-positive-roi? := jit-positive-roi?)
  (closed-set-ranker-admitted? := closed-set-ranker-admitted?)
  (residual-partition-admitted? := residual-partition-admitted?)
  (fault-elevator-should-dispatch? := fault-elevator-should-dispatch?)
  (frame-quantum-bank-create := frame-quantum-bank-create)
  (frame-bank-admit-fg! := frame-bank-admit-fg!)
  (frame-bank-admit-bg! := frame-bank-admit-bg!)
  (evolve-policy-safe := evolve-policy-safe))

(def (EnableEpistemicGovernor (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-governor := epistemic-governor-feature)))
