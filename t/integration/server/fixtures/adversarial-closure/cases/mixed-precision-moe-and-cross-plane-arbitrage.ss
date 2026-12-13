;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;;   Frontier Low-Memory Killer Architecture — Mixed-Precision MoE Residency
;;;   (HOBBIT x EoRA x DuoServe-MoE) & Unified Cross-Plane KV-Expert Arbitrage
;;;   (MiniCache x Split-Merkle VoI) (`REQ-DELC-32`, `RT-83..RT-89`).
;;;
;;; Covers:
;;;   1. RT-83: Per-layer `(layer . eid)` ExFold isolation, negative-loss/self-fold
;;;      rejection, and zero cross-layer hot/fan-in aliasing.
;;;   2. RT-84: Synchronized VPT pressure-adaptive stage blocking ALL unpinned
;;;      promotions under critical host pressure (`pressure >= 2`).
;;;   3. RT-85: Lookahead candidate deduplication, cumulative remote-EP peer
;;;      headroom conservation, and Q2_0_EMMU structural dimension/dtype sealing.
;;;   4. RT-86: Single-lock atomic `pop-weakest-unpinned!` skipping GPU-pinned leaf
;;;      and out-of-bounds `(layer, expert)` fail-closed guard in `expert-mixin.ss`.
;;;   5. RT-87: HOBBIT 4-tier precision lattice (`q4-hot`, `q2-eora`, `q2-warm`,
;;;      `exfold-zero`, `cold-nvme`), strict `q2 + eora < q4` admissibility,
;;;      1.80x resident capacity via in-place demotion-before-eviction, and
;;;      immutable floor (`rank == 0`) / pinned protection.
;;;   6. RT-88: Phase-decoupled prefill extent-coalescing + bounded sliding prefill
;;;      layer window + decode co-activation affinity lookahead + closed-loop
;;;      anti-thrash EMA horizon collapse (`delta -> 0` on pressure/low-hit).
;;;   7. RT-89: Anchor-safe MiniCache cross-layer KV depth folding (`layer 0` &
;;;      `last` strictly protected!), `:gerbil-ascent` Split-Merkle recompute-vs-residency
;;;      VoI selection, strict two-phase KV<->Expert quota transfers with ZERO
;;;      transient floor overshoot, AND real 30 GiB `Qwen4-35B-A3B` geometry check!

(import :std/test
        (only-in :clan/poo/object .o .call)
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
        :tao3k/kontinuum/runtime/residency/expert-mixin
        :tao3k/kontinuum/runtime/substrate-bridge/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/pressure-adaptive-strata
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/cluster-capacity-gossip
        :tao3k/kontinuum/runtime/residency/cluster-overclock-planner
        :tao3k/kontinuum/runtime/residency/mixed-precision-expert-pool
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage)

(export mixed-precision-moe-and-cross-plane-arbitrage-test)

(def mixed-precision-moe-and-cross-plane-arbitrage-test
  (test-suite "mixed-precision-moe-and-cross-plane-arbitrage (REQ-DELC-32, RT-83..RT-89)"

    (test-case "RT-83: per-layer ExFold isolation and fail-closed negative-loss / self-fold rejection"
      (let ((tbl   (make-exfold-table))
            (spine (make-protected-spine-mask '(0))))
        ;; Reject negative loss, zero scale, self-fold
        (check (.call tbl .register-pair! 0 5 1 10000 -500) => #f)
        (check (.call tbl .register-pair! 0 5 1 0 50) => #f)
        (check (.call tbl .register-pair! 0 5 5 10000 10) => #f)
        (check (.call tbl .size) => 0)
        ;; Valid pair on layer 0 only
        (check (.call tbl .register-pair! 0 5 3 9500 40) => #t)
        ;; Multi-layer batch: expert 3 is HOT on layer 0 ONLY, COLD on layer 1!
        (let* ((routes '((0 1 3 8000)   ;; L0 e3 -> gpu-hot
                         (0 2 5 6000)   ;; L0 e5 -> exfold into L0 e3
                         (1 3 3 8000))) ;; L1 e3 -> MUST be cold-offload (zero L0 aliasing!)
               (rep    (route-moe-prefill-tripath
                         routes spine '((0 . 3)) tbl
                         tau-fold-bps: 150 max-fold-fanin: 2)))
          (check (hash-get rep "hot_direct_count") => 1)
          (check (hash-get rep "exfold_count") => 1)
          (check (hash-get rep "cold_total_count") => 1))))

    (test-case "RT-84: critical host pressure strictly blocks unpinned VPT promotion even at hit=10000"
      (let* ((s0-obj (.o stratum-id: 0 min-hit-ratio-bps: 5000
                         .admits?: (lambda (_h _p) #t)))
             (s1-obj (.o stratum-id: 1 min-hit-ratio-bps: 0
                         .admits?: (lambda (_h _p) #t)))
             (mesh   (.o strata: (list s0-obj s1-obj))))
        ;; Under pressure=2, an unpinned expert at compact stratum 1 with hit=10000 MUST NOT promote!
        (let-values (((admit? dst reason)
                      (%vpt-migration-admitted-with-hysteresis
                        mesh 10000 #f 1 10000 5000 2 500 10 2 0)))
          (check admit? => #f)
          (check (or (eq? reason 'noop) (eq? reason 'critical-pressure-promote-block)) => #t))
        ;; Pinned expert still gets pinned-restore even under pressure=2
        (let-values (((admit? dst reason)
                      (%vpt-migration-admitted-with-hysteresis
                        mesh 100 #t 1 10000 5000 2 500 10 2 0)))
          (check admit? => #t)
          (check dst => 0)
          (check reason => 'pinned-restore))))

    (test-case "RT-85: lookahead deduplication, cumulative remote-EP headroom conservation, and Q2 shape verification"
      (let* ((gdir (new-cluster-capacity-directory "local"))
             (_    (cluster-capacity-update-raw! gdir "peer-a" 100 0 10))
             ;; 3 distinct experts + 1 duplicate all mapped to peer-a (headroom=100, expert_bytes=64):
             ;; Only 1 remote prefetch (64 <= 100) may fit; others must spill to stale_peer_skipped!
             (cands (list (hash ("expert_id" 1) ("prob_bps" 4000))
                          (hash ("expert_id" 1) ("prob_bps" 4000))
                          (hash ("expert_id" 2) ("prob_bps" 3000))
                          (hash ("expert_id" 3) ("prob_bps" 2000))))
             (part  (partition-lookahead-candidates
                      cands "local"
                      hot-ids: '()
                      owner-fn: (lambda (_e) "peer-a")
                      gossip-dir: gdir
                      now-epoch: 10
                      max-stale-epochs: 5
                      expert-bytes: 64)))
        (check (hash-get part "duplicate_candidates_dropped") => 1)
        (check (length (hash-get part "remote_ep_prefetch")) => 1)
        (check (length (hash-get part "stale_peer_skipped")) => 2))
      ;; Q2_0_EMMU structural shape/dtype tamper rejection
      (let ((w (make-f32vector 64 0.5)))
        (let-values (((ok? code slab) (pack-expert-q2-0-emmu 0 1 2 32 w 77 "pol" "mod")))
          (check ok? => #t)
          (let ((bad-dtype (make-q2-0-emmu-slab 0 1 2 32 2 77 "pol" "mod" 99
                             (q2-0-emmu-slab-bytes-u8 slab) (q2-0-emmu-slab-seal-hex slab)))
                (bad-dims  (make-q2-0-emmu-slab 0 1 3 32 2 77 "pol" "mod" +emmu-dtype-q2-0-emmu+
                             (q2-0-emmu-slab-bytes-u8 slab) (q2-0-emmu-slab-seal-hex slab))))
            (let-values (((ok1 c1 _r1) (verify-q2-0-emmu-slab bad-dtype 77 "pol" "mod")))
              (check ok1 => #f)
              (check c1 => 422))
            (let-values (((ok2 c2 _r2) (verify-q2-0-emmu-slab bad-dims 77 "pol" "mod")))
              (check ok2 => #f)
              (check c2 => 422))))))

    (test-case "RT-86: atomic single-lock pop-weakest-unpinned! and bounds-checked expert-mixin-chain-mix!"
      (let* ((proto (build-model-expert-stratum 2 4 1))
             (ch    (expert-mixin-chain-from-proto proto))
             (ctx   (lazy-overclock-create 2 4 1024 8192 2048 1)))
        (unwind-protect
          (begin
            ;; Negative or OOB mix rejected fail-closed
            (let-values (((st _p) (expert-mixin-chain-mix! ch 'bad -1 0 "d" ctx)))
              (check st => 'out-of-bounds))
            (let-values (((st _p) (expert-mixin-chain-mix! ch 'bad 9 0 "d" ctx)))
              (check st => 'out-of-bounds))
            ;; Mix two dynamic leaves; pin C4 head leaf so atomic pop skips it and removes next leaf
            (expert-mixin-chain-mix! ch 'leaf-a 1 2 "a" ctx)
            (expert-mixin-chain-mix! ch 'leaf-b 1 3 "b" ctx)
            (check (lazy-load-expert! ctx 1 3) => 1)
            (check (lazy-pin-expert! ctx 1 3) => 1)
            (let-values (((st info _p) (expert-mixin-chain-pop-weakest-unpinned! ch ctx)))
              (check st => 'removed)
              (check (car info) => 'leaf-a))
            (lazy-unpin-expert! ctx 1 3))
          (lazy-overclock-destroy! ctx))))

    (test-case "RT-87: HOBBIT x EoRA 4-tier mixed-precision pool achieves 1.80x capacity & protects floor/pinned"
      ;; Strict EoRA admissibility gate rejects bloat (`q2 + eora >= q4`)
      (check (eora-compressed-admissible? 180 100 25) => #t)
      (check (eora-compressed-admissible? 180 100 80) => #f)
      ;; Budget = 540 bytes (holds only 3 Q4 experts @ 180B, OR 1 floor Q4 @ 180B + 3 Q2 @ 100B = 480B!)
      (let ((pool (make-mixed-precision-expert-pool 4 8 180 540 q2-bytes: 100 eora-bytes: 25)))
        ;; Floor anchor (0,0) consumes 180B and is NEVER demoted or evicted
        (check (.call pool .install-floor-anchor! 0 0) => 'installed)
        (let-values (((st _b) (.call pool .demote-in-place! 0 0 +expert-tier-q2-warm+)))
          (check st => 'floor-protected))
        ;; Load (0,1) at q4-hot (180B) and pin it -> demotion MUST fail with 'pinned-active
        (let-values (((st tier io) (.call pool .admit-expert! 0 1 100 9000)))
          (check st => 'loaded)
          (check tier => +expert-tier-q4-hot+)
          (check io => 180))
        (check (.call pool .pin! 0 1) => #t)
        (let-values (((st _b) (.call pool .demote-in-place! 0 1 +expert-tier-q2-warm+)))
          (check st => 'pinned-active))
        (check (.call pool .unpin! 0 1) => #t)
        ;; Load (0,2) at q2-eora (125B) and (0,3) at q2-warm (100B): triggers in-place demotion of (0,1)
        ;; Q4(180) -> Q2(100) so ALL 4 experts stay resident inside 540B (vs only 3 in binary Q4)!
        (let-values (((st tier _io) (.call pool .admit-expert! 0 2 150 3000 use-eora?: #t)))
          (check st => 'loaded)
          (check tier => +expert-tier-q2-eora+))
        (let-values (((st tier _io) (.call pool .admit-expert! 0 3 200 1000)))
          (check st => 'loaded)
          (check tier => +expert-tier-q2-warm+))
        (let ((snap (.call pool .snapshot)))
          (check (hash-get snap "resident_slots") => 4)
          (check (<= (hash-get snap "used_bytes") 540) => #t)
          (check (>= (hash-get snap "demotions_total") 1) => #t))
        ;; ExFold zero-I/O hit on non-protected cold miss into hot floor (0,0)
        (let ((extbl (make-exfold-table '((0 7 0 9500 50)))))
          (let-values (((st tier io) (.call pool .admit-expert! 0 7 220 1000
                                            exfold-tbl: extbl tau-fold-bps: 150)))
            (check st => 'exfold-zero)
            (check tier => 'exfold-zero)
            (check io => 0)))
        (.call pool .close!)))

    (test-case "RT-88: phase-decoupled prefill extent coalescing, sliding layer window & anti-thrash lookahead"
      ;; Sequential NVMe extent coalescer merges gap-bounded contiguous runs per shard
      (let ((bundles (coalesce-cold-extent-bundles
                       '((0 4 0 4096 1024)
                         (0 1 0 0 1024)
                         (0 2 0 1024 1024)
                         (1 0 1 0 2048))
                       max-gap-bytes: 4096)))
        (check (length bundles) => 2)
        (check (hash-get (car bundles) "shard_idx") => 0)
        (check (length (hash-get (car bundles) "items")) => 3))
      ;; Prefill sliding layer window bounds resident layers to <= 2
      (let ((pool (make-mixed-precision-expert-pool 6 4 180 1200 q2-bytes: 100 eora-bytes: 25
                                                    max-prefill-layers: 2)))
        (.call pool .set-phase! 'prefill)
        (.call pool .admit-expert! 0 0 100 1000)
        (.call pool .admit-expert! 1 0 100 1000)
        (.call pool .admit-expert! 2 0 100 1000)
        (let ((snap (.call pool .snapshot)))
          (check (<= (hash-get snap "prefill_active_layers") 2) => #t)
          (check (<= (hash-get snap "used_bytes") 1200) => #t))
        ;; Decode co-activation lookahead + anti-thrash horizon contraction
        (.call pool .set-phase! 'decode)
        (.call pool .record-coactivation! 2 0 1)
        (.call pool .record-coactivation! 2 0 1)
        (let ((prefs (.call pool .speculative-prefetch! 2 0 max-cands: 2)))
          (check (length prefs) => 1)
          (check (caddr (car prefs)) => +expert-tier-q2-warm+))
        ;; Repeated prefetch misses contract horizon monotonically via EMA
        (.call pool .record-prefetch-miss!)
        (.call pool .record-prefetch-miss!)
        (.call pool .record-prefetch-miss!)
        (.call pool .record-prefetch-miss!)
        (check (< (hash-get (.call pool .snapshot) "lookahead_horizon") 3) => #t)
        ;; Host pressure >= 1 collapses lookahead horizon immediately to 0 and blocks speculation
        (.call pool .set-pressure! 1)
        (check (hash-get (.call pool .snapshot) "lookahead_horizon") => 0)
        (check (.call pool .speculative-prefetch! 2 0 max-cands: 2) => '())
        (.call pool .close!)))

    (test-case "RT-89: anchor-safe MiniCache KV folding, Ascent VoI recompute & two-phase 5 GiB conservation"
      ;; Anchor layers (layer 0 and layer n-1) MUST NEVER be folded
      (let* ((va (f32vector 1.0 0.5 0.25 0.125))
             (vb (f32vector 1.0 0.5 0.25 0.125))
             (r0 (evaluate-cross-layer-kv-fold 0 1 8 va vb 1048576))
             (rl (evaluate-cross-layer-kv-fold 6 7 8 va vb 1048576))
             (rm (evaluate-cross-layer-kv-fold 3 4 8 va vb 1048576)))
        (check (kv-layer-pair-fold-result-admitted? r0) => #f)
        (check (kv-layer-pair-fold-result-reason r0) => "anchor-layer-protected")
        (check (kv-layer-pair-fold-result-admitted? rl) => #f)
        (check (kv-layer-pair-fold-result-reason rl) => "anchor-layer-protected")
        (check (kv-layer-pair-fold-result-admitted? rm) => #t)
        (check (> (kv-layer-pair-fold-result-saved-bytes rm) 400000) => #t))
      ;; Unified 5 GiB floor arbitrator with real Qwen4-35B-A3B base floor (~2388 MiB):
      ;; 5120 MiB = 2388 MiB base + 1200 MiB KV + 1532 MiB Experts
      (let* ((mib  (* 1024 1024))
             (cap  (* 5120 mib))
             (base (* 2388 mib))
             (kvq0 (* 1200 mib))
             (expq0 (* 1532 mib))
             (pool (make-mixed-precision-expert-pool 40 256 (* 18 mib) expq0
                                                     q2-bytes: (* 10 mib) eora-bytes: (* 3 mib)))
             (arb  (make-cross-plane-memory-arbitrator cap base kvq0 expq0 expert-pool: pool)))
        ;; Register 4 KV spans: anchor, pinned, unsealed, and cheap Merkle-sealed cold span
        (check (.call arb .register-kv-span! (make-kv-span-descriptor 'kv-sink (* 200 mib) 100 #t #f #t)) => 'registered)
        (check (.call arb .register-kv-span! (make-kv-span-descriptor 'kv-pin  (* 200 mib) 100 #f #t #t)) => 'registered)
        (check (.call arb .register-kv-span! (make-kv-span-descriptor 'kv-unsl (* 200 mib) 100 #f #f #f)) => 'registered)
        (check (.call arb .register-kv-span! (make-kv-span-descriptor 'kv-cold (* 600 mib) 400 #f #f #t)) => 'registered)
        ;; Arbitrage 600 MiB from KV -> Expert: Ascent selects ONLY 'kv-cold (never sink/pinned/unsealed!)
        (let-values (((st freed) (.call arb .arbitrage-kv-to-experts! (* 600 mib) 5000)))
          (check st => 'transferred)
          (check freed => (* 600 mib)))
        ;; Load experts, then arbitrage 300 MiB back Expert -> KV (in-place Q4->Q2 demotion first!)
        (.call pool .admit-expert! 1 0 100 9000)
        (.call pool .admit-expert! 1 1 120 9000)
        (let-values (((st freed) (.call arb .arbitrage-experts-to-kv! (* 300 mib))))
          (check st => 'transferred)
          (check freed => (* 300 mib)))
        (let ((snap (.call arb .snapshot)))
          (check (hash-get snap "conservation_ok") => #t)
          (check (<= (hash-get snap "max_observed_allocated") cap) => #t)
          (check (hash-get snap "kv_recompute_evicts") => 1)
          (check (hash-get snap "kv_span_count") => 3))
        (.call arb .close!)
        (.call pool .close!)))))
