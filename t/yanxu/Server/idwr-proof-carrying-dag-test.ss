;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 54 Live Apple M2 Pro Harness (`REQ-IDWR-51`):
;;;   Proof-Carrying Continuation Cuts + Streaming SSE Dual-Oracle Receipts +
;;;   Cross-PID Tamper-Evident Disk Persistence + Unified CLI `/dual-verify-merge`:
;;;     1. Gateway A: `POST /v1/sessions/verified-merge` with `stream: true` and
;;;        `verifier_policy: "formal_dual_oracle"` streams live native `:std/encoding/json`
;;;        SSE frames (`dag.branch_verify_failed`, `dag.branch_verified`,
;;;        `dag.verified_merge_complete`, `[DONE]`) while big MoE is zero-RAM-parked
;;;        (`parked_active_big == 0`, reclaiming >= 256 MiB) and seals
;;;        `proof_cert = "sysml+cbmc:ok"` into the merged cut's FNV-1a seal!
;;;     2. `GET /v1/sessions/tree` & `POST /v1/sessions/save` preserve `latest_proof_cert`.
;;;     3. Gateway B (fresh store + fresh Worker OS PID):
;;;        - Tampering `proof_cert` on disk fails closed (`400 Bad Request`).
;;;        - Loading untampered snapshot preserves `latest_proof_cert == "sysml+cbmc:ok"`
;;;          across OS PIDs.
;;;     4. Unified CLI `/dual-verify-merge` + `/tree` end-to-end under `active_big <= 1`.

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli run-idwr-control-plane-cli!))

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

(def (%replace-once hay needle repl)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond ((> (+ i nn) hn) hay)
            ((string=? (substring hay i (+ i nn)) needle)
             (string-append (substring hay 0 i) repl (substring hay (+ i nn) hn)))
            (else (lp (+ i 1)))))))

(def (%strip-cr s)
  (let ((n (string-length s)))
    (if (and (> n 0) (char=? (string-ref s (- n 1)) #\return))
      (substring s 0 (- n 1))
      s)))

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

(def (%http-sse-call port path payload-hash)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (let* ((body (json->string payload-hash))
             (req  (string-append "POST " path " HTTP/1.1\r\n"
                                  "Host: 127.0.0.1\r\n"
                                  "Content-Type: application/json\r\n"
                                  "Content-Length: " (number->string (string-length body)) "\r\n"
                                  "Connection: close\r\n\r\n"
                                  body)))
        (display req p)
        (force-output p)
        (let ((status-line (or (read-line p) "")))
          (let hdr ()
            (let ((ln (read-line p)))
              (when (and (string? ln)
                         (not (string=? ln ""))
                         (not (string=? ln "\r")))
                (hdr))))
          (let lp ((evs '()) (done? #f))
            (let ((ln (read-line p)))
              (if (eof-object? ln)
                (values status-line (reverse evs) done?)
                (let ((cln (%strip-cr ln)))
                  (cond
                   ((string=? cln "data: [DONE]")
                    (lp evs #t))
                   ((and (>= (string-length cln) 6)
                         (string=? (substring cln 0 6) "data: "))
                    (let* ((raw (substring cln 6 (string-length cln)))
                           (obj (with-catch (lambda (_e) #f)
                                  (lambda () (string->json raw %json-opts)))))
                      (lp (if (hash-table? obj) (cons obj evs) evs) done?)))
                   (else (lp evs done?)))))))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (%branch-proof-cert-from-tree tree-json bname)
  (let ((bs (or (hash-get tree-json "branches") '())))
    (let lp ((xs bs))
      (if (null? xs) ""
        (let ((b (car xs)))
          (if (and (hash-table? b) (equal? (hash-get b "name") bname))
            (or (hash-get b "latest_proof_cert") "")
            (lp (cdr xs))))))))

(def (run-phase54-proof-carrying-dag-test!)
  ;; 0. Formal C11 REQ-IDWR-51 contract assertions
  (unless (idwr-proof-carrying-dag-admitted? 1 3 1 1 1 0 1 0 0) (error "req51 valid failed"))
  (when (idwr-proof-carrying-dag-admitted? 0 3 1 0 1 0 1 0 0) (error "req51 skip seal should fail"))
  (when (idwr-proof-carrying-dag-admitted? 1 3 1 1 0 0 1 0 0) (error "req51 skip tamper should fail"))
  (when (idwr-proof-carrying-dag-admitted? 1 0 0 1 1 0 1 0 0) (error "req51 skip sse should fail"))
  (displayln "P54_CONTRACT_REQ_IDWR_51_OK")

  (let* ((g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (snap-ok "/tmp/kont_p54_pcc.tl")
         (snap-bad "/tmp/kont_p54_pcc_tampered.tl")
         (tg (open-gguf-bpe-tokenizer g4-path))
         (tq (open-gguf-bpe-tokenizer q4-path))
         (sse-n 0) (sse-done 0) (park-ab 99) (park-recl 0)
         (dual-sealed 0) (tamper-rej 0) (reload-ok 0)
         (max-ab 0) (nan-sum 0))
    (try
      ;; Part A1: Gateway A — Live SSE Dual Formal Oracle Merge + Save
      (displayln "=== Phase 54 REQ-IDWR-51: Proof-Carrying DAG Cuts + SSE Dual-Oracle + Cross-PID Reload ===")
      (let* ((sessA  (make-worker-session-controller 19591))
             (planeA (make-idwr-delimited-control-plane sessA))
             (gwA    (make-openai-sse-gateway 19592 sessA planeA tg tq)))
        (try
          (session-open-worker! sessA)
          (start-openai-sse-gateway! gwA)
          (thread-sleep! 0.15)
          (let*-values (((st1 _j1) (%http-json-call 19592 "POST" "/v1/sessions/turn"
                                     (hash ("session_id" "pcc") ("model" "gemma-4-26b-a4b")
                                           ("max_tokens" 6) ("prompt" "Base turn for proof-carrying DAG cut"))))
                        ((ssse evs done?) (%http-sse-call 19592 "/v1/sessions/verified-merge"
                                            (hash ("session_id" "pcc") ("source_branch" "main")
                                                  ("target_turn" 1) ("branch_prefix" "pcc")
                                                  ("verifier_policy" "formal_dual_oracle")
                                                  ("stream" #t) ("max_tokens" 8)
                                                  ("prompt" "Stream dual formal proof and seal cut"))))
                        ((strA jtrA) (%http-json-call 19592 "GET" "/v1/sessions/tree?session_id=pcc" #f))
                        ((ssv  jsv)  (%http-json-call 19592 "POST" "/v1/sessions/save"
                                       (hash ("session_id" "pcc") ("path" snap-ok)))))
            (let* ((objs     (map (lambda (h) (or (hash-get h "object") "")) evs))
                   (has-fail (member "dag.branch_verify_failed" objs))
                   (has-pass (member "dag.branch_verified" objs))
                   (comp-ev  (let lp ((xs evs))
                               (cond ((null? xs) (make-hash-table))
                                     ((equal? (hash-get (car xs) "object") "dag.verified_merge_complete") (car xs))
                                     (else (lp (cdr xs))))))
                   (pcert    (or (hash-get comp-ev "proof_cert") ""))
                   (sy-n     (or (hash-get comp-ev "sysml_subprocs_run") 0))
                   (cb-n     (or (hash-get comp-ev "cbmc_subprocs_run") 0))
                   (tree-pc  (%branch-proof-cert-from-tree jtrA "main"))
                   (save-pc  (or (hash-get jsv "latest_proof_cert") "")))
              (set! sse-n (length evs))
              (set! sse-done (if done? 1 0))
              (set! park-ab (or (hash-get comp-ev "parked_active_big") 99))
              (set! park-recl (or (hash-get comp-ev "parked_reclaimed_mb") 0))
              (set! dual-sealed (if (and (equal? pcert "sysml+cbmc:ok")
                                         (equal? tree-pc "sysml+cbmc:ok")
                                         (equal? save-pc "sysml+cbmc:ok")) 1 0))
              (set! max-ab (max max-ab (atomic-box-ref (.@ planeA max-active-big-box))))
              (set! nan-sum (+ nan-sum (atomic-box-ref (.@ planeA total-nan-box))))
              (displayln "[1-sse-dual-pcc] http_200=" (%has? ssse "200 OK")
                         " sse_events=" sse-n " done=" done?
                         " sysml=" sy-n " cbmc=" cb-n
                         " parked_ab=" park-ab " reclaimed=" park-recl " MiB"
                         " proof_cert=" pcert " tree_cert=" tree-pc " save_cert=" save-pc)
              (unless (and (%has? st1 "200 OK") (%has? ssse "200 OK")
                           (%has? strA "200 OK") (%has? ssv "200 OK")
                           has-fail has-pass done? (>= sse-n 3)
                           (= sy-n 2) (= cb-n 2) (= park-ab 0) (>= park-recl 256)
                           (= dual-sealed 1))
                (error "Phase 54 Gateway A SSE proof-carrying merge failed" objs comp-ev jtrA jsv))))
          (stop-openai-sse-gateway! gwA)
          (let ((exA (session-close! sessA)))
            (unless (= exA 0) (error "Gateway A worker exit non-zero" exA)))
          (finally
            (stop-openai-sse-gateway! gwA)
            (session-close! sessA))))

      ;; Produce proof_cert-tampered copy on disk
      (let* ((raw (call-with-input-file snap-ok (lambda (p) (read-line p #f))))
             (bad (%replace-once raw "sysml+cbmc:ok" "sysml+cbmc:XX")))
        (when (string=? raw bad) (error "Failed to locate proof_cert in saved snapshot"))
        (call-with-output-file (list path: snap-bad truncate: #t)
          (lambda (p) (display bad p))))

      ;; Part A2: Gateway B (Fresh Store + Fresh Worker PID) — Tamper Reject + Valid Reload
      (let* ((sessB  (make-worker-session-controller 19593))
             (planeB (make-idwr-delimited-control-plane sessB))
             (gwB    (make-openai-sse-gateway 19594 sessB planeB tg tq)))
        (try
          (session-open-worker! sessB)
          (start-openai-sse-gateway! gwB)
          (thread-sleep! 0.15)
          (let*-values (((sbad jbad) (%http-json-call 19594 "POST" "/v1/sessions/load"
                                       (hash ("path" snap-bad))))
                        ((sok  jok)  (%http-json-call 19594 "POST" "/v1/sessions/load"
                                       (hash ("path" snap-ok))))
                        ((strB jtrB) (%http-json-call 19594 "GET" "/v1/sessions/tree?session_id=pcc" #f)))
            (let ((load-pc (or (hash-get jok "latest_proof_cert") ""))
                  (tree-pc (%branch-proof-cert-from-tree jtrB "main")))
              (set! tamper-rej (if (and (%has? sbad "400 Bad Request")
                                        (eq? (hash-get jbad "loaded") #f)
                                        (eq? (hash-get jbad "seal_verified") #f)) 1 0))
              (set! reload-ok  (if (and (%has? sok "200 OK")
                                        (eq? (hash-get jok "loaded") #t)
                                        (eq? (hash-get jok "seal_verified") #t)
                                        (equal? load-pc "sysml+cbmc:ok")
                                        (equal? tree-pc "sysml+cbmc:ok")) 1 0))
              (set! max-ab (max max-ab (atomic-box-ref (.@ planeB max-active-big-box))))
              (set! nan-sum (+ nan-sum (atomic-box-ref (.@ planeB total-nan-box))))
              (displayln "[2-cross-pid-pcc] tamper_400=" (= tamper-rej 1)
                         " reload_200=" (= reload-ok 1)
                         " load_cert=" load-pc " tree_cert_pidB=" tree-pc)
              (unless (and (= tamper-rej 1) (= reload-ok 1))
                (error "Phase 54 Gateway B tamper/reload failed" sbad jbad sok jok jtrB))))
          (stop-openai-sse-gateway! gwB)
          (let ((exB (session-close! sessB)))
            (unless (= exB 0) (error "Gateway B worker exit non-zero" exB)))
          (finally
            (stop-openai-sse-gateway! gwB)
            (session-close! sessB))))

      ;; Part B: Unified CLI `/dual-verify-merge` + `/tree`
      (let* ((cli-res (run-idwr-control-plane-cli!
                        19595
                        '("/turn gemma Base CLI turn for dual proof-carrying merge"
                          "/dual-verify-merge 1 clidu Dual SysML+CBMC proof-carrying CLI merge"
                          "/tree"
                          "/quit")))
             (cli-ok  (and (cdr (assq 'dag-auto-merge-ok cli-res))
                           (= (cdr (assq 'worker-exit cli-res)) 0)
                           (<= (cdr (assq 'max-active-big cli-res)) 1))))
        (set! max-ab (max max-ab (cdr (assq 'max-active-big cli-res))))
        (set! nan-sum (+ nan-sum (cdr (assq 'total-nan-inf cli-res))))
        (displayln "[3-cli-dual-verify-merge] cli_ok=" cli-ok
                   " max_active_big=" max-ab " total_nan=" nan-sum)
        (unless cli-ok (error "Phase 54 CLI /dual-verify-merge failed" cli-res)))

      (let ((req51 (idwr-proof-carrying-dag-admitted?
                     dual-sealed sse-n sse-done reload-ok tamper-rej
                     park-ab max-ab 0 nan-sum)))
        (displayln "[4-p54-summary] dual_sealed=" dual-sealed
                   " sse_events=" sse-n " sse_done=" sse-done
                   " reload_ok=" reload-ok " tamper_rej=" tamper-rej
                   " parked_ab=" park-ab " max_active_big=" max-ab
                   " req51=" req51)
        (unless req51 (error "Phase 54 REQ-IDWR-51 failed" req51))
        (displayln "HARNESS-OK"))
      (finally
        (with-catch void (lambda () (when (file-exists? snap-ok) (delete-file snap-ok))))
        (with-catch void (lambda () (when (file-exists? snap-bad) (delete-file snap-bad))))
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)))))

(run-phase54-proof-carrying-dag-test!)
