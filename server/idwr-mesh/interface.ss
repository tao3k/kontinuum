;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export IdwrMesh)

(.def IdwrMesh
  identity: 'idwr-mesh
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.idwr kontinuum.cap.sparse-moe)
  core: (.o admissions: (.o)
            scope-contract: IdwrMeshScopeType
            exports: (.o name: impl.module-name
                         runtime-plane: impl.module-runtime-plane
                         library-roots: impl.library-roots
                         formal-requirements: impl.formal-requirements))
  features: '(sparse-pager host-simd-fabric host-os-governor epoch-burst gguf-tokenizer dynamical-stability runtime-graph-admin dynamic-config-admin emmu-admin))
