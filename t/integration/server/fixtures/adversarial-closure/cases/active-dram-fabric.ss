;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;; Active Epistemic DRAM Fabric (`REQ-DELC-38`, `RT-104..RT-110`).
;;;
;;; Covers:
;;;   - RT-104: Exact pure-Scheme `(max-free-blocks prewarm)` DRAM pool config in
;;;     `lane-actuators.ss` & `kv-offload.ss` (never crushes `max-free-blocks` to 1).
;;;   - RT-105: Floor-coupled Host DRAM KV cap via `memory-governor-attach-dram-fabric!`
;;;     and hard `slab + index + 2*bank <= floor_budget` rejection on overshoot.
;;;   - RT-106: Zero-copy DRAM-direct sparse landmark/QJL partial attention + exact
;;;     FlashDecoding LSE merge (`0` HBM slab copies) vs. selective `{sinks} U Top-K`
;;;     page-in (`saved_copy_slabs > 0`).
;;;   - RT-107: Ada-KV exact integer sink-floor conservative head budget allocator
;;;     (`b_h >= min(n_pages, sink_min)` and `sum(b_h) <= total_budget`).
;;;   - RT-108: Bounded 2-bank Ping-Pong Direct-NVMe -> DRAM streamer forbidding
;;;     producer overwrite while `readers > 0`, exact-once duplicate/unwind release,
;;;     and fail-closed close fence.
;;;   - RT-109: Monotonic `(slab-gen, codec-epoch)` landmark ABA rejection across
;;;     in-place sub-bit DRAM compaction (protecting attention sinks) & recycling.
;;;   - RT-110: Reader-safe deferred CoW spine reclamation + flat depth-1 pressure
;;;     compaction wired through `single-machine-residency-bootstrap!`.

(import :std/test
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/residency/lane-actuators
        :tao3k/kontinuum/runtime/residency/active-dram-fabric
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/offload
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/http-plane/single-machine-residency-bootstrap)

(export active-dram-fabric-test)

(def (%mk-f32-pattern (dim : :fixnum) (seed-scale : :flonum))
  (let ((v (make-f32vector dim 0.0)))
    (let lp ((i 0))
      (when (fx< i dim)
        (f32vector-set! v i (fl* seed-scale (flsin (fl+ 0.37 (fl* 0.19 (fixnum->flonum i))))))
        (lp (fx+ i 1))))
    v))

(def active-dram-fabric-test
  (test-suite "active-dram-fabric (REQ-DELC-38, RT-104..RT-110)"

    (test-case "RT-104: lane-actuators sets exact max-free-blocks (not 1) & DRAM pool recycles slabs"
      (let* ((a (emmu-arena-create 16 1024))
             (act (make-kv-dram-lane-actuator a 1024 4 64 'kv-paged)))
        (unwind-protect
          (begin
            ;; 32 KiB lane headroom at 1024 B/block -> new-cap = 32 blocks, prewarm = 0!
            (let ((cap (.call act .actuate! (* 32 1024) 0)))
              (check cap => 32)
              ;; Under the old inverted-arg bug `(1 32)`, prewarm allocated 1 block immediately
              ;; and crushed max-free-blocks to 1 so releasing 4 slabs dropped 3 of them!
              (check (emmu-arena-dram-pool-free-blocks a) => 0)
              (let ((seq (emmu-seq-create a 4)))
                (let lp ((i 0))
                  (when (fx< i 4)
                    (emmu-seq-append-new-block! seq)
                    (lp (fx+ i 1))))
                (let ((off (emmu-seq-offload-to-dram seq)))
                  (check (dram-offload-seq? off) => #t)
                  (emmu-offload-seq-destroy! off)
                  ;; All 4 slabs must stay pooled in free-list (NOT truncated to 1!).
                  (check (emmu-arena-dram-pool-free-blocks a) => 4)))))
          (emmu-arena-destroy! a))))

    (test-case "RT-105 & RT-107: Hard floor-budget conservation & Ada-KV sink-floor head allocator"
      ;; Ada-KV: 4 heads, total budget 18, sink-min 2, 16 pages, highly skewed weights `(100 0 10 0)`.
      (let* ((hb (allocate-ada-kv-head-budgets 4 18 2 16 '(100 0 10 0)))
             (tot (+ (vector-ref hb 0) (vector-ref hb 1) (vector-ref hb 2) (vector-ref hb 3))))
        (check (vector-length hb) => 4)
        ;; Every head preserves >= sink-min (zero starvation on weight=0 heads!).
        (check (>= (vector-ref hb 0) 2) => #t)
        (check (>= (vector-ref hb 1) 2) => #t)
        (check (>= (vector-ref hb 2) 2) => #t)
        (check (>= (vector-ref hb 3) 2) => #t)
        ;; Skewed high-concentration head 0 receives strictly more than cold head 1.
        (check (> (vector-ref hb 0) (vector-ref hb 1)) => #t)
        ;; Exact total budget conservation: sum <= 18!
        (check (<= tot 18) => #t)
        ;; Exact page cap: no head exceeds 16.
        (check (<= (vector-ref hb 0) 16) => #t))
      ;; Hard DRAM floor budget enforcement: 64 KiB floor, 2 x 8 KiB = 16 KiB streamer -> 48 KiB left.
      (let ((df (make-active-dram-fabric
                  floor-budget-bytes: (* 64 1024)
                  double-buffer-bank-bytes: (* 8 1024)
                  sink-count: 2)))
        (unwind-protect
          (let ((k (%mk-f32-pattern 128 1.0))
                (v (%mk-f32-pattern 128 0.5)))
            (let-values (((ok1 st1 g1) (.call df .register-slab! 's0 0 k v orig-bytes: (* 32 1024))))
              (check ok1 => #t)
              (check st1 => 'registered)
              (check (> g1 0) => #t))
            ;; Second 32 KiB slab would push total to 80 KiB + 256B > 64 KiB -> FAIL CLOSED!
            (let-values (((ok2 st2 _g2) (.call df .register-slab! 's1 4 k v orig-bytes: (* 32 1024))))
              (check ok2 => #f)
              (check st2 => 'floor-budget-exceeded))
            (let ((sn (.call df .snapshot)))
              (check (hash-get sn "within_floor") => #t)
              (check (<= (hash-get sn "total_used_bytes") (* 64 1024)) => #t)))
          (.call df .close!))))

    (test-case "RT-106 & RT-109: Zero-copy DRAM-direct LSE attention, sparse page-in & ABA fence"
      (let* ((df (make-active-dram-fabric
                   floor-budget-bytes: (* 4 1048576)
                   double-buffer-bank-bytes: (* 64 1024)
                   sink-count: 2
                   gpu-crossover-batch: 8))
             (q  (%mk-f32-pattern 128 1.0))
             (hbm-o (make-f32vector 128 0.25)))
        (unwind-protect
          (begin
            ;; Register 12 DRAM slabs: pos 0,1 are attention sinks; pos 2..11 are cold context.
            (let lp ((i 0))
              (when (fx< i 12)
                (let ((k (%mk-f32-pattern 128 (fl+ 0.4 (fl* 0.15 (fixnum->flonum i)))))
                      (v (%mk-f32-pattern 128 (fl+ 0.2 (fl* 0.05 (fixnum->flonum i))))))
                  (let-values (((ok _st _g) (.call df .register-slab! i i k v orig-bytes: 4096 seed: (+ 100 i))))
                    (check ok => #t)))
                (lp (fx+ i 1))))
            ;; Capture expected `(gen . codec-epoch)` for slab 6 before compaction.
            (let ((info6-before (.call df .slab-gen-info 6)))
              (check (pair? info6-before) => #t)
              ;; 1. Decode batch=1 -> zero-copy `'dram-direct-lse` (0 HBM slab copies, all 12 saved!).
              (let ((r1 (.call df .route-and-attend! q '(50 10) 8 1 64 hbm-o 1.25)))
                (check (hash-get r1 "status") => 'ok)
                (check (hash-get r1 "route") => 'dram-direct-lse)
                (check (hash-get r1 "hbm_copy_slabs") => 0)
                (check (hash-get r1 "saved_copy_slabs") => 12)
                (check (and (member 0 (hash-get r1 "selected_slabs"))
                            (member 1 (hash-get r1 "selected_slabs")) #t) => #t)
                (check (f32vector? (hash-get r1 "merged_out")) => #t)
                (check (and (flonum? (hash-get r1 "merged_lse"))
                            (not (nan? (hash-get r1 "merged_lse")))) => #t))
              ;; 2. Large prefill batch=16 with ample HBM headroom -> `'sparse-page-in` (copies ONLY Top-K < 12!).
              (let ((r2 (.call df .route-and-attend! q '(50 10) 8 16 64 hbm-o 1.25)))
                (check (hash-get r2 "status") => 'ok)
                (check (hash-get r2 "route") => 'sparse-page-in)
                (check (< (hash-get r2 "hbm_copy_slabs") 12) => #t)
                (check (> (hash-get r2 "saved_copy_slabs") 0) => #t))
              ;; 3. In-place cold DRAM compaction protects sink pos=0 and compacts cold pos=6!
              (let-values (((st-sink f-sink) (.call df .compact-cold-slab! 0 2)))
                (check st-sink => 'sink-protected)
                (check f-sink => 0))
              (let-values (((st-cold f-cold) (.call df .compact-cold-slab! 6 1)))
                (check st-cold => 'compacted)
                (check (> f-cold 0) => #t))
              ;; 4. RT-109 ABA fence: stale `(gen . codec-epoch)` from BEFORE compaction is rejected!
              (let ((r-stale (.call df .route-and-attend!
                               q '(50 10) 8 1 64 hbm-o 1.25
                               expected-gens: (list (cons 6 info6-before)))))
                (check (hash-get r-stale "status") => 'stale-landmark))
              ;; Fresh `(gen . codec-epoch)` after compaction succeeds cleanly in `'dram-direct-lse`!
              (let* ((info6-after (.call df .slab-gen-info 6))
                     (r-fresh (.call df .route-and-attend!
                                q '(50 10) 8 1 64 hbm-o 1.25
                                expected-gens: (list (cons 6 info6-after)))))
                (check (hash-get r-fresh "status") => 'ok)
                (check (hash-get r-fresh "route") => 'dram-direct-lse))))
          (.call df .close!))))

    (test-case "RT-108: 2-bank Ping-Pong Direct-NVMe -> DRAM phase disjointness & unwind exact-once release"
      (let ((st (make-dram-double-buffer-streamer 65536)))
        (unwind-protect
          (begin
            (check (.call st .total-bytes) => (* 2 65536))
            ;; Consumer cannot borrow an empty or staging bank!
            (let-values (((_l _g _p s0) (.call st .borrow-ready! 0)))
              (check s0 => 'bank-not-ready))
            (let-values (((ok1 s1 g1) (.call st .begin-stage! 0 'layer-0)))
              (check ok1 => #t)
              (check s1 => 'staging-started)
              (check g1 => 1)
              (let-values (((_l _g _p s-mid) (.call st .borrow-ready! 0)))
                (check s-mid => 'bank-not-ready))
              (check (.call st .commit-stage! 0 g1 'payload-layer-0) => 'ready)
              ;; Consumer borrows Bank 0 -> producer MUST be blocked from overwriting Bank 0,
              ;; while Bank 1 can simultaneously stage layer-1 (ping-pong overlap!).
              (let-values (((lease bg pay bst) (.call st .borrow-ready! 0)))
                (check bst => 'ok)
                (check bg => g1)
                (check pay => 'payload-layer-0)
                (let-values (((ok-ov st-ov _g) (.call st .begin-stage! 0 'layer-2)))
                  (check ok-ov => #f)
                  (check st-ov => 'readers-active))
                (let-values (((ok-b1 st-b1 g-b1) (.call st .begin-stage! 1 'layer-1)))
                  (check ok-b1 => #t)
                  (check st-b1 => 'staging-started)
                  (check (.call st .commit-stage! 1 g-b1 'payload-layer-1) => 'ready))
                ;; Exact-once release + idempotent duplicate release!
                (check (.call st .release-borrow! lease) => 'released)
                (check (.call st .release-borrow! lease) => 'already-released))
              ;; Unwind safety: exception inside `.with-borrowed-bank` STILL releases Bank 1!
              (with-catch
                (lambda (_e) #t)
                (lambda ()
                  (.call st .with-borrowed-bank 1
                    (lambda (_g _p) (error "simulated-consumer-abort")))))
              ;; Bank 1 readers must be 0 -> producer can immediately re-stage Bank 1!
              (let-values (((ok-re st-re _g) (.call st .begin-stage! 1 'layer-3)))
                (check ok-re => #t)
                (check st-re => 'staging-started))))
          (check (.call st .close!) => 'closed))))

    (test-case "RT-110: CoW sharing, flat depth-1 compaction & single-machine bootstrap wiring"
      (reset-memory-governor!)
      (let* ((binding (bootstrap-single-machine-residency!
                        (* 512 1048576) 128 16 4 2048 #f))
             (df (single-machine-residency-binding-dram-fabric binding)))
        (unwind-protect
          (begin
            (check (not (not df)) => #t)
            (check (eq? (memory-governor-dram-fabric) df) => #t)
            ;; RT-105: `kv-offload-dram-floor-cap-bytes` is automatically coupled to floor!
            (check (> (kv-offload-dram-floor-cap-bytes) 0) => #t)
            (let ((k (%mk-f32-pattern 128 0.9))
                  (v (%mk-f32-pattern 128 0.4)))
              (let-values (((ok _st _g) (.call df .register-slab! 'spine-0 8 k v orig-bytes: 4096)))
                (check ok => #t))
              ;; CoW fork + release keeps slab live while refs > 0.
              (let-values (((fok refs) (.call df .fork-cow! 'spine-0)))
                (check fok => #t)
                (check refs => 2))
              (check (.call df .release-cow! 'spine-0) => 'decremented)
              ;; Flat depth-1 pressure compaction compacts cold slab & reports freed bytes off-lock!
              (let-values (((cst freed) (.call df .compact-under-pressure! 4096 2)))
                (check cst => 'compacted)
                (check (> freed 0) => #t))
              (check (.call df .release-cow! 'spine-0) => 'reclaimed)))
          (begin
            (shutdown-single-machine-residency! binding)
            (check (memory-governor-dram-fabric) => #f)
            (check (kv-offload-dram-floor-cap-bytes) => 0)
            (reset-memory-governor!)))))))
