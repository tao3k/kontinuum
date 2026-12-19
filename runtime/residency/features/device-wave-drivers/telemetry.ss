;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/telemetry
;;; Feature:   128B `still`-Slab Device Span & Wave Driver Telemetry Collector.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects)

(export
  default-device-span-actuator-telemetry-sink
  DeviceSpanActuatorCollector.
  reset-device-span-actuator-telemetry!
  device-span-actuator-telemetry-snapshot
  device-span-actuator-telemetry-hash)

;; Slots:
;;   0=sessions-opened       1=waves-executed       2=tokens-verified
;;   3=drafts-proposed       4=drafts-accepted      5=sync-tokens-flushed
;;   6=mcone-holes-batched   7=residency-denials    8=cow-slabs-released
;;   9=prefill-tokens       10=wave-errors         11=prefix-anchor-hits
;;  12=prefix-tokens-saved  13=prefix-evictions
(def default-device-span-actuator-telemetry-sink
  (make-still-telemetry-sink
    16
    '(device-span-sessions-opened
      device-span-waves-executed
      device-span-tokens-verified
      device-span-drafts-proposed
      device-span-drafts-accepted
      device-span-sync-tokens-flushed
      device-span-mcone-holes-batched
      device-span-residency-denials
      device-span-cow-slabs-released
      device-span-prefill-tokens
      device-span-wave-errors
      device-span-prefix-anchor-hits
      device-span-prefix-tokens-saved
      device-span-prefix-evictions)))

(.def (DeviceSpanActuatorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'device-span-actuator-telemetry
  implementation-name: 'still-slab-backed-device-span-actuator-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-device-span-actuator-telemetry-sink)

(def (reset-device-span-actuator-telemetry!) => :void
  (telemetry-sink-reset! default-device-span-actuator-telemetry-sink)
  (void))

(def (%ds-slot (idx : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-device-span-actuator-telemetry-sink idx)))
    s))

(def (device-span-actuator-telemetry-snapshot) => :list
  (let* ((waves (%ds-slot 1))
         (toks  (%ds-slot 2))
         (prop  (%ds-slot 3))
         (acc   (%ds-slot 4))
         (tpw-x100 (if (fx> waves 0) (fxquotient (fx* toks 100) waves) 0))
         (acc-pct  (if (fx> prop 0)  (fxquotient (fx* acc 100) prop) 0)))
    `((sessions-opened         . ,(%ds-slot 0))
      (waves-executed          . ,waves)
      (tokens-verified         . ,toks)
      (tokens-per-wave-x100    . ,tpw-x100)
      (drafts-proposed         . ,prop)
      (drafts-accepted         . ,acc)
      (draft-accept-pct        . ,acc-pct)
      (sync-tokens-flushed     . ,(%ds-slot 5))
      (mcone-holes-batched     . ,(%ds-slot 6))
      (residency-denials       . ,(%ds-slot 7))
      (cow-slabs-released      . ,(%ds-slot 8))
      (prefill-tokens          . ,(%ds-slot 9))
      (wave-errors             . ,(%ds-slot 10))
      (prefix-anchor-hits      . ,(%ds-slot 11))
      (prefix-tokens-saved     . ,(%ds-slot 12))
      (prefix-evictions        . ,(%ds-slot 13)))))

(def (device-span-actuator-telemetry-hash)
  (let ((s (device-span-actuator-telemetry-snapshot)))
    (hash ("sessions_opened"       (cdr (assq 'sessions-opened s)))
          ("waves_executed"        (cdr (assq 'waves-executed s)))
          ("tokens_verified"       (cdr (assq 'tokens-verified s)))
          ("tokens_per_wave_x100"  (cdr (assq 'tokens-per-wave-x100 s)))
          ("drafts_proposed"       (cdr (assq 'drafts-proposed s)))
          ("drafts_accepted"       (cdr (assq 'drafts-accepted s)))
          ("draft_accept_pct"      (cdr (assq 'draft-accept-pct s)))
          ("sync_tokens_flushed"   (cdr (assq 'sync-tokens-flushed s)))
          ("mcone_holes_batched"   (cdr (assq 'mcone-holes-batched s)))
          ("residency_denials"     (cdr (assq 'residency-denials s)))
          ("cow_slabs_released"    (cdr (assq 'cow-slabs-released s)))
          ("prefill_tokens"        (cdr (assq 'prefill-tokens s)))
          ("wave_errors"           (cdr (assq 'wave-errors s)))
          ("prefix_anchor_hits"    (cdr (assq 'prefix-anchor-hits s)))
          ("prefix_tokens_saved"   (cdr (assq 'prefix-tokens-saved s)))
          ("prefix_evictions"      (cdr (assq 'prefix-evictions s))))))
