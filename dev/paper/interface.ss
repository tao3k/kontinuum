;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Public Scope Interface for `Dev.paper` (`dev/paper/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Paper)

(.def Paper
  identity: 'paper
  tags: '(kontinuum kontinuum.layer.dev)
  core: (.o admissions: (.o)
            scope-contract: PaperScopeType
            exports: (.o ideas:                impl.ideas
                         crucible-config:      impl.default-crucible-config
                         run-crucible:         impl.run-crucible
                         run-all-crucibles:    impl.run-all-crucibles
                         run-shannon-ablation: impl.run-shannon-ablation
                         verify-idea:          impl.verify-idea
                         report:               impl.paper-report))
  features: (.o))
