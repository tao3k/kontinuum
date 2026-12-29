;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type Type. define-type))
(export FeatureContract)

(define-type (FeatureContract @ Type.)
  identity: 'idwr-mesh/dynamical-stability-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'dynamical-stability)
                    (object? (.ref scope 'dynamical-stability))
                    (.slot? (.ref scope 'dynamical-stability) 'requirement-id)
                    (.slot? (.ref scope 'dynamical-stability) 'wavefront-stability)
                    (.slot? (.ref scope 'dynamical-stability) 'novelty-policy)
                    (.slot? (.ref scope 'dynamical-stability) 'anti-loop-drafter))))
