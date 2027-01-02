;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/algorithms/content-packstore)
(export StdContentPackStoreExports EnableStdContentPackStore)

(def StdContentPackStoreExports
  (.o (feature := 'content-packstore)
      (implementation := 'crc32c-cas-cartridge-and-dred-packstore)
      (prototype := ContentAddressedPackStore.)
      (crc32c := crc32c-u8vector)
      (save-cartridge! := cartridge-save-atomic!)
      (restore-cartridge! := cartridge-restore!)
      (open := packstore-open)
      (close! := packstore-close!)
      (put! := packstore-put!)
      (restore! := packstore-restore!)
      (retract! := packstore-dred-retract!)
      (compact! := packstore-compact!)
      (stats! := packstore-stats!)))

(def (EnableStdContentPackStore (inherited :~ object?))
  (.o (:: self inherited)
      (content-packstore := StdContentPackStoreExports)))
