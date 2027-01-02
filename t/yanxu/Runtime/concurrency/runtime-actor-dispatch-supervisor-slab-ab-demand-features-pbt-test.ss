;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Verification Suite for Five Converged Pure-Runtime
;;; Yuanxu Features (Zero Server Forwarding Shims):
;;;   1. `(concurrency +actor-dispatch-pool)` (`ActorDispatchPoolIface`)
;;;   2. `(concurrency +adaptive-actor-supervisor)` (`AdaptiveActorSupervisorIface`)
;;;   3. `(emmu-kv +pd-slab-stage)` (`PdSlabStageIface`)
;;;   4. `(emmu-kv +packstore-ab-rotation)` (`PackstoreAbRotationIface`)
;;;   5. `(continuation +demand-ascent)` (`ContinuationDemandAscentIface`)

(import :std/test
        :std/sync/completion
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/types
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        (prefix-in :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/interface adp.)
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/types
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        (prefix-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/interface aas.)
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/types
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/interface pds.)
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/types
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/rotation
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/interface pab.)
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/types
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        (prefix-in :tao3k/kontinuum/runtime/continuation/features/demand-ascent/interface cda.)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/reasoning/temporal-causality/store)

(export runtime-actor-dispatch-supervisor-slab-ab-demand-features-pbt-test)

(def (%alist-v al k)
  (let ((p (assq k al))) (and p (cdr p))))

(def (%mk-pbt-demand keys)
  (make-frame-demand-descriptor
    keys #f 0 0 0 "pbt-demand" 1 '()
    (map (lambda (k) (cons k 4)) keys)))

(def (%mk-pbt-cont-fns)
  (let ((st (make-fx-counter +CONT-STATE-PENDING+)))
    (values
      (lambda () (fx-counter-ref st))
      (lambda () (fx= (fx-counter-ref st) +CONT-STATE-PENDING+))
      (lambda ()
        (fx= (fx-counter-cas! st +CONT-STATE-PENDING+ +CONT-STATE-ABORTED+)
             +CONT-STATE-PENDING+)))))

(def runtime-actor-dispatch-supervisor-slab-ab-demand-features-pbt-test
  (test-suite "Runtime five-feature convergence: dispatch-pool, supervisor, pd-slab-stage, packstore-ab-rotation, demand-ascent"

    (test-case "1. Zero-shim physical deletion of all 8 retired server files"
      (for-each
        (lambda (retired)
          (check (file-exists? retired) => #f))
        '("server/actor-protocol/actor-dispatch-pool.ss"
          "server/actor-protocol/adaptive-actor-types.ss"
          "server/actor-protocol/adaptive-actor-supervisor.ss"
          "server/actor-protocol/serving-supervisor-runtime.ss"
          "server/actor-protocol/pd-slab-stage.ss"
          "server/http-plane/features/cluster-gateway/packstore-ab-rotation.ss"
          "server/scheduler-plane/features/continuation-session/continuation-demand-ascent.ss"
          "server/scheduler-plane/plane-roots.ss")))

    (test-case "2. Yuanxu Feature descriptors expose required contracts and dependencies"
      (check (object? adp.Feature) => #t)
      (check (.@ adp.Feature requires) => '(concurrency/adaptive-actor-plan))
      (check (object? aas.Feature) => #t)
      (check (.@ aas.Feature requires) => '(concurrency/adaptive-actor-plan concurrency/actor-dispatch-pool))
      (check (object? pds.Feature) => #t)
      (check (.@ pds.Feature requires) => '(emmu-kv/slab-buffer-pool))
      (check (object? pab.Feature) => #t)
      (check (.@ pab.Feature requires) => '(emmu-kv/ascent-governance emmu-kv/packstore-integrity-guard))
      (check (object? cda.Feature) => #t)
      (check (.@ cda.Feature requires) => '(continuation/control-sync-governor)))

    (test-case "3. (concurrency +actor-dispatch-pool) ActorDispatchPoolIface worker sizing, lifecycle, and exact-once direct-forward"
      (let ((iface (make-actor-dispatch-pool-iface)))
        ;; Antitone in pressure, strictly >= 1, bounded by max-cap
        (let ((w-low  (ActorDispatchPoolIface-compute-workers iface 8 4 0 16 #f))
              (w-med  (ActorDispatchPoolIface-compute-workers iface 8 4 1 16 #f))
              (w-high (ActorDispatchPoolIface-compute-workers iface 8 4 2 16 #f))
              (w-het  (ActorDispatchPoolIface-compute-workers iface 8 4 0 16 #t)))
          (check (>= w-low 1) => #t)
          (check (>= w-low w-med) => #t)
          (check (>= w-med w-high) => #t)
          (check (>= w-high 1) => #t)
          (check (>= w-het w-low) => #t)
          (check (<= w-het 16) => #t))
        ;; Live pool lifecycle
        (let ((pool (ActorDispatchPoolIface-start-pool! iface 'pbt-dispatch-pool 2)))
          (check (ActorDispatchPoolIface-pool-closed? iface pool) => #f)
          (check (ActorDispatchPoolIface-pool-worker-count iface pool) => 2)
          (check (ActorDispatchPoolIface-pool-inflight iface pool) => 0)
          (let ((st (ActorDispatchPoolIface-pool-stats iface pool)))
            (check (%alist-v st 'workers) => 2)
            (check (%alist-v st 'closed?) => #f))
          (ActorDispatchPoolIface-pool-close! iface pool)
          (check (ActorDispatchPoolIface-pool-closed? iface pool) => #t))
        ;; Direct-forward target rejects stale seqno and duplicate reply
        (let ((tgt (ActorDispatchPoolIface-make-direct-forward-target iface #f 42)))
          (ActorDispatchPoolIface-direct-forward-invoke! iface tgt 41 '(ok . stale))
          (ActorDispatchPoolIface-direct-forward-invoke! iface tgt 42 '(ok . first))
          (ActorDispatchPoolIface-direct-forward-invoke! iface tgt 42 '(ok . dup))
          (let ((ts (ActorDispatchPoolIface-direct-forward-stats iface tgt)))
            (check (%alist-v ts 'handled) => #t)
            (check (%alist-v ts 'rejected-stale) => 1)
            (check (%alist-v ts 'suppressed-dup) => 1)))))

    (test-case "4. (concurrency +adaptive-actor-supervisor) AdaptiveActorSupervisorIface dispatch, batch, shard sizing, and burst actor"
      (let ((iface (make-adaptive-actor-supervisor-iface)))
        ;; Antitone coordinator and distiller shard bounds
        (let ((c0 (AdaptiveActorSupervisorIface-compute-coordinator-shards iface 8 4096 0 64))
              (c1 (AdaptiveActorSupervisorIface-compute-coordinator-shards iface 8 4096 90 64))
              (d0 (AdaptiveActorSupervisorIface-compute-distiller-shards iface 8 4096 0 64)))
          (check (>= c0 1) => #t)
          (check (>= c0 c1) => #t)
          (check (>= c1 1) => #t)
          (check (>= d0 1) => #t)
          (check (<= d0 c0) => #t))
        ;; Live supervisor call and batch dispatch
        (let ((sup (AdaptiveActorSupervisorIface-start-supervisor! iface)))
          (check (AdaptiveActorSupervisorIface-supervisor-closed? iface sup) => #f)
          (let ((r1 (AdaptiveActorSupervisorIface-dispatch-call! iface sup (lambda () (+ 20 22))))
                (rb (AdaptiveActorSupervisorIface-dispatch-batch!
                      iface sup
                      (list (lambda () 10) (lambda () 20) (lambda () 30)))))
            (check r1 => 42)
            (check rb => '#(10 20 30)))
          (check (list? (AdaptiveActorSupervisorIface-supervisor-stats iface sup)) => #t)
          (check (AdaptiveActorSupervisorIface-stop-supervisor! iface sup) => #t)
          (check (AdaptiveActorSupervisorIface-supervisor-closed? iface sup) => #t))
        ;; Event burst actor start & stop
        (let ((act (AdaptiveActorSupervisorIface-spawn-event-burst-actor!
                     iface 'pbt-burst-actor (lambda (_ev) (void)))))
          (AdaptiveActorSupervisorIface-stop-event-burst-actor! iface act)
          (check (event-burst-actor? act) => #t))))

    (test-case "5. (emmu-kv +pd-slab-stage) PdSlabStageIface Treiber staging, take, and disconnect purge"
      (let* ((iface (make-pd-slab-stage-iface))
             (pool  (make-slab-pool 64 8))
             (sid   "pbt-stage-alpha"))
        (PdSlabStageIface-bind-pool! iface sid pool)
        (let ((b0 (u8vector 1 2 3 4))
              (b1 (u8vector 5 6 7 8)))
          (check (PdSlabStageIface-put! iface sid "peer-a" 101 0 b0) => #t)
          (check (PdSlabStageIface-put! iface sid "peer-a" 101 1 b1) => #t)
          (let-values (((ready? slabs cnt bts)
                        (PdSlabStageIface-try-take-ready! iface sid 101 2)))
            (check ready? => #t)
            (check cnt => 2)
            (check bts => 8)
            (check (length slabs) => 2)))
        ;; Put and disconnect purge by peer-did
        (check (PdSlabStageIface-put! iface sid "peer-drop" 202 0 (u8vector 9 9 9)) => #t)
        (let ((purged (PdSlabStageIface-purge-peer! iface "peer-drop" sid)))
          (check purged => 1))
        (let ((st (PdSlabStageIface-stats iface)))
          (check (list? st) => #t)
          (check (>= (%alist-v st 'received-total) 3) => #t))
        (PdSlabStageIface-bind-pool! iface sid #f)))

    (test-case "6. (emmu-kv +packstore-ab-rotation) PackstoreAbRotationIface prev-path, atomic write, and primary self-heal"
      (let* ((iface (make-packstore-ab-rotation-iface))
             (dir   "/tmp/kont-pbt-packstore-ab-rotation")
             (mpath (string-append dir "/manifest.json"))
             (ppath (PackstoreAbRotationIface-prev-path iface mpath)))
        (create-directory* dir)
        (check ppath => (string-append mpath ".prev"))
        (PackstoreAbRotationIface-write-atomic-bytes! iface ppath "{\"generation\":7}")
        (check (PackstoreAbRotationIface-read-manifest-string iface ppath) => "{\"generation\":7}")
        (PackstoreAbRotationIface-write-atomic-bytes! iface mpath "corrupt")
        (check (PackstoreAbRotationIface-self-heal-primary! iface mpath ppath) => #t)
        (check (PackstoreAbRotationIface-read-manifest-string iface mpath) => "{\"generation\":7}")
        (when (file-exists? mpath) (delete-file mpath))
        (when (file-exists? ppath) (delete-file ppath))))

    (test-case "7. (continuation +demand-ascent) ContinuationDemandAscentIface stratified Datalog reachability and immune siblings"
      (let* ((iface (make-continuation-demand-ascent-iface))
             (reg   (make-parked-continuation-registry))
             (fa    (canon-fact-id "fact_alpha"))
             (fb    (canon-fact-id "fact_beta"))
             (fc    (canon-fact-id "fact_gamma")))
        (let-values (((sf1 iv1 af1) (%mk-pbt-cont-fns))
                     ((sf2 iv2 af2) (%mk-pbt-cont-fns))
                     ((sf3 iv3 af3) (%mk-pbt-cont-fns)))
          (let* ((e1  (registry-register! reg 'br-alpha 1 (%mk-pbt-demand (list fa)) sf1 iv1 af1))
                 (e2  (registry-register! reg 'br-beta  2 (%mk-pbt-demand (list fb)) sf2 iv2 af2))
                 (e3  (registry-register! reg 'br-gamma 3 (%mk-pbt-demand (list fc)) sf3 iv3 af3))
                 (k1  (parked-cont-entry-id e1))
                 (k2  (parked-cont-entry-id e2))
                 (k3  (parked-cont-entry-id e3))
                 ;; fact_alpha -> fact_beta derivation edge, retract fact_alpha => k1 & k2 affected, k3 immune!
                 (rep (ContinuationDemandAscentIface-analyze-parked
                        iface reg (list fa) (list fc) (list (cons fa fb)))))
            (check (cont-ascent-demand-report? rep) => #t)
            (check (and (memv k1 (cont-ascent-demand-report-affected-cont-ids rep)) #t) => #t)
            (check (and (memv k2 (cont-ascent-demand-report-affected-cont-ids rep)) #t) => #t)
            (check (and (memv k3 (cont-ascent-demand-report-immune-cont-ids rep)) #t) => #t)
            (check (and (memv k3 (cont-ascent-demand-report-frontier-closed-ids rep)) #t) => #t)
            ;; Verify fact-response invalidation bridge through ContinuationDemandAscentIface
            (let* ((resp (hash ("invalidation_plan" (hash ("affected_conclusion_identities" '())))))
                   (jh   (ContinuationDemandAscentIface-invalidate-from-fact-response!
                           iface reg "fact_gamma" resp #f #f #t)))
              (check (hash-table? jh) => #t)
              (check (hash-ref jh "affected_count") => 1)
              (check (hash-ref jh "immune_count") => 2))
            (registry-unregister! reg k1)
            (registry-unregister! reg k2)
            (registry-unregister! reg k3)))))

    (test-case "8. worker-io-lane completion faults, adaptive-actor lifecycle-faults, and race-cancel-fence wake_faults"
      ;; 1. Worker I/O lane accounts pre-settled completion post failure instead of silently dropping
      (io-lane-reset!)
      (unwind-protect
        (begin
          (io-lane-start! 1)
          (let ((pre (make-completion 'already-settled))
                (done (make-completion 'io-thunk-ran)))
            (completion-post! pre 'prior-val)
            (check (io-lane-completion-fault-count) => 0)
            (io-lane-submit! 'fault-probe (lambda () (completion-try-post! done #t) 'ok) pre)
            (completion-wait! done)
            ;; Wait for worker to finish posting into pre-settled completion
            (let lp ((n 0))
              (when (and (fx< n 200) (fx< (io-lane-completion-fault-count) 1))
                (thread-yield!)
                (lp (fx+ n 1))))
            (check (fx>= (io-lane-completion-fault-count) 1) => #t)
            (check (fx>= (io-lane-teardown-fault-count) 0) => #t)))
        (io-lane-shutdown!))
      ;; 2. Adaptive actor telemetry exposes lifecycle-faults slot 14
      (let ((snap (adaptive-actor-telemetry-snapshot)))
        (check (integer? (%alist-v snap 'lifecycle-faults)) => #t))
      ;; 3. Race cancel fence exposes inline atomic wake_faults counter
      (let* ((rf (new-race-cancel-fence 16))
             (st (race-fence-stats rf)))
        (check (%alist-v st 'wake_faults) => 0)
        (check (race-cancel-with-epoch! rf "race-fault-check" 1) => #t)
        (check (%alist-v (race-fence-stats rf) 'cancels_total) => 1)
        (check (%alist-v (race-fence-stats rf) 'wake_faults) => 0)))))
