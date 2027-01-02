;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(evolution +probationary-distiller)`.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "distiller.ss")

(export ProbationaryDistillerExports
        EnableProbationaryDistiller)

(def ProbationaryDistillerExports
  (.o (feature := 'probationary-upward-distiller)
      (implementation := 'bounded-consensus-upward-distiller-and-invalidation-fence)
      (library := 'tao3k/kontinuum/runtime/evolution/features/probationary-distiller/interface)
      (distiller := ProbationaryDistillerEngine.)
      (create := probationary-distiller-create)
      (make-iface := make-probationary-distiller-iface)
      (observe! := probationary-distiller-observe!)
      (purge-cone! := probationary-distiller-purge-cone!)
      (semantic-params := serving-config-proto->semantic-params)))

(def (EnableProbationaryDistiller (inherited :~ object?))
  (.o (:: self inherited)
      (probationary-distiller := ProbationaryDistillerExports)))
