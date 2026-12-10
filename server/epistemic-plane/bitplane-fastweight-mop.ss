;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin leaf adapter for `(decode +bitplane-fastweight)` MOP engine.
;;; Canonical single authority lives in
;;; `:tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop`.

(import :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop)

(export (import: :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types)
        (import: :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop)
        default-wave-f-mop-telemetry-sink
        wave-f-mop-telemetry-snapshot
        reset-wave-f-mop-telemetry!
        make-wave-f-trace-recorder-empty
        record-wave-f-trace-event!
        wave-f-trace-recorder-events
        verify-wave-f-refinement-trace
        make-wave-f-trace-event)

(def default-wave-f-mop-telemetry-sink default-bitplane-mop-telemetry-sink)
(def wave-f-mop-telemetry-snapshot bitplane-mop-telemetry-snapshot)
(def reset-wave-f-mop-telemetry! reset-bitplane-mop-telemetry!)
(def make-wave-f-trace-recorder-empty make-bitplane-trace-recorder-empty)
(def record-wave-f-trace-event! record-bitplane-trace-event!)
(def wave-f-trace-recorder-events bitplane-trace-recorder-events)
(def verify-wave-f-refinement-trace verify-bitplane-refinement-trace)
(def make-wave-f-trace-event make-bitplane-trace-event)
