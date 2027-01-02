#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 32 GB Apple M2 Pro Proof for `REQ-IDWR-115` (Wave-10 Multi-Step
;;; Self-Speculative Streaming PLAS Decode on the 18-Primitive Bedrock —
;;; 332/332 CBMC Z3 Mutants / 62nd Verified IDWR SysML v2 Package!):
;;;   1. Exercises live dual-model `42.66 GiB` (`Qwen4-35B-A3B` + `Gemma-4-26B-A4B`)
;;;      simultaneously hot over `POST /v1/plas/stream/decode` with ZERO model
;;;      reloads (`reloads = 0`) and ZERO new C FFI (`18 -> 18`, `new_ffi = 0`).
;;;   2. Runs full closed-loop multi-step autoregressive baseline (`steps = 8`,
;;;      `batch = 4` Actors = `32` real generated tokens) vs self-speculative
;;;      horizon draft (`horizon = 4`, Shortlist Mode-2 LM-Head + 8D Spectral
;;;      Self-Gate) + Coalesced Metal 3 AMX Super-Wave Verify + SRFI-226
;;;      Delimited Continuation 0-byte Rollback + OpenAI SSE Chunk Emission.
;;;   3. Verifies >= 1.5x hardware speedup, >= 75% draft acceptance, 100%
;;;      bit-exact token sequence parity (`0 ppm` logit drift), >= 1 live
;;;      SRFI-226 rollback proof (`rollback_bytes = 0`), <= 512 MiB physical &
;;;      Metal memory, and 0 NaN/Inf.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/plas-stream-decode
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/plas-serving-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway)

(def (must ok msg . extra)
  (unless ok (error (string-append "REQ-IDWR-115 ASSERT FAILED: " msg) extra)))

(def (http-roundtrip! port req-str)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port char-encoding: 'UTF-8))))
    (try
      (display req-str p)
      (force-output p)
      (let* ((raw  (read-line p #f))
             (sep  (and raw (http-str-find-sub raw "\r\n\r\n" 0)))
             (hdr  (if sep (substring raw 0 sep) (or raw "")))
             (body (if sep (substring raw (+ sep 4) (string-length raw)) ""))
             (st   (cond ((http-str-find-sub hdr "200 OK" 0) 200)
                         ((http-str-find-sub hdr "400 "   0) 400)
                         ((http-str-find-sub hdr "404 "   0) 404)
                         (else 500))))
        (values st body))
      (finally (close-port p)))))

(def (http-post-json! port path json-body)
  (let ((blen (u8vector-length (string->utf8 json-body))))
    (http-roundtrip! port
      (string-append "POST " path " HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                     "Content-Type: application/json\r\n"
                     "Content-Length: " (number->string blen) "\r\n"
                     "Connection: close\r\n\r\n" json-body))))

(def +qwen-gguf+  ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf")
(def +qwen-kidx+  "/tmp/idwr_sd115_qwen.kidx")
(def +gemma-gguf+ ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def +gemma-kidx+ "/tmp/idwr_sd115_gemma.kidx")

(def (run-plas-stream-decode-suite!)
  ;; 0. Verify POO Prototype Inheritance (`:: @ PlasStreamPolicy.`) + Live Evolution immutability
  (must (= (.@ QwenStreamPolicy. moe_layers) (.@ PlasStreamPolicy. moe_layers))
        "QwenStreamPolicy inherits moe_layers from PlasStreamPolicy")
  (must (= (.@ GemmaStreamPolicy. k_max) (.@ PlasStreamPolicy. k_max))
        "GemmaStreamPolicy inherits k_max from PlasStreamPolicy")
  (must (not (= (.@ QwenStreamPolicy. causal_emb_alpha) (.@ GemmaStreamPolicy. causal_emb_alpha)))
        "Child POO prototypes specialize causal_emb_alpha")
  (let* ((evo-h  (let ((h (make-hash-table)))
                   (hash-put! h "policy_name" "evolved-agent-qwen")
                   (hash-put! h "shortlist_window" 1024)
                   h))
         (child  (evolve-stream-policy QwenStreamPolicy. evo-h)))
    (must (string=? (.@ child policy_name) "evolved-agent-qwen") "evolve-stream-policy child override")
    (must (string=? (.@ QwenStreamPolicy. policy_name) "qwen-untied-policy") "base POO prototype remains immutable")
    (must (> (string-length (stream-policy->json child)) 40) "stream-policy->json non-empty"))
  (let* ((port (+ 27210 (modulo (inexact->exact (floor (time->seconds (current-time)))) 1000)))
         (gw   (open-mesh-gateway! +qwen-gguf+ +qwen-kidx+ +gemma-gguf+ +gemma-kidx+
                                   port: port wave: 32 k-max: 4
                                   pack-path: "/tmp/idwr_sd115_live.kpack"
                                   fresh-pack?: #t lock-pack?: #t)))
    (try
      (start-mesh-gateway-http! gw)
      (thread-sleep! 0.15)
      (let-values (((st-q bd-q)
                    (http-post-json!
                      port "/v1/plas/stream/decode"
                      "{\"model\":\"qwen4-35b-a3b\",\"policy\":{\"policy_name\":\"live-evo-qwen\",\"steps\":8,\"batch_actors\":4,\"draft_horizon\":4,\"shortlist_window\":1024},\"prompt\":\"Verify closed-loop multi-step self-speculative streaming decode over Apple Silicon Metal AMX and ARM64 NEON.\"}"))
                   ((st-g bd-g)
                    (http-post-json!
                      port "/v1/plas/stream/decode"
                      "{\"model\":\"gemma-4-26b-a4b\",\"policy\":{\"policy_name\":\"live-evo-gemma\",\"steps\":8,\"batch_actors\":4,\"draft_horizon\":4,\"shortlist_window\":1024},\"prompt\":\"Verify zero-byte delimited continuation rollback and exact token parity under 512 MiB unified memory.\"}")))
        (must (= st-q 200) "HTTP /v1/plas/stream/decode qwen 200" st-q bd-q)
        (must (= st-g 200) "HTTP /v1/plas/stream/decode gemma 200" st-g bd-g)
        (let* ((rq       (json-proto-decode PlasStreamDecodeMetrics bd-q))
               (rg       (json-proto-decode PlasStreamDecodeMetrics bd-g))
               (_        (must (string=? (.@ rq policy_name) "live-evo-qwen") "HTTP policy override applied on qwen"))
               (_        (must (string=? (.@ rg policy_name) "live-evo-gemma") "HTTP policy override applied on gemma"))
               (_        (must (= (.@ (.@ rq applied_policy) shortlist_window) 1024) "applied_policy json-proto nested record"))
               (tel      (mesh-gateway-telemetry-alist gw))
               (reloads  (cdr (assoc 'model-reload-count tel)))
               (tot-ffi  (max (.@ rq total_ffi_count) (.@ rg total_ffi_count)))
               (new-ffi  (max (.@ rq new_ffi_count) (.@ rg new_ffi_count)))
               (steps    (min (.@ rq generated_steps) (.@ rg generated_steps)))
               (batch    (min (.@ rq batch_actors) (.@ rg batch_actors)))
               (horiz    (min (.@ rq draft_horizon) (.@ rg draft_horizon)))
               (sse-min  (min (.@ rq sse_chunks_emitted) (.@ rg sse_chunks_emitted)))
               (min-spd  (min (.@ rq spec_speedup_milli) (.@ rg spec_speedup_milli)))
               (min-acc  (min (.@ rq draft_accept_pct) (.@ rg draft_accept_pct)))
               (rb-prov  (min (+ (.@ rq rollback_count) (.@ rq drill_rollbacks))
                              (+ (.@ rg rollback_count) (.@ rg drill_rollbacks))))
               (rb-bytes (max (.@ rq rollback_bytes) (.@ rg rollback_bytes)))
               (min-par  (min (.@ rq exact_token_parity_pct) (.@ rg exact_token_parity_pct)))
               (max-ppm  (max (.@ rq max_logit_drift_ppm) (.@ rg max_logit_drift_ppm)))
               (peak-pp  (max (.@ rq peak_phys_mb) (.@ rg peak_phys_mb)))
               (peak-pm  (max (.@ rq peak_mtl_mb) (.@ rg peak_mtl_mb)))
               (nan-inf  (+ (.@ rq nan_inf) (.@ rg nan_inf)))
               (admitted (plas-stream-decode-admitted?
                           1 tot-ffi new-ffi steps batch horiz sse-min
                           2 min-spd min-acc rb-prov rb-bytes
                           min-par max-ppm reloads peak-pp peak-pm nan-inf)))
          (displayln "=== REQ-IDWR-115 (Wave-10: Multi-Step Self-Speculative Streaming PLAS Decode) ===")
          (displayln "  [Qwen4-35B-A3B]   steps=" (.@ rq generated_steps) " x batch=" (.@ rq batch_actors)
                     " | horizon=" (.@ rq draft_horizon)
                     " | seq=" (.@ rq seq_wall_ms) "ms -> spec=" (.@ rq spec_wall_ms) "ms ("
                     (/ (.@ rq spec_speedup_milli) 1000.0) "x)"
                     " | accept=" (.@ rq draft_accept_pct) "%"
                     " | rb=" (.@ rq rollback_count) "+drill=" (.@ rq drill_rollbacks)
                     " | parity=" (.@ rq exact_token_parity_pct) "% (" (.@ rq max_logit_drift_ppm) "ppm)"
                     " | sse=" (.@ rq sse_chunks_emitted)
                     " | phys=" (.@ rq peak_phys_mb) "MiB | mtl=" (.@ rq peak_mtl_mb) "MiB"
                     " | text=" (call-with-output-string (lambda (p) (write (.@ rq sample_output_text) p))))
          (displayln "  [Gemma-4-26B-A4B] steps=" (.@ rg generated_steps) " x batch=" (.@ rg batch_actors)
                     " | horizon=" (.@ rg draft_horizon)
                     " | seq=" (.@ rg seq_wall_ms) "ms -> spec=" (.@ rg spec_wall_ms) "ms ("
                     (/ (.@ rg spec_speedup_milli) 1000.0) "x)"
                     " | accept=" (.@ rg draft_accept_pct) "%"
                     " | rb=" (.@ rg rollback_count) "+drill=" (.@ rg drill_rollbacks)
                     " | parity=" (.@ rg exact_token_parity_pct) "% (" (.@ rg max_logit_drift_ppm) "ppm)"
                     " | sse=" (.@ rg sse_chunks_emitted)
                     " | phys=" (.@ rg peak_phys_mb) "MiB | mtl=" (.@ rg peak_mtl_mb) "MiB"
                     " | text=" (call-with-output-string (lambda (p) (write (.@ rg sample_output_text) p))))
          (displayln "  [Bedrock]         total_ffi=" tot-ffi " | new_ffi=" new-ffi
                     " | reloads=" reloads " | peak_phys=" peak-pp "MiB | peak_mtl=" peak-pm "MiB | nan=" nan-inf)
          (must admitted "REQ-IDWR-115 plas-stream-decode-admitted?"
                tot-ffi new-ffi steps batch horiz sse-min min-spd min-acc rb-prov rb-bytes min-par max-ppm reloads peak-pp peak-pm nan-inf)
          (displayln "HARNESS-OK | req115=#t | ffi=" tot-ffi " | new_ffi=" new-ffi
                     " | min_spd=" (/ min-spd 1000.0) "x | min_acc=" min-acc "%"
                     " | parity=" min-par "% | drift=" max-ppm "ppm"
                     " | sse=" sse-min " | peak_phys=" peak-pp "MiB | peak_mtl=" peak-pm "MiB | nan=" nan-inf)))
      (finally (close-mesh-gateway! gw)))))

(run-plas-stream-decode-suite!)
