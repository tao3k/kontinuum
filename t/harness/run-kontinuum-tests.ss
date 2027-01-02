;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Repository-level Yuanxu Loader test layout admission harness for Kontinuum.
;;; Enforces Yuanxu Core's admit-module-test-layout! contract:
;;;   - Every local Loader owner publishes *-test.ss suites under t/yanxu/<Mount>/<owner>/
;;;   - Cross-mount integration suites stay under t/integration/
;;;   - Zero stray *-test.ss files exist directly under t/
(import (only-in :clan/poo/object .get .call)
        (only-in :std/source this-source-file)
        (only-in :tao3k/yuanxu/module-system/source/directory module-directory-context)
        (only-in :tao3k/yuanxu/module-system/building/test-projection admit-module-test-layout!)
        (only-in "../../init.ss" tao3k/kontinuum.init.exports))
(export admit-kontinuum-test-layout!)

(def (admit-kontinuum-test-layout!)
  (def init (path-normalize (path-expand "../../init.ss" (path-directory (this-source-file)))))
  (def context
    (module-directory-context init
      (lambda (_) (error "test roster must leave publications cold"))
      publication-prepares-source?: #t))
  (def tests
    (.call (.get tao3k/kontinuum.init.exports tests qualification)
      .select (.get context loader-roots)))
  (def files (.get tests spec))
  ((.get tests admit-current))
  (admit-module-test-layout! context files
    require-owner-tests?: #t
    independent-directories:
    '("conformance" "fixtures" "harness" "integration" "support")))
