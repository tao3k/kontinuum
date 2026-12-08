;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIII (M32 / REQ-LDHS-1..4) Live HTTP/1.1 + SSE + Apple Silicon
;;; Metal End-to-End Integration Test (`t/integration/server/live-decision-head-http-e2e-test.ss`):
;;;   1. Sealed 5-route OpenAI contract (`/health`, `/v1/models`, `/metrics`,
;;;      `/v1/chat/completions`, `/v1/completions`; unknown routes return 404).
;;;   2. Fail-closed schema validation (`options` < 2, `decision_request` + `n > 1`)
;;;      and zero-overhead unmounted behavior on standard backbone models
;;;      (`Qwen4-35B-A3B`, `Gemma-4-26B-A4B`).
;;;   3. Live Sync JSON (`stream: false`) + Live Streaming SSE (`stream: true`)
;;;      `decision_request` scoring over real TCP HTTP/1.1 on real `OpenJEV-4B`
;;;      Q4_0 + bundled `decision_head.safetensors` + `tokenizer/tokenizer.json`
;;;      on Apple Silicon Metal UMA (`zero_copy_handoffs == 5`, `host_roundtrips == 0`,
;;;      `lmhead_calls == 0`, `metal_mounted == true`).
;;;   4. Multi-turn M29 monotonic ping-pong prefix promotion across Turns 1..4
;;;      over a shared `session_id` (`prefix_hits >= 3`, `prefix_promotions >= 3`,
;;;      `live_slot_overwrites == 0`) + Turn-5 natural-language SSE synthesis
;;;      continuing directly from the promoted M15 anchor with M19 `</think>` de-echo.
;;;   5. Live `.data/config/interface.ss` hot-reload during active HTTP serving
;;;      verifying immediate policy update in `/metrics` with `weight_reloads == 0`.
;;;   6. Clean graceful shutdown releasing every pinned M15 GDN slot (`live_gdn_slots == 0`).

(import :std/test
        :std/os/pid
        (only-in :std/encoding/json string->json json->string JSONReadOptions)
        (only-in :std/net/http/server Server-stop!)
        (only-in :std/net/http/client
                 http-get http-post Request-status Request-content Request-close)
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/reasoning/temporal-causality/decision-head
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/decision-head-adapter)

(export live-decision-head-http-e2e-test)

(def +cache-models-dir+
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models")

(def +openjev-dir+ (string-append +cache-models-dir+ "/openjev-4b"))
(def +qwen4-dir+   (string-append +cache-models-dir+ "/Qwen4-35B-A3B"))
(def +gemma4-dir+  (string-append +cache-models-dir+ "/Gemma-4-26B-A4B"))

(def %json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-json s)
  (string->json s %json-opts))

(def (%http-get-json url)
  (let ((r (http-get url)))
    (unwind-protect
      (let* ((st (Request-status r))
             (bs (Request-content r))
             (tx (if (u8vector? bs) (utf8->string bs) "")))
        (values st tx (if (and (= st 200) (> (string-length tx) 0)) (%parse-json tx) #f)))
      (Request-close r))))

(def (%http-post-raw url body-obj)
  (let* ((payload (json->string body-obj))
         (r (http-post url
              headers: '(("Content-Type" . "application/json"))
              body: (string->utf8 payload))))
    (unwind-protect
      (let* ((st (Request-status r))
             (bs (Request-content r))
             (tx (if (u8vector? bs) (utf8->string bs) "")))
        (values st tx))
      (Request-close r))))

(def (%str-contains? hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (and (> nl 0) (<= nl hl)
         (let lp ((i 0))
           (cond ((> (+ i nl) hl) #f)
                 ((string=? (substring hay i (+ i nl)) needle) #t)
                 (else (lp (+ i 1))))))))

;; Parse OpenAI SSE stream (`data: {...}\n\n` ... `data: [DONE]\n\n`) into
;; `(values joined-content last-kont-meta saw-done?)`.
(def (%parse-sse-stream body)
  (let ((n (string-length body))
        (parts '())
        (last-kont #f)
        (saw-done? #f))
    (let lp ((i 0))
      (when (< i n)
        (let ((eol (let find ((k i))
                     (cond ((>= k n) n)
                           ((char=? (string-ref body k) #\newline) k)
                           (else (find (+ k 1)))))))
          (let* ((raw-line (substring body i eol))
                 (llen (string-length raw-line))
                 (line (if (and (> llen 0) (char=? (string-ref raw-line (- llen 1)) #\return))
                         (substring raw-line 0 (- llen 1))
                         raw-line)))
            (when (and (>= (string-length line) 6)
                       (string=? (substring line 0 6) "data: "))
              (let ((d (substring line 6 (string-length line))))
                (cond
                 ((string=? d "[DONE]") (set! saw-done? #t))
                 ((> (string-length d) 0)
                  (let ((obj (%parse-json d)))
                    (when (hash-table? obj)
                      (let ((k (hash-get obj "kontinuum")))
                        (when (hash-table? k) (set! last-kont k)))
                      (let ((cs (hash-get obj "choices")))
                        (when (and (list? cs) (pair? cs) (hash-table? (car cs)))
                          (let* ((c0 (car cs))
                                 (dl (hash-get c0 "delta"))
                                 (ct (and (hash-table? dl) (hash-get dl "content")))
                                 (tx (hash-get c0 "text")))
                            (cond
                             ((string? ct) (set! parts (cons ct parts)))
                             ((string? tx) (set! parts (cons tx parts))))))))))))))
          (lp (+ eol 1)))))
    (values (apply string-append (reverse parts)) last-kont saw-done?)))

(def (%write-live-config! cfg-dir fact-mode enable-think?)
  (create-directory* cfg-dir)
  (let ((iface-p (string-append cfg-dir "/interface.ss"))
        (json-p  (string-append cfg-dir "/serving.json")))
    (call-with-output-file (list path: json-p create: 'maybe truncate: #t)
      (lambda (out)
        (display "{\"fact-projection-mode\": \"" out)
        (display (symbol->string fact-mode) out)
        (display "\", \"enable-thinking\": " out)
        (display (if enable-think? "true" "false") out)
        (display "}\n" out)))
    (unless (file-exists? iface-p)
      (call-with-output-file (list path: iface-p create: 'maybe truncate: #t)
        (lambda (out)
          (display "(config-interface\n  (domain serving\n    (json \"./serving.json\")))\n" out))))))

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-type path) 'directory)
      (begin
        (for-each (lambda (f) (%rm-rf! (string-append path "/" f)))
                  (directory-files (list path: path ignore-hidden: 'dot-and-dot-dot)))
        (delete-directory path))
      (delete-file path))))

(def live-decision-head-http-e2e-test
  (test-suite "Ceiling XXXIII (M32): Live Sealed-5-Route HTTP/SSE + Metal DecisionHead E2E"

    (test-case "1. Fail-closed route-contract schema validation & zero-overhead non-head models"
      ;; Valid decision_request passes
      (check (validate-canonical-generate-request
               (hash ("decision_request"
                      (hash ("state" "Node A tripped")
                            ("question" "Which node?")
                            ("options" '("Node A" "Node B"))))))
             => #f)
      ;; Too few options fails closed
      (check (string? (validate-canonical-generate-request
                        (hash ("decision_request"
                               (hash ("state" "S") ("question" "Q") ("options" '("OnlyOne")))))))
             => #t)
      ;; Mutually exclusive with n > 1
      (check (string? (validate-canonical-generate-request
                        (hash ("n" 2)
                              ("decision_request"
                               (hash ("state" "S") ("question" "Q") ("options" '("A" "B")))))))
             => #t)
      ;; Standard backbone models without a decision head keep zero overhead (`#f`)
      (when (file-exists? +qwen4-dir+)
        (check (open-live-decision-head-runtime +qwen4-dir+) => #f))
      (when (file-exists? +gemma4-dir+)
        (check (open-live-decision-head-runtime +gemma4-dir+) => #f)))

    (test-case "2. Real OpenJEV-4B Live TCP HTTP/1.1 + SSE + Metal + M29 Promotion + Live Config Hot-Reload"
      (when (file-exists? (string-append +openjev-dir+ "/backbone-q4_0.gguf"))
        (let* ((port    (+ 18400 (modulo (getpid) 1000)))
               (base    (string-append "http://127.0.0.1:" (number->string port)))
               (cfg-dir (string-append "/tmp/kont-c33-live-cfg-" (number->string (getpid)))))
          (decision-head-reset-handoff-stats!)
          (unwind-protect
            (begin
              (%write-live-config! cfg-dir 'decision-head #t)
              (bootstrap-serve-dynamic-config! cfg-dir)
              (set-serve-dynamic-config-poll-stride! 1)
              (let-values (((httpd rt) (start-live-decision-head-http-server! +openjev-dir+ port "q4_0" 4096)))
                (unwind-protect
                  (begin
                    ;; 2A. Sealed 5-route health/models/404 checks
                    (let-values (((st _tx j) (%http-get-json (string-append base "/health"))))
                      (check st => 200)
                      (check (hash-get j "admitted_routes") => 5)
                      (let ((dh (hash-get j "decision_head")))
                        (check (hash-get dh "mounted") => #t)
                        (check (hash-get dh "device_mounted") => #t)
                        (check (hash-get dh "backend") => "apple-metal")
                        (check (hash-get dh "head_kind") => "option-set-interactor-bilinear")
                        (check (hash-get dh "fact_projection_mode") => "decision-head")
                        (check (hash-get dh "weight_reloads") => 0)))
                    (let-values (((st _tx j) (%http-get-json (string-append base "/v1/models"))))
                      (check st => 200)
                      (check (hash-get j "object") => "list"))
                    (let-values (((st _tx _j) (%http-get-json (string-append base "/v1/not-admitted"))))
                      (check st => 404))

                    ;; 2B. Fail-closed HTTP 400 on malformed decision_request over live TCP
                    (let-values (((st _tx)
                                  (%http-post-raw
                                    (string-append base "/v1/chat/completions")
                                    (hash ("model" "openjev-4b")
                                          ("decision_request"
                                           (hash ("state" "bad") ("question" "q") ("options" '("single"))))))))
                      (check st => 400))

                    ;; 2C. Multi-turn incident triage (Turns 1..3 sync JSON, Turn 4 streaming SSE)
                    (let* ((anchor "Incident Cluster-9 Topology:\n- Node A: 42% packet loss, thermal shutdown triggered.\n- Node B: healthy, 18% CPU, primary-eligible.\n- Node C: healthy, 12% CPU, warm standby.\n")
                           (sid    "live-incident-42"))
                      ;; Turn 1 (sync JSON)
                      (let-values (((st tx)
                                    (%http-post-raw
                                      (string-append base "/v1/chat/completions")
                                      (hash ("model" "openjev-4b")
                                            ("stream" #f)
                                            ("decision_request"
                                             (hash ("session_id" sid)
                                                   ("state" (hash ("anchor" anchor)
                                                                  ("delta" "Delta-1: Node A thermal trip confirmed.")))
                                                   ("question" "Which node must be quarantined?")
                                                   ("options" '("Quarantine Node A immediately."
                                                                "Quarantine Node B immediately."
                                                                "Quarantine Node C immediately."
                                                                "Quarantine no nodes."))))))))
                        (check st => 200)
                        (let* ((j   (%parse-json tx))
                               (c0  (car (hash-get j "choices")))
                               (msg (hash-get (hash-get c0 "message") "content"))
                               (dh  (hash-get (hash-get j "kontinuum") "decision_head")))
                          (displayln "  [LIVE-HTTP Turn-1] winner=" (hash-get dh "winner_index")
                                     " p=" (hash-get dh "winner_probability")
                                     " head_gpu_ms=" (hash-get dh "head_gpu_ms")
                                     " total_ms=" (hash-get dh "total_ms"))
                          (check msg => "Quarantine Node A immediately.")
                          (check (hash-get dh "winner_index") => 0)
                          (check (> (hash-get dh "winner_probability") 0.5) => #t)
                          (check (hash-get dh "zero_copy_handoffs") => 5)
                          (check (hash-get dh "host_roundtrips") => 0)
                          (check (hash-get dh "lmhead_calls") => 0)
                          (check (hash-get dh "device_mounted") => #t)
                          (check (hash-get dh "backend") => "apple-metal")))
                      ;; Turn 2 (monotonic anchor growth -> M29 promotion #1)
                      (set! anchor (string-append anchor "- Verified: Node A is quarantined.\n"))
                      (let-values (((st tx)
                                    (%http-post-raw
                                      (string-append base "/v1/chat/completions")
                                      (hash ("model" "openjev-4b")
                                            ("stream" #f)
                                            ("decision_request"
                                             (hash ("session_id" sid)
                                                   ("state" (hash ("anchor" anchor)
                                                                  ("delta" "Delta-2: Primary traffic needs assignment.")))
                                                   ("question" "Which healthy node should serve primary traffic?")
                                                   ("options" '("Assign Node B to serve primary traffic."
                                                                "Assign Node A to serve primary traffic."
                                                                "Assign Node C to serve primary traffic."
                                                                "Drop all traffic."))))))))
                        (check st => 200)
                        (let* ((j  (%parse-json tx))
                               (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                          (check (hash-get dh "winner_index") => 0)
                          (check (hash-get dh "prefix_hits") => 1)
                          (check (hash-get dh "prefix_promotions") => 1)))
                      ;; Turn 3 (monotonic anchor growth -> M29 promotion #2)
                      (set! anchor (string-append anchor "- Verified: Node B serves primary traffic.\n"))
                      (let-values (((st tx)
                                    (%http-post-raw
                                      (string-append base "/v1/chat/completions")
                                      (hash ("model" "openjev-4b")
                                            ("stream" #f)
                                            ("decision_request"
                                             (hash ("session_id" sid)
                                                   ("state" (hash ("anchor" anchor)
                                                                  ("delta" "Delta-3: Standby capacity role confirmation.")))
                                                   ("question" "What role should Node C hold?")
                                                   ("options" '("Keep Node C as warm standby."
                                                                "Decommission Node C."
                                                                "Quarantine Node C."
                                                                "Promote Node A."))))))))
                        (check st => 200)
                        (let* ((j  (%parse-json tx))
                               (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                          (check (hash-get dh "winner_index") => 0)
                          (check (hash-get dh "prefix_hits") => 2)
                          (check (hash-get dh "prefix_promotions") => 2)))
                      ;; Turn 4 (LIVE STREAMING SSE `stream: true` -> M29 promotion #3!)
                      (set! anchor (string-append anchor "- Verified: Node C is warm standby.\n"))
                      (let-values (((st tx)
                                    (%http-post-raw
                                      (string-append base "/v1/chat/completions")
                                      (hash ("model" "openjev-4b")
                                            ("stream" #t)
                                            ("decision_request"
                                             (hash ("session_id" sid)
                                                   ("state" (hash ("anchor" anchor)
                                                                  ("delta" "Delta-4: Early rollback requested before cooldown.")))
                                                   ("question" "Is rolling back Node A before thermal cooldown allowed?")
                                                   ("options" '("No, block rollback of Node A until thermal cooldown completes."
                                                                "Yes, restore Node A immediately."
                                                                "Disable thermal monitoring."
                                                                "Swap Node B into quarantine."))))))))
                        (check st => 200)
                        (let-values (((sse-txt kont saw-done?) (%parse-sse-stream tx)))
                          (check saw-done? => #t)
                          (check sse-txt => "No, block rollback of Node A until thermal cooldown completes.")
                          (let ((dh (hash-get kont "decision_head")))
                            (check (hash-get dh "winner_index") => 0)
                            (check (hash-get dh "prefix_hits") => 3)
                            (check (hash-get dh "prefix_promotions") => 3)
                            (check (>= (hash-get dh "prefix_tokens_saved") 250) => #t)
                            (check (hash-get dh "zero_copy_handoffs") => 5)
                            (check (hash-get dh "host_roundtrips") => 0)
                            (check (hash-get dh "lmhead_calls") => 0))))

                      ;; 2D. Turn-5 LIVE SSE natural-language synthesis continuing from promoted M15 anchor + M19 de-echo
                      (set! anchor (string-append anchor "- Verified: Node A rollback blocked until cooldown.\n"))
                      (let-values (((st tx)
                                    (%http-post-raw
                                      (string-append base "/v1/chat/completions")
                                      (hash ("model" "openjev-4b")
                                            ("stream" #t)
                                            ("session_id" sid)
                                            ("enable_thinking" #f)
                                            ("max_tokens" 48)
                                            ("messages"
                                             (list
                                               (hash ("role" "system")
                                                     ("content" "You are a probabilistic decision model. Evaluate each candidate option against the state and question."))
                                               (hash ("role" "user")
                                                     ("content"
                                                      (string-append
                                                        "State:\n" anchor
                                                        "\nGive the exact final 1-sentence status summary naming Node A, Node B, and Node C roles.")))))))))
                        (check st => 200)
                        (let-values (((t5-txt kont saw-done?) (%parse-sse-stream tx)))
                          (check saw-done? => #t)
                          (check (%str-contains? t5-txt "</think>") => #f)
                          (check (%str-contains? t5-txt "Node A") => #t)
                          (check (%str-contains? t5-txt "Node B") => #t)
                          (check (%str-contains? t5-txt "Node C") => #t)
                          (check (hash-get kont "m19_deecho_active") => #t)
                          (displayln "  [LIVE-HTTP-SSE Turn-5] " t5-txt)))

                      ;; 2E. Non-chat `/v1/completions` route + Ceiling XXXIV 3-Tier Epistemic Decision-Collapse
                      ;;     (L1 Metal auto-seal -> L0 0-GPU hit -> Surgical Fact Retraction -> Disjoint Preservation!)
                      (let* ((dreq-a
                              (hash ("state" "Node A is offline. Node B is healthy.")
                                    ("question" "Which node is healthy?")
                                    ("options" '("Node B is healthy." "Node A is healthy."))
                                    ("fact_labels" '("node_a_offline" "node_b_healthy"))))
                             (dreq-b
                              (hash ("state" "Cluster B storage is healthy with nominal IOPS.")
                                    ("question" "Should Cluster B storage stay online?")
                                    ("options" '("Keep Cluster B storage online." "Drain Cluster B storage."))
                                    ("fact_labels" '("cluster_b_storage_ok" "cluster_b_storage_drain"))))
                             (t-l1-ms 0.0)
                             (t-l0-ms 0.0))
                        ;; 2E-1: Cold Decision A -> Tier-1 Metal eval + confidence-gated auto-seal into L0
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #f)
                                              ("decision_request" dreq-a)))))
                          (check st => 200)
                          (let* ((j (%parse-json tx))
                                 (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                            (check (hash-get j "object") => "text_completion")
                            (check (hash-get (car (hash-get j "choices")) "text") => "Node B is healthy.")
                            (check (hash-get dh "tier") => "l1-metal-decision-head")
                            (check (hash-get dh "gpu_invoked") => #t)
                            (check (hash-get dh "sealed_to_l0") => #t)
                            (set! t-l1-ms (hash-get dh "total_ms"))))
                        ;; 2E-2: Repeat Decision A -> Tier-0 L0 Epistemic Decision Hit (0 GPU, 0 B DRAM, <1ms!)
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #f)
                                              ("decision_request" dreq-a)))))
                          (check st => 200)
                          (let* ((j (%parse-json tx))
                                 (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                            (check (hash-get (car (hash-get j "choices")) "text") => "Node B is healthy.")
                            (check (hash-get dh "tier") => "l0-epistemic-decision-hit")
                            (check (hash-get dh "gpu_invoked") => #f)
                            (check (= (hash-get dh "head_gpu_ms") 0.0) => #t)
                            (check (hash-get dh "zero_copy_handoffs") => 0)
                            (set! t-l0-ms (hash-get dh "total_ms"))
                            (displayln "  [LIVE-HTTP-L0-COLLAPSE] l1_metal_ms=" t-l1-ms
                                       " l0_slab_ms=" t-l0-ms " gpu_invoked=#f")))
                        ;; 2E-3: Disjoint Decision B -> L1 Metal seal + L0 hit
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #f)
                                              ("decision_request" dreq-b)))))
                          (check st => 200)
                          (let* ((j (%parse-json tx))
                                 (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                            (check (hash-get dh "tier") => "l1-metal-decision-head")
                            (check (hash-get dh "sealed_to_l0") => #t)))
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #f)
                                              ("decision_request" dreq-b)))))
                          (check st => 200)
                          (let* ((j (%parse-json tx))
                                 (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                            (check (hash-get dh "tier") => "l0-epistemic-decision-hit")
                            (check (hash-get dh "gpu_invoked") => #f)))
                        ;; 2E-4: Surgical Bi-Temporal Fact Retraction of node_a_offline (`REQ-EDCYB-2`):
                        ;;   - Decision A MUST invalidate and re-run on L1 Metal (0 stale serves)
                        ;;   - Disjoint Decision B MUST stay 100% hot at L0 (0 GPU wakeup!)
                        (live-decision-head-retract-facts! rt '("node_a_offline"))
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #f)
                                              ("decision_request" dreq-a)))))
                          (check st => 200)
                          (let* ((j (%parse-json tx))
                                 (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                            (check (hash-get dh "tier") => "l1-metal-decision-head")
                            (check (hash-get dh "gpu_invoked") => #t)))
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #f)
                                              ("decision_request" dreq-b)))))
                          (check st => 200)
                          (let* ((j (%parse-json tx))
                                 (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                            (check (hash-get dh "tier") => "l0-epistemic-decision-hit")
                            (check (hash-get dh "gpu_invoked") => #f)))

                        ;; 2E-5: Ceiling XXXV (`REQ-UDEP-1`) Unified Cross-Plane Bi-Temporal Fact Fence:
                        ;; A SINGLE `post-bandwidth-on-fact-mutation!` on `PostBandwidthLiveBridge`
                        ;; atomically fences Decision B's L0 slot via the registered observer!
                        (let ((pb-br (default-post-bandwidth-live-bridge)))
                          (post-bandwidth-on-fact-mutation! pb-br "cluster_b_storage_ok" #f)
                          (let-values (((st tx)
                                        (%http-post-raw
                                          (string-append base "/v1/completions")
                                          (hash ("model" "openjev-4b")
                                                ("stream" #f)
                                                ("decision_request" dreq-b)))))
                            (check st => 200)
                            (let* ((j (%parse-json tx))
                                   (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                              (check (hash-get dh "tier") => "l1-metal-decision-head")
                              (check (hash-get dh "gpu_invoked") => #t)
                              (check (hash-get dh "sealed_to_l0") => #f)))
                          ;; Reverify cone via bridge -> Decision B's sealed L0 entry immediately restores to 0-GPU L0 hit!
                          (post-bandwidth-reverify-cone! pb-br (fact-id->cone-mask "cluster_b_storage_ok") #t)
                          (let-values (((st tx)
                                        (%http-post-raw
                                          (string-append base "/v1/completions")
                                          (hash ("model" "openjev-4b")
                                                ("stream" #f)
                                                ("decision_request" dreq-b)))))
                            (check st => 200)
                            (let* ((j (%parse-json tx))
                                   (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                              (check (hash-get dh "tier") => "l0-epistemic-decision-hit")
                              (check (hash-get dh "gpu_invoked") => #f))))

                        ;; 2E-6: Ceiling XXXV (`REQ-UDEP-2`) Live Automatic L1->L2 Prefix-Anchored SSE Escalation:
                        ;; Uncertain Tier-1 (`p < 0.9999`) + `auto_escalate: #t` streams grounded Tier-2
                        ;; rationale live over SSE with M19 `</think>` de-echo and strictly `sealed_to_l0 == #f`!
                        (let-values (((st tx)
                                      (%http-post-raw
                                        (string-append base "/v1/chat/completions")
                                        (hash ("model" "openjev-4b")
                                              ("stream" #t)
                                              ("session_id" sid)
                                              ("decision_request"
                                               (hash ("state" (hash ("anchor" anchor) ("delta" "\nUpdate: telemetry drift detected on Node B.")))
                                                     ("question" "Which mitigation should operators execute?")
                                                     ("options" '("Run live health probe on Node B." "Trigger immediate failover to Node C."))
                                                     ("min_confidence" 0.9999)
                                                     ("auto_escalate" #t)
                                                     ("escalation_max_tokens" 24)
                                                     ("enable_thinking" #f)
                                                     ("session_id" sid)))))))
                          (check st => 200)
                          (let-values (((esc-txt kont saw-done?) (%parse-sse-stream tx)))
                            (let ((dh (hash-get kont "decision_head")))
                              (check saw-done? => #t)
                              (check (hash-get dh "tier") => "l2-autoregressive-escalated")
                              (check (hash-get dh "l2_escalated") => #t)
                              (check (hash-get dh "l2_streamed") => #t)
                              (check (hash-get dh "sealed_to_l0") => #f)
                              (check (> (hash-get dh "l2_completion_tokens") 0) => #t)
                              (check (> (string-length esc-txt) 0) => #t)
                              (check (%str-contains? esc-txt "</think>") => #f)
                              (displayln "  [LIVE-HTTP-L2-ESCALATION] p=" (hash-get dh "winner_probability")
                                         " l2_toks=" (hash-get dh "l2_completion_tokens")
                                         " saved_pfx=" (hash-get dh "l2_prefix_tokens_saved")
                                         " text=" esc-txt))))

                        ;; 2E-7: Ceiling XXXV (`REQ-UDEP-3`) Durable A/B CRC32C PackStore Cold-Start Hydration:
                        ;; Commit live L0 slab -> wipe live slab (simulating cold restart) -> hydrate ->
                        ;; Request #1 serves at Tier-0 in < 1 ms with 0 GPU!
                        (let ((pack-dir (string-append "/tmp/kont-c35-live-pack-" (number->string (getpid)))))
                          (unwind-protect
                            (let* ((c-rec (live-decision-head-persist-l0! rt pack-dir)))
                              (check (decision-packstore-commit-receipt-ok? c-rec) => #t)
                              (check (>= (decision-packstore-commit-receipt-entries c-rec) 1) => #t)
                              (epistemic-decision-collapse-reset! (live-decision-head-runtime-collapse-slab rt))
                              (let ((h-rec (live-decision-head-hydrate-l0! rt pack-dir)))
                                (check (decision-packstore-hydrate-receipt-ok? h-rec) => #t)
                                (check (>= (decision-packstore-hydrate-receipt-hydrated-count h-rec) 1) => #t)
                                (let-values (((st tx)
                                              (%http-post-raw
                                                (string-append base "/v1/completions")
                                                (hash ("model" "openjev-4b")
                                                      ("stream" #f)
                                                      ("decision_request" dreq-b)))))
                                  (check st => 200)
                                  (let* ((j (%parse-json tx))
                                         (dh (hash-get (hash-get j "kontinuum") "decision_head")))
                                    (check (hash-get dh "tier") => "l0-epistemic-decision-hit")
                                    (check (hash-get dh "gpu_invoked") => #f)
                                    (check (= (hash-get dh "head_gpu_ms") 0.0) => #t)
                                    (displayln "  [LIVE-HTTP-COLD-HYDRATE] hydrated="
                                               (decision-packstore-hydrate-receipt-hydrated-count h-rec)
                                               " req1_ms=" (hash-get dh "total_ms")
                                               " gpu_invoked=#f")))))
                            (when (file-exists? pack-dir)
                              (for-each (lambda (f) (delete-file (string-append pack-dir "/" f)))
                                        (directory-files pack-dir))
                              (delete-directory pack-dir)))))

                      ;; 2F. Live `.data/config/interface.ss` hot-reload with 0 weight reloads (`REQ-LDHS-4`)
                      (thread-sleep! 1.1)
                      (%write-live-config! cfg-dir 'dfa-constrained #f)
                      (let-values (((st _tx j) (%http-get-json (string-append base "/metrics"))))
                        (check st => 200)
                        (let ((dh (hash-get j "decision_head")))
                          (check (hash-get dh "fact_projection_mode") => "dfa-constrained")
                          (check (hash-get dh "enable_thinking_default") => #f)
                          (check (hash-get dh "weight_reloads") => 0)
                          (check (hash-get dh "requests_served") => 14)
                          (check (hash-get dh "rejected_bad_requests") => 1)
                          (check (hash-get dh "live_slot_overwrites") => 0)
                          (check (>= (hash-get dh "l0_decision_hits") 4) => #t)
                          (check (>= (hash-get dh "l1_auto_seals") 3) => #t)
                          (check (>= (hash-get dh "l2_auto_escalated") 1) => #t)
                          (check (>= (hash-get dh "cross_plane_retracts") 1) => #t)
                          (check (>= (hash-get dh "packstore_hydrated_entries") 1) => #t)
                          (check (>= (hash-get dh "surgical_retractions") 2) => #t)
                          (check (>= (hash-get dh "cone_blocks") 2) => #t)
                          (check (= (hash-get dh "stale_serves") 0) => #t)
                          (check (>= (hash-get dh "prefix_hits") 4) => #t)
                          (check (>= (hash-get dh "prefix_promotions") 3) => #t)
                          (check (>= (hash-get dh "prefix_tokens_saved") 350) => #t)
                          (displayln "  [LIVE-HTTP-METRICS] reqs=" (hash-get dh "requests_served")
                                     " l0_hits=" (hash-get dh "l0_decision_hits")
                                     " l1_seals=" (hash-get dh "l1_auto_seals")
                                     " l2_esc=" (hash-get dh "l2_auto_escalated")
                                     " xplane_ret=" (hash-get dh "cross_plane_retracts")
                                     " hyd=" (hash-get dh "packstore_hydrated_entries")
                                     " cone_blk=" (hash-get dh "cone_blocks")
                                     " stale=" (hash-get dh "stale_serves")
                                     " p_hits=" (hash-get dh "prefix_hits")
                                     " p_promos=" (hash-get dh "prefix_promotions")
                                     " p_saved=" (hash-get dh "prefix_tokens_saved")
                                     " zc=" (hash-get dh "zero_copy_handoffs")
                                     " hr=" (hash-get dh "host_roundtrips")
                                     " lm=" (hash-get dh "lmhead_calls")
                                     " weight_reloads=" (hash-get dh "weight_reloads"))))))
                  (begin
                    (with-catch void (lambda () (Server-stop! httpd)))
                    (live-decision-head-runtime-shutdown! rt)))
                ;; 2G. Post-shutdown zero-leak verification (`REQ-LDHS-3`)
                (let ((post (live-decision-head-runtime-telemetry rt)))
                  (check (hash-get post "mounted") => #f)
                  (check (hash-get post "active_sessions") => 0)
                  (check (hash-get post "live_gdn_slots") => 0)
                  (check (hash-get post "live_slot_overwrites") => 0))))
            (%rm-rf! cfg-dir)))))))
