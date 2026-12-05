;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Autonomous Three-Cadence Self-Evolution Runtime
;;; (`runtime/residency/three-cadence-runtime.ss`, ADR-0074 Phase 25).
;;;
;;; Pure runtime domain orchestrator (ZERO `server/` imports):
;;;   Unifies all three cadences into ONE self-contained autonomous prototype:
;;;     - Fast Cadence (C11/Metal): lock-free `wave-window-meter` records real
;;;       decoded tokens & microsecond latencies on every live inference wave.
;;;     - Medium Cadence (Causal-ASCENT): `CausalAscentGovernorProto.` reconciles
;;;       host headroom `H_safe(t)` + `:gerbil-ascent` causal triggers + 4 lanes.
;;;     - Slow Cadence (Background SMP Daemon): every `evolve-every-waves` real
;;;       waves harvests exact `measured_tok_s` & C11 delta counters, dispatches
;;;       async self-evolution tick, actuates Plane-3 C11 `cooldown_epochs` +
;;;       live reserve + 4-lane bias, auto-persists durable JSON lineage, and
;;;       warm-starts fail-closed across restarts (Lean 4 Theorems 27–28).
;;;   - Automatically registers live observability with `overclock-telemetry.ss`
;;;     so `/metrics` exposes real-time Three-Cadence telemetry out of the box!

(import (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/residency/c4-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/evolution/wave-window-meter)

(export (import: :tao3k/kontinuum/runtime/evolution/wave-window-meter)
        ThreeCadenceRuntimeProto.
        make-three-cadence-runtime)

(.def (ThreeCadenceRuntimeProto. self [])
  governor:           #f
  meter:              #f
  daemon:             #f
  evolve-every-waves: 4
  lineage-path:       #f
  warm-started?:      #f
  last-evo-result-b:  #f

  ;; Fast-Cadence wave hook (called directly from inference loop / `Pareto-KDT` observer):
  ;; Records real `(tokens-decoded, wave-us)` lock-free and automatically triggers a
  ;; background Slow-Cadence self-evolution tick every `evolve-every-waves` waves!
  .observe-fast-wave!:
    (lambda ((tokens-decoded : :fixnum) (wave-us : :fixnum) (extra-candidates : :list := '()))
      (let* ((m     (:- (.@ self meter) wave-window-meter))
             (raw   (:- (.@ self evolve-every-waves) :fixnum))
             (cad   (if (fx> raw 1) raw 1))
             (w-cnt (wave-meter-record-wave! m tokens-decoded wave-us)))
        (if (fx< w-cnt cad)
          #f
          (.call self .flush-evolution-window! extra-candidates))))

  ;; Explicitly harvest the current sliding window and run one async Slow-Cadence tick.
  .flush-evolution-window!:
    (lambda ((extra-candidates : :list := '()) (override-ulp0? 'auto))
      (let* ((gov   (.@ self governor))
             (h     (.@ gov handle))
             (m     (:- (.@ self meter) wave-window-meter))
             (d     (:- (.@ self daemon) self-evolution-daemon))
             (lpath (.@ self lineage-path))
             (tel   (c4-lazy-handle-telemetry h))
             (ulp?  (if (eq? override-ulp0? 'auto)
                      (c4-lazy-handle-verify-hot-pool-0ulp? h)
                      (and override-ulp0? #t))))
        (let-values (((host-avail host-pressure) (.call gov .probe-host)))
          (let* ((win (wave-meter-harvest-window! m tel host-avail host-pressure ulp?))
                 (res (trigger-self-evolution-tick! d win extra-candidates)))
            (set-box! (.@ self last-evo-result-b) res)
            (when (and (string? lpath)
                       (memq (self-evolution-step-result-action res)
                             '(pareto-promoted promotion-confirmed regression-rollback)))
              (self-evolution-save-lineage! (:- (.@ gov evo-controller) self-evolution-controller) lpath))
            res))))

  ;; Unified live observability snapshot consumed by `/metrics` & Prometheus scrapers.
  .telemetry-snapshot:
    (lambda ()
      (let-values (((host-avail host-pressure) (.call (.@ self governor) .probe-host)))
        (let* ((gov   (.@ self governor))
               (h     (.@ gov handle))
               (m     (:- (.@ self meter) wave-window-meter))
               (tel   (c4-lazy-handle-telemetry h))
               (us    (hash-get tel "usable_bytes"))
               (fl    (hash-get tel "floor_bytes"))
               (res-b (.call gov .current-host-reserve))
               (hsafe (compute-host-safe-headroom-bytes us fl host-avail res-b host-pressure)))
          (hash ("enabled"                #t)
                ("warm_started"           (.@ self warm-started?))
                ("usable_bytes"           us)
                ("floor_bytes"            fl)
                ("host_avail_bytes"       host-avail)
                ("host_pressure_level"    host-pressure)
                ("host_reserve_bytes"     res-b)
                ("host_safe_headroom"     hsafe)
                ("cluster_safe_headroom"  hsafe)
                ("hot_pool_bytes"         (hash-get tel "hot_pool_bytes"))
                ("hot_pool_slots"         (hash-get tel "hot_pool_slots"))
                ("hot_pool_dispatch_hits" (hash-get tel "hot_pool_dispatch_hits"))
                ("c11_cooldown_epochs"    (c4-lazy-handle-cooldown-epochs h))
                ("wave_meter"             (wave-meter-stats m))
                ("self_evolution"         (.call gov .evolution-snapshot))))))

  ;; Clean shutdown: stop background SMP daemon, persist lineage, unregister `/metrics` hook.
  .shutdown!:
    (lambda ()
      (let ((d     (.@ self daemon))
            (lpath (.@ self lineage-path))
            (gov   (.@ self governor)))
        (register-overclock-telemetry-provider! #f)
        (when (self-evolution-daemon? d)
          (stop-self-evolution-daemon! d))
        (when (string? lpath)
          (with-catch void
            (lambda ()
              (self-evolution-save-lineage!
                (:- (.@ gov evo-controller) self-evolution-controller) lpath))))
        (void))))

(def (make-three-cadence-runtime gov
                                 (cadence-waves : :fixnum := 4)
                                 (persist-path #f)
                                 (wire-metrics? : :boolean := #t))
  (let* ((ctrl    (:- (.@ gov evo-controller) self-evolution-controller))
         (apply!  (lambda (s) (.call gov .apply-evolved-strategy! s)))
         (warm?   (if (string? persist-path)
                    (self-evolution-restore-lineage! ctrl persist-path apply!)
                    #f))
         (m       (new-wave-window-meter))
         (d       (start-self-evolution-daemon! ctrl apply!))
         (last-b  (box #f))
         (rt      (.mix (.o governor: gov
                            meter: m
                            daemon: d
                            evolve-every-waves: (if (fx> cadence-waves 1) cadence-waves 1)
                            lineage-path: persist-path
                            warm-started?: warm?
                            last-evo-result-b: last-b)
                        ThreeCadenceRuntimeProto.)))
    (when wire-metrics?
      (register-overclock-telemetry-provider! (lambda () (.call rt .telemetry-snapshot))))
    rt))
