;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
(import (only-in :clan/poo/object .def .o)
        "types.ss" (prefix-in "objects.ss" impl.))
(export Paper)
(.def Paper
  identity: 'paper
  tags: '(kontinuum kontinuum.layer.dev)
  core: (.o admissions: (.o) scope-contract: PaperScopeType
            exports: (.o ideas: impl.ideas verify-idea: impl.verify-idea report: impl.paper-report))
  features: (.o))
