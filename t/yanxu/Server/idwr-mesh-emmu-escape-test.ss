;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro End-to-End Harness (`REQ-IDWR-75`, 212-Mutant Milestone!):
;;;   EMMU Escape Velocity Orchestrator × Causal Firewall Quarantine & Recovery
;;;   Circuit-Breaker × 5D 16 KiB Bit-Plane Zero-Recompute Progressive Upgrade
;;;   inside live 42.66 GiB Dual-Model (Qwen4-35B + Gemma-4-26B) Serving Gateway.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-emmu-escape)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PORT  19475)
(def TEST-PACK  "/tmp/idwr_req75_emmu_escape.kpack")

(def (%str-has? hay sub)
  (let ((hn (string-length hay)) (sn (string-length sub)))
    (let lp ((i 0))
      (cond ((> (+ i sn) hn) #f)
            ((string=? (substring hay i (+ i sn)) sub) #t)
            (else (lp (+ i 1)))))))

(def (%http-req port method path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (display (string-append method " " path " HTTP/1.1\r\n"
                            "Host: 127.0.0.1:" (number->string port) "\r\n"
                            (if (> (string-length body) 0)
                              (string-append "Content-Type: application/json\r\nContent-Length: "
                                             (number->string (string-length body)) "\r\n")
                              "")
                            "Connection: close\r\n\r\n"
                            body)
             p)
    (force-output p)
    (let ((out (open-output-string)))
      (let lp ()
        (let ((c (read-char p)))
          (unless (eof-object? c)
            (write-char c out)
            (lp))))
      (close-port p)
      (get-output-string out))))

(def (main)
  (displayln "=== REQ-IDWR-75: EMMU Escape Velocity × Causal Firewall × 5D Bit-Plane (42.66 GiB Dual-Model) ===")
  (let* ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                       port: TEST-PORT wave: 32 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.05)
    (let* (;; 1. Seed live Qwen4-35B session in Pure Native EMMU Cache
           (t1 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"esc-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"SysML CBMC Z3 formal proof.\"}]}"))
           ;; 2. Execute Native EMMU Escape Velocity Turn (Ghost NEON + Super32 NEON + Plane B + Plane A!)
           (r-esc (%http-req TEST-PORT "POST" "/v1/8d/emmu/escape"
                    "{\"session_id\":\"esc-s1\",\"tenant_domain\":1001}"))
           ;; 3. Causal Firewall Quarantine Trip -> Fail-Closed Exact0ULP -> Authorized Reset Recovery!
           (r-fw (%http-req TEST-PORT "POST" "/v1/8d/emmu/firewall-drill"
                   "{\"session_id\":\"esc-s1\",\"tenant_domain\":1001}"))
           ;; 4. 5D 16 KiB Bit-Plane Zero-Recompute Progressive Precision Upgrade on live Gemma-4 Q4_0!
           (r-bp (%http-req TEST-PORT "POST" "/v1/8d/emmu/bitplane-upgrade"
                   "{\"session_id\":\"esc-s1\",\"tenant_domain\":1001}"))
           ;; 5. Hot-Switch SSE to Gemma-4-26B-A4B (42.66 GiB co-resident, 0 reloads!)
           (t2 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 "{\"model\":\"gemma-4-26b-a4b\",\"session_id\":\"esc-g1\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Verify 5D Bit-Plane Gemma escape.\"}]}"))
           ;; 6. Telemetry Audit + C11 Contract Verification
           (tel (mesh-gateway-telemetry-alist gw))
           (ref (lambda (k) (cdr (assoc k tel))))
           (native-only (ref 'emmu-cache-native-only))
           (planes-disj (ref 'planes-disjoint))
           (esc-adm     (ref 'emmu-esc-admitted))
           (esc-met     (ref 'emmu-esc-velocity-met))
           (esc-eff     (ref 'emmu-esc-eff-tok-s))
           (esc-gh      (ref 'emmu-esc-ghost-hit))
           (esc-prun    (ref 'emmu-esc-s32-pruned))
           (esc-pbps    (ref 'emmu-esc-prefill-saved-bps))
           (fw-qt       (ref 'emmu-fw-quarantined-tripped))
           (fw-qf       (ref 'emmu-fw-q-eff-fast))
           (fw-qpb      (ref 'emmu-fw-q-plane-b))
           (fw-rst      (ref 'emmu-fw-reset-ok))
           (fw-rf       (ref 'emmu-fw-recovered-fast))
           (fw-re       (ref 'emmu-fw-recovered-escape))
           (bp-rec      (ref 'emmu-bp-recompute-ops))
           (bp-ppm      (ref 'emmu-bp-parity-ppm))
           (bp-anon     (ref 'emmu-bp-anon-bytes))
           (dist-m      (ref 'distinct-models-served))
           (reloads     (ref 'model-reload-count))
           (aux-ram     (ref 'aux-router-ram-mb))
           (peak-phys   (ref 'peak-phys-mb))
           (peak-mtl    (ref 'peak-mtl-mb))
           (last-res    (ref 'last-resident-mb))
           (darwin-hr   (ref 'darwin-headroom-mb))
           (nan-inf     (ref 'total-nan-inf))
           (admitted?   (mesh-emmu-escape-contract-admitted?
                          native-only planes-disj esc-adm esc-met esc-eff esc-gh esc-prun esc-pbps
                          fw-qt fw-qf fw-qpb fw-rst fw-rf fw-re
                          bp-rec bp-ppm bp-anon
                          dist-m reloads peak-phys peak-mtl darwin-hr)))
      (displayln "  [1] EMMU Escape Velocity : admitted=" esc-adm " | met=" esc-met
                 " | eff_tok_s=" esc-eff " | ghost_hit=" esc-gh
                 " | s32_pruned=" esc-prun " | prefill_saved_bps=" esc-pbps
                 " | esc_200=" (%str-has? r-esc "200 OK"))
      (displayln "  [2] Causal Firewall Drill: tripped=" fw-qt " | q_eff_fast=" fw-qf
                 " | q_plane_b=" fw-qpb " | reset_ok=" fw-rst
                 " | rec_fast=" fw-rf " | rec_escape=" fw-re
                 " | fw_200=" (%str-has? r-fw "200 OK"))
      (displayln "  [3] 5D Bit-Plane Gemma-4 : plane0_recompute=" bp-rec
                 " | parity_ppm=" bp-ppm " | anon_bytes=" bp-anon
                 " | bp_200=" (%str-has? r-bp "200 OK"))
      (displayln "  [4] 42.66 GiB 4-Metric   : distinct_models=" dist-m
                 " | gemma_sse_done=" (%str-has? t2 "data: [DONE]")
                 " | reloads=" reloads " | aux_ram=" aux-ram " MiB"
                 " | peak_phys=" peak-phys " MiB | resident=" last-res " MiB"
                 " | peak_mtl=" peak-mtl " MiB | darwin_headroom=" darwin-hr " MiB | nan=" nan-inf)
      (close-mesh-gateway! gw)
      (unless (and admitted?
                   (%str-has? t1 "200 OK")
                   (%str-has? t2 "data: [DONE]")
                   (%str-has? r-esc "200 OK")
                   (%str-has? r-fw "200 OK")
                   (%str-has? r-bp "200 OK")
                   (= nan-inf 0))
        (error "REQ-IDWR-75 contract check failed"))
      (displayln "HARNESS-OK | req75=#t | emmu_cache_native_only=1 | eff_tok_s=" esc-eff
                 " | fw_failclosed=1 | bp_ppm=" bp-ppm " | nan=0"))))
