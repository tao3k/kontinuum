;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Dual-Model (`42.66 GiB`: `Qwen4-35B-A3B` +
;;; `Gemma-4-26B-A4B`) Multi-Tenant Online DRed Session Retraction & Atomic
;;; Tier-3 PackStore Generational Compaction Stress Test (`REQ-IDWR-83`,
;;; 236-Mutant CBMC Z3 / 30th Verified IDWR SysML v2 Package!).

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/online-compaction-stress)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (run-req83-test!)
  (let* ((q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         (port   19506)
         (pack   "/tmp/idwr_req83_online_compaction.kpack")
         (gw     (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                   port: port wave: 24 k-max: 4 pack-path: pack)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.15)
    (let* ((res (run-online-compaction-stress! port))
           (_   (thread-sleep! 0.05))
           (tel (mesh-gateway-telemetry-alist gw)))
      (let-values (((gst graw) (multitenant-http-get! port "/v1/mesh/emmu/paged-bank")))
        (let* ((gbdy (let ((i (http-str-find-sub graw "\r\n\r\n" 0)))
                       (if i (substring graw (+ i 4) (string-length graw)) graw)))
               (gobj (http-json-parse gbdy))
               (dist-t   (%alist-ref res 'distinct-tenants))
               (cw       (%alist-ref res 'concurrent-workers))
               (dlocks   (%alist-ref res 'deadlock-count))
               (ret-cl   (%alist-ref res 'retracted-clusters))
               (gen-af   (%alist-ref res 'pack-generation-after))
               (ret-af   (%alist-ref res 'retracted-entries-after))
               (live-af  (%alist-ref res 'live-entries-after))
               (fgt-rec  (%alist-ref res 'retracted-tenant-recalled-after))
               (surv-rec (%alist-ref res 'survivor-revisit-recalled))
               (surv-sys (%alist-ref res 'survivor-recall-syscalls))
               (surv-ood (%alist-ref res 'survivor-ood-after))
               (surv-ee  (%alist-ref res 'survivor-early-exit))
               (surv-pth (%alist-ref res 'survivor-path))
               (c403     (%alist-ref res 'cross-tenant-compact-403))
               (cleaks   (%alist-ref res 'cross-tenant-leaks))
               (kcap     (%alist-ref res 'k-max-cap))
               (peak-ram (max (%alist-ref tel 'pm-peak-active-clusters)
                              (%alist-ref res 'peak-active-ram-per-session)))
               (disk-rd  (%alist-ref res 'disk-gguf-reads))
               (dmodels  (%alist-ref tel 'distinct-models-served))
               (reloads  (%alist-ref tel 'model-reload-count))
               (pphys    (%alist-ref tel 'peak-phys-mb))
               (pmtl     (%alist-ref tel 'peak-mtl-mb))
               (resm     (%alist-ref tel 'last-resident-mb))
               (dhr      (%alist-ref tel 'darwin-headroom-mb))
               (nan      (+ (%alist-ref tel 'total-nan-inf) (%alist-ref tel 'pm-nan-inf)))
               (admitted
                 (and (= gst 200)
                      (%alist-ref res 'ok)
                      (equal? (hash-get gobj "cache_engine") "emmu-cache")
                      (>= (or (hash-get gobj "online_compactions") 0) 1)
                      (online-compaction-stress-contract-admitted?
                        (%alist-ref tel 'emmu-cache-native-only)
                        (%alist-ref tel 'planes-disjoint)
                        dist-t cw dlocks ret-cl gen-af ret-af live-af fgt-rec
                        surv-rec surv-sys surv-ood surv-ee c403 cleaks
                        peak-ram kcap disk-rd 1 dmodels reloads 0 pphys pmtl dhr nan))))
          (displayln
            (string-append
              "OC-COMPACT | tenants=" (number->string dist-t)
              " | workers=" (number->string cw)
              " | deadlocks=" (number->string dlocks)
              " | retracted_clusters=" (number->string ret-cl)
              " | pack_gen=" (number->string gen-af)
              " | retracted_after=" (number->string ret-af)
              " | live_after=" (number->string live-af)
              " | forgotten_recalled=" (number->string fgt-rec)
              " | cross_403=" (number->string c403)
              " | leaks=" (number->string cleaks)))
          (displayln
            (string-append
              "OC-SURVIVOR | recalled=" (number->string surv-rec)
              " | recall_sys=" (number->string surv-sys)
              " | ood_after=" (number->string surv-ood)
              " | early_exit=" (number->string surv-ee)
              " | path=" surv-pth
              " | peak_ram=" (number->string peak-ram) "/" (number->string kcap)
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
              "HARNESS-OK | req83=" (if admitted "#t" "#f")
              " | emmu_cache_native_only=" (number->string (%alist-ref tel 'emmu-cache-native-only))
              " | retracted=" (number->string ret-cl)
              " | pack_gen=" (number->string gen-af)
              " | surv_sys=" (number->string surv-sys)
              " | cross_403=" (number->string c403)
              " | nan=" (number->string nan)))
          (stop-mesh-gateway-http! gw)
          (close-mesh-gateway! gw)
          (unless admitted
            (error "REQ-IDWR-83 live online compaction stress contract FAILED!")))))))

(run-req83-test!)
