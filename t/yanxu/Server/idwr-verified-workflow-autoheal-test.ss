;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 57 (`REQ-IDWR-54`): Live Apple M2 Pro End-to-End Test for Autonomous
;;; Proof-Gated Epistemic Workflow with Streaming SSE, SCC Cycle-Breaking,
;;; Zero-RAM-Park Dual Formal Oracle & Dirty-Cone Auto-Healing Rollback.

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli run-idwr-control-plane-cli!))

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%str-contains? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (= nn 0) #t
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%read-all-lines p)
  (let lp ((acc '()))
    (let ((ln (read-line p)))
      (if (eof-object? ln) (reverse acc) (lp (cons ln acc))))))

(def (%http-raw-req port method path body)
  (let ((c (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (let* ((bs  (or body ""))
             (len (string-length bs))
             (hdr (if (string=? method "POST")
                    (string-append "POST " path " HTTP/1.1\r\n"
                                   "Host: 127.0.0.1\r\n"
                                   "Content-Type: application/json\r\n"
                                   "Content-Length: " (number->string len) "\r\n"
                                   "Connection: close\r\n\r\n" bs)
                    (string-append "GET " path " HTTP/1.1\r\n"
                                   "Host: 127.0.0.1\r\n"
                                   "Connection: close\r\n\r\n"))))
        (display hdr c)
        (force-output c)
        (let* ((lines (%read-all-lines c))
               (st    (if (pair? lines) (car lines) "")))
          (let lp ((xs (if (pair? lines) (cdr lines) '())))
            (cond
             ((null? xs) (values st ""))
             ((or (string=? (car xs) "") (string=? (car xs) "\r"))
              (values st (apply string-append (map (lambda (s) (string-append s "\n")) (cdr xs)))))
             (else (lp (cdr xs)))))))
      (finally (with-catch void (lambda () (close-port c)))))))

(def (%http-json-req port method path obj)
  (let-values (((st body) (%http-raw-req port method path (and obj (json->string obj)))))
    (values st (with-catch (lambda (_) (make-hash-table)) (lambda () (string->json body %json-opts))))))

(def (%parse-sse-frames body)
  (let* ((p (open-input-string body))
         (lines (%read-all-lines p)))
    (let lp ((xs lines) (evts '()) (done? #f))
      (if (null? xs)
        (values (reverse evts) done?)
        (let ((ln (car xs)))
          (cond
           ((%str-contains? ln "data: [DONE]")
            (lp (cdr xs) evts #t))
           ((and (>= (string-length ln) 6) (string=? (substring ln 0 6) "data: "))
            (let* ((raw (substring ln 6 (string-length ln)))
                   (h   (with-catch (lambda (_) #f) (lambda () (string->json raw %json-opts)))))
              (lp (cdr xs) (if (hash-table? h) (cons h evts) evts) done?)))
           (else (lp (cdr xs) evts done?))))))))

(def (run-phase57-live!)
  (displayln "=== Phase 57 (REQ-IDWR-54): Proof-Gated Epistemic Workflow + Dirty-Cone Auto-Heal SSE ===")
  (let* ((hport 19621)
         (wport 19622)
         (tok-g (open-gguf-bpe-tokenizer ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (tok-q (open-gguf-bpe-tokenizer ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller wport))
         (plane (make-idwr-delimited-control-plane sess))
         (gw    (make-openai-sse-gateway hport sess plane tok-g tok-q)))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.25)

      ;; Part A: Streaming SSE verified workflow on an adversarial cyclic 3-task graph:
      ;;   draft <-> prove (cycle!) -> spec (unverified speculative tail!)
      ;; Expect:
      ;;   1. `scc-break-cycle-edges` breaks exact 1 cycle edge -> order=(draft, prove, spec)
      ;;   2. `draft` runs Gemma Turn 1; `prove` runs zero-RAM-park dual SysML+CBMC merge (Turn 2, sysml+cbmc:ok);
      ;;      `spec` runs unverified speculative Gemma Turn 3.
      ;;   3. `require_verified_tail: true` triggers automatic `compact-graph-dirty-cone` rollback
      ;;      dropping Turn 3 (`dirty_cone_healed=1`) & restoring Turn 2 (`final_proof_cert="sysml+cbmc:ok"`).
      (let*-values
        (((st-wf raw-wf)
          (%http-raw-req hport "POST" "/v1/sessions/verified-workflow"
            (json->string
              (hash ("session_id" "p57-wf")
                    ("stream" #t)
                    ("require_verified_tail" #t)
                    ("max_tokens" 8)
                    ("tasks"
                      (list (hash ("id" "draft") ("model" "gemma-4-26b-a4b") ("weight" 6)
                                  ("deps" (list "prove")) ("prompt" "Draft initial proof hypothesis")
                                  ("verified_merge" #f))
                            (hash ("id" "prove") ("model" "qwen4-35b-a3b") ("weight" 12)
                                  ("deps" (list "draft")) ("prompt" "Dual SysML+CBMC proof merge")
                                  ("verified_merge" #t))
                            (hash ("id" "spec") ("model" "gemma-4-26b-a4b") ("weight" 4)
                                  ("deps" (list "draft" "prove")) ("prompt" "Speculative unverified tail")
                                  ("verified_merge" #f))))))))
         ((evts done?) (%parse-sse-frames raw-wf))
         ((final)
          (let lp ((xs evts) (last (make-hash-table)))
            (if (null? xs) last (lp (cdr xs) (car xs)))))
         ((st-aud aud)
          (%http-json-req hport "GET" "/v1/sessions/audit?session_id=p57-wf" #f))
         ;; Second run on fresh session hits ProofOracleCache. (0 subprocesses!)
         ((st-wf2 wf2)
          (%http-json-req hport "POST" "/v1/sessions/verified-workflow"
            (hash ("session_id" "p57-wf-cached")
                  ("stream" #f)
                  ("require_verified_tail" #t)
                  ("max_tokens" 8)
                  ("tasks"
                    (list (hash ("id" "draft") ("model" "gemma-4-26b-a4b") ("weight" 6)
                                ("deps" (list "prove")) ("prompt" "Cached run draft")
                                ("verified_merge" #f))
                          (hash ("id" "prove") ("model" "qwen4-35b-a3b") ("weight" 12)
                                ("deps" (list "draft")) ("prompt" "Cached run proof")
                                ("verified_merge" #t))
                          (hash ("id" "spec") ("model" "gemma-4-26b-a4b") ("weight" 4)
                                ("deps" (list "draft" "prove")) ("prompt" "Cached run speculative tail")
                                ("verified_merge" #f))))))))

        (let* ((objs     (map (lambda (h) (or (hash-get h "object") "")) evts))
               (has-plan (not (not (member "workflow.plan_ready" objs))))
               (has-ver  (not (not (member "workflow.task_verified" objs))))
               (has-rb   (not (not (member "workflow.auto_rollback" objs))))
               (has-done (and done? (not (not (member "workflow.complete" objs)))))
               (cyc-ok   (and (eq? (hash-get final "was_cyclic") #t)
                              (= (or (hash-get final "broken_cycle_count") 0) 1)
                              (eq? (hash-get final "post_break_acyclic") #t)))
               (vsteps   (or (hash-get final "verified_steps") 0))
               (recl     (or (hash-get final "parked_reclaimed_mb") 0))
               (auto-rb  (eq? (hash-get final "auto_rollback") #t))
               (dirty-h  (or (hash-get final "dirty_cone_healed") 0))
               (fcert    (or (hash-get final "final_proof_cert") ""))
               (fvalid   (and (eq? (hash-get final "final_scc_acyclic") #t)
                              (eq? (hash-get final "final_chain_valid") #t)))
               (aud-ok   (and (%str-contains? st-aud "200")
                              (eq? (hash-get aud "scc_acyclic") #t)
                              (eq? (hash-get aud "chain_valid") #t)
                              (= (or (hash-get aud "active_turns") 0) 2)
                              (equal? (hash-get aud "latest_proof_cert") "sysml+cbmc:ok")))
               (wf2-ok   (and (%str-contains? st-wf2 "200")
                              (= (or (hash-get wf2 "sysml_subprocs_run") 99) 0)
                              (= (or (hash-get wf2 "cbmc_subprocs_run") 99) 0)
                              (= (or (hash-get wf2 "proof_cache_hits") 0) 2)
                              (eq? (hash-get wf2 "auto_rollback") #t)
                              (equal? (hash-get wf2 "final_proof_cert") "sysml+cbmc:ok")))
               (max-ab-a (atomic-box-ref (.@ plane max-active-big-box))))

          (displayln "  [HTTP SSE Workflow] evts=" (length evts) " plan=" has-plan
                     " ver=" has-ver " rb=" has-rb " done=" has-done
                     " cyc_ok=" cyc-ok " vsteps=" vsteps " recl=" recl "MiB"
                     " auto_rb=" auto-rb " dirty_healed=" dirty-h
                     " final_cert=" fcert " aud_ok=" aud-ok " wf2_cached=" wf2-ok)

          (stop-openai-sse-gateway! gw)
          (let ((ex-a (session-close! sess)))
            ;; Part B: Unified CLI `/verified-workflow`
            (let* ((cli-rep (run-idwr-control-plane-cli! 19623
                              (list "/verified-workflow"
                                    "/audit"
                                    "/quit")))
                   (cli-ok  (and (cdr (assq 'dag-auto-merge-ok cli-rep))
                                 (= (cdr (assq 'worker-exit cli-rep)) 0)
                                 (<= (cdr (assq 'max-active-big cli-rep)) 1)
                                 (= (cdr (assq 'total-nan-inf cli-rep)) 0)))
                   (max-ab  (max max-ab-a (cdr (assq 'max-active-big cli-rep))))
                   (req54   (idwr-verified-workflow-admitted?
                              (if cyc-ok 1 0)
                              vsteps
                              (if auto-rb 1 0)
                              dirty-h
                              (if (and fvalid aud-ok (string=? fcert "sysml+cbmc:ok")) 1 0)
                              (if (and has-plan has-ver has-rb has-done (>= (length evts) 5)) 1 0)
                              max-ab
                              0
                              (cdr (assq 'total-nan-inf cli-rep)))))
              (displayln "  [CLI+Contract] gw_exit=" ex-a " cli_ok=" cli-ok
                         " max_ab=" max-ab " req54=" req54)
              (unless (and (%str-contains? st-wf "200")
                           has-plan has-ver has-rb has-done
                           cyc-ok (= vsteps 1) (>= recl 256)
                           auto-rb (= dirty-h 1)
                           (string=? fcert "sysml+cbmc:ok") fvalid aud-ok wf2-ok
                           (= ex-a 0) cli-ok req54)
                (error "Phase 57 (REQ-IDWR-54) live verification failed!"))
              (displayln "HARNESS-OK")))))
      (finally
        (stop-openai-sse-gateway! gw)
        (with-catch void (lambda () (session-close! sess)))
        (gguf-tok-close! tok-g)
        (gguf-tok-close! tok-q)))))

(run-phase57-live!)
