;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 53 Live Apple M2 Pro Harness (`REQ-IDWR-50`):
;;;   Dual Formal Engine (`/opt/homebrew/bin/sysml -strict` AND `/opt/homebrew/bin/cbmc --z3`)
;;;   Conjunctive Proof-Gated Zero-RAM-Park Multi-Shot DAG Auto-Merge:
;;;     1. Creates session `"lambda"` Turn 1 (`gemma-4-26b-a4b`).
;;;     2. Calls `POST /v1/sessions/verified-merge` with `verifier_policy = "formal_dual_oracle"`:
;;;        - Zero-RAM-parks 35B/26B MoE slab (`parked_active_big == 0`, reclaiming >= 256 MiB!).
;;;        - Runs BOTH real `/opt/homebrew/bin/sysml -strict` (`sysml_subprocs_run == 2`)
;;;          AND real `/opt/homebrew/bin/cbmc --z3` (`cbmc_subprocs_run == 2`) per candidate!
;;;        - Gemma-4-26B (`ple=0`) fails BOTH formal engines -> pruned (`failed_pruned == 1`).
;;;        - Qwen4-35B 40L + Cold PLE (`ple=8`, `nan=0`) passes BOTH `sysml -strict` (`= true`)
;;;          AND `cbmc --z3` (`VERIFICATION SUCCESSFUL`) -> `oracle_exit_zero_passed == 1`,
;;;          auto-merged as `dual-qwen40l -> main` under `active_big <= 1` and `0 MB GPU`!

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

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

(def (%http-json-call port method path payload-hash)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (let* ((body (and payload-hash (json->string payload-hash)))
             (req  (if body
                     (string-append method " " path " HTTP/1.1\r\n"
                                    "Host: 127.0.0.1\r\n"
                                    "Content-Type: application/json\r\n"
                                    "Content-Length: " (number->string (string-length body)) "\r\n"
                                    "Connection: close\r\n\r\n"
                                    body)
                     (string-append method " " path " HTTP/1.1\r\n"
                                    "Host: 127.0.0.1\r\n"
                                    "Connection: close\r\n\r\n"))))
        (display req p)
        (force-output p)
        (let ((status-line (or (read-line p) "")))
          (let hdr ()
            (let ((ln (read-line p)))
              (when (and (string? ln)
                         (not (string=? ln ""))
                         (not (string=? ln "\r")))
                (hdr))))
          (let lp ((acc '()))
            (let ((ln (read-line p)))
              (if (eof-object? ln)
                (let* ((raw (apply string-append (reverse acc)))
                       (obj (with-catch (lambda (_e) (make-hash-table))
                              (lambda () (string->json raw %json-opts)))))
                  (values status-line (if (hash-table? obj) obj (make-hash-table))))
                (lp (cons ln acc)))))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (run-phase53-dual-formal-oracle-test!)
  ;; 0. Formal C11 REQ-IDWR-50 contract assertions
  (unless (idwr-dual-formal-oracle-admitted? 2 2 1 1 0 769 1 0 0) (error "req50 valid failed"))
  (when (idwr-dual-formal-oracle-admitted? 0 2 1 1 0 769 1 0 0) (error "req50 skip sysml should fail"))
  (when (idwr-dual-formal-oracle-admitted? 2 0 1 1 0 769 1 0 0) (error "req50 skip cbmc should fail"))
  (when (idwr-dual-formal-oracle-admitted? 2 2 1 1 1 0 1 0 0) (error "req50 skip zero park should fail"))
  (displayln "P53_CONTRACT_REQ_IDWR_50_OK")

  (let* ((worker-port 19581)
         (http-port   19582)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 53 REQ-IDWR-50: Dual Formal Engine (SysML -strict + CBMC --z3) Zero-Park Merge ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      (let*-values (((st1 _j1) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                 (hash ("session_id" "lambda") ("model" "gemma-4-26b-a4b")
                                       ("max_tokens" 6) ("prompt" "Base turn for dual SysML+CBMC oracle"))))
                    ((sdu jdu) (%http-json-call http-port "POST" "/v1/sessions/verified-merge"
                                 (hash ("session_id" "lambda") ("source_branch" "main")
                                       ("target_turn" 1) ("branch_prefix" "dual")
                                       ("verifier_policy" "formal_dual_oracle") ("max_tokens" 8)
                                       ("prompt" "Conjunctively prove candidate via SysML -strict AND CBMC --z3")))))
        (let* ((du-200    (and (%has? sdu "200 OK")
                               (eq? (hash-get jdu "verified_merged") #t)))
               (obin      (or (hash-get jdu "oracle_bin") ""))
               (sub-run   (or (hash-get jdu "subprocess_oracles_run") 0))
               (sysml-run (or (hash-get jdu "sysml_subprocs_run") 0))
               (cbmc-run  (or (hash-get jdu "cbmc_subprocs_run") 0))
               (dual-ok   (or (hash-get jdu "oracle_exit_zero_passed") 0))
               (pruned    (or (hash-get jdu "failed_pruned") 0))
               (park-ab   (or (hash-get jdu "parked_active_big") 99))
               (park-recl (or (hash-get jdu "parked_reclaimed_mb") 0))
               (winner    (or (hash-get jdu "winner_branch") ""))
               (mturn     (or (hash-get jdu "merge_turn") 0)))
          (displayln "[1-dual-formal-oracle] http_200=" du-200 " oracle_bin=" obin
                     " total_subprocs=" sub-run " sysml_run=" sysml-run " cbmc_run=" cbmc-run
                     " dual_passed=" dual-ok " failed_pruned=" pruned
                     " parked_active_big=" park-ab " reclaimed=" park-recl " MiB"
                     " winner=" winner " merge_turn=" mturn)
          (unless (and (%has? st1 "200 OK") du-200
                       (equal? obin "/opt/homebrew/bin/sysml+/opt/homebrew/bin/cbmc")
                       (= sub-run 4) (= sysml-run 2) (= cbmc-run 2)
                       (= dual-ok 1) (= pruned 1)
                       (= park-ab 0) (>= park-recl 256)
                       (equal? winner "dual-qwen40l") (= mturn 2))
            (error "Phase 53 HTTP dual formal oracle merge failed" sdu jdu))

          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req50   (idwr-dual-formal-oracle-admitted?
                            sysml-run cbmc-run dual-ok pruned park-ab park-recl
                            max-ab 0 nan)))
            (displayln "[2-dual-summary] sysml=" sysml-run " cbmc=" cbmc-run
                       " parked_ab=" park-ab " reclaimed=" park-recl " MiB"
                       " max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st " req50=" req50)
            (unless (and req50 (= exit-st 0))
              (error "Phase 53 REQ-IDWR-50 failed" req50 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase53-dual-formal-oracle-test!)
