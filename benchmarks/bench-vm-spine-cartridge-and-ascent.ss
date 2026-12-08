;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Metal Pure-Engine Convergence Benchmark:
;;;   1. Continuation VM + G=16 0-ULP RLVR/GRPO Warm HBM Global Spine Reuse &
;;;      Cold-Restart Tier-3 SHA-256 Disk KV-Cartridge Hydration on live
;;;      `Qwen2.5-3B-Instruct` (`Q4_0`, `audit` 0-ULP, ABBA):
;;;        - Cold G=16 (`spine_hit=#f`) vs Warm HBM Spine G=16 (`spine_hit=#t`)
;;;        - Full Process Restart (`SIGTERM rc=0`) -> Tier-3 Disk Cartridge
;;;          Hydrated G=16 (`disk_restored=#t`) -> Immediate HBM Spine Follow-Up
;;;        - Proves exact 16/16 0-ULP (`max |lp_warm - lp_cold| == 0.0`,
;;;          `max |lp_disk - lp_cold| == 0.0`, identical `token_ids` & FNV-64)
;;;   2. Multi-Turn `G=16, T=2` Coalesced Lockstep GPU Feedback Delta Prefill
;;;      under Warm Spine (`coalesced_feedback_waves`, `reprefilled=0`).
;;;   3. Live Embedded `:gerbil-ascent` Datalog `context_graph` Multi-Session
;;;      Spine Discovery & Stratified-Negation PIC Admission.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./lib/eval-http.ss")

(export main)

(def (%fmt1 x) (number->string (r1 x)))
(def (%fmt2 x) (number->string (r2 x)))

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p) (close-port p))))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 15.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%launch-serve serve-bin model-path backend port disk-dir)
  (open-process
    (list path: "/usr/bin/env"
          arguments:
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" model-path)
                  "KONTINUUM_FORMAT=auto"
                  "KONTINUUM_DTYPE=q4_0"
                  (string-append "KONTINUUM_BACKEND=" backend)
                  "KONTINUUM_LINEAR_MODE=audit"
                  "KONTINUUM_MAX_BATCH=16"
                  "KONTINUUM_ARENA_BLOCKS=2048"
                  "KONTINUUM_MAX_SEQ_LEN=2048"
                  (string-append "KONTINUUM_KV_DISK_DIR=" disk-dir)
                  "KONTINUUM_KV_DISK_MAX_MB=1024"
                  serve-bin "-:p4,max-heap=2G")
          stdin-redirection: #f
          stdout-redirection: #t
          stderr-redirection: #t)))

(def (%max-abs-lp-diff xs ys)
  (let lp ((a xs) (b ys) (mx 0.0))
    (if (or (null? a) (null? b))
      mx
      (let ((d (abs (- (exact->inexact (car a)) (exact->inexact (car b))))))
        (lp (cdr a) (cdr b) (if (> d mx) d mx))))))

(def (%verify-16-parity label ref-trajs cand-trajs)
  (let ((exact-toks 0)
        (exact-fnv 0)
        (max-lp 0.0))
    (let lp ((i 0))
      (when (< i (length ref-trajs))
        (let* ((a (list-ref ref-trajs i))
               (b (list-ref cand-trajs i))
               (d (%max-abs-lp-diff (hash-ref a "token_logprobs") (hash-ref b "token_logprobs"))))
          (when (equal? (hash-ref a "token_ids") (hash-ref b "token_ids"))
            (set! exact-toks (+ exact-toks 1)))
          (when (equal? (hash-ref a "logits_chain_fnv64") (hash-ref b "logits_chain_fnv64"))
            (set! exact-fnv (+ exact-fnv 1)))
          (when (> d max-lp) (set! max-lp d)))
        (lp (+ i 1))))
    (displayln "  [0-ULP Parity " label "] token_ids=" exact-toks "/" (length ref-trajs)
               " | logits_fnv64=" exact-fnv "/" (length ref-trajs)
               " | max|lp_diff|=" max-lp)
    (unless (and (= exact-toks (length ref-trajs))
                 (= exact-fnv (length ref-trajs))
                 (= max-lp 0.0))
      (error "0-ULP Spine/Cartridge parity failed" label exact-toks exact-fnv max-lp))))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
         (backend   (or (getenv "KONTINUUM_BACKEND" #f)
                        (if (= (c-kont-backend-available "metal") 1) "metal" "cpu")))
         (disk-dir  "/tmp/kont-bench-vm-spine-cartridge-3b")
         (sys-spine (string-append
                      "You are an autonomous RLVR mathematical verification engine.\n"
                      (str-repeat
                        "Invariant: deterministic FP32 batch-invariant logits with 0-ULP SplitMix64 sampling and C4 Global Spine COW sharing guarantee zero KL drift across grouped rollouts. "
                        42)))
         (pinned-spec "PINNED_LEDGER_CONTEXT: Starting balance 140 units; 3 deposits of 75 units; settlement reserve deduction 45 units.")
         (mk-rlvr
          (lambda (q-str seed turns mt)
            (hash ("c4_shield" #t)
                  ("messages"
                   (list (hash ("role" "system") ("content" sys-spine))
                         (hash ("role" "user") ("cache_control" (hash ("type" "ephemeral"))) ("content" pinned-spec))
                         (hash ("role" "user") ("content" q-str))))
                  ("temperature" 0.7)
                  ("rlvr_rollout"
                   (hash ("group_size" 16)
                         ("base_seed" seed)
                         ("turns" turns)
                         ("max_tokens" mt)
                         ("return_token_ids" #t)
                         ("return_logprobs" #t)
                         ("verify_0ulp" #t)
                         ("verifier" (hash ("kind" "contains_all") ("contains_all" '("320"))))))))))
    (%rm-rf! disk-dir)
    (displayln "=== Kontinuum Pure-Engine Benchmark: VM Global Spine + Tier-3 Cartridge + Coalesced Feedback + Live Ascent ===")
    (displayln "  Model=" model-dir " | Backend=" backend " | Mode=audit (0-ULP) | Host=" (host-uptime))
    (unwind-protect
      (let ((cold-ms 0.0)
            (warm-ms 0.0)
            (cold-trajs #f))
        ;; Instance #1: Cold G=16 -> Warm HBM Spine G=16 -> Coalesced Multi-Turn G=16 T=2 -> Live Ascent Datalog
        (let* ((p1 (pick-free-port))
               (proc1 (%launch-serve serve-bin model-dir backend p1 disk-dir)))
          (unwind-protect
            (begin
              (wait-health p1 proc1 120)
              ;; Warmup Metal PSOs
              (http-json p1 "POST" "/v1/completions" (hash ("prompt" "warmup") ("max_tokens" 2)))
              ;; 1. Cold G=16 (populates HBM Global Spine + Tier-3 SHA-256 Disk Cartridge)
              (let ((t0 (now-ms)))
                (let-values (((st j) (http-json p1 "POST" "/v1/chat/completions"
                                                (mk-rlvr "Output Answer: <int> then brief arithmetic." 20260401 1 24))))
                  (unless (= st 200) (error "Cold G=16 failed" st j))
                  (set! cold-ms (- (now-ms) t0))
                  (let ((vm (hpath j "kontinuum" "continuation_vm")))
                    (set! cold-trajs (hget vm "trajectories"))
                    (displayln "  [Cold G=16 T=1] wall=" (%fmt1 cold-ms) "ms | prompt=" (hget vm "prompt_tokens")
                               " | cached=" (hget vm "cached_prompt_tokens")
                               " | prefilled=" (hget vm "prefilled_prompt_tokens")
                               " | spine_hit=" (hget vm "spine_hit")
                               " | pinned_slabs=" (hget vm "spine_pinned_slabs")
                               " | rollouts/s=" (%fmt2 (/ 16.0 (/ cold-ms 1000.0)))
                               " | slabs_delta=" (hget vm "live_cow_slabs_delta")))))
              ;; 2. Warm HBM Global Spine G=16 (same Spine, exact 0-ULP comparison)
              (let ((t0 (now-ms)))
                (let-values (((st j) (http-json p1 "POST" "/v1/chat/completions"
                                                (mk-rlvr "Output Answer: <int> then brief arithmetic." 20260401 1 24))))
                  (unless (= st 200) (error "Warm G=16 failed" st j))
                  (set! warm-ms (- (now-ms) t0))
                  (let ((vm (hpath j "kontinuum" "continuation_vm")))
                    (displayln "  [Warm G=16 T=1] wall=" (%fmt1 warm-ms) "ms | prompt=" (hget vm "prompt_tokens")
                               " | cached=" (hget vm "cached_prompt_tokens")
                               " | prefilled=" (hget vm "prefilled_prompt_tokens")
                               " | spine_hit=" (hget vm "spine_hit")
                               " | rollouts/s=" (%fmt2 (/ 16.0 (/ warm-ms 1000.0)))
                               " | speedup_vs_cold=" (%fmt2 (/ cold-ms (max 0.01 warm-ms))) "x"
                               " | slabs_delta=" (hget vm "live_cow_slabs_delta"))
                    (unless (and (eq? (hget vm "spine_hit") #t) (= (hget vm "live_cow_slabs_delta") 0))
                      (error "Warm Spine hit assertion failed" vm))
                    (%verify-16-parity "Warm-HBM vs Cold" cold-trajs (hget vm "trajectories")))))
              ;; 3. Warm Multi-Turn G=16 T=2 with Coalesced Lockstep GPU Feedback Waves!
              (let ((t0 (now-ms)))
                (let-values (((st j) (http-json p1 "POST" "/v1/chat/completions"
                                                (mk-rlvr "Compute balance and check reserve." 20260501 2 16))))
                  (unless (= st 200) (error "Warm MT G=16 failed" st j))
                  (let* ((mt-ms (- (now-ms) t0))
                         (vm (hpath j "kontinuum" "continuation_vm")))
                    (displayln "  [Warm G=16 T=2] wall=" (%fmt1 mt-ms) "ms | spine_hit=" (hget vm "spine_hit")
                               " | cached=" (hget vm "cached_prompt_tokens")
                               " | prefilled=" (hget vm "prefilled_prompt_tokens")
                               " | coalesced_fb_waves=" (hget vm "coalesced_feedback_waves")
                               " | comp_toks=" (hget vm "completion_tokens")
                               " | slabs_delta=" (hget vm "live_cow_slabs_delta")))))
              ;; 4. Live Embedded `:gerbil-ascent` Datalog C4 Graph-KV Multi-Session Spine Discovery
              (let ((t0 (now-ms)))
                (let*-values (((s1 j1)
                               (http-json p1 "POST" "/v1/completions"
                                 (hash ("context_graph"
                                        (hash ("session_id" "bench-asc-1") ("root_id" "r1")
                                              ("nodes" (list (hash ("id" "sp") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" sys-spine))
                                                             (hash ("id" "pic") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp")) ("payload" "indep-note"))
                                                             (hash ("id" "r1") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("pic")) ("payload" "ok"))))))
                                       ("max_tokens" 2) ("temperature" 0.0))))
                              ((s2 j2)
                               (http-json p1 "POST" "/v1/completions"
                                 (hash ("context_graph"
                                        (hash ("session_id" "bench-asc-2") ("root_id" "r2")
                                              ("nodes" (list (hash ("id" "sp") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" sys-spine))
                                                             (hash ("id" "r2") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp")) ("payload" "ok2"))))))
                                       ("max_tokens" 2) ("temperature" 0.0)))))
                  (unless (and (= s1 200) (= s2 200)) (error "Live Ascent C4 failed" s1 s2))
                  (let* ((ad1 (hpath j1 "kontinuum" "c4_graph_kv" "ascent_datalog"))
                         (ad2 (hpath j2 "kontinuum" "c4_graph_kv" "ascent_datalog"))
                         (peers2 (hget ad2 "shared_spine_peers" '()))
                         (pic1 (hget ad1 "pic_eligible_count" 0))
                         (m (get-metrics p1)))
                    (displayln "  [Live Ascent  ] engine=" (hget ad2 "engine")
                               " | edb_facts=" (hget ad2 "edb_facts")
                               " | pic_admitted=" pic1
                               " | shared_spine_peers=" (json->string peers2)
                               " | 2req_wall=" (%fmt1 (- (now-ms) t0)) "ms")
                    (displayln "  [/metrics #1  ] ascent_evals=" (hpath m "c4_graph_kv" "ascent_datalog_evals")
                               " | ascent_spine_hits=" (hpath m "c4_graph_kv" "ascent_shared_spine_hits")
                               " | vm_spine_hits=" (hpath m "continuation_vm" "prefill" "spine_hits")
                               " | vm_coal_fb_waves=" (hpath m "continuation_vm" "prefill" "coalesced_feedback_waves"))
                    (unless (and (equal? (hget ad2 "engine") "gerbil-ascent-semi-naive")
                                 (>= pic1 1)
                                 (member "bench-asc-1" peers2)
                                 (>= (or (hpath m "c4_graph_kv" "ascent_datalog_evals") 0) 2)
                                 (>= (or (hpath m "c4_graph_kv" "ascent_shared_spine_hits") 0) 1))
                      (error "Live Ascent C4 assertion failed" ad1 ad2))))))
            (let ((rc (%stop-clean! proc1)))
              (displayln "  [Instance #1 stopped rc=" rc "]"))))

        ;; Instance #2 (Cold Process Restart!): Tier-3 SHA-256 Disk Cartridge Hydration inside VM + Immediate HBM Re-Pin!
        (let* ((p2 (pick-free-port))
               (proc2 (%launch-serve serve-bin model-dir backend p2 disk-dir)))
          (unwind-protect
            (begin
              (wait-health p2 proc2 120)
              (http-json p2 "POST" "/v1/completions" (hash ("prompt" "warmup") ("max_tokens" 2)))
              (let ((t0 (now-ms)))
                (let-values (((st j) (http-json p2 "POST" "/v1/chat/completions"
                                                (mk-rlvr "Output Answer: <int> then brief arithmetic." 20260401 1 24))))
                  (unless (= st 200) (error "Cold-restart Disk G=16 failed" st j))
                  (let* ((disk-ms (- (now-ms) t0))
                         (vm (hpath j "kontinuum" "continuation_vm")))
                    (displayln "  [Disk Hydr G=16] wall=" (%fmt1 disk-ms) "ms | prompt=" (hget vm "prompt_tokens")
                               " | cached=" (hget vm "cached_prompt_tokens")
                               " | prefilled=" (hget vm "prefilled_prompt_tokens")
                               " | disk_restored=" (hget vm "disk_restored")
                               " | rollouts/s=" (%fmt2 (/ 16.0 (/ disk-ms 1000.0)))
                               " | speedup_vs_cold=" (%fmt2 (/ cold-ms (max 0.01 disk-ms))) "x"
                               " | slabs_delta=" (hget vm "live_cow_slabs_delta"))
                    (unless (and (eq? (hget vm "disk_restored") #t) (= (hget vm "live_cow_slabs_delta") 0))
                      (error "Tier-3 Disk Hydration assertion failed" vm))
                    (%verify-16-parity "Tier3-Disk vs Cold" cold-trajs (hget vm "trajectories")))))
              ;; Immediate follow-up hits re-pinned HBM Global Spine!
              (let ((t0 (now-ms)))
                (let-values (((st j) (http-json p2 "POST" "/v1/chat/completions"
                                                (mk-rlvr "Output Answer: <int> then brief arithmetic." 20260401 1 24))))
                  (unless (= st 200) (error "Post-hydrate HBM follow-up failed" st j))
                  (let* ((fu-ms (- (now-ms) t0))
                         (vm (hpath j "kontinuum" "continuation_vm")))
                    (displayln "  [PostHydr HBM ] wall=" (%fmt1 fu-ms) "ms | spine_hit=" (hget vm "spine_hit")
                               " | cached=" (hget vm "cached_prompt_tokens")
                               " | rollouts/s=" (%fmt2 (/ 16.0 (/ fu-ms 1000.0)))
                               " | speedup_vs_cold=" (%fmt2 (/ cold-ms (max 0.01 fu-ms))) "x"
                               " | slabs_delta=" (hget vm "live_cow_slabs_delta"))
                    (unless (and (eq? (hget vm "spine_hit") #t) (= (hget vm "live_cow_slabs_delta") 0))
                      (error "Post-hydrate HBM follow-up assertion failed" vm))))))
            (let ((rc (%stop-clean! proc2)))
              (displayln "  [Instance #2 stopped rc=" rc "]"))))
        (displayln "BENCH-VM-SPINE-ASCENT-OK"))
      (%rm-rf! disk-dir))))
