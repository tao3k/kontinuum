;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro End-to-End Harness (`REQ-IDWR-74`, 209-Mutant Milestone!):
;;;   Closed-Loop CEGAR Feedback × EMMU Super32 NEON Interval Pruning ×
;;;   Online V_24 Spectral Basis Absorption & Verifier DRed Rollback
;;;   inside live 42.66 GiB Dual-Model (Qwen4-35B + Gemma-4-26B) Serving Gateway.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/feedback)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PORT  19474)
(def TEST-PACK  "/tmp/idwr_req74_emmu_feedback.kpack")

(def (%str-has? hay sub)
  (let ((hn (string-length hay)) (sn (string-length sub)))
    (let lp ((i 0))
      (cond ((> (+ i sn) hn) #f)
            ((string=? (substring hay i (+ i sn)) sub) #t)
            (else (lp (+ i 1)))))))

(def (%json-int body key)
  (let* ((pat (string-append "\"" key "\":"))
         (hn (string-length body)) (pn (string-length pat)))
    (let lp ((i 0))
      (cond
       ((> (+ i pn) hn) -1)
       ((string=? (substring body i (+ i pn)) pat)
        (let num ((j (+ i pn)) (acc 0) (seen? #f))
          (if (>= j hn)
            (if seen? acc -1)
            (let ((c (string-ref body j)))
              (cond ((char-numeric? c) (num (+ j 1) (+ (* acc 10) (- (char->integer c) 48)) #t))
                    ((and (not seen?) (char=? c #\space)) (num (+ j 1) acc #f))
                    (else (if seen? acc -1)))))))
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
  (displayln "=== REQ-IDWR-74: Closed-Loop EMMU Cache Feedback × Super32 NEON × Online V_24 Absorption ===")
  (let* ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                       port: TEST-PORT wave: 32 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.05)
    (let* ((dom-a "SysML CBMC Z3 proof.")
           (dom-b "Baroque harpsichord glacier moraine.")
           (dom-c "Quantum photon lattice resonance.")
           ;; 1. Turn 1 (Domain A anchor on Qwen4-35B)
           (t1 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 (string-append "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"" dom-a "\"}]}")))
           ;; 2. Turn 2 (OOD Domain B on Qwen4-35B -> expect ood_before > 0!)
           (t2 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 (string-append "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"" dom-b "\"}]}")))
           (ood-before (%json-int t2 "ood_flagged"))
           ;; 3. Closed-Loop CEGAR Absorption (`verdict = "absorb"`) -> rebuild V_24 in RAM + PackStore checkpoint!
           (fb-abs (%http-req TEST-PORT "POST" "/v1/8d/emmu/feedback"
                     "{\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"verdict\":\"absorb\"}"))
           ;; 4. Cross-Tenant Rejection Probe (`tenant_domain = 9999` -> HTTP 403!)
           (fb-403 (%http-req TEST-PORT "POST" "/v1/8d/emmu/feedback"
                     "{\"session_id\":\"loop-s1\",\"tenant_domain\":9999,\"verdict\":\"absorb\"}"))
           ;; 5. Turn 3 (Exact repeat of Domain B after absorption -> expect ood_after == 0, Path B early-exit!)
           (t3 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 (string-append "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"" dom-b "\"}]}")))
           (ood-after (%json-int t3 "ood_flagged"))
           ;; 6. Turn 4 (Exact repeat of Domain A -> expect domain_a_retain_ood == 0, zero forgetting!)
           (t4 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 (string-append "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"" dom-a "\"}]}")))
           (dom-a-retain (%json-int t4 "ood_flagged"))
           ;; 7. Turn 5 (Speculative Domain C -> Verifier Reject -> DRed + Firewall Rollback + 0-syscall PackStore restore!)
           (t5 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 (string-append "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"" dom-c "\"}]}")))
           (fb-rej (%http-req TEST-PORT "POST" "/v1/8d/emmu/feedback"
                     "{\"session_id\":\"loop-s1\",\"tenant_domain\":1001,\"verdict\":\"reject\"}"))
           ;; 8. Columnar Super32 ARM64 NEON vs Scalar Interval Upper-Bound Pruning!
           (s32-res (%http-req TEST-PORT "POST" "/v1/8d/emmu/super32-prune"
                      "{\"session_id\":\"loop-s1\",\"tenant_domain\":1001}"))
           ;; 9. Gemma-4-26B Hot-Switch SSE (42.66 GiB co-residency, 0 reloads!)
           (t6 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 "{\"model\":\"gemma-4-26b-a4b\",\"session_id\":\"loop-g1\",\"tenant_domain\":1001,\"stream\":true,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"Verify co-resident Gemma EMMU.\"}]}"))
           ;; 10. Live Telemetry Audit
           (tel (mesh-gateway-telemetry-alist gw))
           (ref (lambda (k) (cdr (assoc k tel))))
           (native-only (ref 'emmu-cache-native-only))
           (planes-disj (ref 'planes-disjoint))
           (absorbs     (ref 'emmu-absorbs))
           (reject-rb   (ref 'emmu-reject-rollbacks))
           (dred-inv    (ref 'emmu-dred-invalidations))
           (fw-rb       (ref 'emmu-firewall-rollbacks))
           (rb-sys      (ref 'emmu-rollback-restore-syscalls))
           (tenant-rej  (ref 'tenant-rejects))
           (s32-par     (ref 'emmu-s32-neon-parity))
           (s32-pruned  (ref 'emmu-s32-last-pruned))
           (s32-slk     (ref 'emmu-s32-last-sink-local-kept))
           (s32-iso     (ref 'emmu-s32-last-iso-excluded))
           (dist-m      (ref 'distinct-models-served))
           (reloads     (ref 'model-reload-count))
           (aux-ram     (ref 'aux-router-ram-mb))
           (peak-phys   (ref 'peak-phys-mb))
           (peak-mtl    (ref 'peak-mtl-mb))
           (last-res    (ref 'last-resident-mb))
           (darwin-hr   (ref 'darwin-headroom-mb))
           (nan-inf     (ref 'total-nan-inf))
           (admitted?   (mesh-emmu-feedback-contract-admitted?
                          native-only planes-disj absorbs (max 0 ood-before) (max 0 ood-after)
                          (max 0 dom-a-retain) reject-rb dred-inv fw-rb rb-sys tenant-rej
                          s32-par s32-pruned s32-slk s32-iso
                          dist-m reloads aux-ram peak-phys peak-mtl darwin-hr)))
      (displayln "  [1] Online V_24 Absorb: ood_before=" ood-before " -> ood_after=" ood-after
                 " | domain_a_retain_ood=" dom-a-retain " | absorbs=" absorbs
                 " | abs_200=" (%str-has? fb-abs "200 OK") " | cross_tenant_403=" (%str-has? fb-403 "403 Forbidden"))
      (displayln "  [2] Verifier Reject Rollback: reject_rb=" reject-rb " | dred_inv=" dred-inv
                 " | fw_rb=" fw-rb " | restore_syscalls=" rb-sys
                 " | rej_200=" (%str-has? fb-rej "200 OK"))
      (displayln "  [3] Super32 ARM64 NEON Pruner: parity=" s32-par " | pruned=" s32-pruned
                 " | sink_local_kept=" s32-slk " | iso_excluded=" s32-iso
                 " | s32_200=" (%str-has? s32-res "200 OK"))
      (displayln "  [4] 42.66 GiB Dual-Model 4-Metric Audit: distinct_models=" dist-m
                 " | gemma_sse_done=" (%str-has? t6 "data: [DONE]")
                 " | reloads=" reloads " | aux_ram=" aux-ram " MiB"
                 " | peak_phys=" peak-phys " MiB | resident=" last-res " MiB"
                 " | peak_mtl=" peak-mtl " MiB | darwin_headroom=" darwin-hr " MiB | nan=" nan-inf)
      (close-mesh-gateway! gw)
      (unless (and admitted?
                   (%str-has? t1 "200 OK")
                   (%str-has? t2 "200 OK")
                   (%str-has? t3 "200 OK")
                   (%str-has? t4 "200 OK")
                   (%str-has? t5 "200 OK")
                   (%str-has? t6 "data: [DONE]")
                   (%str-has? fb-abs "200 OK")
                   (%str-has? fb-403 "403 Forbidden")
                   (%str-has? fb-rej "200 OK")
                   (%str-has? s32-res "200 OK")
                   (= nan-inf 0))
        (error "REQ-IDWR-74 contract check failed"))
      (displayln "HARNESS-OK | req74=#t | emmu_cache_native_only=1 | ood=" ood-before "->" ood-after
                 " | dred_rb=" reject-rb " | s32_neon_parity=" s32-par " | nan=0"))))
