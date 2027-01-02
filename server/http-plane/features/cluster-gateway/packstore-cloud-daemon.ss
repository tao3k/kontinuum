;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Cloud-Native Production Daemon Readiness — OS Signal
;;; Graceful Shutdown (`SIGTERM`/`SIGINT`), Separated Liveness/Readiness Probes
;;; (`GET /healthz` vs `GET /readyz`) & Automatic PackStore Compaction Threshold
;;; (`--auto-compact-retracted-threshold N`) (`server/http-plane/features/cluster-gateway/packstore-cloud-daemon.ss`,
;;; `REQ-IDWR-88`, 251-Mutant / 35th SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).

(export MeshPackstoreCloudDaemon.
        cloud-daemon-install-signal-handlers!
        cloud-daemon-stop-signal
        cloud-daemon-reset-signal!
        cloud-daemon-raise-signal!
        cloud-daemon-wait-until-signal!
        cloud-daemon-healthz-response
        cloud-daemon-readyz-response
        cloud-daemon-retract-lazy!
        cloud-daemon-maybe-auto-compact!
        cloud-daemon-try-http-route!
        packstore-cloud-daemon-contract-admitted?
        packstore-cloud-daemon-fault-count reset-packstore-cloud-daemon-fault-count!)

(import (only-in :clan/poo/object .def .o .@ .slot?)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-predicate!)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(def *packstore-cloud-daemon-fault-count* (make-atomic-fxbox 0))
(def (packstore-cloud-daemon-fault-count) (atomic-fxbox-ref *packstore-cloud-daemon-fault-count* (memory-order acquire)))
(def (reset-packstore-cloud-daemon-fault-count!) (atomic-fxbox-set! *packstore-cloud-daemon-fault-count* 0 (memory-order release)) (void))
(def (%packstore-cloud-daemon-record-fault-false! _e) (atomic-fxbox-fetch-add! *packstore-cloud-daemon-fault-count* 1 (memory-order relaxed)) #f)

(.def (MeshPackstoreCloudDaemon. self)
  cache-engine: 'emmu-cache
  role:         'packstore-cloud-daemon-readiness)

(def (cloud-daemon-install-signal-handlers!)
  (= (c-kont-idwr-signal-install-stop-handlers) 1))

(def (cloud-daemon-stop-signal)
  (c-kont-idwr-signal-stop-requested))

(def (cloud-daemon-reset-signal!)
  (c-kont-idwr-signal-reset))

(def (cloud-daemon-raise-signal! sig)
  (= (c-kont-idwr-signal-raise-self sig) 1))

;; Interruptible wait loop: wakes within <= 50ms on OS SIGTERM/SIGINT, dispatches
;; `on-sighup-fn` on SIGHUP hot-reload, or returns on deadline expiry (`max-seconds > 0`).
(def (cloud-daemon-wait-until-signal! gw max-seconds: (p-max 0) on-sighup-fn: (p-sighup #f))
  (let ((latch (create-event-latch 'cloud-daemon-signal))
        (max-s (and (number? p-max) (> p-max 0) (exact->inexact p-max)))
        (res-sig 0))
    (event-latch-wait-predicate!
      latch
      (lambda ()
        (when p-sighup
          (with-exception-catcher %packstore-cloud-daemon-record-fault-false! (lambda () (p-sighup))))
        (let ((sig (c-kont-idwr-signal-stop-requested)))
          (cond
            ((> sig 0) (set! res-sig sig) #t)
            ((not (atomic-box-ref (.@ gw running-box))) (set! res-sig 0) #t)
            (else #f))))
      max-s
      0.05)
    res-sig))

;; Liveness probe (`GET /healthz`): ALWAYS returns `200 OK` while process is
;; alive (even during graceful drain!) so orchestrators never SIGKILL mid-drain.
(def (cloud-daemon-healthz-response gw)
  (let* ((lc   (.@ gw lifecycle))
         (dr?  (gateway-lifecycle-draining? lc))
         (lck  (if (>= (atomic-box-ref (.@ lc lock-fd-box)) 0) 1 0))
         (inf  (atomic-box-ref (.@ lc inflight-box))))
    (cons "200 OK"
          (list->hash-table
            `(("status"            . "alive")
              ("draining"          . ,dr?)
              ("writer_lock_held"  . ,lck)
              ("inflight_requests" . ,inf)
              ("cache_engine"      . "emmu-cache"))))))

;; Readiness probe (`GET /readyz`): `200 OK` when accepting traffic, immediately
;; `503 Service Unavailable` once graceful drain begins so load balancers stop
;; routing new requests immediately while `/healthz` remains `200 OK`.
(def (cloud-daemon-readyz-response gw telemetry: (t #f))
  (let* ((lc   (.@ gw lifecycle))
         (dr?  (gateway-lifecycle-draining? lc))
         (lck  (if (>= (atomic-box-ref (.@ lc lock-fd-box)) 0) 1 0))
         (inf  (atomic-box-ref (.@ lc inflight-box)))
         (p-n  (and (list? t) (assoc 'co-resident-models t)))
         (p-gb (and (list? t) (assoc 'co-resident-gb t)))
         (p-ms (and (list? t) (assoc 'configured-models t)))
         (n-md (cond
                 (p-n (cdr p-n))
                 ((and (.slot? gw 'model-slots) (list? (.@ gw model-slots)))
                  (length (.@ gw model-slots)))
                 (else 0)))
         (gb   (if p-gb (cdr p-gb) 0.0))
         (mdls (if p-ms (cdr p-ms) '())))
    (if dr?
      (cons "503 Service Unavailable"
            (list->hash-table
              `(("ready"             . #f)
                ("draining"          . #t)
                ("error"             . "gateway_draining")
                ("inflight_requests" . ,inf)
                ("cache_engine"      . "emmu-cache"))))
      (cons "200 OK"
            (list->hash-table
              `(("ready"              . #t)
                ("draining"           . #f)
                ("co_resident_models" . ,n-md)
                ("co_resident_gb"     . ,gb)
                ("models"             . ,mdls)
                ("writer_lock_held"   . ,lck)
                ("cache_engine"       . "emmu-cache")))))))

(def (%purge-cluster-from-paged-bank! pb csid)
  (let ((sbks (with-completion-fifo-gate (.@ pb bank-gate)
                (let ((acc '()))
                  (table-for-each (lambda (_k sbk) (set! acc (cons sbk acc))) (.@ pb sessions))
                  acc))))
    (for-each
      (lambda (sbk)
        (let ((keep (lambda (lst)
                      (let lp ((xs lst) (acc '()))
                        (if (null? xs)
                          (reverse acc)
                          (lp (cdr xs)
                              (if (string=? (.@ (car xs) csid) csid)
                                acc
                                (cons (car xs) acc))))))))
          (atomic-box-update! (.@ sbk hot-box) (lambda (cur) (keep cur)))
          (atomic-box-update! (.@ sbk cold-box) (lambda (cur) (keep cur)))))
      sbks)))

;; Lazy DRed retraction (without immediate compaction) so tombstones accumulate
;; until `--auto-compact-retracted-threshold N` triggers automatic compaction.
;; Caller must hold `(.@ gw gpu-mutex)`.
(def (cloud-daemon-retract-lazy! gw retract-sid tenant-domain)
  (let ((res (emmu-cache-retract-session-only! (.@ gw emmu-cache) retract-sid tenant-domain)))
    (when (cdr (assoc 'ok res))
      (%purge-cluster-from-paged-bank! (.@ gw paged-bank) retract-sid))
    res))

;; Inspect live PackStore `retracted-entries`; when `threshold > 0` and
;; `retracted >= threshold`, run crash-atomic generational compaction.
;; Caller must hold `(.@ gw gpu-mutex)`.
(def (cloud-daemon-maybe-auto-compact! gw threshold)
  (let* ((ec    (.@ gw emmu-cache))
         (lc    (.@ gw lifecycle))
         (ps0   (emmu-cache-pack-stats-alist ec))
         (ret0  (cdr (assoc 'retracted-entries ps0)))
         (gen0  (cdr (assoc 'generation ps0))))
    (if (and (number? threshold) (> threshold 0) (>= ret0 threshold))
      (let ((cr (emmu-cache-compact-pack-now! ec)))
        (if (cdr (assoc 'ok cr))
          (begin
            (atomic-box-update! (.@ lc auto-compactions-box) (lambda (cur) (+ cur 1)))
            `((ok               . #t)
              (compacted        . #t)
              (threshold        . ,threshold)
              (retracted-before . ,ret0)
              (retracted-after  . ,(cdr (assoc 'retracted-entries cr)))
              (generation       . ,(cdr (assoc 'generation cr)))
              (live-entries     . ,(cdr (assoc 'live-entries cr)))
              (auto-compactions . ,(atomic-box-ref (.@ lc auto-compactions-box)))))
          `((ok               . #f)
            (compacted        . #f)
            (error            . "auto_compact_failed")
            (retracted-before . ,ret0)
            (generation       . ,gen0)
            (auto-compactions . ,(atomic-box-ref (.@ lc auto-compactions-box))))))
      `((ok               . #t)
        (compacted        . #f)
        (threshold        . ,threshold)
        (retracted-before . ,ret0)
        (retracted-after  . ,ret0)
        (generation       . ,gen0)
        (live-entries     . ,(cdr (assoc 'live-entries ps0)))
        (auto-compactions . ,(atomic-box-ref (.@ lc auto-compactions-box)))))))

(def (cloud-daemon-try-http-route! gw rl body)
  (cond
   ((http-rl-match? rl "POST" "/v1/8d/packstore/retract-lazy")
    (let* ((obj (http-json-parse body))
           (sid (http-json-extract-str obj "retract_session_id" ""))
           (dom (http-json-extract-valid-tenant obj)))
      (if (not dom)
        (cons "403 Forbidden"
              (list->hash-table '(("ok" . #f) ("error" . "invalid_or_missing_tenant_domain"))))
        (let* ((res (mesh-with-owned-lock (.@ gw gpu-mutex)
                      (lambda () (cloud-daemon-retract-lazy! gw sid dom))))
               (st  (cdr (assoc 'status res))))
          (if (cdr (assoc 'ok res))
            (cons "200 OK"
                  (list->hash-table
                    `(("ok"                . #t)
                      ("cache_engine"      . "emmu-cache")
                      ("retracted_session" . ,(cdr (assoc 'retracted-session res)))
                      ("generation"        . ,(cdr (assoc 'generation res)))
                      ("live_entries"      . ,(cdr (assoc 'live-entries res)))
                      ("retracted_entries" . ,(cdr (assoc 'retracted-entries res))))))
            (cons (cond ((= st 403) "403 Forbidden")
                        ((= st 404) "404 Not Found")
                        (else "400 Bad Request"))
                  (list->hash-table
                    `(("ok"    . #f)
                      ("error" . ,(cdr (assoc 'error res)))))))))))
   ((http-rl-match? rl "POST" "/v1/8d/packstore/auto-compact")
    (let* ((obj (http-json-parse body))
           (def-t (atomic-box-ref (.@ (.@ gw lifecycle) auto-compact-thresh-box)))
           (th  (http-json-extract-int obj "threshold" (if (> def-t 0) def-t 1)))
           (res (mesh-with-owned-lock (.@ gw gpu-mutex)
                  (lambda () (cloud-daemon-maybe-auto-compact! gw th)))))
      (cons (if (cdr (assoc 'ok res)) "200 OK" "500 Internal Server Error")
            (list->hash-table
              `(("ok"               . ,(cdr (assoc 'ok res)))
                ("cache_engine"     . "emmu-cache")
                ("compacted"        . ,(cdr (assoc 'compacted res)))
                ("threshold"        . ,th)
                ("retracted_before" . ,(cdr (assoc 'retracted-before res)))
                ("retracted_after"  . ,(cdr (assoc 'retracted-after res)))
                ("generation"       . ,(cdr (assoc 'generation res)))
                ("auto_compactions" . ,(cdr (assoc 'auto-compactions res))))))))
   (else #f)))

(def (packstore-cloud-daemon-contract-admitted?
      native-only planes-disjoint sig-installed sigterm-caught
      hz-drain-200 rz-norm-200 rz-drain-503 crashes deadlocks
      auto-compacts ret-after gen-adv inf-dr-sig inf-rem exit-ckpt-sig
      post-reh post-rec post-rsys disk-gguf native-json cli-ok
      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint sig-installed sigterm-caught
                      hz-drain-200 rz-norm-200 rz-drain-503 crashes deadlocks
                      auto-compacts ret-after gen-adv inf-dr-sig inf-rem exit-ckpt-sig
                      post-reh post-rec post-rsys disk-gguf native-json cli-ok
                      distinct-models reloads aux-ram peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-packstore-cloud-daemon-admitted v) 1)))
