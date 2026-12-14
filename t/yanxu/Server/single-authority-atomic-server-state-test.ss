;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-end single-authority atomic server state regression test:
;;;   1. `IdwrOpenAiSseGateway.` exposes ONLY wait-free `*-atomic` slots
;;;      (ZERO duplicated shadow `*-box` slots).
;;;   2. `make-cluster-traffic-governance-state` exposes ONLY `gov-ctrl` +
;;;      `tenant-buckets` (ZERO 12 duplicated shadow boxes, ZERO bidirectional
;;;      shadow-sync hacks); `traffic-governance-canary-acc` tracks exact
;;;      epoch-fenced Bresenham state.
;;;   3. `new-mesh-gateway-ctrl` publishes immutable `mesh-gateway-stats-snap`
;;;      as sole authority (ZERO mutable `legacy-stats-vec`).
;;;   4. `make-cluster-router-epp` exposes `rr-cursor-atomic` with ZERO dead
;;;      `rr-cursor-box`.
;;;   5. `Sub8ZeroSramSchedule.` uses domain-semantic `'sub8-zero-sram` ID.

(import :std/test
        (only-in :clan/poo/object .o .@ .slot?)
        :tao3k/kontinuum/server/delimited-control/gateway-dynamic-config
        :tao3k/kontinuum/server/delimited-control/http-sse
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-state
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-epp-state
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/stratum-tile)

(export single-authority-atomic-server-state-test)

(def single-authority-atomic-server-state-test
  (test-suite "Single-Authority Atomic Server State Closure"

    (test-case "IdwrOpenAiSseGateway has zero duplicated shadow *-box slots"
      (let* ((plane (.o max-active-big-box: (box 0)
                        tool-park-reclaim-box: (box 0)
                        total-nan-box: (box 0)))
             (gw    (make-openai-sse-gateway 19791 #f plane #f #f)))
        (for-each
          (lambda (s) (check (.slot? gw s) => #f))
          '(in-flight-box max-in-flight-box serialized-count-box hibernated-box
            srv-box run-box barrier-armed-box disconnect-aborts-box
            tokens-saved-box last-disconn-sent-box))
        (for-each
          (lambda (s) (check (.slot? gw s) => #t))
          '(in-flight-atomic max-in-flight-atomic serialized-count-atomic hibernated-atomic
            srv-atomic run-atomic barrier-armed-atomic disconnect-aborts-atomic
            tokens-saved-atomic last-disconn-sent-atomic))
        (check (delimited-gateway-with-serialized-admission! gw (lambda () 'ok)) => 'ok)
        (check (delimited-gateway-counter-ref (.@ gw in-flight-atomic)) => 0)
        (check (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)) => 1)
        (check (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)) => 1)))

    (test-case "ClusterTrafficGovernance uses sole atomic ctrl with zero shadow boxes"
      (let* ((tg (make-cluster-traffic-governance-state max-buckets: 8))
             (r  (.o traffic-gov-state: tg)))
        (for-each
          (lambda (s) (check (.slot? tg s) => #f))
          '(proto-box canary-target-box canary-weight-box canary-acc-box
            inflight-box canary-routes-box stable-routes-box affinity-pinned-box
            canary-fallbacks-box ratelimit-429-box priority-shed-503-box
            critical-admitted-box))
        (check (.slot? tg 'gov-ctrl) => #t)
        (let* ((snap (traffic-governance-install-canary! r "node-canary" 25))
               (ep   (vector-ref snap 0)))
          (check (vector-ref snap 1) => "node-canary")
          (check (vector-ref snap 2) => 25)
          (check (traffic-governance-canary-acc r) => 0)
          (check (traffic-governance-step-canary-bresenham! r (fx- ep 1)) => 'stale-epoch)
          (check (traffic-governance-canary-acc r) => 0)
          (check (traffic-governance-step-canary-bresenham! r ep) => 'stable)
          (check (traffic-governance-canary-acc r) => 25)
          ;; Empty target enforces zero weight and resets acc
          (let ((snap2 (traffic-governance-install-canary! r "" 80)))
            (check (vector-ref snap2 2) => 0)
            (check (traffic-governance-canary-acc r) => 0)))
        ;; Wait-free saturating inflight
        (check (cluster-traffic-governance-enter-inflight! r) => 0)
        (check (cluster-traffic-governance-leave-inflight! r) => 0)
        (check (cluster-traffic-governance-leave-inflight! r) => 0)))

    (test-case "MeshGateway ctrl publishes sole immutable stats snapshot"
      (let* ((ctrl (new-mesh-gateway-ctrl max-conns: 4 init-phys-mb: 120 init-headroom-mb: 4096))
             (snap (mesh-gateway-record-inference-stats!
                     ctrl "model-a" 16 #t #f 200 150 3800 180 0 0 #t 250)))
        (check (mesh-gateway-stats-snap-total-requests snap) => 1)
        (check (mesh-gateway-stats-snap-total-tokens snap) => 16)
        (check (mesh-gateway-stats-snap-peak-phys-mb snap) => 200)
        (check (eq? (mesh-gateway-stats-snapshot ctrl) snap) => #t)))

    (test-case "ClusterRouterEpp has rr-cursor-atomic and zero dead rr-cursor-box"
      (let ((r (make-cluster-router-epp port: 19792)))
        (check (.slot? r 'rr-cursor-box) => #f)
        (check (.slot? r 'rr-cursor-atomic) => #t)))

    (test-case "StratumTile uses domain-semantic Sub8ZeroSramSchedule"
      (check (.@ Sub8ZeroSramSchedule. schedule-id) => 'sub8-zero-sram)
      (check (.@ FastDecodeSchedule. schedule-id) => 'sub8-zero-sram))))
