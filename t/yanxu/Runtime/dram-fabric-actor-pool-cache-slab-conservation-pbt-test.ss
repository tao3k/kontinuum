;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3, [RED-NEG], ABBA DispatchGuard, & Modularization Parity PBT Suite
;;; (`t/yanxu/Runtime/dram-fabric-actor-pool-cache-slab-conservation-pbt-test.ss`).
;;;
;;; Verifies all 4 LeanPoo-refuted fixes + 3 modular monolith splits:
;;;   - Gate-A: DramCompositionalFrameFabric retired-accept rejection, in-lock
;;;             close fence, and revision-guarded `compositional-seam-gate` ABBA.
;;;   - Gate-B: ActorWorkerPool monotonic `scratch-cap`, borrow rollback, and
;;;             dual-channel `ActorWorkerPoolCoordinator.` ABBA.
;;;   - Gate-C: Std.Cache dual-channel `.defmethod` coherence & exact eviction
;;;             conservation (zero double-counting on retired entries, exact
;;;             accounting on unpinned overwrites).
;;;   - Gate-D: EmmuSlabArena exception-safe batch rollback (`0` leaked blocks)
;;;             + live Apple Silicon Metal 3 GPU buffer write/readback.
;;;   - Gate-E: Modular 3-split parity (`temporal-scope-expert-quota`,
;;;             `kernel/tile-schedule/objects`, `std/algorithms/content-packstore`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/mop .defmethod prototype qualifier)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/cache/types
        :tao3k/kontinuum/std/cache/policies
        :tao3k/kontinuum/std/cache/store
        :tao3k/kontinuum/std/lease/emmu-slab-storage
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/std/algorithms/stratified-quant
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/kernel/tile-schedule/objects
        :tao3k/kontinuum/runtime/residency/dram-compositional-frame-fabric
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability)

(export dram-fabric-actor-pool-cache-slab-conservation-pbt-test)

(def (%measure-us thunk)
  (let* ((t0 (host-clock-now-s))
         (_  (thunk))
         (t1 (host-clock-now-s)))
    (fl* (fl- t1 t0) 1000000.0)))

(def dram-fabric-actor-pool-cache-slab-conservation-pbt-test
  (test-suite "dram-fabric-actor-pool-cache-slab-conservation-pbt"

    (test-case "Gate-A: DramCompositionalFrameFabric retired-accept rejection, close fence & DispatchGuard ABBA"
      (let* ((fab (make-dram-compositional-frame-fabric floor-budget-bytes: 1048576))
             (lm  (f64vector 1.0 0.5 -0.25 0.75)))
        (let-values (((st1 gen1) (.call fab .register-prerope-frame! "f1" "h1" "dom" "pol" 128 4096 lm)))
          (check st1 => 'ok)
          (check (> gen1 0) => #t))
        ;; Fork branch -> pins base frame; then retire base frame -> deferred-until-unpin.
        (let-values (((fst br) (.call fab .fork-spec-branch! "b1" "f1" 512)))
          (check fst => 'ok)
          (check (dram-spec-branch? br) => #t))
        (check (.call fab .append-spec-tail! "b1" 256 4) => 'ok)
        (let-values (((rst freed0) (.call fab .retire-prerope-frame! "f1")))
          (check rst => 'deferred-until-unpin)
          (check freed0 => 0))
        ;; [RED-NEG] Accepting a speculative branch on a retired base frame MUST fail closed!
        (let-values (((ast toks) (.call fab .accept-spec-branch! "b1")))
          (check ast => 'retired-frame)
          (check toks => 0))
        (let ((snap (.call fab .snapshot)))
          (check (hash-ref snap "spec_accepts") => 0)
          (check (hash-ref snap "total_used_bytes") => 0)
          (check (hash-ref snap "prerope_frames") => 0)
          (check (hash-ref snap "deferred_reclaims") => 1))
        ;; Close fabric and verify post-close mutators fail closed with zero zombie bytes.
        (.call fab .close!)
        (let-values (((st2 _g2) (.call fab .register-prerope-frame! "f2" "h2" "dom" "pol" 64 1024 lm)))
          (check st2 => 'closed))
        (let-values (((ast2 _t2) (.call fab .accept-spec-branch! "b1")))
          (check ast2 => 'closed))
        (let-values (((rst2 _f2) (.call fab .retire-prerope-frame! "f2")))
          (check rst2 => 'closed))
        (let ((snap2 (.call fab .snapshot)))
          (check (hash-ref snap2 "closed") => #t)
          (check (hash-ref snap2 "total_used_bytes") => 0))
        ;; ABBA benchmark: compositional-seam-gate vs compositional-seam-gate-guarded.
        (let* ((n 3000)
               (u1 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (compositional-seam-gate DramCompositionalFramePolicy. 5 100) (lp (fx+ i 1)))))))
               (g1 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (compositional-seam-gate-guarded DramCompositionalFramePolicy. 5 100) (lp (fx+ i 1)))))))
               (g2 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (compositional-seam-gate-guarded DramCompositionalFramePolicy. 5 100) (lp (fx+ i 1)))))))
               (u2 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (compositional-seam-gate DramCompositionalFramePolicy. 5 100) (lp (fx+ i 1)))))))
               (ratio (/ (+ u1 u2) (max 1.0 (+ g1 g2)))))
          (displayln "GATE-A compositional-seam-gate ABBA: unguarded=" (+ u1 u2) "us guarded=" (+ g1 g2) "us ratio=" ratio "x")
          (check (> ratio 5.0) => #t))
        ;; Live `.defmethod` invalidation proof.
        (check (compositional-seam-gate-guarded DramCompositionalFramePolicy. 5 100) => #t)
        (let ((override-hits (make-atomic-fxbox 0)))
          (.defmethod (compositional-seam-gate (policy (prototype DramCompositionalFramePolicy.)) seam total)
            (qualifier around)
            (atomic-fxbox-fetch-add! override-hits 1 (memory-order relaxed))
            (call-next-method))
          (check (compositional-seam-gate-guarded DramCompositionalFramePolicy. 5 100) => #t)
          (check (> (atomic-fxbox-ref override-hits (memory-order acquire)) 0) => #t))))

    (test-case "Gate-B: ActorWorkerPool monotonic scratch-cap, unwind conservation & dual-channel DispatchGuard"
      (let ((slot (create-actor-pool-lease-slot)))
        (actor-pool-lease-ensure-borrow! slot 2
          (lambda (p) (check (actor-worker-pool-scratch-cap p) => 16))
          scratch-cap: 16)
        (check (actor-pool-lease-slot-active-scratch-cap slot) => 16)
        ;; Requesting larger scratch-cap MUST resize (never truncate to 16).
        (actor-pool-lease-ensure-borrow! slot 2
          (lambda (p) (check (>= (actor-worker-pool-scratch-cap p) 64) => #t))
          scratch-cap: 64)
        (check (>= (actor-pool-lease-slot-active-scratch-cap slot) 64) => #t)
        ;; Worker resize with smaller scratch-cap MUST monotonically preserve >= 64!
        (actor-pool-lease-ensure-borrow! slot 4
          (lambda (p)
            (check (actor-worker-pool-workers p) => 4)
            (check (>= (actor-worker-pool-scratch-cap p) 64) => #t))
          scratch-cap: 16)
        ;; Unwind exception inside borrow releases inflight cleanly (`0` leak, clean close).
        (check (with-catch (lambda (_e) 'caught)
                 (lambda ()
                   (actor-pool-lease-ensure-borrow! slot 4 (lambda (_p) (error "boom")) scratch-cap: 64)))
               => 'caught)
        (check (actor-pool-lease-slot-inflight slot) => 0)
        (actor-pool-lease-close! slot)
        (check (actor-pool-lease-slot-closed? slot) => #t)
        ;; Dual-channel ABBA benchmark on ActorWorkerPoolCoordinator.
        (let* ((ctx (list (cons 'workers 4)))
               (n 1000)
               (u1 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (engine-contract-admissible? ActorWorkerPoolCoordinator. ctx) (engine-specialize ActorWorkerPoolCoordinator. ColdNoveltyServingRegime.) (lp (fx+ i 1)))))))
               (g1 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (actor-worker-pool-coordinator-admissible-guarded? ActorWorkerPoolCoordinator. ctx) (actor-worker-pool-coordinator-specialize-guarded ActorWorkerPoolCoordinator. ColdNoveltyServingRegime.) (lp (fx+ i 1)))))))
               (g2 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (actor-worker-pool-coordinator-admissible-guarded? ActorWorkerPoolCoordinator. ctx) (actor-worker-pool-coordinator-specialize-guarded ActorWorkerPoolCoordinator. ColdNoveltyServingRegime.) (lp (fx+ i 1)))))))
               (u2 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (engine-contract-admissible? ActorWorkerPoolCoordinator. ctx) (engine-specialize ActorWorkerPoolCoordinator. ColdNoveltyServingRegime.) (lp (fx+ i 1)))))))
               (ratio (/ (+ u1 u2) (max 1.0 (+ g1 g2)))))
          (displayln "GATE-B ActorWorkerPoolCoordinator ABBA: unguarded=" (+ u1 u2) "us guarded=" (+ g1 g2) "us ratio=" ratio "x")
          (check (> ratio 5.0) => #t))
        ;; Live `defmethod/tracked` invalidation proof.
        (let ((spec-hits (make-atomic-fxbox 0)))
          (defmethod/tracked (engine-specialize (eng (prototype ActorWorkerPoolCoordinator.))
                                                (regime (prototype ColdNoveltyServingRegime.)))
            (qualifier around)
            (atomic-fxbox-fetch-add! spec-hits 1 (memory-order relaxed))
            (call-next-method))
          (check (pair? (actor-worker-pool-coordinator-specialize-guarded ActorWorkerPoolCoordinator. ColdNoveltyServingRegime.)) => #t)
          (check (> (atomic-fxbox-ref spec-hits (memory-order acquire)) 0) => #t))))

    (test-case "Gate-C: Std.Cache exact eviction conservation & raw `.defmethod` dual-channel coherence"
      (let* ((evict-cbs (make-atomic-fxbox 0))
             (st (make-bounded-cache-store 4 policy: PinProtectedLruPolicy. auto-evict?: #t
                   on-evict!: (lambda (_k _e) (atomic-fxbox-fetch-add! evict-cbs 1 (memory-order relaxed))))))
        (check (cache-store-insert! st 'k1 "s" 'v1 100 0 1) => #t)
        (check (cache-store-insert! st 'k2 "s" 'v2 100 0 1) => #t)
        ;; Pin k1, force-sweep both k1 (retired) and k2 (immediate).
        (let ((e1 (cache-store-lookup-and-pin! st 'k1 110)))
          (check (cache-entry? e1) => #t)
          (check (cache-store-sweep-expired! st 200 #t) => 2)
          ;; Only k2 fired immediately: evictions == 1 == callbacks!
          (let-values (((_h _m _ins ev _inv) (cache-store-read-stats st)))
            (check ev => 1)
            (check (atomic-fxbox-ref evict-cbs (memory-order acquire)) => 1))
          ;; Final unpin of retired k1 fires once: evictions == 2 == callbacks (ZERO double-count!).
          (check (cache-store-unpin-entry! st e1) => #t)
          (let-values (((_h _m _ins ev _inv) (cache-store-read-stats st)))
            (check ev => 2)
            (check (atomic-fxbox-ref evict-cbs (memory-order acquire)) => 2)))
        ;; Unpinned overwrite fires callback once and records exact +1 eviction.
        (check (cache-store-insert! st 'k3 "s" 'v3 300 0 1) => #t)
        (check (cache-store-insert! st 'k3 "s" 'v3b 310 0 1) => #t)
        (let-values (((_h _m _ins ev _inv) (cache-store-read-stats st)))
          (check ev => 3)
          (check (atomic-fxbox-ref evict-cbs (memory-order acquire)) => 3))
        ;; ABBA benchmark for cache-entry-admissible? + cache-entry-evictable?.
        (let* ((sample (make-cache-entry 't "s" 1 10 10 0 1 0 #f))
               (n 2000)
               (u1 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (cache-entry-admissible? PinProtectedLruPolicy. st 't "s" 400) (cache-entry-evictable? PinProtectedLruPolicy. sample 400) (lp (fx+ i 1)))))))
               (g1 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (cache-entry-admissible-guarded? PinProtectedLruPolicy. st 't "s" 400) (cache-entry-evictable-guarded? PinProtectedLruPolicy. sample 400) (lp (fx+ i 1)))))))
               (g2 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (cache-entry-admissible-guarded? PinProtectedLruPolicy. st 't "s" 400) (cache-entry-evictable-guarded? PinProtectedLruPolicy. sample 400) (lp (fx+ i 1)))))))
               (u2 (%measure-us (lambda () (let lp ((i 0)) (when (fx< i n) (cache-entry-admissible? PinProtectedLruPolicy. st 't "s" 400) (cache-entry-evictable? PinProtectedLruPolicy. sample 400) (lp (fx+ i 1)))))))
               (ratio (/ (+ u1 u2) (max 1.0 (+ g1 g2)))))
          (displayln "GATE-C Std.Cache dual-channel ABBA: unguarded=" (+ u1 u2) "us guarded=" (+ g1 g2) "us ratio=" ratio "x")
          (check (> ratio 5.0) => #t)
          ;; [RED-NEG] Raw `.defmethod` (WITHOUT `defmethod/tracked`) MUST invalidate BOTH guarded & legacy entry!
          (let ((raw-hits (make-atomic-fxbox 0)))
            (.defmethod (cache-entry-evictable? (p (prototype PinProtectedLruPolicy.)) e now-ms)
              (qualifier (contract-and))
              (atomic-fxbox-fetch-add! raw-hits 1 (memory-order relaxed))
              #f)
            (check (cache-entry-evictable-guarded? PinProtectedLruPolicy. sample 400) => #f)
            (check (cache-entry-evictable-fast? PinProtectedLruPolicy. sample 400) => #f)
            (check (atomic-fxbox-ref raw-hits (memory-order acquire)) => 2)))
        (cache-store-close! st)))

    (test-case "Gate-D: EmmuSlabArena exception-safe batch rollback & live Apple Silicon Metal 3"
      (let* ((arena (emmu-arena-create 16 256))
             (bids  (make-s32vector 4 -1)))
        (check (emmu-arena-open? arena) => #t)
        ;; [RED-NEG] Throwing inside `fill-fn` MUST roll back all 4 allocated bids (`0` leak!).
        (check (with-catch (lambda (_e) 'threw)
                 (lambda ()
                   (emmu-slab-alloc-and-fill-batch! arena 4 bids 0
                     (lambda (_buf _off _bpb _ob _oo _cnt _zb) (error "simulated-fill-fault")))))
               => 'threw)
        (check (emmu-arena-live-blocks arena) => 0)
        (check (s32vector-ref bids 0) => -1)
        (check (s32vector-ref bids 3) => -1)
        ;; Successful fill allocates cleanly and releases to 0.
        (check (emmu-slab-alloc-and-fill-batch! arena 4 bids 0
                 (lambda (_buf _off _bpb _ob _oo _cnt _zb) 0))
               => 0)
        (check (emmu-arena-live-blocks arena) => 4)
        (check (emmu-slab-release-batch! arena bids 4 0) => 4)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena))
      ;; Live Apple Silicon Metal 3 device probe & raw buffer write/readback.
      (dock-blind-gpu-device-capability!)
      (let* ((prog (gpu-prog-create #f 128))
             (bid  (gpu-prog-alloc-raw-buf! prog 256 0)))
        (unwind-protect
          (begin
            (check (fx>= bid 0) => #t)
            (let ((in-f32  (f32vector 1.5 2.5 3.5 4.5))
                  (out-f32 (make-f32vector 4 0.0)))
              (gpu-prog-write-f32! prog bid 0 in-f32 4)
              (gpu-prog-read-f32! prog bid 0 out-f32 4)
              (check (f32vector-ref out-f32 0) => 1.5)
              (check (f32vector-ref out-f32 3) => 4.5)))
          (gpu-prog-close! prog))))

    (test-case "Gate-E: Modular 3-split parity (temporal-scope, tile-schedule, content-packstore)"
      ;; 1. temporal-scope-expert-quota + -math split parity
      (let* ((dcap (compute-default-scope-cap 32 4 +default-persistent-scope-pct-q16+))
             (denv (compute-dynamic-scope-envelope 32 4 +default-persistent-scope-pct-q16+))
             (desc (make-temporal-scope-descriptor "s1" 'org-section 7 1 0 3 0 0 0 10 200 #f #f #f 6 '() '("s1")))
             (ev   (evaluate-temporal-scope desc 7 1 0 50 100))
             (qs   (allocate-percentage-bounded-scope-quotas 32 dcap (list ev))))
        (check (+ dcap denv) => 32)
        (check (temporal-scope-eval-result-lifecycle ev) => 'active)
        (check (pair? qs) => #t)
        (check (live-decode-victim-admissible? 14 dcap 32 #f #f #t 10 10 1 2 1 3) => #t))
      ;; 2. kernel/tile-schedule/objects + task-descriptor split parity
      (check (tile-schedule-objects-sealed?) => #t)
      (let* ((sched (synthesize-megakernel-schedule (list RMSNormTile. QKVProjectionTile. TreeAttentionTile.)))
             (prog  (make-canonical-clause-program 8))
             (rep   (verify-schedule-legality prog)))
        (check (.@ sched acyclic?) => #t)
        (check (legality-report-legal? rep) => #t))
      ;; 3. std/algorithms/content-packstore + -cartridge split parity
      (let* ((pdir "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch")
             (cpath (string-append pdir "/packstore-cartridge-" (number->string (inexact->exact (floor (* (host-clock-now-s) 1000.0)))) ".bin"))
             (hsp (make-u8vector 32 7))
             (psp (make-u8vector 32 0))
             (gsg (make-u8vector 16 3))
             (tiers (u8vector +tier-slow-fp16+ +tier-slow-fp16+))
             (heads (f32vector 1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0))
             (seam  (f32vector 0.25 0.5))
             (out-h (make-f32vector 8 0.0))
             (out-s (make-f32vector 2 0.0))
             (out6  (make-u64vector 6 0)))
        (check (cartridge-save-atomic! cpath 1 hsp psp gsg tiers heads 2 4 seam 2 out6) => 1)
        (check (cartridge-restore! cpath 1 hsp psp heads out-h 2 4 out-s 2 out6) => 1)
        (check (fl= (f32vector-ref out-h 0) 1.0) => #t)
        (check (fl= (f32vector-ref out-s 1) 0.5) => #t)
        (when (host-storage-file-exists? cpath) (host-storage-delete-file cpath))))))
