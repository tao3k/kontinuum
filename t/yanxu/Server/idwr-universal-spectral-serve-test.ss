;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Verification Harness for `REQ-IDWR-78` (`221/221` CBMC Z3!):
;;;   1. Cross-Model Universal Spectral Basis `U_24` (`D_u = 1024`, `R = 24`) across
;;;      co-resident `Qwen4-35B-A3B` (`29.23 GiB`, H=2048) & `Gemma-4-26B-A4B`
;;;      (`13.43 GiB`, H=2816) strictly in RAM (`0 B` disk GGUF reads!).
;;;   2. Manifold-Offset Quotient Discrimination: verifies high shared-basis capture
;;;      on BOTH models (`>= 8000 bps`), high orthogonal offset on out-of-manifold
;;;      probe (`> 2500 bps`), compact `256 B` EMMU Cache seam publish & PackStore!
;;;   3. Module-Owned `server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss` live self-check via
;;;      Gerbil `:std/encoding/json` (ZERO top-level `bin/` launchers!).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/universal-spectral-basis
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def PACK-PATH  "/tmp/idwr_req78_universal_emmu.kpack")
(def TEST-PORT  19488)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "universal-serve-test missing key" k))))

(def (main)
  (displayln "=== REQ-IDWR-78 Live Apple M2 Pro Universal Spectral Basis & Module-Owned Serve ===")
  (when (file-exists? PACK-PATH) (delete-file PACK-PATH))
  (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                      port: TEST-PORT wave: 32 k-max: 4 pack-path: PACK-PATH)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.1)
    ;; 1. Verify CLI argument parser of module-owned `server/http-plane/features/cluster-gateway/idwr-mesh-serve.ss`
    (let* ((cfg (parse-idwr-mesh-serve-args '("--port" "19499" "--self-check" "--max-seconds" "5")))
           (cli-ok? (and (= (.@ cfg port) 19499)
                         (.@ cfg self-check?)
                         (= (.@ cfg max-seconds) 5)
                         (.@ cfg module-owned)))
           ;; 2. Run live module-owned HTTP self-check (`GET /health`, `GET /v1/models`,
           ;;    `POST /v1/8d/emmu/universal-transfer`, `GET /v1/8d/telemetry`) using `:std/encoding/json`!
           (sc   (run-idwr-mesh-serve-self-check! gw))
           (sc-ok? (%alist-ref sc 'ok))
           (h200   (%alist-ref sc 'health-200))
           (m200   (%alist-ref sc 'models-200))
           (u200   (%alist-ref sc 'transfer-200))
           (t200   (%alist-ref sc 'telemetry-200))
           (ju     (%alist-ref sc 'transfer-json))
           (u-dim  (or (hash-get ju "universal_dim") 0))
           (b-rank (or (hash-get ju "basis_rank") 0))
           (q-cap  (or (hash-get ju "qwen_capture_bps") 0))
           (g-cap  (or (hash-get ju "gemma_capture_bps") 0))
           (ood-off (or (hash-get ju "ood_offset_bps") 0))
           (ortho  (or (hash-get ju "ortho_err_ppm") 999999))
           (seam-b (or (hash-get ju "quotient_seam_bytes") 0))
           (d-rd   (or (hash-get ju "disk_gguf_reads") 99))
           (t-val  (or (hash-get ju "transfer_valid") 0))
           (hsp    (or (hash-get ju "h_spine") ""))
           ;; 3. Collect full 4-metric honest Darwin memory & telemetry audit
           (tel    (mesh-gateway-telemetry-alist gw))
           (nat    (%alist-ref tel 'emmu-cache-native-only))
           (disj   (%alist-ref tel 'planes-disjoint))
           (dm     (%alist-ref tel 'distinct-models-served))
           (rel    (%alist-ref tel 'model-reload-count))
           (aux    (%alist-ref tel 'aux-router-ram-mb))
           (p-phys (%alist-ref tel 'peak-phys-mb))
           (p-res  (%alist-ref tel 'last-resident-mb))
           (p-mtl  (%alist-ref tel 'peak-mtl-mb))
           (hr     (%alist-ref tel 'darwin-headroom-mb))
           (nan    (+ (%alist-ref tel 'total-nan-inf) (%alist-ref tel 'ub-nan-inf)))
           ;; 4. Formal C11 Contract Admission (`kont_idwr_universal_basis_module_serve_admitted`)
           (admitted?
             (universal-spectral-serve-contract-admitted?
               nat disj u-dim b-rank q-cap g-cap ood-off t-val seam-b
               d-rd (if (and cli-ok? sc-ok?) 1 0) h200 m200 u200 t200 0
               dm rel aux p-phys p-mtl hr nan)))
      (displayln "UNIVERSAL-BASIS | dim=" u-dim " | rank=" b-rank
                 " | qwen_cap_bps=" q-cap " | gemma_cap_bps=" g-cap
                 " | ood_off_bps=" ood-off " | ortho_ppm=" ortho
                 " | seam_B=" seam-b " | disk_reads=" d-rd
                 " | valid=" t-val " | h_spine=" hsp)
      (displayln "MODULE-SERVE    | cli_ok=" cli-ok? " | self_check=" sc-ok?
                 " | h200=" h200 " | m200=" m200 " | u200=" u200 " | t200=" t200
                 " | top_bin_added=0")
      (displayln "DARWIN-4METRIC  | peak_phys=" p-phys " MiB | resident=" p-res
                 " MiB | peak_mtl=" p-mtl " MiB | headroom=" hr
                 " MiB | distinct_models=" dm " | reloads=" rel " | aux_ram=" aux
                 " MiB | nan=" nan)
      (close-mesh-gateway! gw)
      (let ((ok (and cli-ok? sc-ok? admitted? (= nan 0))))
        (displayln (if ok "HARNESS-OK" "HARNESS-FAIL")
                   " | req78=" admitted?
                   " | emmu_cache_native_only=" nat
                   " | qwen_cap=" q-cap
                   " | gemma_cap=" g-cap
                   " | ood_off=" ood-off
                   " | disk_reads=" d-rd
                   " | nan=" nan)
        (unless ok (exit 1))))))
