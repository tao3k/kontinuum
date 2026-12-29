;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(concurrency +worker-io-lane)` (`WorkerIoLaneIface`)
;;;   2. `(emmu-kv +certified-orchestrator)` (`CertifiedOrchestratorIface`)
;;;   3. `(residency +moe-strata-cache)` (`MoeStrataCacheIface`)
;;;   4. `(residency +spec-tree-actors)` (`SpecTreeActorsIface`)
;;;   5. `(residency +think-continuation-trap)` (`ThinkContinuationTrapIface`)
;;;   6. `(residency +oopp-wave-sync)` (`OoppWaveBridgeIface`)
;;;   7. Physical deletion of all six retired `server/` modules (zero shims).

(import :std/test
        :std/sync/completion
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/types
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/objects
        :tao3k/kontinuum/runtime/residency/features/certified-orchestrator/types
        :tao3k/kontinuum/runtime/residency/features/certified-orchestrator/orchestrator
        :tao3k/kontinuum/runtime/residency/features/certified-orchestrator/objects
        :tao3k/kontinuum/runtime/continuation/features/think-trap/types
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/types
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/objects
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/types
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/objects
        :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/types
        :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/trap
        :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/objects
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/types
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/wave-sync
        :tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/objects
        :tao3k/kontinuum/runtime/emmu-kv/async-overlap-orchestrator
        :std/sync/atomic)

(export runtime-io-orchestrator-moe-spectree-think-oopp-bridge-features-pbt-test)

(def (%lcg-next (s : :fixnum)) => :fixnum
  (modulo (+ (* s 1103515245) 12345) 1073741824))

(def runtime-io-orchestrator-moe-spectree-think-oopp-bridge-features-pbt-test
  (test-suite "Single-Authority Runtime Io/Orchestrator/Moe/SpecTree/Think/OoppBridge Yuanxu Features PBT"

    (test-case "1. (concurrency +worker-io-lane) WorkerIoLaneIface submit, completion & shutdown"
      (let ((iface (.@ ConcurrencyWorkerIoLaneExports worker-io-lane-iface)))
        (check (WorkerIoLaneIface? iface) => #t)
        (WorkerIoLaneIface-reset! iface)
        (let ((n (WorkerIoLaneIface-start! iface 2)))
          (check (fx>= n 1) => #t)
          (check (WorkerIoLaneIface-closing? iface) => #f)
          (try
            (let ((c (make-completion 'io-pbt)))
              (WorkerIoLaneIface-submit! iface 'pbt-echo (lambda () 42) c 2)
              (check (completion-wait! c) => '(ok . 42)))
            (check (fx>= (WorkerIoLaneIface-submitted-count iface) 1) => #t)
            (check (fx>= (WorkerIoLaneIface-completed-count iface) 1) => #t)
            (check (pair? (WorkerIoLaneIface-telemetry-entries iface)) => #t)
            (finally
              (WorkerIoLaneIface-shutdown! iface)))
          (check (WorkerIoLaneIface-active-count iface) => 0))))

    (test-case "2. (emmu-kv +certified-orchestrator) CertifiedOrchestratorIface manifests & evacuation lifecycle"
      (let ((iface (.@ ContinuationCertifiedOrchestratorExports certified-orchestrator-iface)))
        (check (CertifiedOrchestratorIface? iface) => #t)
        (check (fx>= (CertifiedOrchestratorIface-schema-epoch iface) 1) => #t)
        (check (pair? (CertifiedOrchestratorIface-tail-manifest iface)) => #t)
        (check (pair? (CertifiedOrchestratorIface-failover-guard-manifest iface)) => #t)
        (check (pair? (CertifiedOrchestratorIface-migration-manifest iface)) => #t)
        (let* ((sess (CertifiedOrchestratorIface-start-evacuation-migration
                       iface "tenant-a" "sess-pbt-1" 101 1 64 16 16 1))
               (ep   (CertifiedOrchestratorIface-schema-epoch iface)))
          (check (CertifiedEvacuationSession? sess) => #t)
          (check (CertifiedOrchestratorIface-evacuation-transparent? iface sess) => #t)
          (check (CertifiedOrchestratorIface-evacuation-migration-admitted? iface sess #f ep) => #t)
          (CertifiedOrchestratorIface-invalidate-evacuation! iface sess)
          (let-values (((ok? code _detail)
                        (CertifiedOrchestratorIface-resume-evacuation-migration!
                          iface sess "peer-b" #f ep)))
            (check ok? => #f)
            (check code => 409)))))

    (test-case "3. (residency +moe-strata-cache) MoeStrataCacheIface packed-word PBT & lifecycle"
      (let ((iface (.@ ResidencyMoeStrataCacheExports moe-strata-cache-iface)))
        (check (MoeStrataCacheIface? iface) => #t)
        (let lp ((i 0) (st 20260719))
          (when (fx< i 64)
            (let* ((st1   (%lcg-next st))
                   (tier  (fxmodulo st1 3))
                   (st2   (%lcg-next st1))
                   (pins  (fxmodulo st2 128))
                   (st3   (%lcg-next st2))
                   (epoch (fxmodulo st3 4096))
                   (w     (MoeStrataCacheIface-pack-word iface tier pins epoch)))
              (check (MoeStrataCacheIface-word-tier iface w) => tier)
              (check (MoeStrataCacheIface-word-pins iface w) => pins)
              (check (MoeStrataCacheIface-word-epoch iface w) => epoch)
              (lp (fx+ i 1) st3))))
        (check (fx>= (MoeStrataCacheIface-prefetch-suppressions iface) 0) => #t)
        (check (hash-table? (MoeStrataCacheIface-telemetry iface #f)) => #t)))

    (test-case "4. (residency +spec-tree-actors) SpecTreeActorsIface parallel frontier & winning path"
      (let ((iface (.@ ResidencySpecTreeActorsExports spec-tree-actors-iface)))
        (check (SpecTreeActorsIface? iface) => #t)
        (check (fx>= (SpecTreeActorsIface-default-worker-count iface) 1) => #t)
        (let* ((f  (SpecTreeActorsIface-create-frontier iface 10 16))
               (i1 (SpecTreeActorsIface-atomic-append! iface f 0 20))
               (i2 (SpecTreeActorsIface-atomic-append! iface f i1 30))
               (md (SpecTreeActorsIface-finalize! iface f)))
          (check (fx>= i1 1) => #t)
          (check (fx> i2 i1) => #t)
          (check md => 2)
          (check (SpecTreeActorsIface-frontier-node-count iface f) => 3)
          (let ((pool (SpecTreeActorsIface-spawn-actor-pool! iface 2)))
            (try
              (let-values (((pf pmd)
                            (SpecTreeActorsIface-build-parallel!
                              iface pool 10 '((20 30) (21 31)) 16)))
                (let ((pn (SpecTreeActorsIface-frontier-node-count iface pf)))
                  (check (fx>= pn 5) => #t)
                  (check (fx>= pmd 2) => #t)))
              (finally
                (SpecTreeActorsIface-stop-actor-pool! iface pool)))
            (check (hash-table? (SpecTreeActorsIface-telemetry iface)) => #t)))))

    (test-case "5. (residency +think-continuation-trap) ThinkContinuationTrapIface exact-lossless loop"
      (let ((iface (.@ ResidencyThinkContinuationTrapExports think-continuation-trap-iface)))
        (check (ThinkContinuationTrapIface? iface) => #t)
        (let* ((pol    (make-exact-lossless-think-policy))
               (oracle (make-closure-think-fact-oracle-iface
                         (lambda (_s _v _k) #f) (lambda () 1) (lambda (_s) 1)))
               (probe  (make-closure-think-convergence-probe-iface
                         (lambda (step _hid) step)))
               (steps  0)
               (res (ThinkContinuationTrapIface-run-governed-loop!
                      iface pol oracle probe
                      (lambda (idx _facts)
                        (set! steps (fx+ steps 1))
                        (if (fx< idx 3)
                          (list 'token (fx+ 100 idx) #f)
                          #f))
                      16 #f)))
          (check (think-turn-outcome? res) => #t)
          (check (think-turn-outcome-status res) => 'natural-complete)
          (check (think-turn-outcome-think-steps res) => 3)
          (check (fx= steps 4) => #t))))

    (test-case "6. (residency +oopp-wave-sync) OoppWaveBridgeIface RMSNorm & disconnect abort handler"
      (let ((iface (.@ ResidencyOoppWaveBridgeExports oopp-wave-bridge-iface)))
        (check (OoppWaveBridgeIface? iface) => #t)
        (let* ((x   (f32vector 1.0 1.0 1.0 1.0))
               (wn  (f32vector 2.0 2.0 2.0 2.0))
               (out (OoppWaveBridgeIface-compute-cached-rmsnorm iface x wn 1 4 1e-6)))
          (check (f32vector? out) => #t)
          (check (f32vector-length out) => 4)
          (check (< (abs (- (f32vector-ref out 0) 2.0)) 1e-3) => #t))
        (let* ((ab-box (make-atomic-box 0))
               (h      (OoppWaveBridgeIface-make-disconnect-abort-handler iface (lambda (_k) #f) ab-box))
               (ht     (list->hash-table-eq (list h)))
               (res    (with-effect-handlers
                         ht
                         (lambda ()
                           (perform! 'sse/check-alive (list 2 "step-two" 7))
                           'unreachable))))
          (check (hash-table? res) => #t)
          (check (hash-ref res "status") => 'aborted-sse-disconnect)
          (check (hash-ref res "stages_skipped") => 3)
          (check (fx= (atomic-box-ref ab-box) 1) => #t))
        (let ((mh (OoppWaveBridgeIface-make-hysteresis-migration-handler
                    iface (compile-emmu-tier-hysteresis-policy 7000 3000 2 8))))
          (check (pair? mh) => #t)
          (check (eq? (car mh) 'emmu/migrate-block-tiers) => #t)
          (check (procedure? (cdr mh)) => #t))))

    (test-case "7. Zero retired server modules remain on disk"
      (for-each
        (lambda (retired)
          (check (file-exists? retired) => #f))
        '("server/compute-plane/worker-io-lane.ss"
          "server/http-plane/emmu-certified-continuation-orchestrator.ss"
          "runtime/emmu-kv/features/kv-tiering-projection/moe-strata-cache.ss"
          "server/scheduler-plane/features/speculative-cascade/spec-tree-actors.ss"
          "server/scheduler-plane/features/continuation-session/think-continuation-trap.ss"
          "server/http-plane/features/microkernel-gateway/sse-bridge.ss")))))
