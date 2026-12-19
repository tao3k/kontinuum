;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based, Complexity, Benchmark, Red-Team & Multi-Actor Stress Tests
;;; for Single-Authority EMMU Federated Fabric and Total Zero-Raw-Mutex Runtime
;;; Convergence (`(emmu +federated-fabric)`).

(import :std/test
        :std/sync/threads
        (only-in :std/sync/atomic make-atomic-fxbox atomic-fxbox-fetch-add! atomic-fxbox-ref memory-order)
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element? validate)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/recurrent-state/objects
        :tao3k/kontinuum/runtime/residency/types
        :tao3k/kontinuum/runtime/residency/objects
        :tao3k/kontinuum/runtime/emmu-kv/durable-checkpoint-codec
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank
        :tao3k/kontinuum/runtime/emmu-kv/streaming-silicon-fabric
        :tao3k/kontinuum/runtime/residency/federated-fabric
        :tao3k/kontinuum/runtime/residency/features/federated-fabric/types
        :tao3k/kontinuum/runtime/residency/features/federated-fabric/objects)

(export federated-fabric-single-authority-convergence-pbt-test)

(def (%make-temp-dir tag)
  (let ((dir (string-append "/tmp/kont-emmu-fed-fabric-" tag "-" (number->string (##os-getpid)))))
    (dsc-ensure-dir! dir)
    dir))

(def (%mock-open-ok _nl _ne _hd _sf _sh _ml _tk _vs _mr _mc)
  (values 101 202))

(def (%mock-open-fail _nl _ne _hd _sf _sh _ml _tk _vs _mr _mc)
  (values 0 0))

(define-algorithm-spec EmmuFederatedFabricConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: EmmuFederatedFabricCoordinator.)
  (feature: 'emmu-single-authority-federated-fabric)
  (properties
    (property "dedup-peer-evacuation-enforces-physical-ceiling-and-conservation" (spec)
      (trials: 60)
      (seed: 20261231)
      ((req-n      (gen-fixnum-range 1 12))
       (dup-factor (gen-fixnum-range 1 4))
       (cap-pp     (gen-fixnum-range 1 3)))
      (let* ((rec (make-federated-quorum-reconciler "pbt-node"))
             (sessions (let lp ((i 0) (acc '()))
                         (if (>= i req-n) acc (lp (+ i 1) (cons (string-append "s" (number->string i)) acc)))))
             (peers (let lp ((i 0) (acc '()))
                      (if (>= i dup-factor) acc (lp (+ i 1) (cons "peer-only" acc))))))
        (let-values (((ok? _code _st assigned deferred _ceil)
                      (federated-reconciler-plan-evacuation!
                        rec "pbt-batch" 42 sessions peers max-sessions-per-peer: cap-pp)))
          (and ok?
               (<= (length assigned) cap-pp)
               (= (+ (length assigned) (length deferred)) req-n)))))

    (property "cow-reclaim-exact-once-and-valid-tier-conservation" (spec)
      (trials: 60)
      (seed: 20261232)
      ((n-blks    (gen-fixnum-range 1 5))
       (tier-idx  (gen-fixnum-range 0 4)))
      (let* ((pool (create-kv-pool 32))
             (root (let lp ((i 0) (cur (make-initial-state pool PagedKVState. "m")))
                     (if (>= i n-blks)
                       cur
                       (lp (+ i 1) (state-append-token cur (string-append "t" (number->string i)))))))
             (child (state-append-token (state-fork root) "child-tok"))
             (target (case tier-idx
                       ((0) 'hbm) ((1) 'dram) ((2) 'rdma)
                       ((3) 'unknown-invalid-tier) (else 'bogus))))
        (for-each (lambda (bid) (kv-pool-set-tier! pool bid target)) (state-block-ids root))
        (let* ((f1 (state-reclaim! child))
               (f2 (state-reclaim! child))
               (stats-mid (kv-pool-stats pool))
               (live-mid (cdr (assq 'live-blocks stats-mid)))
               (tier-sum (+ (cdr (assq 'hbm-blocks stats-mid))
                            (cdr (assq 'dram-blocks stats-mid))
                            (cdr (assq 'rdma-blocks stats-mid))))
               (f3 (state-reclaim! root))
               (live-end (cdr (assq 'live-blocks (kv-pool-stats pool)))))
          (and (= f1 1) (= f2 0) (= live-mid n-blks)
               (= tier-sum live-mid) (= f3 n-blks) (= live-end 0)))))

    (property "tenant-isolated-bloom-and-future-timestamp-gossip-rejected" (spec)
      (trials: 60)
      (seed: 20261233)
      ((now-ms  (gen-fixnum-range 1 5000))
       (skew-ms (gen-fixnum-range 1 5000))
       (hi      (gen-fixnum-range 10 9000)))
      (let* ((mesh (make-federated-bloom-inventory-mesh "pbt-bloom" cluster-id: "cls"))
             (_ (federated-bloom-mesh-register-local-prefix! mesh 101 hi 4242))
             (d101 (federated-bloom-mesh-local-digest mesh 101))
             (d202 (federated-bloom-mesh-local-digest mesh 202))
             (sent-ms (+ now-ms skew-ms))
             (fut (emmu-admit-gossip-digest
                    101 1 0 1 60000 sent-ms now-ms #t
                    (emmu-bloom-empty-hex) (cdr (assq 'bloom-hex d101)))))
        (and (emmu-bloom-contains-prefix? (cdr (assq 'bloom-hex d101)) hi 4242)
             (not (emmu-bloom-contains-prefix? (cdr (assq 'bloom-hex d202)) hi 4242))
             (= (cdr (assq 'prefix-count d202)) 0)
             (not (cdr (assq 'admitted fut)))
             (= (cdr (assq 'http-status fut)) 410))))

    (property "bridge-and-stream-enforce-tenant-isolation-and-monotonic-epochs" (spec)
      (trials: 60)
      (seed: 20261234)
      ((hi-ep (gen-fixnum-range 2 40))
       (delta (gen-fixnum-range 1 39)))
      (let* ((br  (make-distributed-protocol-bridge "pbt-br"))
             (rec (make-federated-quorum-reconciler "pbt-rec"))
             (lo-ep (max 0 (- hi-ep delta)))
             (b1 (distributed-protocol-bridge-register-session! br "s-mono" 9 "fam-x" checkpoint-epoch: hi-ep))
             (b2 (distributed-protocol-bridge-register-session! br "s-mono" 10 "fam-y" checkpoint-epoch: (+ hi-ep 5)))
             (b3 (distributed-protocol-bridge-register-session! br "s-mono" 9 "fam-x" checkpoint-epoch: lo-ep))
             (b4 (distributed-protocol-bridge-register-session! br "s-mono" 9 "fam-x" checkpoint-epoch: (+ hi-ep 1)))
             (s1 (federated-reconciler-register-stream! rec "st-mono" 9 hi-ep 2))
             (s2 (federated-reconciler-register-stream! rec "st-mono" 10 (+ hi-ep 5) 2))
             (s3 (federated-reconciler-register-stream! rec "st-mono" 9 (max 1 (- hi-ep 1)) 9)))
        (and (DistributedSessionAffinity? b1)
             (not b2)
             (not b3)
             (DistributedSessionAffinity? b4)
             (= (DistributedSessionAffinity-checkpoint-epoch b4) (+ hi-ep 1))
             (StreamReattachCheckpoint? s1)
             (not s2)
             (not s3)))))

  (complexity
    (law "wait-free-capability-manifest-lookup-o-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) (active-substrate-caps))
      (op: (_c _n) (substrate-framework-boundary-admissible?))))

  (benchmarks
    (benchmark "wait-free-capability-manifest-hotpath" (spec)
      (iters: 10000)
      (warmup: 300)
      (samples: 3)
      (max-us-per-op: 20.0)
      (setup: () (active-substrate-caps))
      (op: (_c) (active-substrate-caps)))))

(def federated-fabric-single-authority-convergence-pbt-test
  (test-suite "Runtime.emmu federated-fabric single-authority convergence & zero-raw-mutex closure"
    (verify-spec-in-test-suite! EmmuFederatedFabricConvergenceSpec.)

    (test-case "2. Yuanxu Feature contract, ResidencyScopeType, and tracked CLOS-MOP regimes"
      (let* ((base-scope ResidencyModuleIdentity.)
             (refined (EnableEmmuFederatedFabric base-scope)))
        (check (element? ResidencyScopeType base-scope) => #t)
        (check (element? ResidencyScopeType refined) => #t)
        (check (validate EmmuFederatedFabricFeatureContract refined) => refined)
        (check (eq? (.@ (.@ refined federated-fabric) coordinator)
                    EmmuFederatedFabricCoordinator.) => #t)
        (check (engine-contract-admissible? EmmuFederatedFabricCoordinator. '()) => #t)
        (let ((caps (engine-capabilities EmmuFederatedFabricCoordinator.))
              (cold (engine-specialize EmmuFederatedFabricCoordinator. ColdNoveltyServingRegime.))
              (recu (engine-specialize EmmuFederatedFabricCoordinator. RecurrentBarrierServingRegime.)))
          (check (and (memq 'zero-raw-mutex-entire-runtime-tree caps) #t) => #t)
          (check (and (memq 'exact-once-atomic-cow-reclaim-latch caps) #t) => #t)
          (check (cdr (assq 'regime-key cold)) => 'cold-novelty)
          (check (cdr (assq 'regime-key recu)) => 'recurrent-barrier)
          (check (federated-fabric-regime-guarded? 'cold-novelty) => #t)
          (check (federated-fabric-regime-guarded? 'recurrent-barrier) => #t)
          (check (federated-fabric-regime-guarded? 'unknown-regime) => #f))))

    (test-case "3. Red-Team closure: COW post-reclaim fork, symlink checkpoints, dedup SLA, and park rollback"
      ;; (a) Post-reclaim COW fork is rejected fail-closed
      (let* ((pool (create-kv-pool 16))
             (s0 (state-append-token (make-initial-state pool PagedKVState. "m") "tok"))
             (fork-err? #f))
        (check (state-reclaim! s0) => 1)
        (check (state-reclaim! s0) => 0)
        (with-catch (lambda (_e) (set! fork-err? #t))
          (lambda () (state-fork s0)))
        (check fork-err? => #t))

      ;; (b) No-follow symlink guard on durable checkpoint read & write
      (let* ((dir (%make-temp-dir "sym"))
             (secret (string-append dir "/secret.txt"))
             (link-path (string-append dir "/evil.ckpt"))
             (write-blocked? #f))
        (call-with-output-file (list path: secret truncate: #t)
          (lambda (p) (display "TOP_SECRET" p)))
        (when (file-exists? link-path) (delete-file link-path))
        (create-symbolic-link secret link-path)
        (check (dsc-read-file-string link-path) => #f)
        (with-catch (lambda (_e) (set! write-blocked? #t))
          (lambda () (dsc-write-atomic-string! link-path "overwrite")))
        (check write-blocked? => #t)
        (check (dsc-read-file-string secret) => "TOP_SECRET"))

      ;; (c) Topology governor duplicate-peer fail-closed dedup preserves conservation
      (let* ((coord (make-topology-governor-coordinator "cls-dedup"))
             (sessions (list '((session-id . "s1") (sla-tier . critical))
                             '((session-id . "s2") (sla-tier . interactive))
                             '((session-id . "s3") (sla-tier . batch))
                             '((session-id . "s4") (sla-tier . batch))))
             (dup-peers (list '((peer-id . "p-dup") (shared-prefix-blocks . 8) (total-prefix-blocks . 10)
                                (free-kv-blocks . 128) (min-required-kv-blocks . 16)
                                (active-sessions . 1) (max-sessions . 8)
                                (healthy . #t) (draining . #f) (circuit-open . #f))
                              '((peer-id . "p-dup") (shared-prefix-blocks . 2) (total-prefix-blocks . 10)
                                (free-kv-blocks . 64) (min-required-kv-blocks . 16)
                                (active-sessions . 2) (max-sessions . 8)
                                (healthy . #t) (draining . #f) (circuit-open . #f)))))
        (let-values (((ok? code rec _rc)
                      (topology-governor-plan-sla-evacuation!
                        coord "plan-dedup" 7 sessions dup-peers capacity-per-peer: 2)))
          (check ok? => #t)
          (check code => 200)
          (check (length (SlaEvacuationPlanRecord-assignments rec)) => 2)
          (check (length (SlaEvacuationPlanRecord-deferred-sessions rec)) => 2)
          (check (+ (SlaEvacuationPlanRecord-critical-admitted rec)
                    (SlaEvacuationPlanRecord-interactive-admitted rec)
                    (SlaEvacuationPlanRecord-batch-admitted rec)
                    (SlaEvacuationPlanRecord-total-deferred rec)) => 4)))

      ;; (d) Transient DualSiliconBank acquire failure rolls back parked checkpoint cleanly
      (let* ((fail-bank (make-dual-silicon-bank max-slots: 1 open-pair-fn: %mock-open-fail))
             (reg (make-resumable-wave-registry max-parked: 4))
             (pay `((n-layers . 2) (n-experts . 4) (hidden-dim . 256) (sffn . 128) (shffn . 128)
                    (top-k . 2) (vocab-size . 256) (x-logical . #f) (tokens . #f)
                    (req-domains . #f) (req-seals . #f) (spine-bits . #f) (surprise . #f)
                    (cand-ids-u32 . ,(make-u32vector 4 0)) (n-reqs . 1) (seq-len . 1)
                    (n-waves . 1) (ctx-tokens-len . 64) (audit-exact? . #f)
                    (auto-tier-requested? . #f) (total-task-tokens . 16)
                    (cand-think-elide . 0) (cand-jump-fwd . 0)
                    (allow-plane-b? . #f) (allow-plane-a? . #f)
                    (verified-milestone? . #t) (dred-clean? . #t)
                    (draft-window . 4) (k-top . 1))))
        (let-values (((pok? _pcode cp) (park-pressure-wave! reg 7 pay now-ms: 1000)))
          (check pok? => #t)
          (let* ((cid (ResumableWaveCheckpoint-checkpoint-id cp))
                 (res (resume-parked-silicon-wave!
                        fail-bank reg cid 7
                        override-uma?: #t override-avail-mib: 16384 override-pressure-level: 0
                        now-ms: 1100))
                 (tel (resumable-wave-registry-telemetry reg)))
            (check (cdr (assq 'ok? res)) => #f)
            (check (cdr (assq 'http-code res)) => 503)
            (check (ResumableWaveCheckpoint-state cp) => 'parked)
            (check (cdr (assq 'resumed-total tel)) => 0)
            (check (cdr (assq 'active-parked tel)) => 1)))))

    (test-case "4. Multi-actor stress: atomic caps, exact-once COW reclaim, lease release, and park cap"
      ;; (a) 6 actors racing wait-free active-substrate-caps & exact-once COW reclaim
      (let* ((pool (create-kv-pool 32))
             (root (state-append-token (make-initial-state pool PagedKVState. "m") "shared-root"))
             (child (state-append-token (state-fork root) "child-only"))
             (freed-sum (make-atomic-fxbox 0))
             (actors
              (map (lambda (idx)
                     (spawn/name (string->symbol (string-append "cow-caps-actor-" (number->string idx)))
                       (lambda ()
                         (let ((caps (active-substrate-caps)))
                           (unless (substrate-caps-valid? caps)
                             (error "invalid caps"))
                           (let ((f (state-reclaim! child)))
                             (atomic-fxbox-fetch-add! freed-sum f (memory-order acquire-release)))))))
                   '(1 2 3 4 5 6))))
        (for-each thread-join! actors)
        (check (atomic-fxbox-ref freed-sum (memory-order acquire)) => 1)
        (check (cdr (assq 'live-blocks (kv-pool-stats pool))) => 1)
        (check (state-reclaim! root) => 1)
        (check (cdr (assq 'live-blocks (kv-pool-stats pool))) => 0))

      ;; (b) 6 actors racing DualSiliconLease exact-once atomic release
      (let* ((close-cnt (make-atomic-fxbox 0))
             (bank (make-dual-silicon-bank
                     max-slots: 2
                     open-pair-fn: %mock-open-ok
                     close-pair-fn: (lambda (_r _h) (atomic-fxbox-fetch-add! close-cnt 1 (memory-order acquire-release))))))
        (let-values (((ok? _code lease)
                      (dual-silicon-bank-acquire! bank 7 2 4 256 128 128 4 2 256 1 4)))
          (check ok? => #t)
          (dual-silicon-bank-drain! bank)
          (let ((actors
                 (map (lambda (idx)
                        (spawn/name (string->symbol (string-append "lease-rel-actor-" (number->string idx)))
                          (lambda () (dual-silicon-bank-release! bank lease))))
                      '(1 2 3 4 5 6))))
            (for-each thread-join! actors)
            (check (atomic-fxbox-ref close-cnt (memory-order acquire)) => 1)
            (check (cdr (assq 'conservation-ok? (dual-silicon-bank-telemetry bank))) => #t))))

      ;; (c) 6 actors racing streaming-silicon-fabric park-pressure max-sessions=3 ceiling
      (let* ((bank (make-dual-silicon-bank max-slots: 2 open-pair-fn: %mock-open-ok))
             (reg  (make-streaming-silicon-fabric-registry max-sessions: 3))
             (ok-cnt (make-atomic-fxbox 0))
             (rej-cnt (make-atomic-fxbox 0))
             (actors
              (map (lambda (idx)
                     (spawn/name (string->symbol (string-append "ssf-park-actor-" (number->string idx)))
                       (lambda ()
                         (let-values (((ok? code _ct _body _meta)
                                       (start-streaming-silicon-wave!
                                         bank reg 7
                                         n-layers: 2 n-experts: 4 hidden-dim: 256 sffn: 128 shffn: 128
                                         vocab-size: 256 n-reqs: 1 cand-count: 4
                                         override-uma?: #t override-avail-mib: 1024 override-pressure-level: 2
                                         now-ms: 1000)))
                           (if ok?
                             (atomic-fxbox-fetch-add! ok-cnt 1 (memory-order acquire-release))
                             (when (= code 503)
                               (atomic-fxbox-fetch-add! rej-cnt 1 (memory-order acquire-release))))))))
                   '(1 2 3 4 5 6))))
        (for-each thread-join! actors)
        (let ((tel (streaming-silicon-fabric-telemetry reg)))
          (check (atomic-fxbox-ref ok-cnt (memory-order acquire)) => 3)
          (check (atomic-fxbox-ref rej-cnt (memory-order acquire)) => 3)
          (check (cdr (assq 'parked-sessions tel)) => 3))))))
