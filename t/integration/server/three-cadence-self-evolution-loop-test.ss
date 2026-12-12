;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 24 Integration Suite (`three-cadence-self-evolution-loop-test.ss`):
;;;   End-to-End Verification of the Complete Three-Cadence Self-Evolution Closed Loop:
;;;   1. Adaptive 3-Tier Transport Selector (Lean 4 Theorem 23) + Prometheus/JSON
;;;      Observability Telemetry (`runtime/residency/overclock-telemetry.ss`, Lean Thm 24).
;;;   2. Live Three-Cadence Closed Loop on Real Multi-MB Zero-Copy GGUF v3 MoE + Apple Metal:
;;;      - Fast Cadence: real CPU/Metal MoE inference (`B=1 == B=4`) generating live
;;;        `hot_pool_dispatch_hits`, `lazy_loads`, and `hysteresis_skips`.
;;;      - Medium Cadence: `CausalAscentGovernorProto.` (`H_safe(t)` + `:gerbil-ascent`).
;;;      - Slow Cadence: auto-synthesizes bottleneck-driven strategy mutations, rejects
;;;        unsafe (`0-ULP=#f` / reserve-breaching / cooldown=0) candidates, promotes
;;;        Pareto winner, and ACTUALLY actuates Plane-3 C11 `cooldown_epochs` +
;;;        `host-reserve-bytes` + 4-lane weights!
;;;   3. Post-Promotion Regression Watchdog -> Automatic Fail-Closed Rollback + Taboo
;;;      Anti-Oscillation (Lean 4 Theorems 25–26):
;;;      - Simulated post-promotion regression (throughput drop / OS CRIT / 0-ULP loss)
;;;        automatically restores `previous-incumbent`, reverts Plane-3 C11 `cooldown_epochs`
;;;        & live `host-reserve-bytes`, adds failed mutation to `taboo`, and proves the
;;;        next evolution cycle NEVER re-selects the taboo strategy!
;;;   4. Background Async Slow-Cadence fan-out Actor Daemon + Durable JSON Lineage Persistence
;;;      (`:std/encoding/json` + `path-expand`) + Live Apple Metal `B=1 == B=4` 0-ULP Parity!

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/os/pid
        :std/encoding/json
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/overclock-telemetry)

(export three-cadence-self-evolution-loop-test)

(.def (EvoFloorE0. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (EvoBranchA1. @ EvoFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))

(.def (EvoBranchB2. @ EvoFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))

(.def (EvoLeafB3. @ [EvoBranchB2. EvoBranchA1.])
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
        (tensors '()) (seed 2424))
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

(def (%string-contains? haystack needle) => :boolean
  (let ((hn (string-length haystack))
        (nn (string-length needle)))
    (let lp ((i 0))
      (cond
       ((fx> (fx+ i nn) hn) #f)
       ((string=? (substring haystack i (fx+ i nn)) needle) #t)
       (else (lp (fx+ i 1)))))))

(def three-cadence-self-evolution-loop-test
  (test-suite "Phase 24: Three-Cadence Live Self-Evolution Closed Loop, Rollback & Observability"
    (test-case "1. Adaptive 3-tier transport selector & Prometheus/JSON observability export"
      ;; Same-host SHM > Cross-host Bit-31 Raw-Slab > Local NVMe mmap (Lean Thm 23)
      (check (select-expert-transport #t 80 #t 300 1000) => 'same-host-shm)
      (check (select-expert-transport #f 80 #t 300 1000) => 'cross-host-raw-slab)
      (check (select-expert-transport #f 80 #t 1400 1000) => 'local-nvme-mmap)
      (check (select-expert-transport #t 1500 #f 300 1000) => 'local-nvme-mmap)
      ;; Observability provider registration & Prometheus exposition format (Lean Thm 24)
      (let ((sample (hash ("enabled" #t)
                          ("usable_bytes" (* 28 1024 1048576))
                          ("floor_bytes" (* 4 1024 1048576))
                          ("host_safe_headroom" (* 20 1024 1048576))
                          ("cluster_safe_headroom" (* 40 1024 1048576))
                          ("hot_pool_bytes" (* 4 1024 1048576))
                          ("hot_pool_dispatch_hits" 42)
                          ("c11_cooldown_epochs" 4)
                          ("self_evolution" (hash ("generation" 3)
                                                  ("promotions" 2)
                                                  ("rollbacks" 1)
                                                  ("rejected_unsafe" 5))))))
        (register-overclock-telemetry-provider! (lambda () sample))
        (check (hash-get (current-overclock-telemetry-payload) "hot_pool_dispatch_hits") => 42)
        (let ((prom (render-overclock-prometheus-text sample)))
          (check (%string-contains? prom "kontinuum_overclock_tier1_dispatch_hits_total 42") => #t)
          (check (%string-contains? prom "kontinuum_self_evolution_promotions_total 2") => #t)
          (check (%string-contains? prom "kontinuum_self_evolution_rollbacks_total 1") => #t))
        (register-overclock-telemetry-provider! #f)))

    (test-case "2. Live Three-Cadence Closed Loop: Auto-Synthesize -> C11 Actuate -> Watchdog Rollback -> Taboo -> Daemon + Metal 0-ULP"
      (let* ((tmp-dir (path-expand (string-append "kont-p24-evo-" (number->string (getpid)))
                                   (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf    (path-expand "moe-p24-evo.gguf" tmp-dir))
             (lin-js  (path-expand "evolution-lineage.json" tmp-dir)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let* ((model     (c-kont-model-load gguf "gguf" "auto" 16))
                   (mib       1048576)
                   (usable    (* 48 mib))
                   (reserve   (* 4 mib))
                   (h-avail   (* 36 mib))
                   (h-press   0)
                   (gov       (make-causal-ascent-governor-proto
                                model EvoLeafB3. usable reserve
                                (lambda () (values h-avail h-press)) 0 1 2))
                   (h         (.@ gov handle))
                   (edges     '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3))))
              (dynamic-wind
                void
                (lambda ()
                  (check (.call gov .bootstrap-floor!) => 1)
                  (check (c4-lazy-handle-cooldown-epochs h) => 2)
                  (let ((ref-cpu (%run-b1-and-b4 "cpu" model 3))
                        (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                      (%run-b1-and-b4 "metal" model 3))))
                    ;; Step A: Medium Cadence allocates 4-lane headroom + promotes Tier-1 hot slabs,
                    ;; then Fast Cadence executes CPU MoE directly off Tier-1 (`hot_pool_dispatch_hits > 0`)!
                    (let ((m1 (.call gov .reconcile-causal-cycle!
                                     100 100 '(branch-a1) edges '(domain-a domain-b) '()
                                     '(branch-a1 leaf-b3) '(60 15 15 10))))
                      (check (hash-get m1 "action") => 'balanced-overclock-up))
                    (check (%run-b1-and-b4 "cpu" model 3) => ref-cpu)
                    (check (> (hash-get (c4-lazy-handle-telemetry h) "hot_pool_dispatch_hits") 0) => #t)

                    ;; Step B: Slow Cadence Self-Evolution Step 1 — inject 2 unsafe candidates
                    ;; (0-ULP=#f and cooldown=0) + 1 safe candidate (`custom-thrash-cd5`, cooldown=5,
                    ;; higher predicted tok/s) alongside auto-synthesized candidates!
                    (let* ((bad-ulp (.mix (.o name: 'unsafe-ulp
                                              predicted-tok-s: 999
                                              ulp0-clean?: #f
                                              host-reserve-bytes: reserve
                                              predicted-host-avail-bytes: h-avail)
                                          OverclockStrategyCandidate.))
                           (bad-cd  (.mix (.o name: 'unsafe-cd0
                                              cooldown-epochs: 0
                                              predicted-tok-s: 998
                                              host-reserve-bytes: reserve
                                              predicted-host-avail-bytes: h-avail)
                                          OverclockStrategyCandidate.))
                           (winner  (.mix (.o name: 'custom-thrash-cd5
                                              amx-pretrans-pct: 60
                                              spec-tree-pct: 10
                                              cow-prefix-pct: 15
                                              lookahead-ring-pct: 15
                                              cooldown-epochs: 5
                                              host-reserve-bytes: (* 6 mib)
                                              predicted-tok-s: 260
                                              predicted-host-avail-bytes: h-avail
                                              ulp0-clean?: #t)
                                          OverclockStrategyCandidate.))
                           (s1      (.call gov .run-self-evolution-step!
                                           120 (list bad-ulp bad-cd winner))))
                      ;; Both unsafe candidates MUST be rejected; `custom-thrash-cd5` promoted AND
                      ;; ACTUALLY ACTUATED into Plane-3 C11 `cooldown_epochs == 5` & reserve == 6 MiB!
                      (check (self-evolution-step-result-action s1) => 'pareto-promoted)
                      (check (self-evolution-step-result-promoted? s1) => #t)
                      (check (self-evolution-step-result-active-name s1) => 'custom-thrash-cd5)
                      (check (self-evolution-step-result-rejected-unsafe s1) => 2)
                      (check (> (self-evolution-step-result-synthesized-n s1) 0) => #t)
                      (check (c4-lazy-handle-cooldown-epochs h) => 5)
                      (check (.call gov .current-host-reserve) => (* 6 mib)))

                    ;; Step C: Post-Promotion Regression Watchdog (Lean Thm 26)!
                    ;; Observed tok/s drops 120 -> 90 after promoting `custom-thrash-cd5`:
                    ;; MUST automatically roll back to `'baseline`, revert Plane-3 C11
                    ;; `cooldown_epochs` 5 -> 2 & reserve 6 MiB -> 4 MiB, and taboo `'custom-thrash-cd5`!
                    (let ((s2 (.call gov .run-self-evolution-step! 90 '())))
                      (check (self-evolution-step-result-action s2) => 'regression-rollback)
                      (check (self-evolution-step-result-rolled-back? s2) => #t)
                      (check (self-evolution-step-result-active-name s2) => 'baseline)
                      (check (self-evolution-step-result-taboo-count s2) => 1)
                      (check (c4-lazy-handle-cooldown-epochs h) => 2)
                      (check (.call gov .current-host-reserve) => reserve))

                    ;; Step D: Anti-Oscillation Verification + Background Async Slow-Cadence Daemon!
                    ;; Even if `'custom-thrash-cd5` is re-offered via background fan-out daemon, taboo
                    ;; blocks it; auto-synthesized `'auto-zipf-amx-boost` wins cleanly and is confirmed
                    ;; on the subsequent healthy window!
                    (let* ((ctrl   (.@ gov evo-controller))
                           (daemon (start-self-evolution-daemon!
                                     ctrl (lambda (s) (.call gov .apply-evolved-strategy! s)))))
                      (dynamic-wind
                        void
                        (lambda ()
                          (let* ((reoffer (.mix (.o name: 'custom-thrash-cd5
                                                    cooldown-epochs: 5
                                                    host-reserve-bytes: (* 6 mib)
                                                    predicted-tok-s: 500
                                                    predicted-host-avail-bytes: h-avail)
                                                OverclockStrategyCandidate.))
                                 (w3      (.call gov .sample-telemetry-window 125))
                                 (s3      (trigger-self-evolution-tick! daemon w3 (list reoffer))))
                            ;; Taboo MUST prevent `'custom-thrash-cd5` oscillation; auto-synthesized winner promotes!
                            (check (self-evolution-step-result-action s3) => 'pareto-promoted)
                            (check (not (eq? (self-evolution-step-result-active-name s3) 'custom-thrash-cd5)) => #t)
                            (check (self-evolution-step-result-active-name s3) => 'auto-zipf-amx-boost)
                            ;; Next healthy window (`tok-s = 148 >= 125`) CONFIRMS the auto-evolved strategy!
                            (let* ((w4 (.call gov .sample-telemetry-window 148))
                                   (s4 (trigger-self-evolution-tick! daemon w4 '())))
                              (check (self-evolution-step-result-action s4) => 'promotion-confirmed)
                              (check (self-evolution-step-result-active-name s4) => 'auto-zipf-amx-boost)))
                          ;; Durable JSON lineage save & reload round-trip (`:std/encoding/json`)
                          (self-evolution-save-lineage! ctrl lin-js)
                          (let ((loaded (self-evolution-load-lineage lin-js)))
                            (check (hash-get loaded "generation") => 4)
                            (check (hash-get loaded "promotions") => 2)
                            (check (hash-get loaded "rollbacks") => 1)
                            (check (hash-get loaded "rejected_unsafe") => 2)
                            (check (length (hash-get loaded "lineage")) => 4)
                            (check (hash-get (hash-get loaded "active_strategy") "name")
                                   => "auto-zipf-amx-boost"))
                          ;; Re-run Medium cadence with evolved lane bias + live CPU & Apple Metal 0-ULP parity!
                          (let ((m2 (.call gov .reconcile-causal-cycle!
                                           200 200 '(branch-a1) edges '(domain-a domain-b) '()
                                           '(branch-a1 leaf-b3) '(25 25 25 25))))
                            ;; Evolved `'auto-zipf-amx-boost` tilts AMX lane strictly above lookahead!
                            (check (> (list-ref (hash-get m2 "lane_weights_pct") 0)
                                      (list-ref (hash-get m2 "lane_weights_pct") 3)) => #t))
                          (check (%run-b1-and-b4 "cpu" model 3) => ref-cpu)
                          (when ref-mtl
                            (check (%run-b1-and-b4 "metal" model 3) => ref-mtl)))
                        (lambda ()
                          (stop-self-evolution-daemon! daemon))))))
                (lambda ()
                  (c4-lazy-handle-destroy! h)
                  (c-kont-model-destroy model)))))
          (lambda ()
            (when (file-exists? lin-js) (delete-file lin-js))
            (when (file-exists? gguf) (delete-file gguf))
            (when (file-exists? tmp-dir) (delete-directory tmp-dir))))))))
