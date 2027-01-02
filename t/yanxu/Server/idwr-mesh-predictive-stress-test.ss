;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Grand Certification Harness (`REQ-IDWR-77`, 218-Mutant!):
;;;   7D Kernel-Whitebox Epistemic Predictive Pager (`F_RDADVISE` / `MADV_WILLNEED`
;;;   + XNU `mincore()` + `MADV_FREE`) × Full-Stack 8D Pure Native EMMU Cache
;;;   4-Way Concurrent Multi-Hop Agent Stress on live `42.66 GiB` Dual-Model Gateway.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-predictive-stress)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PORT  19477)
(def TEST-PACK  "/tmp/idwr_req77_grand_stress.kpack")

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
  (displayln "=== REQ-IDWR-77: 7D Predictive Pager × Full-Stack 8D 4-Way Concurrent Agent Stress ===")
  (let* ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                       port: TEST-PORT wave: 32 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.05)
    ;; Seed one Qwen4 session before launching 4 simultaneous client workers!
    (let ((seed (%http-req TEST-PORT "POST" "/v1/chat/completions"
                  "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"grand-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"SysML CBMC Z3 formal proof.\"}]}")))
      (unless (%str-has? seed "200 OK") (error "seed failed"))
      ;; Launch 4 simultaneous workers hammering ALL 8D + Pure Native EMMU subsystems concurrently!
      (let* ((w1 (thread-start!
                   (make-thread
                     (lambda ()
                       (let* ((a (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                   "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"grand-s1\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"SysML CBMC Z3 formal proof.\"}]}"))
                              (b (%http-req TEST-PORT "POST" "/v1/8d/emmu/escape"
                                   "{\"session_id\":\"grand-s1\",\"tenant_domain\":1001}")))
                         (and (%str-has? a "data: [DONE]") (%str-has? b "\"escape_velocity_met\":1")))))))
             (w2 (thread-start!
                   (make-thread
                     (lambda ()
                       (let* ((a (%http-req TEST-PORT "POST" "/v1/chat/completions"
                                   "{\"model\":\"gemma-4-26b-a4b\",\"session_id\":\"grand-g1\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Verify concurrent Gemma 5D Bit-Plane.\"}]}"))
                              (b (%http-req TEST-PORT "POST" "/v1/8d/emmu/bitplane-upgrade"
                                   "{\"session_id\":\"grand-s1\",\"tenant_domain\":1001}")))
                         (and (%str-has? a "data: [DONE]") (%str-has? b "\"upgraded_parity_ppm\":0")))))))
             (w3 (thread-start!
                   (make-thread
                     (lambda ()
                       (let* ((a (%http-req TEST-PORT "POST" "/v1/8d/emmu/predictive-prefetch"
                                   "{\"model\":\"qwen4-35b-a3b\",\"prompt\":\"SysML CBMC Z3 formal proof.\"}"))
                              (b (%http-req TEST-PORT "POST" "/v1/8d/emmu/predictive-prefetch"
                                   "{\"model\":\"gemma-4-26b-a4b\",\"prompt\":\"Verify Gemma predictive lookahead.\"}"))
                              (c (%http-req TEST-PORT "POST" "/v1/8d/emmu/wormhole-route"
                                   "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"grand-s1\",\"tenant_domain\":1001,\"prompt\":\"SysML CBMC Z3 formal proof.\"}")))
                         (and (%str-has? a "200 OK") (%str-has? b "200 OK")
                              (%str-has? c "wormhole-attractor-loop")))))))
             (w4 (thread-start!
                   (make-thread
                     (lambda ()
                       (let* ((a (%http-req TEST-PORT "POST" "/v1/8d/emmu/super32-prune"
                                   "{\"session_id\":\"grand-s1\",\"tenant_domain\":1001}"))
                              (b (%http-req TEST-PORT "POST" "/v1/8d/emmu/escape"
                                   "{\"session_id\":\"grand-s1\",\"tenant_domain\":9999}"))
                              (c (%http-req TEST-PORT "GET" "/v1/8d/telemetry" "")))
                         (and (%str-has? a "\"neon_scalar_parity\":1")
                              (%str-has? b "403 Forbidden")
                              (%str-has? c "200 OK")))))))
             (ok1 (if (thread-join! w1) 1 0))
             (ok2 (if (thread-join! w2) 1 0))
             (ok3 (if (thread-join! w3) 1 0))
             (ok4 (if (thread-join! w4) 1 0))
             (conc-ok (+ ok1 ok2 ok3 ok4))
             (tel (mesh-gateway-telemetry-alist gw))
             (ref (lambda (k) (cdr (assoc k tel))))
             (native-only (ref 'emmu-cache-native-only))
             (planes-disj (ref 'planes-disjoint))
             (pred-calls  (ref 'pred-calls))
             (pred-exps   (ref 'pred-experts-total))
             (pred-mc     (ref 'pred-mincore-after-pct))
             (pred-evict  (ref 'pred-evicted-pages))
             (pred-anon   (ref 'pred-anon-bytes))
             (pred-pgsz   (ref 'pred-os-page-size))
             (esc-met     (ref 'emmu-esc-velocity-met))
             (bp-ppm      (ref 'emmu-bp-parity-ppm))
             (s32-par     (ref 'emmu-s32-neon-parity))
             (wh-cold     (ref 'wh-loop-cold-mmaps))
             (tenant-rej  (ref 'tenant-rejects))
             (dist-m      (ref 'distinct-models-served))
             (reloads     (ref 'model-reload-count))
             (aux-ram     (ref 'aux-router-ram-mb))
             (peak-phys   (ref 'peak-phys-mb))
             (peak-mtl    (ref 'peak-mtl-mb))
             (last-res    (ref 'last-resident-mb))
             (darwin-hr   (ref 'darwin-headroom-mb))
             (nan-inf     (+ (ref 'total-nan-inf) (ref 'wh-nan-inf) (ref 'pred-nan-inf)))
             (admitted?   (mesh-predictive-stress-contract-admitted?
                            native-only planes-disj pred-calls pred-exps pred-mc pred-evict pred-anon pred-pgsz
                            conc-ok esc-met bp-ppm s32-par wh-cold tenant-rej
                            dist-m reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
        (displayln "  [1] 7D Predictive Pager : calls=" pred-calls " | experts=" pred-exps
                   " | mincore_after=" pred-mc "% | evicted_16k_pages=" pred-evict
                   " | anon=" pred-anon " B | os_page=" pred-pgsz " B")
        (displayln "  [2] 4-Way Concurrent 8D : workers_ok=" conc-ok "/4 (w1=" ok1 " w2=" ok2 " w3=" ok3 " w4=" ok4 ")"
                   " | esc_met=" esc-met " | bp_ppm=" bp-ppm " | s32_par=" s32-par
                   " | wh_cold=" wh-cold " | tenant_403=" tenant-rej)
        (displayln "  [3] 42.66 GiB 4-Metric  : distinct_models=" dist-m
                   " | reloads=" reloads " | aux_ram=" aux-ram " MiB"
                   " | peak_phys=" peak-phys " MiB | resident=" last-res " MiB"
                   " | peak_mtl=" peak-mtl " MiB | darwin_headroom=" darwin-hr " MiB | nan=" nan-inf)
        (close-mesh-gateway! gw)
        (unless admitted? (error "REQ-IDWR-77 contract check failed"))
        (displayln "HARNESS-OK | req77=#t | emmu_cache_native_only=1 | conc_workers=" conc-ok
                   "/4 | pred_mincore=" pred-mc "% | evicted=" pred-evict " | nan=0")))))
