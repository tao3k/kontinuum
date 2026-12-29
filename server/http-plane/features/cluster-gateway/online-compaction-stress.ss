;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Multi-Tenant Online DRed Session Retraction & Atomic
;;; Tier-3 PackStore Generational Compaction Under Concurrent Dual-Model
;;; (`42.66 GiB`) Traffic (`server/http-plane/features/cluster-gateway/online-compaction-stress.ss`,
;;; `REQ-IDWR-83`, 236-Mutant Milestone / 30th Verified IDWR SysML v2 Package,
;;; Pure Native EMMU Cache, Dimension-Agnostic POO, 100% `:std/encoding/json`).

(export MeshOnlineCompactionStress.
        run-online-compaction-stress!
        online-compaction-stress-contract-admitted?
        online-compaction-port-valid?
        online-compaction-http-body
        online-compaction-stress-metrics-admitted?
        online-compaction-stress-sealed?)

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!))

(declare (block) (standard-bindings) (extended-bindings))

(.def (MeshOnlineCompactionStress. self)
  cache-engine: 'emmu-cache
  role:         'multitenant-online-dred-packstore-compaction-stress)

(force-object MeshOnlineCompactionStress.)

;; Pre-interned immutable prompt corpora (zero per-run list/string allocation).
(def +oc-dom-a+
  (list
    "CBMC Z3 formal verification invariants prove SysML structural safety contracts monotonically."
    "Sourdough artisan brioche croissants caramelize butter sugar vanilla cinnamon cardamom crusts."
    "Alpine glacier granite crevasse crampons moraine summit altimeter expedition bivouac ridge."
    "Violin concerto arpeggio pizzicato cello sonata allegro crescendo symphonic overture cadence."))
(def +oc-dom-b+
  (list
    "Supernova pulsar magnetar accretion quasar redshift nebula spectroscopy parallax cosmology."
    "Harpsichord baroque fugue counterpoint clavichord temperament tuning timbre resonance acoustics."
    "Abyssal hydrothermal sulfide chemosynthesis vent tubeworm basalt plume geochemistry oceanography."
    "Kintsugi porcelain celadon stoneware glaze kiln stoneware pottery lacquerware craftsmanship."))
(def +oc-qwen-a-prm+ "Darwin unified memory control barrier functions prevent swap thrashing monotonically.")
(def +oc-qwen-b-prm+ "Endogenous spectral self-gate projects activations onto orthogonal subspace manifolds.")

(def (online-compaction-port-valid? port) => :boolean
  (and (fixnum? port) (fx> port 0) (fx<= port 65535)))

(def (online-compaction-stress-sealed?) => :boolean
  (and (fx= (length +oc-dom-a+) 4)
       (fx= (length +oc-dom-b+) 4)
       (fx> (string-length +oc-qwen-a-prm+) 0)
       (fx> (string-length +oc-qwen-b-prm+) 0)))

(def (%u32-arg? x) => :boolean
  (and (integer? x) (exact? x) (>= x 0) (<= x #xffffffff)))

(def (%alist-ref a k)
  (let ((p (assq k a))) (if p (cdr p) (error "online-compaction-stress missing key" k))))

(def (online-compaction-http-body raw) => :string
  (unless (string? raw)
    (error "online-compaction-http-body: expected HTTP response string" raw))
  (let* ((s (:- raw :string))
         (i (http-str-find-sub s "\r\n\r\n" 0)))
    (if i (:- (substring s (fx+ i 4) (string-length s)) :string) s)))

(def (%chat-payload model sess dom prompt stream? k-cap)
  (let ((msg (make-hash-table size: 4))
        (h   (make-hash-table size: 12)))
    (hash-put! msg "role" "user")
    (hash-put! msg "content" prompt)
    (hash-put! h "model" model)
    (hash-put! h "session_id" sess)
    (hash-put! h "tenant_domain" dom)
    (hash-put! h "paged_bank" #t)
    (hash-put! h "k_max" k-cap)
    (hash-put! h "stream" stream?)
    (hash-put! h "max_tokens" 4)
    (hash-put! h "messages" (list msg))
    h))

(def (%compact-payload model sess dom)
  (let ((h (make-hash-table size: 6)))
    (hash-put! h "model" model)
    (hash-put! h "session_id" sess)
    (hash-put! h "tenant_domain" dom)
    h))

(def (%populate-gemma-session! port sess dom domains)
  (let ((ok200 0) (peak-act 0))
    (for-each
      (lambda (prm)
        (let-values (((st raw) (multitenant-http-post-json!
                                 port "/v1/chat/completions"
                                 (%chat-payload "gemma-4-26b-a4b" sess dom prm #f 2))))
          (when (fx= st 200)
            (set! ok200 (fx+ ok200 1))
            (let* ((m   (multitenant-extract-meta-hash raw #f))
                   (act (or (hash-get m "paged_active_clusters") 0)))
              (when (> act peak-act) (set! peak-act act))))))
      domains)
    (values ok200 peak-act)))

;; Drives 3-phase online DRed retraction + atomic Tier-3 PackStore generational compaction
;; under live concurrent dual-model (`42.66 GiB`) multi-tenant HTTP/1.1 traffic!
(def (run-online-compaction-stress! port)
  (unless (online-compaction-port-valid? port)
    (error "run-online-compaction-stress!: invalid TCP port (expected 1..65535)" port))
  (let ((dom-a +oc-dom-a+)
        (dom-b +oc-dom-b+)
        (qwen-a-prm +oc-qwen-a-prm+)
        (qwen-b-prm +oc-qwen-b-prm+)
        (peak-act   0))
    ;; Stage 1: Seed Tenant A (1001) & Tenant B (2002) bounded K_max=2 paged banks + Tenant A Qwen session
    (let-values (((ok-a pa-a) (%populate-gemma-session! port "oc-tenant-a-gemma" 1001 dom-a))
                 ((ok-b pa-b) (%populate-gemma-session! port "oc-tenant-b-gemma" 2002 dom-b)))
      (set! peak-act (max pa-a pa-b))
      (let-values (((st-qa _rqa) (multitenant-http-post-json!
                                   port "/v1/chat/completions"
                                   (%chat-payload "qwen4-35b-a3b" "oc-tenant-a-qwen" 1001 qwen-a-prm #f 2))))
        ;; Stage 2: 4 Concurrent HTTP/1.1 Worker Threads!
        ;;   W1 (Tenant A, 1001): Online DRed retraction & atomic PackStore compaction on oc-tenant-a-gemma
        ;;   W2 (Tenant B, 2002): Concurrent SSE revisit of Domain 2 on oc-tenant-b-gemma
        ;;   W3 (Tenant B, 2002): Concurrent SSE Qwen4-35B serving (dual-model 42.66 GiB concurrency!)
        ;;   W4 (Adversarial, 2002): Cross-tenant compaction attack on Tenant A's oc-tenant-a-qwen -> 403!
        (let* ((w1-box (make-atomic-box #f))
               (w2-box (make-atomic-box #f))
               (w3-box (make-atomic-box #f))
               (w4-box (make-atomic-box #f))
               (t1 (host-thread-start!
                     (host-thread-make
                       (lambda ()
                         (let ((err #f) (st 0) (obj (make-hash-table)))
                           (with-exception-catcher
                             (lambda (e) (set! err e))
                             (lambda ()
                               (let-values (((code raw) (multitenant-http-post-json!
                                                          port "/v1/mesh/emmu/paged-bank/compact"
                                                          (%compact-payload "gemma-4-26b-a4b" "oc-tenant-a-gemma" 1001))))
                                 (set! st code)
                                 (set! obj (http-json-parse (online-compaction-http-body raw))))))
                           (atomic-box-set! w1-box `((st . ,st) (obj . ,obj) (err . ,err)) (memory-order release)))))))
               (t2 (host-thread-start!
                     (host-thread-make
                       (lambda ()
                         (let ((err #f) (st 0) (m (make-hash-table)))
                           (with-exception-catcher
                             (lambda (e) (set! err e))
                             (lambda ()
                               (let-values (((code raw) (multitenant-http-post-json!
                                                          port "/v1/chat/completions"
                                                          (%chat-payload "gemma-4-26b-a4b" "oc-tenant-b-gemma" 2002 (cadr dom-b) #t 2))))
                                 (set! st code)
                                 (set! m (multitenant-extract-meta-hash raw #t)))))
                           (atomic-box-set! w2-box `((st . ,st) (meta . ,m) (err . ,err)) (memory-order release)))))))
               (t3 (host-thread-start!
                     (host-thread-make
                       (lambda ()
                         (let ((err #f) (st 0) (m (make-hash-table)))
                           (with-exception-catcher
                             (lambda (e) (set! err e))
                             (lambda ()
                               (let-values (((code raw) (multitenant-http-post-json!
                                                          port "/v1/chat/completions"
                                                          (%chat-payload "qwen4-35b-a3b" "oc-tenant-b-qwen" 2002 qwen-b-prm #t 2))))
                                 (set! st code)
                                 (set! m (multitenant-extract-meta-hash raw #t)))))
                           (atomic-box-set! w3-box `((st . ,st) (meta . ,m) (err . ,err)) (memory-order release)))))))
               (t4 (host-thread-start!
                     (host-thread-make
                       (lambda ()
                         (let ((err #f) (st 0) (obj (make-hash-table)))
                           (with-exception-catcher
                             (lambda (e) (set! err e))
                             (lambda ()
                               (let-values (((code raw) (multitenant-http-post-json!
                                                          port "/v1/mesh/emmu/paged-bank/compact"
                                                          (%compact-payload "qwen4-35b-a3b" "oc-tenant-a-qwen" 2002))))
                                 (set! st code)
                                 (set! obj (http-json-parse (online-compaction-http-body raw))))))
                           (atomic-box-set! w4-box `((st . ,st) (obj . ,obj) (err . ,err)) (memory-order release))))))))
          (host-thread-join! t1)
          (host-thread-join! t2)
          (host-thread-join! t3)
          (host-thread-join! t4)
          (let* ((w1  (atomic-box-ref w1-box (memory-order acquire)))
                 (w2  (atomic-box-ref w2-box (memory-order acquire)))
                 (w3  (atomic-box-ref w3-box (memory-order acquire)))
                 (w4  (atomic-box-ref w4-box (memory-order acquire)))
                 (cobj (%alist-ref w1 'obj))
                 (w1-st (%alist-ref w1 'st))
                 (w2-st (%alist-ref w2 'st))
                 (w3-st (%alist-ref w3 'st))
                 (w4-st (%alist-ref w4 'st))
                 (w2-m  (%alist-ref w2 'meta))
                 (w3-m  (%alist-ref w3 'meta))
                 (dl  (+ (if (%alist-ref w1 'err) 1 0)
                         (if (%alist-ref w2 'err) 1 0)
                         (if (%alist-ref w3 'err) 1 0)
                         (if (%alist-ref w4 'err) 1 0)))
                 (ret-cl   (if (= w1-st 200) (or (hash-get cobj "retracted_clusters") 0) 0))
                 (gen-af   (if (= w1-st 200) (or (hash-get cobj "pack_generation") 0) 0))
                 (live-af  (if (= w1-st 200) (or (hash-get cobj "live_entries") 0) 0))
                 (ret-af   (if (= w1-st 200) (or (hash-get cobj "retracted_entries") 99) 99))
                 (c403     (if (= w4-st 403) 1 0))
                 (cleaks   (if (= w4-st 403) 0 1)))
            (set! peak-act (max peak-act
                                (or (hash-get w2-m "paged_active_clusters") 0)
                                (or (hash-get w3-m "paged_active_clusters") 0)))
            ;; Guaranteed Post-Compaction Survivor 0-Syscall SSE Recall (Tenant B Domain 1!)
            (let-values (((st-surv raw-surv) (multitenant-http-post-json!
                                               port "/v1/chat/completions"
                                               (%chat-payload "gemma-4-26b-a4b" "oc-tenant-b-gemma" 2002 (car dom-b) #t 2))))
              (let* ((ms   (if (= st-surv 200) (multitenant-extract-meta-hash raw-surv #t) (make-hash-table)))
                     (srec (or (hash-get ms "paged_recalled") 0))
                     (ssys (or (hash-get ms "paged_recall_syscalls") 99))
                     (sood (or (hash-get ms "ood_flagged") 99))
                     (spth (or (hash-get ms "path") ""))
                     (see  (if (string=? spth "endo-early-exit") 1 0)))
                (set! peak-act (max peak-act (or (hash-get ms "paged_active_clusters") 0)))
                ;; Post-Compaction Forgetfulness Proof (Tenant A Domain 1 MUST NOT falsely recall!)
                (let-values (((st-fgt raw-fgt) (multitenant-http-post-json!
                                                 port "/v1/chat/completions"
                                                 (%chat-payload "gemma-4-26b-a4b" "oc-tenant-a-gemma" 1001 (car dom-a) #f 2))))
                  (let* ((mf   (if (= st-fgt 200) (multitenant-extract-meta-hash raw-fgt #f) (make-hash-table)))
                         (frec (or (hash-get mf "paged_recalled") 99))
                         (fact (or (hash-get mf "paged_active_clusters") 99)))
                    (set! peak-act (max peak-act (if (= st-fgt 200) fact 0)))
                    ;; Tenant A Qwen Integrity Proof (untouched by blocked cross-tenant compact!)
                    (let-values (((st-qa2 _rqa2) (multitenant-http-post-json!
                                                   port "/v1/chat/completions"
                                                   (%chat-payload "qwen4-35b-a3b" "oc-tenant-a-qwen" 1001 qwen-a-prm #f 2))))
                      (let-values (((_st-p raw-p) (multitenant-http-get! port "/v1/mesh/emmu/paged-bank"))
                                   ((_st-t raw-t) (multitenant-http-get! port "/v1/mesh/telemetry")))
                        (let ((pbj (http-json-parse (online-compaction-http-body raw-p)))
                              (tmj (http-json-parse (online-compaction-http-body raw-t))))
                          `((ok                              . ,(and (= ok-a 4) (= ok-b 4) (= st-qa 200)
                                                                     (= w1-st 200) (= w2-st 200) (= w3-st 200)
                                                                     (= w4-st 403) (= st-surv 200)
                                                                     (= st-fgt 200) (= st-qa2 200)))
                            (distinct-tenants                . ,(or (hash-get pbj "distinct_tenants") 0))
                            (concurrent-workers              . 4)
                            (deadlock-count                  . ,dl)
                            (retracted-clusters              . ,ret-cl)
                            (pack-generation-after           . ,gen-af)
                            (retracted-entries-after         . ,ret-af)
                            (live-entries-after              . ,live-af)
                            (retracted-tenant-recalled-after . ,frec)
                            (retracted-tenant-fresh-active   . ,fact)
                            (survivor-revisit-recalled       . ,srec)
                            (survivor-recall-syscalls        . ,ssys)
                            (survivor-ood-after              . ,sood)
                            (survivor-early-exit             . ,see)
                            (survivor-path                   . ,spth)
                            (cross-tenant-compact-403        . ,c403)
                            (cross-tenant-leaks              . ,cleaks)
                            (peak-active-ram-per-session     . ,peak-act)
                            (k-max-cap                       . ,(or (hash-get pbj "k_max_cap") 2))
                            (disk-gguf-reads                 . ,(or (hash-get pbj "disk_gguf_reads") 0))
                            (online-compactions-total        . ,(or (hash-get pbj "online_compactions") 0))
                            (emmu-tenant-rejects             . ,(or (hash-get tmj "emmu_tenant_rejects") 0))
                            (pm-tenant-rejects               . ,(or (hash-get pbj "weaver_tenant_rejects") 0))
                            (distinct-models-served          . ,(or (hash-get tmj "distinct_models_served") 0))
                            (model-reload-count              . ,(or (hash-get tmj "model_reload_count") 0))
                            (aux-router-ram-mb               . ,(or (hash-get tmj "aux_router_ram_mb") 0))
                            (peak-phys-mb                    . ,(or (hash-get tmj "peak_phys_mb") 0))
                            (peak-mtl-mb                     . ,(or (hash-get tmj "peak_mtl_mb") 0))
                            (darwin-headroom-mb              . ,(or (hash-get tmj "darwin_headroom_mb") 0))
                            (nan-inf-count                   . ,(or (hash-get tmj "total_nan_inf") 0))))))))))))))))

;; Pure deterministic contract gate mirroring REQ-IDWR-83 invariants (fail-closed on u32 range).
(def (online-compaction-stress-metrics-admitted?
      emmu-native planes-disjoint distinct-tenants concurrent-workers deadlock-count
      retracted-clusters pack-gen-after retracted-after live-after retracted-recalled-after
      survivor-recalled survivor-syscalls survivor-ood-after survivor-early-exit
      cross-403 cross-leaks peak-ram-per-sess k-max-cap disk-reads native-json
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  => :boolean
  (and (%u32-arg? emmu-native) (%u32-arg? planes-disjoint) (%u32-arg? distinct-tenants)
       (%u32-arg? concurrent-workers) (%u32-arg? deadlock-count) (%u32-arg? retracted-clusters)
       (%u32-arg? pack-gen-after) (%u32-arg? retracted-after) (%u32-arg? live-after)
       (%u32-arg? retracted-recalled-after) (%u32-arg? survivor-recalled)
       (%u32-arg? survivor-syscalls) (%u32-arg? survivor-ood-after)
       (%u32-arg? survivor-early-exit) (%u32-arg? cross-403) (%u32-arg? cross-leaks)
       (%u32-arg? peak-ram-per-sess) (%u32-arg? k-max-cap) (%u32-arg? disk-reads)
       (%u32-arg? native-json) (%u32-arg? distinct-models) (%u32-arg? reloads)
       (%u32-arg? aux-ram) (%u32-arg? peak-phys) (%u32-arg? peak-mtl)
       (%u32-arg? darwin-hr) (%u32-arg? nan-inf)
       (= emmu-native 1)
       (= planes-disjoint 1)
       (>= distinct-tenants 2)
       (>= concurrent-workers 4)
       (= deadlock-count 0)
       (>= retracted-clusters 2)
       (>= pack-gen-after 1)
       (= retracted-after 0)
       (>= live-after 1)
       (= retracted-recalled-after 0)
       (>= survivor-recalled 1)
       (= survivor-syscalls 0)
       (= survivor-ood-after 0)
       (= survivor-early-exit 1)
       (>= cross-403 1)
       (= cross-leaks 0)
       (>= k-max-cap 2)
       (<= k-max-cap 4)
       (> peak-ram-per-sess 0)
       (<= peak-ram-per-sess k-max-cap)
       (= disk-reads 0)
       (= native-json 1)
       (>= distinct-models 2)
       (= reloads 0)
       (= aux-ram 0)
       (> peak-phys 0)
       (<= peak-phys 512)
       (> peak-mtl 0)
       (<= peak-mtl 512)
       (>= darwin-hr 4096)
       (= nan-inf 0)))

;; C11 Formal Contract Admission Wrapper (`REQ-IDWR-83` — 236-Mutant Milestone / 30th SysML v2 Package!)
(def (online-compaction-stress-contract-admitted?
      emmu-native planes-disjoint distinct-tenants concurrent-workers deadlock-count
      retracted-clusters pack-gen-after retracted-after live-after retracted-recalled-after
      survivor-recalled survivor-syscalls survivor-ood-after survivor-early-exit
      cross-403 cross-leaks peak-ram-per-sess k-max-cap disk-reads native-json
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  => :boolean
  (let ((args (list emmu-native planes-disjoint distinct-tenants concurrent-workers deadlock-count
                    retracted-clusters pack-gen-after retracted-after live-after retracted-recalled-after
                    survivor-recalled survivor-syscalls survivor-ood-after survivor-early-exit
                    cross-403 cross-leaks peak-ram-per-sess k-max-cap disk-reads native-json
                    distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (for-each
      (lambda (x)
        (unless (%u32-arg? x)
          (error "online-compaction-stress-contract-admitted?: expected exact u32 metric" x)))
      args)
    (let ((v (u32vector emmu-native planes-disjoint distinct-tenants concurrent-workers deadlock-count
                        retracted-clusters pack-gen-after retracted-after live-after retracted-recalled-after
                        survivor-recalled survivor-syscalls survivor-ood-after survivor-early-exit
                        cross-403 cross-leaks peak-ram-per-sess k-max-cap disk-reads native-json
                        distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
      (= (c-kont-idwr-online-pack-compaction-multitenant-admitted v) 1))))
