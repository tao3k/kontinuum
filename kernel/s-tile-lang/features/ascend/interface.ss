;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss"
        "./lowering-simt.ss"
        "./lowering-pipe.ss"
        "./memory.ss"
        "./physics.ss"
        "./pareto.ss"
        "./shadow-firewall.ss")

(export Feature
        (import: "./types.ss"
                 "./objects.ss"
                 "./lowering-simt.ss"
                 "./lowering-pipe.ss"
                 "./memory.ss"
                 "./physics.ss"
                 "./pareto.ss"
                 "./shadow-firewall.ss"))

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableSTileLangAscend
  contract: STileLangAscendFeatureScopeType)
