;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .mix object?)
        "../../turn-quiescent-config-governor.ss")

(export turn-quiescent-config-feature EnableTurnQuiescentConfig)

(.def turn-quiescent-config-feature
  feature: 'turn-quiescent-config-governor
  implementation: 'single-still-slab-turn-quiescent-config-fence
  (TurnQuiescentConfigEngine. := TurnQuiescentConfigEngine.))

(def (EnableTurnQuiescentConfig (inherited :~ object?))
  (.mix (.o turn-quiescent-config-governor: turn-quiescent-config-feature)
        inherited))
