;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +vpt-megawave)` (ADR-0110).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/vpt-megawave)

(export EmmuVptMegawaveLiveExports
        EnableEmmuVptMegawaveLive)

(def EmmuVptMegawaveLiveExports
  (.o (feature := 'vpt-megawave)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/vpt-megawave/interface)
      (emmu-has-vpt-megawave? := emmu-has-vpt-megawave?)
      (open-vpt-megawave-engine! := open-vpt-megawave-engine!)
      (close-vpt-megawave-engine! := close-vpt-megawave-engine!)
      (submit-vpt-megawave-async! := submit-vpt-megawave-async!)
      (await-vpt-megawave! := await-vpt-megawave!)
      (refresh-vpt-online-exfold-slc! := refresh-vpt-online-exfold-slc!)
      (execute-vpt-megawave-2bank-overlapped-fanout! := execute-vpt-megawave-2bank-overlapped-fanout!)))

(def (EnableEmmuVptMegawaveLive (inherited :~ object?))
  (.o (:: self inherited)
      (vpt-megawave := EmmuVptMegawaveLiveExports)))
