;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +idwr-tape-prewarm)`.

(import (only-in :clan/poo/object .o object?)
        (only-in "./tape-prewarm.ss" slot-super32-with-prewarm-mode! slot-prewarm-zero-recompile-tapes! slot-prewarm-after-upgrade! slot-prewarm-fault-count reset-slot-prewarm-fault-count!))

(export IdwrTapePrewarmExports
        EnableIdwrTapePrewarm)

(def IdwrTapePrewarmExports
  (.o (feature := 'residency-idwr-tape-prewarm)
      (implementation := 'residency-idwr-zero-recompile-tape-prewarm)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-tape-prewarm/interface)
      (with-prewarm-mode! := slot-super32-with-prewarm-mode!)
      (prewarm-tapes! := slot-prewarm-zero-recompile-tapes!)
      (prewarm-after-upgrade! := slot-prewarm-after-upgrade!)
      (fault-count := slot-prewarm-fault-count)
      (reset-fault-count! := reset-slot-prewarm-fault-count!)))

(def (EnableIdwrTapePrewarm (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-tape-prewarm := IdwrTapePrewarmExports)))
