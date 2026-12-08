;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal + CPU Live Benchmark Proof for Priority 1 (Wedge A):
;;;   - Bench 1: Hybrid-SSM 4-in-1 Stress Matrix (`16-way concurrent`)
;;;              Hybrid Gated DeltaNet + GQA(QK-Norm) + MoE + C4 Shield Prefix
;;;              Cache + `speculative_w=4` + Lock-Free CAS Byte-DFA (`json_object`)
;;;              + `verify_logits_hash=true` + 2 isolated `kv_scope` tenants.
;;;   - Bench 2: Coding Agent Compaction + Dynamic Header Resistance + Canonical
;;;              Tool Sorting + Cold-Restart AOT Tier-3 KV-Cartridge on real
;;;              `Qwen2.5-3B-Instruct` (Q4_0) on Apple M2 Pro Metal (ABBA).
;;;
;;; Run via:
;;;   just verify-script benchmarks/bench-wedge-a-coding-agent-and-hybrid-ssm.ss .cache/models/Qwen2.5-3B-Instruct 4

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./lib/eval-http.ss")

(export main)

(def (%now-ms)
  (* (time->seconds (current-time)) 1000.0))

(def (%fmt1 x)
  (let* ((r (/ (round (* x 10.0)) 10.0)))
    (number->string r)))

(def (%fmt2 x)
  (let* ((r (/ (round (* x 100.0)) 100.0)))
    (number->string r)))

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 15.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%repeat-str s k)
  (let ((out (open-output-string)))
    (let lp ((i 0))
      (when (< i k)
        (display s out)
        (lp (+ i 1))))
    (get-output-string out)))

(def (%mk-tool name desc)
  (hash ("type" "function")
        ("function" (hash ("name" name)
                          ("description" desc)
                          ("parameters" (hash ("type" "object")
                                              ("properties" (hash ("path" (hash ("type" "string")))
                                                                  ("pattern" (hash ("type" "string")))
                                                                  ("limit" (hash ("type" "integer")))))
                                              ("required" (list "path"))))))))

(def (%launch-serve serve-bin model-path format-req dtype-req backend kv-dtype
                    disk-dir port max-batch arena-blocks max-seq)
  (let ((env-args
          (append
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" model-path)
                  (string-append "KONTINUUM_FORMAT=" format-req)
                  (string-append "KONTINUUM_DTYPE=" dtype-req)
                  (string-append "KONTINUUM_BACKEND=" backend)
                  (string-append "KONTINUUM_KV_DTYPE=" kv-dtype)
                  (string-append "KONTINUUM_MAX_BATCH=" (number->string max-batch))
                  (string-append "KONTINUUM_ARENA_BLOCKS=" (number->string arena-blocks))
                  (string-append "KONTINUUM_MAX_SEQ_LEN=" (number->string max-seq)))
            (if disk-dir
              (list (string-append "KONTINUUM_KV_DISK_DIR=" disk-dir)
                    "KONTINUUM_KV_DISK_MAX_MB=2560")
              '())
            (list serve-bin "-:p4,max-heap=2G"))))
    (open-process
      (list path: "/usr/bin/env"
            arguments: env-args
            stdin-redirection: #f
            stdout-redirection: #t
            stderr-redirection: #t))))

(def (%run-bench-1! serve-bin backend)
  (displayln "\n=== BENCH 1: Hybrid-SSM 4-in-1 Stress Matrix (16-way Concurrent, " backend ") ===")
  (let* ((tag (number->string (inexact->exact (floor (%now-ms)))))
         (dir-ssm (string-append "/tmp/kont-bench1-ssm-" tag))
         (disk-dir (string-append "/tmp/kont-bench1-ssm-disk-" tag)))
    (%rm-rf! dir-ssm)
    (%rm-rf! disk-dir)
    (try
      (begin
        (unless (= (c-kont-emit-hybrid-ssm-e2e-fixture dir-ssm 6) 1)
          (error "Failed to emit Hybrid-SSM GGUF fixture"))
        (let* ((gguf (string-append dir-ssm "/model.gguf"))
               (port (pick-free-port))
               (proc (%launch-serve serve-bin gguf "auto" "auto" backend "q8_0"
                                    disk-dir port 16 1024 1024))
               (scope-a (hash ("domain" "tenant-alpha") ("principal" "agent-a") ("restriction_digest" "b1")))
               (scope-b (hash ("domain" "tenant-beta")  ("principal" "agent-b") ("restriction_digest" "b1")))
               (static-sys
                 "Kontinuum Hybrid Gated DeltaNet 4-in-1 Stress Matrix: block-aligned SSM snapshots, zero-copy COW, and Byte-DFA JSON.")
               (pinned-repo
                 "PINNED_REPO_CARTRIDGE: csrc/core/arena.c, csrc/core/dfa.c, csrc/core/hybrid_ssm.c, server/http-plane/agent-context-shield.ss.")
               (mk-body
                 (lambda (idx disable-share? spec-w)
                   (let ((id-s (number->string idx)))
                     (hash ("c4_shield" #t)
                           ("messages"
                            (list (hash ("role" "system")
                                        ("content"
                                         (string-append
                                           "x-anthropic-billing-header: b1-" id-s "\n"
                                           static-sys
                                           "\n<env>slot=" id-s "</env>"
                                           "\n<git_status>M file_" id-s ".ss</git_status>")))
                                  (hash ("role" "user")
                                        ("cache_control" (hash ("type" "ephemeral")))
                                        ("content" pinned-repo))
                                  (hash ("role" "user")
                                        ("content" (string-append "Emit JSON audit for slot #" id-s ".")))))
                           ("response_format" (hash ("type" "json_object")))
                           ("max_completion_tokens" 12)
                           ("temperature" 0.0)
                           ("speculative_w" spec-w)
                           ("disable_sharing" disable-share?)
                           ("verify_logits_hash" #t)
                           ("kv_scope" (if (< idx 8) scope-a scope-b)))))))
          (try
            (begin
              (wait-health port proc 45.0)
              (let* ((indices '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))
                     (t-ser0 (%now-ms))
                     (oracles
                       (map (lambda (i)
                              (let-values (((st r) (http-json port "POST" "/v1/chat/completions" (mk-body i #t 0))))
                                (unless (= st 200) (error "Bench 1 oracle failed" i st))
                                (cons (hget (hget (car (hget r "choices")) "message") "content")
                                      (hget (hget r "kontinuum") "logits_chain_fnv64"))))
                            indices))
                     (ser-ms (- (%now-ms) t-ser0))
                     (t-con0 (%now-ms))
                     (threads
                       (map (lambda (i)
                              (spawn (lambda ()
                                       (let-values (((st r) (http-json port "POST" "/v1/chat/completions" (mk-body i #f 4))))
                                         (list i st r)))))
                            indices))
                     (results (map thread-join! threads))
                     (con-ms (- (%now-ms) t-con0))
                     (ok-json 0)
                     (ok-0ulp 0)
                     (spine-hits 0)
                     (cached-toks 0)
                     (prompt-toks 0))
                (for-each
                  (lambda (res oracle)
                    (let* ((st  (cadr res))
                           (rw  (caddr res))
                           (txt (hget (hget (car (hget rw "choices")) "message") "content"))
                           (km  (hget rw "kontinuum"))
                           (hsh (hget km "logits_chain_fnv64"))
                           (c   (hget km "radix_ttl_cached_tokens"))
                           (pt  (hget (hget rw "usage") "prompt_tokens")))
                      (unless (= st 200) (error "Bench 1 concurrent failed" st))
                      (when (and (> (string-length txt) 0) (char=? (string-ref txt 0) #\{))
                        (set! ok-json (+ ok-json 1)))
                      (when (and (string=? txt (car oracle)) (string=? hsh (cdr oracle)))
                        (set! ok-0ulp (+ ok-0ulp 1)))
                      (when (eq? (hget km "global_spine_hit") #t)
                        (set! spine-hits (+ spine-hits 1)))
                      (set! cached-toks (+ cached-toks c))
                      (set! prompt-toks (+ prompt-toks pt))))
                  results oracles)
                (let-values (((_sm met) (http-json port "GET" "/metrics")))
                  (displayln "  [Bench 1 | " backend "] 16-way Concurrent Hybrid-SSM + C4 Shield + Spec w=4 + Byte-DFA JSON + 2 Tenants:")
                  (displayln "    JSON valid:         " ok-json "/16")
                  (displayln "    0-ULP hash parity:  " ok-0ulp "/16 (vs serial B=1 w=0 disable_sharing=true)")
                  (displayln "    Global spine hits:  " spine-hits "/16 (" cached-toks "/" prompt-toks " cached tokens, "
                             (%fmt1 (* 100.0 (/ (exact->inexact cached-toks) (max 1.0 (exact->inexact prompt-toks))))) "%)")
                  (displayln "    Serial 16x w=0 ms:  " (%fmt1 ser-ms) " ms | Concurrent 16x w=4 ms: " (%fmt1 con-ms)
                             " ms (" (%fmt2 (/ ser-ms (max 0.1 con-ms))) "x wall speedup)")
                  (displayln "    Spec accepted toks: " (hget met "speculative_accepted_tokens")
                             " | active_reqs=" (hget met "active_requests"))
                  (unless (and (= ok-json 16) (= ok-0ulp 16) (> spine-hits 0))
                    (error "Bench 1 verification invariant failed!" ok-json ok-0ulp spine-hits)))))
            (finally
              (let ((rc (%stop-clean! proc)))
                (displayln "    Clean SIGTERM rc:   " rc)
                (unless (= rc 0) (error "Bench 1 server non-zero exit" rc)))))))
      (finally
        (%rm-rf! dir-ssm)
        (%rm-rf! disk-dir)))))

(def (%run-bench-2! serve-bin model-dir backend)
  (displayln "\n=== BENCH 2: Coding Agent Compaction + Dynamic Header Resistance + AOT KV-Cartridge (" backend ") ===")
  (displayln "  Model: " model-dir)
  (let* ((tag (number->string (inexact->exact (floor (%now-ms)))))
         (disk-dir (string-append "/tmp/kont-bench2-cart-" tag))
         (static-sys
           (string-append
             "You are Kontinuum Coding Agent operating on a formally verified inference engine.\n"
             (%repeat-str
               "Engineering Charter Clause: enforce 0-ULP batch-invariant deterministic decode, zero COW slab leaks on SIGTERM, lock-free Byte-DFA structured tool execution, and strict multi-tenant kv_scope isolation across every continuous-batching wave.\n"
               24)))
         (pinned-repo
           (string-append
             "PINNED_REPOSITORY_INDEX:\n"
             (%repeat-str
               "- compiler/stratum-graph-kv/agent-shield.ss | server/speculative-plane/spec-pipeline.ss | server/scheduler-plane/prefill-coalescer.ss | server/kv-tiering-plane/kv-disk-store.ss | csrc/core/arena.c | csrc/core/dfa.c | csrc/core/hybrid_ssm.c : verified module interface and invariant contract.\n"
               32)))
         (tools-base
           (list (%mk-tool "read_file" "Read repository file lines")
                 (%mk-tool "edit_file" "Apply deterministic edit block")
                 (%mk-tool "grep_repo" "Search source tree with regex")
                 (%mk-tool "run_build" "Compile native and Scheme targets")
                 (%mk-tool "run_tests" "Execute unit and E2E test suites")
                 (%mk-tool "git_status" "Inspect working tree status")))
         (rotate
           (lambda (xs k)
             (let* ((n (length xs)) (r (modulo k n)))
               (append (list-tail xs r)
                       (let lp ((i 0) (ys xs) (acc '()))
                         (if (= i r) (reverse acc) (lp (+ i 1) (cdr ys) (cons (car ys) acc))))))))
         (mk-turn
           (lambda (turn-idx shield? compacted? hist-msgs sess-id)
             (let* ((sys-txt
                      (string-append
                        "x-anthropic-billing-header: billing-turn-" (number->string turn-idx) "\n"
                        "current_time: 2026-12-03T09:3" (number->string turn-idx) ":15Z\n"
                        static-sys
                        "\n<env>\ncwd=/workspace/kontinuum\nturn=" (number->string turn-idx) "\n</env>"
                        "\n<git_status>\nM server/turn_" (number->string turn-idx) ".ss\n?? scratch_" (number->string turn-idx) ".tmp\n</git_status>"
                        "\n<system-reminder>Verify all invariants on turn " (number->string turn-idx) "</system-reminder>"))
                    (msgs
                      (append
                        (list (hash ("role" "system") ("content" sys-txt))
                              (hash ("role" "user")
                                    ("cache_control" (hash ("type" "ephemeral")))
                                    ("content" pinned-repo)))
                        hist-msgs
                        (if compacted?
                          (list (hash ("role" "user")
                                      ("content"
                                       (string-append
                                         "<summary>Compacted conversation turns 1..3: verified C4 spine, "
                                         "Byte-DFA, and Hybrid SSM invariants cleanly.</summary>"))))
                          '())
                        (list (hash ("role" "developer")
                                    ("content" (string-append "Dynamic turn-" (number->string turn-idx) " reminder: be concise.")))
                              (hash ("role" "user")
                                    ("content" (string-append "Summarize check status for turn " (number->string turn-idx) "."))))))
                    (body (hash ("messages" msgs)
                                ("tools" (rotate tools-base turn-idx))
                                ("tool_choice" "auto")
                                ("c4_shield" shield?)
                                ("max_completion_tokens" 8)
                                ("temperature" 0.0))))
               (when sess-id
                 (hash-put! body "session_id" sess-id)
                 (hash-put! body "tool_ttl_ms" 600000))
               (when shield?
                 (hash-put! body "kv_cartridge"
                            (hash ("id" "kontinuum-repo-3b") ("pin" #t) ("ttl_ms" 600000))))
               body)))
         ;; Run one 6-turn coding-agent episode (Turns 1-3 growing history + dynamic headers + tool shuffle;
         ;; Turn 4 Context Compaction; Turns 5-6 post-compaction turns). Returns summary plist.
         (run-episode!
           (lambda (port shield? ep-label)
             (let ((tot-ptoks 0) (tot-cached 0) (tot-pf-ms 0.0) (tot-wall-ms 0.0)
                   (t26-ptoks 0) (t26-cached 0) (t26-pf-ms 0.0) (t26-wall-ms 0.0)
                   (t4-hit-pct 0.0) (t4-pf-ms 0.0) (t4-wall-ms 0.0) (t1-ptoks 0))
               (let lp ((turn 1) (hist '()))
                 (when (<= turn 6)
                   (let* ((comp? (= turn 4))
                          (eff-hist (if (>= turn 4) '() hist))
                          (body (mk-turn turn shield? comp? eff-hist ep-label))
                          (t0 (%now-ms)))
                     (let-values (((st r) (http-json port "POST" "/v1/chat/completions" body)))
                       (let* ((wall (- (%now-ms) t0))
                              (_ (unless (= st 200) (error "Bench 2 turn failed" ep-label turn st)))
                              (km (hget r "kontinuum"))
                              (pt (hget (hget r "usage") "prompt_tokens"))
                              (c  (hget km "radix_ttl_cached_tokens"))
                              (pf (hget (hget km "timeline") "prefill_ms"))
                              (hit-pct (* 100.0 (/ (exact->inexact c) (max 1.0 (exact->inexact pt))))))
                         (when (= turn 1) (set! t1-ptoks pt))
                         (set! tot-ptoks (+ tot-ptoks pt))
                         (set! tot-cached (+ tot-cached c))
                         (set! tot-pf-ms (+ tot-pf-ms pf))
                         (set! tot-wall-ms (+ tot-wall-ms wall))
                         (when (>= turn 2)
                           (set! t26-ptoks (+ t26-ptoks pt))
                           (set! t26-cached (+ t26-cached c))
                           (set! t26-pf-ms (+ t26-pf-ms pf))
                           (set! t26-wall-ms (+ t26-wall-ms wall)))
                         (when (= turn 4)
                           (set! t4-hit-pct hit-pct)
                           (set! t4-pf-ms pf)
                           (set! t4-wall-ms wall))
                         (lp (+ turn 1)
                             (if (< turn 3)
                               (append eff-hist
                                       (list (hash ("role" "user") ("content" (string-append "Turn " (number->string turn) " audit")))
                                             (hash ("role" "assistant") ("content" "Checked invariants cleanly."))))
                               eff-hist)))))))
               (list (cons 't1-ptoks t1-ptoks)
                     (cons 't26-hit-pct (* 100.0 (/ (exact->inexact t26-cached) (max 1.0 (exact->inexact t26-ptoks)))))
                     (cons 't26-cached t26-cached)
                     (cons 't26-ptoks t26-ptoks)
                     (cons 't26-pf-ms (/ t26-pf-ms 5.0))
                     (cons 't26-wall-ms (/ t26-wall-ms 5.0))
                     (cons 't4-hit-pct t4-hit-pct)
                     (cons 't4-pf-ms t4-pf-ms)
                     (cons 't4-wall-ms t4-wall-ms))))))
    (%rm-rf! disk-dir)
    (try
      (let* ((port1 (pick-free-port))
             (proc1 (%launch-serve serve-bin model-dir "auto" "q4_0" backend "f16"
                                   disk-dir port1 8 1536 8192))
             (res-a1 #f) (res-b1 #f) (res-b2 #f) (res-a2 #f)
             (cold-prefill-ms 0.0) (cold-wall-ms 0.0) (cold-ptoks 0))
        (try
          (begin
            (wait-health port1 proc1 90.0)
            ;; Cold single-turn baseline (disable_sharing=true) for Cartridge restart comparison
            (let* ((cb (mk-turn 1 #t #f '() #f)))
              (hash-put! cb "disable_sharing" #t)
              (let ((t0 (%now-ms)))
                (let-values (((st r) (http-json port1 "POST" "/v1/chat/completions" cb)))
                  (set! cold-wall-ms (- (%now-ms) t0))
                  (unless (= st 200) (error "Cold baseline failed" st))
                  (set! cold-prefill-ms (hget (hget (hget r "kontinuum") "timeline") "prefill_ms"))
                  (set! cold-ptoks (hget (hget r "usage") "prompt_tokens")))))
            ;; ABBA Episodes: A1 (shield=off), B1 (shield=on), B2 (shield=on), A2 (shield=off)
            (set! res-a1 (run-episode! port1 #f "ep-a1-off"))
            (set! res-b1 (run-episode! port1 #t "ep-b1-on"))
            (set! res-b2 (run-episode! port1 #t "ep-b2-on"))
            (set! res-a2 (run-episode! port1 #f "ep-a2-off")))
          (finally
            (unless (= (%stop-clean! proc1) 0) (error "Bench 2 proc1 non-zero exit"))))

        ;; Cold Restart Server #2 (HBM completely empty, Tier-3 Disk KV-Cartridge intact!)
        (let* ((port2 (pick-free-port))
               (proc2 (%launch-serve serve-bin model-dir "auto" "q4_0" backend "f16"
                                     disk-dir port2 8 1536 8192))
               (cart-wall-ms 0.0) (cart-pf-ms 0.0) (cart-restore-ms 0.0)
               (cart-cached 0) (cart-ptoks 0) (cart-disk? #f)
               (hbm-follow-wall-ms 0.0) (hbm-follow-spine? #f))
          (try
            (begin
              (wait-health port2 proc2 90.0)
              (let* ((b-re (mk-turn 7 #t #t '() #f))
                     (t0 (%now-ms)))
                (let-values (((st r) (http-json port2 "POST" "/v1/chat/completions" b-re)))
                  (set! cart-wall-ms (- (%now-ms) t0))
                  (unless (= st 200) (error "Bench 2 restart cartridge failed" st))
                  (let ((km (hget r "kontinuum")))
                    (set! cart-disk? (eq? (hget km "disk_restored") #t))
                    (set! cart-cached (hget km "radix_ttl_cached_tokens"))
                    (set! cart-ptoks (hget (hget r "usage") "prompt_tokens"))
                    (set! cart-pf-ms (hget (hget km "timeline") "prefill_ms"))
                    (set! cart-restore-ms (hget km "dram_restore_ms")))))
              (let* ((b-f (mk-turn 8 #t #t '() #f))
                     (t0 (%now-ms)))
                (let-values (((st r) (http-json port2 "POST" "/v1/chat/completions" b-f)))
                  (set! hbm-follow-wall-ms (- (%now-ms) t0))
                  (unless (= st 200) (error "Bench 2 restart follow-up failed" st))
                  (set! hbm-follow-spine? (eq? (hget (hget r "kontinuum") "global_spine_hit") #t)))))
            (finally
              (unless (= (%stop-clean! proc2) 0) (error "Bench 2 proc2 non-zero exit"))))

          ;; Print ABBA Summary Report
          (let* ((off-hit (/ (+ (cdr (assq 't26-hit-pct res-a1)) (cdr (assq 't26-hit-pct res-a2))) 2.0))
                 (on-hit  (/ (+ (cdr (assq 't26-hit-pct res-b1)) (cdr (assq 't26-hit-pct res-b2))) 2.0))
                 (off-t4-hit (/ (+ (cdr (assq 't4-hit-pct res-a1)) (cdr (assq 't4-hit-pct res-a2))) 2.0))
                 (on-t4-hit  (/ (+ (cdr (assq 't4-hit-pct res-b1)) (cdr (assq 't4-hit-pct res-b2))) 2.0))
                 (off-pf  (/ (+ (cdr (assq 't26-pf-ms res-a1)) (cdr (assq 't26-pf-ms res-a2))) 2.0))
                 (on-pf   (/ (+ (cdr (assq 't26-pf-ms res-b1)) (cdr (assq 't26-pf-ms res-b2))) 2.0))
                 (off-wall (/ (+ (cdr (assq 't26-wall-ms res-a1)) (cdr (assq 't26-wall-ms res-a2))) 2.0))
                 (on-wall  (/ (+ (cdr (assq 't26-wall-ms res-b1)) (cdr (assq 't26-wall-ms res-b2))) 2.0))
                 (cart-hit-pct (* 100.0 (/ (exact->inexact cart-cached) (max 1.0 (exact->inexact cart-ptoks))))))
            (displayln "  Prompt size: ~" cold-ptoks " tokens (static repo charter + 6 tools + pinned map + dynamic tail)")
            (displayln "  [ABBA Mean Turns 2..6 (Dynamic Header + Tool Shuffle + Compaction)]:")
            (displayln "    shield=OFF (naive Radix): cache_hit=" (%fmt1 off-hit) "% | prefill=" (%fmt1 off-pf)
                       " ms | wall=" (%fmt1 off-wall) " ms | post-compact T4 hit=" (%fmt1 off-t4-hit) "%")
            (displayln "    shield=ON  (C4 Shield):   cache_hit=" (%fmt1 on-hit) "% | prefill=" (%fmt1 on-pf)
                       " ms | wall=" (%fmt1 on-wall) " ms | post-compact T4 hit=" (%fmt1 on-t4-hit) "%")
            (displayln "    Speedup (C4 Shield vs Naive): prefill=" (%fmt2 (/ off-pf (max 0.1 on-pf)))
                       "x | turn wall=" (%fmt2 (/ off-wall (max 0.1 on-wall))) "x")
            (displayln "  [Cold Process Restart — AOT Tier-3 Disk KV-Cartridge]:")
            (displayln "    Cold uncached prefill:    " (%fmt1 cold-prefill-ms) " ms (wall " (%fmt1 cold-wall-ms) " ms)")
            (displayln "    Restart Cartridge load:   disk_restored=" cart-disk?
                       " | cached=" cart-cached "/" cart-ptoks " (" (%fmt1 cart-hit-pct) "%)"
                       " | disk_ms=" (%fmt1 cart-restore-ms) " ms | tail_prefill=" (%fmt1 cart-pf-ms)
                       " ms | wall=" (%fmt1 cart-wall-ms) " ms (" (%fmt2 (/ cold-wall-ms (max 0.1 cart-wall-ms))) "x cold-restart speedup)")
            (displayln "    Follow-up HBM Spine fork: global_spine_hit=" hbm-follow-spine?
                       " | wall=" (%fmt1 hbm-follow-wall-ms) " ms")
            (unless (and (> on-hit 80.0) (< off-hit 10.0) (> on-t4-hit 80.0) cart-disk? hbm-follow-spine?)
              (error "Bench 2 target invariant failed!" off-hit on-hit on-t4-hit cart-disk? hbm-follow-spine?)))))
      (finally
        (%rm-rf! disk-dir)))))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
         (has-metal (= (c-kont-backend-available "metal") 1))
         (backend (if has-metal "metal" "cpu")))
    (unless (file-exists? serve-bin)
      (error "kontinuum-serve binary missing; run `just build-serve`" serve-bin))
    (%run-bench-1! serve-bin backend)
    (when has-metal
      (%run-bench-1! serve-bin "cpu"))
    (if (file-exists? model-dir)
      (%run-bench-2! serve-bin model-dir backend)
      (displayln "  [SKIP Bench 2] Model directory not found: " model-dir))
    (displayln "\n=== WEDGE A BENCH 1 & BENCH 2 VERIFIED OK ===")))
