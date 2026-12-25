;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls)
(export StdShermanMorrisonRlsExports EnableStdShermanMorrisonRls)

(def StdShermanMorrisonRlsExports
  (.o (feature := 'sherman-morrison-rls-projector)
      (implementation := 'rank-one-sherman-morrison-forgetting-rls)
      (prototype := ShermanMorrisonRlsProjector.)
      (make-state := make-rls-projector)
      (reset! := rls-projector-reset!)
      (predict! := rls-projector-predict!)
      (update! := rls-projector-update!)))

(def (EnableStdShermanMorrisonRls (inherited :~ object?))
  (.o (:: self inherited)
      (sherman-morrison-rls := StdShermanMorrisonRlsExports)))
