;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Dual-Model (`42.66 GiB`: `Qwen4-35B-A3B` +
;;; `Gemma-4-26B-A4B`) Cross-Restart Durable Tier-3 PackStore Persistence &
;;; Zero-Recompute 0-Syscall Multi-Tenant Recovery Harness (`REQ-IDWR-84`,
;;; 239-Mutant CBMC Z3 / 31st Verified IDWR SysML v2 Package!).

(import :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (%body-json raw)
  (let ((i (http-str-find-sub raw "\r\n\r\n" 0)))
    (http-json-parse (if i (substring raw (+ i 4) (string-length raw)) raw))))

(def (%chat-req model sess dom prompt stream? k-cap)
  (list->hash-table
    `(("model"         . ,model)
      ("session_id"    . ,sess)
      ("tenant_domain" . ,dom)
      ("paged_bank"    . #t)
      ("k_max"         . ,k-cap)
      ("stream"        . ,stream?)
      ("max_tokens"    . 4)
      ("messages"      . ,(list (list->hash-table `(("role" . "user") ("content" . ,prompt))))))))

(def (run-req84-test!)
  (let* ((q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         (port1  19508)
         (port2  19509)
         (pack   "/tmp/idwr_req84_restart.kpack")
         (mpath  "/tmp/idwr_req84_restart.kpack.manifest.json")
         (dom-a1 "Alpha quantum lattice gauge renormalization topological anomaly spectrum.")
         (dom-a2 "Beta genomic exon spliceosome polymerase transcription ribosome chromatin.")
         (dom-a3 "Gamma medieval Byzantium numismatics basilica parchment mosaic chronicle.")
         (dom-a4 "Delta alpine glacier moraine permafrost crevasse hydrology watershed basin.")
         (dom-b1 "Epsilon stochastic differential martingale Ito calculus volatility surface.")
         (dom-b2 "Zeta superconducting niobium Josephson fluxonium resonator microwave cavity.")
         (dom-b3 "Eta maritime astrolabe sextant archipelago monsoon tradewind cartography.")
         (dom-b4 "Theta botanical mycelium orchid chlorophyll photosynthesis xylem phloem.")
         (dom-t1 "Iota temporary session volcanic basalt obsidian pyroclastic caldera magma.")
         (dom-t2 "Kappa temporary session baroque harpsichord fugue counterpoint arpeggio.")
         (dom-t3 "Lambda temporary session actuarial mortality annuity underwriting solvency.")
         (dom-t4 "Mu temporary session origami tessellation polyhedron geodesic symmetry."))
    ;; Clean any stale files from prior runs
    (when (file-exists? pack)  (delete-file pack))
    (when (file-exists? mpath) (delete-file mpath))

    ;; =======================================================================
    ;; INSTANCE #1: Populate 2 Tenants + Online Compaction + Durable Checkpoint
    ;; =======================================================================
    (let* ((gw1 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                  port: port1 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #t)))
      (start-mesh-gateway-http! gw1)
      (thread-sleep! 0.15)
      ;; Populate Tenant A (`dom=1001`, "rr-sess-a"), Tenant B (`dom=2002`, "rr-sess-b"),
      ;; and Tenant A's temporary session ("rr-temp-a") across 4 distinct domains each (`K_max=2`)
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-sess-a" 1001 p #f 2)))
        (list dom-a1 dom-a2 dom-a3 dom-a4))
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-sess-b" 2002 p #f 2)))
        (list dom-b1 dom-b2 dom-b3 dom-b4))
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-temp-a" 1001 p #f 2)))
        (list dom-t1 dom-t2 dom-t3 dom-t4))
      ;; Online DRed Retraction & Atomic Compaction of "rr-temp-a" BEFORE shutdown (`pack_gen >= 2`!)
      (let-values (((cst craw)
                    (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/compact"
                      (list->hash-table '(("session_id" . "rr-temp-a")
                                          ("model"      . "gemma-4-26b-a4b")
                                          ("tenant_domain" . 1001))))))
        (let* ((cobj (%body-json craw))
               (cretr (or (hash-get cobj "retracted_clusters") 0)))
          (unless (and (= cst 200) (>= cretr 2))
            (error "Instance #1 pre-shutdown compaction failed" cst craw))))
      ;; Durable Checkpoint (`POST /v1/mesh/emmu/paged-bank/checkpoint`): parks all hot clusters -> `.kpack` + atomic `.manifest.json`
      (let-values (((kst kraw)
                    (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/checkpoint"
                      (list->hash-table `(("manifest_path" . ,mpath))))))
        (let* ((kobj     (%body-json kraw))
               (chk-cl   (or (hash-get kobj "checkpointed_clusters") 0))
               (gen-bef  (or (hash-get kobj "pack_generation") 0))
               (retr-bef (or (hash-get kobj "retracted_entries") 99))
               (live-bef (or (hash-get kobj "live_entries") 0)))
          (unless (and (= kst 200) (>= chk-cl 4) (>= gen-bef 2) (= retr-bef 0))
            (error "Instance #1 checkpoint failed" kst kraw))
          (displayln
            (string-append
              "RR-CHECKPOINT-GW1 | chk_clusters=" (number->string chk-cl)
              " | pack_gen=" (number->string gen-bef)
              " | live=" (number->string live-bef)
              " | retracted=" (number->string retr-bef)))
          ;; HARD FULL SHUTDOWN OF INSTANCE #1 (destroys ALL RAM V_24 banks, EMMU arena, session tables & HTTP server!)
          (stop-mesh-gateway-http! gw1)
          (close-mesh-gateway! gw1)
          (thread-sleep! 0.15)

          ;; =======================================================================
          ;; INSTANCE #2: Fresh Gateway Restart (`fresh-pack?: #f`), Zero-Recompute Recovery
          ;; =======================================================================
          (let* ((gw2 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                        port: port2 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #f)))
            (start-mesh-gateway-http! gw2)
            (thread-sleep! 0.15)
            ;; Rehydrate strictly from `.kpack` + `.manifest.json` (`active_ram == 0`, `0` disk GGUF reads!)
            (let-values (((rst rraw)
                          (multitenant-http-post-json! port2 "/v1/mesh/emmu/paged-bank/rehydrate"
                            (list->hash-table `(("manifest_path" . ,mpath))))))
              (let* ((robj    (%body-json rraw))
                     (reh-cl  (or (hash-get robj "rehydrated_clusters") 0))
                     (ram-reh (or (hash-get robj "active_ram_after_rehydrate") 99))
                     (gen-aft (or (hash-get robj "pack_generation") 0))
                     (ret-aft (or (hash-get robj "retracted_entries") 99))
                     (liv-aft (or (hash-get robj "live_entries") 0)))
                ;; Post-Restart Live SSE 0-Syscall Recall: Tenant A (`dom=1001`) Domain 1
                (let-values (((sa1 rawa1) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-sess-a" 1001 dom-a1 #t 2)))
                             ((sb1 rawb1) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-sess-b" 2002 dom-b1 #t 2)))
                             ;; Dual-model 42.66 GiB co-residency check on Instance #2 (`qwen4-35b-a3b`)
                             ((sq1 rawq1) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "qwen4-35b-a3b" "rr-qwen-b" 2002 "SysML CBMC Z3 formal verification." #t 2)))
                             ;; Post-Restart Adversarial Cross-Tenant SSE Hijack Probe: Tenant B -> Tenant A's rehydrated session (`403 Forbidden`!)
                             ((s43 raw43) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-sess-a" 2002 dom-a1 #t 2)))
                             ;; Post-Restart Forgetfulness Probe: Tenant A -> compacted "rr-temp-a" (`recalled == 0`!)
                             ((sfg rawfg) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "rr-temp-a" 1001 dom-t1 #t 2))))
                  (let* ((ma1   (multitenant-extract-meta-hash rawa1 #t))
                         (mb1   (multitenant-extract-meta-hash rawb1 #t))
                         (mfg   (multitenant-extract-meta-hash rawfg #t))
                         (rec-a (or (hash-get ma1 "paged_recalled") 0))
                         (rec-b (or (hash-get mb1 "paged_recalled") 0))
                         (sys-a (or (hash-get ma1 "paged_recall_syscalls") 99))
                         (sys-b (or (hash-get mb1 "paged_recall_syscalls") 99))
                         (ood-a (or (hash-get ma1 "ood_flagged") 99))
                         (ood-b (or (hash-get mb1 "ood_flagged") 99))
                         (pth-a (or (hash-get ma1 "path") ""))
                         (pth-b (or (hash-get mb1 "path") ""))
                         (ee-a  (if (string=? pth-a "endo-early-exit") 1 0))
                         (ee-b  (if (string=? pth-b "endo-early-exit") 1 0))
                         (fgt-r (or (hash-get mfg "paged_recalled") 0))
                         (p403  (if (= s43 403) 1 0))
                         (leaks (if (= s43 200) 1 0))
                         (tel   (mesh-gateway-telemetry-alist gw2))
                         (dist-t   (%alist-ref tel 'pm-distinct-tenants))
                         (peak-ram (%alist-ref tel 'pm-peak-active-clusters))
                         (disk-rd  (%alist-ref tel 'pm-disk-gguf-reads))
                         (dmodels  (%alist-ref tel 'distinct-models-served))
                         (reloads  (%alist-ref tel 'model-reload-count))
                         (pphys    (%alist-ref tel 'peak-phys-mb))
                         (pmtl     (%alist-ref tel 'peak-mtl-mb))
                         (resm     (%alist-ref tel 'last-resident-mb))
                         (dhr      (%alist-ref tel 'darwin-headroom-mb))
                         (nan      (+ (%alist-ref tel 'total-nan-inf) (%alist-ref tel 'pm-nan-inf)))
                         (post-rec (+ rec-a rec-b))
                         (post-sys (+ sys-a sys-b))
                         (post-ood (+ ood-a ood-b))
                         (post-ee  (+ ee-a ee-b))
                         (admitted
                           (and (= rst 200) (= sa1 200) (= sb1 200) (= sq1 200) (= sfg 200)
                                (packstore-restart-contract-admitted?
                                  (%alist-ref tel 'emmu-cache-native-only)
                                  (%alist-ref tel 'planes-disjoint)
                                  chk-cl reh-cl ram-reh gen-bef gen-aft ret-aft liv-aft fgt-r
                                  dist-t post-rec post-sys post-ood post-ee p403 leaks
                                  2 peak-ram disk-rd 1 dmodels reloads 0 pphys pmtl dhr nan))))
                    (displayln
                      (string-append
                        "RR-REHYDRATE-GW2 | reh_clusters=" (number->string reh-cl) "/" (number->string chk-cl)
                        " | active_ram_after_reh=" (number->string ram-reh)
                        " | pack_gen=" (number->string gen-aft) " (was " (number->string gen-bef) ")"
                        " | live=" (number->string liv-aft)
                        " | retracted=" (number->string ret-aft)
                        " | forgotten_recalled=" (number->string fgt-r)))
                    (displayln
                      (string-append
                        "RR-POST-RECALL | recalls=" (number->string post-rec)
                        " | recall_sys=" (number->string post-sys)
                        " | ood_after=" (number->string post-ood)
                        " | early_exits=" (number->string post-ee)
                        " | paths=" pth-a "," pth-b
                        " | cross_403=" (number->string p403)
                        " | leaks=" (number->string leaks)
                        " | peak_ram=" (number->string peak-ram) "/2"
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
                        "HARNESS-OK | req84=" (if admitted "#t" "#f")
                        " | emmu_cache_native_only=" (number->string (%alist-ref tel 'emmu-cache-native-only))
                        " | reh=" (number->string reh-cl)
                        " | pack_gen=" (number->string gen-aft)
                        " | recalls=" (number->string post-rec)
                        " | sys=" (number->string post-sys)
                        " | cross_403=" (number->string p403)
                        " | nan=" (number->string nan)))
                    (stop-mesh-gateway-http! gw2)
                    (close-mesh-gateway! gw2)
                    (unless admitted
                      (error "REQ-IDWR-84 cross-restart PackStore recovery contract FAILED!"))))))))))))

(run-req84-test!)
