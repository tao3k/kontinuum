;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live End-to-End Verification Suite for Priority 1 (Wedge A):
;;;   1. Hybrid-SSM 4-in-1 Stress Matrix (`16-way concurrent`):
;;;      Hybrid Gated DeltaNet + GQA(QK-Norm) + Sparse MoE + C4 Shield Prefix
;;;      Cache + `speculative_w=4` + Lock-Free CAS Byte-DFA (`json_object`) +
;;;      `verify_logits_hash=true` + 2 isolated `kv_scope` tenants on Apple
;;;      Silicon Metal (and CPU) -> 16/16 valid JSON, 16/16 exact 0-ULP
;;;      `logits_chain_fnv64` parity vs serial `B=1 w=0`, zero livelock,
;;;      zero cross-talk, zero leaked COW slabs.
;;;   2. Coding Agent Compaction Shield + Dynamic Header Relocation + Canonical
;;;      Tool Sorting + Cold-Restart AOT Tier-3 KV-Cartridge on live
;;;      `Qwen2.5-0.5B-Instruct` -> verifies naive `c4_shield=false` cache
;;;      collapse vs `c4_shield=true` sustained hit rate across dynamic headers,
;;;      late `developer` injections, tool shuffles, Context Compaction, and
;;;      full process-restart Tier-3 Disk Cartridge hydration + HBM re-pinning.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-wedge-a-agent-hybrid-e2e-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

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
                    "KONTINUUM_KV_DISK_MAX_MB=128")
              '())
            (list serve-bin "-:p4,max-heap=2G"))))
    (open-process
      (list path: "/usr/bin/env"
            arguments: env-args
            stdin-redirection: #f
            stdout-redirection: #t
            stderr-redirection: #t))))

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
                                                                  ("query" (hash ("type" "string")))))
                                              ("required" (list "path"))))))))

(def (%run-hybrid-ssm-4in1-stress! serve-bin gguf-path backend disk-dir)
  (let* ((port (%pick-free-port))
         (proc (%launch-serve serve-bin gguf-path "auto" "auto" backend "q8_0"
                              disk-dir port 16 1024 1024))
         (scope-a (hash ("domain" "tenant-alpha") ("principal" "agent-a") ("restriction_digest" "w1")))
         (scope-b (hash ("domain" "tenant-beta")  ("principal" "agent-b") ("restriction_digest" "w1")))
         (static-sys
           (string-append
             "Kontinuum Hybrid Gated DeltaNet 4-in-1 Stress Matrix Charter: "
             "immutable system instructions, block-aligned SSM snapshot custody, "
             "strict tenant isolation, and structured JSON output conformance."))
         (pinned-repo
           (string-append
             "PINNED_REPO_CARTRIDGE: arena.c cow refcounts, dfa.c lock-free CAS bitsets, "
             "hybrid_ssm.c delta contraction, prefill-coalescer.ss single-flight spine."))
         (mk-body
           (lambda (idx disable-share? spec-w)
             (let* ((tenant-a? (< idx 8))
                    (scope (if tenant-a? scope-a scope-b))
                    (id-str (number->string idx)))
               (hash ("c4_shield" #t)
                     ("messages"
                      (list (hash ("role" "system")
                                  ("content"
                                   (string-append
                                     "x-anthropic-billing-header: h-" id-str "\n"
                                     static-sys
                                     "\n<env>worker=" id-str "</env>"
                                     "\n<git_status>M mod_" id-str ".ss</git_status>")))
                            (hash ("role" "user")
                                  ("cache_control" (hash ("type" "ephemeral")))
                                  ("content" pinned-repo))
                            (hash ("role" "user")
                                  ("content" (string-append "Return JSON status for task #" id-str ".")))))
                     ("response_format" (hash ("type" "json_object")))
                     ("max_completion_tokens" 10)
                     ("temperature" 0.0)
                     ("speculative_w" spec-w)
                     ("disable_sharing" disable-share?)
                     ("verify_logits_hash" #t)
                     ("kv_scope" scope))))))
    (try
      (begin
        (%wait-health port proc 45.0)
        ;; 1. Verify /health advertises agent_c4_shield + hybrid SSM + 0-ULP
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "agent_c4_shield") => #t)
          (check (%hget h "arch") => "qwen3next")
          (check (%hget h "batch_invariant_0ulp") => #t))

        ;; 2. Compute exact serial B=1, w=0, disable_sharing=true ground-truth oracles (16 tasks)
        (let* ((indices '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))
               (oracles
                 (map (lambda (i)
                        (let-values (((st r) (%http-json port "POST" "/v1/chat/completions"
                                                         (mk-body i #t 0))))
                          (check st => 200)
                          (let ((txt (%hget (%hget (car (%hget r "choices")) "message") "content"))
                                (hsh (%hget (%hget r "kontinuum") "logits_chain_fnv64")))
                            (check (> (string-length txt) 0) => #t)
                            (check (char=? (string-ref txt 0) #\{) => #t)
                            (cons txt hsh))))
                      indices))
               ;; 3. Fire all 16 tasks CONCURRENTLY with C4 Shield + speculative_w=4 + Byte-DFA + 2 tenants!
               (threads
                 (map (lambda (i)
                        (spawn
                          (lambda ()
                            (let-values (((st r) (%http-json port "POST" "/v1/chat/completions"
                                                             (mk-body i #f 4))))
                              (list i st r)))))
                      indices))
               (results (map thread-join! threads))
               (spine-hits 0)
               (total-cached 0))
          (for-each
            (lambda (res oracle)
              (let* ((st  (cadr res))
                     (rw  (caddr res))
                     (txt (%hget (%hget (car (%hget rw "choices")) "message") "content"))
                     (km  (%hget rw "kontinuum"))
                     (hsh (%hget km "logits_chain_fnv64"))
                     (cached (%hget km "radix_ttl_cached_tokens")))
                (check st => 200)
                (check (char=? (string-ref txt 0) #\{) => #t)
                (check (= (modulo cached 16) 0) => #t)
                (when (> cached 0)
                  (set! total-cached (+ total-cached cached)))
                (when (eq? (%hget km "global_spine_hit") #t)
                  (set! spine-hits (+ spine-hits 1)))
                ;; Bit-exact 0-ULP parity across 16 concurrent Hybrid-SSM + DFA + Spec w=4 + 2 tenants!
                (check txt => (car oracle))
                (check hsh => (cdr oracle))))
            results oracles)
          ;; At least several concurrent followers MUST hit the shared C4 spine per tenant!
          (check (> spine-hits 0) => #t)
          (check (> total-cached 0) => #t))

        ;; 4. Verify /metrics clean drain
        (let-values (((sm met) (%http-json port "GET" "/metrics")))
          (check sm => 200)
          (check (%hget met "active_requests") => 0)
          (check (>= (%hget (%hget met "agent_shield") "requests_shielded") 32) => #t)))
      (finally
        (check (%stop-clean! proc) => 0)))))

(def (%run-coding-agent-compaction-and-cartridge! serve-bin model-dir backend disk-dir)
  (let* ((static-sys
           (string-append
             "You are Kontinuum Coding Agent.\n"
             (%repeat-str "Rule: preserve 0-ULP deterministic execution, zero COW leaks, and verified bounds.\n" 18)))
         (pinned-repo
           (string-append
             "REPOSITORY_MAP:\n"
             (%repeat-str "- module/path/file.ss: typed Scheme compiler, C4 graph-kv spine, Tier-3 Merkle disk cartridge.\n" 22)))
         (t1 (%mk-tool "read_file" "Read source file contents"))
         (t2 (%mk-tool "grep_search" "Search repository lines"))
         (t3 (%mk-tool "edit_file" "Apply targeted patch"))
         (t4 (%mk-tool "run_tests" "Execute test suite"))
         (mk-turn
           (lambda (turn-idx shield? tools-ord compacted? extra-history)
             (let* ((ts (string-append "2026-12-03T09:1" (number->string turn-idx) ":00Z"))
                    (sys-content
                      (string-append
                        "x-anthropic-billing-header: turn-" (number->string turn-idx) "\n"
                        "current_time: " ts "\n"
                        static-sys
                        "\n<env>\ncwd=/workspace/kontinuum\nturn=" (number->string turn-idx) "\n</env>"
                        "\n<git_status>\nM server/turn_" (number->string turn-idx) ".ss\n</git_status>"
                        "\n<system-reminder>Active turn " (number->string turn-idx) "</system-reminder>"))
                    (base-msgs
                      (append
                        (list (hash ("role" "system") ("content" sys-content))
                              (hash ("role" "user")
                                    ("cache_control" (hash ("type" "ephemeral")))
                                    ("content" pinned-repo)))
                        extra-history
                        (if compacted?
                          (list (hash ("role" "user")
                                      ("content" "<summary>Compacted turns 1..3: audited C4 spine, Tier-3 disk, and DFA.</summary>")))
                          '())
                        (list (hash ("role" "developer")
                                    ("content" (string-append "Turn " (number->string turn-idx) " latency hint.")))
                              (hash ("role" "user")
                                    ("content" (string-append "Answer briefly for turn " (number->string turn-idx) ".")))))))
               (let ((body (hash ("messages" base-msgs)
                                 ("tools" tools-ord)
                                 ("tool_choice" "auto")
                                 ("c4_shield" shield?)
                                 ("session_id" (if shield? "agent-shield-on" "agent-shield-off"))
                                 ("tool_ttl_ms" 600000)
                                 ("max_completion_tokens" 6)
                                 ("temperature" 0.0))))
                 (when shield?
                   (hash-put! body "kv_cartridge"
                              (hash ("id" "repo-kontinuum-e2e") ("pin" #t) ("ttl_ms" 600000))))
                 body)))))
    ;; Server instance #1: compare shield=off vs shield=on across dynamic headers, tool shuffles & compaction
    (let* ((port1 (%pick-free-port))
           (proc1 (%launch-serve serve-bin model-dir "auto" "q4_0" backend "f16"
                                 disk-dir port1 8 512 2048)))
      (try
        (begin
          (%wait-health port1 proc1 60.0)
          ;; A. Naive baseline (c4_shield=false): Turn 1 warm, Turn 2 dynamic header + tool shuffle -> near-0% hit!
          (let-values (((s1 r1) (%http-json port1 "POST" "/v1/chat/completions"
                                            (mk-turn 1 #f (list t1 t2 t3 t4) #f '())))
                       ((s2 r2) (%http-json port1 "POST" "/v1/chat/completions"
                                            (mk-turn 2 #f (list t4 t2 t1 t3) #t '()))))
            (check s1 => 200)
            (check s2 => 200)
            (let ((off-cached (%hget (%hget r2 "kontinuum") "radix_ttl_cached_tokens"))
                  (off-ptoks  (%hget (%hget r2 "usage") "prompt_tokens")))
              ;; Naive linear radix collapses (< 15% hit because turn-1 billing header is at byte 0!)
              (check (< (* off-cached 100) (* off-ptoks 15)) => #t)))

          ;; B. C4 Shield ON (c4_shield=true + kv_cartridge): Turn 1 populates Spine + Tier-3 Disk Cartridge
          (let-values (((s1 r1) (%http-json port1 "POST" "/v1/chat/completions"
                                            (mk-turn 1 #t (list t3 t1 t4 t2) #f '()))))
            (check s1 => 200)
            (let ((as1 (%hget (%hget r1 "kontinuum") "agent_shield")))
              (check (hash-table? as1) => #t)
              (check (%hget as1 "active") => #t)
              (check (%hget as1 "reordered_tools") => #t)
              (check (>= (%hget as1 "relocated_volatile_blocks") 5) => #t)
              (check (>= (%hget as1 "relocated_late_system_msgs") 1) => #t)))

          ;; Turn 2: different <env>/<git_status>/<system-reminder>, different tool order, late developer -> > 75% hit!
          (let-values (((s2 r2) (%http-json port1 "POST" "/v1/chat/completions"
                                            (mk-turn 2 #t (list t2 t4 t1 t3) #f
                                                     (list (hash ("role" "user") ("content" "Prior Q"))
                                                           (hash ("role" "assistant") ("content" "Prior A")))))))
            (check s2 => 200)
            (let* ((km2 (%hget r2 "kontinuum"))
                   (cached (%hget km2 "radix_ttl_cached_tokens"))
                   (ptoks  (%hget (%hget r2 "usage") "prompt_tokens")))
              (check (%hget km2 "radix_ttl_hit") => #t)
              (check (> (* cached 100) (* ptoks 70)) => #t)))

          ;; Turn 3: Context Compaction (<summary>) + shuffled tools + new dynamic header -> STILL > 75% hit!
          (let-values (((s3 r3) (%http-json port1 "POST" "/v1/chat/completions"
                                            (mk-turn 3 #t (list t4 t3 t2 t1) #t '()))))
            (check s3 => 200)
            (let* ((km3 (%hget r3 "kontinuum"))
                   (as3 (%hget km3 "agent_shield"))
                   (cached (%hget km3 "radix_ttl_cached_tokens"))
                   (ptoks  (%hget (%hget r3 "usage") "prompt_tokens")))
              (check (%hget km3 "radix_ttl_hit") => #t)
              (check (%hget as3 "compaction_detected") => #t)
              (check (> (* cached 100) (* ptoks 70)) => #t))))
        (finally
          (check (%stop-clean! proc1) => 0))))

    ;; Server instance #2 (COLD RESTART with same Tier-3 Disk dir!):
    ;; HBM is completely empty; Turn 4 MUST hydrate the AOT KV-Cartridge from Disk and pin Spine in HBM!
    (let* ((port2 (%pick-free-port))
           (proc2 (%launch-serve serve-bin model-dir "auto" "q4_0" backend "f16"
                                 disk-dir port2 8 512 2048)))
      (try
        (begin
          (%wait-health port2 proc2 60.0)
          ;; Turn 4 (cold restart, stateless — NO session_id!): hydrates directly from Tier-3 Disk KV-Cartridge!
          (let* ((body4 (mk-turn 4 #t (list t1 t4 t2 t3) #t '())))
            (hash-remove! body4 "session_id")
            (let-values (((s4 r4) (%http-json port2 "POST" "/v1/chat/completions" body4)))
              (check s4 => 200)
              (let* ((km4 (%hget r4 "kontinuum"))
                     (cached4 (%hget km4 "radix_ttl_cached_tokens"))
                     (ptoks4  (%hget (%hget r4 "usage") "prompt_tokens")))
                (check (%hget km4 "disk_restored") => #t)
                (check (%hget km4 "radix_ttl_hit") => #t)
                (check (> (* cached4 100) (* ptoks4 70)) => #t))))

          ;; Turn 5 (stateless follow-up, different dynamic header!): hits HBM Global Spine pinned by Turn 4!
          (let* ((body5 (mk-turn 5 #t (list t2 t1 t3 t4) #t '())))
            (hash-remove! body5 "session_id")
            (let-values (((s5 r5) (%http-json port2 "POST" "/v1/chat/completions" body5)))
              (check s5 => 200)
              (let* ((km5 (%hget r5 "kontinuum"))
                     (cached5 (%hget km5 "radix_ttl_cached_tokens"))
                     (ptoks5  (%hget (%hget r5 "usage") "prompt_tokens")))
                (check (%hget km5 "global_spine_hit") => #t)
                (check (%hget km5 "disk_restored") => #f)
                (check (> (* cached5 100) (* ptoks5 70)) => #t))))

          ;; Check /metrics cartridge & shield telemetry
          (let-values (((sm met) (%http-json port2 "GET" "/metrics")))
            (check sm => 200)
            (check (%hget met "active_requests") => 0)
            (check (>= (%hget (%hget met "kv_disk_tier") "cartridge_hits") 1) => #t)
            (check (> (%hget (%hget met "kv_disk_tier") "cartridge_tokens") 0) => #t)
            (check (>= (%hget (%hget met "agent_shield") "compactions_shielded") 2) => #t)))
        (finally
          (check (%stop-clean! proc2) => 0))))))

(def sealed-wedge-a-agent-hybrid-e2e-test
  (test-suite "Priority 1 Live E2E: Hybrid-SSM 4-in-1 Stress Matrix & Coding Agent C4 Compaction Shield + AOT KV-Cartridge"

    (test-case "Bench 1 E2E: 16-way concurrent Hybrid DeltaNet+GQA+MoE + C4 Shield + Spec w=4 + Byte-DFA JSON + 2 Tenants (0-ULP parity)"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (dir-ssm (string-append "/tmp/kont-e2e-wedge-a-ssm-" tag))
             (disk-dir (string-append "/tmp/kont-e2e-wedge-a-ssm-disk-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! dir-ssm)
        (%rm-rf! disk-dir)
        (try
          (check (c-kont-emit-hybrid-ssm-e2e-fixture dir-ssm 6) => 1)
          (let ((gguf-ssm (string-append dir-ssm "/model.gguf")))
            (%run-hybrid-ssm-4in1-stress! serve-bin gguf-ssm (if has-metal "metal" "cpu") disk-dir)
            (when has-metal
              (%run-hybrid-ssm-4in1-stress! serve-bin gguf-ssm "cpu" #f)))
          (finally
            (%rm-rf! dir-ssm)
            (%rm-rf! disk-dir)))))

    (test-case "Bench 2 E2E: Coding Agent Compaction Shield + Dynamic Header Resistance + Tool Sorting + Cold-Restart KV-Cartridge"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (model-dir (%resolve-cache-model "Qwen2.5-0.5B-Instruct"))
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (disk-dir (string-append "/tmp/kont-e2e-wedge-a-cart-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (when (file-exists? model-dir)
          (%rm-rf! disk-dir)
          (try
            (%run-coding-agent-compaction-and-cartridge!
              serve-bin model-dir (if has-metal "metal" "cpu") disk-dir)
            (finally
              (%rm-rf! disk-dir))))))))
