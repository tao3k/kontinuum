;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3, Dual-Channel CLOS Dispatch Coherence,
;;; Speculative Trace-JIT Policy Guard, DFlash Ticket Conservation,
;;; O(1) Multi-Plane Residency Governors & Vyzo 26.02 Split Parity PBT Suite
;;; (`t/yanxu/Runtime/dual-channel-clos-coherence-dflash-ticket-and-vyzo-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call object-revision)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype clos-generic-generation)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-zero-256b!)
        (only-in :tao3k/kontinuum/std/contracts/protocols contract-and)
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/lease/types
        :tao3k/kontinuum/std/lease/ledger
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/per-expert-sliced-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-engine-state
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/fabric-residency-governor)

(export dual-channel-clos-coherence-dflash-ticket-and-vyzo-pbt-test)

(def (%now-us) => :flonum
  (fl* (host-clock-now-s) 1000000.0))

;; Local CLOS generic for Gate A dual-channel coherence verification
(.def (DualChanProbeProto. self [])
  probe-id: 'dual-channel-probe)

(.defgeneric dual-chan-probe-op (tag proto x))

(.defmethod (dual-chan-probe-op (tag (eql 'base)) (p (prototype DualChanProbeProto.)) x)
  (fx+ (:- x :fixnum) 10))

(def dual-channel-clos-coherence-dflash-ticket-and-vyzo-pbt-test
  (test-suite "Dual-Channel CLOS Coherence, DFlash Ticket Conservation, Residency O(1) & Vyzo Splits"

    ;; ------------------------------------------------------------------
    ;; Gate A: Std.Protocols.clos-gen-cache & Std.Lease Dual-Channel Coherence + Sync ABBA
    ;; ------------------------------------------------------------------
    (test-case "Gate A: clos-gen-cache & Std.Lease raw-.defmethod auto-invalidation + sync ABBA"
      (let* ((cache (clos-gen-cache-create
                      'dual-chan-probe-op
                      (lambda (_gf _gen)
                        (lambda (tag proto x)
                          (dual-chan-probe-op tag proto x)))))
             (rev0  (clos-gen-cache-revision cache)))
        ;; Baseline steady-state hit
        (check (clos-gen-cache-call-fast! cache 'base DualChanProbeProto. 5) => 15)
        (check (clos-gen-cache-hits cache) => 1)
        (check (clos-gen-cache-refreshes cache) => 0)

        ;; Install RAW untracked `.defmethod` (NO `clos-gen-cache-sync!` call!)
        (.defmethod (dual-chan-probe-op (tag (eql 'raw-ext)) (p (prototype DualChanProbeProto.)) x)
          (fx+ (:- x :fixnum) 100))
        ;; `clos-gen-cache-call-fast!` MUST auto-detect `(object-revision gf)` change!
        (check (clos-gen-cache-call-fast! cache 'raw-ext DualChanProbeProto. 7) => 107)
        (check (> (clos-gen-cache-revision cache) rev0) => #t)
        (check (clos-gen-cache-refreshes cache) => 1)

        ;; Install a second raw `.defmethod` and verify `clos-gen-cache-sync!` #t/#f semantics
        (.defmethod (dual-chan-probe-op (tag (eql 'raw-ext2)) (p (prototype DualChanProbeProto.)) x)
          (fx+ (:- x :fixnum) 200))
        (check (clos-gen-cache-sync! cache) => #t)
        (check (clos-gen-cache-sync! cache) => #f)
        (check (clos-gen-cache-call-fast! cache 'raw-ext2 DualChanProbeProto. 3) => 203)
        (check (clos-gen-cache-refreshes cache) => 2)

        ;; ABBA benchmark: steady-state `clos-gen-cache-sync!` (`object-revision`) vs `clos-generic-generation`
        (let* ((gf    (clos-gen-cache-gf-obj cache))
               (iters 300)
               (run-legacy (lambda ()
                             (let ((t0 (%now-us)))
                               (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                                 (clos-generic-generation gf))
                               (fl- (%now-us) t0))))
               (run-fast   (lambda ()
                             (let ((t0 (%now-us)))
                               (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                                 (clos-gen-cache-sync! cache))
                               (fl- (%now-us) t0))))
               (a1 (run-legacy))
               (b1 (run-fast))
               (b2 (run-fast))
               (a2 (run-legacy))
               (leg-us (fl+ a1 a2))
               (fst-us (flmax 1.0 (fl+ b1 b2)))
               (spd    (fl/ leg-us fst-us)))
          (displayln "GATE-A-SYNC-ABBA: legacy_us=" (inexact->exact (round leg-us))
                     " fast_us=" (inexact->exact (round fst-us))
                     " speedup=" (/ (round (* spd 100.0)) 100.0) "x")
          (check (fl>= spd 20.0) => #t)))

      ;; Std.Lease raw-`.defmethod` coherence on `lease-admissible?` & `lease-on-release!`
      (let* ((lg (make-lease-ledger '#s64(100 100) LeasePolicyBase. #f 'dc-lease-test))
             (rel-hits (make-atomic-fxbox 0))
             (d1 (lease-ledger-acquire! lg 'h1 '#s64(10 10))))
        (check (lease-decision-admitted? d1) => #t)
        ;; Install RAW untracked `.defmethod` on `lease-admissible?` (`contract-and` qualifier)
        ;; & `lease-on-release!` (`after` qualifier) — ZERO `defmethod/tracked` epoch bump!
        (.defmethod (lease-admissible? (policy (prototype LeasePolicyBase.)) ledger req-vec ctx)
          (qualifier (contract-and))
          (and (not (lease-ledger-closed? ledger))
               (not (and (list? ctx) (assq 'raw-defmethod-veto ctx)))))
        (.defmethod (lease-on-release! (policy (prototype LeasePolicyBase.)) handle)
          (qualifier after)
          (when (eq? (lease-handle-holder-id handle) 'h1)
            (atomic-fxbox-fetch-add! rel-hits 1 (memory-order relaxed))))
        ;; Must immediately honor raw `.defmethod` veto without stale bypass!
        (let ((d2 (lease-ledger-acquire! lg 'h2 '#s64(10 10) #f '((raw-defmethod-veto . #t)))))
          (check (lease-decision-admitted? d2) => #f))
        ;; Normal acquire still succeeds and release fires raw `.defmethod` `:after`!
        (check (lease-ledger-release! lg (lease-decision-handle d1)) => #t)
        (check (atomic-fxbox-ref rel-hits (memory-order acquire)) => 1)
        (check (lease-ledger-conserved-fast? lg) => #t)
        (check (lease-ledger-conserved? lg) => #t)
        (lease-ledger-close! lg)))

    ;; ------------------------------------------------------------------
    ;; Gate B: Trace-JIT Revision-Guarded Fast Path + Live Override + ABBA
    ;; ------------------------------------------------------------------
    (test-case "Gate B: trace-jit-wave-coupling O(1) revision guard ABBA & live .defmethod override"
      (let* ((br (create-trace-jit-wave-bridge model-fingerprint: 1234567))
             (iters 400)
             (run-clos (lambda ()
                         (let ((t0 (%now-us)))
                           (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                             (trace-jit-maxwell-admit-lo? TraceJitCascadePolicy. 2 4 #f #t)
                             (trace-jit-normalize-token TraceJitCascadePolicy. #f 42))
                           (fl- (%now-us) t0))))
             (run-fast (lambda ()
                         (let ((t0 (%now-us)))
                           (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                             (trace-jit-maxwell-admit-lo?/fast TraceJitCascadePolicy. 2 4 #f #t)
                             (trace-jit-normalize-token/fast TraceJitCascadePolicy. #f 42))
                           (fl- (%now-us) t0))))
             (a1 (run-clos))
             (b1 (run-fast))
             (b2 (run-fast))
             (a2 (run-clos))
             (clos-us (fl+ a1 a2))
             (fast-us (flmax 1.0 (fl+ b1 b2)))
             (spd     (fl/ clos-us fast-us)))
        (displayln "GATE-B-TRACEJIT-ABBA: clos_us=" (inexact->exact (round clos-us))
                   " fast_us=" (inexact->exact (round fast-us))
                   " speedup=" (/ (round (* spd 100.0)) 100.0) "x")
        (check (fl>= spd 100.0) => #t)
        ;; Verify baseline behavior before raw `.defmethod`
        (check (trace-jit-normalize-token/fast TraceJitCascadePolicy. #f 999991) => 999991)
        (check (trace-jit-maxwell-admit-lo?/fast TraceJitCascadePolicy. 0 0 #f #f) => #t)
        ;; Install raw `.defmethod` `:around` overrides on BOTH generics
        (.defmethod (trace-jit-normalize-token (p (prototype TraceJitCascadePolicy.)) qopt tok)
          (qualifier around)
          (if (fx= (:- tok :fixnum) 999991) 777771 (call-next-method)))
        (.defmethod (trace-jit-maxwell-admit-lo? (p (prototype TraceJitCascadePolicy.)) w acc moe? hot?)
          (qualifier around)
          (if (and (fx= (:- w :fixnum) 0) (fx= (:- acc :fixnum) 0) (not moe?) (not hot?))
            #f
            (call-next-method)))
        ;; Both `/fast` AND already-constructed `br` MUST see the new methods immediately!
        (check (trace-jit-normalize-token/fast TraceJitCascadePolicy. #f 999991) => 777771)
        (check (trace-jit-maxwell-admit-lo?/fast TraceJitCascadePolicy. 0 0 #f #f) => #f)
        (let ((st (trace-jit-bridge-stats br)))
          (check (cdr (assq 'lo-maxwell-admitted? st)) => #f))))

    ;; ------------------------------------------------------------------
    ;; Gate C: Live Metal 3 DFlash Pending-Ground Drain & Ticket Conservation
    ;; ------------------------------------------------------------------
    (test-case "Gate C: live Metal 3 DFlash pending-ground-tk drain & 128-cycle ticket conservation"
      (let* ((prog (gpu-prog-create #f 128))
             (bid  (gpu-prog-alloc-raw-buf! prog 4096 0))
             (tape (make-u8vector +dev-disp-bytes+ 0))
             (hbuf (bitwise-ior +dev-buf-device+ bid))
             (ok-submits 0)
             (bad-waits  0))
        (check (fx>= bid 0) => #t)
        (pack-gpu-blit-zero-256b! tape 0 hbuf 4096 0)
        ;; Run 128 live Metal 3 cycles simulating async ground + drain-before-overwrite fused submit
        (let ((pending-ground-tk -1)
              (prefetch-tk -1))
          (do ((i 0 (fx+ i 1))) ((fx>= i 128))
            ;; 1. Submit async ground CB
            (let ((gtk (gpu-prog-submit-tape! prog tape 1)))
              (check (fx>= gtk 0) => #t)
              (when (fx>= pending-ground-tk 0)
                (let ((wrc (gpu-prog-wait-ticket! prog pending-ground-tk)))
                  (unless (fx= wrc 0) (set! bad-waits (fx+ bad-waits 1)))))
              (set! pending-ground-tk gtk)
              (set! ok-submits (fx+ ok-submits 1)))
            ;; 2. Drain BOTH prefetch AND pending-ground before fused overwrite
            (when (fx>= prefetch-tk 0)
              (let ((wrc (gpu-prog-wait-ticket! prog prefetch-tk)))
                (unless (fx= wrc 0) (set! bad-waits (fx+ bad-waits 1))))
              (set! prefetch-tk -1))
            (when (fx>= pending-ground-tk 0)
              (let ((wrc (gpu-prog-wait-ticket! prog pending-ground-tk)))
                (unless (fx= wrc 0) (set! bad-waits (fx+ bad-waits 1))))
              (set! pending-ground-tk -1))
            (gpu-prog-release-tickets! prog)
            ;; 3. Submit fused ground+prefetch CB cleanly
            (let ((ftk (gpu-prog-submit-tape! prog tape 1)))
              (check (fx>= ftk 0) => #t)
              (set! prefetch-tk ftk)
              (set! ok-submits (fx+ ok-submits 1))))
          ;; Final quiescent drain
          (when (fx>= prefetch-tk 0)
            (check (gpu-prog-wait-ticket! prog prefetch-tk) => 0)
            (set! prefetch-tk -1))
          (when (fx>= pending-ground-tk 0)
            (check (gpu-prog-wait-ticket! prog pending-ground-tk) => 0)
            (set! pending-ground-tk -1))
          (gpu-prog-release-tickets! prog))
        (gpu-prog-free-buf! prog bid)
        (gpu-prog-close! prog)
        (displayln "GATE-C-METAL3-DFLASH-TICKETS: submits=" ok-submits " bad_waits=" bad-waits)
        (check ok-submits => 256)
        (check bad-waits => 0)))

    ;; ------------------------------------------------------------------
    ;; Gate D: Multi-Plane Residency Governors O(1) CLOS-MOP ABBA & Override
    ;; ------------------------------------------------------------------
    (test-case "Gate D: mesh/vm/fabric residency governors O(1) ABBA & live .defmethod invalidation"
      (let* ((iters 300)
             (run-clos (lambda ()
                         (let ((t0 (%now-us)))
                           (do ((i 0 (fx+ i 1))) ((fx>= i iters))
                             (mesh-residency-select-mode DefaultMeshResidencyPolicy. #f #f #t #t 0)
                             (vm-residency-select-mode DefaultVmResidencyPolicy. #f #t #t 0)
                             (fabric-residency-select-mode DefaultFabricResidencyPolicy. #f #f #t #t 0))
                           (fl- (%now-us) t0))))
             (run-fast (lambda ()
                         (let ((t0 (%now-us)))
                           (do ((i 0 (fx+ i iters)) ) ((fx>= i iters))
                             (mesh-residency-select-mode/fast DefaultMeshResidencyPolicy. #f #f #t #t 0)
                             (vm-residency-select-mode/fast DefaultVmResidencyPolicy. #f #t #t 0)
                             (fabric-residency-select-mode/fast DefaultFabricResidencyPolicy. #f #f #t #t 0))
                           (fl- (%now-us) t0))))
             (a1 (run-clos))
             (b1 (run-fast))
             (b2 (run-fast))
             (a2 (run-clos))
             (clos-us (fl+ a1 a2))
             (fast-us (flmax 1.0 (fl+ b1 b2)))
             (spd     (fl/ clos-us fast-us)))
        (displayln "GATE-D-RESIDENCY-ABBA: clos_us=" (inexact->exact (round clos-us))
                   " fast_us=" (inexact->exact (round fast-us))
                   " speedup=" (/ (round (* spd 100.0)) 100.0) "x")
        (check (fl>= spd 100.0) => #t)
        ;; Exact parity before override
        (check (mesh-residency-select-mode/fast DefaultMeshResidencyPolicy. #f #f #t #t 0) => 'adaptive-full-mesh)
        (check (vm-residency-select-mode/fast DefaultVmResidencyPolicy. #f #t #t 0) => 'adaptive-full-vm)
        (check (fabric-residency-select-mode/fast DefaultFabricResidencyPolicy. #f #f #t #t 0) => 'adaptive-full-fabric)
        (check (mesh-residency-policy-admissible?/fast DefaultMeshResidencyPolicy. #f #f #t #t 0) => #t)
        (check (vm-residency-policy-admissible?/fast DefaultVmResidencyPolicy. #t #t 0) => #t)
        (check (fabric-residency-policy-admissible?/fast DefaultFabricResidencyPolicy. #f #f #t #t 0) => #t)
        ;; Live `.defmethod` `:around` overrides via newly exported `$clos-generic` bindings
        (.defmethod (mesh-residency-select-mode (p (prototype DefaultMeshResidencyPolicy.))
                                                zg? rc? ag? ma? lvl)
          (qualifier around)
          (if (fx= (:- lvl :fixnum) 2) 'custom-mesh-override (call-next-method)))
        (.defmethod (vm-residency-select-mode (p (prototype DefaultVmResidencyPolicy.))
                                              zg? ag? ma? lvl)
          (qualifier around)
          (if (fx= (:- lvl :fixnum) 2) 'custom-vm-override (call-next-method)))
        (.defmethod (fabric-residency-select-mode (p (prototype DefaultFabricResidencyPolicy.))
                                                  zg? rc? ag? ma? lvl)
          (qualifier around)
          (if (fx= (:- lvl :fixnum) 2) 'custom-fabric-override (call-next-method)))
        (check (mesh-residency-select-mode/fast DefaultMeshResidencyPolicy. #f #f #t #t 2) => 'custom-mesh-override)
        (check (vm-residency-select-mode/fast DefaultVmResidencyPolicy. #f #t #t 2) => 'custom-vm-override)
        (check (fabric-residency-select-mode/fast DefaultFabricResidencyPolicy. #f #f #t #t 2) => 'custom-fabric-override)
        ;; Verify `VmResidencyGovernorProto.evaluate-mode` uses `/fast` and sees override!
        (let ((vg (make-vm-residency-governor DefaultVmResidencyPolicy.)))
          (check ((.@ vg evaluate-mode) #f #t #t 2) => 'custom-vm-override))))

    ;; ------------------------------------------------------------------
    ;; Gate E: Vyzo 26.02 Split Parity (`per-expert-sliced-driver` & `std/lease/ledger`)
    ;; ------------------------------------------------------------------
    (test-case "Gate E: Vyzo 26.02 split export, struct ABI & behavioral parity"
      ;; 1. `per-expert-sliced-driver` routing-run dedup & tape packing
      (let* ((ids (u32vector 5 5 2 7)) ;; duplicate expert 5 for token 0 must be suppressed!
             (tape (make-u8vector (* 16 +dev-disp-bytes+) 0)))
        (let-values (((by-exp ord sup) (per-expert-sliced-group-routing-runs 2 2 ids)))
          (check sup => 1)
          (check (length ord) => 3)
          (let ((nd (per-expert-sliced-pack-microwave-tape!
                      tape 0 (list (vector 2 16 1) (vector 5 17 1))
                      (vector 10 11) (vector 12 13)
                      1 2 8 8 2 64 128 2 0 1 2 3 4 5 concurrent-gu?: #t)))
            ;; wi=0 (1 blit-zero) + 2 conc gu + 1 barrier + 2 serial dn = 6 records
            (check nd => 6))))
      ;; 2. `std/lease/ledger` still-slab stats + hibernate/rehydrate/release conservation
      (let* ((lg (make-lease-ledger '#s64(100 50) LeasePolicyBase. #f 'vyzo-parity-lease))
             (d  (lease-ledger-acquire! lg 'worker-a '#s64(40 30)))
             (h  (lease-decision-handle d)))
        (check (lease-decision-admitted? d) => #t)
        (check (lease-ledger-hibernate! lg h '#s64(0 30)) => #t)
        (check (lease-handle-hibernated? h) => #t)
        (check (lease-ledger-conserved-fast? lg) => #t)
        (check (lease-ledger-rehydrate! lg h) => #t)
        (check (lease-handle-active? h) => #t)
        (check (lease-ledger-release! lg h) => #t)
        (check (lease-handle-released? h) => #t)
        (check (lease-ledger-conserved? lg) => #t)
        (let ((st (lease-ledger-stats lg)))
          (check (cdr (assq 'admitted st)) => 1)
          (check (cdr (assq 'hibernated st)) => 1)
          (check (cdr (assq 'rehydrated st)) => 1)
          (check (cdr (assq 'released st)) => 1))
        (lease-ledger-close! lg))
      (displayln "GATE-E-VYZO-PARITY: OK"))))
