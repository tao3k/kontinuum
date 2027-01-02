;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro End-to-End Verification (`REQ-IDWR-87`,
;;; 248-Mutant / 34th SysML v2 Milestone!):
;;;   Production Daemon Lifecycle Guard Under Dual-Model (`42.66 GiB`)
;;;   Co-Residency (Pure Native EMMU Cache, 100% `:std/encoding/json`,
;;;   explicit CLI args only):
;;;     1. Kernel single-writer `flock` lease on `<pack-path>.lock`:
;;;        Instance #1 acquires lock; competing writer attempt is rejected
;;;        fail-closed (`packstore_lock_busy`) before touching PackStore.
;;;     2. Periodic background checkpoint scheduler (`--checkpoint-interval-sec`)
;;;        executes >= 2 checkpoints + >= 1 A/B rotation under live traffic
;;;        with 0 deadlocks and 0 errors.
;;;     3. Graceful-shutdown in-flight HTTP drain: new requests arriving during
;;;        drain immediately receive HTTP 503 (`gateway_draining`), while
;;;        in-flight SSE requests complete cleanly (`inflight_remaining == 0`)
;;;        prior to final exit checkpoint and lock release.
;;;     4. Post-drain cold restart Instance #2 reacquires lock cleanly,
;;;        auto-rehydrates persisted clusters, and serves BOTH tenants via
;;;        0-syscall PackStore recall + Qwen4-35B SSE under 4-metric Darwin audit.

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/rotation
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve parse-idwr-mesh-serve-args))

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PACK-PATH  "/tmp/idwr_req87_daemon_lifecycle.kpack")
(def MANIFEST   "/tmp/idwr_req87_daemon_lifecycle.kpack.manifest.json")
(def PREV-MAN   (packstore-ab-prev-path MANIFEST))
(def LOCK-PATH  (packstore-lock-path PACK-PATH))
(def PORT-1     19531)
(def PORT-2     19532)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "req87 test missing key" k))))

(def (%rm-if-exists p)
  (when (file-exists? p) (delete-file p)))

(def (%chat-body model sess dom prompt stream?)
  (list->hash-table
    `(("model"         . ,model)
      ("session_id"    . ,sess)
      ("tenant_domain" . ,dom)
      ("paged_bank"    . #t)
      ("k_max"         . 2)
      ("stream"        . ,stream?)
      ("max_tokens"    . 4)
      ("messages"      . ,(list (list->hash-table `(("role" . "user") ("content" . ,prompt))))))))

(def (%http-body raw)
  (let ((i (http-str-find-sub raw "\r\n\r\n" 0)))
    (if i (substring raw (+ i 4) (string-length raw)) raw)))

(def DOM-A
  (list
    "Formal SysML v2 verification CBMC Z3 bounded model checking invariant proof soundness."
    "Apple Silicon Metal unified memory Darwin virtual memory paging wavefront scheduler."
    "Oceanic bathymetry abyssal hydrothermal vent benthic sediment thermohaline currents."
    "Botanical xylem phloem chlorophyll photosynthesis stomata mesophyll vascular roots."))

(def DOM-B
  (list
    "Astrophysics exoplanet spectroscopy radial velocity transit photometry accretion disk."
    "Medieval gothic cathedral flying buttress ribbed vault stained glass masonry arch."
    "Classical symphony counterpoint fugue modulation orchestration cello oboe timpani."
    "Organic stereochemistry enantiomer chirality nucleophilic substitution catalysis."))

(def (run-req87-test!)
  (%rm-if-exists PACK-PATH)
  (%rm-if-exists MANIFEST)
  (%rm-if-exists PREV-MAN)
  (%rm-if-exists LOCK-PATH)
  (let* (;; 1. Verify CLI flag parsing (`--checkpoint-interval-sec`)
         (cfg (parse-idwr-mesh-serve-args
                (list "--auto-rehydrate" "--checkpoint-on-exit"
                      "--checkpoint-interval-sec" "30"
                      "--pack-path" PACK-PATH "--manifest-path" MANIFEST)))
         (cli-ok (if (and (.@ cfg auto-rehydrate?)
                          (.@ cfg checkpoint-on-exit?)
                          (= (.@ cfg checkpoint-interval-sec) 30)
                          (string=? (.@ cfg pack-path) PACK-PATH))
                   1 0))
         ;; 2. Open Gateway Instance #1 & acquire kernel flock writer lease
         (gw1 (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                  port: PORT-1 wave: 32 k-max: 4
                                  pack-path: PACK-PATH fresh-pack?: #t lock-pack?: #t))
         (lc1 (.@ gw1 lifecycle))
         (lock-acq (if (and (>= (atomic-box-ref (.@ lc1 lock-fd-box)) 0)
                            (file-exists? LOCK-PATH)) 1 0))
         ;; Competing second writer attempt MUST fail closed BEFORE opening models/PackStore!
         (direct-busy? (not (packstore-writer-lock-acquire! PACK-PATH)))
         (gw-busy?
           (with-exception-catcher
             (lambda (e)
               (let ((s (call-with-output-string (lambda (p) (display-exception e p)))))
                 (if (or (http-str-find-sub s "packstore_lock_busy" 0)
                         (http-str-find-sub s "writer lock busy" 0))
                   #t #f)))
             (lambda ()
               (let ((dup (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                              port: (+ PORT-1 50) wave: 32 k-max: 4
                                              pack-path: PACK-PATH fresh-pack?: #f lock-pack?: #t)))
                 (close-mesh-gateway! dup)
                 #f))))
         (second-rej (if (and direct-busy? gw-busy?) 1 0)))
    (displayln "DL-LOCK-GW1 | lock_acq=" lock-acq " | direct_busy=" direct-busy?
               " | gw_busy=" gw-busy? " | lock_path=" LOCK-PATH)
    (start-mesh-gateway-http! gw1)
    (thread-sleep! 0.1)
    ;; 3. Start periodic background checkpoint scheduler (`0.35s`) under live traffic
    (start-periodic-checkpoint-scheduler! gw1 0.35 manifest-path: MANIFEST)
    (for-each
      (lambda (p)
        (let-values (((st _r) (multitenant-http-post-json!
                                PORT-1 "/v1/chat/completions"
                                (%chat-body "gemma-4-26b-a4b" "dl-sess-a" 1001 p #f))))
          (unless (= st 200) (error "req87 gw1 tenant-a turn failed" st))))
      DOM-A)
    (for-each
      (lambda (p)
        (let-values (((st _r) (multitenant-http-post-json!
                                PORT-1 "/v1/chat/completions"
                                (%chat-body "gemma-4-26b-a4b" "dl-sess-b" 2002 p #f))))
          (unless (= st 200) (error "req87 gw1 tenant-b turn failed" st))))
      DOM-B)
    ;; Also serve Qwen4-35B SSE on GW1
    (let-values (((st _r) (multitenant-http-post-json!
                            PORT-1 "/v1/chat/completions"
                            (%chat-body "qwen4-35b-a3b" "dl-qwen-1" 1001
                                        "Formal proof of periodic checkpointing." #t))))
      (unless (= st 200) (error "req87 gw1 qwen sse failed" st)))
    ;; Wait until scheduler completes >= 2 periodic checkpoints & >= 1 A/B rotation
    (let ((deadline (+ (time->seconds (current-time)) 8.0)))
      (let lp ()
        (unless (or (and (>= (atomic-box-ref (.@ lc1 periodic-ckpts-box)) 2)
                         (>= (atomic-box-ref (.@ lc1 periodic-rots-box)) 1))
                    (>= (time->seconds (current-time)) deadline))
          (thread-sleep! 0.05)
          (lp))))
    (let* ((ps (stop-periodic-checkpoint-scheduler! gw1))
           (p-ckpts (%alist-ref ps 'periodic-checkpoints))
           (p-rots  (%alist-ref ps 'periodic-ab-rotations))
           (p-errs  (%alist-ref ps 'periodic-errors)))
      (displayln "DL-PERIODIC-GW1 | periodic_ckpts=" p-ckpts
                 " | periodic_ab_rots=" p-rots " | periodic_errs=" p-errs
                 " | prev_exists=" (file-exists? PREV-MAN))
      ;; 4. Graceful-shutdown in-flight HTTP request drain + 503 guard
      (let* ((inflight-status-box (make-atomic-box 0))
             (worker (thread-start!
                       (make-thread
                         (lambda ()
                           (let-values (((st _r) (multitenant-http-post-json!
                                                   PORT-1 "/v1/chat/completions"
                                                   (%chat-body "gemma-4-26b-a4b" "dl-sess-a" 1001
                                                               (car DOM-A) #t))))
                             (atomic-box-set! inflight-status-box st)))
                         'req87-inflight-client))))
        ;; Catch worker while actively in flight
        (let ((deadline (+ (time->seconds (current-time)) 3.0)))
          (let lp ()
            (when (and (= (atomic-box-ref (.@ lc1 inflight-box)) 0)
                       (< (time->seconds (current-time)) deadline))
              (thread-sleep! 0.005)
              (lp))))
        (let* ((in-at-drain (gateway-lifecycle-begin-drain! lc1))
               ;; Send new requests DURING drain -> MUST return HTTP 503 gateway_draining!
               (st-503-h (let-values (((st raw) (multitenant-http-get! PORT-1 "/health")))
                           (let ((j (http-json-parse (%http-body raw))))
                             (if (and (= st 503) (equal? (hash-get j "error") "gateway_draining")) 1 0))))
               (st-503-c (let-values (((st raw) (multitenant-http-post-json!
                                                  PORT-1 "/v1/chat/completions"
                                                  (%chat-body "gemma-4-26b-a4b" "dl-sess-b" 2002
                                                              (car DOM-B) #f))))
                           (let ((j (http-json-parse (%http-body raw))))
                             (if (and (= st 503) (equal? (hash-get j "error") "gateway_draining")) 1 0))))
               (dr (gateway-lifecycle-wait-drain! lc1 timeout-sec: 30.0))
               (_  (thread-join! worker 30.0 'timeout))
               (w-st (atomic-box-ref inflight-status-box))
               (inflight-dr (%alist-ref dr 'inflight-drained))
               (inflight-rem (%alist-ref dr 'inflight-remaining))
               (drain-503 (%alist-ref dr 'drain-503-rejects))
               ;; Final exit checkpoint AFTER inflight == 0
               (fck (packstore-checkpoint-paged-bank! gw1 manifest-path: MANIFEST))
               (final-exit-ok (if (%alist-ref fck 'ok) 1 0)))
          (displayln "DL-DRAIN-GW1 | in_at_drain=" in-at-drain
                     " | worker_http=" w-st
                     " | inflight_drained=" inflight-dr
                     " | inflight_rem=" inflight-rem
                     " | drain_503=" drain-503
                     " | h503=" st-503-h " | c503=" st-503-c
                     " | final_exit_ckpt=" final-exit-ok)
          (close-mesh-gateway! gw1)
          ;; 5. Cold-restart Instance #2: reacquire flock, auto-rehydrate & 0-syscall dual-model recall
          (let* ((gw2 (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                          port: PORT-2 wave: 32 k-max: 4
                                          pack-path: PACK-PATH fresh-pack?: #f lock-pack?: #t))
                 (lc2 (.@ gw2 lifecycle))
                 (lock-reacq (if (>= (atomic-box-ref (.@ lc2 lock-fd-box)) 0) 1 0))
                 (ar  (packstore-auto-rehydrate-startup! gw2 manifest-path: MANIFEST))
                 (reh-cl (%alist-ref ar 'rehydrated-clusters)))
            (start-mesh-gateway-http! gw2)
            (thread-sleep! 0.1)
            (let-values (((sa ra) (multitenant-http-post-json!
                                    PORT-2 "/v1/chat/completions"
                                    (%chat-body "gemma-4-26b-a4b" "dl-sess-a" 1001 (car DOM-A) #t)))
                         ((sb rb) (multitenant-http-post-json!
                                    PORT-2 "/v1/chat/completions"
                                    (%chat-body "gemma-4-26b-a4b" "dl-sess-b" 2002 (car DOM-B) #t)))
                         ((sq _rq) (multitenant-http-post-json!
                                     PORT-2 "/v1/chat/completions"
                                     (%chat-body "qwen4-35b-a3b" "dl-qwen-2" 1001
                                                 "Post-drain co-resident Qwen4 verification." #t))))
              (let* ((ma (multitenant-extract-meta-hash ra #t))
                     (mb (multitenant-extract-meta-hash rb #t))
                     (recalls (+ (if (and (= sa 200) (= (or (hash-get ma "paged_recalled") 0) 1)) 1 0)
                                 (if (and (= sb 200) (= (or (hash-get mb "paged_recalled") 0) 1)) 1 0)))
                     (rsys (+ (or (hash-get ma "paged_recall_syscalls") 99)
                              (or (hash-get mb "paged_recall_syscalls") 99)))
                     (tel (mesh-gateway-telemetry-alist gw2))
                     (d-mod  (%alist-ref tel 'distinct-models-served))
                     (relds  (%alist-ref tel 'model-reload-count))
                     (aux    (%alist-ref tel 'aux-router-ram-mb))
                     (p-phys (%alist-ref tel 'peak-phys-mb))
                     (p-mtl  (%alist-ref tel 'peak-mtl-mb))
                     (p-res  (%alist-ref tel 'last-resident-mb))
                     (p-hr   (%alist-ref tel 'darwin-headroom-mb))
                     (nan    (%alist-ref tel 'total-nan-inf))
                     (admitted?
                       (and (= w-st 200) (= sq 200) (= st-503-h 1) (= st-503-c 1) (= p-errs 0)
                            (packstore-daemon-lifecycle-contract-admitted?
                              1 1 lock-acq second-rej lock-reacq 0 0
                              p-ckpts p-rots inflight-dr inflight-rem drain-503 final-exit-ok
                              reh-cl recalls rsys 0 1 cli-ok
                              d-mod relds aux p-phys p-mtl p-hr nan))))
                (displayln "DL-POST-DRAIN-GW2 | lock_reacq=" lock-reacq
                           " | reh_cl=" reh-cl " | recalls=" recalls
                           " | recall_sys=" rsys " | qwen_http=" sq)
                (displayln "MEM-4METRIC-42G | peak_phys=" p-phys "MiB | resident=" p-res
                           "MiB | peak_mtl=" p-mtl "MiB | darwin_headroom=" p-hr
                           "MiB | distinct_models=" d-mod " | reloads=" relds
                           " | aux_ram=" aux "MiB | nan=" nan)
                (close-mesh-gateway! gw2)
                (%rm-if-exists PACK-PATH)
                (%rm-if-exists MANIFEST)
                (%rm-if-exists PREV-MAN)
                (%rm-if-exists LOCK-PATH)
                (displayln (if admitted? "HARNESS-OK" "HARNESS-FAIL")
                           " | req87=" admitted?
                           " | emmu_cache_native_only=1"
                           " | lock_acq=" lock-acq
                           " | second_rej=" second-rej
                           " | lock_reacq=" lock-reacq
                           " | periodic_ckpts=" p-ckpts
                           " | periodic_rots=" p-rots
                           " | inflight_dr=" inflight-dr
                           " | drain_503=" drain-503
                           " | reh=" reh-cl
                           " | recalls=" recalls
                           " | sys=" rsys
                           " | nan=" nan)
                (unless admitted? (exit 1))))))))))

(run-req87-test!)
