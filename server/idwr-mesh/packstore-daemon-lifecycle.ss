;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Production Daemon Lifecycle Guard — Cross-Process
;;; Single-Writer PackStore Kernel Lock (`flock`), Periodic Background
;;; Checkpoint Scheduler (`--checkpoint-interval-sec N`) & Graceful-Shutdown
;;; In-Flight HTTP Request Drain (`server/idwr-mesh/packstore-daemon-lifecycle.ss`,
;;; `REQ-IDWR-87`, 248-Mutant / 34th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export MeshPackstoreDaemonLifecycle.
        packstore-lock-path
        packstore-writer-lock-acquire!
        packstore-writer-lock-release!
        make-gateway-lifecycle-state
        gateway-lifecycle-draining?
        gateway-lifecycle-enter-request!
        gateway-lifecycle-leave-request!
        gateway-lifecycle-begin-drain!
        gateway-lifecycle-wait-drain!
        gateway-lifecycle-begin-drain-and-wait!
        start-periodic-checkpoint-scheduler!
        stop-periodic-checkpoint-scheduler!
        gateway-lifecycle-telemetry-alist
        packstore-daemon-lifecycle-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-predicate!)
        :tao3k/kontinuum/server/idwr-mesh/packstore-restart-recovery
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-make host-thread-start!))

(.def (MeshPackstoreDaemonLifecycle. self)
  cache-engine: 'emmu-cache
  role:         'packstore-daemon-lifecycle-guard)

(def (packstore-lock-path pack-path)
  (string-append pack-path ".lock"))

(def (packstore-writer-lock-acquire! pack-path)
  (let* ((lpath (packstore-lock-path pack-path))
         (fd    (idwr-os-flock-acquire! lpath)))
    (if (>= fd 0) fd #f)))

(def (packstore-writer-lock-release! lc)
  (mesh-daemon-fd-release-once!
    (.@ lc mtx)
    (.@ lc lock-fd-box)
    c-kont-idwr-pack-lock-release)
  (void))

(def (make-gateway-lifecycle-state pack-path lock-fd)
  (let ((lc
         (.o (:: @ MeshPackstoreDaemonLifecycle.)
             lock-path:            (if (string? pack-path) (packstore-lock-path pack-path) #f)
             lock-fd-box:          (make-atomic-box (or lock-fd -1))
             mtx:                  (make-completion-fifo-gate 'idwr-daemon-lifecycle)
             draining-box:         (make-atomic-box #f)
             draining-gate:        (create-mesh-oneshot-gate)
             inflight-box:         (make-atomic-box 0)
             drained-total-box:    (make-atomic-box 0)
             drain-503-box:        (make-atomic-box 0)
             periodic-running-box: (make-atomic-box #f)
             periodic-thread-box:  (make-atomic-box #f)
             periodic-ckpts-box:   (make-atomic-box 0)
             periodic-rots-box:    (make-atomic-box 0)
             periodic-errors-box:  (make-atomic-box 0)
             auto-compact-thresh-box:     (make-atomic-box 0)
             auto-compactions-box:        (make-atomic-box 0)
             max-clusters-per-tenant-box: (make-atomic-box 0)
             tenant-quota-rejects-box:    (make-atomic-box 0)
             auth-policy-box:             (make-atomic-box #f)
             auth-policy-path-box:        (make-atomic-box #f)
             auth-policy-version-box:     (make-atomic-box 0)
             auth-policy-reloads-box:     (make-atomic-box 0)
             auth-policy-sighup-box:      (make-atomic-box 0)
             auth-policy-rejects-box:     (make-atomic-box 0)
             auth-401-box:                (make-atomic-box 0)
             auth-403-box:                (make-atomic-box 0)
             rate-buckets-box:            (make-atomic-box (make-hash-table))
             rate-429-box:                (make-atomic-box 0)
             audit-log-path-box:          (make-atomic-box #f)
             audit-max-bytes-box:         (make-atomic-box 0)
             audit-rotations-box:         (make-atomic-box 0)
             audit-seq-box:               (make-atomic-box 0)
             audit-last-hash-box:         (make-atomic-box "0000000000000000000000000000000000000000000000000000000000000000")
             audit-tamper-box:            (make-atomic-box 0)
             audit-events-box:            (make-atomic-box 0)
             audit-errors-box:            (make-atomic-box 0)
             sleep-word-atomic:           (make-atomic-fxbox 0)
             sleep-503-atomic:            (make-atomic-fxbox 0)
             responses-store-box:         (make-atomic-box (make-hash-table))
             responses-seq-atomic:        (make-atomic-fxbox 0)
             responses-hits-atomic:       (make-atomic-fxbox 0)
             responses-misses-atomic:     (make-atomic-fxbox 0)
             responses-cross-model-atomic: (make-atomic-fxbox 0)
             tenant-inflight-box:         (make-atomic-box (make-hash-table))
             tenant-inflight-503-atomic:  (make-atomic-fxbox 0)
             protocol-registry-box:       (create-serving-singleton-cell 'gateway-protocol-registry)
             node-id-box:                 (make-atomic-box #f)
             responses-sse-count-box:     (make-atomic-box 0)
             affinity-probes-box:         (make-atomic-box 0)
             state-handoff-proto-atomic:  (make-atomic-box #f)
             state-exports-atomic:        (make-atomic-fxbox 0)
             state-imports-atomic:        (make-atomic-fxbox 0)
             state-tamper-409-atomic:     (make-atomic-fxbox 0))))
    ;; Eagerly materialize lazy POO slots before concurrent actor publication.
    (for-each
      (lambda (slot) (.ref lc slot))
      '(lock-path lock-fd-box mtx draining-box draining-gate inflight-box drained-total-box
        drain-503-box periodic-running-box periodic-thread-box periodic-ckpts-box
        periodic-rots-box periodic-errors-box auto-compact-thresh-box
        auto-compactions-box max-clusters-per-tenant-box tenant-quota-rejects-box
        auth-policy-box auth-policy-path-box auth-policy-version-box
        auth-policy-reloads-box auth-policy-sighup-box auth-policy-rejects-box
        auth-401-box auth-403-box rate-buckets-box rate-429-box
        audit-log-path-box audit-max-bytes-box audit-rotations-box audit-seq-box
        audit-last-hash-box audit-tamper-box audit-events-box audit-errors-box
        sleep-word-atomic sleep-503-atomic responses-store-box
        responses-seq-atomic responses-hits-atomic responses-misses-atomic
        responses-cross-model-atomic tenant-inflight-box tenant-inflight-503-atomic
        protocol-registry-box node-id-box responses-sse-count-box
        affinity-probes-box state-handoff-proto-atomic state-exports-atomic
        state-imports-atomic state-tamper-409-atomic))
    lc))

(def (gateway-lifecycle-draining? lc)
  (mesh-oneshot-gate-closed? (.@ lc draining-gate)))

(def (gateway-lifecycle-enter-request! lc)
  (mesh-drain-enter!
    (.@ lc mtx)
    (.@ lc draining-box)
    (.@ lc inflight-box)
    (.@ lc drain-503-box)))

(def (gateway-lifecycle-leave-request! lc)
  (mesh-drain-leave!
    (.@ lc mtx)
    (.@ lc draining-box)
    (.@ lc inflight-box)
    (.@ lc drained-total-box)))

(def (gateway-lifecycle-begin-drain! lc)
  (mesh-drain-begin!
    (.@ lc mtx)
    (.@ lc draining-box)
    (.@ lc inflight-box)
    draining-gate: (.@ lc draining-gate)))

(def (gateway-lifecycle-wait-drain! lc timeout-sec: (p-timeout 30.0))
  (let ((deadline (+ (host-clock-now-s) (max 0.1 p-timeout))))
    (let lp ()
      (let ((drain-latch (create-event-latch 'packstore-daemon-drain)))
        (event-latch-wait-predicate!
          drain-latch
          (lambda ()
            (let-values (((_dr rem _dt _r503)
                          (mesh-drain-snapshot
                            (.@ lc mtx)
                            (.@ lc draining-box)
                            (.@ lc inflight-box)
                            (.@ lc drained-total-box)
                            (.@ lc drain-503-box))))
              (<= rem 0)))
          (max 0.0 (- deadline (host-clock-now-s)))
          0.02)
        (let-values (((_dr rem drained-tot rej-503)
                      (mesh-drain-snapshot
                        (.@ lc mtx)
                        (.@ lc draining-box)
                        (.@ lc inflight-box)
                        (.@ lc drained-total-box)
                        (.@ lc drain-503-box))))
          `((drained            . ,(= rem 0))
            (inflight-remaining . ,rem)
            (inflight-drained   . ,drained-tot)
            (drain-503-rejects  . ,rej-503)))))))

(def (gateway-lifecycle-begin-drain-and-wait! gw timeout-sec: (p-timeout 30.0))
  (let ((lc (.@ gw lifecycle)))
    (gateway-lifecycle-begin-drain! lc)
    (gateway-lifecycle-wait-drain! lc timeout-sec: p-timeout)))

(def (%sleep-interruptible! running-box total-sec)
  (let ((latch (create-event-latch 'packstore-periodic-wait)))
    (event-latch-wait-predicate!
      latch
      (lambda () (not (atomic-box-ref running-box)))
      (max 0.0 (exact->inexact total-sec))
      0.05)
    (void)))

(def (start-periodic-checkpoint-scheduler! gw interval-sec
                                           manifest-path: (p-mpath #f)
                                           on-tick-fn: (p-on-tick #f))
  (let ((lc (.@ gw lifecycle)))
    (mesh-daemon-scheduler-try-start!
      (.@ lc mtx)
      (.@ lc periodic-running-box)
      (.@ lc periodic-thread-box)
      interval-sec
      (lambda ()
        (host-thread-start!
          (host-thread-make
            (lambda ()
              (let lp ()
                (%sleep-interruptible! (.@ lc periodic-running-box) interval-sec)
                (when (and (atomic-box-ref (.@ lc periodic-running-box))
                           (not (atomic-box-ref (.@ lc draining-box))))
                  (with-exception-catcher
                    (lambda (_e)
                      (atomic-box-set! (.@ lc periodic-errors-box)
                                (+ (atomic-box-ref (.@ lc periodic-errors-box)) 1)))
                    (lambda ()
                      (let ((ck (mesh-with-owned-lock (.@ gw gpu-mutex)
                                  (lambda ()
                                    (when p-on-tick (p-on-tick gw))
                                    (packstore-checkpoint-paged-bank! gw manifest-path: p-mpath)))))
                        (when (cdr (assoc 'ok ck))
                          (atomic-box-set! (.@ lc periodic-ckpts-box)
                                    (+ (atomic-box-ref (.@ lc periodic-ckpts-box)) 1))
                          (when (cdr (assoc 'rotated-prev ck))
                            (atomic-box-set! (.@ lc periodic-rots-box)
                                      (+ (atomic-box-ref (.@ lc periodic-rots-box)) 1)))))))
                  (lp))))
            'idwr-periodic-checkpoint))))
    lc))

(def (stop-periodic-checkpoint-scheduler! gw timeout-sec: (p-timeout 10.0))
  (let ((lc (.@ gw lifecycle)))
    (mesh-daemon-scheduler-stop-and-join!
      (.@ lc mtx)
      (.@ lc periodic-running-box)
      (.@ lc periodic-thread-box)
      p-timeout)
    `((periodic-checkpoints  . ,(atomic-box-ref (.@ lc periodic-ckpts-box)))
      (periodic-ab-rotations . ,(atomic-box-ref (.@ lc periodic-rots-box)))
      (periodic-errors       . ,(atomic-box-ref (.@ lc periodic-errors-box))))))

(def (gateway-lifecycle-telemetry-alist lc)
  (let ((sword (atomic-fxbox-ref (.@ lc sleep-word-atomic) 'acquire)))
    `((writer-lock-held      . ,(if (>= (atomic-box-ref (.@ lc lock-fd-box)) 0) 1 0))
      (gateway-draining      . ,(if (atomic-box-ref (.@ lc draining-box)) 1 0))
      (inflight-requests     . ,(atomic-box-ref (.@ lc inflight-box)))
      (inflight-drained      . ,(atomic-box-ref (.@ lc drained-total-box)))
      (drain-503-rejects     . ,(atomic-box-ref (.@ lc drain-503-box)))
      (periodic-checkpoints  . ,(atomic-box-ref (.@ lc periodic-ckpts-box)))
      (periodic-ab-rotations . ,(atomic-box-ref (.@ lc periodic-rots-box)))
      (periodic-errors       . ,(atomic-box-ref (.@ lc periodic-errors-box)))
      (auto-compact-thresh     . ,(atomic-box-ref (.@ lc auto-compact-thresh-box)))
      (auto-compactions        . ,(atomic-box-ref (.@ lc auto-compactions-box)))
      (max-clusters-per-tenant . ,(atomic-box-ref (.@ lc max-clusters-per-tenant-box)))
      (tenant-quota-rejects    . ,(atomic-box-ref (.@ lc tenant-quota-rejects-box)))
      (auth-policy-active      . ,(if (atomic-box-ref (.@ lc auth-policy-box)) 1 0))
      (auth-policy-version     . ,(atomic-box-ref (.@ lc auth-policy-version-box)))
      (auth-policy-reloads     . ,(atomic-box-ref (.@ lc auth-policy-reloads-box)))
      (auth-policy-sighups     . ,(atomic-box-ref (.@ lc auth-policy-sighup-box)))
      (auth-policy-rejects     . ,(atomic-box-ref (.@ lc auth-policy-rejects-box)))
      (auth-401-rejects        . ,(atomic-box-ref (.@ lc auth-401-box)))
      (auth-403-rejects        . ,(atomic-box-ref (.@ lc auth-403-box)))
      (rate-limit-429-rejects  . ,(atomic-box-ref (.@ lc rate-429-box)))
      (audit-log-enabled       . ,(if (atomic-box-ref (.@ lc audit-log-path-box)) 1 0))
      (audit-max-bytes         . ,(atomic-box-ref (.@ lc audit-max-bytes-box)))
      (audit-rotations-total   . ,(atomic-box-ref (.@ lc audit-rotations-box)))
      (audit-chain-seq         . ,(atomic-box-ref (.@ lc audit-seq-box)))
      (audit-tamper-detected   . ,(atomic-box-ref (.@ lc audit-tamper-box)))
      (audit-events-total      . ,(atomic-box-ref (.@ lc audit-events-box)))
      (audit-errors-total      . ,(atomic-box-ref (.@ lc audit-errors-box)))
      (server-sleeping         . ,(if (fx> sword 0) 1 0))
      (sleep-level             . ,sword)
      (sleep-503-rejects       . ,(atomic-fxbox-ref (.@ lc sleep-503-atomic) 'acquire))
      (responses-stored        . ,(hash-length (atomic-box-ref (.@ lc responses-store-box))))
      (responses-cache-hits    . ,(atomic-fxbox-ref (.@ lc responses-hits-atomic) 'acquire))
      (responses-cache-misses  . ,(atomic-fxbox-ref (.@ lc responses-misses-atomic) 'acquire))
      (responses-cross-model   . ,(atomic-fxbox-ref (.@ lc responses-cross-model-atomic) 'acquire))
      (tenant-concurrency-503  . ,(atomic-fxbox-ref (.@ lc tenant-inflight-503-atomic) 'acquire))
      (responses-sse-streams   . ,(atomic-box-ref (.@ lc responses-sse-count-box)))
      (affinity-probes-total   . ,(atomic-box-ref (.@ lc affinity-probes-box)))
      (state-handoff-exports   . ,(atomic-fxbox-ref (.@ lc state-exports-atomic) 'acquire))
      (state-handoff-imports   . ,(atomic-fxbox-ref (.@ lc state-imports-atomic) 'acquire))
      (state-tamper-409        . ,(atomic-fxbox-ref (.@ lc state-tamper-409-atomic) 'acquire)))))

(def (packstore-daemon-lifecycle-contract-admitted?
      native-only planes-disjoint lock-acq second-rej lock-reacq crashes deadlocks
      p-ckpts p-rots inflight-dr inflight-rem drain-503 final-exit-ok
      post-reh post-rec post-rsys disk-gguf native-json cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint lock-acq second-rej lock-reacq crashes deadlocks
                      p-ckpts p-rots inflight-dr inflight-rem drain-503 final-exit-ok
                      post-reh post-rec post-rsys disk-gguf native-json cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-packstore-daemon-lifecycle-admitted v) 1)))
