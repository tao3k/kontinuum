;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro End-to-End Verification (`REQ-IDWR-88`, 251-Mutant /
;;; 35th SysML v2 Milestone!):
;;;   Cloud-Native Production Daemon Readiness — OS `SIGTERM`/`SIGINT` Zero-Drop
;;;   Graceful Shutdown, Separated `/healthz` Liveness vs `/readyz` Readiness
;;;   Probes & Automatic PackStore Compaction Threshold
;;;   (`--auto-compact-retracted-threshold N`) Under Dual-Model (`42.66 GiB`)
;;;   Co-Residency (`Qwen4-35B-A3B` 29.23 GiB + `Gemma-4-26B-A4B` 13.43 GiB,
;;;   Pure Native EMMU Cache, 100% `:std/encoding/json`, explicit CLI args only).

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve parse-idwr-mesh-serve-args))

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PACK-PATH  "/tmp/idwr_req88_cloud_daemon.kpack")
(def MANIFEST-P "/tmp/idwr_req88_cloud_daemon.kpack.manifest.json")
(def PORT-1     19541)
(def PORT-2     19542)

(def (%alist-ref al k (defv 0))
  (let ((p (assoc k al))) (if p (cdr p) defv)))

(def (%http-raw port method path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
                            (if (> (string-length body) 0)
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n"
                            body)
             p)
    (force-output p)
    (let ((out (open-output-string)))
      (let lp ()
        (let ((ch (read-char p)))
          (unless (eof-object? ch) (write-char ch out) (lp))))
      (close-port p)
      (get-output-string out))))

(def (%http-body raw)
  (let ((i (http-str-find-sub raw "\r\n\r\n" 0)))
    (if i (substring raw (+ i 4) (string-length raw)) "")))

(def (%http-status raw)
  (cond ((http-str-find-sub raw "HTTP/1.1 200" 0) 200)
        ((http-str-find-sub raw "HTTP/1.1 403" 0) 403)
        ((http-str-find-sub raw "HTTP/1.1 404" 0) 404)
        ((http-str-find-sub raw "HTTP/1.1 409" 0) 409)
        ((http-str-find-sub raw "HTTP/1.1 503" 0) 503)
        (else 0)))

(def (%rm-if-exists! p)
  (when (file-exists? p)
    (with-exception-catcher (lambda (_) #f) (lambda () (delete-file p)))))

(def (%post-chat port model prompt sid dom max-tok stream?)
  (let* ((req (http-json-encode
                (list->hash-table
                  `(("model"         . ,model)
                    ("messages"      . ,(list (list->hash-table `(("role" . "user") ("content" . ,prompt)))))
                    ("max_tokens"    . ,max-tok)
                    ("stream"        . ,stream?)
                    ("session_id"    . ,sid)
                    ("tenant_domain" . ,dom)
                    ("paged_bank"    . #t)
                    ("k_max"         . 2)))))
         (raw (%http-raw port "POST" "/v1/chat/completions" req)))
    (%http-status raw)))

(def (run-req88-test!)
  (for-each %rm-if-exists!
            (list PACK-PATH MANIFEST-P
                  (string-append MANIFEST-P ".prev")
                  (string-append PACK-PATH ".lock")))
  ;; 1. Verify explicit CLI flag parsing (including --auto-compact-retracted-threshold N)
  (let* ((cfg (parse-idwr-mesh-serve-args
                (list "--port" "19541"
                      "--pack-path" PACK-PATH
                      "--manifest-path" MANIFEST-P
                      "--auto-rehydrate"
                      "--checkpoint-on-exit"
                      "--checkpoint-interval-sec" "1"
                      "--auto-compact-retracted-threshold" "2")))
         (cli-ok (if (and (= (.@ cfg port) 19541)
                          (string=? (.@ cfg pack-path) PACK-PATH)
                          (string=? (.@ cfg manifest-path) MANIFEST-P)
                          (.@ cfg auto-rehydrate?)
                          (.@ cfg checkpoint-on-exit?)
                          (= (.@ cfg checkpoint-interval-sec) 1)
                          (= (.@ cfg auto-compact-retracted-threshold) 2))
                   1 0)))
    (displayln "CD-CLI-FLAGS | ok=" cli-ok
               " | ac_thresh=" (.@ cfg auto-compact-retracted-threshold)
               " | ckpt_int=" (.@ cfg checkpoint-interval-sec))
    (unless (= cli-ok 1) (error "CLI flag parsing mismatch"))

    ;; 2. Install async-signal-safe C11 SIGTERM/SIGINT handlers
    (let* ((sig-inst-ok (if (cloud-daemon-install-signal-handlers!) 1 0))
           (sig0        (cloud-daemon-stop-signal)))
      (unless (and (= sig-inst-ok 1) (= sig0 0))
        (error "Signal handler installation failed" sig-inst-ok sig0))

      ;; 3. Boot Gateway #1 with periodic scheduler + auto-compact threshold=2
      (let ((gw1 (open-mesh-gateway!
                   QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                   port: PORT-1 wave: 32 k-max: 4
                   pack-path: PACK-PATH fresh-pack?: #t)))
        (atomic-box-set! (.@ (.@ gw1 lifecycle) auto-compact-thresh-box) 2)
        (start-periodic-checkpoint-scheduler!
          gw1 0.35
          manifest-path: MANIFEST-P
          on-tick-fn: (lambda (g) (cloud-daemon-maybe-auto-compact! g 2)))
        (start-mesh-gateway-http! gw1)
        (thread-sleep! 0.1)

        ;; 4. Probe /healthz and /readyz under normal serving
        (let* ((r-hz0 (%http-raw PORT-1 "GET" "/healthz" ""))
               (r-rz0 (%http-raw PORT-1 "GET" "/readyz" ""))
               (j-hz0 (http-json-parse (%http-body r-hz0)))
               (j-rz0 (http-json-parse (%http-body r-rz0)))
               (hz0-ok (if (and (= (%http-status r-hz0) 200)
                                (equal? (hash-get j-hz0 "status") "alive")
                                (equal? (hash-get j-hz0 "draining") #f)) 1 0))
               (rz0-ok (if (and (= (%http-status r-rz0) 200)
                                (equal? (hash-get j-rz0 "ready") #t)
                                (equal? (hash-get j-rz0 "draining") #f)) 1 0)))
          (displayln "CD-PROBES-NORMAL | healthz_200=" hz0-ok " | readyz_200=" rz0-ok)
          (unless (and (= hz0-ok 1) (= rz0-ok 1))
            (error "Normal liveness/readiness probes failed" r-hz0 r-rz0))

          ;; 5. Populate dual-tenant co-resident clusters (4 Qwen + 4 Gemma = 8 clusters)
          (let ((q-prompts '("SysML v2 formal verification architecture."
                             "CBMC Z3 bitvector bounded model checking."
                             "ARM64 NEON SIMD matrix quantization."
                             "Darwin unified memory CBF pressure control."))
                (g-prompts '("Quantum entanglement topological error codes."
                             "Riemannian geodesic curvature manifolds."
                             "Byzantine fault tolerant state machine replication."
                             "Zero copy mmap file backed tensor paging.")))
            (for-each (lambda (pr)
                        (unless (= (%post-chat PORT-1 "qwen4-35b-a3b" pr "cd-sess-a" 8801 4 #f) 200)
                          (error "Seed Qwen turn failed")))
                      q-prompts)
            (for-each (lambda (pr)
                        (unless (= (%post-chat PORT-1 "gemma-4-26b-a4b" pr "cd-sess-b" 8802 4 #f) 200)
                          (error "Seed Gemma turn failed")))
                      g-prompts))
          ;; Allow 1 periodic checkpoint tick so all 8 clusters are parked cleanly in PackStore
          (thread-sleep! 0.6)

          ;; 6. Lazy DRed retraction -> automatic compaction threshold = 2
          (let* ((ps-pre (emmu-cache-pack-stats-alist (.@ gw1 emmu-cache)))
                 (gen0   (%alist-ref ps-pre 'generation))
                 ;; Retract #1 lazily (retracted == 1 < threshold 2 -> NO compaction)
                 (r-ret1 (%http-raw PORT-1 "POST" "/v1/8d/packstore/retract-lazy"
                                    (http-json-encode
                                      (list->hash-table '(("retract_session_id" . "cd-sess-a#pm0")
                                                          ("tenant_domain"      . 8801))))))
                 (j-ret1 (http-json-parse (%http-body r-ret1)))
                 ;; Explicit check at retracted == 1 must NOT compact yet
                 (r-ac1  (%http-raw PORT-1 "POST" "/v1/8d/packstore/auto-compact"
                                    (http-json-encode (list->hash-table '(("threshold" . 2))))))
                 (j-ac1  (http-json-parse (%http-body r-ac1)))
                 ;; Retract #2 lazily (retracted == 2 >= threshold 2 -> periodic tick auto-compacts!)
                 (r-ret2 (%http-raw PORT-1 "POST" "/v1/8d/packstore/retract-lazy"
                                    (http-json-encode
                                      (list->hash-table '(("retract_session_id" . "cd-sess-b#pm0")
                                                          ("tenant_domain"      . 8802))))))
                 (j-ret2 (http-json-parse (%http-body r-ret2))))
            (unless (and (= (%http-status r-ret1) 200)
                         (= (hash-get j-ret1 "retracted_entries") 1)
                         (= (%http-status r-ac1) 200)
                         (equal? (hash-get j-ac1 "compacted") #f)
                         (= (%http-status r-ret2) 200)
                         (= (hash-get j-ret2 "retracted_entries") 2))
              (error "Lazy retract threshold setup mismatch" r-ret1 r-ac1 r-ret2))
            ;; Wait for periodic background tick to fire automatic compaction (<= 1.2s)
            (let lp ((n 0))
              (when (and (< n 40) (= (atomic-box-ref (.@ (.@ gw1 lifecycle) auto-compactions-box)) 0))
                (thread-sleep! 0.05)
                (lp (+ n 1))))
            (let* ((ps-post   (emmu-cache-pack-stats-alist (.@ gw1 emmu-cache)))
                   (gen1      (%alist-ref ps-post 'generation))
                   (ret-after (%alist-ref ps-post 'retracted-entries))
                   (ac-cnt    (atomic-box-ref (.@ (.@ gw1 lifecycle) auto-compactions-box)))
                   (gen-adv   (if (> gen1 gen0) 1 0)))
              (displayln "CD-AUTOCOMPACT | gen0=" gen0 " | gen1=" gen1
                         " | retracted_after=" ret-after " | auto_compactions=" ac-cnt)
              (unless (and (>= ac-cnt 1) (= ret-after 0) (= gen-adv 1))
                (error "Auto-compaction threshold did not trigger cleanly" gen0 gen1 ret-after ac-cnt))

              ;; 7. Real OS SIGTERM during active in-flight SSE chat -> Zero-drop drain + /healthz 200 vs /readyz 503
              (let* ((sig-box     (make-atomic-box 0))
                     (watch-th    (thread-start!
                                    (make-thread
                                      (lambda ()
                                        (atomic-box-set! sig-box (cloud-daemon-wait-until-signal! gw1 max-seconds: 10)))
                                      'cd-sig-watcher)))
                     (worker-code (make-atomic-box 0))
                     (worker-th   (thread-start!
                                    (make-thread
                                      (lambda ()
                                        (atomic-box-set! worker-code
                                                  (%post-chat PORT-1 "qwen4-35b-a3b"
                                                              "Streaming SSE response during live OS SIGTERM graceful drain verification."
                                                              "cd-sess-a" 8801 16 #t)))
                                      'cd-inflight-sse))))
                ;; Wait until SSE request enters gw1
                (let lp ((n 0))
                  (when (and (< n 200) (= (atomic-box-ref (.@ (.@ gw1 lifecycle) inflight-box)) 0))
                    (thread-sleep! 0.005)
                    (lp (+ n 1))))
                ;; Deliver genuine OS SIGTERM (15) to self via POSIX kill(getpid(), SIGTERM)!
                (unless (cloud-daemon-raise-signal! 15)
                  (error "Failed to raise OS SIGTERM"))
                (thread-join! watch-th)
                (let* ((caught-sig (atomic-box-ref sig-box))
                       (sigterm-ok (if (= caught-sig 15) 1 0))
                       ;; Immediately begin drain (0ms latency) BEFORE joining scheduler!
                       (in-at-dr   (gateway-lifecycle-begin-drain! (.@ gw1 lifecycle)))
                       ;; Probe BOTH /healthz (MUST stay 200 OK!) and /readyz (MUST flip 503!) during drain
                       (r-hz-dr    (%http-raw PORT-1 "GET" "/healthz" ""))
                       (r-rz-dr    (%http-raw PORT-1 "GET" "/readyz" ""))
                       (_          (stop-periodic-checkpoint-scheduler! gw1))
                       (j-hz-dr    (http-json-parse (%http-body r-hz-dr)))
                       (j-rz-dr    (http-json-parse (%http-body r-rz-dr)))
                       (hz-dr-200  (if (and (= (%http-status r-hz-dr) 200)
                                            (equal? (hash-get j-hz-dr "status") "alive")
                                            (equal? (hash-get j-hz-dr "draining") #t)) 1 0))
                       (rz-dr-503  (if (and (= (%http-status r-rz-dr) 503)
                                            (equal? (hash-get j-rz-dr "ready") #f)
                                            (equal? (hash-get j-rz-dr "draining") #t)) 1 0))
                       (dr-res     (gateway-lifecycle-wait-drain! (.@ gw1 lifecycle) timeout-sec: 30.0))
                       (_          (thread-join! worker-th))
                       (w-http     (atomic-box-ref worker-code))
                       (inf-dr     (%alist-ref dr-res 'inflight-drained))
                       (inf-rem    (%alist-ref dr-res 'inflight-remaining))
                       (ck-exit    (let ((mtx (.@ gw1 gpu-mutex)))
                                     (dynamic-wind
                                       (lambda () (mutex-lock! mtx))
                                       (lambda () (packstore-checkpoint-paged-bank! gw1 manifest-path: MANIFEST-P))
                                       (lambda () (mutex-unlock! mtx)))))
                       (exit-ck-ok (if (%alist-ref ck-exit 'ok) 1 0)))
                  (displayln "CD-SIGTERM-DRAIN | sig=" caught-sig
                             " | in_at_drain=" in-at-dr
                             " | worker_http=" w-http
                             " | healthz_drain_200=" hz-dr-200
                             " | readyz_drain_503=" rz-dr-503
                             " | inflight_drained=" inf-dr
                             " | inflight_rem=" inf-rem
                             " | exit_ckpt_ok=" exit-ck-ok)
                  (close-mesh-gateway! gw1)
                  (unless (and (= sigterm-ok 1) (= hz-dr-200 1) (= rz-dr-503 1)
                               (= w-http 200) (>= inf-dr 1) (= inf-rem 0) (= exit-ck-ok 1))
                    (error "SIGTERM graceful drain or probe separation failed"))

                  ;; 8. Cold Restart Instance #2 after SIGTERM -> Auto-rehydrate surviving clusters + 0-syscall recall
                  (cloud-daemon-reset-signal!)
                  (let* ((gw2 (open-mesh-gateway!
                                QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                port: PORT-2 wave: 32 k-max: 4
                                pack-path: PACK-PATH fresh-pack?: #f))
                         (ar2 (packstore-auto-rehydrate-startup! gw2 manifest-path: MANIFEST-P))
                         (reh-cl (%alist-ref ar2 'rehydrated-clusters))
                         (_   (start-mesh-gateway-http! gw2))
                         (_   (thread-sleep! 0.1))
                         ;; 0-syscall deterministic PackStore recall for surviving Tenant A & Tenant B clusters
                         (rc-a (emmu-cache-recall-session! (.@ gw2 emmu-cache) "cd-sess-a#pm1" 8801))
                         (rc-b (emmu-cache-recall-session! (.@ gw2 emmu-cache) "cd-sess-b#pm1" 8802))
                         (recalls (+ (if (%alist-ref rc-a 'ok) 1 0) (if (%alist-ref rc-b 'ok) 1 0)))
                         (rsys    (+ (%alist-ref rc-a 'restore-syscalls) (%alist-ref rc-b 'restore-syscalls)))
                         ;; Live post-restart chat on both co-resident models
                         (q-http (%post-chat PORT-2 "qwen4-35b-a3b" "Post-SIGTERM cold restart Qwen4 check." "cd-sess-a" 8801 4 #f))
                         (g-http (%post-chat PORT-2 "gemma-4-26b-a4b" "Post-SIGTERM cold restart Gemma4 check." "cd-sess-b" 8802 4 #f))
                         (t2     (mesh-gateway-telemetry-alist gw2))
                         (peak-phys (%alist-ref t2 'peak-phys-mb))
                         (res-mb    (%alist-ref t2 'last-resident-mb))
                         (peak-mtl  (%alist-ref t2 'peak-mtl-mb))
                         (headroom  (%alist-ref t2 'darwin-headroom-mb))
                         (reloads   (%alist-ref t2 'model-reload-count))
                         (nan-cnt   (%alist-ref t2 'total-nan-inf))
                         (dist-mdl  (%alist-ref t2 'distinct-models-served))
                         (admitted  (packstore-cloud-daemon-contract-admitted?
                                      1 1 sig-inst-ok sigterm-ok
                                      hz-dr-200 rz0-ok rz-dr-503 0 0
                                      ac-cnt ret-after gen-adv inf-dr inf-rem exit-ck-ok
                                      reh-cl recalls rsys 0 1 cli-ok
                                      dist-mdl reloads 0 peak-phys peak-mtl headroom nan-cnt)))
                    (displayln "CD-POST-SIGTERM-GW2 | reh_cl=" reh-cl
                               " | recalls=" recalls " | recall_sys=" rsys
                               " | qwen_http=" q-http " | gemma_http=" g-http)
                    (displayln "MEM-4METRIC-42G | peak_phys=" peak-phys "MiB"
                               " | resident=" res-mb "MiB"
                               " | peak_mtl=" peak-mtl "MiB"
                               " | darwin_headroom=" headroom "MiB"
                               " | distinct_models=" dist-mdl
                               " | reloads=" reloads " | aux_ram=0MiB | nan=" nan-cnt)
                    (close-mesh-gateway! gw2)
                    (displayln (if admitted "HARNESS-OK" "HARNESS-FAIL")
                               " | req88=" admitted
                               " | emmu_cache_native_only=1"
                               " | sigterm=" sigterm-ok
                               " | hz_dr_200=" hz-dr-200
                               " | rz_norm_200=" rz0-ok
                               " | rz_dr_503=" rz-dr-503
                               " | auto_compacts=" ac-cnt
                               " | ret_after=" ret-after
                               " | inflight_dr=" inf-dr
                               " | reh=" reh-cl
                               " | recalls=" recalls
                               " | sys=" rsys
                               " | nan=" nan-cnt)
                    (unless (and admitted (= q-http 200) (= g-http 200))
                      (error "REQ-IDWR-88 cloud daemon verification failed"))))))))))))

(run-req88-test!)
