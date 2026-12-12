;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core module role implementation for `Runtime.residency`.

(import (only-in :clan/poo/object .o)
        "./types.ss")

(export (import: "./types.ss")
        ResidencyModuleIdentity.)

(def ResidencyModuleIdentity.
  (.o (module := 'residency)
      (layer := 'runtime)))
