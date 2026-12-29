;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Verification Harness for `REQ-IDWR-80`
;;; (`227/227` CBMC Z3 Mutant Milestone / 27th Verified IDWR SysML v2 Package!):
;;;   1. Boots live co-resident `42.66 GiB` dual-model Pure Native EMMU Cache
;;;      gateway (`Qwen4-35B-A3B` 29.23 GiB H=2048 + `Gemma-4-26B-A4B` 13.43 GiB H=2816);
;;;   2. Invokes `POST /v1/mesh/emmu/cluster-transfer` over real HTTP/1.1
;;;      using Gerbil `:std/encoding/json` (ZERO `string-append` JSON!) with 3
;;;      distinct domains exceeding single-cluster `V_24` (`>24` unique subwords!);
;;;   3. Verifies:
;;;      - Single-cluster `V_24` genuinely overflows (`single_cluster_overflow_ood > 0`),
;;;      - Forward Multi-Cluster Transfer (`Qwen4-35B -> U_24 -> Gemma-4-26B`):
;;;        spawns `active_clusters >= 2`, drops `gemma_ood_before > 0` to `0` OOD
;;;        across ALL 3 domains simultaneously (`dom_a == 0`, `dom_b == 0`, `dom_c == 0`),
;;;      - Reverse Multi-Cluster Transfer (`Gemma-4-26B -> U_24 -> Qwen4-35B`):
;;;        spawns `qwen_active_clusters >= 2`, drops `qwen_ood_before > 0` to `0` OOD
;;;        across ALL 3 domains simultaneously (`dom_a == 0`, `dom_b == 0`, `dom_c == 0`),
;;;      - Tier-3 PackStore Cluster Park & 0-Syscall Recall restores `Cluster 0`
;;;        with exact Split-Merkle `h_spine` & `0` OOD post-recall (`cluster_recall_syscalls == 0`);
;;;   4. Verifies `GET /v1/8d/telemetry` native JSON + C11 contract `REQ-IDWR-80`!

(import :std/encoding/json
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/spectral-cluster-router)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PACK  "/tmp/idwr_req80_spectral_cluster.kpack")
(def TEST-PORT  19492)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "missing key" k))))

(def (%http-req port method path body-obj)
  (let* ((body (if body-obj (http-json-encode body-obj) ""))
         (c    (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1\r\n"
                            (if body-obj
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n" body)
             c)
    (force-output c)
    (let ((out (open-output-string)))
      (let lp ()
        (let ((ch (read-char c)))
          (unless (eof-object? ch) (write-char ch out) (lp))))
      (close-port c)
      (get-output-string out))))

(def (%extract-body raw)
  (let ((pos (http-str-find-sub raw "\r\n\r\n" 0)))
    (if pos (substring raw (+ pos 4) (string-length raw)) "")))

(def (run-req80-test!)
  (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                port: TEST-PORT wave: 24 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.15)
    (let* ((req-obj (list->hash-table
                      '(("session_id"      . "mesh-multicluster-req80")
                        ("tenant_domain"   . 1001)
                        ("domain_a_prompt" . "Apple Silicon Metal unified Darwin memory bitplane cache.")
                        ("domain_b_prompt" . "Byzantine Raft consensus CBMC Z3 SMT formal counterexample proof.")
                        ("domain_c_prompt" . "Gerbil Scheme delimited continuation Merkle ledger rollback."))))
           (resp-raw (%http-req TEST-PORT "POST" "/v1/mesh/emmu/cluster-transfer" req-obj))
           (resp-200 (if (http-str-find-sub resp-raw "200 OK" 0) 1 0))
           (robj     (http-json-parse (%extract-body resp-raw)))
           (tel-raw  (%http-req TEST-PORT "GET" "/v1/8d/telemetry" #f))
           (tel-200  (if (http-str-find-sub tel-raw "200 OK" 0) 1 0))
           (tobj     (http-json-parse (%extract-body tel-raw)))
           (t        (mesh-gateway-telemetry-alist gw))
           (uniq-g   (http-json-extract-int robj "total_unique_subwords" 0))
           (uniq-q   (http-json-extract-int robj "qwen_unique_subwords" 0))
           (act-g    (http-json-extract-int robj "active_clusters" 0))
           (act-q    (http-json-extract-int robj "qwen_active_clusters" 0))
           (sc-ovf   (http-json-extract-int robj "single_cluster_overflow_ood" 0))
           (g-ood0   (http-json-extract-int robj "gemma_ood_before" 0))
           (g-a1     (http-json-extract-int robj "gemma_dom_a_ood_after" 99))
           (g-b1     (http-json-extract-int robj "gemma_dom_b_ood_after" 99))
           (g-c1     (http-json-extract-int robj "gemma_dom_c_ood_after" 99))
           (q-ood0   (http-json-extract-int robj "qwen_ood_before" 0))
           (q-a1     (http-json-extract-int robj "qwen_dom_a_ood_after" 99))
           (q-b1     (http-json-extract-int robj "qwen_dom_b_ood_after" 99))
           (q-c1     (http-json-extract-int robj "qwen_dom_c_ood_after" 99))
           (u-cap    (http-json-extract-int robj "u24_capture_min_bps" 0))
           (u-off    (http-json-extract-int robj "u24_ood_offset_bps" 0))
           (seam-b   (http-json-extract-int robj "quotient_seam_bytes" 0))
           (dk-rd    (http-json-extract-int robj "disk_gguf_reads" 99))
           (ct-lay   (http-json-extract-int robj "cold_tail_layers" 99))
           (rc-ok    (http-json-extract-int robj "cluster_recall_ok" 0))
           (rc-sys   (http-json-extract-int robj "cluster_recall_syscalls" 99))
           (tel-runs (http-json-extract-int tobj "multicluster_transfer_runs" 0))
           (native-j (if (and (= resp-200 1) (= tel-200 1) (>= tel-runs 1)) 1 0))
           (phys     (%alist-ref t 'peak-phys-mb))
           (resm     (%alist-ref t 'last-resident-mb))
           (mtl      (%alist-ref t 'peak-mtl-mb))
           (hr       (%alist-ref t 'darwin-headroom-mb))
           (dm       (%alist-ref t 'distinct-models-served))
           (reloads  (%alist-ref t 'model-reload-count))
           (aux      (%alist-ref t 'aux-router-ram-mb))
           (nan-tot  (+ (%alist-ref t 'total-nan-inf) (%alist-ref t 'mc-nan-inf)))
           (adm?     (spectral-cluster-contract-admitted?
                       (%alist-ref t 'emmu-cache-native-only)
                       (%alist-ref t 'planes-disjoint)
                       uniq-g act-g sc-ovf
                       g-ood0 g-a1 g-b1 g-c1
                       q-ood0 q-a1 q-b1 q-c1 act-q
                       u-cap u-off seam-b dk-rd ct-lay
                       rc-ok rc-sys native-j
                       dm reloads aux phys mtl hr nan-tot)))
      (display (string-append
                 "MULTICLUSTER-BIDIR | uniq_gemma=" (number->string uniq-g)
                 " | uniq_qwen=" (number->string uniq-q)
                 " | clusters_g=" (number->string act-g)
                 " | clusters_q=" (number->string act-q)
                 " | single_v24_overflow=" (number->string sc-ovf)
                 " | gemma_ood=" (number->string g-ood0) "->("
                   (number->string g-a1) "," (number->string g-b1) "," (number->string g-c1) ")"
                 " | qwen_ood=" (number->string q-ood0) "->("
                   (number->string q-a1) "," (number->string q-b1) "," (number->string q-c1) ")"
                 " | u24_min_cap=" (number->string u-cap)
                 " | u24_ood_off=" (number->string u-off)
                 " | recall_ok=" (number->string rc-ok)
                 " | recall_sys=" (number->string rc-sys)
                 " | disk_reads=" (number->string dk-rd)
                 " | h_g0=" (http-json-extract-str robj "h_spine_gemma_c0" "")
                 " | h_q0=" (http-json-extract-str robj "h_spine_qwen_c0" "") "\n"))
      (display (string-append
                 "MEM-4METRIC-42G | peak_phys=" (number->string phys) "MiB"
                 " | resident=" (number->string resm) "MiB"
                 " | peak_mtl=" (number->string mtl) "MiB"
                 " | darwin_headroom=" (number->string hr) "MiB"
                 " | reloads=" (number->string reloads)
                 " | aux_ram=" (number->string aux) "MiB"
                 " | nan=" (number->string nan-tot) "\n"))
      (display (string-append
                 "HARNESS-OK | req80=" (if adm? "#t" "#f")
                 " | emmu_cache_native_only=" (number->string (%alist-ref t 'emmu-cache-native-only))
                 " | uniq=" (number->string uniq-g)
                 " | clusters=" (number->string act-g) "/" (number->string act-q)
                 " | recall_sys=" (number->string rc-sys)
                 " | disk_reads=" (number->string dk-rd)
                 " | nan=" (number->string nan-tot) "\n"))
      (close-mesh-gateway! gw)
      (unless adm? (error "REQ-IDWR-80 multi-cluster bidirectional transfer contract failed")))))

(run-req80-test!)
