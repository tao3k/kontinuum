;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin Silicon Runtime POO Feature for DFlash (`(epistemic-collapse +dflash-runtime)`).
;;; Composes pure `Std.Decoding` (`DflashDecodingProto.`) with the silicon device/safetensors
;;; adapter (`dflash-block-drafter`).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 DflashDecodingProto.
                 decoding-quantum-step-4-to-8-admitted?)
        "../../dflash-block-drafter.ss")

(export dflash-runtime-feature EnableDflashRuntime)

(.def dflash-runtime-feature
  feature: 'epistemic-collapse-dflash-runtime
  implementation: 'silicon-dflash-block-diffusion-runtime-adapter
  (DflashDecodingProto. := DflashDecodingProto.)
  (DFlashBlockDrafter. := DFlashBlockDrafter.)
  (create-engine := dflash-engine-create)
  (engine? := dflash-block-engine?)
  (has-weights? := dflash-block-engine-has-weights?)
  (propose-tree! := dflash-engine-propose-tree!)
  (commit-wave! := dflash-engine-commit-wave!)
  (rollback-ctx! := dflash-engine-rollback-ctx!)
  (reset! := dflash-engine-reset!)
  (stats := dflash-engine-stats)
  (step-4-to-8? := decoding-quantum-step-4-to-8-admitted?))

(def (EnableDflashRuntime (inherited :~ object?))
  (.o (:: self inherited)
      (dflash-runtime := dflash-runtime-feature)))
