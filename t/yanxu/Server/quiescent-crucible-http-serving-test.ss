;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Server E2E Loopback TCP HTTP/1.1 + SSE Suite for Turn-Quiescent
;;; Tile Crucible Operator Catalog Hot-Swap (`server/http-plane/tile-crucible-serving.ss`).

(import :std/test
        :std/encoding/json
        :std/sync/completion
        :gerbil/runtime/thread
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/server/http-plane/tile-crucible-serving)

(export quiescent-crucible-http-serving-test)

(def +qhttp-json-opts+
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-json (s : :string))
  (string->json s +qhttp-json-opts+))

(def (%str-idx (hay : :string) (needle : :string) (from : :fixnum := 0))
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (let lp ((i from))
      (cond
        ((fx> (fx+ i nl) hl) #f)
        ((string=? (substring hay i (fx+ i nl)) needle) i)
        (else (lp (fx+ i 1)))))))

(def (%read-all-text port)
  (let ((buf (make-u8vector 4096))
        (out (open-output-u8vector)))
    (let lp ()
      (let ((n (read-subu8vector buf 0 4096 port)))
        (when (and (fixnum? n) (fx> n 0))
          (write-subu8vector buf 0 n out)
          (lp))))
    (bytes->string (get-output-u8vector out))))

(def (%http-roundtrip (port : :fixnum) (method : :string) (target : :string) (body : :string := ""))
  (let* ((bbytes  (string->bytes body))
         (req-str (string-append
                    method " " target " HTTP/1.1\r\n"
                    "Host: 127.0.0.1:" (number->string port) "\r\n"
                    "Content-Type: application/json\r\n"
                    "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n"
                    "Connection: close\r\n\r\n"))
         (rbytes  (string->bytes req-str))
         (conn    (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (dynamic-wind
      void
      (lambda ()
        (write-subu8vector rbytes 0 (u8vector-length rbytes) conn)
        (when (fx> (u8vector-length bbytes) 0)
          (write-subu8vector bbytes 0 (u8vector-length bbytes) conn))
        (force-output conn)
        (let* ((raw  (%read-all-text conn))
               (sep  (%str-idx raw "\r\n\r\n" 0))
               (hdrs (if sep (substring raw 0 sep) raw))
               (resp (if sep (substring raw (fx+ sep 4) (string-length raw)) ""))
               (sp1  (%str-idx hdrs " " 0))
               (sp2  (and sp1 (%str-idx hdrs " " (fx+ sp1 1))))
               (code (if (and sp1 sp2)
                       (or (string->number (substring hdrs (fx+ sp1 1) sp2)) 0)
                       0)))
          (values code hdrs resp)))
      (lambda ()
        (with-catch void (lambda () (close-port conn)))))))

(def quiescent-crucible-http-serving-test
  (test-suite "Server.http-plane turn-quiescent tile-crucible HTTP/1.1 + SSE serving"

    (test-case "1. Live loopback TCP telemetry, immediate quiescent /adapt, fail-closed CAS/jitter & /rollback"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord (reset-server-quiescent-crucible-coordinator!
                          initial-machine: AppleSiliconProMachine.))
                 (srv   (start-tile-crucible-http-server!
                          port:        0
                          coordinator: coord))
                 (port  (tile-crucible-http-server-port srv)))
            (dynamic-wind
              void
              (lambda ()
                ;; 1) Initial telemetry check (`epoch 1`)
                (let-values (((c0 _h0 b0) (%http-roundtrip port "GET" "/v1/tile-crucible/telemetry")))
                  (let ((j0 (%parse-json b0)))
                    (check c0 => 200)
                    (check (hash-get j0 "ok") => #t)
                    (check (hash-get j0 "active_epoch_id") => 1)
                    (check (hash-get j0 "quiescent") => #t)
                    (check (hash-get j0 "weight_reloads") => 0)
                    (check (hash-get j0 "torn_reads") => 0)))
                ;; 2) Path-traversal / delimiter smuggling fails closed (`404`)
                (let-values (((c-sm _hs b-sm) (%http-roundtrip port "GET" "/v1/tile-crucible/..")))
                  (check c-sm => 404)
                  (check (hash-get (%parse-json b-sm) "ok") => #f))
                ;; 3) Immediate quiescent shadow adaptation (`POST /v1/tile-crucible/adapt`)
                (let-values (((c1 _h1 b1)
                              (%http-roundtrip
                                port "POST" "/v1/tile-crucible/adapt"
                                "{\"preset\":\"apple-silicon-combat\",\"actuator_mode\":\"mock\",\"warmup_iters\":1,\"timed_iters\":2}")))
                  (let* ((j1  (%parse-json b1))
                         (sw1 (hash-get j1 "swap_receipt")))
                    (check c1 => 200)
                    (check (hash-get j1 "ok") => #t)
                    (check (hash-get j1 "outcome") => "committed-quiescent")
                    (check (> (hash-get j1 "promoted_op_count") 0) => #t)
                    (check (> (hash-get j1 "hardware_dispatches") 0) => #t)
                    (check (hash-get sw1 "epoch_id") => 2)
                    (check (hash-get sw1 "selected_route") => "quiescent-reuse-kv")
                    (check (hash-get sw1 "weight_reloads") => 0)
                    (check (hash-get sw1 "torn_reads") => 0)))
                ;; 4) Stale `expected_base_gen` returns `409 Conflict`
                (let-values (((c-cas _hc b-cas)
                              (%http-roundtrip
                                port "POST" "/v1/tile-crucible/adapt"
                                "{\"preset\":\"fused-rmsnorm-swiglu-ffn\",\"actuator_mode\":\"mock\",\"expected_base_gen\":1}")))
                  (check c-cas => 409)
                  (check (hash-get (%parse-json b-cas) "outcome") => "stale-base-gen-conflict"))
                ;; 5) Host jitter > 15% returns `422 Unprocessable Entity`
                (let-values (((c-jit _hj b-jit)
                              (%http-roundtrip
                                port "POST" "/v1/tile-crucible/adapt"
                                "{\"preset\":\"fused-rmsnorm-swiglu-ffn\",\"actuator_mode\":\"mock\",\"host_jitter_pct\":24}")))
                  (check c-jit => 422)
                  (check (hash-get (%parse-json b-jit) "outcome") => "rejected-unsafe"))
                ;; 6) O(1) monotonic rollback (`POST /v1/tile-crucible/rollback`) -> `epoch 3`
                (let-values (((c-rb _hr b-rb)
                              (%http-roundtrip port "POST" "/v1/tile-crucible/rollback" "{}")))
                  (let* ((j-rb (%parse-json b-rb))
                         (swr  (hash-get j-rb "swap_receipt")))
                    (check c-rb => 200)
                    (check (hash-get swr "outcome") => "rolled-back-monotonic")
                    (check (hash-get swr "epoch_id") => 3)
                    (check (eq? (active-machine-profile) AppleSiliconProMachine.) => #t))))
              (lambda ()
                (stop-tile-crucible-http-server! srv)))))
        clear-authoritative-machine-profile!))

    (test-case "2. Concurrent live SSE `<think>` + tool turn pins operator catalog while HTTP /adapt stages & commits at turn boundary"
      (dynamic-wind
        clear-authoritative-machine-profile!
        (lambda ()
          (let* ((coord         (reset-server-quiescent-crucible-coordinator!
                                  initial-machine: AppleSiliconProMachine.))
                 (turn-entered  (make-completion 'sse-turn-entered))
                 (allow-finish  (make-completion 'sse-allow-finish))
                 (sse-done      (make-completion 'sse-turn-done))
                 (base-op-cnt   (length (.@ (.@ AppleSiliconProMachine. ops) ops)))
                 (mid-tear-seen #f)
                 (turn-fn
                   (lambda (_req-obj _is-chat? _stream? pinned-snap _live-coord)
                     (let ((ep0 (.@ pinned-snap epoch-id))
                           (op0 (length (.@ (.@ (active-machine-profile) ops) ops))))
                       (completion-post! turn-entered #t)
                       (completion-wait! allow-finish)
                       ;; Even AFTER `/v1/tile-crucible/adapt` finished staging on another TCP connection,
                       ;; `(active-machine-profile)` inside this SSE turn MUST remain 100% pinned!
                       (let ((op1 (length (.@ (.@ (active-machine-profile) ops) ops))))
                         (unless (and (fx= ep0 1) (fx= op0 base-op-cnt) (fx= op1 base-op-cnt))
                           (set! mid-tear-seen #t))
                         (values 200 "text/event-stream"
                                 (string-append
                                   "data: {\"id\":\"sse-1\",\"epoch\":" (number->string ep0)
                                   ",\"ops_before\":" (number->string op0)
                                   ",\"ops_after\":" (number->string op1) "}\n\n"
                                   "data: [DONE]\n\n"))))))
                 (srv  (start-tile-crucible-http-server!
                         port:         0
                         coordinator:  coord
                         turn-handler: turn-fn))
                 (port (tile-crucible-http-server-port srv)))
            (dynamic-wind
              void
              (lambda ()
                ;; Launch Client A: streaming SSE chat request with `tools` array
                (thread-start!
                  (make-thread
                    (lambda ()
                      (let-values (((code hdrs body)
                                    (%http-roundtrip
                                      port "POST" "/v1/chat/completions"
                                      "{\"model\":\"qwen\",\"stream\":true,\"tools\":[{\"type\":\"function\"}],\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}")))
                        (completion-post! sse-done (list code hdrs body))))))
                ;; Wait until Client A is inside the pinned SSE `<think>` + tool turn
                (completion-wait! turn-entered)
                ;; Client B: concurrently trigger shadow crucible hot-swap over HTTP!
                (let-values (((c-ad _ha b-ad)
                              (%http-roundtrip
                                port "POST" "/v1/tile-crucible/adapt"
                                "{\"preset\":\"apple-silicon-combat\",\"actuator_mode\":\"mock\",\"warmup_iters\":1,\"timed_iters\":2}")))
                  (let ((j-ad (%parse-json b-ad)))
                    (check c-ad => 200)
                    (check (hash-get j-ad "ok") => #t)
                    ;; Must defer (`staged-for-quiescent-boundary`) while SSE turn is open!
                    (check (hash-get j-ad "outcome") => "staged-for-quiescent-boundary")
                    (check (eq? (active-machine-profile) AppleSiliconProMachine.) => #t)))
                ;; Release Client A's SSE stream to emit `[DONE]` and close the turn
                (completion-post! allow-finish #t)
                (let* ((sse-res  (completion-wait! sse-done))
                       (sse-code (car sse-res))
                       (sse-body (caddr sse-res)))
                  (check sse-code => 200)
                  (check mid-tear-seen => #f)
                  (check (and (%str-idx sse-body "data: [DONE]" 0) #t) => #t))
                ;; Right after SSE turn boundary closed, telemetry MUST show `epoch_id == 2` and `boundary_commits == 1`!
                (let-values (((c-t _ht b-t) (%http-roundtrip port "GET" "/v1/tile-crucible/telemetry")))
                  (let ((j-t (%parse-json b-t)))
                    (check c-t => 200)
                    (check (hash-get j-t "active_epoch_id") => 2)
                    (check (hash-get j-t "adaptation_tier") => "dynamic-ai-adapted")
                    (check (> (hash-get j-t "active_op_count") base-op-cnt) => #t)
                    (check (hash-get j-t "staged_deferrals") => 1)
                    (check (hash-get j-t "boundary_commits") => 1)
                    (check (hash-get j-t "has_pending_staged") => #f)
                    (check (hash-get j-t "weight_reloads") => 0)
                    (check (hash-get j-t "torn_reads") => 0)
                    (check (hash-get j-t "turn_unwind_faults") => 0))))
              (lambda ()
                (stop-tile-crucible-http-server! srv)))))
        clear-authoritative-machine-profile!))))
