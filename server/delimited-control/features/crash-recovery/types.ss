;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type Type. define-type))
(export FeatureContract)

(define-type (FeatureContract @ Type.)
  identity: 'delimited-control/crash-recovery-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'crash-recovery)
                    (object? (.ref scope 'crash-recovery))
                    (.slot? (.ref scope 'crash-recovery) 'requirement-id))))
