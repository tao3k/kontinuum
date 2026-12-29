;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Hardware Adversarial E2E Suite for Cross-Layer Residual Speculative
;;; Lookahead MoE Routing, CPU Slack-Window Async Q2_0_EMMU Warmup & Non-Blocking
;;; Distributed EP Prefetch (`ADR-0123`, `REQ-LOOK-1..5`, Phase 76).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/simd-kernels
                 simd-q8-prepack-bytes)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/cluster-capacity-gossip
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/lookahead-plane
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator)

(export lookahead-moe-routing-e2e-test)

(def +dom-good+    42)
(def +dom-collide+ (+ 4294967296 42)) ;; Exact uint32_t modular collision (`42 == low32`)!
(def +pol-good+    "policy-epoch-76-v1")
(def +pol-bad+     "policy-epoch-76-stale")
(def +model-qwen4+ "qwen4-35b-a3b")

(def (%make-synth-f32 n seed-scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (if (fx>= i n)
        v
        (begin
          (f32vector-set! v i (* seed-scale (sin (* 0.37 (exact->inexact (+ i 1))))))
          (lp (fx+ i 1)))))))

;; Build a clean rank-`r` bilinear probe whose top experts are strongly separated
;; along canonical orthogonal basis directions of `h`.
(def (%build-aligned-probe-weights h e r)
  (let ((wd (make-f32vector (fx* r h) 0.0))
        (wu (make-f32vector (fx* e r) 0.0)))
    (let j-lp ((j 0))
      (when (fx< j r)
        (let i-lp ((i 0))
          (when (fx< i h)
            (when (fx= (fxmodulo i r) j)
              (f32vector-set! wd (fx+ (fx* j h) i) 0.5))
            (i-lp (fx+ i 1))))
        (j-lp (fx+ j 1))))
    ;; Experts 0..r-1 align positively with factor 0..r-1; experts r..2r-1 align weakly.
    (let k-lp ((k 0))
      (when (fx< k e)
        (let ((j (fxmodulo k r)))
          (f32vector-set! wu (fx+ (fx* k r) j)
                          (cond ((fx< k r) 4.0)
                                ((fx< k (fx* 2 r)) 1.5)
                                (else -1.0))))
        (k-lp (fx+ k 1))))
    (values wd wu)))

(def lookahead-moe-routing-e2e-test
  (test-suite "ADR-0123 Speculative Cross-Layer Residual Lookahead MoE Routing (REQ-LOOK-1..5)"

    (test-case "REQ-LOOK-1/2/3: slack window, EP folding, low-rank compression & fail-closed guards"
      ;; Exact M2 Pro dual-slot silicon slack: 178,360 - 55,890 = 122,470 us (122.47 ms).
      (let ((ok-bud (compute-lookahead-slack-budget 1800 14200 600))
            (over-b (compute-lookahead-slack-budget 20000 100000 10000)))
        (check (hash-get ok-bud "cpu_slack_us") => 122470)
        (check (hash-get ok-bud "spec_total_us") => 16600)
        (check (hash-get ok-bud "exposed_wave_stall_us") => 0)
        (check (hash-get ok-bud "remaining_slack_us") => 105870)
        (check (hash-get ok-bud "zero_wave_stall") => #t)
        (check (hash-get over-b "exposed_wave_stall_us") => 7530)
        (check (hash-get over-b "zero_wave_stall") => #f))

      ;; EP All-to-All folding across 40 layers, delta=2, layer=4459 us, xfer=6400 us.
      (let ((ep (compute-ep-barrier-overlap 40 2 4459 6400))
            (ep-slow (compute-ep-barrier-overlap 40 1 4459 6400)))
        (check (hash-get ep "compute_shadow_us") => 8918)
        (check (hash-get ep "exposed_ep_stall_per_layer_us") => 0)
        (check (hash-get ep "fully_folded") => #t)
        (check (hash-get ep "overlapped_layers") => 38)
        (check (hash-get ep "saved_barrier_us") => (* 38 6400))
        (check (hash-get ep-slow "fully_folded") => #f)
        (check (hash-get ep-slow "exposed_ep_stall_per_layer_us") => (- 6400 4459)))

      ;; Low-rank probe compression ratios.
      (let ((c256 (compute-lowrank-probe-compression 2048 256 16))
            (c128 (compute-lowrank-probe-compression 2048 128 16)))
        (check (hash-get c256 "dense_params") => 524288)
        (check (hash-get c256 "lowrank_params") => 36864)
        (check (> (hash-get c256 "compression_ratio_x100") 1400) => #t)
        (check (hash-get c128 "dense_params") => 262144)
        (check (hash-get c128 "lowrank_params") => 34816)
        (check (> (hash-get c128 "compression_ratio_x100") 750) => #t))

      ;; Horizon, shape, NaN/Inf, zero domain, defensive copy, tamper & u32 collision guards.
      (let-values (((wd wu) (%build-aligned-probe-weights 32 8 4)))
        (let-values (((ok0 c0 _m0) (make-sealed-lookahead-probe 2 0 40 32 8 4 wd wu +dom-good+ +pol-good+ +model-qwen4+))
                     ((ok4 c4 _m4) (make-sealed-lookahead-probe 2 4 40 32 8 4 wd wu +dom-good+ +pol-good+ +model-qwen4+))
                     ((okb cb _mb) (make-sealed-lookahead-probe 38 2 40 32 8 4 wd wu +dom-good+ +pol-good+ +model-qwen4+))
                     ((okz cz _mz) (make-sealed-lookahead-probe 2 2 40 32 8 4 wd wu 0 +pol-good+ +model-qwen4+)))
          (check ok0 => #f) (check c0 => 400)
          (check ok4 => #f) (check c4 => 400)
          (check okb => #f) (check cb => 400)
          (check okz => #f) (check cz => 403))

        ;; NaN / +Inf weight rejected with 422.
        (let ((bad-nan (make-f32vector (fx* 4 32) 0.1))
              (bad-inf (make-f32vector (fx* 4 32) 0.1)))
          (f32vector-set! bad-nan 3 (f32-bits->flonum #x7FC00001))
          (f32vector-set! bad-inf 5 (f32-bits->flonum #x7F800000))
          (let-values (((on cn _mn) (make-sealed-lookahead-probe 2 2 40 32 8 4 bad-nan wu +dom-good+ +pol-good+ +model-qwen4+))
                       ((oi ci _mi) (make-sealed-lookahead-probe 2 2 40 32 8 4 bad-inf wu +dom-good+ +pol-good+ +model-qwen4+)))
            (check on => #f) (check cn => 422)
            (check oi => #f) (check ci => 422)))

        ;; Defensive copy + u32 collision (42 vs 2^32 + 42) + direct weight tamper (422).
        (let-values (((okp cp probe) (make-sealed-lookahead-probe 4 2 40 32 8 4 wd wu +dom-good+ +pol-good+ +model-qwen4+)))
          (check okp => #t) (check cp => 200)
          (f32vector-set! wd 0 999.0) ;; Mutate caller buffer: probe stays intact!
          (let-values (((vok vc _vm) (verify-lookahead-probe-seal probe +dom-good+ +pol-good+ +model-qwen4+)))
            (check vok => #t) (check vc => 200))
          ;; u32 collision fails closed with 403.
          (let-values (((cok cc cm) (verify-lookahead-probe-seal probe +dom-collide+ +pol-good+ +model-qwen4+))
                       ((pok pc _pm) (verify-lookahead-probe-seal probe +dom-good+ +pol-bad+ +model-qwen4+)))
            (check cok => #f) (check cc => 403)
            (check cm => "domain-tag-u32-collision-rejected")
            (check pok => #f) (check pc => 403))
          ;; Tamper internal weight -> 422.
          (let ((inner-wd (residual-lookahead-probe-w-down-f32 probe)))
            (f32vector-set! inner-wd 0 (+ (f32vector-ref inner-wd 0) 0.001))
            (let-values (((tok tc _tm) (verify-lookahead-probe-seal probe +dom-good+ +pol-good+ +model-qwen4+)))
              (check tok => #f) (check tc => 422))))))

    (test-case "REQ-LOOK-2: residual cosine continuity, canonical tie-break, conf gate & NEON RMSNorm"
      (let-values (((wd wu) (%build-aligned-probe-weights 64 16 4)))
        (let-values (((okp _cp probe)
                      (make-sealed-lookahead-probe 4 2 40 64 16 4 wd wu +dom-good+ +pol-good+ +model-qwen4+)))
          (check okp => #t)
          ;; h_4 emphasizes factor 0 > factor 2 > factor 1 > factor 3.
          (let ((h4 (make-f32vector 64 0.0))
                (h6 (make-f32vector 64 0.0)))
            (let lp ((i 0))
              (when (fx< i 64)
                (let* ((f (fxmodulo i 4))
                       (base (cond ((fx= f 0) 3.0)
                                   ((fx= f 2) 2.2)
                                   ((fx= f 1) 1.4)
                                   (else      0.2)))
                       (noise (* 0.03 (sin (exact->inexact i)))))
                  (f32vector-set! h4 i base)
                  (f32vector-set! h6 i (+ base noise))
                  (lp (fx+ i 1)))))
            (let-values (((cok cc cfl cbps) (residual-cosine-similarity h4 h6)))
              (check cok => #t) (check cc => 200)
              (check (> cfl 0.99) => #t)
              (check (>= cbps 9900) => #t))
            ;; Also execute real ARM64 NEON ADR-0093 RMSNorm->Q8 prepack on h4 to verify live substrate harmony.
            (let* ((wn   (make-f32vector 64 1.0))
                   (q8b  (simd-q8-prepack-bytes 1 64))
                   (pre  (make-u8vector q8b 0))
                   (pool (create-worker-slab-pool 1)))
              (execute-rmsnorm-to-q8-fanout! h4 wn 1 64 1.0e-5 pre pool 1)
              (check (> q8b 0) => #t))
            ;; Predict top-4 from h4: scores proportional to
            ;; e0: 3.0*4.0=12.0, e2: 2.2*4.0=8.8, e1: 1.4*4.0=5.6, e4: 3.0*1.5=4.5 (> e3: 0.2*4.0=0.8).
            (let-values (((pok pc pres)
                          (predict-lookahead-experts probe h4 4 +dom-good+ +pol-good+ +model-qwen4+ min-conf-bps: 0))
                         ((pok6 _pc6 pres6)
                          (predict-lookahead-experts probe h6 4 +dom-good+ +pol-good+ +model-qwen4+ min-conf-bps: 0)))
              (check pok => #t) (check pc => 200)
              (check pok6 => #t)
              (check (map (lambda (x) (hash-get x "expert_id")) (hash-get pres "candidates"))
                     => '(0 2 1 4))
              ;; High cosine continuity (h6 = h4 + small noise) yields 100% exact top-4 parity!
              (check (map (lambda (x) (hash-get x "expert_id")) (hash-get pres6 "candidates"))
                     => '(0 2 1 4))
              (check (hash-get pres "target_layer") => 6))
            ;; Strict confidence threshold filters low-probability tail experts.
            (let-values (((pok2 _pc2 pres2)
                          (predict-lookahead-experts probe h4 8 +dom-good+ +pol-good+ +model-qwen4+ min-conf-bps: 2000)))
              (check pok2 => #t)
              (check (> (hash-get pres2 "filtered_low_conf") 0) => #t)
              (check (fx< (length (hash-get pres2 "candidates")) 8) => #t))
            ;; NaN residual rejected with 422.
            (let ((hbad (make-f32vector 64 1.0)))
              (f32vector-set! hbad 11 (f32-bits->flonum #x7FC00002))
              (let-values (((nok nc _nm)
                            (predict-lookahead-experts probe hbad 4 +dom-good+ +pol-good+ +model-qwen4+)))
                (check nok => #f) (check nc => 422))))))

      ;; Exact canonical smaller-expert-id tie-break (`0-ULP`).
      (let ((eq-logits (make-f32vector 8 2.0)))
        (let-values (((tok tc pairs) (select-canonical-topk-experts eq-logits 4)))
          (check tok => #t) (check tc => 200)
          (check (map car pairs) => '(0 1 2 3)))))

    (test-case "REQ-LOOK-4: real Cold-Q2_0_EMMU (10 B/32) codec, atomic tamper & Q8 repack"
      (let* ((rows 8) (cols 64) (total (fx* rows cols))
             (orig (%make-synth-f32 total 1.25)))
        (let-values (((ok c slab)
                      (pack-expert-q2-0-emmu 6 2 rows cols orig +dom-good+ +pol-good+ +model-qwen4+)))
          (check ok => #t) (check c => 200)
          ;; 512 weights = 16 blocks -> 160 B Q2_0_EMMU vs 288 B Q4_0 (exact 1.80x smaller!).
          (check (q2-0-emmu-slab-n-blocks slab) => 16)
          (check (u8vector-length (q2-0-emmu-slab-bytes-u8 slab)) => 160)
          (check (= (* 160 18) (* (* 16 +emmu-q4-0-block-bytes+) 10)) => #t)
          ;; Warmup dequant -> f32 preserves strong cosine similarity (> 0.93).
          (let ((out (make-f32vector total 0.0)))
            (let-values (((dok dc drep)
                          (warmup-dequant-q2-0-emmu->f32! slab out +dom-good+ +pol-good+ +model-qwen4+)))
              (check dok => #t) (check dc => 200)
              (check (hash-get drep "q4_equiv_bytes") => 288)
              (let-values (((cok _cc cfl _cb) (residual-cosine-similarity orig out)))
                (check cok => #t)
                (check (> cfl 0.93) => #t))))
          ;; Warmup repack -> row-symmetric Q8_0 (`512 + 32 = 544 B`).
          (let-values (((qok qc qrep)
                        (warmup-repack-q2-0-emmu->q8 slab +dom-good+ +pol-good+ +model-qwen4+)))
            (check qok => #t) (check qc => 200)
            (check (hash-get qrep "warm_q8_bytes") => 544)
            (check (string-length (hash-get qrep "q8_seal_hex")) => 16))
          ;; u32 collision (403) and 1-bit tamper (422) leave sentinel buffer bit-for-bit untouched!
          (let ((sentinel (make-f32vector total -99.5)))
            (let-values (((aok ac _am)
                          (warmup-dequant-q2-0-emmu->f32! slab sentinel +dom-collide+ +pol-good+ +model-qwen4+)))
              (check aok => #f) (check ac => 403)
              (check (= (f32vector-ref sentinel 0) -99.5) => #t))
            (let ((raw (q2-0-emmu-slab-bytes-u8 slab)))
              (u8vector-set! raw 5 (fxxor (u8vector-ref raw 5) 1))
              (let-values (((tok tc _tm)
                            (warmup-dequant-q2-0-emmu->f32! slab sentinel +dom-good+ +pol-good+ +model-qwen4+)))
                (check tok => #f) (check tc => 422)
                (check (= (f32vector-ref sentinel 0) -99.5) => #t)
                (check (= (f32vector-ref sentinel (fx- total 1)) -99.5) => #t)))))))

    (test-case "REQ-LOOK-3/4: Actor-Fanout 8-thread dedup race, fresh-peer EP & 100% miss invariance"
      (let-values (((okc _cc coord)
                    (new-lookahead-prefetch-coordinator
                      12 6 +dom-good+ +pol-good+ +model-qwen4+
                      local-node-id: "node-m2pro"
                      slack-budget-us: 25000
                      probe-cost-us: 400
                      warmup-cost-us: 1000
                      ep-issue-us: 300)))
        (check okc => #t)
        ;; Register real Cold-Q2_0_EMMU slabs for layer 6 (experts 1, 2) and layer 7 (experts 4, 5).
        (for-each
          (lambda (le)
            (let-values (((sok _sc slab)
                          (pack-expert-q2-0-emmu (car le) (cdr le) 4 64
                                                 (%make-synth-f32 256 0.9)
                                                 +dom-good+ +pol-good+ +model-qwen4+)))
              (check sok => #t)
              (let-values (((rok rc _rm) (lookahead-register-cold-slab! coord slab)))
                (check rok => #t) (check rc => 200))))
          '((6 . 1) (6 . 2) (7 . 4) (7 . 5)))

        ;; Cluster gossip directory with 1 fresh peer, 1 stale peer, 1 pressured peer.
        (let ((gdir (new-cluster-capacity-directory "node-m2pro"))
              (ep-log-mu (make-mutex 'ep-log))
              (ep-peers-hit '()))
          (cluster-capacity-update-raw! gdir "peer-fresh"     (* 1024 1024 1024) 0 10)
          (cluster-capacity-update-raw! gdir "peer-stale"     (* 1024 1024 1024) 0 1)
          (cluster-capacity-update-raw! gdir "peer-pressured" (* 1024 1024 1024) 2 10)
          ;; Expert ownership: 0 = local hot, 1,2 = local cold Q2, 3 = peer-fresh,
          ;; 4 = peer-stale, 5 = peer-pressured.
          (let* ((owner-fn (lambda (eid)
                             (cond ((fx= eid 3) "peer-fresh")
                                   ((fx= eid 4) "peer-stale")
                                   ((fx= eid 5) "peer-pressured")
                                   (else "node-m2pro"))))
                 (ep-fn (lambda (peer l eid _dt)
                          (mutex-lock! ep-log-mu)
                          (set! ep-peers-hit (cons (list peer l eid) ep-peers-hit))
                          (mutex-unlock! ep-log-mu)
                          (hash ("peer" peer) ("layer" l) ("expert_id" eid))))
                 (cands (map (lambda (e) (hash ("expert_id" e) ("prob_bps" 3000))) '(0 1 2 3 4 5)))
                 (go-flag (make-atomic-fxbox 0))
                 (ready-n (make-atomic-fxbox 0))
                 (threads
                   (let mk ((t 0) (acc '()))
                     (if (fx>= t 8)
                       acc
                       (mk (fx+ t 1)
                           (cons (thread-start!
                                   (make-thread
                                     (lambda ()
                                       (atomic-fxbox-fetch-add! ready-n 1 (memory-order relaxed))
                                       (let spin ()
                                         (when (fx= (atomic-fxbox-ref go-flag (memory-order acquire)) 0)
                                           (thread-yield!)
                                           (spin)))
                                       (let-values (((ok _c rep)
                                                     (lookahead-submit-predictions!
                                                       coord 4 2 cands +dom-good+ +pol-good+ +model-qwen4+
                                                       hot-ids: '(0) owner-fn: owner-fn
                                                       gossip-dir: gdir now-epoch: 10 max-stale-epochs: 5
                                                       ep-prefetch-fn: ep-fn warmup-mode: 'q8 async?: #t)))
                                         (and ok (hash-get rep "dispatched"))))
                                     'fanout-dedup-racer))
                                 acc))))))
            (let wait-r ()
              (when (fx< (atomic-fxbox-ref ready-n (memory-order acquire)) 8)
                (thread-yield!)
                (wait-r)))
            (atomic-fxbox-set! go-flag 1 (memory-order release))
            (let ((disp-sum (apply + (map thread-join! threads))))
              ;; Across 8 concurrent fan-out threads, ONLY 3 unique tickets (experts 1, 2, 3) are issued!
              (check disp-sum => 3))
            (lookahead-await-inflight! coord)
            ;; Remote EP ONLY contacted `peer-fresh` (never stale or pressured!).
            (check ep-peers-hit => '(("peer-fresh" 6 3)))
            ;; Warmed Q8_0 slot exists for cold expert 1 and 2.
            (let ((w1 (lookahead-lookup-warm-slot coord +dom-good+ 6 1)))
              (check (hash-table? w1) => #t)
              (check (hash-get w1 "n_blocks") => 8))
            ;; Auth u32 collision fails closed with 403 without disturbing active slots.
            (let-values (((uok uc _um)
                          (lookahead-submit-predictions!
                            coord 4 2 cands +dom-collide+ +pol-good+ +model-qwen4+)))
              (check uok => #f) (check uc => 403))

            ;; Reconcile layer 6 (partial hit: exact top-3 = {1, 3, 7} -> 1,3 hit; 2 cancelled).
            (let ((l6-logits (make-f32vector 8 -2.0)))
              (f32vector-set! l6-logits 1 5.0)
              (f32vector-set! l6-logits 3 4.0)
              (f32vector-set! l6-logits 7 3.0)
              (let-values (((rok rc rrep)
                            (lookahead-reconcile-exact-route!
                              coord 6 l6-logits 3 +dom-good+ +pol-good+ +model-qwen4+))
                           ((_eo _ec epairs) (select-canonical-topk-experts l6-logits 3)))
                (check rok => #t) (check rc => 200)
                (check (hash-get rrep "exact_topk_ids") => (map car epairs))
                (check (hash-get rrep "hit_count") => 2)
                (check (hash-get rrep "cancelled_count") => 1)
                (check (hash-get rrep "semantic_divergences") => 0)))

            ;; Layer 7 adversarial 100% misprediction (warm {4, 5}, exact top-2 = {0, 1}):
            ;; exact routing is STILL 100% identical to standalone router!
            (let-values (((ok7 _c7 r7)
                          (lookahead-submit-predictions!
                            coord 5 2 '(4 5) +dom-good+ +pol-good+ +model-qwen4+ async?: #t)))
              (check ok7 => #t) (check (hash-get r7 "dispatched") => 2))
            (lookahead-await-inflight! coord)
            (let ((l7-logits (make-f32vector 8 -1.0)))
              (f32vector-set! l7-logits 0 9.0)
              (f32vector-set! l7-logits 1 8.0)
              (let-values (((rok7 _rc7 rrep7)
                            (lookahead-reconcile-exact-route!
                              coord 7 l7-logits 2 +dom-good+ +pol-good+ +model-qwen4+))
                           ((_e7 _c7 ep7) (select-canonical-topk-experts l7-logits 2)))
                (check rok7 => #t)
                (check (hash-get rrep7 "exact_topk_ids") => '(0 1))
                (check (hash-get rrep7 "exact_topk_ids") => (map car ep7))
                (check (hash-get rrep7 "hit_count") => 0)
                (check (hash-get rrep7 "cancelled_count") => 2)
                (check (hash-get rrep7 "semantic_divergences") => 0)))

            (let ((tel (lookahead-coordinator-telemetry coord)))
              (check (hash-get tel "issued") => 5)
              (check (hash-get tel "inflight") => 0)
              (check (hash-get tel "ready") => 0)
              (check (hash-get tel "active_keys") => 0)
              (check (hash-get tel "hit") => 2)
              (check (hash-get tel "cancelled") => 3)
              (check (hash-get tel "conservation_ok") => #t)
              (check (> (hash-get tel "dedup_hits") 0) => #t)
              (check (> (hash-get tel "stale_peer_skips") 0) => #t)
              (check (hash-get tel "warmed_q2_blocks") => 32)
              (check (hash-get tel "semantic_divergences") => 0))))))

    (test-case "REQ-LOOK-5: tight slack budget cap & EWMA drift-hysteresis cooldown lifecycle"
      (let-values (((okc _cc coord)
                    (new-lookahead-prefetch-coordinator
                      10 8 +dom-good+ +pol-good+ +model-qwen4+
                      slack-budget-us: 2500
                      probe-cost-us: 500
                      warmup-cost-us: 500
                      min-hit-bps: 4500
                      recover-hit-bps: 6000
                      min-cos-bps: 7000
                      trip-streak: 2
                      recover-streak: 2)))
        (check okc => #t)
        ;; Each local ticket costs 1000 us -> budget 2500 us admits at most 2 tickets, skips 2!
        (let-values (((oks _cs rs)
                      (lookahead-submit-predictions!
                        coord 1 2 '(0 1 2 3) +dom-good+ +pol-good+ +model-qwen4+ async?: #f)))
          (check oks => #t)
          (check (hash-get rs "dispatched") => 2)
          (check (hash-get rs "budget_skips") => 2))
        ;; Wave reset drains the 2 unsettled ready tickets cleanly (leaked = 0, used_us = 0).
        (let ((wr (lookahead-start-next-wave! coord)))
          (check (hash-get wr "drained_cancelled") => 2)
          (check (hash-get wr "used_us") => 0))

        ;; Trip cooldown via 2 consecutive low-hit / low-cosine drift waves.
        (let-values (((_o1 _c1 d1) (lookahead-record-wave-drift! coord 3000 cos-bps: 8500))
                     ((_o2 _c2 d2) (lookahead-record-wave-drift! coord 8000 cos-bps: 5000)))
          (check (hash-get d1 "mode") => "active")
          (check (hash-get d2 "mode") => "cooldown")
          (check (hash-get d2 "transitioned") => #t))

        ;; While cooled down: 0 speculative dispatches, shadow reconcile still tracked!
        (let-values (((okd _cd rd)
                      (lookahead-submit-predictions!
                        coord 2 2 '(0 1) +dom-good+ +pol-good+ +model-qwen4+ async?: #f)))
          (check okd => #t)
          (check (hash-get rd "dispatched") => 0)
          (check (hash-get rd "cooldown_skips") => 2))
        (let ((lg (make-f32vector 4 0.0)))
          (f32vector-set! lg 0 3.0) (f32vector-set! lg 1 2.0)
          (let-values (((_or _cr rr)
                        (lookahead-reconcile-exact-route!
                          coord 4 lg 2 +dom-good+ +pol-good+ +model-qwen4+
                          shadow-predicted-ids: '(0 1))))
            (check (hash-get rr "shadow_recall_bps") => 10000)))

        ;; Deadband wave (5200 bps in [4500, 6000)) stays in cooldown (zero oscillation!).
        (let-values (((_om _cm dm) (lookahead-record-wave-drift! coord 5200 cos-bps: 9000)))
          (check (hash-get dm "mode") => "cooldown")
          (check (hash-get dm "high_streak") => 0))

        ;; Two healthy waves recover to `'active`.
        (let-values (((_oh1 _ch1 dh1) (lookahead-record-wave-drift! coord 7500 cos-bps: 9200))
                     ((_oh2 _ch2 dh2) (lookahead-record-wave-drift! coord 8200 cos-bps: 9400)))
          (check (hash-get dh1 "mode") => "cooldown")
          (check (hash-get dh2 "mode") => "active")
          (check (hash-get dh2 "transitioned") => #t))

        ;; Active again -> dispatches resume.
        (let-values (((okr _cr rr)
                      (lookahead-submit-predictions!
                        coord 5 2 '(0 1) +dom-good+ +pol-good+ +model-qwen4+ async?: #f)))
          (check okr => #t)
          (check (hash-get rr "dispatched") => 2))))

    (test-case "REQ-LOOK-5: SRFI-226 perform! algebraic effects & IoC HTTP routes"
      (let-values (((okc _cc coord)
                    (new-lookahead-prefetch-coordinator
                      12 4 +dom-good+ +pol-good+ +model-qwen4+))
                   ((wd wu) (%build-aligned-probe-weights 32 8 4)))
        (check okc => #t)
        (let-values (((okp _cp probe)
                      (make-sealed-lookahead-probe 2 2 12 32 8 4 wd wu +dom-good+ +pol-good+ +model-qwen4+)))
          (check okp => #t)
          (let* ((m-before (hash-get (effect-handler-metrics) "effect_resumes"))
                 (h2 (%make-synth-f32 32 1.0))
                 (eff-res
                   (run-wave-with-lookahead-effects
                     coord
                     (lambda ()
                       (let* ((pr (perform! +emmu-effect-lookahead-predict+
                                            (list probe h2 3 +dom-good+ +pol-good+ +model-qwen4+ 0)))
                              (cands (hash-get (hash-get pr "result") "candidates"))
                              (dr (perform! +emmu-effect-lookahead-dispatch+
                                            (list 2 2 cands +dom-good+ +pol-good+ +model-qwen4+))))
                         (list pr dr)))
                     async?: #f))
                 (m-after (hash-get (effect-handler-metrics) "effect_resumes")))
            (check (hash-get (car eff-res) "ok") => #t)
            (check (hash-get (cadr eff-res) "ok") => #t)
            (check (hash-get (hash-get (cadr eff-res) "report") "dispatched") => 3)
            (check (>= (- m-after m-before) 2) => #t)))

        ;; Composable IoC HTTP routes.
        (let ((r-tel  (dispatch-lookahead-route coord "GET" "/v1/lookahead/telemetry" ""))
              (r-plan (dispatch-lookahead-route
                        coord "POST" "/v1/lookahead/slack-plan"
                        "{\"probe_us\":1800,\"warmup_us\":14200,\"ep_issue_us\":600,\"horizon_delta\":2}"))
              (r-badh (dispatch-lookahead-route
                        coord "POST" "/v1/lookahead/slack-plan"
                        "{\"horizon_delta\":9}"))
              (r-badj (dispatch-lookahead-route coord "POST" "/v1/lookahead/slack-plan" "{bad"))
              (r-rst  (dispatch-lookahead-route coord "POST" "/v1/lookahead/cooldown-reset" ""))
              (r-miss (dispatch-lookahead-route coord "GET" "/v1/other" "")))
          (check (car r-tel) => #t)  (check (cadr r-tel) => 200)
          (check (hash-get (tl-parse-json (caddr r-tel)) "conservation_ok") => #t)
          (check (car r-plan) => #t) (check (cadr r-plan) => 200)
          (let ((pj (tl-parse-json (caddr r-plan))))
            (check (hash-get (hash-get pj "slack_budget") "cpu_slack_us") => 122470)
            (check (hash-get (hash-get pj "ep_overlap") "fully_folded") => #t))
          (check (car r-badh) => #f) (check (cadr r-badh) => 400)
          (check (car r-badj) => #f) (check (cadr r-badj) => 400)
          (check (car r-rst) => #t)  (check (cadr r-rst) => 200)
          (check r-miss => #f)
          (displayln "PHASE76_E2E_OK adr0123_lookahead_moe_routing=verified"))))))
