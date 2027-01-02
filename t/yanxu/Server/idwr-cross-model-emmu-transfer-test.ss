;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Verification Harness for `REQ-IDWR-79`
;;; (`224/224` CBMC Z3 Mutant Milestone / 26th Verified IDWR SysML v2 Package!):
;;;   1. Boots live co-resident `42.66 GiB` dual-model Pure Native EMMU Cache
;;;      gateway (`Qwen4-35B-A3B` 29.23 GiB H=2048 + `Gemma-4-26B-A4B` 13.43 GiB H=2816);
;;;   2. Invokes `POST /v1/mesh/emmu/cross-model-transfer` over real HTTP/1.1
;;;      using Gerbil `:std/encoding/json` (ZERO `string-append` JSON!);
;;;   3. Verifies:
;;;      - Cold `Gemma-4-26B` anchored on Domain A flags novel Domain B as OOD
;;;        (`gemma_ood_before > 0`),
;;;      - Zero-disk-I/O `Qwen4-35B` -> `U_24` (`D_u=1024`, `256 B` seam) ->
;;;        `Gemma-4-26B` warm-start drops `gemma_ood_after == 0`, unlocks Early-Exit,
;;;        strictly lowers escape energy, AND preserves Domain A (`domain_a_retain_ood == 0`),
;;;      - Verifier-reject DRed + 0-syscall PackStore rollback drill restores
;;;        exact pre-transfer `h_spine` and purges tainted Domain B (`rollback_reverts_ood == 1`);
;;;   4. Verifies `GET /v1/8d/telemetry` native JSON + C11 contract `REQ-IDWR-79`!

(import :std/encoding/json
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cross-model-emmu-transfer)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PACK  "/tmp/idwr_req79_cross_transfer.kpack")
(def TEST-PORT  19490)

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

(def (main)
  (let ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                port: TEST-PORT wave: 24 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.15)
    (let* ((req-obj (list->hash-table
                      '(("session_id"      . "gemma-target-req79")
                        ("tenant_domain"   . 1001)
                        ("domain_a_prompt" . "Apple Metal unified Darwin memory cache.")
                        ("domain_b_prompt" . "Byzantine Raft formal Z3 proof.")
                        ("verify_rollback" . #t))))
           (resp-raw (%http-req TEST-PORT "POST" "/v1/mesh/emmu/cross-model-transfer" req-obj))
           (resp-200 (if (http-str-find-sub resp-raw "200 OK" 0) 1 0))
           (robj     (http-json-parse (%extract-body resp-raw)))
           (tel-raw  (%http-req TEST-PORT "GET" "/v1/8d/telemetry" #f))
           (tel-200  (if (http-str-find-sub tel-raw "200 OK" 0) 1 0))
           (tobj     (http-json-parse (%extract-body tel-raw)))
           (t        (mesh-gateway-telemetry-alist gw))
           (ood-b    (http-json-extract-int robj "gemma_ood_before" 0))
           (ood-a    (http-json-extract-int robj "gemma_ood_after" 99))
           (dom-a-r  (http-json-extract-int robj "domain_a_retain_ood" 99))
           (ee-unl   (http-json-extract-int robj "early_exit_unlocked" 0))
           (esc-b    (http-json-extract-int robj "escape_before_milli" 0))
           (esc-a    (http-json-extract-int robj "escape_after_milli" 9999))
           (u24-qc   (http-json-extract-int robj "u24_qwen_capture_bps" 0))
           (u24-gc   (http-json-extract-int robj "u24_gemma_capture_bps" 0))
           (u24-oo   (http-json-extract-int robj "u24_ood_offset_bps" 0))
           (seam-b   (http-json-extract-int robj "quotient_seam_bytes" 0))
           (dk-rd    (http-json-extract-int robj "disk_gguf_reads" 99))
           (ct-lay   (http-json-extract-int robj "cold_tail_layers" 99))
           (rb-ok    (http-json-extract-int robj "rollback_ok" 0))
           (rb-sys   (http-json-extract-int robj "rollback_syscalls" 99))
           (rb-rev   (http-json-extract-int robj "rollback_reverts_ood" 0))
           (tel-runs (http-json-extract-int tobj "cross_model_transfer_runs" 0))
           (native-j (if (and (= resp-200 1) (= tel-200 1) (>= tel-runs 1)) 1 0))
           (phys     (%alist-ref t 'peak-phys-mb))
           (resm     (%alist-ref t 'last-resident-mb))
           (mtl      (%alist-ref t 'peak-mtl-mb))
           (hr       (%alist-ref t 'darwin-headroom-mb))
           (dm       (%alist-ref t 'distinct-models-served))
           (reloads  (%alist-ref t 'model-reload-count))
           (aux      (%alist-ref t 'aux-router-ram-mb))
           (nan-tot  (+ (%alist-ref t 'total-nan-inf) (%alist-ref t 'cm-nan-inf)))
           (adm?     (cross-model-emmu-transfer-contract-admitted?
                       (%alist-ref t 'emmu-cache-native-only)
                       (%alist-ref t 'planes-disjoint)
                       ood-b ood-a dom-a-r ee-unl esc-b esc-a
                       u24-qc u24-gc u24-oo seam-b
                       dk-rd ct-lay rb-ok rb-sys rb-rev native-j
                       dm reloads aux phys mtl hr nan-tot)))
      (display (string-append
                 "CROSS-MODEL-TRANSFER | ood_before=" (number->string ood-b)
                 " | ood_after=" (number->string ood-a)
                 " | dom_a_retain=" (number->string dom-a-r)
                 " | early_exit=" (number->string ee-unl)
                 " | esc_milli=" (number->string esc-b) "->" (number->string esc-a)
                 " | u24_qcap=" (number->string u24-qc)
                 " | u24_gcap=" (number->string u24-gc)
                 " | u24_ood_off=" (number->string u24-oo)
                 " | disk_reads=" (number->string dk-rd)
                 " | rb_ok=" (number->string rb-ok)
                 " | rb_sys=" (number->string rb-sys)
                 " | rb_rev=" (number->string rb-rev)
                 " | h_anchor=" (http-json-extract-str robj "h_spine_anchor" "")
                 " | h_qwen=" (http-json-extract-str robj "h_spine_qwen" "")
                 " | h_xfer=" (http-json-extract-str robj "h_spine_transferred" "") "\n"))
      (display (string-append
                 "MEM-4METRIC-42G | peak_phys=" (number->string phys) "MiB"
                 " | resident=" (number->string resm) "MiB"
                 " | peak_mtl=" (number->string mtl) "MiB"
                 " | darwin_headroom=" (number->string hr) "MiB"
                 " | reloads=" (number->string reloads)
                 " | aux_ram=" (number->string aux) "MiB"
                 " | nan=" (number->string nan-tot) "\n"))
      (display (string-append
                 "HARNESS-OK | req79=" (if adm? "#t" "#f")
                 " | emmu_cache_native_only=" (number->string (%alist-ref t 'emmu-cache-native-only))
                 " | ood_drop=" (number->string ood-b) "->" (number->string ood-a)
                 " | rb_ok=" (number->string rb-ok)
                 " | disk_reads=" (number->string dk-rd)
                 " | nan=" (number->string nan-tot) "\n"))
      (close-mesh-gateway! gw)
      (unless adm? (error "REQ-IDWR-79 cross-model EMMU transfer contract failed")))))

(main)
