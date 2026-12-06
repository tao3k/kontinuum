;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 43 Modular Sibling: Delimited-Control Agentic HTTP/REST Routes &
;;; Unified Telemetry (`server/delimited-control/http-agent-routes.ss`).
;;;   Split cleanly from `http-sse.ss` (`661L -> ~270L`) so every server module
;;;   remains compact (`< 400L`) and auto-discovered via Yuanxu `build.ss`.
;;;   Owns:
;;;     - Shared pure HTTP/JSON helpers (`http-json-escape`, `http-str-contains?`,
;;;       `http-extract-json-int`, `http-send-json!`)
;;;     - `GET  /v1/telemetry`       -> Lock-free unified delimited-control telemetry
;;;     - `POST /v1/fork`            -> COW multi-shot counterfactual cross-model fork
;;;     - `POST /v1/hibernate`       -> FNV-1a-sealed continuation cut + 0 MiB Worker exit
;;;     - `POST /v1/resume`          -> Fail-closed FNV-1a verify + cold-boot new Worker PID
;;;     - `POST /v1/agent/tool-loop` -> Zero-RAM-park (`active_big=0`) SSE tool-loop
;;;     - `POST /v1/search`          -> 3-prompt COW pruned search + OS SIGKILL self-heal

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/streaming
        :tao3k/kontinuum/server/delimited-control/session-timeline)

(export
  http-json-escape
  http-str-contains?
  http-extract-json-int
  http-extract-json-string
  http-send-json!
  handle-http-telemetry!
  handle-http-session-turn!
  handle-http-session-rewind!
  handle-http-session-list!
  handle-http-fork!
  handle-http-hibernate!
  handle-http-resume!
  handle-http-tool-loop!
  handle-http-resilient-search!)

(def (http-json-escape s)
  (let ((n (string-length s)))
    (let lp ((i 0) (acc '()))
      (if (>= i n)
        (apply string-append (reverse acc))
        (let ((ch (string-ref s i)))
          (lp (+ i 1)
              (cons (cond ((char=? ch #\") "\\\"")
                          ((char=? ch #\\) "\\\\")
                          ((char=? ch #\newline) "\\n")
                          ((char=? ch #\return) "\\r")
                          ((char=? ch #\tab) "\\t")
                          ((< (char->integer ch) 32) " ")
                          (else (string ch)))
                    acc)))))))

(def (http-str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (> nn hn)
      #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (http-extract-json-int body key default-val)
  (let* ((pat (string-append "\"" key "\""))
         (bn (string-length body))
         (pn (string-length pat)))
    (let lp ((i 0))
      (if (> (+ i pn) bn)
        default-val
        (if (string=? (substring body i (+ i pn)) pat)
          (let skip ((j (+ i pn)))
            (if (and (< j bn) (not (char-numeric? (string-ref body j))))
              (skip (+ j 1))
              (let num ((k j) (v 0))
                (if (and (< k bn) (char-numeric? (string-ref body k)))
                  (num (+ k 1) (+ (* v 10) (- (char->integer (string-ref body k)) 48)))
                  (if (> k j) v default-val)))))
          (lp (+ i 1)))))))

(def (http-extract-json-string body key default-val)
  (let* ((pat (string-append "\"" key "\""))
         (bn (string-length body))
         (pn (string-length pat)))
    (let lp ((i 0))
      (if (> (+ i pn) bn)
        default-val
        (if (string=? (substring body i (+ i pn)) pat)
          (let find-colon ((j (+ i pn)))
            (cond
             ((>= j bn) default-val)
             ((char=? (string-ref body j) #\:)
              (let find-q ((q (+ j 1)))
                (cond
                 ((>= q bn) default-val)
                 ((char=? (string-ref body q) #\")
                  (let scan ((k (+ q 1)))
                    (cond
                     ((>= k bn) default-val)
                     ((char=? (string-ref body k) #\")
                      (substring body (+ q 1) k))
                     (else (scan (+ k 1))))))
                 (else (find-q (+ q 1))))))
             (else (find-colon (+ j 1)))))
          (lp (+ i 1)))))))

(def (http-send-json! conn status-str body)
  (display (string-append "HTTP/1.1 " status-str "\r\n"
                          "Content-Type: application/json\r\n"
                          "Content-Length: " (number->string (string-length body)) "\r\n"
                          "Connection: close\r\n\r\n"
                          body)
           conn)
  (force-output conn))

(def (handle-http-telemetry! gw conn)
  ;; Lock-free unified delimited-control telemetry (zero Worker TCP traffic!)
  (let* ((plane ( .@ gw plane))
         (eng   (.@ gw search-eng))
         (sess  (.@ gw session))
         (hib?  (not (not (unbox (.@ gw hibernated-box)))))
         (vm    (darwin-vm-pressure-probe 6144))
         (avail (cdr (assq 'avail-ram-mb vm))))
    (http-send-json! conn "200 OK"
      (string-append
        "{\"status\":\"ok\",\"coord_gpu_mb\":0,"
        "\"macOS_avail_mb\":" (number->string avail) ","
        "\"hibernated\":" (if hib? "true" "false") ","
        "\"worker_pid\":" (number->string (if hib? 0 (session-worker-pid sess))) ","
        "\"max_active_big\":" (number->string (unbox (.@ plane max-active-big-box))) ","
        "\"max_in_flight_big\":" (number->string (unbox (.@ gw max-in-flight-box))) ","
        "\"serialized_ops\":" (number->string (unbox (.@ gw serialized-count-box))) ","
        "\"sigkill_recovered\":" (number->string (unbox (.@ eng crashes-recovered-box))) ","
        "\"disconnect_aborts\":" (number->string (unbox (.@ gw disconnect-aborts-box))) ","
        "\"disconnect_tokens_saved\":" (number->string (unbox (.@ gw tokens-saved-box))) ","
        "\"tool_park_reclaimed_mb\":" (number->string (unbox (.@ plane tool-park-reclaim-box))) ","
        "\"search_branches_pruned\":" (number->string (unbox (.@ eng branches-pruned-box))) ","
        "\"search_tokens_saved\":" (number->string (unbox (.@ eng tokens-saved-box))) ","
        "\"named_sessions\":" (number->string (timeline-session-count (.@ gw timeline-store))) ","
        "\"total_nan_inf\":" (number->string (unbox (.@ plane total-nan-box))) "}"))))

(def (handle-http-session-turn! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-extract-json-string body "session_id" "default"))
             (is-gemma (http-str-contains? body "gemma"))
             (slot     (if is-gemma 1 2))
             (model-id (if is-gemma "gemma-4-26b-a4b" "qwen4-35b-a3b"))
             (max-toks (max 2 (min 32 (http-extract-json-int body "max_tokens" 6))))
             (res      (timeline-step! store plane sid slot model-id body max-toks)))
        (http-send-json! conn "200 OK"
          (string-append
            "{\"session_id\":\"" (http-json-escape sid) "\","
            "\"turn_idx\":" (number->string (cdr (assq 'turn-idx res))) ","
            "\"model\":\"" model-id "\","
            "\"cursor_tok\":" (number->string (cdr (assq 'cursor-tok res))) ","
            "\"tokens\":" (number->string (cdr (assq 'tokens res))) ","
            "\"ple_lookups\":" (number->string (cdr (assq 'ple-lookups res))) ","
            "\"seal\":" (number->string (cdr (assq 'seal res))) ","
            "\"max_active_big\":" (number->string (cdr (assq 'max-active-big res))) ","
            "\"coord_gpu_mb\":0}"))))))

(def (handle-http-session-rewind! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-extract-json-string body "session_id" "default"))
             (tgt-turn (http-extract-json-int body "target_turn" 1))
             (is-gemma (http-str-contains? body "gemma"))
             (slot     (if is-gemma 1 2))
             (model-id (if is-gemma "gemma-4-26b-a4b" "qwen4-35b-a3b"))
             (max-toks (max 2 (min 32 (http-extract-json-int body "max_tokens" 8))))
             (res      (timeline-rewind! store plane sid tgt-turn slot model-id body max-toks)))
        (if (not res)
          (http-send-json! conn "400 Bad Request" "{\"error\":\"invalid_rewind_target_or_seal\"}")
          (http-send-json! conn "200 OK"
            (string-append
              "{\"session_id\":\"" (http-json-escape sid) "\","
              "\"rewound_to_turn\":" (number->string (cdr (assq 'rewound-to-turn res))) ","
              "\"turns_before\":" (number->string (cdr (assq 'turns-before res))) ","
              "\"restored_cursor\":" (number->string (cdr (assq 'restored-cursor res))) ","
              "\"seal_verified\":true,"
              "\"branch_turn\":" (number->string (cdr (assq 'branch-turn res))) ","
              "\"branch_model\":\"" (cdr (assq 'branch-model res)) "\","
              "\"branch_tokens\":" (number->string (cdr (assq 'branch-tokens res))) ","
              "\"branch_ple\":" (number->string (cdr (assq 'branch-ple res))) ","
              "\"branch_cursor\":" (number->string (cdr (assq 'branch-cursor res))) ","
              "\"branch_seal\":" (number->string (cdr (assq 'branch-seal res))) ","
              "\"max_active_big\":" (number->string (cdr (assq 'max-active-big res))) ","
              "\"coord_gpu_mb\":0}")))))))

(def (handle-http-session-list! gw conn)
  (let* ((store (.@ gw timeline-store))
         (rows  (timeline-list-summary store))
         (cnt   (length rows)))
    (http-send-json! conn "200 OK"
      (string-append "{\"session_count\":" (number->string cnt) ",\"coord_gpu_mb\":0}"))))

(def (handle-http-fork! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((plane    (.@ gw plane))
             (max-toks (max 2 (min 32 (http-extract-json-int body "max_tokens" 6))))
             (branches
               (with-idwr-control-plane plane
                 (lambda ()
                   (with-epistemic-fork-scope plane
                     (lambda ()
                       (let ((slot (idwr-eff-fork-epistemic! plane '(1 2))))
                         (idwr-eff-decode! plane body slot max-toks 6144)))))))
             (g-res  (cdr (assq 1 branches)))
             (q-res  (cdr (assq 2 branches)))
             (g-toks (cdr (assq 'total-tokens g-res)))
             (q-toks (cdr (assq 'total-tokens q-res)))
             (max-ab (unbox (.@ plane max-active-big-box))))
        (http-send-json! conn "200 OK"
          (string-append
            "{\"forked\":true,\"multishot_promoted\":true,\"branches\":2,"
            "\"gemma_tokens\":" (number->string g-toks) ","
            "\"qwen_tokens\":" (number->string q-toks) ","
            "\"max_active_big\":" (number->string max-ab) ","
            "\"coord_gpu_mb\":0}"))))))

(def (handle-http-hibernate! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((sess      (.@ gw session))
             (plane     (.@ gw plane))
             (ckptr     (.@ gw ckptr))
             (is-gemma? (http-str-contains? body "gemma"))
             (slot      (if is-gemma? 1 2))
             (pre-toks  (max 2 (min 16 (http-extract-json-int body "pre_tokens" 4))))
             (rem-toks  (max 2 (min 16 (http-extract-json-int body "remaining_tokens" 4))))
             (path      (string-append "/tmp/kont_http_hib_" (number->string (.@ gw http-port)) ".ckpt"))
             (hib
               (with-hibernating-continuation ckptr sess
                 (lambda ()
                   (let* ((pre (with-idwr-control-plane plane
                                 (lambda () (idwr-eff-decode! plane body slot pre-toks 6144))))
                          (cur (cdr (assq 'last-token-id pre)))
                          (ple (cdr (assq 'total-ple-lookups pre))))
                     (idwr-eff-hibernate-at-cut!
                       ckptr path slot cur (+ pre-toks rem-toks) pre-toks ple rem-toks 42)))))
             (old-pid   (cdr (assq 'hibernated-pid hib)))
             (cand-port (+ (.@ sess tcp-port) 1))
             (next-port (if (= cand-port (.@ gw http-port)) (+ cand-port 1) cand-port)))
        (set-box! (.@ gw hibernated-box) (list path old-pid next-port))
        (http-send-json! conn "200 OK"
          (string-append
            "{\"hibernated\":true,\"worker_rss_mb\":0,"
            "\"hibernated_pid\":" (number->string old-pid) ","
            "\"seal\":" (number->string (cdr (assq 'seal hib))) ","
            "\"cursor_tok\":" (number->string (cdr (assq 'cursor-tok hib))) "}"))))))

(def (handle-http-resume! gw conn with-admission!)
  (with-admission! gw
    (lambda ()
      (let ((hinfo (unbox (.@ gw hibernated-box))))
        (if (not hinfo)
          (http-send-json! conn "400 Bad Request" "{\"error\":\"not_hibernated\"}")
          (let* ((path     (list-ref hinfo 0))
                 (old-pid  (list-ref hinfo 1))
                 (new-port (list-ref hinfo 2))
                 (cut      (continuation-checkpoint-load path)))
            (if (not cut)
              (http-send-json! conn "400 Bad Request" "{\"error\":\"invalid_checkpoint_seal\"}")
              (let* ((sess     (.@ gw session))
                     (plane    (.@ gw plane))
                     (slot     (cdr (assq 'slot cut)))
                     (cursor   (cdr (assq 'cursor-tok cut)))
                     (rem-toks (cdr (assq 'remaining-toks cut))))
                (session-open-worker! sess (car (command-line)) new-port)
                (let* ((new-pid (session-worker-pid sess))
                       (post    (with-idwr-control-plane plane
                                  (lambda () (idwr-eff-decode! plane "HTTP cold-boot resume" slot rem-toks 6144 0 cursor))))
                       (ptoks   (cdr (assq 'total-tokens post)))
                       (max-ab  (unbox (.@ plane max-active-big-box))))
                  (set-box! (.@ gw hibernated-box) #f)
                  (http-send-json! conn "200 OK"
                    (string-append
                      "{\"resumed\":true,\"seal_verified\":true,"
                      "\"old_pid\":" (number->string old-pid) ","
                      "\"new_pid\":" (number->string new-pid) ","
                      "\"pid_distinct\":" (if (and (> new-pid 0) (not (= new-pid old-pid))) "true" "false") ","
                      "\"post_tokens\":" (number->string ptoks) ","
                      "\"max_active_big\":" (number->string max-ab) ","
                      "\"coord_gpu_mb\":0}")))))))))))

(def (handle-http-tool-loop! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((pre-gemma?  (http-str-contains? body "\"model\":\"gemma"))
             (pre-slot    (if pre-gemma? 1 2))
             (pre-model   (if pre-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))
             (pre-tok     (if pre-gemma? (.@ gw tok-gemma) (.@ gw tok-qwen)))
             (post-gemma? (or (http-str-contains? body "\"post_model\":\"gemma")
                              (http-str-contains? body "\"post_model\": \"gemma")))
             (post-slot   (if post-gemma? 1 pre-slot))
             (post-model  (if post-gemma? "gemma-4-26b-a4b" pre-model))
             (post-tok    (if post-gemma? (.@ gw tok-gemma) pre-tok))
             (pre-n       (max 2 (min 32 (http-extract-json-int body "pre_tokens" 6))))
             (post-n      (max 2 (min 32 (http-extract-json-int body "post_tokens" 6))))
             (plane       (.@ gw plane))
             (strm        (.@ gw streamer))
             (disconn?    (box #f)))
        (def (send-sse! payload)
          (unless (unbox disconn?)
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda ()
                (display (string-append "data: " payload "\n\n") conn)
                (force-output conn)))))
        (def (stream-phase! slot model-id tok prompt-text ntoks)
          (unless (unbox disconn?)
            (with-token-stream-handler
              strm
              (lambda (_step _tid piece)
                (send-sse!
                  (string-append
                    "{\"id\":\"chatcmpl-kont-agent\",\"object\":\"chat.completion.chunk\","
                    "\"model\":\"" model-id "\","
                    "\"choices\":[{\"index\":0,\"delta\":{\"content\":\""
                    (http-json-escape piece)
                    "\"},\"finish_reason\":null}]}")))
              (lambda (_step _tid _piece) (unbox disconn?))
              (lambda ()
                (idwr-eff-stream-decode! plane strm tok prompt-text slot ntoks 2 6144)))))
        (with-catch
          (lambda (_e) (set-box! disconn? #t))
          (lambda ()
            (display (string-append "HTTP/1.1 200 OK\r\n"
                                    "Content-Type: text/event-stream\r\n"
                                    "Cache-Control: no-cache\r\n"
                                    "Connection: close\r\n\r\n")
                     conn)
            (force-output conn)))
        (set-box! (.@ gw barrier-armed-box) 1)
        (unless (unbox disconn?)
          (with-idwr-commit-barrier
            (lambda ()
              (with-idwr-control-plane plane
                (lambda ()
                  (stream-phase! pre-slot pre-model pre-tok body pre-n)
                  (unless (unbox disconn?)
                    (send-sse!
                      (string-append
                        "{\"id\":\"chatcmpl-kont-agent\",\"object\":\"chat.completion.tool_call\","
                        "\"model\":\"" pre-model "\","
                        "\"tool_call\":{\"name\":\"darwin_memory_inspect\",\"arguments\":{}}}"))
                    (let ((tool-obs
                            (idwr-eff-tool-suspend! plane
                              (lambda ()
                                (let* ((vm      (darwin-vm-pressure-probe 6144))
                                       (avail   (cdr (assq 'avail-ram-mb vm)))
                                       (park-ab (unbox (.@ plane tool-park-active-box)))
                                       (recl-mb (unbox (.@ plane tool-park-reclaim-box)))
                                       (prss-mb (unbox (.@ plane tool-park-rss-box))))
                                  (list avail park-ab recl-mb prss-mb))))))
                      (send-sse!
                        (string-append
                          "{\"id\":\"chatcmpl-kont-agent\",\"object\":\"chat.completion.tool_result\","
                          "\"tool_name\":\"darwin_memory_inspect\","
                          "\"macOS_avail_mb\":" (number->string (list-ref tool-obs 0)) ","
                          "\"parked_active_big\":" (number->string (list-ref tool-obs 1)) ","
                          "\"parked_reclaimed_mb\":" (number->string (list-ref tool-obs 2)) ","
                          "\"parked_rss_mb\":" (number->string (list-ref tool-obs 3)) "}"))
                      (stream-phase! post-slot post-model post-tok
                                     (string-append "Tool result avail=" (number->string (list-ref tool-obs 0)))
                                     post-n)))))))
          (unless (unbox disconn?)
            (with-catch void
              (lambda ()
                (display "data: [DONE]\n\n" conn)
                (force-output conn)))))))))

(def (handle-http-resilient-search! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((plane    (.@ gw plane))
             (eng      (.@ gw search-eng))
             (sess     (.@ gw session))
             (probe-n  (max 2 (min 8 (http-extract-json-int body "probe_tokens" 4))))
             (full-n   (max 6 (min 24 (http-extract-json-int body "branch_tokens" 12))))
             (prune-sv (max 4 (- (+ full-n probe-n) probe-n)))
             (disconn? (box #f)))
        (def (send-sse! payload)
          (unless (unbox disconn?)
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda ()
                (display (string-append "data: " payload "\n\n") conn)
                (force-output conn)))))
        (with-catch
          (lambda (_e) (set-box! disconn? #t))
          (lambda ()
            (display (string-append "HTTP/1.1 200 OK\r\n"
                                    "Content-Type: text/event-stream\r\n"
                                    "Cache-Control: no-cache\r\n"
                                    "Connection: close\r\n\r\n")
                     conn)
            (force-output conn)))
        (set-box! (.@ gw barrier-armed-box) 1)
        (unless (unbox disconn?)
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
                                 (idwr-eff-resilient-decode! eng body slot probe-n 6144)
                                 (send-sse!
                                   (string-append
                                     "{\"object\":\"search.branch_pruned\",\"branch\":\""
                                     (symbol->string bname)
                                     "\",\"probe_tokens\":" (number->string probe-n)
                                     ",\"saved_tokens\":" (number->string prune-sv) "}"))
                                 (idwr-eff-prune-branch! eng prune-sv 'low-entropy-confidence))
                               (let ((res (idwr-eff-resilient-decode! eng body slot ntoks 6144)))
                                 (send-sse!
                                   (string-append
                                     "{\"object\":\"search.branch_complete\",\"branch\":\""
                                     (symbol->string bname)
                                     "\",\"tokens\":" (number->string (cdr (assq 'total-tokens res)))
                                     ",\"ple_lookups\":" (number->string (cdr (assq 'total-ple-lookups res))) "}"))
                                 res))))))))
                 (explored (unbox (.@ eng branches-explored-box)))
                 (pruned   (unbox (.@ eng branches-pruned-box)))
                 (saved    (unbox (.@ eng tokens-saved-box)))
                 (healed   (unbox (.@ eng crashes-recovered-box)))
                 (max-ab   (unbox (.@ plane max-active-big-box)))
                 (cur-pid  (session-worker-pid sess)))
            (send-sse!
              (string-append
                "{\"object\":\"search.summary\",\"branches_explored\":" (number->string explored)
                ",\"branches_pruned\":" (number->string pruned)
                ",\"tokens_saved\":" (number->string saved)
                ",\"sigkill_recovered\":" (number->string healed)
                ",\"worker_pid\":" (number->string cur-pid)
                ",\"max_active_big\":" (number->string max-ab)
                ",\"coord_gpu_mb\":0}"))
            (unless (unbox disconn?)
              (with-catch void
                (lambda ()
                  (display "data: [DONE]\n\n" conn)
                  (force-output conn))))))))))
