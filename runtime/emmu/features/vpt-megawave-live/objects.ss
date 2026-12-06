;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +vpt-megawave-live)` (ADR-0110).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu/vpt-megawave-live)

(export EmmuVptMegawaveLiveExports
        EnableEmmuVptMegawaveLive)

(def EmmuVptMegawaveLiveExports
  (.o (feature := 'vpt-megawave-live)
      (library := 'tao3k/kontinuum/runtime/emmu/features/vpt-megawave-live/interface)
      (emmu-has-vpt-megawave-live? := emmu-has-vpt-megawave-live?)
      (open-vpt-megawave-engine! := open-vpt-megawave-engine!)
      (close-vpt-megawave-engine! := close-vpt-megawave-engine!)
      (submit-vpt-megawave-async! := submit-vpt-megawave-async!)
      (await-vpt-megawave! := await-vpt-megawave!)
      (refresh-vpt-online-exfold-slc! := refresh-vpt-online-exfold-slc!)
      (execute-vpt-megawave-2bank-overlapped-smp! := execute-vpt-megawave-2bank-overlapped-smp!)))

(def (EnableEmmuVptMegawaveLive (inherited :~ object?))
  (.o (:: self inherited)
      (vpt-megawave-live := EmmuVptMegawaveLiveExports)))
