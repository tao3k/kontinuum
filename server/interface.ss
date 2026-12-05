;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export Server)

(.def Server
  identity: 'server
  tags: '(kontinuum kontinuum.layer.server)
  core: (.o admissions: (.o)
            scope-contract: ServerScopeType
            exports: (.o name: impl.server-name
                         runtime-plane: impl.server-runtime-plane
                         entrypoint: impl.server-entrypoint
                         library-roots: impl.server-library-roots
                         forbidden-imports: impl.server-forbidden-imports))
  features: (.o))
