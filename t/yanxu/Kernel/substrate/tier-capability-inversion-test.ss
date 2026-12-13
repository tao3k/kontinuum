;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification of Tier-1 Blind Capability Inversion,
;;; Orthogonal 5-Slice Substrate Registry & Exception-Safe Unwind Reclaim
;;; (Lean 4 Theorems 59–61).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
        :tao3k/kontinuum/std/contracts/substrate-capability
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/kernel/substrate/types
        :tao3k/kontinuum/kernel/substrate/objects
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing
        :tao3k/kontinuum/kernel/tile-crucible/platform-bridge
        :tao3k/kontinuum/kernel/tile-crucible/catalog-persistence)

(export tier-capability-inversion-test)

(def (%raises? thunk)
  (with-catch
    (lambda (_e) #t)
    (lambda () (thunk) #f)))

(def tier-capability-inversion-test
  (test-suite "Tier-1 blind capability inversion & kernel downward layering (Theorems 59–61)"

    (test-case "Theorem 59: quiescent-catalog capability auto-registers, fails closed when absent, and restores scoped override"
      (let ((saved-cap (active-quiescent-catalog-capability))
            (coord     (make-quiescent-catalog-coordinator publish-process-wide?: #f)))
        (check (quiescent-catalog-capability? saved-cap) => #t)
        (check (quiescent-cap-coordinator? coord) => #t)
        (check (element? QuiescentCatalogCoordinatorHandleType coord) => #t)
        ;; Fail-closed when unregistered
        (unwind-protect
          (begin
            (unregister-quiescent-catalog-capability!)
            (check (quiescent-cap-coordinator? coord) => #f)
            (check (element? QuiescentCatalogCoordinatorHandleType coord) => #f)
            (check (%raises? (lambda () (quiescent-cap-active-machine coord))) => #t)
            (check (%raises? (lambda () (quiescent-cap-make-coordinator))) => #t))
          (register-quiescent-catalog-capability! saved-cap))
        ;; Restored cleanly
        (check (quiescent-cap-coordinator? coord) => #t)
        ;; Scoped override shadows global cap and restores on exception unwind
        (let ((mock-cap (make-quiescent-catalog-capability
                          'scoped-test-cap
                          (lambda (x) (eq? x 'mock-coord))
                          (lambda (_m _p) 'mock-coord)
                          (lambda (_c) 'mock-snap)
                          (lambda (_c) 'mock-mach)
                          (lambda (_c) 'mock-open)
                          (lambda (_c _b) #t)
                          (lambda (_c) #t)
                          (lambda (_c) 'mock-close)
                          (lambda (_c _m _d _n _v _g _j _e _w _k) 'mock-swap)
                          (lambda (_c) 'mock-tel))))
          (with-quiescent-catalog-capability mock-cap
            (lambda ()
              (check (quiescent-cap-coordinator? 'mock-coord) => #t)
              (check (quiescent-cap-coordinator? coord) => #f)
              (check (quiescent-cap-active-machine 'mock-coord) => 'mock-mach)))
          ;; Exact prior global cap restored after scope exit
          (check (eq? (active-quiescent-catalog-capability) saved-cap) => #t)
          (check (quiescent-cap-coordinator? coord) => #t))))

    (test-case "Theorem 61a: orthogonal 5-slice substrate registration has zero cross-slice interference"
      (let ((h0 (active-substrate-host-capability))
            (a0 (active-substrate-arena-capability))
            (r0 (active-substrate-ring-capability))
            (e0 (active-substrate-engine-capability))
            (p0 (active-substrate-plas-capability)))
        (check (substrate-host-capability? h0) => #t)
        (check (substrate-arena-capability? a0) => #t)
        (check (substrate-ring-capability? r0) => #t)
        (check (substrate-engine-capability? e0) => #t)
        (check (substrate-plas-capability? p0) => #t)
        ;; Unregistering ONLY ring slice leaves host/arena/engine/plas intact
        (unwind-protect
          (begin
            (unregister-substrate-ring-capability!)
            (check (active-substrate-ring-capability) => #f)
            (check (substrate-cap-ring? 'anything) => #f)
            (check (%raises? (lambda () (ring-create 64))) => #t)
            ;; Other 4 slices untouched bitwise
            (check (eq? (active-substrate-host-capability) h0) => #t)
            (check (eq? (active-substrate-arena-capability) a0) => #t)
            (check (eq? (active-substrate-engine-capability) e0) => #t)
            (check (eq? (active-substrate-plas-capability) p0) => #t)
            (check (symbol? (backend-symbol)) => #t))
          (register-substrate-ring-capability! r0))
        ;; Live ring & arena round-trip via Kernel.substrate
        (let ((r (ring-create 64)))
          (check (element? EpochRingValue r) => #t)
          (check (ring-enqueue! r 1 42 7) => #t)
          (check (> (ring-dequeue-checksum! r) 0) => #t)
          (check (ring-destroy! r) => #t))))

    (test-case "Theorem 61b: verify-cow-tree-decode? reclaims model/arena/ctx handles on both normal exit and mid-step exception unwind"
      (check (verify-cow-tree-decode?) => #t)
      (check (verify-partial-block-cow-isolation?) => #t)
      (let ((destroyed-model 0)
            (destroyed-ctx   0)
            (destroyed-arena 0)
            (released-seqs   0))
        (let ((fault-arena
                (make-substrate-arena-capability
                  'fault-arena-cap
                  (lambda (x) (eq? x 'fake-arena))
                  (lambda (x) (eq? x 'fake-seq))
                  (lambda (_nb _bs) 'fake-arena)
                  (lambda (_a) (set! destroyed-arena (fx+ destroyed-arena 1)) #t)
                  (lambda (_a) 0)
                  (lambda (_a _b) 1)
                  (lambda (_a _b) 0)
                  (lambda (_a _b _t) 0)
                  (lambda (_a _b) 0)
                  (lambda (_a _b _k) 0)
                  (lambda (_a _b) 0)
                  (lambda (_a) 0)
                  (lambda (_a) 0)
                  (lambda (_a) 0)
                  (lambda (_a) 0)
                  (lambda (_a _mb) 'fake-seq)
                  (lambda (_s) 'fake-seq)
                  (lambda (_s) 0)
                  (lambda (_s) (set! released-seqs (fx+ released-seqs 1)) 0)
                  (lambda (_s) 0)
                  (lambda (_s _i) 0)
                  (lambda (_ops) 1)))
              (fault-engine
                (make-substrate-engine-capability
                  'fault-engine-cap
                  (lambda (_name) 1)
                  (lambda (_nl _hd _nh _nkv _ffn _vs _tpb _seed) 'fake-model)
                  (lambda (_m) (set! destroyed-model (fx+ destroyed-model 1)) #t)
                  (lambda (_m) 256)
                  (lambda (_m _msl) 'fake-ctx)
                  (lambda (_c) (set! destroyed-ctx (fx+ destroyed-ctx 1)) #t)
                  (lambda (_m _c _s _p _tok _mask)
                    (error "injected-mid-decode-fault")))))
          (check
            (%raises?
              (lambda ()
                (with-substrate-arena-capability fault-arena
                  (lambda ()
                    (with-substrate-engine-capability fault-engine
                      (lambda ()
                        (verify-cow-tree-decode?)))))))
            => #t)
          ;; All acquired handles MUST be reclaimed by unwind-protect (zero leaks)
          (check destroyed-model => 1)
          (check destroyed-ctx   => 1)
          (check destroyed-arena => 1)
          (check released-seqs   => 1))))

    (test-case "Theorem 59 & 60 E2E: 4-epoch crystallized catalog persistence, cold-boot, mid-turn hot-recovery & tamper drill via Tier-1 blind capability"
      (let* ((drill-dir (path-expand ".cache/tier-cap-recovery-drill" (current-directory)))
             (rcpt      (run-crystallized-cold-and-hot-recovery-drill!
                          drill-dir
                          platform-spec: 'macos-apple-pro
                          actuator:      (make-deterministic-mock-tape-actuator)
                          warmup-iters:  0
                          timed-iters:   1)))
        (check (element? CatalogRecoveryDrillReceiptContract rcpt) => #t)
        (check (.@ rcpt admitted?) => #t)
        (check (.@ rcpt live-epoch-after-promotions) => 4)
        (check (.@ rcpt cold-boot-parity?) => #t)
        (check (.@ rcpt hot-recovery-mid-turn-staged?) => #t)
        (check (.@ rcpt hot-recovery-zero-tears?) => #t)
        (check (.@ rcpt hot-recovery-parity?) => #t)
        (check (.@ rcpt tamper-manifest-rejected?) => #t)
        (check (.@ rcpt tamper-module-rejected?) => #t)
        (check (.@ rcpt weight-reloads) => 0)
        (check (.@ rcpt torn-reads) => 0)))))
