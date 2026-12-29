;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(residency +hole-dag-actors)` (`HoleDagActorsIface`)
;;;   2. `(residency +span-serving-actors)` (`SpanServingActorsIface`)
;;;   3. `(residency +bitplane-fastweight-actors)` (`BitplaneFastweightActorsIface`)
;;;   4. Physical deletion of all ten retired `server/` modules (zero shims).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/types
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/turn-exec
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/objects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/types
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/turn-exec
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/objects
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/types
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/effects
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/turn-exec
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/objects)

(export runtime-hole-span-bitplane-actors-features-pbt-test)

(def runtime-hole-span-bitplane-actors-features-pbt-test
  (test-suite "Single-Authority Runtime Hole/Span/Bitplane Actors Yuanxu Features PBT"

    (test-case "1. (residency +hole-dag-actors) HoleDagActorsIface supervisor lifecycle & metrics"
      (let ((iface (.@ ResidencyHoleDagActorsExports hole-dag-actors-iface)))
        (check (HoleDagActorsIface? iface) => #t)
        (HoleDagActorsIface-reset-effects-metrics! iface)
        (HoleDagActorsIface-reset-actor-telemetry! iface)
        (check (list? (HoleDagActorsIface-effects-metrics iface)) => #t)
        (check (list? (HoleDagActorsIface-actor-telemetry-snapshot iface)) => #t)
        (let ((sup (HoleDagActorsIface-start-supervisor! iface 8192 8333)))
          (try
            (check (mcone-hole-supervisor? sup) => #t)
            (check (HoleDagActorsIface-supervisor-closed? iface sup) => #f)
            (check (list? (HoleDagActorsIface-supervisor-stats iface sup)) => #t)
            (finally
              (check (HoleDagActorsIface-stop-supervisor! iface sup) => #t)))
          (check (HoleDagActorsIface-supervisor-closed? iface sup) => #t))))

    (test-case "2. (residency +span-serving-actors) SpanServingActorsIface supervisor lifecycle & entropy gate"
      (let ((iface (.@ ResidencySpanServingActorsExports span-serving-actors-iface)))
        (check (SpanServingActorsIface? iface) => #t)
        (SpanServingActorsIface-reset-effects-metrics! iface)
        (SpanServingActorsIface-reset-actor-telemetry! iface)
        (check (list? (SpanServingActorsIface-effects-metrics iface)) => #t)
        (check (list? (SpanServingActorsIface-actor-telemetry-snapshot iface)) => #t)
        (let ((dec (SpanServingActorsIface-evaluate-entropy-gate
                     iface (make-entropy-gate-effect
                             'coding-edit #f #t 5 9.0 1.0 0.2 8 32 #f 0 0 1 4))))
          (check (entropy-gate-decision? dec) => #t))
        (let ((sup (SpanServingActorsIface-start-supervisor! iface)))
          (try
            (check (span-kernel-supervisor? sup) => #t)
            (check (list? (SpanServingActorsIface-supervisor-stats iface sup)) => #t)
            (finally
              (check (SpanServingActorsIface-stop-supervisor! iface sup) => #t))))))

    (test-case "3. (residency +bitplane-fastweight-actors) BitplaneFastweightActorsIface supervisor lifecycle & metrics"
      (let ((iface (.@ ResidencyBitplaneFastweightActorsExports bitplane-fastweight-actors-iface)))
        (check (BitplaneFastweightActorsIface? iface) => #t)
        (BitplaneFastweightActorsIface-reset-effects-metrics! iface)
        (BitplaneFastweightActorsIface-reset-actor-telemetry! iface)
        (check (list? (BitplaneFastweightActorsIface-effects-metrics iface)) => #t)
        (check (list? (BitplaneFastweightActorsIface-actor-telemetry-snapshot iface)) => #t)
        (let ((sup (BitplaneFastweightActorsIface-start-supervisor! iface #f #f)))
          (try
            (check (bitplane-fw-kernel-supervisor? sup) => #t)
            (check (BitplaneFastweightActorsIface-supervisor-closed? iface sup) => #f)
            (check (list? (BitplaneFastweightActorsIface-supervisor-stats iface sup)) => #t)
            (check (fx>= (BitplaneFastweightActorsIface-supervisor-obs-count iface sup) 0) => #t)
            (check (BitplaneFastweightActorsIface-match-fastweight iface sup "probe-miss" 'any) => #f)
            (finally
              (BitplaneFastweightActorsIface-stop-supervisor! iface sup)))
          (check (BitplaneFastweightActorsIface-supervisor-closed? iface sup) => #t))))

    (test-case "4. Zero retired server modules remain on disk"
      (for-each
        (lambda (retired)
          (check (file-exists? retired) => #f))
        '("server/scheduler-plane/features/continuation-session/hole-dag-effects.ss"
          "server/actor-protocol/mcone-hole-turn-exec.ss"
          "server/actor-protocol/mcone-hole-actor.ss"
          "server/scheduler-plane/features/continuation-session/serving-effects.ss"
          "server/actor-protocol/span-serving-turn-exec.ss"
          "server/actor-protocol/span-serving-actor.ss"
          "server/actor-protocol/features/epistemic-control/bitplane-fastweight-mop.ss"
          "server/scheduler-plane/features/continuation-session/bitplane-fastweight-effects.ss"
          "server/actor-protocol/bitplane-fastweight-turn-exec.ss"
          "server/actor-protocol/bitplane-fastweight-actor.ss")))))
