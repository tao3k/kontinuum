;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 7D Kernel-Whitebox Epistemic Predictive Pager (`F_RDADVISE` /
;;; `MADV_WILLNEED` + XNU `mincore()` + `MADV_FREE`) × Full-Stack 8D Concurrent
;;; Stress Controller (`server/http-plane/features/cluster-gateway/mesh-predictive-stress.ss`,
;;; `REQ-IDWR-77`, 218-Mutant Milestone, Pure Native EMMU Cache!).

(export UnifiedMeshPredictivePager.
        open-unified-8d-predictive!
        predictive-prefetch-route!
        predictive-telemetry-alist
        predictive-try-http-route!
        mesh-predictive-stress-contract-admitted?)

(import :std/sync/atomic :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/runtime/emmu-kv/features/predictive-pager/pager
        :tao3k/kontinuum/server/wire/route-contract
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
                 mesh-gateway-record-probe-stats!)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "predictive-stress missing key" k))))

(def (%str-has? hay sub)
  (and (string? hay) (string? sub) (rc-string-contains? hay sub)))

(.def (UnifiedMeshPredictivePager. self)
  cache-engine: 'emmu-cache
  role:         'seven-dimensional-whitebox-predictive-pager-for-8d-gateway)

(def (open-unified-8d-predictive!)
  (.o (:: @ UnifiedMeshPredictivePager.)
      stats: (make-atomic-fx-vector
              0 ;; 0: pred-calls
              0 ;; 1: pred-experts-total
              0 ;; 2: pred-min-mincore-after-pct (first call initializes)
              0 ;; 3: pred-evicted-pages-total
              0 ;; 4: pred-anon-bytes (MUST stay 0!)
              0 ;; 5: pred-os-page-size (16384 on Apple Silicon)
              0 ;; 6: pred-nan-inf (MUST stay 0!)
              )))

(def (predictive-prefetch-route! gw model-str prompt-text)
  (mesh-with-owned-lock (.@ gw gpu-mutex)
    (lambda ()
      (let* ((is-gemma? (%str-has? (string-downcase model-str) "gemma"))
             (slot      (if is-gemma? (.@ gw gemma-slot) (.@ gw qwen-slot)))
                      (wave      (.@ slot wave))
                      (k-max     (.@ slot k-max))
                      (H         (.@ slot hidden-dim))
                      (layers    (.@ slot layers))
                      (tok       (atomic-box-ref (.@ slot tok-box)))
                      (tbuf      (make-s32vector 128 0))
                      (ntok      (max 1 (gguf-tok-encode-into! tok prompt-text tbuf 128)))
                      (wtids     (make-u32vector wave 0))
                      (_         (let lp ((i 0))
                                   (when (< i wave)
                                     (u32vector-set! wtids i (max 0 (s32vector-ref tbuf (modulo i ntok))))
                                     (lp (+ i 1)))))
                      (wemb      (make-f32vector (* wave H) 0.0))
                      (_         (zerocopy-embd-lookup-wave! (.@ slot embd-head) wtids wemb))
                      (hout      (make-f32vector (* wave H) 0.0))
                      (drr       (run-zerocopy-dense-router-all! (.@ slot dense-router) wemb wave k-max hout))
                      (eids      (%alist-ref drr 'eids-u32))
                      ;; 7D Kernel-Whitebox Predictive Pager: F_RDADVISE / MADV_WILLNEED + mincore() + MADV_FREE!
                      (pp        (predictive-pager-benchmark! (atomic-box-ref (.@ slot pager-box)) eids layers wave k-max
                                   lookahead-layers: 2 max-cold-per-layer: 3))
                      (exps      (.@ pp experts-prefetched))
                      (mc-pct    (inexact->exact (round (.@ pp mincore-after-prefetch-pct))))
                      (evict     (.@ pp evicted-cold-pages))
                      (anon      (.@ pp anon-slab-bytes))
                      (pgsz      (.@ pp os-page-size))
                      (nan       (.@ pp nan-inf))
                      (pst       (.@ (.@ gw predictive) stats))
                      (ma        (memory-audit-4metric (.@ slot spine-wf)))
                      (phys      (%alist-ref ma 'phys-footprint-mb))
                      (mtl       (%alist-ref ma 'mtl-alloc-mb))
                      (hr        (%alist-ref ma 'darwin-headroom-mb))
                      (resm      (%alist-ref ma 'resident-mb)))
                 (mesh-gateway-record-probe-stats!
                   (.@ gw ctrl) (if is-gemma? 0 1) (if is-gemma? 1 0) phys mtl hr resm 0)
                 (let ((prev-calls (atomic-fx-vector-fetch-add! pst 0 1)))
                   (atomic-fx-vector-add! pst 1 exps)
                   (if (= prev-calls 0)
                     (atomic-fx-vector-set! pst 2 mc-pct)
                     (atomic-fx-vector-min! pst 2 mc-pct))
                   (atomic-fx-vector-add! pst 3 evict)
                   (atomic-fx-vector-add! pst 4 anon)
                   (atomic-fx-vector-set! pst 5 pgsz)
                   (atomic-fx-vector-add! pst 6 nan))
                 `((ok . #t) (status . 200) (model . ,(.@ slot id))
                   (experts-prefetched . ,exps)
                   (mincore-after-pct . ,mc-pct)
                   (evicted-cold-pages . ,evict)
                   (anon-slab-bytes . ,anon)
                   (os-page-size . ,pgsz)
                   (fault-speedup-x . ,(/ (round (* (.@ pp fault-speedup-x) 100.0)) 100.0))
                   (nan-inf . ,nan))))))

(def (predictive-telemetry-alist pd)
  (let ((st (.@ pd stats)))
    `((pred-calls             . ,(atomic-fx-vector-ref st 0))
      (pred-experts-total     . ,(atomic-fx-vector-ref st 1))
      (pred-mincore-after-pct . ,(atomic-fx-vector-ref st 2))
      (pred-evicted-pages     . ,(atomic-fx-vector-ref st 3))
      (pred-anon-bytes        . ,(atomic-fx-vector-ref st 4))
      (pred-os-page-size      . ,(atomic-fx-vector-ref st 5))
      (pred-nan-inf           . ,(atomic-fx-vector-ref st 6)))))

(def (predictive-try-http-route! gw rl model prompt)
  (if (http-rl-match? rl "POST" "/v1/8d/emmu/predictive-prefetch")
    (let ((r (predictive-prefetch-route! gw model prompt)))
      (cons "200 OK"
            (http-json-encode
              (list->hash-table
                `(("ok"                     . #t)
                  ("cache_engine"           . "emmu-cache")
                  ("emmu_cache_native_only" . 1)
                  ("model"                  . ,(%alist-ref r 'model))
                  ("experts_prefetched"     . ,(%alist-ref r 'experts-prefetched))
                  ("mincore_after_pct"      . ,(%alist-ref r 'mincore-after-pct))
                  ("evicted_cold_pages"     . ,(%alist-ref r 'evicted-cold-pages))
                  ("anon_slab_bytes"        . ,(%alist-ref r 'anon-slab-bytes))
                  ("os_page_size"           . ,(%alist-ref r 'os-page-size)))))))
    #f))

(def (mesh-predictive-stress-contract-admitted?
      native-only planes-disj pred-calls pred-exps pred-mc pred-evict pred-anon pred-pgsz
      conc-workers esc-met bp-ppm s32-par wh-cold tenant-rej
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector native-only planes-disj pred-calls pred-exps pred-mc pred-evict pred-anon pred-pgsz
                      conc-workers esc-met bp-ppm s32-par wh-cold tenant-rej
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-predictive-pager-concurrent-8d-admitted v) 1)))
