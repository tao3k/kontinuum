;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Case:
;;; Live Metal Shadow-DRAM Anchor Convergence & Concave Residency Circuit-Breaker
;;; Hardening (`REQ-DELC-43`, `RT-118..RT-124`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle fnv64-string)
        :tao3k/kontinuum/runtime/residency/dram-compositional-frame-fabric
        :tao3k/kontinuum/runtime/residency/dram-tier-cascade-coordinator
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-bridge
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/http-plane/single-machine-residency-bootstrap)

(export metal-shadow-anchor-convergence-test)

(def (%alist-ref al key (default #f))
  (let ((p (and (list? al) (assq key al))))
    (if (pair? p) (cdr p) default)))

(def (%make-test-gdn-cartridge cid domain-tag policy-seal scale)
  (let* ((nh 1) (dk 16) (dv 16)
         (a (make-f32vector (* nh dk dk) 0.0))
         (b (make-f32vector (* nh dk dv) 0.0)))
    (let lp ((i 0))
      (when (fx< i dk)
        (f32vector-set! a (+ (* i dk) i) scale)
        (f32vector-set! b (+ (* i dv) i) 0.25)
        (lp (fx+ i 1))))
    (make-sealed-gdn-cartridge cid domain-tag policy-seal nh dk dv 16 #f a b (list cid))))

(def metal-shadow-anchor-convergence-test
  (test-suite "metal-shadow-anchor-convergence (REQ-DELC-43, RT-118..RT-124)"

    ;; RT-118: Epoch-fenced probe exit, burn-velocity recovery gate, pure read-only snapshot,
    ;; and stale pre-trip wave suppression.
    (test-case "RT-118: breaker epoch fence, burn-velocity recovery gate & pure snapshot"
      (let* ((cb (make-residency-circuit-breaker 32768 unified?: #t init-avail-mib: 22000
                                                 base-cooldown-ms: 500 probe-ok-target: 2
                                                 burn-trip-mib-s: 1024)))
        ;; 1. Burn-velocity spike trips OPEN even with ample available RAM
        (check (circuit-breaker-ingest-telemetry! cb 22000 0 0 2048 #f 1000000) => 'open)
        ;; 2. After cooldown elapsed, burn_rate STILL >= burn_trip -> MUST stay OPEN!
        (let ((snap1 (circuit-breaker-snapshot-budget cb #f #f #f 2000000)))
          (check (adaptive-breaker-budget-state snap1) => 'open)
          (check (adaptive-breaker-budget-admit-gpu-wave? snap1) => #f))
        (let-values (((ok? _p rsn _b) (circuit-breaker-try-enter-wave! cb #f #f #f 2000000)))
          (check ok? => #f)
          (check rsn => 'circuit-breaker-open))
        ;; 3. Burn clears -> snapshot previews 'half-open WITHOUT mutating c.state (`RT-118d`)!
        (circuit-breaker-ingest-telemetry! cb 22000 0 0 0 #f 2050000)
        (let ((snap2 (circuit-breaker-snapshot-budget cb #f #f #f 2100000)))
          (check (adaptive-breaker-budget-state snap2) => 'half-open)
          (check (circuit-breaker-state cb) => 'open))
        ;; 4. Enter Probe 1 at epoch E1; concurrent reset bumps epoch -> stale Probe 1 exit
        ;;    MUST NOT re-trip freshly reset 'closed breaker!
        (let-values (((ok1? pr1? _r1 _b1) (circuit-breaker-try-enter-wave! cb #f #f #f 2100000)))
          (check ok1? => #t)
          (check pr1? => #t)
          (let ((ep1 (circuit-breaker-wave-epoch cb)))
            (circuit-breaker-reset! cb 22000)
            (check (circuit-breaker-state cb) => 'closed)
            ;; Delayed stale Probe 1 exit with old ep1 -> ignored cleanly!
            (check (circuit-breaker-exit-wave! cb #t 5000 #t 2200000 ep1) => 'closed)
            (check (circuit-breaker-state cb) => 'closed)))
        ;; 5. Stale probe from prior epoch cannot clobber a NEW active probe's latch!
        (circuit-breaker-force-trip! cb 'manual 3000000)
        (let-values (((okA? prA? _rA _bA) (circuit-breaker-try-enter-wave! cb #f #f #f 4000000)))
          (check okA? => #t)
          (check prA? => #t)
          (let ((epA (circuit-breaker-wave-epoch cb)))
            (circuit-breaker-force-trip! cb 'manual 4100000)
            (let-values (((okB? prB? _rB _bB) (circuit-breaker-try-enter-wave! cb #f #f #f 6000000)))
              (check okB? => #t)
              (check prB? => #t)
              ;; Stale exit of epA MUST NOT clear probe-in-flight while epB is running!
              (check (circuit-breaker-exit-wave! cb #t 3000 #t 6010000 epA) => 'half-open)
              (let-values (((okC? _pC rsnC _bC) (circuit-breaker-try-enter-wave! cb #f #f #f 6020000)))
                (check okC? => #f)
                (check rsnC => 'half-open-probe-busy))
              ;; Clean exit of epB succeeds!
              (let ((epB (circuit-breaker-wave-epoch cb)))
                (check (circuit-breaker-exit-wave! cb #t 3000 #t 6030000 epB) => 'half-open)))))
        ;; 6. Stale pre-trip normal wave cannot re-trip an already-OPEN breaker!
        (let ((trips-before (%alist-ref (circuit-breaker-metrics cb) 'total-trips 0)))
          (circuit-breaker-force-trip! cb 'manual 7000000)
          (let ((trips-after-force (%alist-ref (circuit-breaker-metrics cb) 'total-trips 0)))
            (check (fx> trips-after-force trips-before) => #t)
            (check (circuit-breaker-exit-wave! cb #f 5000 #f 7010000 1) => 'open)
            (check (%alist-ref (circuit-breaker-metrics cb) 'total-trips 0) => trips-after-force)))))

    ;; RT-119: Hibernated track NEVER credits fake GPU recovery probes & CAS ensure-breaker!
    (test-case "RT-119: hibernated track probe abort & single-authority CAS ensure-breaker"
      (let* ((cb (make-residency-circuit-breaker 32768 unified?: #t init-avail-mib: 22000
                                                 base-cooldown-ms: 100 probe-ok-target: 1)))
        (circuit-breaker-force-trip! cb 'manual 1000000)
        (let-values (((ok? pr? _r _b) (circuit-breaker-try-enter-wave! cb #f #f #f 2000000)))
          (check ok? => #t)
          (check pr? => #t)
          (let ((ep (circuit-breaker-wave-epoch cb)))
            ;; Abort unexecuted probe (hibernated/switching track): stays HALF_OPEN, 0 fake recoveries!
            (check (circuit-breaker-abort-probe! cb ep) => 'half-open)
            (check (circuit-breaker-state cb) => 'half-open)
            (check (%alist-ref (circuit-breaker-metrics cb) 'total-recoveries 0) => 0)
            (check (%alist-ref (circuit-breaker-metrics cb) 'probe-in-flight 1) => 0)))
        ;; Concurrent `residency-wave-guard-ensure-host-circuit-breaker!` returns one single authority!
        (let ((old-cb (residency-wave-guard-circuit-breaker)))
          (residency-wave-guard-attach-circuit-breaker! #f)
          (let* ((n 6)
                 (results (make-vector n #f))
                 (threads
                  (let lp ((i 0) (acc '()))
                    (if (fx>= i n) acc
                      (lp (fx+ i 1)
                          (cons (spawn (lambda ()
                                         (vector-set! results i
                                                      (residency-wave-guard-ensure-host-circuit-breaker! 60))))
                                acc))))))
            (for-each thread-join! threads)
            (let ((first (vector-ref results 0)))
              (check (residency-circuit-breaker? first) => #t)
              (let chk ((i 1))
                (when (fx< i n)
                  (check (eq? (vector-ref results i) first) => #t)
                  (chk (fx+ i 1)))))
            (residency-wave-guard-attach-circuit-breaker! old-cb)))))

    ;; RT-122 / RT-123 / RT-124: Zero-copy Shadow-DRAM breaker-trip demotion,
    ;; C4-linearized 4-tier compositional reorder resume, <800 bps seam gate,
    ;; monotonic multi-turn advance, and cryptographic tenant isolation.
    (test-case "RT-122/123/124: Shadow-DRAM zero-copy handoff, reorder compose, advance & tenant isolation"
      (let* ((sc    (make-metal-shadow-anchor-coordinator floor-budget-bytes: (* 16 1048576)))
             (dtag  "dom-code-v1")
             (gdt   (max 1 (fnv64-string dtag)))
             (pseal "seal-prod-v1")
             (lm-a  (f64vector 0.8 0.2 0.5 0.1))
             (lm-b  (f64vector 0.3 0.9 0.4 0.2))
             (lm-sp (f64vector 1.0 0.5 0.5 0.5))
             (gc-a  (%make-test-gdn-cartridge "gdn-docA" gdt pseal 0.5))
             (gc-b  (%make-test-gdn-cartridge "gdn-docB" gdt pseal 0.25))
             (b-sp  (make-metal-anchor-block-spec "blk-spine" "h_sp_0" 'spine 32 8192 lm-sp #f))
             (b-a   (make-metal-anchor-block-spec "blk-docA"  "h_sp_A" 'par-sibling 64 16384 lm-a gc-a))
             (b-b   (make-metal-anchor-block-spec "blk-docB"  "h_sp_B" 'par-sibling 64 16384 lm-b gc-b))
             (t1-toks '(10 20 30 40 50))
             (t2-toks '(10 20 30 40 50 60 70 80)))
        ;; 1. Capture Turn-1 anchor -> enters 'dual-shadow
        (check (.call sc .capture-anchor!
                      "sess-1" "tenant-A" dtag pseal 0 1 t1-toks (list b-sp b-a b-b) 0)
               => 'dual-shadow)
        ;; 2. Live GPU exact prefix hit (`Tier 1: gpu-exact-prefix`)
        (let ((p1 (.call sc .plan-turn-resume "sess-1" "tenant-A" dtag pseal t2-toks #f 0)))
          (check (metal-turn-resume-plan-mode p1) => 'gpu-exact-prefix)
          (check (metal-turn-resume-plan-reused-tokens p1) => 5))
        ;; 3. Monotonic multi-turn anchor advance (`RT-123`)
        (check (.call sc .capture-anchor!
                      "sess-1" "tenant-A" dtag pseal 1 2 t2-toks (list b-sp b-a b-b) 0)
               => 'dual-shadow)
        (check (%alist-ref (.call sc .snapshot) 'anchor-advances 0) => 1)
        ;; 4. Concave breaker trips OPEN -> Zero-Copy Shadow-DRAM demotion (`0` bytes copied!, `RT-122`)
        (let-values (((st copied) (.call sc .demote-on-breaker-trip! "sess-1")))
          (check st => 'zero-copy-shadow-redrop)
          (check copied => 0))
        (let ((info (.call sc .session-info "sess-1")))
          (check (%alist-ref info 'gpu-slot-id 99) => -1)
          (check (%alist-ref info 'tier 'none) => 'dram-only))
        ;; 5. Post-recovery turn resumes warm from Shadow-DRAM (`Tier 2: dram-shadow-exact`, `RT-122`)
        (let ((p2 (.call sc .plan-turn-resume "sess-1" "tenant-A" dtag pseal
                         '(10 20 30 40 50 60 70 80 90 100) #f 0)))
          (check (metal-turn-resume-plan-mode p2) => 'dram-shadow-exact)
          (check (metal-turn-resume-plan-reused-tokens p2) => 8))
        ;; 6. Reordered PAR siblings `[spine, docB, docA]` -> compositional Pre-RoPE + GDN reuse (`RT-123`)
        (let ((p3 (.call sc .plan-turn-resume "sess-1" "tenant-A" dtag pseal
                         '(99 88 77) (list b-sp b-b b-a) 4)))
          (check (metal-turn-resume-plan-mode p3) => 'dram-compositional-prerope-gdn)
          (check (metal-turn-resume-plan-reused-tokens p3) => 160)
          (check (gdn-algebraic-cartridge? (metal-turn-resume-plan-composed-gdn-opt p3)) => #t)
          (check (fx< (metal-turn-resume-plan-seam-bps p3) 800) => #t))
        ;; 7. Seam >= 800 bps fails closed to `'cold-full-prefill` (`RT-123`)
        (let ((p4 (.call sc .plan-turn-resume "sess-1" "tenant-A" dtag pseal
                         '(99 88 77) (list b-sp b-b b-a) 20)))
          (check (metal-turn-resume-plan-mode p4) => 'cold-full-prefill)
          (check (metal-turn-resume-plan-reason p4) => 'seam-exceeded))
        ;; 8. Cross-tenant / wrong policy-seal fails closed (`RT-124`, 0 bleed!)
        (let ((p5 (.call sc .plan-turn-resume "sess-1" "tenant-EVIL" dtag pseal
                         '(10 20 30 40 50 60 70 80 90) (list b-sp b-a b-b) 0)))
          (check (metal-turn-resume-plan-mode p5) => 'cold-full-prefill)
          (check (metal-turn-resume-plan-reason p5) => 'tenant-isolation-denied))
        (check (%alist-ref (.call sc .snapshot) 'tenant-rejects 0) => 1)
        (.call sc .retire-session! "sess-1")
        (check (.call sc .session-info "sess-1") => #f)
        (.call sc .close!)))

    ;; Live wiring check: `bootstrap-single-machine-residency!` attaches `shadow-anchor-coord`
    ;; into `memory-governor` and exports metrics cleanly, then closes cleanly on shutdown!
    (test-case "Live bootstrap wiring: shadow-anchor-coord attached & cleanly shut down"
      (host-os-set-memory-probe-override! (lambda () (values 32768 20480 'nominal)))
      (let ((b (bootstrap-single-machine-residency! (* 256 1048576) 64 24 2 4096 #f)))
        (try
          (check (single-machine-residency-binding? b) => #t)
          (check (single-machine-residency-binding-primary-admitted? b) => #t)
          (check (metal-shadow-anchor-coordinator?
                   (single-machine-residency-binding-shadow-anchor-coord b))
                 => #t)
          (check (eq? (memory-governor-shadow-anchor-coord)
                      (single-machine-residency-binding-shadow-anchor-coord b))
                 => #t)
          (let ((snap (.call (single-machine-residency-binding-shadow-anchor-coord b) .snapshot)))
            (check (list? snap) => #t)
            (check (%alist-ref snap 'active-sessions -1) => 0))
          (finally
            (shutdown-single-machine-residency! b)
            (check (memory-governor-shadow-anchor-coord) => #f)
            (host-os-set-memory-probe-override! #f)))))))
