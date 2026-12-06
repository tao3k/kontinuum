;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scope Contract Types for Standalone `runtime/residency-guard/` Module (`REQ-EMMU-55`).

(import (only-in :clan/poo/type define-type Object)
        :clan/poo/object
        :clan/poo/types/object-contract)

(export ResidencyGuardScopeType)

(def ResidencyGuardScopeType
  (.cc ObjectContract.
       identity: 'kontinuum.residency-guard.scope
       extra-fields: 'delegate
       constraints: (list Object)
       responsibilities:
       (.o identity: Object
           tags: Object
           core: Object
           features: Object)))
