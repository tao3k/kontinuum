;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +compute-dag-installer)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeComputeDagInstallerFeatureContract)
        (only-in "./objects.ss" EnableDecodeComputeDagInstaller))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableDecodeComputeDagInstaller
  contract: DecodeComputeDagInstallerFeatureContract)
