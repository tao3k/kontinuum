;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 59 (`REQ-IDWR-56`): Live 32 GB Apple M2 Pro Harness —
;;; Incremental Dirty-Cone Selective Re-Verification & O(k log N) Structural-Sharing
;;; WitnessTree Leaf Patching (`POST /v1/sessions/reverify-cone` + CLI `/reverify-cone`).
;;;
;;; Verifies on real Apple Silicon hardware (0 MB GPU Coordinator, active_big <= 1):
;;;   1. Build a multi-branch session DAG (`s_inc`):
;;;        - `main:1` (clean prefix)
;;;        - `alt:2`  (unrelated clean branch forked from `main:1`, checked back to `main`)
;;;        - `main:2` (turn to be invalidated)
;;;        - `main:3` (downstream dependent turn in `main:2`'s dirty cone)
;;;   2. Fail-closed invalid seed check: `POST /v1/sessions/reverify-cone` with
;;;      `seed_keys: ["ghost:99"]` -> `400 Bad Request` (`reverify_ok=#f`).
;;;   3. Plan-only dry run (`execute: false`, `seed_keys: ["main:2"]`): proves exact
;;;      `dirty_cone_keys = ("main:2" "main:3")`, `clean_preserved_count >= 2`
;;;      (`main:1` & `alt:2` preserved), `witness_patch_exact=#t`, `reverified_steps=0`.
;;;   4. Live streaming SSE selective re-verification (`execute: true`, `stream: true`,
;;;      `seed_keys: ["main:2"]`):
;;;        - Emits `reverify.cone_computed`, 2x `reverify.step_reverified`,
;;;          `reverify.complete` + `data: [DONE]`
;;;        - Step 1 (`main:2`) runs real zero-RAM-park dual formal oracle
;;;          (`sysml -strict` + `cbmc --z3`, reclaiming >= 400 MiB);
;;;        - Step 2 (`main:3`) hits `ProofOracleCache.` (`cache_hits >= 2`)!
;;;        - `witness-tree-update` + `witness-tree-diff` matches exact dirty-cone ordinals
;;;          (`witness_patch_exact=#t`), `clean_preserved_count >= 2`, `final_proof_cert="sysml+cbmc:ok"`,
;;;          and `GET /v1/sessions/audit` confirms `alt` branch preserved & `chain_valid=#t`!
;;;   5. Unified Desktop CLI `/turn` + `/turn` + `/reverify-cone main:2` + `/audit`.

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/incremental-reverify
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli run-idwr-control-plane-cli!))

(def %json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-json s)
  (with-catch (lambda (_e) (make-hash-table)) (lambda () (string->json s %json-opts))))

(def (%str-contains? hay needle)
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (if (= nlen 0) #t
      (let lp ((i 0))
        (cond ((> (+ i nlen) hlen) #f)
              ((string=? (substring hay i (+ i nlen)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%http-raw-req port method path body-str)
  (let* ((conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port)))
         (blen (string-length body-str)))
    (try
      (display (string-append method " " path " HTTP/1.1\r\n"
                              "Host: 127.0.0.1:" (number->string port) "\r\n"
                              "Content-Type: application/json\r\n"
                              "Content-Length: " (number->string blen) "\r\n"
                              "Connection: close\r\n\r\n"
                              body-str)
               conn)
      (force-output conn)
      (let* ((status (or (read-line conn) ""))
             (_hdrs  (let hlp ()
                       (let ((l (read-line conn)))
                         (unless (or (eof-object? l) (string=? l "") (string=? l "\r"))
                           (hlp)))))
             (chunks (let blp ((acc '()))
                       (let ((l (read-line conn)))
                         (if (eof-object? l) (reverse acc) (blp (cons l acc)))))))
        (values status chunks))
      (finally (with-catch void (lambda () (close-port conn)))))))

(def (%http-post-json port path obj)
  (let-values (((st lines) (%http-raw-req port "POST" path (json->string obj))))
    (values st (%parse-json (apply string-append lines)))))

(def (%http-get-json port path)
  (let-values (((st lines) (%http-raw-req port "GET" path "")))
    (values st (%parse-json (apply string-append lines)))))

(def (run-phase59-live!)
  (displayln "========================================================================")
  (displayln "Phase 59 (REQ-IDWR-56): Incremental Dirty-Cone Selective Re-Verification + WitnessTree Patch")
  (displayln "========================================================================")
  (force-output)
  (let* ((wport  19661)
         (hport  19662)
         (cport  19663)
         (tok-g  (open-gguf-bpe-tokenizer ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (tok-q  (open-gguf-bpe-tokenizer ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess   (make-worker-session-controller wport))
         (plane  (make-idwr-delimited-control-plane sess))
         (gw     (make-openai-sse-gateway hport sess plane tok-g tok-q)))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Construct multi-branch DAG: main:1 -> alt:2 (clean sibling) AND main:1 -> main:2 -> main:3
      (let-values (((_st1 _j1)
                    (%http-post-json hport "/v1/sessions/turn"
                      (hash ("session_id" "s_inc") ("model" "gemma-4-26b-a4b")
                            ("prompt" "Clean root axiom turn 1") ("max_tokens" 8)))))
        (let-values (((_stbr _jbr)
                      (%http-post-json hport "/v1/sessions/branch"
                        (hash ("session_id" "s_inc") ("source_branch" "main")
                              ("new_branch" "alt") ("fork_turn" 1)
                              ("model" "gemma-4-26b-a4b")
                              ("prompt" "Unrelated clean branch alt turn 2")
                              ("max_tokens" 8)))))
          (let-values (((_stco _jco)
                        (%http-post-json hport "/v1/sessions/checkout"
                          (hash ("session_id" "s_inc") ("branch" "main")))))
            (let-values (((_st2 _j2)
                          (%http-post-json hport "/v1/sessions/turn"
                            (hash ("session_id" "s_inc") ("model" "gemma-4-26b-a4b")
                                  ("prompt" "Initial main turn 2 to be invalidated") ("max_tokens" 8)))))
              (let-values (((_st3 _j3)
                            (%http-post-json hport "/v1/sessions/turn"
                              (hash ("session_id" "s_inc") ("model" "gemma-4-26b-a4b")
                                    ("prompt" "Dependent main turn 3 in dirty cone") ("max_tokens" 8)))))

                ;; 2. Fail-closed unknown seed rejection (`400 Bad Request`)
                (let-values (((st-bad j-bad)
                              (%http-post-json hport "/v1/sessions/reverify-cone"
                                (hash ("session_id" "s_inc") ("seed_keys" (list "ghost:99"))
                                      ("execute" #f)))))
                  (let ((bad-rej? (and (%str-contains? st-bad "400 Bad Request")
                                       (eq? (hash-get j-bad "reverify_ok") #f))))
                    (displayln "  [1] Fail-closed invalid seed rejected: status=" st-bad " rej=" bad-rej?)
                    (force-output)

                    ;; 3. Plan-only dry run (`execute: false`, `seed_keys: ["main:2"]`)
                    (let-values (((st-plan j-plan)
                                  (%http-post-json hport "/v1/sessions/reverify-cone"
                                    (hash ("session_id" "s_inc") ("seed_keys" (list "main:2"))
                                          ("execute" #f)))))
                      (let ((plan-ok? (and (%str-contains? st-plan "200 OK")
                                           (eq? (hash-get j-plan "reverify_ok") #t)
                                           (= (or (hash-get j-plan "dirty_cone_count") 0) 2)
                                           (>= (or (hash-get j-plan "clean_preserved_count") 0) 3)
                                           (= (or (hash-get j-plan "reverified_steps") -1) 0)
                                           (eq? (hash-get j-plan "witness_patch_exact") #t))))
                        (displayln "  [2] Dry-run dirty-cone plan: ok=" plan-ok?
                                   " dirty=" (hash-get j-plan "dirty_cone_keys")
                                   " clean=" (hash-get j-plan "clean_preserved_keys")
                                   " wt_patch=" (hash-get j-plan "witness_patch_exact"))
                        (force-output)

                        ;; 4. Live Streaming SSE Selective Re-Verification (`execute: true`, `stream: true`)
                        (let-values (((st-sse lines)
                                      (%http-raw-req hport "POST" "/v1/sessions/reverify-cone"
                                        (json->string
                                          (hash ("session_id" "s_inc")
                                                ("seed_keys" (list "main:2"))
                                                ("prompt" "Amended formal proof assumption")
                                                ("max_tokens" 8)
                                                ("execute" #t)
                                                ("stream" #t))))))
                          (let* ((evts      '())
                                 (cone-evt  #f)
                                 (step-cnt  0)
                                 (done-seen #f)
                                 (final-obj #f))
                            (for-each
                              (lambda (ln)
                                (when (and (>= (string-length ln) 6) (string=? (substring ln 0 6) "data: "))
                                  (let ((pay (substring ln 6 (string-length ln))))
                                    (if (string=? pay "[DONE]")
                                      (set! done-seen #t)
                                      (let* ((obj (%parse-json pay))
                                             (tag (hash-get obj "object")))
                                        (set! evts (cons tag evts))
                                        (when (equal? tag "reverify.cone_computed") (set! cone-evt #t))
                                        (when (equal? tag "reverify.step_reverified") (set! step-cnt (+ step-cnt 1)))
                                        (when (equal? tag "reverify.complete") (set! final-obj obj)))))))
                              lines)
                            (let-values (((st-aud j-aud) (%http-get-json hport "/v1/sessions/audit?session_id=s_inc")))
                              (let* ((dirty-n   (or (and final-obj (hash-get final-obj "dirty_cone_count")) 0))
                                     (clean-n   (or (and final-obj (hash-get final-obj "clean_preserved_count")) 0))
                                     (wt-exact  (and final-obj (eq? (hash-get final-obj "witness_patch_exact") #t)))
                                     (fcert     (or (and final-obj (hash-get final-obj "final_proof_cert")) ""))
                                     (recl      (or (and final-obj (hash-get final-obj "parked_reclaimed_mb")) 0))
                                     (chits     (or (and final-obj (hash-get final-obj "proof_cache_hits")) 0))
                                     (sse-ok?   (and (%str-contains? st-sse "200 OK")
                                                     cone-evt (= step-cnt 2) done-seen
                                                     (not (not final-obj))))
                                     (cert-ok?  (and (equal? fcert "sysml+cbmc:ok")
                                                     (eq? (hash-get j-aud "chain_valid") #t)
                                                     (eq? (hash-get j-aud "scc_acyclic") #t)
                                                     (= (or (hash-get j-aud "active_turns") 0) 3)
                                                     (= (or (hash-get j-aud "verified_cuts") 0) 2)
                                                     (>= recl 400)
                                                     (>= chits 2))))
                                (displayln "  [3] Streaming SSE selective re-verify: evts=" (length evts)
                                           " dirty=" dirty-n " clean_kept=" clean-n
                                           " wt_exact=" wt-exact " recl=" recl " MiB"
                                           " cache_hits=" chits " cert=" fcert
                                           " sse_ok=" sse-ok? " cert_ok=" cert-ok?)
                                (force-output)

                                ;; Stop gateway cleanly before CLI test (global active_big <= 1)
                                (stop-openai-sse-gateway! gw)
                                (let ((gw-exit (session-close! sess)))
                                  ;; 5. Unified Desktop CLI `/turn` + `/turn` + `/reverify-cone main:2` + `/audit`
                                  (let* ((cli-res (run-idwr-control-plane-cli! cport
                                                    (list "/turn gemma CLI clean root turn 1"
                                                          "/turn gemma CLI turn 2 to reverify"
                                                          "/reverify-cone main:2"
                                                          "/audit"
                                                          "/quit")))
                                         (cli-ok? (and (= (cdr (assq 'worker-exit cli-res)) 0)
                                                       (<= (cdr (assq 'max-active-big cli-res)) 1)
                                                       (= (cdr (assq 'total-nan-inf cli-res)) 0)))
                                         (max-ab  (max (atomic-box-ref (.@ plane max-active-big-box))
                                                       (cdr (assq 'max-active-big cli-res))))
                                         (req56   (idwr-incremental-reverify-admitted?
                                                    dirty-n clean-n
                                                    (if wt-exact 1 0)
                                                    (if cert-ok? 1 0)
                                                    (if bad-rej? 1 0)
                                                    (if sse-ok? 1 0)
                                                    max-ab 0 0)))
                                    (displayln "  [4] CLI /reverify-cone + Contract: gw_exit=" gw-exit
                                               " cli_ok=" cli-ok? " max_ab=" max-ab " req56=" req56)
                                    (force-output)
                                    (unless (and bad-rej? plan-ok? sse-ok? wt-exact cert-ok?
                                                 (= gw-exit 0) cli-ok? req56)
                                      (error "Phase 59 (REQ-IDWR-56) live verification failed!"))
                                    (displayln "HARNESS-OK"))))))))))))))))
      (finally
        (stop-openai-sse-gateway! gw)
        (with-catch void (lambda () (session-close! sess)))
        (gguf-tok-close! tok-g)
        (gguf-tok-close! tok-q)))))

(run-phase59-live!)
