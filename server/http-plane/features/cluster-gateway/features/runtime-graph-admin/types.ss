;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type Type. define-type))
(export FeatureContract)

(define-type (FeatureContract @ Type.)
  identity: 'idwr-mesh/runtime-graph-admin-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'runtime-graph-admin)
                    (object? (.ref scope 'runtime-graph-admin))
                    (.slot? (.ref scope 'runtime-graph-admin) 'try-http-route!)
                    (.slot? (.ref scope 'runtime-graph-admin) 'status-response)
                    (.slot? (.ref scope 'runtime-graph-admin) 'plan->wire-hash))))
