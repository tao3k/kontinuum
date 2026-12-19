;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 26 Integration Suite (`autonomous-cadence-orchestrator-test.ss`):
;;;   Proves the Open, Zero-Hardcoded Multi-Cadence, N-Lane, Pluggable-Mutator
;;;   & Pluggable-Guard Architecture end-to-end on real Apple Silicon hardware:
;;;   1. Open N-Lane Headroom Rebalancing & Pareto Evolution (Lean 4 Thm 29):
;;;      - Rebalances 2 lanes, 4 lanes, and 6 custom lanes (`kv-paged`,
;;;        `federated-slab`) summing strictly to 100% with byte conservation.
;;;      - Persists & warm-starts arbitrary 6-lane JSON lineages across restarts.
;;;   2. Pluggable `EvolutionMutatorProto.` + `RegressionGuardProto.` (Lean 4 Thm 30):
;;;      - Registers a custom mutator (`kv-slab-mutator`) reading open `extra-metrics`
;;;        (`"kv_miss_rate"`) with ZERO edits to core `self-evolution-loop.ss`.
;;;      - Registers a custom SLA guard (`p99-sla-guard`) reading `"p99_ms"` and
;;;        proves fail-closed rollback + taboo even when throughput & `0-ULP` pass!
;;;   3. Open N-Cadence Orchestrator (`CadenceOrchestratorProto.`) with 4+ Dynamic Stages:
;;;      - Dynamically registers a 3rd periodic stage & a 4th predicate-triggered stage
;;;        (`federated-shadow-observer`) alongside wave-meter and self-evolution.
;;;      - Drives real Apple Silicon CPU & Metal `B=1 == B=4` 0-ULP MoE waves through
;;;        `pareto-kdt-observe-wave!`, auto-evolves & updates `/metrics`, warm-starts
;;;        on same host, and rejects fail-closed across stricter machines (Lean Thm 28).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/test
        :std/os/pid
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/stratum-lazy-loader
        :tao3k/kontinuum/runtime/residency/host-load-balancer
        :tao3k/kontinuum/runtime/residency/cadence-orchestrator
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor)

(export autonomous-cadence-orchestrator-test)

(.def (OrchFloor. @ ResidencyStratum.)
  floor-strata: => (lambda (xs) (stratum-append-floor xs 'floor-e0 0 0 "gguf:l0e0")))
(.def (OrchBranchA1. @ OrchFloor.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-a1 0 1 "gguf:l0e1")))
(.def (OrchBranchB2. @ OrchFloor.)
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'branch-b2 0 2 "gguf:l0e2")))
(.def (OrchLeafB3. @ [OrchBranchB2. OrchBranchA1.])
  dynamic-strata: => (lambda (xs) (stratum-prepend-dynamic xs 'leaf-b3 0 3 "gguf:l0e3")))

;; Minimal valid GGUF v3 MoE model generator (`n_layers=2, n_experts=4, hidden=256, ffn=256`).
(def (%u32-le v)
  (let ((b (make-u8vector 4 0)))
    (u8vector-set! b 0 (bitwise-and v #xff))
    (u8vector-set! b 1 (bitwise-and (arithmetic-shift v -8) #xff))
    (u8vector-set! b 2 (bitwise-and (arithmetic-shift v -16) #xff))
    (u8vector-set! b 3 (bitwise-and (arithmetic-shift v -24) #xff))
    b))

(def (%u64-le v)
  (let ((b (make-u8vector 8 0)))
    (let lp ((i 0) (x v))
      (when (fx< i 8)
        (u8vector-set! b i (bitwise-and x #xff))
        (lp (fx+ i 1) (arithmetic-shift x -8))))
    b))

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
        (tensors '()) (seed 2626))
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
            '(("attn_norm.weight" (256) #t) ("ffn_norm.weight" (256) #t)
              ("attn_q.weight" (256 256) #f) ("attn_k.weight" (256 128) #f)
              ("attn_v.weight" (256 128) #f) ("attn_output.weight" (256 256) #f)
              ("ffn_gate_inp.weight" (256 4) #f)
              ("ffn_gate_exps.weight" (256 256 4) #f)
              ("ffn_up_exps.weight" (256 256 4) #f)
              ("ffn_down_exps.weight" (256 256 4) #f))))
        (lp (fx+ l 1))))
    (%write-gguf-v3! path kvs (reverse tensors))))

(def (%run-b1-and-b4 backend model steps (on-wave! #f))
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
        (emmu-seq-release-all! s1)
        (for-each emmu-seq-release-all! s4)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))))

(def (%sum-cdr alist)
  (let lp ((xs alist) (s 0))
    (if (null? xs) s (lp (cdr xs) (+ s (cdr (car xs)))))))

(def autonomous-cadence-orchestrator-test
  (test-suite "Phase 26: Open N-Cadence Orchestrator, N-Lane Rebalancing & Pluggable Mutators/Guards"
    (test-case "1. Arbitrary N-Lane Rebalancing (2, 4, 6 lanes) & Lean 4 Thm 29 Budget Conservation"
      (let ((l2 (rebalance-named-lanes '((amx-pretrans . 70) (kv-paged . 30))))
            (l4 (rebalance-named-lanes '((amx-pretrans . 50) (spec-tree . 20)
                                         (cow-prefix . 20) (lookahead-ring . 10))))
            (l6 (rebalance-named-lanes '((amx-pretrans . 30) (spec-tree . 10)
                                         (cow-prefix . 15) (lookahead-ring . 5)
                                         (kv-paged . 25) (federated-slab . 15)))))
        (check (length l2) => 2)
        (check (%sum-cdr l2) => 100)
        (check (lane-weights-valid? l2) => #t)
        (check (length l4) => 4)
        (check (%sum-cdr l4) => 100)
        (check (length l6) => 6)
        (check (%sum-cdr l6) => 100)
        (check (lane-weights-valid? l6) => #t)
        ;; Byte conservation for arbitrary room size (Lean 4 Theorem 29)
        (let* ((room  123456789)
               (alloc (let lp ((xs l6) (s 0))
                        (if (null? xs) s (lp (cdr xs) (+ s (quotient (* room (cdr (car xs))) 100)))))))
          (check (<= alloc room) => #t))
        ;; Invalid N-lane sum > 100 rejected fail-closed
        (check (lane-weights-valid? '((a . 60) (b . 50))) => #f)
        ;; Wave meter zero-div safety & exact delta accounting (Lean 4 Theorem 27)
        (check (compute-measured-tok-s 10 0) => 0)
        (check (compute-measured-tok-s 4 20000) => 200)))

    (test-case "2. Pluggable Mutator + Pluggable Regression Guard (Lean 4 Thm 30) & 6-Lane JSON Lineage"
      (let* ((tmp-dir  (path-expand (string-append "kont-p26-plug-" (number->string (getpid)))
                                    (or (getenv "TMPDIR" #f) "/tmp")))
             (lin6     (path-expand "p26-6lane-lineage.json" tmp-dir))
             (mib      1048576)
             (min-res  (* 4 mib))
             (init6    (.mix (.o name: 'init-6lane
                                 lane-weights: '((amx-pretrans . 30) (spec-tree . 10)
                                                 (cow-prefix . 15) (lookahead-ring . 5)
                                                 (kv-paged . 25) (federated-slab . 15))
                                 cooldown-epochs: 2
                                 host-reserve-bytes: min-res
                                 predicted-tok-s: 100
                                 predicted-host-avail-bytes: (* 32 mib)
                                 ulp0-clean?: #t)
                             OverclockStrategyCandidate.))
             ;; Custom mutator registered externally — ZERO edits to `self-evolution-loop.ss`!
             (kv-mut   (.mix (.o name: 'kv-miss-mutator
                                 .propose:
                                   (lambda (inc win min-r min-c extra add!)
                                     (let ((miss (and (hash-table? extra) (hash-get extra "kv_miss_rate"))))
                                       (when (and (integer? miss) (> miss 20))
                                         (let ((nlw (adjust-named-lane-weight
                                                      (strategy-lane-weights inc) 'kv-paged 25)))
                                           (add! 'custom-kv-boost nlw 3 min-r
                                                 (+ (max 1 (overclock-telemetry-window-tok-s win)) 50)
                                                 (overclock-telemetry-window-host-avail-bytes win)))))))
                             EvolutionMutatorProto.))
             ;; Custom SLA guard registered externally — rejects if custom `"p99_ms" > 40` (Lean Thm 30)!
             (sla-grd  (.mix (.o name: 'p99-sla-guard
                                 .allow?:
                                   (lambda (_win _base extra)
                                     (let ((p99 (and (hash-table? extra) (hash-get extra "p99_ms"))))
                                       (or (not (integer? p99)) (<= p99 40)))))
                             RegressionGuardProto.))
             (ctrl     (new-self-evolution-controller init6 min-res 1 '() '())))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (self-evolution-register-mutator! ctrl kv-mut)
            (self-evolution-register-guard! ctrl sla-grd)
            (let* ((w-ok  (make-overclock-telemetry-window 200 10 0 1 0 0 (* 32 mib) 0 #t))
                   (m-hi  (hash ("kv_miss_rate" 35) ("p99_ms" 22)))
                   (r1    (self-evolution-step! ctrl w-ok '() #f m-hi)))
              ;; Custom mutator synthesized & promoted 6-lane `'custom-kv-boost`!
              (check (self-evolution-step-result-action r1) => 'pareto-promoted)
              (check (self-evolution-step-result-active-name r1) => 'custom-kv-boost)
              (check (length (strategy-lane-weights (self-evolution-step-result-active-strategy r1))) => 6)
              ;; Now throughput IMPROVES (250 >= 200) & 0-ULP is clean, BUT custom `"p99_ms"` breaches SLA (85 > 40)!
              ;; Pluggable guard MUST trigger fail-closed rollback + taboo (Lean Thm 30)!
              (let* ((w-fast (make-overclock-telemetry-window 250 12 0 1 0 0 (* 32 mib) 0 #t))
                     (m-bad  (hash ("kv_miss_rate" 10) ("p99_ms" 85)))
                     (r2     (self-evolution-step! ctrl w-fast '() #f m-bad)))
                (check (self-evolution-step-result-action r2) => 'regression-rollback)
                (check (self-evolution-step-result-rolled-back? r2) => #t)
                (check (self-evolution-step-result-active-name r2) => 'init-6lane)
                (check (self-evolution-step-result-taboo-count r2) => 1))
              ;; Save 6-lane lineage & restore into a fresh controller — ALL 6 lanes survive round-trip!
              (self-evolution-save-lineage! ctrl lin6)
              (let ((ctrl2 (new-self-evolution-controller OverclockStrategyCandidate. min-res 1)))
                (check (self-evolution-restore-lineage! ctrl2 lin6 #f) => #t)
                (let* ((sn  (self-evolution-controller-snapshot ctrl2))
                       (lwh (hash-get (hash-get sn "active_strategy") "lane_weights")))
                  (check (hash-length lwh) => 6)
                  (check (hash-get lwh "kv-paged") => 25)
                  (check (hash-get lwh "federated-slab") => 15)
                  (check (member "custom-kv-boost" (hash-get sn "taboo_strategies")) ? pair?)))))
          (lambda ()
            (with-catch void (lambda () (when (file-exists? lin6) (delete-file lin6))))
            (with-catch void (lambda () (delete-directory tmp-dir)))))))

    (test-case "3. Open N-Cadence Orchestrator (4 Dynamic Stages) + Real CPU/Metal 0-ULP + Warm-Start"
      (let* ((tmp-dir  (path-expand (string-append "kont-p26-orch-" (number->string (getpid)))
                                    (or (getenv "TMPDIR" #f) "/tmp")))
             (gguf     (path-expand "moe-p26-orch.gguf" tmp-dir))
             (lin-path (path-expand "p26-lineage.json" tmp-dir)))
        (create-directory* tmp-dir)
        (dynamic-wind
          void
          (lambda ()
            (%write-moe-gguf! gguf)
            (let* ((mib      1048576)
                   (usable   (* 48 mib))
                   (reserve  (* 4 mib))
                   (h-avail  (* 36 mib))
                   (h-press  0)
                   (edges    '((domain-a . branch-a1) (domain-b . branch-b2) (branch-b2 . leaf-b3)))
                   (model1   (c-kont-model-load gguf "gguf" "auto" 16))
                   (gov1     (make-causal-ascent-governor-proto
                               model1 OrchLeafB3. usable reserve
                               (lambda () (values h-avail h-press)) 0 1 2))
                   ;; Start with default 2 stages (`wave-meter`, `self-evolution`)...
                   (orch1    (make-default-cadence-orchestrator gov1 2 lin-path #t))
                   (h1       (.@ gov1 handle))
                   (s3-cnt   (box 0))
                   (s4-cnt   (box 0))
                   ;; ...and dynamically register a 3rd periodic stage & 4th predicate-triggered stage!
                   (stage3   (.mix (.o name: 'periodic-audit
                                       trigger-every: 3
                                       .on-fire!: (lambda (_ctx) (set-box! s3-cnt (+ 1 (unbox s3-cnt))) (unbox s3-cnt))
                                       .snapshot: (lambda () (hash ("fires" (unbox s3-cnt)))))
                                   CadenceStageProto.))
                   (stage4   (.mix (.o name: 'federated-shadow-observer
                                       trigger-every: 0
                                       should-fire?:
                                         (lambda (ctx _seq)
                                           (let ((tok (and (hash-table? ctx) (hash-get ctx "tokens_decoded"))))
                                             (and (integer? tok) (>= tok 4))))
                                       .on-fire!: (lambda (_ctx) (set-box! s4-cnt (+ 1 (unbox s4-cnt))) (unbox s4-cnt))
                                       .snapshot: (lambda () (hash ("shadow_events" (unbox s4-cnt)))))
                                   CadenceStageProto.)))
              (install-pareto-kdt-governor! "metal" #f)
              (dynamic-wind
                void
                (lambda ()
                  (.call orch1 .register-stage! stage3)
                  (.call orch1 .register-stage! stage4)
                  (check (length (.call orch1 .stage-names)) => 4)
                  (check (.call gov1 .bootstrap-floor!) => 1)
                  (register-wave-observer!
                    (lambda (bs us) (.call orch1 .observe-wave! bs us)))
                  ;; Register open physical `kv-paged` DRAM KV Pool Lane Actuator onto `gov1`!
                  (let* ((kv-blk-b (c-kont-model-kv-block-bytes model1))
                         (kv-arena (emmu-arena-create 16 kv-blk-b))
                         (kv-act   (make-kv-dram-lane-actuator kv-arena kv-blk-b 4 512 'kv-paged)))
                    (.call gov1 .register-lane-actuator! kv-act)
                    ;; Named 6-lane reconciliation binds slots 4 (`kv-paged`) & 5 (`federated-slab`) physically in C11
                    ;; AND directly actuates `kv-arena`'s physical DRAM pool cap (`c-kont-arena-set-dram-pool-config`)!
                    (let* ((r-rec (.call gov1 .reconcile-causal-cycle!
                                         100 100 '(branch-a1) edges '(domain-a domain-b) '()
                                         '(branch-a1 leaf-b3)
                                         '((amx-pretrans . 40) (spec-tree . 15) (cow-prefix . 15)
                                           (lookahead-ring . 10) (kv-paged . 10) (federated-slab . 10))))
                           (lmap  (hash-get r-rec "c11_lane_bytes_map"))
                           (amap  (hash-get r-rec "lane_actuators_applied"))
                           (kcap  (hash-get amap "kv-paged")))
                      (check (hash-get r-rec "c11_active_lanes") => 6)
                      (check (c4-lazy-handle-active-oc-lanes h1) => 6)
                      (check (> (hash-get lmap "kv-paged") 0) => #t)
                      (check (> (hash-get lmap "federated-slab") 0) => #t)
                      (check (c4-lazy-handle-oc-lane-bytes h1 4) => (hash-get lmap "kv-paged"))
                      (check (c4-lazy-handle-oc-lane-bytes h1 5) => (hash-get lmap "federated-slab"))
                      (check (> kcap 4) => #t)
                      (check (<= kcap 512) => #t)
                      ;; Verify non-truncation bound explicitly (Lean 4 Theorem 6)
                      (check (compute-safe-kv-dram-cap-blocks 0 kv-blk-b 4 512 12) => 12)
                      (check (compute-safe-kv-dram-cap-blocks 0 0 4 512 2) => 4))
                    (emmu-arena-destroy! kv-arena))
                  ;; Drive REAL CPU & Metal B=1/B=4 0-ULP waves through `pareto-kdt-observe-wave!`
                  (let ((ref-cpu (%run-b1-and-b4 "cpu" model1 3
                                   (lambda (bs us) (pareto-kdt-observe-wave! bs us))))
                        (ref-mtl (and (fx= (c-kont-metal-available) 1)
                                      (%run-b1-and-b4 "metal" model1 3))))
                    (check (unbox s3-cnt) => 2) ;; 6 waves / every 3 = 2 fires
                    (check (unbox s4-cnt) => 3) ;; 3 B=4 waves fired predicate stage4
                    (let* ((met  (current-overclock-telemetry-payload))
                           (sts  (hash-get met "stages"))
                           (evo  (hash-get met "self_evolution"))
                           (prom (render-overclock-prometheus-text met)))
                      (check (hash-get met "enabled") => #t)
                      (check (hash-get met "stage_count") => 4)
                      (check (hash-length sts) => 4)
                      (check (>= (hash-get evo "generation") 3) => #t)
                      (check (> (string-length prom) 100) => #t))
                    (check (not (not (pareto-kdt-couple-self-evolution! #t))) => #t)
                    ;; Settle pending promotion if any, then promote & confirm custom N-lane strategy
                    (when (hash-get (hash-get (current-overclock-telemetry-payload) "self_evolution")
                                    "pending_verify")
                      (.call orch1 .observe-wave! 4 8000)
                      (.call orch1 .observe-wave! 4 8000))
                    (let ((custom (.mix (.o name: 'warm-5lane-cd6
                                            lane-weights: '((amx-pretrans . 45) (spec-tree . 15)
                                                            (cow-prefix . 15) (lookahead-ring . 10)
                                                            (kv-paged . 15))
                                            cooldown-epochs: 6
                                            host-reserve-bytes: (* 6 mib)
                                            predicted-tok-s: 99999999
                                            predicted-host-avail-bytes: h-avail
                                            ulp0-clean?: #t)
                                        OverclockStrategyCandidate.)))
                      (.call orch1 .observe-wave! 4 8000)
                      (let* ((fired (.call orch1 .observe-wave! 4 8000 (list custom)))
                             (r-p   (cdr (assq 'self-evolution fired))))
                        (check (self-evolution-step-result-active-name r-p) => 'warm-5lane-cd6)
                        (check (c4-lazy-handle-cooldown-epochs h1) => 6))
                      (.call orch1 .observe-wave! 4 8000)
                      (let* ((fired2 (.call orch1 .observe-wave! 4 8000))
                             (r-c    (cdr (assq 'self-evolution fired2))))
                        (check (self-evolution-step-result-action r-c) => 'promotion-confirmed)))
                    (.call orch1 .shutdown!)
                    (register-wave-observer! #f)

                    ;; Same-host warm-start recovers 5-lane strategy & `cooldown == 6`
                    (let* ((model2 (c-kont-model-load gguf "gguf" "auto" 16))
                           (gov2   (make-causal-ascent-governor-proto
                                     model2 OrchLeafB3. usable reserve
                                     (lambda () (values h-avail h-press)) 0 1 2))
                           (orch2  (make-default-cadence-orchestrator gov2 2 lin-path #f))
                           (h2     (.@ gov2 handle)))
                      (dynamic-wind
                        void
                        (lambda ()
                          (check (.@ (.call orch2 .find-stage 'self-evolution) warm-started?) => #t)
                          (check (c4-lazy-handle-cooldown-epochs h2) => 6)
                          (check (.call gov2 .current-host-reserve) => (* 6 mib))
                          (check (hash-length (hash-get (hash-get (.call gov2 .evolution-snapshot) "active_strategy")
                                                        "lane_weights")) => 5)
                          (check (%run-b1-and-b4 "cpu" model2 3) => ref-cpu)
                          (when (fx= (c-kont-metal-available) 1)
                            (check (%run-b1-and-b4 "metal" model2 3) => ref-mtl)))
                        (lambda ()
                          (.call orch2 .shutdown!)
                          (c4-lazy-handle-destroy! h2)
                          (c-kont-model-destroy model2))))

                    ;; Cross-machine stricter reserve (`12 MiB > 6 MiB`) rejects fail-closed (Lean Thm 28)
                    (let* ((model3 (c-kont-model-load gguf "gguf" "auto" 16))
                           (gov3   (make-causal-ascent-governor-proto
                                     model3 OrchLeafB3. usable (* 12 mib)
                                     (lambda () (values h-avail h-press)) 0 1 2))
                           (orch3  (make-default-cadence-orchestrator gov3 2 lin-path #f))
                           (h3     (.@ gov3 handle)))
                      (dynamic-wind
                        void
                        (lambda ()
                          (check (.@ (.call orch3 .find-stage 'self-evolution) warm-started?) => #f)
                          (check (c4-lazy-handle-cooldown-epochs h3) => 2)
                          (check (.call gov3 .current-host-reserve) => (* 12 mib)))
                        (lambda ()
                          (.call orch3 .shutdown!)
                          (c4-lazy-handle-destroy! h3)
                          (c-kont-model-destroy model3))))))
                (lambda ()
                  (register-wave-observer! #f)
                  (shutdown-pareto-kdt-governor!)
                  (.call orch1 .shutdown!)
                  (c4-lazy-handle-destroy! h1)
                  (c-kont-model-destroy model1)))))
          (lambda ()
            (with-catch void (lambda () (when (file-exists? lin-path) (delete-file lin-path))))
            (with-catch void (lambda () (when (file-exists? gguf) (delete-file gguf))))
            (with-catch void (lambda () (delete-directory tmp-dir))))))

    (test-case "Cadence orchestrator isolates stage shutdown faults, tracks atomic faults, and handles SMP snapshot/dispatch races"
      (reset-cadence-orchestrator-fault-count!)
      (let* ((before       (cadence-orchestrator-fault-count))
             (healthy-down (make-atomic-fxbox 0))
             (st-ok (.mix (.o name: 'healthy-stage
                              trigger-every: 1
                              .on-fire!: (lambda (_ctx) 'ok)
                              .snapshot: (lambda () (hash ("ok" #t)))
                              .shutdown!: (lambda ()
                                            (atomic-fxbox-fetch-add! healthy-down 1 (memory-order acquire-release))
                                            (void)))
                          CadenceStageProto.))
             (st-bad (.mix (.o name: 'faulting-stage
                               trigger-every: 1
                               .on-fire!: (lambda (_ctx) 'ok)
                               .snapshot: (lambda () (hash ("ok" #t)))
                               .shutdown!: (lambda () (error "injected-cadence-stage-shutdown-fault")))
                           CadenceStageProto.))
             (orch (make-cadence-orchestrator #f (list st-ok st-bad) #f))
             (ctrl (make-adaptive-cadence-controller 2 16)))
        ;; 8 concurrent SMP threads hammering `.observe-wave!`, `.telemetry-snapshot`, and adaptive cadence
        (let ((threads
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 8)
                   acc
                   (lp (fx+ i 1)
                       (cons (spawn
                               (lambda ()
                                 (let lp2 ((j 0))
                                   (when (fx< j 25)
                                     (.call orch .observe-wave! 4 5000)
                                     (let ((sn (.call orch .telemetry-snapshot)))
                                       (unless (and (hash-table? sn) (fx= (hash-get sn "stage_count") 2))
                                         (error "torn cadence snapshot" sn)))
                                     (.call ctrl .should-fire? #f (fx+ j 1))
                                     (lp2 (fx+ j 1))))))
                             acc))))))
          (for-each thread-join! threads))
        ;; Shutdown reverses stages: st-bad faults first, yet st-ok MUST still run and fault count increments +1
        (.call orch .shutdown!)
        (check (atomic-fxbox-ref healthy-down (memory-order acquire)) => 1)
        (check (cadence-orchestrator-fault-count) => (fx+ before 1))
        (let ((sn (.call orch .telemetry-snapshot)))
          (check (hash-get sn "orchestrator_faults") => (fx+ before 1))))))))
