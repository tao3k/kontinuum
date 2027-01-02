;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Type Contract for `(emmu-kv +lockfree-arena-directory)` (`REQ-DELC-69`).

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export LockFreeArenaDirectoryFeatureContract)

(def LockFreeArenaDirectoryFeatureContract
  (make-feature-scope-contract
    'emmu-kv/lockfree-arena-directory-feature
    'lockfree-arena-directory
    'emmu-kv-lockfree-arena-directory
    'wait-free-cow-arena-directory-and-reader-borrow-fence
    required-export-slot: 'policy))
