;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro End-to-End Harness (`REQ-IDWR-76`, 215-Mutant Milestone!):
;;;   6D Topological Wormhole Fixed-Point Attractor Looping vs Epistemic CEGAR
;;;   Tail Cold-Page Escalation Bifurcation across live 42.66 GiB Dual-Model
;;;   (Qwen4-35B + Gemma-4-26B) Pure Native EMMU Cache Gateway.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-wormhole-attractor)

(def QWEN-GGUF  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def QWEN-KIDX  "/tmp/idwr_p24_qwen35b_s1.kidx")
(def GEMMA-GGUF ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def GEMMA-KIDX "/tmp/idwr_p24_gemma26b.kidx")
(def TEST-PORT  19476)
(def TEST-PACK  "/tmp/idwr_req76_wormhole.kpack")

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
  (displayln "=== REQ-IDWR-76: 6D Topological Wormhole Attractor Loop vs Epistemic Tail Bifurcation ===")
  (let* ((gw (open-mesh-gateway! QWEN-GGUF QWEN-KIDX GEMMA-GGUF GEMMA-KIDX
                                       port: TEST-PORT wave: 32 k-max: 4 pack-path: TEST-PACK)))
    (start-mesh-gateway-http! gw)
    (thread-sleep! 0.05)
    (let* (;; 1. Seed Qwen4-35B Domain A session in Pure Native EMMU Cache
           (t0 (%http-req TEST-PORT "POST" "/v1/chat/completions"
                 "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"wh-q1\",\"tenant_domain\":1001,\"stream\":false,\"max_tokens\":4,\"messages\":[{\"role\":\"user\",\"content\":\"SysML CBMC Z3 formal proof.\"}]}"))
           ;; 2. Mode A (Qwen4-35B, Reasoning-Depth Deficit, in-manifold V_24 -> Wormhole Attractor Loop [16..24L), 0 cold tail!)
           (r-qloop (%http-req TEST-PORT "POST" "/v1/8d/emmu/wormhole-route"
                      "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"wh-q1\",\"tenant_domain\":1001,\"prompt\":\"SysML CBMC Z3 formal proof.\"}"))
           ;; 3. Mode B (Qwen4-35B, Partial Epistemic Knowledge Deficit: "SysML" clean + Baroque/glacier OOD -> Surgical CEGAR Tail 24..40L!)
           (r-qtail (%http-req TEST-PORT "POST" "/v1/8d/emmu/wormhole-route"
                      "{\"model\":\"qwen4-35b-a3b\",\"session_id\":\"wh-q1\",\"tenant_domain\":1001,\"prompt\":\"SysML CBMC Baroque harpsichord glacier moraine.\"}"))
           ;; 4. Mode A Hot-Switch (Gemma-4-26B, in-manifold fresh anchor -> Wormhole Attractor Loop [8..16L), 0 cold tail, 0 reloads!)
           (r-gloop (%http-req TEST-PORT "POST" "/v1/8d/emmu/wormhole-route"
                      "{\"model\":\"gemma-4-26b-a4b\",\"session_id\":\"wh-g1\",\"tenant_domain\":1001,\"prompt\":\"Verify Gemma hot-spine attractor loop.\"}"))
           ;; 5. Telemetry & C11 Contract Verification
           (tel (mesh-gateway-telemetry-alist gw))
           (ref (lambda (k) (cdr (assoc k tel))))
           (native-only (ref 'emmu-cache-native-only))
           (planes-disj (ref 'planes-disjoint))
           (loop-routes (ref 'wh-loop-routes))
           (loop-iters  (ref 'wh-loop-iters-total))
           (loop-cold   (ref 'wh-loop-cold-mmaps))
           (loop-tail   (ref 'wh-loop-tail-layers-woken))
           (loop-rho    (ref 'wh-loop-last-rho-milli))
           (tail-routes (ref 'wh-tail-routes))
           (tail-ood    (ref 'wh-tail-last-ood-flagged))
           (tail-layers (ref 'wh-tail-last-layers))
           (tail-dirty  (ref 'wh-tail-last-dirty-slots))
           (tail-clean  (ref 'wh-tail-last-clean-slots))
           (tail-cppm   (ref 'wh-tail-max-clean-ppm))
           (dist-m      (ref 'distinct-models-served))
           (reloads     (ref 'model-reload-count))
           (aux-ram     (ref 'aux-router-ram-mb))
           (peak-phys   (ref 'peak-phys-mb))
           (peak-mtl    (ref 'peak-mtl-mb))
           (last-res    (ref 'last-resident-mb))
           (darwin-hr   (ref 'darwin-headroom-mb))
           (nan-inf     (+ (ref 'total-nan-inf) (ref 'wh-nan-inf)))
           (admitted?   (unified-8d-wormhole-contract-admitted?
                          native-only planes-disj loop-routes loop-iters loop-cold loop-tail loop-rho
                          tail-routes tail-ood tail-layers tail-dirty tail-clean tail-cppm
                          dist-m reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
      (displayln "  [1] Mode A Attractor Loop: routes=" loop-routes " | iters=" loop-iters
                 " | cold_mmaps=" loop-cold " | tail_woken=" loop-tail " | rho_milli=" loop-rho
                 " | qloop=" (%str-has? r-qloop "wormhole-attractor-loop")
                 " | gloop=" (%str-has? r-gloop "wormhole-attractor-loop"))
      (displayln "  [2] Mode B Epistemic Tail: routes=" tail-routes " | ood=" tail-ood
                 " | tail_layers=" tail-layers " | dirty=" tail-dirty " | clean=" tail-clean
                 " | clean_diff_ppm=" tail-cppm
                 " | qtail=" (%str-has? r-qtail "cegar-tail-cold-escalation"))
      (displayln "  [3] 42.66 GiB 4-Metric   : distinct_models=" dist-m
                 " | reloads=" reloads " | aux_ram=" aux-ram " MiB"
                 " | peak_phys=" peak-phys " MiB | resident=" last-res " MiB"
                 " | peak_mtl=" peak-mtl " MiB | darwin_headroom=" darwin-hr " MiB | nan=" nan-inf)
      (close-mesh-gateway! gw)
      (unless (and admitted?
                   (%str-has? t0 "200 OK")
                   (%str-has? r-qloop "wormhole-attractor-loop")
                   (%str-has? r-qtail "cegar-tail-cold-escalation")
                   (%str-has? r-gloop "wormhole-attractor-loop"))
        (error "REQ-IDWR-76 contract check failed"))
      (displayln "HARNESS-OK | req76=#t | emmu_cache_native_only=1 | loop_routes=" loop-routes
                 " | loop_cold=" loop-cold " | tail_clean_ppm=" tail-cppm " | nan=0"))))
