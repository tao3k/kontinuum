;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 55 (`REQ-IDWR-52`): Live Apple M2 Pro End-to-End Test for
;;; `:std/algorithm/{graph,scc,witness}` Proof-Carrying Merkle DAG Audit +
;;; Content-Addressed Formal Proof Cache + Dirty-Cone Verified-Cut Rollback.

(import :std/sync/atomic :std/encoding/json
        :std/algorithm/witness
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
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

(def (run-phase55-live!)
  (displayln "=== Phase 55 (REQ-IDWR-52): Merkle Proof DAG Audit + Proof Cache + Dirty-Cone Rollback ===")
  (let* ((hport  19601)
         (wport  19602)
         (tok-g  (open-gguf-bpe-tokenizer ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (tok-q  (open-gguf-bpe-tokenizer ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess   (make-worker-session-controller wport))
         (plane  (make-idwr-delimited-control-plane sess))
         (gw     (make-openai-sse-gateway hport sess plane tok-g tok-q)))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.25)

      ;; 1. Fail-closed check: rollback on unverified-only session MUST return 400
      (let*-values
        (((st-u1 _u1)
          (%http-json-req hport "POST" "/v1/sessions/turn"
            (hash ("session_id" "unver-only") ("model" "gemma-4-26b-a4b")
                  ("prompt" "Unverified baseline turn") ("max_tokens" 6))))
         ((st-rb0 rb0)
          (%http-json-req hport "POST" "/v1/sessions/rollback-verified"
            (hash ("session_id" "unver-only"))))

         ;; 2. Primary session: Turn 1 (unverified Gemma)
         ((st-t1 _t1)
          (%http-json-req hport "POST" "/v1/sessions/turn"
            (hash ("session_id" "p55-merkle") ("model" "gemma-4-26b-a4b")
                  ("prompt" "Turn 1 root prompt for Merkle proof DAG") ("max_tokens" 6))))

         ;; 3. Verified Merge #1 (cache MISS -> real sysml + cbmc subprocesses while zero-parked)
         ((st-m1 m1)
          (%http-json-req hport "POST" "/v1/sessions/verified-merge"
            (hash ("session_id" "p55-merkle") ("source_branch" "main")
                  ("target_turn" 1) ("branch_prefix" "m1")
                  ("verifier_policy" "formal_dual_oracle")
                  ("prompt" "First dual-oracle formal merge") ("max_tokens" 8))))

         ;; 4. Verified Merge #2 (streaming SSE, cache HIT -> 0 subprocesses, proof_cert preserved!)
         ((st-m2 raw-m2)
          (%http-raw-req hport "POST" "/v1/sessions/verified-merge"
            (json->string
              (hash ("session_id" "p55-merkle") ("source_branch" "main")
                    ("target_turn" 2) ("branch_prefix" "m2")
                    ("verifier_policy" "formal_dual_oracle") ("stream" #t)
                    ("prompt" "Second dual-oracle formal merge via proof cache") ("max_tokens" 8)))))
         ((m2-evts m2-done?) (%parse-sse-frames raw-m2))
         ((m2-final)
          (let lp ((xs m2-evts) (last (make-hash-table)))
            (if (null? xs) last (lp (cdr xs) (car xs)))))

         ;; 5. Speculative unverified Turn 4 on top of verified Turn 3
         ((st-t4 _t4)
          (%http-json-req hport "POST" "/v1/sessions/turn"
            (hash ("session_id" "p55-merkle") ("model" "gemma-4-26b-a4b")
                  ("prompt" "Speculative unverified Turn 4 to be rolled back") ("max_tokens" 6))))

         ;; 6. Pre-rollback Merkle DAG Audit (`GET /v1/sessions/audit`)
         ((st-a1 a1)
          (%http-json-req hport "GET" "/v1/sessions/audit?session_id=p55-merkle" #f))

         ;; 7. Dirty-cone verified-cut rollback (`POST /v1/sessions/rollback-verified`)
         ((st-rb1 rb1)
          (%http-json-req hport "POST" "/v1/sessions/rollback-verified"
            (hash ("session_id" "p55-merkle"))))

         ;; 8. Post-rollback Merkle DAG Audit (`GET /v1/sessions/audit`)
         ((st-a2 a2)
          (%http-json-req hport "GET" "/v1/sessions/audit?session_id=p55-merkle" #f)))

        ;; Verify `witness-tree-diff` (`:std/algorithm/witness`) O(k log N) exact diff
        (let* ((aud-live (timeline-merkle-audit (.@ gw timeline-store) "p55-merkle"))
               (wt-live  (cdr (assq 'witness-tree aud-live)))
               (wt-mut   (witness-tree-update wt-live (list (cons 0 999999))))
               (diff-eq  (witness-tree-diff wt-live wt-live))
               (diff-mut (witness-tree-diff wt-live wt-mut))

               (fail-closed-ok (and (%str-contains? st-u1 "200")
                                    (%str-contains? st-rb0 "400")
                                    (eq? (hash-get rb0 "rolled_back") #f)))
               (m1-sysml       (or (hash-get m1 "sysml_subprocs_run") 0))
               (m1-cbmc        (or (hash-get m1 "cbmc_subprocs_run") 0))
               (m1-misses      (or (hash-get m1 "proof_cache_misses") 0))
               (m1-recl        (or (hash-get m1 "parked_reclaimed_mb") 0))
               (m1-cert        (or (hash-get m1 "proof_cert") ""))
               (m2-sysml       (or (hash-get m2-final "sysml_subprocs_run") 99))
               (m2-cbmc        (or (hash-get m2-final "cbmc_subprocs_run") 99))
               (m2-hits        (or (hash-get m2-final "proof_cache_hits") 0))
               (m2-cert        (or (hash-get m2-final "proof_cert") ""))
               (a1-acyc        (eq? (hash-get a1 "scc_acyclic") #t))
               (a1-valid       (eq? (hash-get a1 "chain_valid") #t))
               (a1-vcuts       (or (hash-get a1 "verified_cuts") 0))
               (a1-turns       (or (hash-get a1 "active_turns") 0))
               (a1-root        (or (hash-get a1 "dag_merkle_root") 0))
               (a1-lcert       (or (hash-get a1 "latest_proof_cert") ""))
               (rb-ok          (and (%str-contains? st-rb1 "200")
                                    (eq? (hash-get rb1 "rolled_back") #t)))
               (rb-turn        (or (hash-get rb1 "restored_turn") 0))
               (rb-dirty       (or (hash-get rb1 "dirty_cone_dropped") 0))
               (rb-cert        (or (hash-get rb1 "restored_proof_cert") ""))
               (rb-root        (or (hash-get rb1 "dag_merkle_root") 0))
               (a2-turns       (or (hash-get a2 "active_turns") 0))
               (a2-vcuts       (or (hash-get a2 "verified_cuts") 0))
               (a2-lcert       (or (hash-get a2 "latest_proof_cert") ""))
               (a2-valid       (eq? (hash-get a2 "chain_valid") #t))
               (max-ab         (atomic-box-ref (.@ plane max-active-big-box))))

          (displayln "  [HTTP] fail_closed_400=" fail-closed-ok
                     " m1(sysml=" m1-sysml " cbmc=" m1-cbmc " misses=" m1-misses
                     " recl=" m1-recl "MiB cert=" m1-cert ")"
                     " m2_sse(sysml=" m2-sysml " cbmc=" m2-cbmc " hits=" m2-hits
                     " evts=" (length m2-evts) " done=" m2-done? " cert=" m2-cert ")")
          (displayln "  [Audit+Rollback] pre(turns=" a1-turns " vcuts=" a1-vcuts
                     " acyc=" a1-acyc " valid=" a1-valid " lcert='" a1-lcert "' root=" a1-root ")"
                     " rb(ok=" rb-ok " turn=" rb-turn " dirty_dropped=" rb-dirty
                     " cert=" rb-cert " root=" rb-root ")"
                     " post(turns=" a2-turns " vcuts=" a2-vcuts " lcert=" a2-lcert ")"
                     " wt_diff_eq=" diff-eq " wt_diff_mut=" diff-mut)

          (stop-openai-sse-gateway! gw)
          (let ((w-exit (session-close! sess)))
            ;; Part B: Unified CLI `/dual-verify-merge` (miss -> hit) + `/audit` + `/rollback-verified`
            (let* ((cli-rep (run-idwr-control-plane-cli! 19604
                              (list "/turn gemma CLI Merkle root prompt"
                                    "/dual-verify-merge 1 c1 First CLI dual proof"
                                    "/dual-verify-merge 2 c2 Cached CLI dual proof"
                                    "/turn gemma Speculative CLI turn to rollback"
                                    "/audit"
                                    "/rollback-verified"
                                    "/audit"
                                    "/quit")))
                   (cli-ok  (and (cdr (assq 'dag-auto-merge-ok cli-rep))
                                 (= (cdr (assq 'worker-exit cli-rep)) 0)
                                 (<= (cdr (assq 'max-active-big cli-rep)) 1)
                                 (= (cdr (assq 'total-nan-inf cli-rep)) 0)))
                   (req52   (idwr-proof-merkle-dag-admitted?
                              (if a1-acyc 1 0)
                              (if (and a1-valid a2-valid) 1 0)
                              a2-vcuts
                              m2-hits
                              rb-dirty
                              (if (and rb-ok (string=? rb-cert "sysml+cbmc:ok")
                                       (string=? a2-lcert "sysml+cbmc:ok")) 1 0)
                              (max max-ab (cdr (assq 'max-active-big cli-rep)))
                              0
                              (cdr (assq 'total-nan-inf cli-rep)))))
              (displayln "  [CLI+Contract] gw_exit=" w-exit " cli_ok=" cli-ok " req52=" req52)
              (unless (and fail-closed-ok
                           (%str-contains? st-t1 "200")
                           (%str-contains? st-m1 "200")
                           (= m1-sysml 2) (= m1-cbmc 2) (= m1-misses 2)
                           (>= m1-recl 256) (string=? m1-cert "sysml+cbmc:ok")
                           (%str-contains? st-m2 "200") m2-done? (>= (length m2-evts) 3)
                           (= m2-sysml 0) (= m2-cbmc 0) (= m2-hits 2)
                           (string=? m2-cert "sysml+cbmc:ok")
                           (%str-contains? st-t4 "200")
                           (%str-contains? st-a1 "200")
                           a1-acyc a1-valid (= a1-turns 4) (= a1-vcuts 2)
                           (string=? a1-lcert "") (> a1-root 0)
                           rb-ok (= rb-turn 3) (>= rb-dirty 1)
                           (string=? rb-cert "sysml+cbmc:ok") (> rb-root 0) (not (= rb-root a1-root))
                           (%str-contains? st-a2 "200")
                           a2-valid (= a2-turns 3) (= a2-vcuts 2)
                           (string=? a2-lcert "sysml+cbmc:ok")
                           (null? diff-eq) (equal? diff-mut '(0))
                           (= w-exit 0) cli-ok req52)
                (error "Phase 55 (REQ-IDWR-52) live verification failed!"))
              (displayln "HARNESS-OK")))))
      (finally
        (stop-openai-sse-gateway! gw)
        (with-catch void (lambda () (session-close! sess)))
        (gguf-tok-close! tok-g)
        (gguf-tok-close! tok-q)))))

(run-phase55-live!)
