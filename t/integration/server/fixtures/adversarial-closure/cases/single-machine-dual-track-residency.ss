;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: Single-Machine Low-Memory Floor Residency Guard
;;; & Safe Dual-Track Orchestration (`REQ-DELC-26`, `RT-64 .. RT-69`).
;;; Executes purely on CPU/fan-out without risking concurrent dual-model Metal loads!

(import :std/test
        :std/sync/threads
        :std/sync/mutex-guard
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/runtime/residency/features/residency-guard/objects
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/http-plane/decision-head-runtime
        :tao3k/kontinuum/server/http-plane/single-machine-residency-bootstrap)

(export single-machine-dual-track-residency-test)

(def single-machine-dual-track-residency-test
  (test-suite "Adversarial Fixture: Single-Machine Low-Memory Floor & Dual-Track Residency (REQ-DELC-26)"

    (test-case "RT-64: Single-machine 5 GiB floor blocks dangerous dual-track co-residency before Metal allocation"
      (unwind-protect
        (begin
          (reset-memory-governor!)
          ;; Simulate 32 GiB Apple Silicon desktop with 20 GiB free (nominal), 5 GiB operator floor.
          (host-os-set-memory-probe-override! (lambda () (values 32768 20480 'nominal)))
          (let* ((bind (bootstrap-single-machine-residency!
                         (* 18000 1024 1024) 400 40 16 5120 #f))
                 (fg   (single-machine-residency-binding-floor-gov bind)))
            (check (memory-floor-governor? fg) => #t)
            (check (single-machine-residency-binding-primary-admitted? bind) => #t)
            (check (memory-governor-floor-governor) => fg)
            (check (floor-governor-process-default) => fg)
            ;; Live session telemetry now reflects REAL attached governor (not hardcoded static stub!)
            (let ((tel (delc-session-residency-floor-telemetry)))
              (check (cdr (assq 'live-bound? tel)) => #t)
              (check (cdr (assq 'effective-floor-mib tel)) => 5120))
            ;; Pin primary wave borrow FIRST so Stage-3 slice eviction cannot steal active slices;
            ;; even a small 700 MiB draft MUST fail closed inside the 5 GiB floor while borrowed!
            (check (floor-governor-acquire-wave-borrow! fg 'model 'primary-gen) => #t)
            (let ((draft-v (floor-governor-admit-model!
                             fg (derive-aux-decision-floor-spec 'aux-draft (* 700 1024 1024) 4 4096))))
              (check (floor-admission-verdict-admitted? draft-v) => #f)
              (check (floor-admission-verdict-reclaimed-mib draft-v) => 0))
            (check (floor-governor-release-wave-borrow! fg 'model 'primary-gen) => #t)
            ;; Attempting to co-host a missing external draft dir MUST FAIL CLOSED!
            (let-values (((d-ok? d-rsn) (admit-external-draft-track! bind "/nonexistent-draft" "q4_0" 4096)))
              (check d-ok? => #f)
              (check d-rsn => 'draft-dir-missing))
            ;; Even after releasing borrow (allowing Stage-3 cold-slice eviction), a 2.4 GiB
            ;; aux-decision track STILL exceeds the 5 GiB floor and MUST FAIL CLOSED!
            (let* ((aux-spec (derive-aux-decision-floor-spec 'aux-4b (* 2400 1024 1024) 12 4096))
                   (verdict  (floor-governor-admit-model! fg aux-spec)))
              (check (floor-admission-verdict-admitted? verdict) => #f)
              (check (hash-get (floor-governor-snapshot fg) "active_aux") => 0)
              (check (fx>= (hash-get (floor-governor-snapshot fg) "co_residency_blocks") 2) => #t))
            (shutdown-single-machine-residency! bind)
            (check (floor-governor-closed? fg) => #t)
            (check (memory-governor-floor-governor) => #f)))
        (host-os-set-memory-probe-override! #f)
        (reset-memory-governor!)))

    (test-case "RT-65 & RT-68a: Wave-borrow pinning blocks hibernation until drained; hibernated track blocks CIR/DH GPU borrows"
      (let* ((gov (make-memory-floor-governor 32768 SingleMachineCoResidencyFloorPolicy. live-avail-mib: 22000))
             (pri (make-floor-model-spec 'primary-gen 'primary 3000 1000 400 18000))
             (aux (make-floor-model-spec 'aux-decision 'aux-decision 1500 300 200 2200))
             (phys-live? #t)
             (hib-calls 0)
             (reh-calls 0)
             ;; Simulate `rt.mu` acquired inside physical hibernate/rehydrate to prove ZERO ABBA deadlock!
             (rt-mu (make-mutex 'sim-rt-mu)))
        (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov pri)) => #t)
        (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov aux)) => #t)
        (check (floor-governor-register-model-actuator!
                 gov 'aux-decision
                 hibernate-fn: (lambda ()
                                 (with-owned-mutex-wait rt-mu
                                   (set! hib-calls (fx+ hib-calls 1))
                                   (set! phys-live? #f)
                                   #t))
                 rehydrate-fn: (lambda ()
                                 (with-owned-mutex-wait rt-mu
                                   (set! reh-calls (fx+ reh-calls 1))
                                   (set! phys-live? #t)
                                   #t)))
               => #t)
        (decision-head-runtime-attach-floor-governor! gov 'aux-decision)
        (check (pair? (floor-governor-aux-track-binding)) => #t)
        ;; Active CIR/DH GPU wave borrow blocks hibernation (ZERO UAF!)
        (check (floor-governor-acquire-wave-borrow! gov 'model 'aux-decision) => #t)
        (check (floor-governor-request-aux-hibernate! gov 'aux-decision) => #f)
        (check phys-live? => #t)
        (check hib-calls => 0)
        ;; Release borrow -> two-phase ABBA-free hibernation releases physical UMA!
        (check (floor-governor-release-wave-borrow! gov 'model 'aux-decision) => #t)
        ;; Concurrent thread holding `rt-mu` briefly while hibernate runs proves NO ABBA deadlock
        (let ((t (spawn (lambda ()
                          (with-owned-mutex-wait rt-mu
                            (floor-governor-model-state gov 'aux-decision))))))
          (check (floor-governor-request-aux-hibernate! gov 'aux-decision) => #t)
          (thread-join! t))
        (check phys-live? => #f)
        (check hib-calls => 1)
        (check (floor-governor-model-state gov 'aux-decision) => 'hibernated)
        ;; Any new CIR or DH GPU wave borrow MUST fail closed while hibernated!
        (check (floor-governor-acquire-wave-borrow! gov 'model 'aux-decision) => #f)
        ;; Rehydration under 'warn fails closed (no physical mount!)
        (floor-governor-update-live-telemetry! gov 20000 'warn)
        (check (floor-governor-rehydrate-aux! gov 'aux-decision) => #f)
        (check phys-live? => #f)
        (check reh-calls => 0)
        ;; Rehydration under 'nominal succeeds and physically remounts!
        (floor-governor-update-live-telemetry! gov 20000 'nominal)
        (check (floor-governor-rehydrate-aux! gov 'aux-decision) => #t)
        (check phys-live? => #t)
        (check reh-calls => 1)
        (check (floor-governor-model-state gov 'aux-decision) => 'active)
        (decision-head-runtime-attach-floor-governor! #f)
        (floor-governor-close! gov)))

    (test-case "RT-67a & RT-67b: Failed physical actuator credits ZERO phantom RAM; closed latch blocks all post-close ops"
      (let* ((gov (make-memory-floor-governor 32768 SingleMachineCoResidencyFloorPolicy. live-avail-mib: 22000))
             (aux (make-floor-model-spec 'aux-fail 'aux-decision 1200 400 200 2000)))
        (check (floor-admission-verdict-admitted? (floor-governor-admit-model! gov aux)) => #t)
        (let ((avail-before (hash-get (floor-governor-snapshot gov) "live_avail_mib")))
          ;; Bind actuators that FAIL / throw!
          (check (floor-governor-register-model-actuator!
                   gov 'aux-fail
                   hibernate-fn: (lambda () (error "simulated metal release failure"))
                   evict-slices-fn: (lambda (_need) 0))
                 => #t)
          (let-values (((rec trace) (floor-governor-run-reclaim-ladder! gov 2000 #t)))
            (check rec => 0)
            (check trace => '()))
          ;; ZERO phantom credit, model stays 'active, actuator_failures incremented!
          (let ((snap (floor-governor-snapshot gov)))
            (check (hash-get snap "live_avail_mib") => avail-before)
            (check (floor-governor-model-state gov 'aux-fail) => 'active)
            (check (fx>= (hash-get snap "actuator_failures") 2) => #t)))
        ;; Critical pressure / probe failure MUST NOT receive synthetic live-avail credit on dry-run hibernate
        (floor-governor-register-model-actuator! gov 'aux-fail hibernate-fn: #f)
        (floor-governor-update-live-telemetry! gov 0 'critical)
        (check (floor-governor-request-aux-hibernate! gov 'aux-fail) => #t)
        (check (hash-get (floor-governor-snapshot gov) "live_avail_mib") => 0)
        (check (hash-get (floor-governor-snapshot gov) "pressure_level") => 'critical)
        ;; Close governor -> idempotent & permanently blocks all post-close operations (RT-67b)
        (check (fx>= (floor-governor-close! gov) 0) => #t)
        (check (floor-governor-close! gov) => 0)
        (check (floor-governor-closed? gov) => #t)
        (check (floor-governor-admit-allowed? gov) => #f)
        (check (floor-governor-acquire-wave-borrow! gov 'model 'aux-fail) => #f)
        (check (floor-governor-register-delc-slab! gov 'post-close-slab 'liquid 64 #f #f) => #f)
        (let ((v (floor-governor-admit-model! gov (make-floor-model-spec 'post-close 'primary 500 0 128 1000))))
          (check (floor-admission-verdict-admitted? v) => #f)
          (check (floor-admission-verdict-reason v) => 'governor-closed))))

    (test-case "RT-66 & RT-69: Host OS probe failure fails closed & dual-track feasibility respects desktop apps"
      (unwind-protect
        (begin
          ;; Real macOS/Linux probe succeeds and returns positive total RAM
          (host-os-set-memory-probe-override! #f)
          (let-values (((tot _av pres) (host-os-memory-headroom-snapshot)))
            (check (fx> tot 0) => #t)
            (check (and (memq pres '(nominal warn critical)) #t) => #t))
          ;; Simulated host-probe failure (0 total RAM) fails closed in bootstrap!
          (host-os-set-memory-probe-override! (lambda () (values 0 0 'critical)))
          (let-values (((fg rsn _t _a p) (make-host-probed-memory-floor-governor 5120)))
            (check fg => #f)
            (check rsn => 'host-ram-probe-failed)
            (check p => 'critical))
          ;; Desktop apps using 21 GiB of 32 GiB (leaving 11 GiB free): 3800 + 2600 = 6400 leaves 4600 < 10159 reserve -> BLOCKED!
          (host-os-set-memory-probe-override! (lambda () (values 32768 11000 'nominal)))
          (let-values (((fg _rsn _t _a _p) (make-host-probed-memory-floor-governor 16384)))
            (check (memory-floor-governor? fg) => #t)
            (let ((pri (make-floor-model-spec 'pri 'primary 2400 1000 400 18000))
                  (aux (make-floor-model-spec 'aux 'aux-decision 1800 400 400 2400)))
              (check (dual-track-co-residency-feasible? fg pri aux) => #f))
            (floor-governor-close! fg)))
        (host-os-set-memory-probe-override! #f)))))
