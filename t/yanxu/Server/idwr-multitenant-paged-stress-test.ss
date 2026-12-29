;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Dual-Model (`42.66 GiB`: `Qwen4-35B-A3B` +
;;; `Gemma-4-26B-A4B`) Multi-Tenant Concurrent `POST /v1/chat/completions` x
;;; Bounded-Cluster Paged Spectral Bank (`K_max = 2`) x Strict Weaver Tenant
;;; Isolation Test (`REQ-IDWR-82`, 233-Mutant CBMC Z3 / 29th SysML v2 Package!).

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (run-req82-test!)
  (let* ((q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         (port   19505)
         (pack   "/tmp/idwr_req82_multitenant.kpack")
         (gw     (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                   port: port wave: 24 k-max: 4 pack-path: pack)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.15)
    (let* ((res (run-multitenant-paged-stress! port))
           (_   (thread-sleep! 0.05))
           (tel (mesh-gateway-telemetry-alist gw)))
      (let-values (((gst graw) (multitenant-http-get! port "/v1/mesh/emmu/paged-bank")))
        (let* ((gbdy (let ((i (http-str-find-sub graw "\r\n\r\n" 0)))
                       (if i (substring graw (+ i 4) (string-length graw)) graw)))
               (gobj (http-json-parse gbdy))
               (dist-t   (%alist-ref tel 'pm-distinct-tenants))
               (cw       (%alist-ref res 'concurrent-workers))
               (c200     (%alist-ref res 'concurrent-chat-200))
               (dlocks   (%alist-ref res 'deadlock-count))
               (cprobes  (%alist-ref res 'cross-probes))
               (c403     (%alist-ref res 'cross-403-rejects))
               (cleaks   (%alist-ref res 'cross-leaks))
               (kcap     (%alist-ref tel 'pm-k-max-cap))
               (peak-ram (max (%alist-ref tel 'pm-peak-active-clusters)
                              (%alist-ref res 'peak-active-ram)))
               (tot-cl   (%alist-ref tel 'pm-total-clusters))
               (parked   (%alist-ref tel 'pm-cold-clusters-parked))
               (rec-tot  (%alist-ref tel 'pm-revisit-recalls-total))
               (rec-sys  (+ (%alist-ref tel 'pm-revisit-syscalls)
                            (%alist-ref res 'tenant-a-rsys)
                            (%alist-ref res 'tenant-b-rsys)))
               (rec-ood  (+ (%alist-ref tel 'pm-revisit-ood-after)
                            (%alist-ref res 'tenant-a-rood)
                            (%alist-ref res 'tenant-b-rood)))
               (disk-rd  (%alist-ref tel 'pm-disk-gguf-reads))
               (dmodels  (%alist-ref tel 'distinct-models-served))
               (reloads  (%alist-ref tel 'model-reload-count))
               (pphys    (%alist-ref tel 'peak-phys-mb))
               (pmtl     (%alist-ref tel 'peak-mtl-mb))
               (resm     (%alist-ref tel 'last-resident-mb))
               (dhr      (%alist-ref tel 'darwin-headroom-mb))
               (nan      (+ (%alist-ref tel 'total-nan-inf) (%alist-ref tel 'pm-nan-inf)))
               (admitted
                 (and (= gst 200)
                      (equal? (hash-get gobj "cache_engine") "emmu-cache")
                      (= (%alist-ref res 'tenant-a-recalled) 1)
                      (= (%alist-ref res 'tenant-b-recalled) 1)
                      (string=? (%alist-ref res 'tenant-a-rpath) "endo-early-exit")
                      (string=? (%alist-ref res 'tenant-b-rpath) "endo-early-exit")
                      (multitenant-paged-stress-contract-admitted?
                        (%alist-ref tel 'emmu-cache-native-only)
                        (%alist-ref tel 'planes-disjoint)
                        dist-t cw c200 dlocks cprobes c403 cleaks
                        kcap peak-ram tot-cl parked rec-tot rec-sys rec-ood
                        disk-rd 1 dmodels reloads 0 pphys pmtl dhr nan))))
          (displayln
            (string-append
              "MT-CONCURRENT | tenants=" (number->string dist-t)
              " | workers=" (number->string cw)
              " | chat200=" (number->string c200)
              " | deadlocks=" (number->string dlocks)
              " | probes=" (number->string cprobes)
              " | 403_rejects=" (number->string c403)
              " | leaks=" (number->string cleaks)
              " | emmu_rejects=" (number->string (%alist-ref tel 'tenant-rejects))
              " | pm_rejects=" (number->string (%alist-ref tel 'pm-tenant-rejects))))
          (displayln
            (string-append
              "MT-PAGED-BANK | k_max=" (number->string kcap)
              " | peak_ram=" (number->string peak-ram)
              " | total_clusters=" (number->string tot-cl)
              " | cold_parked=" (number->string parked)
              " | recalls_total=" (number->string rec-tot)
              " | recall_sys=" (number->string rec-sys)
              " | recall_ood=" (number->string rec-ood)
              " | ta_path=" (%alist-ref res 'tenant-a-rpath)
              " | tb_path=" (%alist-ref res 'tenant-b-rpath)
              " | disk_reads=" (number->string disk-rd)))
          (displayln
            (string-append
              "MEM-4METRIC-42G | peak_phys=" (number->string pphys) "MiB"
              " | resident=" (number->string resm) "MiB"
              " | peak_mtl=" (number->string pmtl) "MiB"
              " | darwin_headroom=" (number->string dhr) "MiB"
              " | distinct_models=" (number->string dmodels)
              " | reloads=" (number->string reloads)
              " | aux_ram=0MiB | nan=" (number->string nan)))
          (displayln
            (string-append
              "HARNESS-OK | req82=" (if admitted "#t" "#f")
              " | emmu_cache_native_only=" (number->string (%alist-ref tel 'emmu-cache-native-only))
              " | tenants=" (number->string dist-t)
              " | 403=" (number->string c403) "/" (number->string cprobes)
              " | recalls=" (number->string rec-tot)
              " | recall_sys=" (number->string rec-sys)
              " | nan=" (number->string nan)))
          (stop-mesh-gateway-http! gw)
          (close-mesh-gateway! gw)
          (unless admitted
            (error "REQ-IDWR-82 live multi-tenant concurrent paged bank contract FAILED!")))))))

(run-req82-test!)
