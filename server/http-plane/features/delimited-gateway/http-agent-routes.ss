;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 50 Modular Sibling: Delimited-Control Agentic HTTP/REST Routes &
;;; Unified Telemetry (`server/http-plane/features/delimited-gateway/http-agent-routes.ss`).
;;;   Uses native Gerbil `:std/encoding/json` (`string->json`, `json->string`,
;;;   `json->u8vector`) for all RFC-8259 JSON parsing and serialization.
;;;   Session DAG routes (`/v1/sessions/*`) are cleanly split into sibling
;;;   `server/http-plane/features/delimited-gateway/http-session-routes.ss`.
;;;   Owns:
;;;     - Shared JSON/HTTP helpers (`http-str-contains?`, `http-parse-json`,
;;;       `http-json-int`, `http-json-string`, `http-send-json!`,
;;;       `http-send-sse-json!`, `http-model-slot-from-req`)
;;;     - `GET /v1/telemetry` -> Lock-free unified delimited-control telemetry
;;;     - `POST /v1/fork` -> COW multi-shot counterfactual cross-model fork
;;;     - `POST /v1/hibernate` -> FNV-1a-sealed continuation cut + 0 MiB Worker exit
;;;     - `POST /v1/resume` -> Fail-closed FNV-1a verify + cold-boot new Worker PID
;;;     - `POST /v1/agent/tool-loop` -> Zero-RAM-park (`active_big=0`) SSE tool-loop
;;;     - `POST /v1/search` -> 3-prompt COW pruned search + OS SIGKILL self-heal

(import :std/sync/atomic :std/encoding/json
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-command-line)
        (only-in :tao3k/kontinuum/std/ops/runtime-paths runtime-scratch-path)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK host-http-status-from-string host-http-response-write! host-http-response-begin!
                 host-transport-buffered-writer-write host-transport-buffered-writer-write-string-utf8
                 host-transport-buffered-writer-flush!)
        (only-in :tao3k/kontinuum/std/codec/objects
                 still-wire-ring-try-borrow-slot! still-wire-ring-release-slot!)
        (only-in :tao3k/kontinuum/server/wire/epistemic-wire-codec
                 default-sse-wire-ring encode-sse-delta-into!
                 encode-sse-delta-u8 encode-sse-reasoning-delta-into!
                 encode-sse-reasoning-delta-u8 +sse-done-still-u8+)
        (only-in :clan/poo/object .@ .has? object?)
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/stratum-graph-wire idwr-stratum-graph-telemetry)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/epistemic-collapse-gateway
                 idwr-ecc-telemetry-hash idwr-ecc-revoke-world-epoch!)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.))

(export
  (struct-out http-response-sink)
  open-http-response-sink
  http-sse-started?
  http-begin-sse!
  http-str-contains?
  http-parse-json-strict
  http-parse-json
  http-json-int
  http-json-string
  http-send-json!
  http-send-sse-json!
  http-send-sse-delta!
  http-send-sse-reasoning-delta!
  http-send-sse-done!
  http-model-slot-from-req
  handle-http-telemetry!
  handle-http-fork!
  handle-http-hibernate!
  handle-http-resume!
  handle-http-tool-loop!
  handle-http-resilient-search! http-agent-routes-fault-count reset-http-agent-routes-fault-count!)

(def *http-agent-routes-fault-count* (make-atomic-fxbox 0))
(def (http-agent-routes-fault-count) => :fixnum (atomic-fxbox-ref *http-agent-routes-fault-count* (memory-order acquire)))
(def (reset-http-agent-routes-fault-count!) => :void (atomic-fxbox-set! *http-agent-routes-fault-count* 0 (memory-order release)) (void))
(def (%http-agent-routes-record-fault! _e) (atomic-fxbox-fetch-add! *http-agent-routes-fault-count* 1 (memory-order relaxed)) (void))
(def (%http-agent-routes-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *http-agent-routes-fault-count* 1 (memory-order relaxed)) #f)

(def %json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (http-str-contains? hay needle)
  (and (string? hay) (string? needle) (rc-string-contains? hay needle)))

;;; Fail-closed JSON object parser (`ADR-0172`): returns an empty hash table ONLY
;;; for empty/whitespace-only bodies (e.g. GET or empty POST), returns the parsed
;;; hash table for valid JSON objects, and returns `#f` on any malformed or non-object
;;; non-empty body.
(def (http-parse-json-strict body)
  (if (not (string? body))
    #f
    (let* ((n (string-length body))
           (all-ws?
            (let lp ((i 0))
              (cond
               ((fx>= i n) #t)
               ((let ((c (string-ref body i)))
                  (or (char=? c #\space) (char=? c #\tab)
                      (char=? c #\newline) (char=? c #\return)))
                (lp (fx+ i 1)))
               (else #f)))))
      (if all-ws?
        (make-hash-table)
        (with-catch
          %http-agent-routes-record-fault-false!
          (lambda ()
            (let ((obj (string->json body %json-read-opts)))
              (if (hash-table? obj) obj #f))))))))

(def (http-parse-json body)
  (http-parse-json-strict body))

(def (http-json-int obj key default-val)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (if (and (integer? v) (exact? v)) v default-val)))

(def (http-json-string obj key default-val)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (if (string? v) v default-val)))

(defstruct http-response-sink (resp writer-box) final: #t)

(def (open-http-response-sink resp)
  (make-http-response-sink resp (make-atomic-box #f)))

(def (http-sse-started? (sink : http-response-sink)) => :boolean
  (and (atomic-box-ref (http-response-sink-writer-box sink) (memory-order acquire)) #t))

(def (http-begin-sse! (sink : http-response-sink))
  (atomic-box-get-or-init!
    (http-response-sink-writer-box sink)
    (lambda ()
      (host-http-response-begin!
        (http-response-sink-resp sink)
        OK
        '(("Content-Type" . "text/event-stream; charset=utf-8")
          ("Cache-Control" . "no-cache")
          ("X-Accel-Buffering" . "no"))))))

(def (http-send-json! (sink : http-response-sink) status-str obj)
  (let ((st       (if (string? status-str) (host-http-status-from-string status-str) status-str))
        (body-u8  (if (string? obj) (string->utf8 obj) (json->u8vector obj))))
    (host-http-response-write! (http-response-sink-resp sink)
                               st
                               '(("Content-Type" . "application/json; charset=utf-8"))
                               body-u8)))

(def (http-send-sse-json! (sink : http-response-sink) obj)
  (let ((bw      (http-begin-sse! sink))
        (payload (string-append "data: " (json->string obj) "\n\n")))
    (host-transport-buffered-writer-write-string-utf8 bw payload)
    (host-transport-buffered-writer-flush! bw)))

(def (http-send-sse-delta! (sink : http-response-sink) (req-id : :string) (piece : :string) (model-id : :string))
  (let ((bw (http-begin-sse! sink))
        (ts (now-epoch-s)))
    (let-values (((idx buf) (still-wire-ring-try-borrow-slot! default-sse-wire-ring)))
      (if (fx>= idx 0)
        (unwind-protect
          (let ((len (encode-sse-delta-into! (:- buf :u8vector) 0 #t req-id ts model-id 0 piece)))
            (if (fx>= len 0)
              (host-transport-buffered-writer-write bw (:- buf :u8vector) 0 len)
              (let ((fb (encode-sse-delta-u8 #t req-id ts model-id 0 piece)))
                (host-transport-buffered-writer-write bw fb 0 (u8vector-length fb))))
            (host-transport-buffered-writer-flush! bw))
          (still-wire-ring-release-slot! default-sse-wire-ring idx))
        (let ((fb (encode-sse-delta-u8 #t req-id ts model-id 0 piece)))
          (host-transport-buffered-writer-write bw fb 0 (u8vector-length fb))
          (host-transport-buffered-writer-flush! bw))))))

(def (http-send-sse-reasoning-delta! (sink : http-response-sink) (req-id : :string) (piece : :string) (model-id : :string))
  (let ((bw (http-begin-sse! sink))
        (ts (now-epoch-s)))
    (let-values (((idx buf) (still-wire-ring-try-borrow-slot! default-sse-wire-ring)))
      (if (fx>= idx 0)
        (unwind-protect
          (let ((len (encode-sse-reasoning-delta-into! (:- buf :u8vector) 0 req-id ts model-id 0 piece)))
            (if (fx>= len 0)
              (host-transport-buffered-writer-write bw (:- buf :u8vector) 0 len)
              (let ((fb (encode-sse-reasoning-delta-u8 req-id ts model-id 0 piece)))
                (host-transport-buffered-writer-write bw fb 0 (u8vector-length fb))))
            (host-transport-buffered-writer-flush! bw))
          (still-wire-ring-release-slot! default-sse-wire-ring idx))
        (let ((fb (encode-sse-reasoning-delta-u8 req-id ts model-id 0 piece)))
          (host-transport-buffered-writer-write bw fb 0 (u8vector-length fb))
          (host-transport-buffered-writer-flush! bw))))))

(def (http-send-sse-done! (sink : http-response-sink))
  (let ((bw (http-begin-sse! sink)))
    (host-transport-buffered-writer-write bw +sse-done-still-u8+ 0 (u8vector-length +sse-done-still-u8+))
    (host-transport-buffered-writer-flush! bw)))

(def (http-model-slot-from-req req raw-body (key "model") (gw #f))
  (let ((m (http-json-string req key "")))
    (delimited-gateway-resolve-model-slot gw m raw-body)))

(def (%gw-read-hibernated gw)
  (delimited-gateway-flag-ref (.@ gw hibernated-atomic)))

(def (%gw-write-hibernated! gw val)
  (delimited-gateway-flag-set! (.@ gw hibernated-atomic) val))

(def (%gw-arm-barrier! gw)
  (delimited-gateway-counter-set! (.@ gw barrier-armed-atomic) 1))

(def (handle-http-telemetry! gw conn)
  ;; Lock-free unified delimited-control telemetry (zero Worker TCP traffic!)
  (let* ((plane (.@ gw plane))
         (eng   (.@ gw search-eng))
         (sess  (.@ gw session))
         (hib?  (not (not (%gw-read-hibernated gw))))
         (vm    (darwin-vm-pressure-probe (adaptive-desktop-headroom-mib)))
         (avail (cdr (assq 'avail-ram-mb vm))))
    (http-send-json! conn "200 OK"
      (hash ("status" "ok")
            ("coord_gpu_mb" 0)
            ("macOS_avail_mb" avail)
            ("hibernated" hib?)
            ("worker_pid" (if hib? 0 (session-worker-pid sess)))
            ("max_active_big" (atomic-box-ref (.@ plane max-active-big-box)))
            ("max_in_flight_big" (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)))
            ("serialized_ops" (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)))
            ("sigkill_recovered" (atomic-box-ref (.@ eng crashes-recovered-box)))
            ("disconnect_aborts" (delimited-gateway-counter-ref (.@ gw disconnect-aborts-atomic)))
            ("disconnect_tokens_saved" (delimited-gateway-counter-ref (.@ gw tokens-saved-atomic)))
            ("tool_park_reclaimed_mb" (atomic-box-ref (.@ plane tool-park-reclaim-box)))
            ("search_branches_pruned" (atomic-box-ref (.@ eng branches-pruned-box)))
            ("search_tokens_saved" (atomic-box-ref (.@ eng tokens-saved-box)))
            ("named_sessions" (timeline-session-count (.@ gw timeline-store)))
            ("total_nan_inf" (atomic-box-ref (.@ plane total-nan-box)))
            ("acceleration" (or (and (.has? gw last-accel-telem-atomic)
                                     (atomic-box-ref (.@ gw last-accel-telem-atomic) (memory-order acquire)))
                                (hash)))
            ("stratum_graph" (idwr-stratum-graph-telemetry))
            ("epistemic_collapse_continuum" (idwr-ecc-telemetry-hash))
            ("l0_morphism_gateway" (l0gw.l0-morphism-gateway-metrics-hash))
            ("dynamic_config" (delimited-gateway-health-config-summary gw))))))

(def (handle-http-fork! gw conn body with-admission!)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-json-body")))
      (let ((raw-max (rc-opt-exact-int req "max_tokens" 6 1 +rc-max-u32+)))
        (if (eq? raw-max 'invalid)
          (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-max-tokens")))
          (with-admission! gw
            (lambda ()
              (let* ((plane    (.@ gw plane))
                     (max-toks (max 2 (min 32 raw-max)))
                     (branches
                       (with-idwr-control-plane plane
                         (lambda ()
                           (with-epistemic-fork-scope plane
                             (lambda ()
                               (let ((slot (idwr-eff-fork-epistemic! plane '(1 2))))
                                 (idwr-eff-decode! plane body slot max-toks (adaptive-desktop-headroom-mib))))))))
                     (g-res  (cdr (assq 1 branches)))
                     (q-res  (cdr (assq 2 branches)))
                     (g-toks (cdr (assq 'total-tokens g-res)))
                     (q-toks (cdr (assq 'total-tokens q-res)))
                     (max-ab (atomic-box-ref (.@ plane max-active-big-box))))
                (http-send-json! conn "200 OK"
                  (hash ("forked" #t)
                        ("multishot_promoted" #t)
                        ("branches" 2)
                        ("gemma_tokens" g-toks)
                        ("qwen_tokens" q-toks)
                        ("max_active_big" max-ab)
                        ("coord_gpu_mb" 0)))))))))))

(def (handle-http-hibernate! gw conn body with-admission!)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-json-body")))
      (let* ((m-str    (rc-opt-string req "model" ""))
             (raw-pre  (rc-opt-exact-int req "pre_tokens" 4 1 +rc-max-u32+))
             (raw-rem  (rc-opt-exact-int req "remaining_tokens" 4 1 +rc-max-u32+)))
        (if (rc-any-invalid? (list m-str raw-pre raw-rem))
          (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-hibernate-parameter")))
          (with-admission! gw
            (lambda ()
              (let* ((sess     (.@ gw session))
                     (plane    (.@ gw plane))
                     (ckptr    (.@ gw ckptr))
                     (pre-toks (max 2 (min 16 raw-pre)))
                     (rem-toks (max 2 (min 16 raw-rem)))
                     (path     (runtime-scratch-path (string-append "kont_http_hib_" (number->string (.@ gw http-port)) ".ckpt"))))
                (let-values (((_is-g slot _mid) (http-model-slot-from-req req body "model" gw)))
                  (let* ((hib
                           (with-hibernating-continuation ckptr sess
                             (lambda ()
                               (let* ((pre (with-idwr-control-plane plane
                                             (lambda () (idwr-eff-decode! plane body slot pre-toks (adaptive-desktop-headroom-mib)))))
                                      (cur (cdr (assq 'last-token-id pre)))
                                      (ple (cdr (assq 'total-ple-lookups pre))))
                                 (idwr-eff-hibernate-at-cut!
                                   ckptr path slot cur (+ pre-toks rem-toks) pre-toks ple rem-toks 42)))))
                         (old-pid   (cdr (assq 'hibernated-pid hib)))
                         (cand-port (+ (.@ sess tcp-port) 1))
                         (next-port (if (= cand-port (.@ gw http-port)) (+ cand-port 1) cand-port)))
                    (%gw-write-hibernated! gw (list path old-pid next-port))
                    (idwr-ecc-revoke-world-epoch!)
                    (l0gw.delimited-gateway-l0-revoke-dred!)
                    (http-send-json! conn "200 OK"
                      (hash ("hibernated" #t)
                            ("worker_rss_mb" 0)
                            ("hibernated_pid" old-pid)
                            ("seal" (cdr (assq 'seal hib)))
                            ("cursor_tok" (cdr (assq 'cursor-tok hib)))))))))))))))

(def (handle-http-resume! gw conn with-admission!)
  (with-admission! gw
    (lambda ()
      (let ((hinfo (%gw-read-hibernated gw)))
        (if (not hinfo)
          (http-send-json! conn "400 Bad Request" (hash ("error" "not_hibernated")))
          (let* ((path     (list-ref hinfo 0))
                 (old-pid  (list-ref hinfo 1))
                 (new-port (list-ref hinfo 2))
                 (cut      (continuation-checkpoint-load path)))
            (if (not cut)
              (http-send-json! conn "400 Bad Request" (hash ("error" "invalid_checkpoint_seal")))
              (let* ((sess     (.@ gw session))
                     (plane    (.@ gw plane))
                     (slot     (cdr (assq 'slot cut)))
                     (cursor   (cdr (assq 'cursor-tok cut)))
                     (rem-toks (cdr (assq 'remaining-toks cut))))
                (session-open-worker! sess (car (host-process-command-line)) new-port)
                (let* ((new-pid (session-worker-pid sess))
                       (post    (with-idwr-control-plane plane
                                  (lambda () (idwr-eff-decode! plane "HTTP cold-boot resume" slot rem-toks (adaptive-desktop-headroom-mib) 0 cursor))))
                       (ptoks   (cdr (assq 'total-tokens post)))
                       (max-ab  (atomic-box-ref (.@ plane max-active-big-box))))
                  (%gw-write-hibernated! gw #f)
                  (http-send-json! conn "200 OK"
                    (hash ("resumed" #t)
                          ("seal_verified" #t)
                          ("old_pid" old-pid)
                          ("new_pid" new-pid)
                          ("pid_distinct" (and (> new-pid 0) (not (= new-pid old-pid))))
                          ("post_tokens" ptoks)
                          ("max_active_big" max-ab)
                          ("coord_gpu_mb" 0))))))))))))

(def (handle-http-tool-loop! gw conn body with-admission!)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-json-body")))
      (let* ((pre-m-str   (rc-opt-string req "model" ""))
             (post-m-str  (rc-opt-string req "post_model" ""))
             (raw-pre-n   (rc-opt-exact-int req "pre_tokens" 6 1 +rc-max-u32+))
             (raw-post-n  (rc-opt-exact-int req "post_tokens" 6 1 +rc-max-u32+)))
        (if (rc-any-invalid? (list pre-m-str post-m-str raw-pre-n raw-post-n))
          (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-tool-loop-parameter")))
          (with-admission! gw
            (lambda ()
              (let-values (((pre-compact? pre-slot pre-model)
                            (delimited-gateway-resolve-model-slot gw pre-m-str body))
                           ((post-compact? post-slot-raw post-model-raw)
                            (if (fx> (string-length post-m-str) 0)
                              (delimited-gateway-resolve-model-slot gw post-m-str "")
                              (values #f #f #f))))
                (let* ((pre-tok     (gateway-resolve-slot-tokenizer gw pre-slot))
                       (post-slot   (if post-slot-raw post-slot-raw pre-slot))
                       (post-model  (if post-model-raw post-model-raw pre-model))
                       (post-tok    (if post-slot-raw
                                      (gateway-resolve-slot-tokenizer gw post-slot)
                                      pre-tok))
                       (pre-n       (max 2 (min 32 raw-pre-n)))
                       (post-n      (max 2 (min 32 raw-post-n)))
                       (plane       (.@ gw plane))
                       (strm        (.@ gw streamer))
                       (disconn?    (make-atomic-box #f)))
                (def (send-sse! obj)
                  (unless (atomic-box-ref disconn?)
                    (with-catch
                      (lambda (_e) (%http-agent-routes-record-fault! _e) (atomic-box-try-set-once! disconn? #t))
                      (lambda () (http-send-sse-json! conn obj)))))
                (def (stream-phase! slot model-id tok prompt-text ntoks)
                  (unless (atomic-box-ref disconn?)
                    (with-token-stream-handler
                      strm
                      (lambda (_step _tid piece)
                        (unless (atomic-box-ref disconn?)
                          (with-catch
                            (lambda (_e) (%http-agent-routes-record-fault! _e) (atomic-box-try-set-once! disconn? #t))
                            (lambda () (http-send-sse-delta! conn "chatcmpl-kont-agent" piece model-id)))))
                      (lambda (_step _tid _piece) (atomic-box-ref disconn?))
                      (lambda ()
                        (idwr-eff-stream-decode! plane strm tok prompt-text slot ntoks 2 (adaptive-desktop-headroom-mib))))))
                (with-catch
                  (lambda (_e) (%http-agent-routes-record-fault! _e) (atomic-box-set! disconn? #t))
                  (lambda () (http-begin-sse! conn)))
                (%gw-arm-barrier! gw)
                (unless (atomic-box-ref disconn?)
                  (with-idwr-commit-barrier
                    (lambda ()
                      (with-idwr-control-plane plane
                        (lambda ()
                          (stream-phase! pre-slot pre-model pre-tok body pre-n)
                          (unless (atomic-box-ref disconn?)
                            (let ((tool-obs
                                    (idwr-eff-tool-suspend! plane
                                      (lambda ()
                                        (let* ((vm      (darwin-vm-pressure-probe (adaptive-desktop-headroom-mib)))
                                               (avail   (cdr (assq 'avail-ram-mb vm)))
                                               (park-ab (atomic-box-ref (.@ plane tool-park-active-box)))
                                               (recl-mb (atomic-box-ref (.@ plane tool-park-reclaim-box)))
                                               (prss-mb (atomic-box-ref (.@ plane tool-park-rss-box))))
                                          (list avail park-ab recl-mb prss-mb))))))
                              (send-sse!
                                (hash ("id" "chatcmpl-kont-agent")
                                      ("object" "chat.completion.tool_result")
                                      ("tool_name" "darwin_memory_inspect")
                                      ("macOS_avail_mb" (list-ref tool-obs 0))
                                      ("parked_active_big" (list-ref tool-obs 1))
                                      ("parked_reclaimed_mb" (list-ref tool-obs 2))
                                      ("parked_rss_mb" (list-ref tool-obs 3))))
                              (stream-phase! post-slot post-model post-tok
                                             (string-append "Tool result avail=" (number->string (list-ref tool-obs 0)))
                                             post-n)))))))
                  (unless (atomic-box-ref disconn?)
                    (with-catch %http-agent-routes-record-fault!
                      (lambda () (http-send-sse-done! conn))))))))))))))

(def (handle-http-resilient-search! gw conn body with-admission!)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-json-body")))
      (let* ((raw-probe (rc-opt-exact-int req "probe_tokens" 4 1 +rc-max-u32+))
             (raw-full  (rc-opt-exact-int req "branch_tokens" 12 1 +rc-max-u32+)))
        (if (rc-any-invalid? (list raw-probe raw-full))
          (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-search-parameter")))
          (with-admission! gw
            (lambda ()
              (let* ((plane    (.@ gw plane))
                     (eng      (.@ gw search-eng))
                     (sess     (.@ gw session))
                     (probe-n  (max 2 (min 8 raw-probe)))
                     (full-n   (max 6 (min 24 raw-full)))
                     (prune-sv (max 4 (- (+ full-n probe-n) probe-n)))
                     (disconn? (make-atomic-box #f)))
                (def (send-sse! obj)
                  (unless (atomic-box-ref disconn?)
                    (with-catch
                      (lambda (_e) (%http-agent-routes-record-fault! _e) (atomic-box-try-set-once! disconn? #t))
                      (lambda () (http-send-sse-json! conn obj)))))
                (with-catch
                  (lambda (_e) (%http-agent-routes-record-fault! _e) (atomic-box-set! disconn? #t))
                  (lambda () (http-begin-sse! conn)))
                (%gw-arm-barrier! gw)
                (unless (atomic-box-ref disconn?)
                  (let* ((candidates (list (list 'gemma-30l 1 full-n #f)
                                           (list 'low-conf-pruned 1 (+ full-n probe-n) #t)
                                           (list 'qwen-40l 2 full-n #f)))
                         (_results
                           (with-resilient-continuation-supervisor eng
                             (lambda ()
                               (with-pruned-epistemic-tree eng
                                 (lambda ()
                                   (let* ((cand   (idwr-eff-branch-choice! eng candidates))
                                          (bname  (list-ref cand 0))
                                          (slot   (list-ref cand 1))
                                          (ntoks  (list-ref cand 2))
                                          (prune? (list-ref cand 3)))
                                     (if prune?
                                       (begin
                                         (idwr-eff-resilient-decode! eng body slot probe-n (adaptive-desktop-headroom-mib))
                                         (send-sse!
                                           (hash ("object" "search.branch_pruned")
                                                 ("branch" (symbol->string bname))
                                                 ("probe_tokens" probe-n)
                                                 ("saved_tokens" prune-sv)))
                                         (idwr-eff-prune-branch! eng prune-sv 'low-entropy-confidence))
                                       (let ((res (idwr-eff-resilient-decode! eng body slot ntoks (adaptive-desktop-headroom-mib))))
                                         (send-sse!
                                           (hash ("object" "search.branch_complete")
                                                 ("branch" (symbol->string bname))
                                                 ("tokens" (cdr (assq 'total-tokens res)))
                                                 ("ple_lookups" (cdr (assq 'total-ple-lookups res)))))
                                         res))))))))
                         (explored (atomic-box-ref (.@ eng branches-explored-box)))
                         (pruned   (atomic-box-ref (.@ eng branches-pruned-box)))
                         (saved    (atomic-box-ref (.@ eng tokens-saved-box)))
                         (healed   (atomic-box-ref (.@ eng crashes-recovered-box)))
                         (max-ab   (atomic-box-ref (.@ plane max-active-big-box)))
                         (cur-pid  (session-worker-pid sess)))
                    (send-sse!
                      (hash ("object" "search.summary")
                            ("branches_explored" explored)
                            ("branches_pruned" pruned)
                            ("tokens_saved" saved)
                            ("sigkill_recovered" healed)
                            ("worker_pid" cur-pid)
                            ("max_active_big" max-ab)
                            ("coord_gpu_mb" 0)))
                    (unless (atomic-box-ref disconn?)
                      (with-catch %http-agent-routes-record-fault!
                        (lambda () (http-send-sse-done! conn))))))))))))))
