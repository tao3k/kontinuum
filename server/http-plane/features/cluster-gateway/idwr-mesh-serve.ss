;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   IdwrMeshServingDaemon
;;;
;;; Module-Owned Kontinuum IDWR Mesh Dual-Model Serving CLI & Daemon
;;; (`server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss`, `REQ-IDWR-78`).
;;;   Managed directly inside `server/http-plane/features/cluster-gateway/` (explicit CLI flags and POO
;;;   prototype defaults, EMMU Cache Tier-3 PackStore lifecycle).
;;;   Usage:
;;;     gxi server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss [--port 19480] [--self-check]
;;;         [--max-seconds 0] [--qwen-gguf PATH] [--gemma-gguf PATH]
;;;         [--qwen-kidx PATH] [--gemma-kidx PATH] [--pack-path PATH]
;;;         [--manifest-path PATH] [--auto-rehydrate] [--checkpoint-on-exit]
;;;         [--checkpoint-interval-sec N] [--auto-compact-retracted-threshold N]
;;;         [--max-clusters-per-tenant N]

(export IdwrMeshServer.
        parse-idwr-mesh-serve-args
        run-idwr-mesh-serve-self-check!
        main)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-exit!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        (only-in :tao3k/kontinuum/std/ops/event-latch-ops
                 create-event-latch
                 event-latch-wait-timeout!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/distributed-cache-affinity
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-type host-storage-directory-files host-storage-file-exists? host-storage-file-info host-storage-path-expand host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln host-console-flush-stdout!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-models-root host-port-close!))

(def (%mesh-gguf-file? name)
  (let ((n (string-length name)))
    (and (fx> n 5)
         (string=? (substring name (fx- n 5) n) ".gguf"))))

(def (%mesh-discover-gguf-in-root root-dir family-substr)
  (and (string? root-dir)
       (host-storage-file-exists? root-dir)
       (eq? (host-file-info-type (host-storage-file-info root-dir)) 'directory)
       (let lp ((entries (host-storage-directory-files root-dir)))
         (if (null? entries)
           #f
           (let* ((name (car entries))
                  (sub  (host-storage-path-expand name root-dir))
                  (hit  (and (str-find-sub (string-downcase name) family-substr)
                             (host-storage-file-exists? sub)
                             (eq? (host-file-info-type (host-storage-file-info sub)) 'directory)
                             (let lp2 ((fs (host-storage-directory-files sub)))
                               (cond
                                ((null? fs) #f)
                                ((%mesh-gguf-file? (car fs)) (host-storage-path-expand (car fs) sub))
                                (else (lp2 (cdr fs))))))))
             (or hit (lp (cdr entries))))))))

(.def (IdwrMeshServer. self)
  engine-id:         'idwr-mesh-serve
  cache-engine:      'emmu-cache
  module-owned:      #t
  default-port:      19480
  default-model-root: (host-models-root)
  role:              'module-owned-co-resident-dual-model-serving-cli-daemon)

(def (%read-all port)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char port)))
        (unless (eof-object? c) (write-char c out) (lp))))
    (get-output-string out)))

(def (%http-probe port method path body)
  (let ((p (host-transport-open-tcp-client (list server-address: (host-default-loopback-address) port-number: port char-encoding: 'UTF-8))))
    (unwind-protect
      (begin
        (display (string-append method " " path " HTTP/1.1\r\n"
                                "Host: " (host-default-loopback-address) "\r\n"
                                (if (> (string-length body) 0)
                                  (string-append "Content-Type: application/json\r\nContent-Length: "
                                                 (number->string (string-length body)) "\r\n")
                                  "")
                                "Connection: close\r\n\r\n"
                                body)
                 p)
        (force-output p)
        (%read-all p))
      (host-port-close! p))))

(def (parse-idwr-mesh-serve-args args)
  (let ((model-root (.@ IdwrMeshServer. default-model-root)))
    (let lp ((xs args)
             (p-port (.@ IdwrMeshServer. default-port))
             (p-q-gguf (or (%mesh-discover-gguf-in-root model-root "qwen") ""))
             (p-q-kidx (runtime-scratch-path "idwr_mesh_primary.kidx"))
             (p-g-gguf (or (%mesh-discover-gguf-in-root model-root "gemma") ""))
             (p-g-kidx (runtime-scratch-path "idwr_mesh_secondary.kidx"))
             (p-pack   (runtime-scratch-path "idwr_mesh_serve_emmu.kpack"))
             (p-manifest #f)
             (p-auto-reh? #f)
             (p-ckpt-exit? #f)
             (p-ckpt-int 0)
             (p-ac-thresh 0)
             (p-max-cl 0)
             (p-policy #f)
             (p-audit #f)
             (p-audit-max 0)
             (p-proto-spec #f)
             (p-node-id #f)
             (p-self-check? #f)
             (p-max-sec 0)
             (p-help? #f))
    (if (null? xs)
      (.o (:: @ IdwrMeshServer.)
          port:                            p-port
          qwen-gguf:                       p-q-gguf
          qwen-kidx:                       p-q-kidx
          gemma-gguf:                      p-g-gguf
          gemma-kidx:                      p-g-kidx
          pack-path:                       p-pack
          manifest-path:                   p-manifest
          auto-rehydrate?:                 p-auto-reh?
          checkpoint-on-exit?:             p-ckpt-exit?
          checkpoint-interval-sec:         p-ckpt-int
          auto-compact-retracted-threshold: p-ac-thresh
          max-clusters-per-tenant:         p-max-cl
          tenant-policy-file:              p-policy
          audit-log-path:                  p-audit
          audit-max-bytes:                 p-audit-max
          protocol-spec-file:              p-proto-spec
          node-id:                         p-node-id
          self-check?:                     p-self-check?
          max-seconds:                     p-max-sec
          help?:                           p-help?)
      (let ((a (car xs)) (rest (cdr xs)))
        (cond
         ((or (string=? a "--help") (string=? a "-h"))
          (lp rest p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec #t))
         ((string=? a "--self-check")
          (lp rest p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id #t p-max-sec p-help?))
         ((string=? a "--auto-rehydrate")
          (lp rest p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest #t p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((string=? a "--checkpoint-on-exit")
          (lp rest p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? #t p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--checkpoint-interval-sec") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? (or (string->number (car rest)) 0) p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--auto-compact-retracted-threshold") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int (or (string->number (car rest)) 0) p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--max-clusters-per-tenant") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh (or (string->number (car rest)) 0) p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--tenant-policy-file") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl (car rest) p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--audit-log-path") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy (car rest) p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--audit-max-bytes") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit (or (string->number (car rest)) 0) p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--protocol-spec-file") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max (car rest) p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--node-id") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec (car rest) p-self-check? p-max-sec p-help?))
         ((and (string=? a "--port") (pair? rest))
          (lp (cdr rest) (or (string->number (car rest)) p-port) p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--max-seconds") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? (or (string->number (car rest)) 0) p-help?))
         ((and (string=? a "--qwen-gguf") (pair? rest))
          (lp (cdr rest) p-port (car rest) p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--qwen-kidx") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf (car rest) p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--gemma-gguf") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx (car rest) p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--gemma-kidx") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf (car rest) p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--pack-path") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx (car rest) p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         ((and (string=? a "--manifest-path") (pair? rest))
          (lp (cdr rest) p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack (car rest) p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))
         (else
          (lp rest p-port p-q-gguf p-q-kidx p-g-gguf p-g-kidx p-pack p-manifest p-auto-reh? p-ckpt-exit? p-ckpt-int p-ac-thresh p-max-cl p-policy p-audit p-audit-max p-proto-spec p-node-id p-self-check? p-max-sec p-help?))))))))

(def (%http-extract-body raw)
  (let ((p (http-str-find-sub raw "\r\n\r\n" 0)))
    (if p (substring raw (+ p 4) (string-length raw)) "")))

(def (run-idwr-mesh-serve-self-check! gw)
  (let* ((port (.@ gw port))
         (req-u (http-json-encode
                  (list->hash-table
                    '(("session_id"    . "serve-self-check")
                      ("tenant_domain" . 1001)
                      ("qwen_prompt"   . "SysML v2 CBMC Z3 formal proof.")
                      ("gemma_prompt"  . "Apple Silicon Metal paging verification.")))))
         (r-h  (%http-probe port "GET" "/health" ""))
         (r-m  (%http-probe port "GET" "/v1/models" ""))
         (r-u  (%http-probe port "POST" "/v1/8d/emmu/universal-transfer" req-u))
         (r-t  (%http-probe port "GET" "/v1/8d/telemetry" ""))
         (j-h  (http-json-parse (%http-extract-body r-h)))
         (j-m  (http-json-parse (%http-extract-body r-m)))
         (j-u  (http-json-parse (%http-extract-body r-u)))
         (j-t  (http-json-parse (%http-extract-body r-t)))
         (h200 (if (and (http-str-find-sub r-h "200 OK" 0)
                        (equal? (hash-get j-h "status") "ok")) 1 0))
         (m200 (if (and (http-str-find-sub r-m "200 OK" 0)
                        (equal? (hash-get j-m "object") "list")) 1 0))
         (u200 (if (and (http-str-find-sub r-u "200 OK" 0)
                        (equal? (hash-get j-u "transfer_valid") 1)) 1 0))
         (t200 (if (and (http-str-find-sub r-t "200 OK" 0)
                        (equal? (hash-get j-t "cache_engine") "emmu-cache")) 1 0))
         (ok   (and (= h200 1) (= m200 1) (= u200 1) (= t200 1))))
    `((ok . ,ok) (health-200 . ,h200) (models-200 . ,m200)
      (transfer-200 . ,u200) (telemetry-200 . ,t200)
      (transfer-json . ,j-u)
      (telemetry-json . ,j-t))))

(def (%maybe-checkpoint-on-exit! gw cfg)
  (when (.@ cfg checkpoint-on-exit?)
    (let ((ck ((.@ (.@ IdwrMeshGatewayFeatures. mesh-serving-sync-governor) with-owned-lock) (.@ gw gpu-mutex)
                (lambda () (packstore-checkpoint-paged-bank! gw manifest-path: (.@ cfg manifest-path))))))
      (host-console-displayln "IDWR-MESH-EXIT-CHECKPOINT | ok=" (cdr (assoc 'ok ck))
                 " | clusters=" (cdr (assoc 'checkpointed-clusters ck))
                 " | rotated_prev=" (cdr (assoc 'rotated-prev ck))
                 " | pack_gen=" (cdr (assoc 'pack-generation ck))))))

(def (%graceful-shutdown! gw cfg)
  (let* ((lc (.@ gw lifecycle))
         (_  (gateway-lifecycle-begin-drain! lc))
         (ps (stop-periodic-checkpoint-scheduler! gw))
         (dr (gateway-lifecycle-wait-drain! lc)))
    (host-console-displayln "IDWR-MESH-GRACEFUL-DRAIN | drained=" (cdr (assoc 'drained dr))
               " | inflight_rem=" (cdr (assoc 'inflight-remaining dr))
               " | drain_503=" (cdr (assoc 'drain-503-rejects dr))
               " | periodic_ckpts=" (cdr (assoc 'periodic-checkpoints ps))
               " | periodic_rots=" (cdr (assoc 'periodic-ab-rotations ps)))
    (%maybe-checkpoint-on-exit! gw cfg)
    (close-mesh-gateway! gw)))

(def (main . args)
  (let ((cfg (parse-idwr-mesh-serve-args args)))
    (if (.@ cfg help?)
      (begin
        (host-console-displayln "Kontinuum IDWR Mesh Module-Owned Server (`server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss`)")
        (host-console-displayln "  --port PORT                  TCP bind port (default 19480)")
        (host-console-displayln "  --self-check                 Boot dual-model daemon, run HTTP self-check, exit 0")
        (host-console-displayln "  --max-seconds N              Auto-stop daemon after N seconds (0 = serve until interrupted)")
        (host-console-displayln "  --qwen-gguf PATH             Primary MoE model GGUF path (default: discovered under " (host-models-root) ")")
        (host-console-displayln "  --gemma-gguf PATH            Secondary MoE model GGUF path (default: discovered under " (host-models-root) ")")
        (host-console-displayln "  --pack-path PATH             EMMU Tier-3 PackStore path")
        (host-console-displayln "  --manifest-path PATH         Durable sealed manifest JSON path (default <pack-path>.manifest.json)")
        (host-console-displayln "  --auto-rehydrate             Reopen existing PackStore & verify/rehydrate sealed manifest on startup")
        (host-console-displayln "  --checkpoint-on-exit                 Park all hot clusters & atomically seal/rotate manifest on clean exit")
        (host-console-displayln "  --checkpoint-interval-sec N          Periodic background checkpoint interval in seconds (0 = disabled)")
        (host-console-displayln "  --auto-compact-retracted-threshold N Auto-compact PackStore once retracted tombstones >= N (0 = disabled)")
        (host-console-displayln "  --max-clusters-per-tenant N          Per-tenant PackStore cluster quota cap returning HTTP 429 (0 = unlimited)")
        (host-console-displayln "  --tenant-policy-file PATH            Multi-tenant Bearer auth & quota JSON policy file (SIGHUP hot-reload)")
        (host-console-displayln "  --audit-log-path PATH                Append-only hash-chained JSONL security & admin audit trail file")
        (host-console-displayln "  --audit-max-bytes N                  Size threshold in bytes for atomic .1 audit log rotation (0 = off)")
        (host-console-displayln "  --protocol-spec-file PATH            External JSON protocol prototype extension file loaded via json-proto")
        (host-console-displayln "  --node-id ID                         Distributed cache-affinity node identifier advertised to routers"))
      (let* ((auto-reh? (.@ cfg auto-rehydrate?))
             (ac-thresh (.@ cfg auto-compact-retracted-threshold))
             (pol-path  (.@ cfg tenant-policy-file))
             (aud-path  (.@ cfg audit-log-path))
             (_         (cloud-daemon-install-signal-handlers!))
             (_2        (tenant-auth-install-sighup-handler!))
             (gw (open-mesh-gateway!
                   (.@ cfg qwen-gguf) (.@ cfg qwen-kidx)
                   (.@ cfg gemma-gguf) (.@ cfg gemma-kidx)
                   port: (.@ cfg port) wave: 32 k-max: 4
                   pack-path: (.@ cfg pack-path)
                   fresh-pack?: (not auto-reh?))))
        (atomic-box-set! (.@ (.@ gw lifecycle) auto-compact-thresh-box) ac-thresh)
        (atomic-box-set! (.@ (.@ gw lifecycle) max-clusters-per-tenant-box) (.@ cfg max-clusters-per-tenant))
        (when (.@ cfg node-id)
          (gateway-set-node-id! gw (.@ cfg node-id)))
        (when (.@ cfg protocol-spec-file)
          (let ((pr ((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) protocol-registry-load-json-file!) (gateway-protocol-registry gw) (.@ cfg protocol-spec-file))))
            (unless (cdr (assoc 'ok pr))
              (host-console-displayln "IDWR-MESH-PROTO-ERROR | path=" (.@ cfg protocol-spec-file) " | error=" (cdr (assoc 'error pr)))
              (close-mesh-gateway! gw)
              (host-process-exit! 1))
            (host-console-displayln "IDWR-MESH-PROTO-LOADED | id=" (cdr (assoc 'protocol-id pr))
                       " | extends=" (cdr (assoc 'extends pr))
                       " | version=" (cdr (assoc 'registry-version pr)))))
        (when aud-path
          (audit-trail-configure! gw aud-path max-bytes: (.@ cfg audit-max-bytes))
          (host-console-displayln "IDWR-MESH-AUDIT-LOG | path=" aud-path " | max_bytes=" (.@ cfg audit-max-bytes)))
        (when pol-path
          (let ((pr (tenant-auth-policy-load-file! gw pol-path source: 'init)))
            (unless (cdr (assoc 'ok pr))
              (host-console-displayln "IDWR-MESH-POLICY-ERROR | path=" pol-path " | error=" (cdr (assoc 'error pr)))
              (close-mesh-gateway! gw)
              (host-process-exit! 1))
            (host-console-displayln "IDWR-MESH-POLICY-LOADED | version=" (cdr (assoc 'policy-version pr))
                       " | tokens=" (cdr (assoc 'token-count pr)))))
        (when auto-reh?
          (let* ((ar (packstore-auto-rehydrate-startup! gw manifest-path: (.@ cfg manifest-path)))
                 (fb (let ((p (assoc 'fallback-used ar))) (if p (cdr p) 0)))
                 (hl (let ((p (assoc 'primary-self-healed ar))) (if p (cdr p) 0))))
            (host-console-displayln "IDWR-MESH-AUTO-REHYDRATE | mode=" (cdr (assoc 'mode ar))
                       " | ok=" (cdr (assoc 'ok ar))
                       " | rehydrated_clusters=" (cdr (assoc 'rehydrated-clusters ar))
                       " | fallback_used=" fb
                       " | primary_self_healed=" hl)))
        (when (> (.@ cfg checkpoint-interval-sec) 0)
          (start-periodic-checkpoint-scheduler!
            gw (.@ cfg checkpoint-interval-sec)
            manifest-path: (.@ cfg manifest-path)
            on-tick-fn: (if (> ac-thresh 0)
                          (lambda (g) (cloud-daemon-maybe-auto-compact! g ac-thresh))
                          #f)))
        (start-mesh-gateway-http! gw)
        (event-latch-wait-timeout! (create-event-latch 'idwr-mesh-serve-ready) 0.1)
        (let* ((tel (mesh-gateway-telemetry-alist gw))
               (p-gb (and (list? tel) (assoc 'co-resident-gb tel)))
               (co-gb (if p-gb (cdr p-gb) 0.0)))
          (host-console-displayln "IDWR-MESH-SERVE-READY | port=" (.@ cfg port)
                     " | cache_engine=emmu-cache | co_resident_gb=" co-gb " | module=server/http-plane/features/cluster-gateway"))
        (host-console-flush-stdout!)
        (cond
         ((.@ cfg self-check?)
          (let ((sc (run-idwr-mesh-serve-self-check! gw)))
            (%graceful-shutdown! gw cfg)
            (let ((ok (cdr (assoc 'ok sc))))
              (host-console-displayln (if ok "SERVE-SELF-CHECK-OK" "SERVE-SELF-CHECK-FAIL")
                         " | h200=" (cdr (assoc 'health-200 sc))
                         " | m200=" (cdr (assoc 'models-200 sc))
                         " | u200=" (cdr (assoc 'transfer-200 sc))
                         " | t200=" (cdr (assoc 'telemetry-200 sc)))
              (unless ok (host-process-exit! 1)))))
         ((> (.@ cfg max-seconds) 0)
          (let ((sig (cloud-daemon-wait-until-signal! gw max-seconds: (.@ cfg max-seconds)
                       on-sighup-fn: (lambda () (tenant-auth-poll-sighup-reload! gw)))))
            (when (> sig 0)
              (host-console-displayln "IDWR-MESH-SIGNAL-SHUTDOWN | signal=" sig))
            (%graceful-shutdown! gw cfg)
            (host-console-displayln "IDWR-MESH-SERVE-STOPPED | max_seconds=" (.@ cfg max-seconds)
                       " | signal=" sig)))
         (else
          (let ((sig (cloud-daemon-wait-until-signal! gw max-seconds: 0
                       on-sighup-fn: (lambda () (tenant-auth-poll-sighup-reload! gw)))))
            (when (> sig 0)
              (host-console-displayln "IDWR-MESH-SIGNAL-SHUTDOWN | signal=" sig))
            (%graceful-shutdown! gw cfg)
            (host-console-displayln "IDWR-MESH-SERVE-STOPPED | signal=" sig))))))))
