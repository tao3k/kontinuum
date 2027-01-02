;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 56 (`REQ-IDWR-53`): Live Apple M2 Pro End-to-End Test for
;;; Cross-PID Tamper-Evident Persistent Proof Ledger (`ProofOracleCache.`) +
;;; `:std/algorithm/scc` Cycle-Breaking Critical-Path Subgraph Scheduler.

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

(def (%replace-once hay needle repl)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond ((> (+ i nn) hn) hay)
            ((string=? (substring hay i (+ i nn)) needle)
             (string-append (substring hay 0 i) repl (substring hay (+ i nn) hn)))
            (else (lp (+ i 1)))))))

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

(def (run-phase56-live!)
  (displayln "=== Phase 56 (REQ-IDWR-53): Persistent Proof Ledger + SCC Critical-Path Scheduler ===")
  (let* ((ledger-path "/tmp/kont_p56_proofs.ledger")
         (tamper-path "/tmp/kont_p56_proofs_tampered.ledger")
         (tok-g  (open-gguf-bpe-tokenizer ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (tok-q  (open-gguf-bpe-tokenizer ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (max-ab-b (make-atomic-box 0)))
    (try
      ;; Part 1: Gateway A proves dual oracle (sysml+cbmc) & saves FNV-1a-sealed proof ledger
      (let* ((sess-a  (make-worker-session-controller 19612))
             (plane-a (make-idwr-delimited-control-plane sess-a))
             (gw-a    (make-openai-sse-gateway 19611 sess-a plane-a tok-g tok-q)))
        (try
          (session-open-worker! sess-a)
          (start-openai-sse-gateway! gw-a)
          (thread-sleep! 0.25)
          (let*-values
            (((st-t1 _t1)
              (%http-json-req 19611 "POST" "/v1/sessions/turn"
                (hash ("session_id" "p56-gwA") ("model" "gemma-4-26b-a4b")
                      ("prompt" "Gateway A root turn") ("max_tokens" 6))))
             ((st-m1 m1)
              (%http-json-req 19611 "POST" "/v1/sessions/verified-merge"
                (hash ("session_id" "p56-gwA") ("source_branch" "main")
                      ("target_turn" 1) ("branch_prefix" "ga")
                      ("verifier_policy" "formal_dual_oracle")
                      ("prompt" "Gateway A real sysml+cbmc proof") ("max_tokens" 8))))
             ((st-sv sv)
              (%http-json-req 19611 "POST" "/v1/proof-cache/save"
                (hash ("path" ledger-path)))))
            (atomic-box-set! max-ab-b (max (atomic-box-ref max-ab-b) (atomic-box-ref (.@ plane-a max-active-big-box))))
            (displayln "  [Gateway A] turn=" (%str-contains? st-t1 "200")
                       " m1(sysml=" (hash-get m1 "sysml_subprocs_run")
                       " cbmc=" (hash-get m1 "cbmc_subprocs_run")
                       " recl=" (hash-get m1 "parked_reclaimed_mb") "MiB"
                       " cert=" (hash-get m1 "proof_cert") ")"
                       " save(ok=" (hash-get sv "saved")
                       " entries=" (hash-get sv "entries_saved")
                       " seal=" (hash-get sv "envelope_seal") ")")
            (unless (and (%str-contains? st-t1 "200")
                         (%str-contains? st-m1 "200")
                         (= (or (hash-get m1 "sysml_subprocs_run") 0) 2)
                         (= (or (hash-get m1 "cbmc_subprocs_run") 0) 2)
                         (>= (or (hash-get m1 "parked_reclaimed_mb") 0) 256)
                         (equal? (hash-get m1 "proof_cert") "sysml+cbmc:ok")
                         (%str-contains? st-sv "200")
                         (eq? (hash-get sv "saved") #t)
                         (>= (or (hash-get sv "entries_saved") 0) 2))
              (error "Gateway A proof ledger save failed!")))
          (finally
            (stop-openai-sse-gateway! gw-a)
            (let ((ex (session-close! sess-a)))
              (unless (= ex 0) (error "Gateway A worker exit non-zero" ex))))))

      ;; Create tampered copy on disk for fail-closed verification on Gateway B
      (let* ((orig (call-with-input-file ledger-path
                     (lambda (p) (apply string-append (map (lambda (s) (string-append s "\n")) (%read-all-lines p))))))
             (mut  (%replace-once orig "sysml+cbmc:ok" "forged+ok")))
        (call-with-output-file (list path: tamper-path truncate: #t)
          (lambda (p) (display mut p))))

      ;; Part 2: Fresh Gateway B + Fresh Worker PID reloads proof ledger + runs SCC scheduler
      (let* ((sess-b  (make-worker-session-controller 19614))
             (plane-b (make-idwr-delimited-control-plane sess-b))
             (gw-b    (make-openai-sse-gateway 19613 sess-b plane-b tok-g tok-q)))
        (try
          (session-open-worker! sess-b)
          (start-openai-sse-gateway! gw-b)
          (thread-sleep! 0.25)
          (let*-values
            (((st-tamp tamp)
              (%http-json-req 19613 "POST" "/v1/proof-cache/load"
                (hash ("path" tamper-path))))
             ((st-ld ld)
              (%http-json-req 19613 "POST" "/v1/proof-cache/load"
                (hash ("path" ledger-path))))
             ((st-bt1 _bt1)
              (%http-json-req 19613 "POST" "/v1/sessions/turn"
                (hash ("session_id" "p56-gwB") ("model" "gemma-4-26b-a4b")
                      ("prompt" "Gateway B root turn") ("max_tokens" 6))))
             ((st-bm1 bm1)
              (%http-json-req 19613 "POST" "/v1/sessions/verified-merge"
                (hash ("session_id" "p56-gwB") ("source_branch" "main")
                      ("target_turn" 1) ("branch_prefix" "gb")
                      ("verifier_policy" "formal_dual_oracle")
                      ("prompt" "Gateway B cross-PID cached formal merge") ("max_tokens" 8))))
             ;; Adversarial cyclic 3-task epistemic graph -> scc-break-cycle-edges + scc-critical-path-weights + live execute!
             ((st-sc sc)
              (%http-json-req 19613 "POST" "/v1/sessions/schedule-plan"
                (hash ("session_id" "p56-sched")
                      ("execute" #t)
                      ("max_tokens" 6)
                      ("tasks"
                        (list (hash ("id" "draft")  ("model" "gemma-4-26b-a4b") ("weight" 6)
                                    ("deps" (list "verify")) ("prompt" "Draft epistemic hypothesis"))
                              (hash ("id" "verify") ("model" "qwen4-35b-a3b")   ("weight" 12)
                                    ("deps" (list "draft"))  ("prompt" "Verify hypothesis on Qwen4"))
                              (hash ("id" "synth")  ("model" "qwen4-35b-a3b")   ("weight" 8)
                                    ("deps" (list "draft" "verify")) ("prompt" "Synthesize final answer")))))))
             ((st-aud aud)
              (%http-json-req 19613 "GET" "/v1/sessions/audit?session_id=p56-sched" #f)))
            (atomic-box-set! max-ab-b (max (atomic-box-ref max-ab-b) (atomic-box-ref (.@ plane-b max-active-big-box))))
            (let* ((tamp-ok   (and (%str-contains? st-tamp "400")
                                   (eq? (hash-get tamp "loaded") #f)
                                   (eq? (hash-get tamp "seal_verified") #f)))
                   (ld-ok     (and (%str-contains? st-ld "200")
                                   (eq? (hash-get ld "loaded") #t)
                                   (eq? (hash-get ld "seal_verified") #t)
                                   (>= (or (hash-get ld "entries_loaded") 0) 2)))
                   (b-hits    (or (hash-get bm1 "proof_cache_hits") 0))
                   (b-sysml   (or (hash-get bm1 "sysml_subprocs_run") 99))
                   (b-cbmc    (or (hash-get bm1 "cbmc_subprocs_run") 99))
                   (b-cert    (or (hash-get bm1 "proof_cert") ""))
                   (was-cyc   (eq? (hash-get sc "was_cyclic") #t))
                   (brk-cnt   (or (hash-get sc "broken_cycle_count") 0))
                   (post-acyc (eq? (hash-get sc "post_break_acyclic") #t))
                   (exec-n    (or (hash-get sc "executed_tasks") 0))
                   (switches  (or (hash-get sc "model_switches") 99))
                   (aud-ok    (and (%str-contains? st-aud "200")
                                   (eq? (hash-get aud "scc_acyclic") #t)
                                   (eq? (hash-get aud "chain_valid") #t)
                                   (= (or (hash-get aud "active_turns") 0) 3))))
              (displayln "  [Gateway B] tamper_400=" tamp-ok " reload_200=" ld-ok
                         " cross_pid(hits=" b-hits " sysml=" b-sysml " cbmc=" b-cbmc " cert=" b-cert ")"
                         " sched(cyclic=" was-cyc " broken=" brk-cnt " post_acyc=" post-acyc
                         " exec=" exec-n " switches=" switches " aud_ok=" aud-ok ")")
              (stop-openai-sse-gateway! gw-b)
              (let ((ex-b (session-close! sess-b)))
                ;; Part 3: Unified CLI `/load-proofs` + `/dual-verify-merge` (0 subprocs!) + `/schedule-plan`
                (let* ((cli-rep (run-idwr-control-plane-cli! 19615
                                  (list (string-append "/load-proofs " ledger-path)
                                        "/turn gemma CLI cross-PID cache root"
                                        "/dual-verify-merge 1 cp CLI cached dual merge"
                                        "/schedule-plan"
                                        "/quit")))
                       (cli-ok  (and (cdr (assq 'dag-auto-merge-ok cli-rep))
                                     (= (cdr (assq 'worker-exit cli-rep)) 0)
                                     (<= (cdr (assq 'max-active-big cli-rep)) 1)
                                     (= (cdr (assq 'total-nan-inf cli-rep)) 0)))
                       (max-ab  (max (atomic-box-ref max-ab-b) (cdr (assq 'max-active-big cli-rep))))
                       (req53   (idwr-persistent-proof-scc-sched-admitted?
                                  (if ld-ok 1 0)
                                  (if tamp-ok 1 0)
                                  b-hits
                                  brk-cnt
                                  (if post-acyc 1 0)
                                  exec-n
                                  max-ab
                                  0
                                  (cdr (assq 'total-nan-inf cli-rep)))))
                  (displayln "  [CLI+Contract] gwB_exit=" ex-b " cli_ok=" cli-ok
                             " max_ab=" max-ab " req53=" req53)
                  (unless (and tamp-ok ld-ok
                               (%str-contains? st-bt1 "200")
                               (%str-contains? st-bm1 "200")
                               (= b-hits 2) (= b-sysml 0) (= b-cbmc 0)
                               (string=? b-cert "sysml+cbmc:ok")
                               (%str-contains? st-sc "200")
                               was-cyc (= brk-cnt 1) post-acyc (= exec-n 3)
                               aud-ok (= ex-b 0) cli-ok req53)
                    (error "Phase 56 (REQ-IDWR-53) live verification failed!"))
                  (displayln "HARNESS-OK")))))
          (finally
            (stop-openai-sse-gateway! gw-b)
            (with-catch void (lambda () (session-close! sess-b))))))
      (finally
        (with-catch void (lambda () (when (file-exists? ledger-path) (delete-file ledger-path))))
        (with-catch void (lambda () (when (file-exists? tamper-path) (delete-file tamper-path))))
        (gguf-tok-close! tok-g)
        (gguf-tok-close! tok-q)))))

(run-phase56-live!)
