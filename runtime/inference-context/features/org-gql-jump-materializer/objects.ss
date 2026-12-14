;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Runtime.InferenceContext` Feature (`+org-gql-jump-materializer`).

(import (only-in :clan/poo/object .def .o .mix)
        "./materializer.ss")

(export
  org-gql-jump-materializer-feature
  EnableOrgGqlJumpMaterializer)

(.def org-gql-jump-materializer-feature
  feature: 'org-gql-jump-materializer
  implementation: 'scale-free-dual-channel-org-gql-jump-materializer
  materializer: OrgGqlJumpMaterializer.)

(def (EnableOrgGqlJumpMaterializer scope)
  (.mix (.o org-gql-jump-materializer: org-gql-jump-materializer-feature)
        scope))
