;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 20 Integration Suite (`causal-ascent-overclock-load-balance-test.ss`):
;;;   1. Live OS Host Coexistence Probes (`c-kont-hw-available-ram-bytes`,
;;;      `c-kont-hw-vm-pressure-level`) + Two-Level Host-Safe Overclock Load Balancer:
;;;      - Outer Loop yields smoothly when sibling apps consume 32 GiB workstation RAM
;;;        or OS VM pressure reaches WARN/CRIT, and rebounds when the host clears.
;;;      - Inner Loop shifts 4-Lane budgets (`AMX / Spec / COW / Lookahead`) by marginal
;;;        return while conserving `sum == 100%` and `used <= H_safe(t)`.
;;;   2. Live `:gerbil-ascent` Semi-Naive Datalog x Bi-Temporal Causal Expert Trigger:
;;;      - Transitive causal chain proactively prefetches downstream experts.
;;;      - Bi-temporal causal retraction (`retracted_cone`) immediately flips retracted
;;;        branch experts into `safe_evict` and reclaims them via 3-segment `MADV_DONTNEED`,
;;;        while keeping `AnchorFloor` and active-branch `must_pin` experts 100% protected.
;;;   3. Slow-Cadence Live Evolution / Pareto Strategy Selector:
;;;      - Rejects unsafe candidates breaching `host_reserve` or `0-ULP` (fail-closed rollback),
;;;        and atomically promotes Pareto-dominant safe strategy prototypes.
;;;   4. Live Apple Silicon Metal `B=1 == B=4` 0-ULP Parity across host yield, causal
;;;      retraction early-eviction, proactive prefetch, and rebound!

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/os/pid
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/reasoning/temporal-causality/expert-trigger
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer)

(export causal-ascent-overclock-load-balance-test)

(.def (FloorE0. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (BranchA1. @ FloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))

(.def (BranchB2. @ FloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))

(.def (LeafB3. @ [BranchB2. BranchA1.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'leaf-b3 0 3 "gguf:l0e3")))

(def (%u32-le v)
  (let ((u (make-u8vector 4 0)))
    (u8vector-set! u 0 (bitwise-and v #xFF))
    (u8vector-set! u 1 (bitwise-and (arithmetic-shift v -8) #xFF))
    (u8vector-set! u 2 (bitwise-and (arithmetic-shift v -16) #xFF))
    (u8vector-set! u 3 (bitwise-and (arithmetic-shift v -24) #xFF))
    u))

(def (%u64-le v)
  (let ((u (make-u8vector 8 0)))
    (let lp ((i 0))
      (when (fx< i 8)
        (u8vector-set! u i (bitwise-and (arithmetic-shift v (fx* -8 i)) #xFF))
        (lp (fx+ i 1))))
    u))

(def (%f32-le x) (%u32-le (##flonum->ieee754-32 (exact->inexact x))))

(def (%make-det-f32-u8 n seed norm?)
  (let ((u (make-u8vector (fx* n 4) 0)))
    (let lp ((i 0) (s (bitwise-and (+ (* seed 1103515245) 12345) #x7FFFFFFF)))
      (when (fx< i n)
        (let* ((ns   (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))
               (v    (if norm?
                       (+ 0.9 (* 0.2 (/ (exact->inexact (modulo ns 1000)) 1000.0)))
                       (* 0.04 (- (/ (exact->inexact (modulo ns 2000)) 1000.0) 1.0))))
               (bits (##flonum->ieee754-32 v))
               (off  (fx* i 4)))
          (u8vector-set! u off         (bitwise-and bits #xFF))
          (u8vector-set! u (fx+ off 1) (bitwise-and (arithmetic-shift bits -8) #xFF))
          (u8vector-set! u (fx+ off 2) (bitwise-and (arithmetic-shift bits -16) #xFF))
          (u8vector-set! u (fx+ off 3) (bitwise-and (arithmetic-shift bits -24) #xFF))
          (lp (fx+ i 1) ns))))
    u))

(def (%write-gguf-v3! path kvs tensors)
  (call-with-output-file (list path: path create: 'maybe truncate: #t)
    (lambda (op)
      (let ((pos 0) (zeros (make-u8vector 32 0)))
        (def (wr! u) (let ((n (u8vector-length u))) (write-subu8vector u 0 n op) (set! pos (+ pos n))))
        (def (wr-str! s) (let ((b (string->bytes s))) (wr! (%u64-le (u8vector-length b))) (wr! b)))
        (def (pad32 n) (bitwise-and (- 32 (bitwise-and n 31)) 31))
        (def (wr-pad32! n)
          (let ((rem (pad32 n)))
            (when (> rem 0) (write-subu8vector zeros 0 rem op) (set! pos (+ pos rem)))))
        (wr! (%u32-le #x46554747))
        (wr! (%u32-le 3))
        (wr! (%u64-le (length tensors)))
        (wr! (%u64-le (length kvs)))
        (for-each
          (lambda (kv)
            (wr-str! (car kv))
            (case (cadr kv)
              ((u32) (wr! (%u32-le 4)) (wr! (%u32-le (caddr kv))))
              ((f32) (wr! (%u32-le 6)) (wr! (%f32-le (caddr kv))))
              ((str) (wr! (%u32-le 8)) (wr-str! (caddr kv)))))
          kvs)
        (let ((off 0))
          (for-each
            (lambda (t)
              (let ((dims (cadr t)) (nlen (u8vector-length (caddr t))))
                (wr-str! (car t))
                (wr! (%u32-le (length dims)))
                (for-each (lambda (d) (wr! (%u64-le d))) dims)
                (wr! (%u32-le 0))
                (wr! (%u64-le off))
                (set! off (+ off nlen (pad32 nlen)))))
            tensors))
        (wr-pad32! pos)
        (for-each (lambda (t) (let ((d (caddr t))) (wr! d) (wr-pad32! (u8vector-length d))))
                  tensors)))))

(def (%write-moe-gguf! path)
  (let ((kvs '(("general.architecture" str "qwen3moe") ("general.alignment" u32 32)
               ("qwen3moe.block_count" u32 2) ("qwen3moe.embedding_length" u32 256)
               ("qwen3moe.feed_forward_length" u32 256) ("qwen3moe.attention.head_count" u32 4)
               ("qwen3moe.attention.head_count_kv" u32 2) ("qwen3moe.attention.key_length" u32 64)
               ("qwen3moe.rope.freq_base" f32 10000.0)
               ("qwen3moe.expert_count" u32 4) ("qwen3moe.expert_used_count" u32 2)
               ("qwen3moe.expert_feed_forward_length" u32 256)
               ("qwen3moe.attention.layer_norm_rms_epsilon" f32 1e-6)))
        (tensors '()) (seed 2026))
    (def (add-t! name dims norm?)
      (set! seed (fx+ seed 1))
      (set! tensors (cons (list name dims (%make-det-f32-u8 (apply * dims) seed norm?)) tensors)))
    (add-t! "token_embd.weight" '(256 64) #f)
    (add-t! "output_norm.weight" '(256) #t)
    (let lp ((l 0))
      (when (fx< l 2)
        (let ((pfx (string-append "blk." (number->string l) ".")))
          (for-each
            (lambda (e) (add-t! (string-append pfx (car e)) (cadr e) (caddr e)))
            '(("attn_norm.weight" (256) #t)
              ("ffn_norm.weight" (256) #t)
              ("attn_q.weight" (256 256) #f)
              ("attn_k.weight" (256 128) #f)
              ("attn_v.weight" (256 128) #f)
              ("attn_output.weight" (256 256) #f)
              ("ffn_gate_inp.weight" (256 4) #f)
              ("ffn_gate_exps.weight" (256 256 4) #f)
              ("ffn_up_exps.weight" (256 256 4) #f)
              ("ffn_down_exps.weight" (256 256 4) #f))))
        (lp (fx+ l 1))))
    (%write-gguf-v3! path kvs (reverse tensors))))

(def (%run-b1-and-b4 backend model steps)
  (let* ((arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (s1    (emmu-seq-create arena 16))
         (s4    (list (emmu-seq-create arena 16) (emmu-seq-create arena 16)
                      (emmu-seq-create arena 16) (emmu-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let ((h1 (let lp ((p 0) (tok 1))
                    (if (fx>= p steps)
                      (c-kont-engine-batch-logits-fnv64 eng 0)
                      (begin
                        (c-kont-batch-reset bctx)
                        (c-kont-batch-push-unmasked bctx s1 p tok)
                        (check (c-kont-engine-batch-exec eng bctx 1 1) => 1)
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0))))))
              (h4 (let lp ((p 0) (tok 1))
                    (if (fx>= p steps)
                      (let ((r0 (c-kont-engine-batch-logits-fnv64 eng 0)))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 1))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 2))
                        (check r0 => (c-kont-engine-batch-logits-fnv64 eng 3))
                        r0)
                      (begin
                        (c-kont-batch-reset bctx)
                        (for-each (lambda (sq) (c-kont-batch-push-unmasked bctx sq p tok)) s4)
                        (check (c-kont-engine-batch-exec eng bctx 1 1) => 4)
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0)))))))
          (check h1 => h4)
          h1))
      (lambda ()
        (emmu-seq-release-all! s1)
        (for-each emmu-seq-release-all! s4)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def causal-ascent-overclock-load-balance-test
  (test-suite "Phase 20: Two-Level Host-Safe Load Balancer, Temporal-ASCENT Trigger & Pareto Evolution"
    (test-case "1. Real OS host RAM/pressure probes & Two-Level Host-Safe Load Balancer math"
      ;; Real OS probe on this Apple Silicon / Linux host returns strictly positive available bytes
      (let ((avail (host-hw-available-ram-bytes))
            (press (host-hw-vm-pressure-level)))
        (check (> avail (* 64 1048576)) => #t)
        (check (and (>= press 0) (<= press 2)) => #t))
      ;; Outer Loop: 32 GiB workstation (`usable=28 GiB, floor=4 GiB, reserve=6 GiB`)
      (let* ((gib    (* 1024 1048576))
             (usable (* 28 gib))
             (floor  (* 4 gib))
             (res    (* 6 gib)))
        ;; Idle host (`avail=26 GiB`, NORMAL): `min(24, 20) = 20 GiB`
        (check (compute-host-safe-headroom-bytes usable floor (* 26 gib) res 0) => (* 20 gib))
        ;; Sibling apps busy (`avail=10 GiB`, NORMAL): yields smoothly to `4 GiB`
        (check (compute-host-safe-headroom-bytes usable floor (* 10 gib) res 0) => (* 4 gib))
        ;; OS WARN pressure (`1`): halves safe headroom (`2 GiB`)
        (check (compute-host-safe-headroom-bytes usable floor (* 10 gib) res 1) => (* 2 gib))
        ;; OS CRIT pressure (`2`): immediate total yield (`0`) so workstation never swaps!
        (check (compute-host-safe-headroom-bytes usable floor (* 26 gib) res 2) => 0))
      ;; Inner Loop: 4-Lane Marginal-Return Load Balancing always sums to 100% and tilts to hottest lane!
      (let ((w-zipf   (rebalance-overclock-lanes 80 5 10 5))
            (w-prefix (rebalance-overclock-lanes 10 10 75 5))
            (w-miss   (rebalance-overclock-lanes 10 5 10 75)))
        (check (apply + w-zipf) => 100)
        (check (apply + w-prefix) => 100)
        (check (apply + w-miss) => 100)
        (check (> (list-ref w-zipf 0) (list-ref w-zipf 2)) => #t)
        (check (> (list-ref w-prefix 2) (list-ref w-prefix 0)) => #t)
        (check (> (list-ref w-miss 3) (list-ref w-miss 0)) => #t)))

    (test-case "2. Live :gerbil-ascent Datalog bi-temporal causal trigger, retraction cone & stratified safety"
      (let* ((nodes '(floor-e0 branch-a1 branch-b2 leaf-b3))
             (floor '(floor-e0))
             (edges '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3)))
             ;; Active both domains, no retractions: branch-a1, branch-b2, leaf-b3 all triggered for prefetch!
             (r1 (ascent-analyze-causal-experts
                   nodes floor '() edges '(domain-a domain-b) '() '(branch-a1 leaf-b3))))
        (check (and (memq 'branch-a1 (causal-expert-trigger-report-trigger-prefetch r1))
                    (memq 'branch-b2 (causal-expert-trigger-report-trigger-prefetch r1))
                    (memq 'leaf-b3   (causal-expert-trigger-report-trigger-prefetch r1))
                    #t) => #t)
        (check (memq 'floor-e0 (causal-expert-trigger-report-trigger-prefetch r1)) => #f)
        (check (memq 'floor-e0 (causal-expert-trigger-report-safe-evict r1)) => #f)
        (check (null? (causal-expert-trigger-report-safe-evict r1)) => #t)
        ;; Bi-temporal causal retraction on `branch-b2`: transitively retracts `branch-b2 -> leaf-b3`!
        (let ((r2 (ascent-analyze-causal-experts
                    nodes floor '(branch-a1) edges '(domain-a domain-b) '(branch-b2) '(branch-a1 leaf-b3))))
          (check (and (memq 'branch-b2 (causal-expert-trigger-report-retracted-cone r2))
                      (memq 'leaf-b3   (causal-expert-trigger-report-retracted-cone r2)) #t) => #t)
          (check (and (memq 'branch-b2 (causal-expert-trigger-report-safe-evict r2))
                      (memq 'leaf-b3   (causal-expert-trigger-report-safe-evict r2)) #t) => #t)
          ;; `floor-e0` (floor) and `branch-a1` (pinned + active) NEVER in `safe_evict`!
          (check (memq 'floor-e0  (causal-expert-trigger-report-safe-evict r2)) => #f)
          (check (memq 'branch-a1 (causal-expert-trigger-report-safe-evict r2)) => #f)
          ;; Only valid-time stable AND causally active `branch-a1` stays in `promote_tier1`!
          (check (and (memq 'branch-a1 (causal-expert-trigger-report-promote-tier1 r2)) #t) => #t)
          (check (memq 'leaf-b3 (causal-expert-trigger-report-promote-tier1 r2)) => #f))))

    (test-case "3. Slow-Cadence Live Evolution Pareto Promotion & Fail-Closed Rollback"
      (let* ((gib        (* 1024 1048576))
             (reserve    (* 4 gib))
             (incumbent  (.mix (.o name: 'incumbent predicted-tok-s: 120
                                   predicted-host-avail-bytes: (* 8 gib) ulp0-clean?: #t)
                               OverclockStrategyCandidate.))
             ;; Unsafe candidate 1: violates 4 GiB host reserve (would starve workstation!)
             (unsafe-ram (.mix (.o name: 'greedy-oom predicted-tok-s: 260
                                   predicted-host-avail-bytes: (* 2 gib) ulp0-clean?: #t)
                               OverclockStrategyCandidate.))
             ;; Unsafe candidate 2: fails 0-ULP custody gate!
             (unsafe-ulp (.mix (.o name: 'bad-ulp predicted-tok-s: 240
                                   predicted-host-avail-bytes: (* 10 gib) ulp0-clean?: #f)
                               OverclockStrategyCandidate.))
             ;; Safe Pareto winner: faster tok/s AND respects host reserve + 0-ULP!
             (safe-win   (.mix (.o name: 'pareto-zipf-amx amx-pretrans-pct: 60 spec-tree-pct: 15
                                   cow-prefix-pct: 15 lookahead-ring-pct: 10
                                   predicted-tok-s: 185 predicted-host-avail-bytes: (* 9 gib) ulp0-clean?: #t)
                               OverclockStrategyCandidate.)))
        ;; Only unsafe candidates -> fail-closed rollback to incumbent!
        (let ((d-rb (evolve-overclock-strategy incumbent (list unsafe-ram unsafe-ulp) reserve)))
          (check (evolution-pareto-decision-promoted? d-rb) => #f)
          (check (evolution-pareto-decision-selected-name d-rb) => 'incumbent)
          (check (evolution-pareto-decision-rejected-unsafe d-rb) => 2)
          (check (evolution-pareto-decision-reason d-rb) => 'fail-closed-rollback))
        ;; Mixed safe + unsafe -> rejects both unsafe, promotes Pareto winner!
        (let ((d-ok (evolve-overclock-strategy incumbent (list unsafe-ram unsafe-ulp safe-win) reserve)))
          (check (evolution-pareto-decision-promoted? d-ok) => #t)
          (check (evolution-pareto-decision-selected-name d-ok) => 'pareto-zipf-amx)
          (check (evolution-pareto-decision-rejected-unsafe d-ok) => 2)
          (check (evolution-pareto-decision-reason d-ok) => 'pareto-promoted))))

    (test-case "4. End-to-End Live CausalAscentGovernorProto: Host Yield, Retraction Reclaim, Rebound & Metal 0-ULP"
      (let* ((tdir  (path-expand (string-append "kont-p20-causal-" (number->string (getpid))) "/tmp"))
             (gpath (path-expand "moe-causal.gguf" tdir)))
        (create-directory* tdir)
        (%write-moe-gguf! gpath)
        (let ((model (c-kont-model-load gpath "gguf" "auto" 16)))
          (check (not (not model)) => #t)
          (dynamic-wind
            void
            (lambda ()
              (let* ((host-avail (box (* 20 1048576 1024))) ;; 20 GiB free initially
                     (host-press (box 0))                   ;; NORMAL
                     (probe      (lambda () (values (unbox host-avail) (unbox host-press))))
                     (usable     (* 64 1048576))
                     (reserve    (* 4 1048576 1024))        ;; 4 GiB workstation reserve
                     (gov        (make-causal-ascent-governor-proto
                                   model LeafB3. usable reserve probe 0 1 1))
                     (edges      '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3)))
                     (backend    (if (= (c-kont-backend-available "metal") 1) "metal" "cpu")))
                (dynamic-wind
                  void
                  (lambda ()
                    ;; Bootstrap immutable AnchorFloor (`floor-e0`), then run live B=1 == B=4 0-ULP!
                    (check (.call gov .bootstrap-floor!) => 1)
                    (let ((h-base (%run-b1-and-b4 backend model 2)))
                      ;; Cycle 1: Idle workstation -> balanced overclock UP + proactive causal prefetch!
                      (let ((c1 (.call gov .reconcile-causal-cycle!
                                       999999 #f '() edges '(domain-a domain-b) '()
                                       '(branch-a1 leaf-b3) '(75 10 10 5))))
                        (check (hash-get c1 "action") => 'balanced-overclock-up)
                        (check (> (hash-get c1 "overclock_added_bytes") 0) => #t)
                        (check (> (hash-get c1 "hot_pool_slots") 0) => #t)
                        (check (.call gov .verify-hot-pool-0ulp) => #t))
                      ;; Cycle 2: Bi-temporal causal retraction on `branch-b2` -> early-evicts `leaf-b3` & `branch-b2`
                      ;; while keeping `floor-e0` and active `branch-a1` 100% protected!
                      (.call gov .advance-epoch!)
                      (when (string=? backend "metal")
                        (%run-b1-and-b4 backend model 3))
                      (let ((c2 (.call gov .reconcile-causal-cycle!
                                       999999 #f '(branch-a1) edges '(domain-a domain-b) '(branch-b2)
                                       '(branch-a1 leaf-b3) '(75 10 10 5))))
                        (check (and (memq 'leaf-b3   (hash-get c2 "safe_evict_plan"))
                                    (memq 'branch-b2 (hash-get c2 "safe_evict_plan")) #t) => #t)
                        (check (and (memq 'leaf-b3   (hash-get c2 "early_evicted_ids"))
                                    (memq 'branch-b2 (hash-get c2 "early_evicted_ids")) #t) => #t)
                        (check (.call gov .node-state 'floor-e0)  => +lazy-state-hot-resident+)
                        (check (.call gov .node-state 'branch-a1) => +lazy-state-hot-resident+))
                      ;; Cycle 3: Neighbor workstation app spikes OS memory pressure to CRIT (`2`) ->
                      ;; Kontinuum immediately yields ALL overclock (`host-crit-yield`) & shrinks Tier-1 pool to 0!
                      (set-box! host-press 2)
                      (let ((c3 (.call gov .reconcile-causal-cycle!
                                       999999 #f '(branch-a1) edges '(domain-a) '()
                                       '(branch-a1) '(45 20 25 10))))
                        (check (hash-get c3 "action") => 'host-crit-yield)
                        (check (hash-get c3 "host_safe_headroom") => 0)
                        (check (hash-get c3 "overclock_total_bytes") => 0)
                        (check (hash-get c3 "hot_pool_slots") => 0)
                        (check (hash-get c3 "hot_pool_bytes") => 0)
                        (check (.call gov .verify-hot-pool-0ulp) => #t))
                      ;; Cycle 4: Neighbor exits (NORMAL, 20 GiB free) -> smooth rebound + 0-ULP B=1 == B=4!
                      (set-box! host-press 0)
                      (let ((c4 (.call gov .reconcile-causal-cycle!
                                       999999 #f '() edges '(domain-a domain-b) '()
                                       '(branch-a1 branch-b2) '(20 10 60 10))))
                        (check (hash-get c4 "action") => 'balanced-overclock-up)
                        (check (> (hash-get c4 "overclock_added_bytes") 0) => #t)
                        (check (> (list-ref (hash-get c4 "lane_weights_pct") 2)
                                  (list-ref (hash-get c4 "lane_weights_pct") 0)) => #t))
                      (check (%run-b1-and-b4 backend model 2) => h-base)))
                  (lambda () (.call gov .destroy!)))))
            (lambda ()
              (c-kont-model-destroy model)
              (when (file-exists? gpath) (delete-file gpath))
              (when (file-exists? tdir) (delete-directory tdir)))))))))
