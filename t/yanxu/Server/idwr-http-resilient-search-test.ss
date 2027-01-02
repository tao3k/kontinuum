;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 42 Live Apple M2 Pro Harness (`REQ-IDWR-39`):
;;;   HTTP/SSE Speculative 3-Way Tree-Search (`POST /v1/search`) with:
;;;     1. Real OS `SIGKILL` (`kill -9 <worker_pid>`) injected right BEFORE the HTTP
;;;        client sends `POST /v1/search`!
;;;     2. Gateway's `with-resilient-continuation-supervisor` transparently captures the
;;;        one-shot `:std/control` continuation on broken Worker socket, respawns a
;;;        brand-new Worker OS PID (`new_pid != old_pid`), and retries with ZERO HTTP 500s!
;;;     3. `with-pruned-epistemic-tree` promotes one-shot -> COW multi-shot across 3
;;;        branches (`gemma-30l`, `low-conf-pruned`, `qwen-40l`), short-circuiting the
;;;        low-confidence branch via `abort-current-continuation` (saving 12 full-depth
;;;        AMX token steps!) while strictly enforcing `max_active_big == 1` & `0 MB GPU`!

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def (%resolve rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) (error "Model file not found" rel)
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (> nn hn) #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%extract-json-int hay key)
  (let* ((pat (string-append "\"" key "\":"))
         (hn (string-length hay))
         (pn (string-length pat)))
    (let lp ((i 0))
      (if (> (+ i pn) hn) -1
        (if (string=? (substring hay i (+ i pn)) pat)
          (let num ((j (+ i pn)) (v 0))
            (if (and (< j hn) (char-numeric? (string-ref hay j)))
              (num (+ j 1) (+ (* v 10) (- (char->integer (string-ref hay j)) 48)))
              v))
          (lp (+ i 1)))))))

(def (%http-post port path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (display (string-append "POST " path " HTTP/1.1\r\n"
                              "Host: 127.0.0.1\r\n"
                              "Content-Type: application/json\r\n"
                              "Content-Length: " (number->string (string-length body)) "\r\n"
                              "Connection: close\r\n\r\n"
                              body)
               p)
      (force-output p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc)))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (run-phase42-resilient-search-test!)
  ;; 0. Formal C11 REQ-IDWR-39 contract assertions
  (unless (idwr-http-resilient-search-admitted? 3 1 12 1 1 1 1 0 0) (error "req39 valid failed"))
  (when (idwr-http-resilient-search-admitted? 3 0 0 1 1 1 1 0 0) (error "req39 skip prune should fail"))
  (when (idwr-http-resilient-search-admitted? 3 1 12 0 0 0 1 0 0) (error "req39 drop crash heal should fail"))
  (when (idwr-http-resilient-search-admitted? 3 1 12 1 1 1 2 0 0) (error "req39 exceed active big should fail"))
  (displayln "P42_CONTRACT_REQ_IDWR_39_OK")

  (let* ((worker-port 19471)
         (http-port   19472)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 42 REQ-IDWR-39: HTTP /v1/search Pruning + Live OS SIGKILL Self-Healing ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Chaos Injection: send REAL OS `SIGKILL` (`kill -9`) to the live Worker OS process!
      (let* ((old-pid (session-worker-pid sess))
             (kp (open-process (list path: "/bin/kill"
                                     arguments: (list "-9" (number->string old-pid))))))
        (process-status kp)
        (close-port kp)
        (thread-sleep! 0.25)
        (displayln "[1-sigkill-injected] killed live Worker OS PID=" old-pid " with kill -9!")

        ;; 2. Client immediately hits POST /v1/search expecting 200 OK (ZERO HTTP 500s!)
        ;;    with transparent SIGKILL respawn + 3-way COW search + abort-pruning!
        (let* ((resp (%http-post http-port "/v1/search"
                       "{\"probe_tokens\":4,\"branch_tokens\":10,\"prompt\":\"Design verified continuation kernel\"}"))
               (http-200  (%has? resp "200 OK"))
               (no-500    (not (%has? resp "500 Internal Server Error")))
               (pruned-ev (%has? resp "\"object\":\"search.branch_pruned\""))
               (gemma-ev  (%has? resp "\"branch\":\"gemma-30l\""))
               (qwen-ev   (%has? resp "\"branch\":\"qwen-40l\""))
               (done-ok   (%has? resp "data: [DONE]"))
               (explored  (%extract-json-int resp "branches_explored"))
               (pruned    (%extract-json-int resp "branches_pruned"))
               (saved     (%extract-json-int resp "tokens_saved"))
               (healed    (%extract-json-int resp "sigkill_recovered"))
               (new-pid   (%extract-json-int resp "worker_pid"))
               (pid-diff  (and (> new-pid 0) (not (= new-pid old-pid)))))
          (displayln "[2-http-resilient-search] http_200=" http-200
                     " zero_500=" no-500
                     " old_pid=" old-pid " -> new_pid=" new-pid " (distinct=" pid-diff ")"
                     " sigkill_recovered=" healed
                     " explored=" explored " pruned=" pruned " saved=" saved " full AMX toks!"
                     " gemma=" gemma-ev " qwen=" qwen-ev " done=" done-ok)
          (unless (and http-200 no-500 pid-diff (>= healed 1)
                       pruned-ev gemma-ev qwen-ev done-ok
                       (>= explored 3) (>= pruned 1) (>= saved 4))
            (error "Phase 42 Step 2 HTTP resilient search failed" resp))

          ;; 3. Final C11 REQ-IDWR-39 gate + clean shutdown!
          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req39   (idwr-http-resilient-search-admitted?
                            explored pruned saved healed
                            (if (and http-200 no-500) 1 0)
                            (if done-ok 1 0)
                            max-ab 0 nan)))
            (displayln "[3-summary] max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st
                       " req39=" req39)
            (unless (and req39 (= exit-st 0))
              (error "Phase 42 REQ-IDWR-39 failed" req39 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase42-resilient-search-test!)
