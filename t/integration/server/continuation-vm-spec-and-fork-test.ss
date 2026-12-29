;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Continuation VM Cooperative Interleaving,
;;; 0-ULP Lineage Speculation & SRFI-226 Uncertainty Fork
;;;   1. Cooperative wave-granular scheduler interleaving (FIFO quantum queue +
;;;      live `scheduler-loop!` interleaving with concurrent `gen-req` & clean drain).
;;;   2. 0-ULP Cross-Sibling Lineage-Shared Speculative Decoding inside VM & RLVR
;;;      (`speculative_w=4 == speculative_w=0` bit-exact `token_ids`, FP64
;;;      `token_logprobs`, and raw FP32 `logits_chain_fnv64` on Hybrid-GDN SSM
;;;      across both greedy `T=0` and stochastic SplitMix64 `T=0.7`).
;;;   3. Zero-Recompute Margin-Triggered SRFI-226 Counterfactual Fork
;;;      (`strategy: "fork_on_uncertainty"`), verifying single-trunk execution,
;;;      O(1) COW counterfactual top-K fork, CAS winner + loser pruning, trunk
;;;      token conservation, and exact 0 leaked COW slabs.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/actor
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm-spec
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm)

(export continuation-vm-spec-and-fork-test)

(def (%write-mini-tok path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"{\":1,\"}\":2,\"a\":3,\"b\":4,\"c\":5,\"d\":6,\"e\":7,"
          "\"f\":8,\"g\":9,\"h\":10,\"i\":11,\"j\":12,\"k\":13,\"l\":14,\"m\":15,"
          "\"n\":16,\"o\":17,\"p\":18,\"q\":19,\"r\":20,\"s\":21,\"t\":22,\"u\":23,"
          "\"v\":24,\"w\":25,\"x\":26,\"y\":27,\"z\":28,\" \":29,\"\\\":\":30,\"1\":31"
          "},\"merges\":[]}}")
        op))))

(def (%mk-st tok model arena eng bctx bctx-pf radix max-batch max-seq tpb pf-chunk)
  (let ((bpb (c-kont-model-kv-block-bytes model)))
    (make-server-state
      "synth-vm-spec-model" model tok (make-vector 10 -1) arena eng bctx bctx-pf radix
      max-batch max-seq 512 bpb tpb pf-chunk
      (make-hash-table) (make-hash-table)
      (create-fact-store) (create-graph-kv-store) #f
      (make-completion-fifo-gate 'kont-vm2-q) #f '()
      (make-atomic-fxbox 0) (make-atomic-fxbox 1)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      "audit" "native_0ulp" #t 1
      '() '() (make-atomic-fxbox 0)
      #f -1 #f
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (%check-trajs-0ulp ref-trajs cand-trajs)
  (check (length cand-trajs) => (length ref-trajs))
  (let lp ((i 0))
    (when (< i (length ref-trajs))
      (let ((a (list-ref ref-trajs i))
            (b (list-ref cand-trajs i)))
        (check (hash-ref b "token_ids") => (hash-ref a "token_ids"))
        (check (hash-ref b "token_logprobs") => (hash-ref a "token_logprobs"))
        (check (hash-ref b "logits_chain_fnv64") => (hash-ref a "logits_chain_fnv64")))
      (lp (+ i 1)))))

(def continuation-vm-spec-and-fork-test
  (test-suite "Continuation VM: Cooperative Interleaving, 0-ULP Lineage Spec & SRFI-226 Uncertainty Fork"

    (test-case "SRFI-226 counterfactual fork plan deduplicates primary token and respects K"
      (let ((tids '#s32(7 12 7 3 9 15))
            (tlps '#f64(-0.4 -0.5 -0.4 -1.2 -2.0 -3.1)))
        (let ((pl (vm-continuation-fork-plan 4 7 -0.4 tids tlps 6 0)))
          (check (map car pl) => '(7 12 3 9)))
        (let ((pl2 (vm-continuation-fork-plan 3 12 -0.5 tids tlps 6 0)))
          (check (map car pl2) => '(12 7 3)))))

    (test-case "0-ULP speculative RLVR (T=0.7 & T=0.0) + fork_on_uncertainty + live scheduler interleaving on Hybrid-SSM"
      (reset-continuation-vm-metrics!)
      (clear-lineage-pool!)
      (reset-server-shutdown!)
      (let* ((tok-path (string-append "/tmp/kont-vm2-tok-" (number->string (getpid)) ".json"))
             (_ (%write-mini-tok tok-path))
             (tok (c-kont-tok-load tok-path))
             (V (c-kont-tok-vocab-size tok))
             (tpb 8)
             (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 96 V tpb 8842))
             (bpb (c-kont-model-kv-block-bytes m))
             (a (emmu-arena-create 512 bpb))
             (eng (c-kont-engine-create "cpu" m a 64 96))
             (bctx (c-kont-batch-ctx-create m 64 96))
             (bctx-pf (c-kont-batch-ctx-create m 64 96))
             (radix (radix-create a 32))
             (st (%mk-st tok m a eng bctx bctx-pf radix 16 96 tpb 64))
             (sc (default-kv-scope "1:0:1:16"))
             (prompt "abcd efgh abcd efgh abcd efgh ijkl"))
        (when (file-exists? tok-path) (delete-file tok-path))
        (unwind-protect
          (begin
            ;; (1) Greedy T=0.0 `rlvr_group` G=4: `speculative_w=4` == `speculative_w=0` exact 0-ULP!
            ;; Run spec TWICE so second wave hits the warm cross-sibling Lineage Pool!
            (let* ((mk-sp (lambda (temp sw use-lp?)
                            (parse-rlvr-rollout->program-spec
                              (hash ("group_size" 4) ("base_seed" 77001) ("turns" 1) ("max_tokens" 12)
                                    ("temperature" temp) ("return_token_ids" #t)
                                    ("return_logprobs" #t) ("verify_0ulp" #t)
                                    ("speculative_w" sw) ("use_lineage_pool" use-lp?)))))
                   (g-base (execute-continuation-program! st "vm2-g0" prompt (mk-sp 0.0 0 #f) "1:0:1:16" sc #f #t))
                   (g-sp1  (execute-continuation-program! st "vm2-g4a" prompt (mk-sp 0.0 4 #t) "1:0:1:16" sc #f #t))
                   (g-sp2  (execute-continuation-program! st "vm2-g4b" prompt (mk-sp 0.0 4 #t) "1:0:1:16" sc #f #t)))
              (check (hash-ref g-base "state_kind") => "ssm-snapshot")
              (check (> (hash-ref g-sp1 "spec_waves") 0) => #t)
              (check (> (hash-ref g-sp2 "spec_drafted_tokens") 0) => #t)
              (check (> (hash-ref g-sp2 "spec_accepted_tokens") 0) => #t)
              (check (< (hash-ref g-sp2 "batched_waves") (hash-ref g-base "batched_waves")) => #t)
              (%check-trajs-0ulp (hash-ref g-base "trajectories") (hash-ref g-sp1 "trajectories"))
              (%check-trajs-0ulp (hash-ref g-base "trajectories") (hash-ref g-sp2 "trajectories"))
              (check (hash-ref g-sp1 "live_cow_slabs_delta") => 0)
              (check (hash-ref g-sp2 "live_cow_slabs_delta") => 0)
              (check (emmu-arena-live-blocks a) => 0))

            ;; (2) Seeded Stochastic T=0.7 `rlvr_group` G=4 (with sub-wave packing stress `speculative_w=4`):
            ;; exact 0-ULP parity across BOTH cold pool and warm sibling Lineage Pool!
            (let* ((mk-stoc (lambda (sw)
                              (parse-rlvr-rollout->program-spec
                                (hash ("group_size" 4) ("base_seed" 99123) ("turns" 1) ("max_tokens" 10)
                                      ("temperature" 0.7) ("return_token_ids" #t)
                                      ("return_logprobs" #t) ("verify_0ulp" #t)
                                      ("speculative_w" sw) ("use_lineage_pool" #t)))))
                   (s-base (execute-continuation-program! st "vm2-s0" prompt (mk-stoc 0) "1:0:1:16" sc #f #t))
                   (s-sp1  (execute-continuation-program! st "vm2-s4a" prompt (mk-stoc 4) "1:0:1:16" sc #f #t))
                   (s-sp2  (execute-continuation-program! st "vm2-s4b" prompt (mk-stoc 4) "1:0:1:16" sc #f #t)))
              (%check-trajs-0ulp (hash-ref s-base "trajectories") (hash-ref s-sp1 "trajectories"))
              (%check-trajs-0ulp (hash-ref s-base "trajectories") (hash-ref s-sp2 "trajectories"))
              (check (hash-ref s-sp2 "live_cow_slabs_delta") => 0)
              (check (emmu-arena-live-blocks a) => 0))

            ;; (3) Cross-tenant Lineage Pool isolation: distinct `kv_scope` has distinct lineage key!
            (let* ((pvec '#(1 2 3 4 5))
                   (sc-a (parse-kv-scope (hash ("kv_scope" (hash ("domain" "tenant-a") ("principal" "u1")))) "1:0:1:16"))
                   (sc-b (parse-kv-scope (hash ("kv_scope" (hash ("domain" "tenant-b") ("principal" "u1")))) "1:0:1:16")))
              (check (not (= (vm-compute-lineage-key pvec #f sc-a)
                             (vm-compute-lineage-key pvec #f sc-b))) => #t))

            ;; (4) Zero-Recompute Margin-Triggered SRFI-226 Counterfactual Fork (`fork_on_uncertainty`)
            ;; High threshold (50.0) forces immediate counterfactual top-K fork into 4 distinct first tokens!
            (let* ((fk-spec (parse-inference-program-spec
                              (hash ("strategy" "fork_on_uncertainty")
                                    ("branches" 4)
                                    ("max_branch_tokens" 6)
                                    ("fork_margin_threshold" 50.0)
                                    ("return_token_ids" #t)
                                    ("return_logprobs" #t)
                                    ("budget" (hash ("max_tokens" 64) ("max_branches" 4)
                                                    ("max_rewinds" 0) ("max_wall_ms" 10000)))
                                    ("verifier" (hash ("kind" "none"))))))
                   (fk-res (execute-continuation-program! st "vm2-fork-hi" prompt fk-spec "1:0:1:16" sc #f #t))
                   (trajs (hash-ref fk-res "trajectories"))
                   (first-toks (map (lambda (t)
                                      (let ((ids (hash-ref t "token_ids")))
                                        (if (pair? ids) (car ids) -1)))
                                    trajs)))
              (check (hash-ref fk-res "uncertainty_forked") => #t)
              (check (hash-ref fk-res "branches_spawned") => 4)
              (check (hash-ref fk-res "fork_trunk_step") => 0)
              (check (hash-ref fk-res "verified") => #t)
              (check (hash-ref fk-res "losers_pruned") => 3)
              (check (hash-ref fk-res "reprefilled_prompt_tokens") => 0)
              ;; All 4 counterfactual sibling branches MUST start with distinct top-K tokens!
              (check (let uniq ((xs first-toks) (seen '()))
                       (cond ((null? xs) #t)
                             ((memv (car xs) seen) #f)
                             (else (uniq (cdr xs) (cons (car xs) seen))))) => #t)
              (check (hash-ref fk-res "live_cow_slabs_delta") => 0)
              (check (emmu-arena-live-blocks a) => 0))

            ;; (5) High-confidence single-trunk avoidance: tiny threshold (0.000001) avoids unnecessary fork!
            (let* ((nf-spec (parse-inference-program-spec
                              (hash ("strategy" "fork_on_uncertainty")
                                    ("branches" 4)
                                    ("max_branch_tokens" 5)
                                    ("fork_margin_threshold" 0.000001)
                                    ("budget" (hash ("max_tokens" 64) ("max_branches" 4)
                                                    ("max_rewinds" 0) ("max_wall_ms" 10000)))
                                    ("verifier" (hash ("kind" "none"))))))
                   (nf-res (execute-continuation-program! st "vm2-nofork" prompt nf-spec "1:0:1:16" sc #f #t)))
              (check (hash-ref nf-res "uncertainty_forked") => #f)
              (check (hash-ref nf-res "branches_spawned") => 1)
              (check (> (hash-ref nf-res "trunk_tokens_saved") 0) => #t)
              (check (hash-ref nf-res "live_cow_slabs_delta") => 0))

            ;; (6) Live `scheduler-loop!` thread cooperative wave-quantum execution (`direct?: #f`)
            ;; with clean `request-server-shutdown!` drain and zero leaked slabs!
            (let ((sched-th (spawn (lambda () (scheduler-loop! st)))))
              (unwind-protect
                (let* ((coop-spec (parse-rlvr-rollout->program-spec
                                    (hash ("group_size" 4) ("base_seed" 4242) ("turns" 2)
                                          ("max_tokens" 5) ("temperature" 0.7) ("speculative_w" 3)
                                          ("verifier" (hash ("kind" "contains_all")
                                                            ("contains_all" '("NEVER_MATCH")))))))
                       (t1 (spawn (lambda ()
                                    (execute-continuation-program! st "vm2-coop-1" prompt coop-spec "1:0:1:16" sc #f #f))))
                       (t2 (spawn (lambda ()
                                    (execute-continuation-program! st "vm2-coop-2" prompt coop-spec "1:0:1:16" sc #f #f))))
                       (r1 (thread-join! t1))
                       (r2 (thread-join! t2))
                       (met (continuation-vm-metrics))
                       (sf (hash-ref met "spec_and_fork")))
                  (check (length (hash-ref r1 "trajectories")) => 4)
                  (check (length (hash-ref r2 "trajectories")) => 4)
                  (check (> (hash-ref sf "cooperative_quanta") 10) => #t)
                  (check (> (hash-ref sf "spec_waves") 0) => #t)
                  (check (> (hash-ref sf "uncertainty_forks") 0) => #t))
                (begin
                  (request-server-shutdown! st)
                  (thread-join! sched-th 10.0)
                  (reset-server-shutdown!))))
            (check (emmu-arena-live-blocks a) => 0))
          (begin
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx-pf)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! a)
            (c-kont-model-destroy m)
            (c-kont-tok-destroy tok)))))))
