;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Multi-Tenant Concurrent `POST /v1/chat/completions` x
;;; Bounded-Cluster Paged Spectral Bank (`K_max = 2`) x Strict Weaver Tenant
;;; Isolation Orchestrator (`server/http-plane/features/cluster-gateway/multitenant-paged-stress.ss`,
;;; `REQ-IDWR-82`, 233-Mutant Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`).

(export MeshMultitenantPagedStress.
        multitenant-http-post-json!
        multitenant-http-get!
        multitenant-extract-meta-hash
        run-multitenant-paged-stress!
        multitenant-paged-stress-contract-admitted?)

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-port-close!))

(.def (MeshMultitenantPagedStress. self)
  cache-engine: 'emmu-cache
  role:         'multitenant-concurrent-paged-bank-stress)

(def (%read-all-str p)
  (let ((out (open-output-string)))
    (let lp ()
      (let ((c (read-char p)))
        (unless (eof-object? c)
          (write-char c out)
          (lp))))
    (get-output-string out)))

(def (%parse-http-status raw)
  (cond ((http-str-find-sub raw "HTTP/1.1 200" 0) 200)
        ((http-str-find-sub raw "HTTP/1.1 403" 0) 403)
        ((http-str-find-sub raw "HTTP/1.1 400" 0) 400)
        ((http-str-find-sub raw "HTTP/1.1 404" 0) 404)
        ((http-str-find-sub raw "HTTP/1.1 409" 0) 409)
        ((http-str-find-sub raw "HTTP/1.1 503" 0) 503)
        (else 0)))

(def (%http-body raw)
  (let ((i (http-str-find-sub raw "\r\n\r\n" 0)))
    (if i (substring raw (+ i 4) (string-length raw)) raw)))

(def (multitenant-http-get! port path)
  (let ((c (host-transport-open-tcp-client (list server-address: (host-default-loopback-address) port-number: port char-encoding: 'UTF-8))))
    (display (string-append "GET " path " HTTP/1.1\r\nHost: " (host-default-loopback-address) "\r\nConnection: close\r\n\r\n") c)
    (force-output c)
    (let ((raw (%read-all-str c)))
      (host-port-close! c)
      (values (%parse-http-status raw) raw))))

(def (multitenant-http-post-json! port path payload-ht)
  (let* ((body (http-json-encode payload-ht))
         (blen (u8vector-length (string->bytes body)))
         (c    (host-transport-open-tcp-client (list server-address: (host-default-loopback-address) port-number: port char-encoding: 'UTF-8))))
    (display (string-append
               "POST " path " HTTP/1.1\r\nHost: " (host-default-loopback-address) "\r\nContent-Type: application/json\r\nContent-Length: "
               (number->string blen) "\r\nConnection: close\r\n\r\n" body)
             c)
    (force-output c)
    (let ((raw (%read-all-str c)))
      (host-port-close! c)
      (values (%parse-http-status raw) raw))))

(def (multitenant-extract-meta-hash raw stream?)
  (let* ((bdy (%http-body raw))
         (obj (if stream?
                (let ((p (http-str-find-sub bdy "x_idwr_8d_meta" 0)))
                  (if p
                    (let* ((ls (let lp ((i p))
                                 (if (or (<= i 0) (char=? (string-ref bdy (- i 1)) #\newline))
                                   i (lp (- i 1)))))
                           (le (or (http-str-find-sub bdy "\n" p) (string-length bdy)))
                           (js (if (and (>= (- le ls) 6)
                                        (let cmp ((k 0)) (or (fx>= k 6) (and (char=? (string-ref bdy (fx+ ls k)) (string-ref "data: " k)) (cmp (fx+ k 1))))))
                                 (+ ls 6) ls)))
                      (http-json-parse (substring bdy js le)))
                    (make-hash-table)))
                (http-json-parse bdy))))
    (or (hash-get obj "x_idwr_8d_meta") (make-hash-table))))

(def (%chat-payload model sess dom prompt stream? k-cap)
  (list->hash-table
    `(("model"         . ,model)
      ("session_id"    . ,sess)
      ("tenant_domain" . ,dom)
      ("paged_bank"    . #t)
      ("k_max"         . ,k-cap)
      ("stream"        . ,stream?)
      ("max_tokens"    . 4)
      ("messages"      . ,(list (list->hash-table `(("role" . "user") ("content" . ,prompt))))))))

(def (%run-gemma-paged-worker! port sess dom domains)
  (let ((ok200 0) (peak-act 0) (recalled 0) (rsys 0) (rood 0) (rpath "") (err #f))
    (with-exception-catcher
      (lambda (e) (set! err e))
      (lambda ()
        ;; Turns 1..4: 4 distinct orthogonal domains (>48 unique subwords -> K_max=2 eviction!)
        (for-each
          (lambda (prm)
            (let-values (((st raw) (multitenant-http-post-json!
                                     port "/v1/chat/completions"
                                     (%chat-payload "gemma-4-26b-a4b" sess dom prm #f 2))))
              (when (= st 200)
                (set! ok200 (+ ok200 1))
                (let* ((m   (multitenant-extract-meta-hash raw #f))
                       (act (or (hash-get m "paged_active_clusters") 0)))
                  (when (> act peak-act) (set! peak-act act))))))
          domains)
        ;; Turn 5 (SSE stream): revisit Domain 1 -> 0-syscall Ghost-Resonance PackStore Recall!
        (let-values (((st raw) (multitenant-http-post-json!
                                 port "/v1/chat/completions"
                                 (%chat-payload "gemma-4-26b-a4b" sess dom (car domains) #t 2))))
          (when (= st 200)
            (set! ok200 (+ ok200 1))
            (let* ((m   (multitenant-extract-meta-hash raw #t))
                   (act (or (hash-get m "paged_active_clusters") 0)))
              (when (> act peak-act) (set! peak-act act))
              (set! recalled (or (hash-get m "paged_recalled") 0))
              (set! rsys     (or (hash-get m "paged_recall_syscalls") 99))
              (set! rood     (or (hash-get m "ood_flagged") 99))
              (set! rpath    (or (hash-get m "path") "")))))))
    `((ok200 . ,ok200) (peak-act . ,peak-act) (recalled . ,recalled)
      (rsys . ,rsys) (rood . ,rood) (rpath . ,rpath) (err . ,err))))

(def (%run-qwen-worker! port sess dom prompts)
  (let ((ok200 0) (peak-act 0) (err #f))
    (with-exception-catcher
      (lambda (e) (set! err e))
      (lambda ()
        (let lp ((ps prompts) (idx 0))
          (when (pair? ps)
            (let ((stream? (= (modulo idx 2) 1)))
              (let-values (((st raw) (multitenant-http-post-json!
                                       port "/v1/chat/completions"
                                       (%chat-payload "qwen4-35b-a3b" sess dom (car ps) stream? 2))))
                (when (= st 200)
                  (set! ok200 (+ ok200 1))
                  (let* ((m   (multitenant-extract-meta-hash raw stream?))
                         (act (or (hash-get m "paged_active_clusters") 0)))
                    (when (> act peak-act) (set! peak-act act))))))
            (lp (cdr ps) (+ idx 1))))))
    `((ok200 . ,ok200) (peak-act . ,peak-act) (err . ,err))))

;; Drive 4 concurrent HTTP/1.1 worker threads across 2 distinct tenants (1001 & 2002)
;; and 2 co-resident 42.66 GiB models, then fire 3 adversarial cross-tenant probes!
(def (run-multitenant-paged-stress! port)
  (let* ((dom-a
          (list
            "CBMC Z3 formal verification invariants prove SysML structural safety contracts monotonically."
            "Sourdough artisan brioche croissants caramelize butter sugar vanilla cinnamon cardamom crusts."
            "Alpine glacier granite crevasse crampons moraine summit altimeter expedition bivouac ridge."
            "Violin concerto arpeggio pizzicato cello sonata allegro crescendo symphonic overture cadence."))
         (dom-b
          (list
            "Supernova pulsar magnetar accretion quasar redshift nebula spectroscopy parallax cosmology."
            "Harpsichord baroque fugue counterpoint clavichord temperament tuning timbre resonance acoustics."
            "Abyssal hydrothermal sulfide chemosynthesis vent tubeworm basalt plume geochemistry oceanography."
            "Ultramarine vermilion lapis parchment goldleaf scriptorium vellum calligraphy pigment manuscript."))
         (qwen-a
          (list
            "Deterministic kernel memory residency budgets guarantee bounded physical footprint constraints."
            "Asynchronous wavefront scheduling coordinates zero-copy tensor dispatch without disk stalls."))
         (qwen-b
          (list
            "Cryptographic split merkle identity anchors isolate multi-tenant epistemic memory domains."
            "Orthogonal spectral subspace projections detect distribution drift in microseconds cleanly."))
         ;; Launch 4 concurrent HTTP/1.1 worker threads simultaneously!
         (t1 (host-thread-start! (host-thread-make (lambda () (%run-gemma-paged-worker! port "mt-tenant-a-gemma" 1001 dom-a)))))
         (t2 (host-thread-start! (host-thread-make (lambda () (%run-gemma-paged-worker! port "mt-tenant-b-gemma" 2002 dom-b)))))
         (t3 (host-thread-start! (host-thread-make (lambda () (%run-qwen-worker! port "mt-tenant-a-qwen" 1001 qwen-a)))))
         (t4 (host-thread-start! (host-thread-make (lambda () (%run-qwen-worker! port "mt-tenant-b-qwen" 2002 qwen-b)))))
         (r1 (host-thread-join! t1))
         (r2 (host-thread-join! t2))
         (r3 (host-thread-join! t3))
         (r4 (host-thread-join! t4))
         (deadlocks (+ (if (cdr (assoc 'err r1)) 1 0)
                       (if (cdr (assoc 'err r2)) 1 0)
                       (if (cdr (assoc 'err r3)) 1 0)
                       (if (cdr (assoc 'err r4)) 1 0)))
         ;; Stage 2: 3 Adversarial Cross-Tenant Hijack Probes (SSE chat, sync chat, PackStore recall)
         (p1-st (let-values (((st _r) (multitenant-http-post-json!
                                        port "/v1/chat/completions"
                                        (%chat-payload "gemma-4-26b-a4b" "mt-tenant-a-gemma" 2002 (car dom-a) #t 2))))
                  st))
         (p2-st (let-values (((st _r) (multitenant-http-post-json!
                                        port "/v1/chat/completions"
                                        (%chat-payload "gemma-4-26b-a4b" "mt-tenant-b-gemma" 1001 (car dom-b) #f 2))))
                  st))
         (p3-st (let-values (((st _r) (multitenant-http-post-json!
                                        port "/v1/8d/emmu/recall"
                                        (list->hash-table '(("session_id" . "mt-tenant-a-gemma#pm0")
                                                            ("tenant_domain" . 2002))))))
                  st))
         (r403  (+ (if (= p1-st 403) 1 0)
                   (if (= p2-st 403) 1 0)
                   (if (= p3-st 403) 1 0)))
         (leaks (+ (if (= p1-st 200) 1 0)
                   (if (= p2-st 200) 1 0)
                   (if (= p3-st 200) 1 0))))
    `((concurrent-workers  . 4)
      (concurrent-chat-200 . ,(+ (cdr (assoc 'ok200 r1))
                                 (cdr (assoc 'ok200 r2))
                                 (cdr (assoc 'ok200 r3))
                                 (cdr (assoc 'ok200 r4))))
      (deadlock-count      . ,deadlocks)
      (peak-active-ram     . ,(max (cdr (assoc 'peak-act r1))
                                   (cdr (assoc 'peak-act r2))
                                   (cdr (assoc 'peak-act r3))
                                   (cdr (assoc 'peak-act r4))))
      (tenant-a-recalled   . ,(cdr (assoc 'recalled r1)))
      (tenant-a-rsys       . ,(cdr (assoc 'rsys r1)))
      (tenant-a-rood       . ,(cdr (assoc 'rood r1)))
      (tenant-a-rpath      . ,(cdr (assoc 'rpath r1)))
      (tenant-b-recalled   . ,(cdr (assoc 'recalled r2)))
      (tenant-b-rsys       . ,(cdr (assoc 'rsys r2)))
      (tenant-b-rood       . ,(cdr (assoc 'rood r2)))
      (tenant-b-rpath      . ,(cdr (assoc 'rpath r2)))
      (cross-probes        . 3)
      (cross-403-rejects   . ,r403)
      (cross-leaks         . ,leaks)
      (probe-statuses      . ,(list p1-st p2-st p3-st)))))

;; C11 Formal Contract Admission Wrapper (`REQ-IDWR-82` — 233-Mutant Milestone!)
(def (multitenant-paged-stress-contract-admitted?
      emmu-native planes-disjoint distinct-tenants conc-workers conc-chat-200
      deadlocks cross-probes cross-403 cross-leaks k-max-cap peak-active-ram
      total-clusters cold-parked rev-recalls rev-syscalls rev-ood-after
      disk-reads native-json distinct-models reloads aux-ram
      peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector emmu-native planes-disjoint distinct-tenants conc-workers conc-chat-200
                      deadlocks cross-probes cross-403 cross-leaks k-max-cap peak-active-ram
                      total-clusters cold-parked rev-recalls rev-syscalls rev-ood-after
                      disk-reads native-json distinct-models reloads aux-ram
                      peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-multitenant-concurrent-paged-bank-admitted v) 1)))
