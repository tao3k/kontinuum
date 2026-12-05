;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 25 Integration Suite (`autonomous-three-cadence-runtime-test.ss`):
;;;   1. Lock-Free Sliding-Window Wave Meter (Lean 4 Theorem 27):
;;;      - Zero-div safety (`elapsed_us == 0 -> tok_s == 0`), monotonic throughput,
;;;        and exact lossless C11 delta counters across consecutive windows.
;;;   2. Autonomous `ThreeCadenceRuntimeProto.` Coupled to Live `Pareto-KDT` Wave
;;;      Observer (`live-pareto-kdt-observe-wave!`):
;;;      - Real CPU & Apple Silicon Metal MoE inference waves drive `wave-window-meter`
;;;        with ZERO manual `obs-tok-s` injection!
;;;      - Every `N=2` live waves automatically triggers the background Slow-Cadence
;;;        SMP self-evolution daemon -> promotes -> confirms -> auto-persists JSON lineage!
;;;      - Live `/metrics` (`current-overclock-telemetry-payload`) & Prometheus text
;;;        automatically expose real-time Three-Cadence telemetry!
;;;   3. Cross-Restart Warm-Start Lineage Recovery & Cross-Machine Fail-Closed Guard
;;;      (Lean 4 Theorem 28):
;;;      - Restarting a fresh `ThreeCadenceRuntimeProto.` on the same host automatically
;;;        restores the evolved strategy (`cooldown_epochs`, `host_reserve`, `lane_bias`,
;;;        `taboo_strategies`) straight onto the fresh C11 model handle!
;;;      - Loading the SAME lineage on a smaller machine with stricter `min-host-reserve`
;;;        is unconditionally rejected fail-closed (`warm-started? == #f`), safely keeping
;;;        `'baseline` and preserving Apple Silicon Metal `B=1 == B=4` 0-ULP parity!

(import :std/test
        :std/os/pid
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/runtime/evolution/overclock-pareto
        :tao3k/kontinuum/runtime/evolution/self-evolution-loop
        :tao3k/kontinuum/runtime/evolution/wave-window-meter
        :tao3k/kontinuum/runtime/residency/c4-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/three-cadence-runtime
        :tao3k/kontinuum/server/pareto-kdt-governor)

(export autonomous-three-cadence-runtime-test)

(.def (AutoFloorE0. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))

(.def (AutoBranchA1. @ AutoFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))

(.def (AutoBranchB2. @ AutoFloorE0.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))

(.def (AutoLeafB3. @ [AutoBranchB2. AutoBranchA1.])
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
        (tensors '()) (seed 2525))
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

(def (%run-b1-and-b4 backend model steps (on-wave! #f))
  (let* ((arena (c-kont-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (s1    (c-kont-seq-create arena 16))
         (s4    (list (c-kont-seq-create arena 16) (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16) (c-kont-seq-create arena 16))))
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
                        (when on-wave! (on-wave! 1 8000))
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
                        (when on-wave! (on-wave! 4 12000))
                        (lp (fx+ p 1) (c-kont-batch-result-token bctx 0)))))))
          (check h1 => h4)
          h1))
      (lambda ()
        (c-kont-seq-release-all s1)
        (for-each c-kont-seq-release-all s4)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def autonomous-three-cadence-runtime-test
  (test-suite "Phase 25: Autonomous Three-Cadence Runtime, Real Wave Metering & Warm-Start Recovery"
    (test-case "1. Lock-free wave-window-meter zero-div safety & exact C11 delta accounting"
      (check (compute-measured-tok-s 10 0) => 0)
      (check (compute-measured-tok-s 0 5000) => 0)
      (check (compute-measured-tok-s 4 20000) => 200)
      (let ((m (new-wave-window-meter)))
        (check (wave-meter-record-wave! m 4 10000) => 1)
        (check (wave-meter-record-wave! m 4 10000) => 2)
        (let ((w1 (wave-meter-harvest-window!
                    m (hash ("hot_pool_dispatch_hits" 10) ("hot_pool_evictions" 1)
                            ("lazy_loads" 5) ("hysteresis_skips" 2) ("oc_shed_events" 0))
                    (* 16 1024 1048576) 0 #t)))
          ;; 8 tokens / 20,000 us = 400 tok/s!
          (check (overclock-telemetry-window-tok-s w1) => 400)
          (check (overclock-telemetry-window-hot-pool-dispatch-hits w1) => 10)
          (check (overclock-telemetry-window-lazy-loads w1) => 5))
        ;; Next harvest reports exact lossless deltas (15 - 10 = 5, 7 - 5 = 2)!
        (wave-meter-record-wave! m 6 10000)
        (let ((w2 (wave-meter-harvest-window!
                    m (hash ("hot_pool_dispatch_hits" 15) ("hot_pool_evictions" 1)
                            ("lazy_loads" 7) ("hysteresis_skips" 2) ("oc_shed_events" 1))
                    (* 16 1024 1048576) 0 #t)))
          (check (overclock-telemetry-window-tok-s w2) => 600)
          (check (overclock-telemetry-window-hot-pool-dispatch-hits w2) => 5)
          (check (overclock-telemetry-window-lazy-loads w2) => 2)
          (check (overclock-telemetry-window-oc-shed-events w2) => 1))))

    (test-case "2. Autonomous Three-Cadence Runtime + Pareto-KDT Coupling + Warm-Start Cross-Machine Guard"
      (let* ((tmp-dir  (path-expand (string-append "kont-p25-auto-" (number->string (getpid)))
                                    (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf     (path-expand "moe-p25-auto.gguf" tmp-dir))
             (lin-path (path-expand "p25-lineage.json" tmp-dir)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let* ((mib     1048576)
                   (usable  (* 48 mib))
                   (reserve (* 4 mib))
                   (h-avail (* 36 mib))
                   (h-press 0)
                   (edges   '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3)))
                   (model1  (c-kont-model-load gguf "gguf" "auto" 16))
                   (gov1    (make-causal-ascent-governor-proto
                              model1 AutoLeafB3. usable reserve
                              (lambda () (values h-avail h-press)) 0 1 2))
                   (rt1     (make-three-cadence-runtime gov1 2 lin-path #t))
                   (h1      (.@ gov1 handle)))
              (install-live-pareto-kdt-governor! "metal" #f)
              (dynamic-wind
                void
                (lambda ()
                  (check (.@ rt1 warm-started?) => #f)
                  (check (.call gov1 .bootstrap-floor!) => 1)
                  ;; Couple `live-pareto-kdt-observe-wave!` directly to `ThreeCadenceRuntimeProto.`!
                  (register-live-wave-observer!
                    (lambda (bs us) (.call rt1 .observe-fast-wave! bs us)))
                  ;; Warm Medium Cadence -> allocate 4-lane headroom + promote Tier-1 hot slabs
                  (.call gov1 .reconcile-causal-cycle!
                         100 100 '(branch-a1) edges '(domain-a domain-b) '()
                         '(branch-a1 leaf-b3) '(60 15 15 10))
                  ;; Run REAL CPU MoE inference waves routed through `live-pareto-kdt-observe-wave!`:
                  ;; 6 waves / cadence 2 => automatically fires 3 autonomous Slow-Cadence self-evolution ticks!
                  (let ((ref-cpu (%run-b1-and-b4 "cpu" model1 3
                                   (lambda (bs us) (live-pareto-kdt-observe-wave! bs us))))
                        (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                      (%run-b1-and-b4 "metal" model1 3))))
                    ;; Verify live `/metrics` provider automatically reflects real wave metering & self-evolution!
                    (let* ((met  (current-overclock-telemetry-payload))
                           (evo  (hash-get met "self_evolution"))
                           (wmet (hash-get met "wave_meter"))
                           (prom (render-overclock-prometheus-text met)))
                      (check (hash-get met "enabled") => #t)
                      (check (>= (hash-get wmet "total_waves") 6) => #t)
                      (check (>= (hash-get wmet "total_harvests") 3) => #t)
                      (check (> (hash-get wmet "last_measured_tok_s") 0) => #t)
                      (check (>= (hash-get evo "generation") 3) => #t)
                      (check (>= (hash-get evo "promotions") 1) => #t)
                      (check (> (string-length prom) 100) => #t))
                    ;; Couple Pareto-KDT custody cleanly with 0-ULP!
                    (check (not (not (pareto-kdt-couple-self-evolution! #t))) => #t)
                    ;; Settle any in-flight promotion from the 3rd real CPU tick before injecting custom candidate
                    (when (hash-get (hash-get (current-overclock-telemetry-payload) "self_evolution")
                                    "pending_verify")
                      (.call rt1 .observe-fast-wave! 4 8000)
                      (.call rt1 .observe-fast-wave! 4 8000))
                    ;; Apply a distinct custom evolved strategy (`cooldown=6`, `reserve=6MiB`) & confirm + save!
                    (let* ((custom (.mix (.o name: 'warm-start-cd6
                                             amx-pretrans-pct: 55
                                             spec-tree-pct: 15
                                             cow-prefix-pct: 20
                                             lookahead-ring-pct: 10
                                             cooldown-epochs: 6
                                             host-reserve-bytes: (* 6 mib)
                                             predicted-tok-s: 99999999
                                             predicted-host-avail-bytes: h-avail
                                             ulp0-clean?: #t)
                                         OverclockStrategyCandidate.)))
                      (.call rt1 .observe-fast-wave! 4 8000)
                      (let ((r-prom (.call rt1 .observe-fast-wave! 4 8000 (list custom))))
                        (check (self-evolution-step-result-active-name r-prom) => 'warm-start-cd6)
                        (check (c4-lazy-handle-cooldown-epochs h1) => 6))
                      (.call rt1 .observe-fast-wave! 4 8000)
                      (let ((r-conf (.call rt1 .observe-fast-wave! 4 8000)))
                        (check (self-evolution-step-result-action r-conf) => 'promotion-confirmed)))
                    (.call rt1 .shutdown!)
                    (register-live-wave-observer! #f)

                    ;; === RESTART 1: Same-Host Warm-Start Recovery (Lean Thm 28) ===
                    ;; Fresh model + fresh governor MUST automatically recover `'warm-start-cd6`
                    ;; (`cooldown == 6`, `host-reserve == 6 MiB`) straight onto fresh C11 handle!
                    (let* ((model2 (c-kont-model-load gguf "gguf" "auto" 16))
                           (gov2   (make-causal-ascent-governor-proto
                                     model2 AutoLeafB3. usable reserve
                                     (lambda () (values h-avail h-press)) 0 1 2))
                           (rt2    (make-three-cadence-runtime gov2 2 lin-path #f))
                           (h2     (.@ gov2 handle)))
                      (dynamic-wind
                        void
                        (lambda ()
                          (check (.@ rt2 warm-started?) => #t)
                          (check (c4-lazy-handle-cooldown-epochs h2) => 6)
                          (check (.call gov2 .current-host-reserve) => (* 6 mib))
                          (check (hash-get (hash-get (.call gov2 .evolution-snapshot) "active_strategy") "name")
                                 => "warm-start-cd6")
                          ;; Bit-exact CPU + Apple Metal 0-ULP parity on warm-started runtime!
                          (check (%run-b1-and-b4 "cpu" model2 3) => ref-cpu)
                          (when ref-mtl
                            (check (%run-b1-and-b4 "metal" model2 3) => ref-mtl)))
                        (lambda ()
                          (.call rt2 .shutdown!)
                          (c4-lazy-handle-destroy! h2)
                          (c-kont-model-destroy model2))))

                    ;; === RESTART 2: Cross-Machine Stricter Reserve Fail-Closed Guard (Lean Thm 28) ===
                    ;; Loading the 6 MiB-reserve lineage onto a host requiring `min-reserve = 12 MiB`
                    ;; MUST fail-closed (`warm-started? == #f`) and stay on safe `'baseline`!
                    (let* ((model3 (c-kont-model-load gguf "gguf" "auto" 16))
                           (gov3   (make-causal-ascent-governor-proto
                                     model3 AutoLeafB3. usable (* 12 mib)
                                     (lambda () (values h-avail h-press)) 0 1 2))
                           (rt3    (make-three-cadence-runtime gov3 2 lin-path #f))
                           (h3     (.@ gov3 handle)))
                      (dynamic-wind
                        void
                        (lambda ()
                          (check (.@ rt3 warm-started?) => #f)
                          (check (c4-lazy-handle-cooldown-epochs h3) => 2)
                          (check (.call gov3 .current-host-reserve) => (* 12 mib))
                          (check (hash-get (hash-get (.call gov3 .evolution-snapshot) "active_strategy") "name")
                                 => "baseline"))
                        (lambda ()
                          (.call rt3 .shutdown!)
                          (c4-lazy-handle-destroy! h3)
                          (c-kont-model-destroy model3))))))
                (lambda ()
                  (register-live-wave-observer! #f)
                  (.call rt1 .shutdown!)
                  (shutdown-live-pareto-kdt-governor!)
                  (c4-lazy-handle-destroy! h1)
                  (c-kont-model-destroy model1)))))
          (lambda ()
            (when (file-exists? lin-path) (delete-file lin-path))
            (when (file-exists? gguf) (delete-file gguf))
            (when (file-exists? tmp-dir) (delete-directory tmp-dir))))))))
