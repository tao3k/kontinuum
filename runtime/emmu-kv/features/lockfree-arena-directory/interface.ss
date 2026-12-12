;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu-kv +lockfree-arena-directory)` (`REQ-DELC-69`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" LockFreeArenaDirectoryFeatureContract)
        (only-in "./objects.ss" EnableLockFreeArenaDirectory))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableLockFreeArenaDirectory
  contract: LockFreeArenaDirectoryFeatureContract)
