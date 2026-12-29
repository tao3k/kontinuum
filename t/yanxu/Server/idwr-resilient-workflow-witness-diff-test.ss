;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 58 (`REQ-IDWR-55`): Live 32 GB Apple M2 Pro Harness —
;;; SIGKILL-Resilient Verified Epistemic Workflow + Cross-PID WitnessTree
;;; Snapshot Diff (`POST /v1/sessions/diff-snapshots` + CLI `/diff-snapshots`).
;;;
;;; Verifies on real Apple Silicon hardware (0 MB GPU Coordinator, active_big <= 1):
;;;   1. Streaming `POST /v1/sessions/verified-workflow` with real POSIX `SIGKILL`
;;;      injected mid-workflow (`inject_sigkill_step: 2`): outer `:std/control`
;;;      supervisor transparently reaps dead Worker PID, cold-boots a fresh Worker
;;;      PID, emits `workflow.worker_recovered`, completes zero-RAM-park dual formal
;;;      oracle (`sysml -strict` + `cbmc --z3`), auto-heals dirty cone, and seals
;;;      final Merkle DAG (`0` HTTP 500s).
;;;   2. Cross-PID `POST /v1/sessions/diff-snapshots`:
;;;      - Identical snapshot vs live `"session:s_wf"` (`identical=#t`, `wt_used=#t`, `diff=0`)
;;;      - Same-size diverged snapshots exercising $O(k \log N)$ `witness-tree-diff`
;;;        (`wt_used=#t`, `witness_diff_ordinals >= 1`, `total_diff_count >= 1`)
;;;      - Variable-size diverged snapshots (`added_nodes >= 1`)
;;;      - Tampered 1-byte-flipped snapshot -> fail-closed `400 Bad Request`
;;;   3. Unified Desktop CLI `/verified-workflow sigkill`, `/save`, `/diff-snapshots`.

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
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

(def (%tamper-file! src dst)
  (let* ((raw (call-with-input-file src (lambda (p) (read-line p #f))))
         (n   (string-length raw))
         (mid (quotient n 2))
         (ch  (string-ref raw mid))
         (rep (if (char=? ch #\0) #\9 #\0))
         (bad (string-append (substring raw 0 mid) (string rep) (substring raw (+ mid 1) n))))
    (call-with-output-file (list path: dst truncate: #t)
      (lambda (p) (display bad p)))))

(def (run-phase58-live!)
  (displayln "========================================================================")
  (displayln "Phase 58 (REQ-IDWR-55): SIGKILL-Resilient Verified Workflow + Cross-PID WitnessTree Diff")
  (displayln "========================================================================")
  (let* ((wport  19631)
         (hport  19632)
         (cport  19633)
         (snap-a "/tmp/kont_p58_snap_a.tl")
         (snap-b "/tmp/kont_p58_snap_b.tl")
         (snap-alt "/tmp/kont_p58_snap_alt.tl")
         (snap-bad "/tmp/kont_p58_snap_bad.tl")
         (snap-cli "/tmp/kont_p58_cli_snap.tl")
         (tok-g  (open-gguf-bpe-tokenizer ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (tok-q  (open-gguf-bpe-tokenizer ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess   (make-worker-session-controller wport))
         (plane  (make-idwr-delimited-control-plane sess))
         (gw     (make-openai-sse-gateway hport sess plane tok-g tok-q))
         (http-500-cnt (make-atomic-box 0))
         (wf-tasks
           (list
             (hash ("id" "draft") ("model" "gemma-4-26b-a4b") ("weight" 6)
                   ("deps" (list "prove")) ("prompt" "Phase 58 resilient draft") ("verified_merge" #f))
             (hash ("id" "prove") ("model" "qwen4-35b-a3b") ("weight" 12)
                   ("deps" (list "draft")) ("prompt" "Phase 58 formal prove after SIGKILL") ("verified_merge" #t))
             (hash ("id" "spec")  ("model" "gemma-4-26b-a4b") ("weight" 4)
                   ("deps" (list "draft" "prove")) ("prompt" "Phase 58 speculative tail") ("verified_merge" #f)))))
    (def (check-500! st)
      (when (%str-contains? st " 500 ")
        (atomic-box-set! http-500-cnt (+ (atomic-box-ref http-500-cnt) 1))))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Streaming SIGKILL-Resilient Verified Workflow (`inject_sigkill_step: 2`)
      (let-values (((st lines)
                    (%http-raw-req hport "POST" "/v1/sessions/verified-workflow"
                      (json->string
                        (hash ("session_id" "s_wf")
                              ("max_tokens" 8)
                              ("require_verified_tail" #t)
                              ("inject_sigkill_step" 2)
                              ("stream" #t)
                              ("tasks" wf-tasks))))))
        (check-500! st)
        (let* ((evts      '())
               (done-seen #f)
               (rec-seen  #f)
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
                      (when (equal? tag "workflow.worker_recovered")
                        (set! rec-seen #t))
                      (when (equal? tag "workflow.complete")
                        (set! final-obj obj)))))))
            lines)
          (let* ((sk-rec   (or (and final-obj (hash-get final-obj "sigkill_recovered")) 0))
                 (pid-b    (or (and final-obj (hash-get final-obj "worker_pid_before")) 0))
                 (pid-a    (or (and final-obj (hash-get final-obj "worker_pid_after")) 0))
                 (auto-rb  (and final-obj (eq? (hash-get final-obj "auto_rollback") #t)))
                 (healed   (or (and final-obj (hash-get final-obj "dirty_cone_healed")) 0))
                 (fcert    (or (and final-obj (hash-get final-obj "final_proof_cert")) ""))
                 (recl     (or (and final-obj (hash-get final-obj "parked_reclaimed_mb")) 0))
                 (wf-ok?   (and (%str-contains? st "200 OK")
                                done-seen rec-seen
                                (>= sk-rec 1) (> pid-b 0) (> pid-a 0) (not (= pid-b pid-a))
                                auto-rb (>= healed 1)
                                (equal? fcert "sysml+cbmc:ok")
                                (>= recl 400))))
            (displayln "  [1] SIGKILL SSE workflow: evts=" (length evts)
                       " rec_evt=" rec-seen " sk_rec=" sk-rec
                       " pid=" pid-b "->" pid-a " recl=" recl " MiB"
                       " auto_rb=" auto-rb " healed=" healed " cert=" fcert
                       " done=" done-seen " ok=" wf-ok?)
            (force-output)

            ;; 2. Persist Snapshot A + verify Identical Cross-PID WitnessTree Diff (file vs live session)
            (let-values (((st-sva j-sva)
                          (%http-post-json hport "/v1/sessions/save"
                            (hash ("session_id" "s_wf") ("path" snap-a)))))
              (check-500! st-sva)
              (let-values (((st-id j-id)
                            (%http-post-json hport "/v1/sessions/diff-snapshots"
                              (hash ("path_a" snap-a) ("path_b" "session:s_wf")))))
                (check-500! st-id)
                (let ((id-ok? (and (%str-contains? st-id "200 OK")
                                   (eq? (hash-get j-id "diff_ok") #t)
                                   (eq? (hash-get j-id "identical") #t)
                                   (eq? (hash-get j-id "witness_tree_diff_used") #t)
                                   (= (or (hash-get j-id "total_diff_count") -1) 0)
                                   (= (or (hash-get j-id "dag_merkle_root_a") 0)
                                      (or (hash-get j-id "dag_merkle_root_b") 1)))))
                  (displayln "  [2] Identical WitnessTree diff: ok=" id-ok?
                             " wt_used=" (hash-get j-id "witness_tree_diff_used")
                             " root=" (hash-get j-id "dag_merkle_root_a"))
                  (force-output)

                  ;; 3. Same-size diverged snapshot (`s_alt`: 2 turns on main vs `s_wf` with 2 verified turns + branches)
                  ;;    First save Snapshot B after appending a turn to `s_wf` (variable-size diff),
                  ;;    AND create `s_alt_same` by loading `snap-a` into `s_alt`, rewinding turn 2, and committing a new turn 2!
                  (let-values (((st-ld j-ld)
                                (%http-post-json hport "/v1/sessions/load"
                                  (hash ("path" snap-a) ("session_id" "s_alt")))))
                    (check-500! st-ld)
                    (let-values (((st-rw j-rw)
                                  (%http-post-json hport "/v1/sessions/rewind"
                                    (hash ("session_id" "s_alt") ("target_turn" 1)
                                          ("model" "gemma-4-26b-a4b")
                                          ("prompt" "Alternative diverged branch turn 2")
                                          ("max_tokens" 8)))))
                      (check-500! st-rw)
                      (let-values (((st-svalt j-svalt)
                                    (%http-post-json hport "/v1/sessions/save"
                                      (hash ("session_id" "s_alt") ("path" snap-alt)))))
                        (check-500! st-svalt)
                        ;; Also commit 1 extra turn on `s_wf` and save `snap-b` (variable-size added-nodes diff)
                        (let-values (((st-t3 j-t3)
                                      (%http-post-json hport "/v1/sessions/turn"
                                        (hash ("session_id" "s_wf") ("model" "gemma-4-26b-a4b")
                                              ("prompt" "Post-certification turn 3") ("max_tokens" 8)))))
                          (check-500! st-t3)
                          (let-values (((st-svb j-svb)
                                        (%http-post-json hport "/v1/sessions/save"
                                          (hash ("session_id" "s_wf") ("path" snap-b)))))
                            (check-500! st-svb)
                            ;; 3a. Same-size O(k log N) WitnessTree diff (snap-a vs snap-alt)
                            (let-values (((st-da j-da)
                                          (%http-post-json hport "/v1/sessions/diff-snapshots"
                                            (hash ("path_a" snap-a) ("path_b" snap-alt)))))
                              (check-500! st-da)
                              ;; 3b. Variable-size structural diff (snap-a vs snap-b)
                              (let-values (((st-db j-db)
                                            (%http-post-json hport "/v1/sessions/diff-snapshots"
                                              (hash ("path_a" snap-a) ("path_b" snap-b)))))
                                (check-500! st-db)
                                ;; 4. Fail-closed tampered snapshot rejection
                                (%tamper-file! snap-a snap-bad)
                                (let-values (((st-bad j-bad)
                                              (%http-post-json hport "/v1/sessions/diff-snapshots"
                                                (hash ("path_a" snap-a) ("path_b" snap-bad)))))
                                  (check-500! st-bad)
                                  (let* ((wt-div-used (eq? (hash-get j-da "witness_tree_diff_used") #t))
                                         (wt-div-ords (or (hash-get j-da "witness_diff_ordinals") '()))
                                         (wt-div-cnt  (or (hash-get j-da "total_diff_count") 0))
                                         (var-added   (length (or (hash-get j-db "added_nodes") '())))
                                         (tamper-rej? (and (%str-contains? st-bad "400 Bad Request")
                                                           (eq? (hash-get j-bad "diff_ok") #f)))
                                         (div-ok?     (and (%str-contains? st-da "200 OK")
                                                           (eq? (hash-get j-da "identical") #f)
                                                           wt-div-used
                                                           (>= (length wt-div-ords) 1)
                                                           (>= wt-div-cnt 1)
                                                           (>= var-added 1))))
                                    (displayln "  [3] Diverged WitnessTree diff: wt_used=" wt-div-used
                                               " wt_ords=" wt-div-ords
                                               " tot_diff=" wt-div-cnt
                                               " cert_chg=" (hash-get j-da "changed_proof_certs")
                                               " var_added=" var-added " ok=" div-ok?)
                                    (displayln "  [4] Tampered snapshot rejected: status=" st-bad
                                               " rej=" tamper-rej?)
                                    (force-output)

                                    ;; Cleanly stop gateway before CLI test to guarantee active_big <= 1 globally!
                                    (stop-openai-sse-gateway! gw)
                                    (let ((gw-exit (session-close! sess)))
                                      ;; 5. Unified Desktop CLI `/verified-workflow` + `/save` + `/diff-snapshots`
                                      (let* ((cli-res (run-idwr-control-plane-cli! cport
                                                        (list "/verified-workflow"
                                                              (string-append "/save " snap-cli)
                                                              (string-append "/diff-snapshots " snap-a " " snap-cli)
                                                              "/quit")))
                                             (cli-ok? (and (= (cdr (assq 'worker-exit cli-res)) 0)
                                                           (<= (cdr (assq 'max-active-big cli-res)) 1)
                                                           (= (cdr (assq 'total-nan-inf cli-res)) 0)))
                                             (max-ab  (max (atomic-box-ref (.@ plane max-active-big-box))
                                                           (cdr (assq 'max-active-big cli-res))))
                                             (z500    (if (= (atomic-box-ref http-500-cnt) 0) 1 0))
                                             (req55   (idwr-resilient-wf-diff-admitted?
                                                        sk-rec
                                                        (if wf-ok? 1 0)
                                                        (if id-ok? 1 0)
                                                        wt-div-cnt
                                                        (if tamper-rej? 1 0)
                                                        z500
                                                        max-ab 0 0)))
                                        (displayln "  [5] CLI /verified-workflow sigkill + /diff-snapshots: gw_exit=" gw-exit
                                                   " cli_ok=" cli-ok? " max_ab=" max-ab " http500=" (atomic-box-ref http-500-cnt)
                                                   " req55=" req55)
                                        (unless (and wf-ok? id-ok? div-ok? tamper-rej? (= gw-exit 0) cli-ok? (= z500 1) req55)
                                          (error "Phase 58 (REQ-IDWR-55) live verification failed!"))
                                        (displayln "HARNESS-OK"))))))))))))))))))
      (finally
        (stop-openai-sse-gateway! gw)
        (with-catch void (lambda () (session-close! sess)))
        (gguf-tok-close! tok-g)
        (gguf-tok-close! tok-q)
        (for-each (lambda (p) (with-catch void (lambda () (delete-file p))))
                  (list snap-a snap-b snap-alt snap-bad snap-cli))))))

(run-phase58-live!)
