;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Module-owned CLI Launcher for the JSON-Proto-Driven Multi-Node EMMU Cluster
;;; Router / Kubernetes GIE EPP Coordinator
;;; (`server/http-plane/features/cluster-gateway/idwr-cluster-router.ss`, `REQ-IDWR-95`).
;;;
;;; Usage:
;;;   gxi server/http-plane/features/cluster-gateway/idwr-cluster-router.ss \
;;;     --host 127.0.0.1 --port 19590 \
;;;     --backends http://127.0.0.1:19591,http://127.0.0.1:19592 \
;;;     [--router-policy-file /path/to/policy.json] \
;;;     [--admin-token SECRET] \
;;;     [--state-file /path/to/cluster-state.json]

(export main)

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-exit!)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-predicate!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln host-console-flush-stdout!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))

(def (%split-csv s)
  (let ((n (string-length s)))
    (let lp ((i 0) (start 0) (out '()))
      (cond
       ((= i n)
        (let ((tail (substring s start n)))
          (reverse (if (> (string-length tail) 0) (cons tail out) out))))
       ((char=? (string-ref s i) #\,)
        (let ((seg (substring s start i)))
          (lp (+ i 1) (+ i 1) (if (> (string-length seg) 0) (cons seg out) out))))
       (else (lp (+ i 1) start out))))))

(def (%parse-cli-args args)
  (let lp ((xs args)
           (host (host-default-loopback-address))
           (port 19590)
           (backends '())
           (policy-file #f)
           (admin-token #f)
           (state-file #f))
    (cond
     ((null? xs)
      `((host . ,host) (port . ,port) (backends . ,backends)
        (policy-file . ,policy-file) (admin-token . ,admin-token) (state-file . ,state-file)))
     ((and (string=? (car xs) "--host") (pair? (cdr xs)))
      (lp (cddr xs) (cadr xs) port backends policy-file admin-token state-file))
     ((and (string=? (car xs) "--port") (pair? (cdr xs)))
      (lp (cddr xs) host (or (string->number (cadr xs)) port) backends policy-file admin-token state-file))
     ((and (string=? (car xs) "--backends") (pair? (cdr xs)))
      (lp (cddr xs) host port (append backends (%split-csv (cadr xs))) policy-file admin-token state-file))
     ((and (string=? (car xs) "--router-policy-file") (pair? (cdr xs)))
      (lp (cddr xs) host port backends (cadr xs) admin-token state-file))
     ((and (string=? (car xs) "--admin-token") (pair? (cdr xs)))
      (lp (cddr xs) host port backends policy-file (cadr xs) state-file))
     ((and (string=? (car xs) "--state-file") (pair? (cdr xs)))
      (lp (cddr xs) host port backends policy-file admin-token (cadr xs)))
     (else (lp (cdr xs) host port backends policy-file admin-token state-file)))))

(def (main . args)
  (let* ((cfg         (%parse-cli-args args))
         (host        (cdr (assoc 'host cfg)))
         (port        (cdr (assoc 'port cfg)))
         (backends    (cdr (assoc 'backends cfg)))
         (policy-file (cdr (assoc 'policy-file cfg)))
         (admin-token (cdr (assoc 'admin-token cfg)))
         (state-file  (cdr (assoc 'state-file cfg))))
    (when (null? backends)
      (host-console-displayln "ERROR: --backends URL1,URL2 is required")
      (host-process-exit! 2))
    (c-kont-idwr-signal-install-stop-handlers)
    (let ((router (make-cluster-router-epp
                    host:        host
                    port:        port
                    backends:    backends
                    policy-file: policy-file
                    admin-token: admin-token
                    state-file:  state-file)))
      (cluster-router-start! router)
      (host-console-displayln (http-json-encode
                   (list->hash-table
                     `(("event"        . "cluster_router_ready")
                       ("role"         . "cluster-router-epp")
                       ("cache_engine" . "emmu-cache")
                       ("host"         . ,host)
                       ("port"         . ,port)
                       ("backends"     . ,backends)))))
      (host-console-flush-stdout!)
      (event-latch-wait-predicate!
        (create-event-latch 'idwr-cluster-router-stop)
        (lambda () (not (= (c-kont-idwr-signal-stop-requested) 0)))
        #f
        0.05)
      (cluster-router-stop! router)
      (let ((st (cluster-router-stats-alist router)))
        (host-console-displayln (http-json-encode
                     (list->hash-table
                       `(("event"           . "cluster_router_stopped")
                         ("requests"        . ,(cdr (assoc 'requests st)))
                         ("affinity_hits"   . ,(cdr (assoc 'affinity-hits st)))
                         ("spectral_routes" . ,(cdr (assoc 'spectral-routes st)))
                         ("sse_streams"     . ,(cdr (assoc 'sse-streams st)))
                         ("failovers"       . ,(cdr (assoc 'failovers st)))))))
        (host-console-flush-stdout!)
        (host-process-exit! 0)))))
