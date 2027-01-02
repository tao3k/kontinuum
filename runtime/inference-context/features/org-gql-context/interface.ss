;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `Runtime.InferenceContext` `+org-gql-jump-materializer`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" OrgGqlJumpMaterializerFeatureScopeType)
        (only-in "./objects.ss" EnableOrgGqlJumpMaterializer))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableOrgGqlJumpMaterializer
  contract: OrgGqlJumpMaterializerFeatureScopeType)
