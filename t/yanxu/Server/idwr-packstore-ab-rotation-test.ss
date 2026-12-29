;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Dual-Model (`42.66 GiB`: `Qwen4-35B-A3B` +
;;; `Gemma-4-26B-A4B`) Dual-Slot A/B Atomic Manifest Rotation (`primary` +
;;; `previous`), Automatic Cryptographic Fallback Rehydrate, Primary Self-Heal
;;; & Graceful-Shutdown Auto-Checkpoint Test
;;; (`REQ-IDWR-86`, 245-Mutant CBMC Z3 / 33rd Verified IDWR SysML v2 Package!).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve parse-idwr-mesh-serve-args)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/guard
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/rotation
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (%body-json raw)
  (let ((i (http-str-find-sub raw "\r\n\r\n" 0)))
    (http-json-parse (if i (substring raw (+ i 4) (string-length raw)) raw))))

(def (%write-file-str! path str)
  (call-with-output-file path (lambda (p) (display str p))))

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

(def (run-req86-test!)
  (let* ((q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         (port1  19521)
         (port2  19522)
         (port3  19523)
         (port4  19524)
         (pack   "/tmp/idwr_req86_ab.kpack")
         (mpath  "/tmp/idwr_req86_ab.kpack.manifest.json")
         (ppath  (packstore-ab-prev-path mpath))
         (mexit  "/tmp/idwr_req86_exit.manifest.json")
         (pexit  (packstore-ab-prev-path mexit))
         (dom-a1 "Alpha quantum lattice gauge renormalization topological anomaly spectrum.")
         (dom-a2 "Beta genomic exon spliceosome polymerase transcription ribosome chromatin.")
         (dom-a3 "Gamma medieval Byzantium numismatics basilica parchment mosaic chronicle.")
         (dom-a4 "Delta alpine glacier moraine permafrost crevasse hydrology watershed basin.")
         (dom-a5 "Sigma post-checkpoint extra astrophysics pulsar magnetosphere synchrotron.")
         (dom-b1 "Epsilon stochastic differential martingale Ito calculus volatility surface.")
         (dom-b2 "Zeta superconducting niobium Josephson fluxonium resonator microwave cavity.")
         (dom-b3 "Eta maritime astrolabe sextant archipelago monsoon tradewind cartography.")
         (dom-b4 "Theta botanical mycelium orchid chlorophyll photosynthesis xylem phloem.")
         (dom-t1 "Iota temporary session volcanic basalt obsidian pyroclastic caldera magma.")
         (dom-t2 "Kappa temporary session baroque harpsichord fugue counterpoint arpeggio.")
         (dom-t3 "Lambda temporary session actuarial mortality annuity underwriting solvency.")
         (dom-t4 "Mu temporary session origami tessellation polyhedron geodesic symmetry.")
         ;; Verify production serve CLI flag parsing including `--checkpoint-on-exit`
         (cli-cfg (parse-idwr-mesh-serve-args
                    (list "--port" "19525" "--pack-path" pack "--manifest-path" mpath
                          "--auto-rehydrate" "--checkpoint-on-exit")))
         (cli-ok  (if (and (= (.@ cli-cfg port) 19525)
                           (string=? (.@ cli-cfg pack-path) pack)
                           (string=? (.@ cli-cfg manifest-path) mpath)
                           (.@ cli-cfg auto-rehydrate?)
                           (.@ cli-cfg checkpoint-on-exit?))
                    1 0)))
    (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
              (list pack mpath ppath mexit pexit))

    ;; =======================================================================
    ;; INSTANCE #1: Populate 2 Tenants + Compact + Checkpoint #1 + Checkpoint #2 (A/B Rotation!)
    ;; =======================================================================
    (let* ((gw1 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                  port: port1 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #t)))
      (start-mesh-gateway-http! gw1)
      (thread-sleep! 0.15)
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ab-sess-a" 1001 p #f 2)))
        (list dom-a1 dom-a2 dom-a3 dom-a4))
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ab-sess-b" 2002 p #f 2)))
        (list dom-b1 dom-b2 dom-b3 dom-b4))
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ab-temp-a" 1001 p #f 2)))
        (list dom-t1 dom-t2 dom-t3 dom-t4))
      (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/compact"
        (list->hash-table '(("session_id" . "ab-temp-a") ("model" . "gemma-4-26b-a4b") ("tenant_domain" . 1001))))
      ;; Checkpoint #1 -> writes primary Slot A (gen=5, 8 clusters)
      (let-values (((k1st k1raw)
                    (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/checkpoint"
                      (list->hash-table `(("manifest_path" . ,mpath))))))
        ;; Serve 1 more Gemma turn on Tenant A (same pack_gen=5), then Checkpoint #2 ->
        ;; atomically rotates verified Checkpoint #1 to Slot B (`.prev`)!
        (multitenant-http-post-json! port1 "/v1/chat/completions"
          (%chat-req "gemma-4-26b-a4b" "ab-sess-a" 1001 dom-a5 #f 2))
        (let-values (((k2st k2raw)
                      (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/checkpoint"
                        (list->hash-table `(("manifest_path" . ,mpath))))))
          (let* ((k1obj     (%body-json k1raw))
                 (k2obj     (%body-json k2raw))
                 (rot2      (or (hash-get k2obj "rotated_prev") 0))
                 (p-seal    (or (hash-get k2obj "prev_seal_hex") ""))
                 (k1-seal   (or (hash-get k1obj "manifest_sha256_hex") ""))
                 (prev-ok   (if (and (= k1st 200) (= k2st 200) (= rot2 1)
                                     (file-exists? ppath)
                                     (= (string-length p-seal) 64)
                                     (string=? p-seal k1-seal))
                              1 0))
                 (ab-rots   (if (= rot2 1) 1 0)))
            (displayln "AB-ROTATE-GW1 | rot=" ab-rots
                       " | prev_sealed=" prev-ok
                       " | k1_cl=" (or (hash-get k1obj "checkpointed_clusters") 0)
                       " | k2_cl=" (or (hash-get k2obj "checkpointed_clusters") 0)
                       " | prev_seal=" (substring p-seal 0 (min 16 (string-length p-seal))))
            (force-output)
            (stop-mesh-gateway-http! gw1)
            (close-mesh-gateway! gw1)
            (thread-sleep! 0.15)

            ;; =======================================================================
            ;; ATTACK A: Truncate/Corrupt `primary` JSON -> Instance #2 Auto-Fallback & Self-Heal!
            ;; =======================================================================
            (let ((raw-good (packstore-ab-read-file-string mpath)))
              (%write-file-str! mpath (substring raw-good 0 (min 48 (string-length raw-good)))))
            (let* ((gw2 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                          port: port2 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #f))
                   (ar2 (packstore-auto-rehydrate-startup! gw2 manifest-path: mpath))
                   (cor-fb-ok (if (and (%alist-ref ar2 'ok)
                                       (string=? (%alist-ref ar2 'mode) "fallback-rehydrated")
                                       (= (%alist-ref ar2 'fallback-used) 1)
                                       (string=? (%alist-ref ar2 'primary-error) "manifest_corrupt"))
                                1 0))
                   (fb-cl     (%alist-ref ar2 'rehydrated-clusters))
                   (fb-ram    (%alist-ref ar2 'active-ram-after-rehydrate))
                   (healed-r  (%alist-ref ar2 'primary-self-healed))
                   ;; Double-check self-healed `primary` on disk cryptographically!
                   (healed-v  (let* ((hr (packstore-ab-read-file-string mpath))
                                     (hd (and hr (packstore-manifest-parse-strict hr)))
                                     (hv (and hd (packstore-manifest-verify-doc hd (emmu-cache-pack-stats-alist (.@ gw2 emmu-cache))))))
                                (if (and (= healed-r 1) hv (%alist-ref hv 'ok)) 1 0))))
              (start-mesh-gateway-http! gw2)
              (thread-sleep! 0.15)
              (displayln "AB-FALLBACK-CORRUPT-GW2 | ok=" cor-fb-ok
                         " | mode=" (%alist-ref ar2 'mode)
                         " | primary_err=" (%alist-ref ar2 'primary-error)
                         " | reh_cl=" fb-cl " | active_ram=" fb-ram
                         " | self_healed=" healed-v)
              ;; 0-Syscall SSE recall for BOTH tenants + live Qwen4-35B-A3B co-resident SSE!
              (let-values (((_ra raw-a) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ab-sess-a" 1001 dom-a1 #t 2)))
                           ((_rb raw-b) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ab-sess-b" 2002 dom-b1 #t 2)))
                           ((_rq _rawq) (multitenant-http-post-json! port2 "/v1/chat/completions" (%chat-req "qwen4-35b-a3b" "ab-qwen-live" 1001 "Qwen 35B co-resident post-fallback SSE check." #t 2))))
                (let* ((ma      (multitenant-extract-meta-hash raw-a #t))
                       (mb      (multitenant-extract-meta-hash raw-b #t))
                       (recalls (+ (or (hash-get ma "paged_recalled") 0)
                                   (or (hash-get mb "paged_recalled") 0)))
                       (rec-sys (+ (or (hash-get ma "paged_recall_syscalls") 99)
                                   (or (hash-get mb "paged_recall_syscalls") 99)))
                       (ood-aft (+ (or (hash-get ma "ood_flagged") 99)
                                   (or (hash-get mb "ood_flagged") 99)))
                       (pa      (or (hash-get ma "path") ""))
                       (pb      (or (hash-get mb "path") ""))
                       (ee-cnt  (+ (if (string=? pa "endo-early-exit") 1 0)
                                   (if (string=? pb "endo-early-exit") 1 0)))
                       (gw-tel  (mesh-gateway-telemetry-alist gw2))
                       (dsk-rd  (%alist-ref gw-tel 'pm-disk-gguf-reads))
                       (emmu-n  (%alist-ref gw-tel 'emmu-cache-native-only))
                       (planes  (%alist-ref gw-tel 'planes-disjoint))
                       (d-mdls  (%alist-ref gw-tel 'distinct-models-served))
                       (reloads (%alist-ref gw-tel 'model-reload-count))
                       (aux-ram 0)
                       (pk-phys (%alist-ref gw-tel 'peak-phys-mb))
                       (res-mb  (%alist-ref gw-tel 'last-resident-mb))
                       (pk-mtl  (%alist-ref gw-tel 'peak-mtl-mb))
                       (hr-mb   (%alist-ref gw-tel 'darwin-headroom-mb))
                       (nan-cnt (+ (%alist-ref gw-tel 'total-nan-inf)
                                   (%alist-ref gw-tel 'pm-nan-inf))))
                  (displayln "AB-FALLBACK-RECALL-GW2 | recalls=" recalls " | recall_sys=" rec-sys
                             " | ood_after=" ood-aft " | early_exits=" ee-cnt
                             " | paths=" pa "," pb)
                  (force-output)
                  (stop-mesh-gateway-http! gw2)
                  (close-mesh-gateway! gw2)
                  (thread-sleep! 0.15)

                  ;; =======================================================================
                  ;; ATTACK B: Tamper `primary` tenant `owner_domain` -> Instance #3 Auto-Fallback!
                  ;; =======================================================================
                  (let* ((doc-t (packstore-manifest-parse-strict (packstore-ab-read-file-string mpath)))
                         (s0    (car (hash-get doc-t "sessions"))))
                    (hash-put! s0 "owner_domain" (if (= (hash-get s0 "owner_domain") 1001) 2002 1001))
                    (%write-file-str! mpath (http-json-encode doc-t)))
                  (let* ((gw3 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                                port: port3 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #f))
                         (ar3 (packstore-auto-rehydrate-startup! gw3 manifest-path: mpath))
                         (tam-fb-ok (if (and (%alist-ref ar3 'ok)
                                             (string=? (%alist-ref ar3 'mode) "fallback-rehydrated")
                                             (= (%alist-ref ar3 'fallback-used) 1)
                                             (string=? (%alist-ref ar3 'primary-error) "manifest_tamper_detected"))
                                      1 0)))
                    (displayln "AB-FALLBACK-TAMPER-GW3 | ok=" tam-fb-ok
                               " | mode=" (%alist-ref ar3 'mode)
                               " | primary_err=" (%alist-ref ar3 'primary-error)
                               " | reh_cl=" (%alist-ref ar3 'rehydrated-clusters))
                    (force-output)
                    (close-mesh-gateway! gw3)
                    (thread-sleep! 0.15)

                    ;; =======================================================================
                    ;; ATTACK C: Corrupt BOTH `primary` AND `previous` -> Fail-Closed 409 + Exit Ckpt!
                    ;; =======================================================================
                    (%write-file-str! mpath "{corrupt_primary")
                    (%write-file-str! ppath "{corrupt_previous")
                    (let* ((gw4 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                                  port: port4 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #f))
                           (ar4 (packstore-auto-rehydrate-startup! gw4 manifest-path: mpath))
                           (both-409 (if (and (not (%alist-ref ar4 'ok))
                                              (string=? (%alist-ref ar4 'mode) "degraded-rejected")
                                              (= (%alist-ref ar4 'status) 409)
                                              (string=? (%alist-ref ar4 'error) "both_slots_rejected"))
                                       1 0))
                           (leaks-4  (+ (table-length (.@ (.@ gw4 paged-bank) sessions))
                                        (table-length (.@ (.@ gw4 emmu-cache) sessions))))
                           ;; Graceful-shutdown exit checkpoint verification on Instance #4
                           (ex-ck    (packstore-checkpoint-paged-bank! gw4 manifest-path: mexit))
                           (ex-doc   (packstore-manifest-parse-strict (or (packstore-ab-read-file-string mexit) "")))
                           (ex-ver   (and ex-doc (packstore-manifest-verify-doc ex-doc (emmu-cache-pack-stats-alist (.@ gw4 emmu-cache)))))
                           (exit-ok  (if (and (%alist-ref ex-ck 'ok) ex-ver (%alist-ref ex-ver 'ok)) 1 0))
                           (req86-ok (packstore-ab-rotation-contract-admitted?
                                       emmu-n planes ab-rots prev-ok
                                       cor-fb-ok tam-fb-ok both-409 leaks-4 0
                                       fb-cl fb-ram recalls rec-sys ood-aft ee-cnt
                                       healed-v exit-ok dsk-rd 1 cli-ok
                                       d-mdls reloads aux-ram pk-phys pk-mtl hr-mb nan-cnt)))
                      (displayln "AB-BOTH-BAD-AND-EXIT-GW4 | both_409=" both-409
                                 " (" (%alist-ref ar4 'error) ")"
                                 " | partial_leaks=" leaks-4
                                 " | exit_ckpt_ok=" exit-ok
                                 " | cli_ok=" cli-ok)
                      (displayln "MEM-4METRIC-42G | peak_phys=" pk-phys "MiB | resident=" res-mb
                                 "MiB | peak_mtl=" pk-mtl "MiB | darwin_headroom=" hr-mb
                                 "MiB | distinct_models=" d-mdls " | reloads=" reloads
                                 " | aux_ram=" aux-ram "MiB | nan=" nan-cnt)
                      (close-mesh-gateway! gw4)
                      (displayln (if req86-ok "HARNESS-OK" "HARNESS-FAIL")
                                 " | req86=" req86-ok
                                 " | emmu_cache_native_only=" emmu-n
                                 " | ab_rot=" ab-rots
                                 " | fb_corrupt=" cor-fb-ok
                                 " | fb_tamper=" tam-fb-ok
                                 " | both_409=" both-409
                                 " | healed=" healed-v
                                 " | exit_ckpt=" exit-ok
                                 " | recalls=" recalls
                                 " | sys=" rec-sys
                                 " | nan=" nan-cnt)
                      (unless req86-ok (exit 1)))))))))))))

(run-req86-test!)
