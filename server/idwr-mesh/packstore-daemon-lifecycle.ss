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

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/packstore-restart-recovery)

(.def (MeshPackstoreDaemonLifecycle. self)
  cache-engine: 'emmu-cache
  role:         'packstore-daemon-lifecycle-guard)

(def (packstore-lock-path pack-path)
  (string-append pack-path ".lock"))

(def (packstore-writer-lock-acquire! pack-path)
  (let* ((lpath (packstore-lock-path pack-path))
         (fd    (c-kont-idwr-pack-lock-try-acquire lpath)))
    (if (>= fd 0) fd #f)))

(def (packstore-writer-lock-release! lc)
  (let ((mtx (.@ lc mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let ((fd (unbox (.@ lc lock-fd-box))))
          (when (and fd (>= fd 0))
            (c-kont-idwr-pack-lock-release fd)
            (set-box! (.@ lc lock-fd-box) -1))))
      (lambda () (mutex-unlock! mtx)))))

(def (make-gateway-lifecycle-state pack-path lock-fd)
  (.o (:: @ MeshPackstoreDaemonLifecycle.)
      lock-path:            (packstore-lock-path pack-path)
      lock-fd-box:          (box (or lock-fd -1))
      mtx:                  (make-mutex 'idwr-daemon-lifecycle)
      draining-box:         (box #f)
      inflight-box:         (box 0)
      drained-total-box:    (box 0)
      drain-503-box:        (box 0)
      periodic-running-box: (box #f)
      periodic-thread-box:  (box #f)
      periodic-ckpts-box:   (box 0)
      periodic-rots-box:    (box 0)
      periodic-errors-box:  (box 0)
      auto-compact-thresh-box:     (box 0)
      auto-compactions-box:        (box 0)
      max-clusters-per-tenant-box: (box 0)
      tenant-quota-rejects-box:    (box 0)
      auth-policy-box:             (box #f)
      auth-policy-path-box:        (box #f)
      auth-policy-version-box:     (box 0)
      auth-policy-reloads-box:     (box 0)
      auth-policy-sighup-box:      (box 0)
      auth-policy-rejects-box:     (box 0)
      auth-401-box:                (box 0)
      auth-403-box:                (box 0)
      rate-buckets-box:            (box (make-hash-table))
      rate-429-box:                (box 0)
      audit-log-path-box:          (box #f)
      audit-max-bytes-box:         (box 0)
      audit-rotations-box:         (box 0)
      audit-seq-box:               (box 0)
      audit-last-hash-box:         (box "0000000000000000000000000000000000000000000000000000000000000000")
      audit-tamper-box:            (box 0)
      audit-events-box:            (box 0)
      audit-errors-box:            (box 0)
      sleeping-box:                (box #f)
      sleep-level-box:             (box 0)
      sleep-503-box:               (box 0)
      responses-store-box:         (box (make-hash-table))
      responses-seq-box:           (box 0)
      responses-hits-box:          (box 0)
      responses-misses-box:        (box 0)
      responses-cross-model-box:   (box 0)
      tenant-inflight-box:         (box (make-hash-table))
      tenant-inflight-503-box:     (box 0)
      protocol-registry-box:       (box #f)
      node-id-box:                 (box #f)
      responses-sse-count-box:     (box 0)
      affinity-probes-box:         (box 0)
      state-handoff-proto-box:     (box #f)
      state-exports-box:           (box 0)
      state-imports-box:           (box 0)
      state-tamper-409-box:        (box 0)))

(def (gateway-lifecycle-draining? lc)
  (unbox (.@ lc draining-box)))

(def (gateway-lifecycle-enter-request! lc)
  (let ((mtx (.@ lc mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (if (unbox (.@ lc draining-box))
          (begin
            (set-box! (.@ lc drain-503-box) (+ (unbox (.@ lc drain-503-box)) 1))
            #f)
          (begin
            (set-box! (.@ lc inflight-box) (+ (unbox (.@ lc inflight-box)) 1))
            #t)))
      (lambda () (mutex-unlock! mtx)))))

(def (gateway-lifecycle-leave-request! lc)
  (let ((mtx (.@ lc mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (let ((cur (unbox (.@ lc inflight-box))))
          (set-box! (.@ lc inflight-box) (max 0 (- cur 1)))
          (when (unbox (.@ lc draining-box))
            (set-box! (.@ lc drained-total-box)
                      (+ (unbox (.@ lc drained-total-box)) 1)))))
      (lambda () (mutex-unlock! mtx)))))

(def (gateway-lifecycle-begin-drain! lc)
  (let ((mtx (.@ lc mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (set-box! (.@ lc draining-box) #t)
        (unbox (.@ lc inflight-box)))
      (lambda () (mutex-unlock! mtx)))))

(def (gateway-lifecycle-wait-drain! lc timeout-sec: (p-timeout 30.0))
  (let ((deadline (+ (time->seconds (current-time)) (max 0.1 p-timeout))))
    (let lp ()
      (let ((rem (unbox (.@ lc inflight-box))))
        (if (or (<= rem 0) (>= (time->seconds (current-time)) deadline))
          `((drained            . ,(= rem 0))
            (inflight-remaining . ,rem)
            (inflight-drained   . ,(unbox (.@ lc drained-total-box)))
            (drain-503-rejects  . ,(unbox (.@ lc drain-503-box))))
          (begin
            (thread-sleep! 0.02)
            (lp)))))))

(def (gateway-lifecycle-begin-drain-and-wait! gw timeout-sec: (p-timeout 30.0))
  (let ((lc (.@ gw lifecycle)))
    (gateway-lifecycle-begin-drain! lc)
    (gateway-lifecycle-wait-drain! lc timeout-sec: p-timeout)))

(def (%sleep-interruptible! running-box total-sec)
  (let ((deadline (+ (time->seconds (current-time)) total-sec)))
    (let lp ()
      (when (and (unbox running-box) (< (time->seconds (current-time)) deadline))
        (let ((rem (- deadline (time->seconds (current-time)))))
          (thread-sleep! (min 0.05 (max 0.005 rem)))
          (lp))))))

(def (start-periodic-checkpoint-scheduler! gw interval-sec
                                           manifest-path: (p-mpath #f)
                                           on-tick-fn: (p-on-tick #f))
  (let ((lc (.@ gw lifecycle)))
    (when (and (number? interval-sec) (> interval-sec 0)
               (not (unbox (.@ lc periodic-running-box))))
      (set-box! (.@ lc periodic-running-box) #t)
      (let ((th (thread-start!
                  (make-thread
                    (lambda ()
                      (let lp ()
                        (%sleep-interruptible! (.@ lc periodic-running-box) interval-sec)
                        (when (and (unbox (.@ lc periodic-running-box))
                                   (not (unbox (.@ lc draining-box))))
                          (with-exception-catcher
                            (lambda (_e)
                              (set-box! (.@ lc periodic-errors-box)
                                        (+ (unbox (.@ lc periodic-errors-box)) 1)))
                            (lambda ()
                              (let* ((mtx (.@ gw gpu-mutex))
                                     (ck  (dynamic-wind
                                            (lambda () (mutex-lock! mtx))
                                            (lambda ()
                                              (when p-on-tick (p-on-tick gw))
                                              (packstore-checkpoint-paged-bank! gw manifest-path: p-mpath))
                                            (lambda () (mutex-unlock! mtx)))))
                                (when (cdr (assoc 'ok ck))
                                  (set-box! (.@ lc periodic-ckpts-box)
                                            (+ (unbox (.@ lc periodic-ckpts-box)) 1))
                                  (when (cdr (assoc 'rotated-prev ck))
                                    (set-box! (.@ lc periodic-rots-box)
                                              (+ (unbox (.@ lc periodic-rots-box)) 1)))))))
                          (lp))))
                    'idwr-periodic-checkpoint))))
        (set-box! (.@ lc periodic-thread-box) th)))
    lc))

(def (stop-periodic-checkpoint-scheduler! gw timeout-sec: (p-timeout 10.0))
  (let* ((lc (.@ gw lifecycle))
         (th (unbox (.@ lc periodic-thread-box))))
    (set-box! (.@ lc periodic-running-box) #f)
    (when th
      (with-exception-catcher
        (lambda (_e) #f)
        (lambda () (thread-join! th p-timeout 'timeout)))
      (set-box! (.@ lc periodic-thread-box) #f))
    `((periodic-checkpoints  . ,(unbox (.@ lc periodic-ckpts-box)))
      (periodic-ab-rotations . ,(unbox (.@ lc periodic-rots-box)))
      (periodic-errors       . ,(unbox (.@ lc periodic-errors-box))))))

(def (gateway-lifecycle-telemetry-alist lc)
  `((writer-lock-held      . ,(if (>= (unbox (.@ lc lock-fd-box)) 0) 1 0))
    (gateway-draining      . ,(if (unbox (.@ lc draining-box)) 1 0))
    (inflight-requests     . ,(unbox (.@ lc inflight-box)))
    (inflight-drained      . ,(unbox (.@ lc drained-total-box)))
    (drain-503-rejects     . ,(unbox (.@ lc drain-503-box)))
    (periodic-checkpoints  . ,(unbox (.@ lc periodic-ckpts-box)))
    (periodic-ab-rotations . ,(unbox (.@ lc periodic-rots-box)))
    (periodic-errors       . ,(unbox (.@ lc periodic-errors-box)))
    (auto-compact-thresh     . ,(unbox (.@ lc auto-compact-thresh-box)))
    (auto-compactions        . ,(unbox (.@ lc auto-compactions-box)))
    (max-clusters-per-tenant . ,(unbox (.@ lc max-clusters-per-tenant-box)))
    (tenant-quota-rejects    . ,(unbox (.@ lc tenant-quota-rejects-box)))
    (auth-policy-active      . ,(if (unbox (.@ lc auth-policy-box)) 1 0))
    (auth-policy-version     . ,(unbox (.@ lc auth-policy-version-box)))
    (auth-policy-reloads     . ,(unbox (.@ lc auth-policy-reloads-box)))
    (auth-policy-sighups     . ,(unbox (.@ lc auth-policy-sighup-box)))
    (auth-policy-rejects     . ,(unbox (.@ lc auth-policy-rejects-box)))
    (auth-401-rejects        . ,(unbox (.@ lc auth-401-box)))
    (auth-403-rejects        . ,(unbox (.@ lc auth-403-box)))
    (rate-limit-429-rejects  . ,(unbox (.@ lc rate-429-box)))
    (audit-log-enabled       . ,(if (unbox (.@ lc audit-log-path-box)) 1 0))
    (audit-max-bytes         . ,(unbox (.@ lc audit-max-bytes-box)))
    (audit-rotations-total   . ,(unbox (.@ lc audit-rotations-box)))
    (audit-chain-seq         . ,(unbox (.@ lc audit-seq-box)))
    (audit-tamper-detected   . ,(unbox (.@ lc audit-tamper-box)))
    (audit-events-total      . ,(unbox (.@ lc audit-events-box)))
    (audit-errors-total      . ,(unbox (.@ lc audit-errors-box)))
    (server-sleeping         . ,(if (unbox (.@ lc sleeping-box)) 1 0))
    (sleep-level             . ,(unbox (.@ lc sleep-level-box)))
    (sleep-503-rejects       . ,(unbox (.@ lc sleep-503-box)))
    (responses-stored        . ,(hash-length (unbox (.@ lc responses-store-box))))
    (responses-cache-hits    . ,(unbox (.@ lc responses-hits-box)))
    (responses-cache-misses  . ,(unbox (.@ lc responses-misses-box)))
    (responses-cross-model   . ,(unbox (.@ lc responses-cross-model-box)))
    (tenant-concurrency-503  . ,(unbox (.@ lc tenant-inflight-503-box)))
    (responses-sse-streams   . ,(unbox (.@ lc responses-sse-count-box)))
    (affinity-probes-total   . ,(unbox (.@ lc affinity-probes-box)))
    (state-handoff-exports   . ,(unbox (.@ lc state-exports-box)))
    (state-handoff-imports   . ,(unbox (.@ lc state-imports-box)))
    (state-tamper-409        . ,(unbox (.@ lc state-tamper-409-box)))))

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
