;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .ref .slot? object?)
        (only-in :clan/poo/type Type. define-type))
(export FeatureContract)

(define-type (FeatureContract @ Type.)
  identity: 'idwr-mesh/gguf-tokenizer-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'gguf-tokenizer)
                    (object? (.ref scope 'gguf-tokenizer))
                    (.slot? (.ref scope 'gguf-tokenizer) 'requirement-id))))
