;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; End-to-End Verification for Complete Lower-Tier Closure (`std` & `compiler`),
;;; Authentic `:clan/poo/mop` Capability Protocol (`contract-and` registration
;;; gate, `policy-append` diagnostics, open `.derive`/`.mix` single-slot
;;; overrides, CLOS multi-dispatch sentinels), Tier-1 Atomic One-Shot Cell
;;; Linearity, and Rollback KV Conservation (Lean 4 Theorems 62-65).

(import :std/test
        (only-in :clan/poo/object .o .@ .call .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/capability-mop
        :tao3k/kontinuum/std/contracts/gpu-tape-capability
        :tao3k/kontinuum/std/contracts/compiler-exec-capability
        :tao3k/kontinuum/std/cache/interface
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/continuation/objects
        :tao3k/kontinuum/runtime/recurrent-state/objects
        :tao3k/kontinuum/compiler/extension-registry/objects
        :tao3k/kontinuum/compiler/contract-decoder/types
        :tao3k/kontinuum/compiler/contract-decoder/objects
        :tao3k/kontinuum/compiler/live-evolution/objects)

(export lower-tier-closure-and-capability-test)

(def lower-tier-closure-and-capability-test
  (test-suite "Compiler.lower-tier-closure-and-capability"

    (test-case "Theorem 63 & 65: CLOS-MOP contract-and registration gate, policy-append & single-slot .derive override"
      (let ((saved-batch (active-compiler-batch-exec-capability))
            (saved-bitset (active-compiler-bitset-capability))
            (saved-metal (active-compiler-metal-eval-capability))
            (saved-cont (active-compiler-continuation-capability))
            (saved-kv (active-compiler-recurrent-kv-capability)))
        (unwind-protect
          (begin
            ;; Live registered provider satisfies CLOS `contract-and` & `policy-append`
            (check (engine-contract-admissible? saved-kv 'audit) => #t)
            (check (and (memq 'compiler.recurrent-kv (engine-capabilities saved-kv)) #t) => #t)
            (check (assq 'slice (engine-diagnostics saved-kv 'audit)) => '(slice . compiler.recurrent-kv))

            ;; Theorem 65: Malformed prototype (missing op slots / non-procedure slot) is
            ;; rejected by CLOS `contract-and` at registration without touching the registry
            (let ((malformed (.mix (.o provider-id: 'bad-provider
                                       registered?: #t
                                       create: 'not-a-procedure)
                                   CompilerBitsetCap.)))
              (check (engine-contract-admissible? malformed 'register) => #f)
              (check (with-catch (lambda (_e) 'contract-and-rejected)
                       (lambda () (register-compiler-bitset-capability! malformed)))
                     => 'contract-and-rejected)
              (check (active-compiler-bitset-capability) => saved-bitset))

            ;; Clearing recurrent-kv leaves peer slices untouched and fails closed
            (unregister-compiler-recurrent-kv-capability!)
            (check (active-compiler-continuation-capability) => saved-cont)
            (check (active-compiler-batch-exec-capability) => saved-batch)
            (check (active-compiler-bitset-capability) => saved-bitset)
            (check (active-compiler-metal-eval-capability) => saved-metal)
            (check (compiler-cap-kv-pool? (create-kv-pool 8)) => #f)
            (check (element? CompilerKvPoolHandleType (create-kv-pool 8)) => #f)
            (check (with-catch (lambda (_e) 'fail-closed-ok)
                     (lambda () (compiler-cap-kv-pool-stats (create-kv-pool 8))))
                   => 'fail-closed-ok)

            ;; Single-slot POO `.derive` override on a prototype (no struct boilerplate!)
            (let* ((base-metal (or saved-metal
                                   (make-compiler-metal-eval-capability
                                     'test-base-metal
                                     (lambda () 1) (lambda () (void)) (lambda () 1)
                                     (lambda () 7) (lambda () 11) (lambda () 5)
                                     (lambda (_op _src _fn _d _b) 1))))
                   (offline-metal (.call base-metal .derive
                                         (.o provider-id: 'derived-offline-metal
                                             metal-available: (lambda () 0)))))
              (unregister-compiler-metal-eval-capability!)
              (check (with-catch (lambda (_e) 'metal-fail-closed-ok)
                       (lambda () (reset-metal-eval-worker!)))
                     => 'metal-fail-closed-ok)
              (let ((res (with-capability-slice 'compiler.metal-eval offline-metal
                           (lambda ()
                             (list (reset-metal-eval-worker!)
                                   (metal-qualification-result-status
                                     (qualify-metal-rmsnorm-candidate! "" "fn" 64 1)))))))
                (check res => '(#t metal-unavailable)))
              (check (active-compiler-metal-eval-capability) => #f)))
          (begin
            (when saved-batch (register-compiler-batch-exec-capability! saved-batch))
            (when saved-bitset (register-compiler-bitset-capability! saved-bitset))
            (when saved-metal (register-compiler-metal-eval-capability! saved-metal))
            (when saved-cont (register-compiler-continuation-capability! saved-cont))
            (when saved-kv (register-compiler-recurrent-kv-capability! saved-kv))))))

    (test-case "CLOS multi-dispatch fail-closed sentinels on UnregisteredGpuCrucibleCap."
      (check (capability-invoke UnregisteredGpuCrucibleCap. 'is-healthy '()) => 0)
      (check (capability-invoke UnregisteredGpuCrucibleCap. 'compile-pso! '("src" "fn")) => -2)
      (check (capability-invoke UnregisteredGpuCrucibleCap. 'buf-alloc! '(64)) => -1)
      (check (capability-invoke UnregisteredGpuCrucibleCap. 'buf-free! '(0)) => -1))

    (test-case "Theorem 64a: Tier-1 atomic-cell-ops one-shot linearity & multishot promotion"
      (let ((c1 (make-oneshot-cell))
            (c2 (make-oneshot-cell))
            (ctr (make-fx-counter 10)))
        (check (oneshot-cell-state c1) => 'live)
        (check (oneshot-cell-claim! c1) => #t)
        (check (oneshot-cell-state c1) => 'consumed)
        (check (oneshot-cell-claim! c1) => #f)
        (check (oneshot-cell-promote! c1) => #f)
        (check (oneshot-cell-state c1) => 'consumed)
        (check (oneshot-cell-promote! c2) => #t)
        (check (oneshot-cell-state c2) => 'multishot)
        (check (oneshot-cell-claim! c2) => #t)
        (check (oneshot-cell-claim! c2) => #t)
        (check (fx-counter-add! ctr 5) => 10)
        (check (fx-counter-ref ctr) => 15)
        (fx-counter-max! ctr 12)
        (check (fx-counter-ref ctr) => 15)
        (fx-counter-max! ctr 42)
        (check (fx-counter-ref ctr) => 42)))

    (test-case "Theorem 64b: Contract-decoder rollback KV conservation via Tier-1 CLOS-MOP capabilities"
      (let ((pool (create-kv-pool 64)))
        (check (compiler-cap-kv-pool? pool) => #t)
        (check (element? CompilerKvPoolHandleType pool) => #t)
        (let ((sql-rep (run-dependent-sql-rollback-benchmark pool))
              (json-rep (run-dependent-json-plus-rollback-benchmark pool))
              (ts-rep (run-dependent-typescript-rollback-benchmark pool)))
          (check (cdr (assq 'sql-accepted? sql-rep)) => #t)
          (check (cdr (assq 'zero-leak? sql-rep)) => #t)
          (check (cdr (assq 'json-plus-accepted? json-rep)) => #t)
          (check (cdr (assq 'zero-leak? json-rep)) => #t)
          (check (cdr (assq 'ts-accepted? ts-rep)) => #t)
          (check (cdr (assq 'zero-leak? ts-rep)) => #t)
          (check (cdr (assq 'live-blocks (kv-pool-stats pool))) => 0))))

    (test-case "Theorem 62-63 E2E: Extension-registry C11 closed loop, adversarial contract benchmark & Std.Cache"
      (check (.@ Cache identity) => 'cache)
      ;; Live 3-regime Graph-IR -> Ascent -> C11 execution via POO CLOS-MOP capabilities
      (let ((rep (run-compiler-to-c11-closed-loop)))
        (check (closed-loop-report-regimes-verified rep) => 3)
        (check (closed-loop-report-single-regime-kernel rep) => 'ext.gemv.low-latency-single)
        (check (closed-loop-report-coalesced-regime-kernel rep) => 'ext.gemm.amx-coalesced)
        (check (closed-loop-report-deterministic-regime-kernel rep) => 'ext.gemm.deterministic-fixed-tile)
        (check (closed-loop-report-illegal-optimizations-rejected rep) => 10)
        (check (closed-loop-report-total-tokens-executed rep) => 132)
        (check (closed-loop-report-zero-leak? rep) => #t))
      ;; Live adversarial structural+POO contract rollback benchmark via POO CLOS-MOP capabilities
      (let* ((kp (create-kv-pool 64))
             (bp (create-kv-pool 64))
             (adv (run-adversarial-contract-benchmark kp bp)))
        (check (cdr (assq 'kontinuum-accepted? adv)) => #t)
        (check (> (cdr (assq 'waste-reduction-pct adv)) 50) => #t)))))
