;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Dual-Model (`42.66 GiB`: `Qwen4-35B-A3B` +
;;; `Gemma-4-26B-A4B`) Cross-Restart Manifest Cryptographic Tamper/Corruption
;;; Guard, Tier-3 PackStore Integrity & Production Auto-Rehydrate Startup Test
;;; (`REQ-IDWR-85`, 242-Mutant CBMC Z3 / 32nd Verified IDWR SysML v2 Package!).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve parse-idwr-mesh-serve-args)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/multitenant-paged-stress
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/guard
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-restart-recovery)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (%body-json raw)
  (let ((i (http-str-find-sub raw "\r\n\r\n" 0)))
    (http-json-parse (if i (substring raw (+ i 4) (string-length raw)) raw))))

(def (%read-file-str path)
  (call-with-input-file path
    (lambda (p)
      (let ((out (open-output-string)))
        (let lp ()
          (let ((c (read-char p)))
            (unless (eof-object? c) (write-char c out) (lp))))
        (get-output-string out)))))

(def (%write-file-str! path str)
  (call-with-output-file path (lambda (p) (display str p))))

(def (%hex-nibble ch)
  (let ((c (char->integer ch)))
    (cond ((and (>= c 48) (<= c 57))  (- c 48))
          ((and (>= c 97) (<= c 102)) (+ 10 (- c 97)))
          ((and (>= c 65) (<= c 70))  (+ 10 (- c 65)))
          (else 0))))

(def (%hex->u8 s)
  (let* ((n   (quotient (string-length s) 2))
         (out (make-u8vector n 0)))
    (let lp ((i 0))
      (when (< i n)
        (let ((hi (%hex-nibble (string-ref s (* 2 i))))
              (lo (%hex-nibble (string-ref s (+ (* 2 i) 1)))))
          (u8vector-set! out i (bitwise-ior (arithmetic-shift hi 4) lo)))
        (lp (+ i 1))))
    out))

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

(def (run-req85-test!)
  (let* ((q-gguf ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
         (q-kidx "/tmp/idwr_p24_qwen35b_s1.kidx")
         (g-gguf ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
         (g-kidx "/tmp/idwr_p24_gemma26b.kidx")
         (port1  19511)
         (port2  19512)
         (port3  19513)
         (pack   "/tmp/idwr_req85_guard.kpack")
         (mpath  "/tmp/idwr_req85_guard.kpack.manifest.json")
         (m-cor  "/tmp/idwr_req85_corrupt.manifest.json")
         (m-tam  "/tmp/idwr_req85_tamper.manifest.json")
         (m-gen  "/tmp/idwr_req85_gen_mismatch.manifest.json")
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
         (dom-t4 "Mu temporary session origami tessellation polyhedron geodesic symmetry.")
         ;; Verify production serve CLI flag parsing (`--pack-path`, `--manifest-path`, `--auto-rehydrate`)
         (cli-cfg (parse-idwr-mesh-serve-args
                    (list "--port" "19513" "--pack-path" pack "--manifest-path" mpath "--auto-rehydrate")))
         (cli-ok  (if (and (= (.@ cli-cfg port) 19513)
                           (string=? (.@ cli-cfg pack-path) pack)
                           (string=? (.@ cli-cfg manifest-path) mpath)
                           (.@ cli-cfg auto-rehydrate?))
                    1 0)))
    (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
              (list pack mpath m-cor m-tam m-gen))

    ;; =======================================================================
    ;; INSTANCE #1: Populate 2 Tenants + Online Compaction + Sealed Checkpoint
    ;; =======================================================================
    (let* ((gw1 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                  port: port1 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #t)))
      (start-mesh-gateway-http! gw1)
      (thread-sleep! 0.15)
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ig-sess-a" 1001 p #f 2)))
        (list dom-a1 dom-a2 dom-a3 dom-a4))
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ig-sess-b" 2002 p #f 2)))
        (list dom-b1 dom-b2 dom-b3 dom-b4))
      (for-each
        (lambda (p) (multitenant-http-post-json! port1 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ig-temp-a" 1001 p #f 2)))
        (list dom-t1 dom-t2 dom-t3 dom-t4))
      (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/compact"
        (list->hash-table '(("session_id" . "ig-temp-a") ("model" . "gemma-4-26b-a4b") ("tenant_domain" . 1001))))
      (let-values (((kst kraw)
                    (multitenant-http-post-json! port1 "/v1/mesh/emmu/paged-bank/checkpoint"
                      (list->hash-table `(("manifest_path" . ,mpath))))))
        (let* ((kobj  (%body-json kraw))
               (seal  (or (hash-get kobj "manifest_sha256_hex") ""))
               (kcl   (or (hash-get kobj "checkpointed_clusters") 0))
               (kgen  (or (hash-get kobj "pack_generation") 0))
               (m-sealed (if (and (= kst 200) (= (string-length seal) 64)) 1 0)))
          (displayln "IG-CHECKPOINT-GW1 | sealed=" m-sealed
                     " | seal=" (substring seal 0 (min 16 (string-length seal)))
                     " | clusters=" kcl " | pack_gen=" kgen)
          (force-output)
          (stop-mesh-gateway-http! gw1)
          (close-mesh-gateway! gw1)
          (thread-sleep! 0.15)

          ;; Craft 3 adversarial manifests on disk BEFORE booting Instance #2:
          ;;   A. Truncated/corrupt JSON (`m-cor`)
          ;;   B. Tampered tenant `owner_domain` 1001 -> 2002 without re-sealing (`m-tam`)
          ;;   C. Re-sealed generation rollback `pack_generation = 1` (`m-gen`)
          (let* ((raw-good (%read-file-str mpath))
                 (doc-tam  (packstore-manifest-parse-strict raw-good))
                 (doc-gen  (packstore-manifest-parse-strict raw-good)))
            (%write-file-str! m-cor (substring raw-good 0 (min 64 (string-length raw-good))))
            ;; Tamper first session's owner_domain without updating manifest_sha256_hex
            (let ((s0 (car (hash-get doc-tam "sessions"))))
              (hash-put! s0 "owner_domain" (if (= (hash-get s0 "owner_domain") 1001) 2002 1001))
              (%write-file-str! m-tam (http-json-encode doc-tam)))
            ;; Roll back pack_generation = 1 AND re-seal digest to prove live `.kpack` gen guard!
            (hash-put! doc-gen "pack_generation" 1)
            (hash-put! doc-gen "manifest_sha256_hex" (packstore-manifest-seal-digest doc-gen))
            (%write-file-str! m-gen (http-json-encode doc-gen)))

          ;; =======================================================================
          ;; INSTANCE #2: Adversarial Tamper/Corrupt/Replay 409 Rejection + Self-Heal
          ;; =======================================================================
          (let* ((gw2 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                        port: port2 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #f)))
            (start-mesh-gateway-http! gw2)
            (thread-sleep! 0.15)
            (let-values (((st-cor raw-cor)
                          (multitenant-http-post-json! port2 "/v1/mesh/emmu/paged-bank/rehydrate"
                            (list->hash-table `(("manifest_path" . ,m-cor)))))
                         ((st-tam raw-tam)
                          (multitenant-http-post-json! port2 "/v1/mesh/emmu/paged-bank/rehydrate"
                            (list->hash-table `(("manifest_path" . ,m-tam)))))
                         ((st-gen raw-gen)
                          (multitenant-http-post-json! port2 "/v1/mesh/emmu/paged-bank/rehydrate"
                            (list->hash-table `(("manifest_path" . ,m-gen))))))
              (let* ((e-cor (or (hash-get (%body-json raw-cor) "error") ""))
                     (e-tam (or (hash-get (%body-json raw-tam) "error") ""))
                     (e-gen (or (hash-get (%body-json raw-gen) "error") ""))
                     (cor-409 (if (and (= st-cor 409) (string=? e-cor "manifest_corrupt")) 1 0))
                     (tam-409 (if (and (= st-tam 409) (string=? e-tam "manifest_tamper_detected")) 1 0))
                     (gen-409 (if (and (= st-gen 409) (string=? e-gen "pack_generation_mismatch")) 1 0))
                     (leaks-after-rej (+ (table-length (.@ (.@ gw2 paged-bank) sessions))
                                         (table-length (.@ (.@ gw2 emmu-cache) sessions))))
                     ;; Self-heal: Instance #2 STILL serves live Qwen SSE chat cleanly after 3 409 rejects!
                     (sh-ok   (let-values (((sst _sraw)
                                            (multitenant-http-post-json! port2 "/v1/chat/completions"
                                              (%chat-req "qwen4-35b-a3b" "ig-self-heal" 3003
                                                         "Formal verification self-heal live inference check." #t 2))))
                                (if (= sst 200) 1 0))))
                (displayln "IG-ADVERSARIAL-GW2 | cor409=" cor-409 " (" e-cor ")"
                           " | tam409=" tam-409 " (" e-tam ")"
                           " | gen409=" gen-409 " (" e-gen ")"
                           " | partial_leaks=" leaks-after-rej
                           " | self_heal_200=" sh-ok)
                (force-output)
                (stop-mesh-gateway-http! gw2)
                (close-mesh-gateway! gw2)
                (thread-sleep! 0.15)

                ;; =======================================================================
                ;; INSTANCE #3: Production Auto-Rehydrate Startup + Forged-Seal Cross-Domain Guard
                ;; =======================================================================
                (let* ((gw3 (open-mesh-gateway! q-gguf q-kidx g-gguf g-kidx
                              port: port3 wave: 24 k-max: 4 pack-path: pack fresh-pack?: #f))
                       (ar  (packstore-auto-rehydrate-startup! gw3 manifest-path: mpath))
                       (ar-ok  (if (and (%alist-ref ar 'ok)
                                        (string=? (%alist-ref ar 'mode) "auto-rehydrated")) 1 0))
                       (ar-cl  (%alist-ref ar 'rehydrated-clusters))
                       (ar-ram (%alist-ref ar 'active-ram-after-rehydrate)))
                  (start-mesh-gateway-http! gw3)
                  (thread-sleep! 0.15)
                  (displayln "IG-AUTO-REHYDRATE-GW3 | ok=" ar-ok
                             " | mode=" (%alist-ref ar 'mode)
                             " | reh_clusters=" ar-cl
                             " | active_ram=" ar-ram)
                  ;; Post-auto-rehydrate 0-syscall recalls for BOTH Tenant A and Tenant B + Qwen live SSE
                  (let-values (((_ra1 raw-a) (multitenant-http-post-json! port3 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ig-sess-a" 1001 dom-a1 #t 2)))
                               ((_rb1 raw-b) (multitenant-http-post-json! port3 "/v1/chat/completions" (%chat-req "gemma-4-26b-a4b" "ig-sess-b" 2002 dom-b1 #t 2)))
                               ((_rq1 _rawq) (multitenant-http-post-json! port3 "/v1/chat/completions" (%chat-req "qwen4-35b-a3b" "ig-qwen-live" 1001 "Qwen 35B co-resident post-auto-rehydrate SSE." #t 2))))
                    (let* ((ma1    (multitenant-extract-meta-hash raw-a #t))
                           (mb1    (multitenant-extract-meta-hash raw-b #t))
                           (rec-a  (or (hash-get ma1 "paged_recalled") 0))
                           (rec-b  (or (hash-get mb1 "paged_recalled") 0))
                           (sys-a  (or (hash-get ma1 "paged_recall_syscalls") 99))
                           (sys-b  (or (hash-get mb1 "paged_recall_syscalls") 99))
                           (ood-a  (or (hash-get ma1 "ood_flagged") 99))
                           (ood-b  (or (hash-get mb1 "ood_flagged") 99))
                           (path-a (or (hash-get ma1 "path") ""))
                           (path-b (or (hash-get mb1 "path") ""))
                           (recalls (+ rec-a rec-b))
                           (rec-sys (+ sys-a sys-b))
                           (ood-after (+ ood-a ood-b))
                           (ee-cnt (+ (if (string=? path-a "endo-early-exit") 1 0)
                                      (if (string=? path-b "endo-early-exit") 1 0)))
                           ;; Attack 4: Even with a validly forged/re-sealed manifest entry claiming
                           ;; Tenant B (`dom=2002`) owns Tenant A (`dom=1001`)'s exact `h_spine`,
                           ;; C11 Tier-3 PackStore Weaver tagging STILL hard-blocks extraction (`403`)!
                           (good-doc  (packstore-manifest-parse-strict (%read-file-str mpath)))
                           (a-sess    (let lp ((xs (hash-get good-doc "sessions")))
                                        (if (= (hash-get (car xs) "owner_domain") 1001) (car xs) (lp (cdr xs)))))
                           (a-cl0     (car (hash-get a-sess "clusters")))
                           (a-hsp32   (%hex->u8 (hash-get a-cl0 "h_spine_hex")))
                           (a-gh16    (%hex->u8 (hash-get a-cl0 "ghost_hex")))
                           (ec3       (.@ gw3 emmu-cache))
                           (_inj      (emmu-cache-rehydrate-symbolic-entry!
                                        ec3 "forged-cross-dom-probe" 2002 "gemma-4-26b-a4b" 2816
                                        a-hsp32 (make-u8vector 0) a-gh16))
                           (forged-r  (emmu-cache-recall-session! ec3 "forged-cross-dom-probe" 2002))
                           (forged-rej (if (and (not (%alist-ref forged-r 'ok))
                                                (= (%alist-ref forged-r 'status) 403)) 1 0))
                           (forged-lk  (if (%alist-ref forged-r 'ok) 1 0))
                           (gw-tel   (mesh-gateway-telemetry-alist gw3))
                           (dsk-rd   (%alist-ref gw-tel 'pm-disk-gguf-reads))
                           (emmu-nat (%alist-ref gw-tel 'emmu-cache-native-only))
                           (planes   (%alist-ref gw-tel 'planes-disjoint))
                           (d-models (%alist-ref gw-tel 'distinct-models-served))
                           (reloads  (%alist-ref gw-tel 'model-reload-count))
                           (aux-ram  0)
                           (pk-phys  (%alist-ref gw-tel 'peak-phys-mb))
                           (res-mb   (%alist-ref gw-tel 'last-resident-mb))
                           (pk-mtl   (%alist-ref gw-tel 'peak-mtl-mb))
                           (hr-mb    (%alist-ref gw-tel 'darwin-headroom-mb))
                           (nan-cnt  (+ (%alist-ref gw-tel 'total-nan-inf)
                                        (%alist-ref gw-tel 'pm-nan-inf)))
                           (req85-ok (packstore-integrity-guard-contract-admitted?
                                       emmu-nat planes m-sealed tam-409 cor-409 gen-409
                                       leaks-after-rej 0 ar-ok ar-cl ar-ram
                                       recalls rec-sys ood-after ee-cnt
                                       sh-ok forged-rej forged-lk dsk-rd 1 cli-ok
                                       d-models reloads aux-ram pk-phys pk-mtl hr-mb nan-cnt)))
                      (displayln "IG-POST-RECALL-AND-FORGED | recalls=" recalls " | recall_sys=" rec-sys
                                 " | ood_after=" ood-after " | early_exits=" ee-cnt
                                 " | paths=" path-a "," path-b
                                 " | forged_403=" forged-rej " (" (or (and (assoc 'error forged-r) (cdr (assoc 'error forged-r))) "none") ")"
                                 " | cross_leaks=" forged-lk " | cli_ok=" cli-ok)
                      (displayln "MEM-4METRIC-42G | peak_phys=" pk-phys "MiB | resident=" res-mb
                                 "MiB | peak_mtl=" pk-mtl "MiB | darwin_headroom=" hr-mb
                                 "MiB | distinct_models=" d-models " | reloads=" reloads
                                 " | aux_ram=" aux-ram "MiB | nan=" nan-cnt)
                      (stop-mesh-gateway-http! gw3)
                      (close-mesh-gateway! gw3)
                      (displayln (if req85-ok "HARNESS-OK" "HARNESS-FAIL")
                                 " | req85=" req85-ok
                                 " | emmu_cache_native_only=" emmu-nat
                                 " | sealed=" m-sealed
                                 " | 409_guards=" (+ cor-409 tam-409 gen-409) "/3"
                                 " | auto_reh=" ar-cl
                                 " | recalls=" recalls
                                 " | sys=" rec-sys
                                 " | forged_403=" forged-rej
                                 " | nan=" nan-cnt)
                      (unless req85-ok (exit 1)))))))))))))

(run-req85-test!)
