;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +graceful-drain-checkpoint)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint)

(export EmmuGracefulDrainCheckpointExports
        EnableEmmuGracefulDrainCheckpoint)

(def EmmuGracefulDrainCheckpointExports
  (.o (feature := 'graceful-drain-checkpoint)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/graceful-drain-checkpoint/interface)
      (graceful-drain-checkpoint-caps := graceful-drain-checkpoint-caps)
      (emmu-has-graceful-drain-checkpoint? := emmu-has-graceful-drain-checkpoint?)
      (acquire-graceful-drain-coordinator! := acquire-graceful-drain-coordinator!)
      (release-graceful-drain-coordinator! := release-graceful-drain-coordinator!)
      (graceful-drain-admit-request! := graceful-drain-admit-request!)
      (graceful-drain-leave-request! := graceful-drain-leave-request!)
      (graceful-drain-allow-fenced-write? := graceful-drain-allow-fenced-write?)
      (begin-graceful-drain-and-seal! := begin-graceful-drain-and-seal!)
      (accept-graceful-handoff! := accept-graceful-handoff!)
      (graceful-drain-telemetry := graceful-drain-telemetry)))

(def (EnableEmmuGracefulDrainCheckpoint (inherited :~ object?))
  (.o (:: self inherited)
      (graceful-drain-checkpoint := EmmuGracefulDrainCheckpointExports)))
