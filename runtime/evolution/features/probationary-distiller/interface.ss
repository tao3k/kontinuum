;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(evolution +probationary-distiller)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" ProbationaryDistillerFeatureContract)
        (only-in "./objects.ss" EnableProbationaryDistiller))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '(residency)
  refine: EnableProbationaryDistiller
  contract: ProbationaryDistillerFeatureContract)
