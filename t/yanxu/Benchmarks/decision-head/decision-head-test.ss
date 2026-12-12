;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXV Multi-Owner Yuanxu `Benchmarks.decision-head` Admission,
;;; HardwareProfile `.mix` Composition & Cold-Start Hydration Verification
;;; (`t/yanxu/Benchmarks/decision-head/decision-head-test.ss`).
;;;
;;; Verifies:
;;;   1. `REQ-UDEP-5`: Top-level `.make-spec-without` excludes BOTH
;;;      `Benchmarks.decision-collapse` AND `Benchmarks.decision-head`
;;;      (0 `benchmarks/*` leaked into production build), while `.make-spec-for
;;;      mounts: '(Benchmarks)` selects BOTH owners and cold qualification passes.
;;;   2. Hardware-agnostic DecisionHead benchmark composed with BOTH
;;;      `(.@ AppleSiliconProProfile. hardware)` (`'apple-metal`) AND
;;;      `(.@ CudaAdaProfile. hardware)` (`'cuda`) via `.mix` (`bind-hardware-profile`),
;;;      ZERO backend-specific DecisionHead modules!

(import :std/test
        (only-in :clan/poo/object .@ .call .get .o)
        (only-in :clan/poo/type element?)
        (only-in "../../../../init.ss" tao3k/kontinuum.init.exports)
        (only-in :tao3k/kontinuum/profiles/platforms/macos-apple-silicon AppleSiliconProProfile.)
        (only-in :tao3k/kontinuum/profiles/platforms/cuda-nvidia CudaAdaProfile.)
        :tao3k/kontinuum/reasoning/temporal-causality/decision-head-backend-profiles
        :tao3k/kontinuum/benchmarks/decision-head/types
        :tao3k/kontinuum/benchmarks/decision-head/objects
        :tao3k/kontinuum/benchmarks/decision-head/interface)

(export decision-head-benchmarks-test)

(def (%spec-target-strings spec)
  (map (lambda (entry)
         (cond ((string? entry) entry)
               ((and (pair? entry) (string? (cadr entry))) (cadr entry))
               (else "")))
       spec))

(def (%rm-dir-recursive! dir)
  (when (file-exists? dir)
    (for-each
      (lambda (f)
        (let ((p (string-append dir "/" f)))
          (when (file-exists? p) (delete-file p))))
      (directory-files dir))
    (delete-directory dir)))

(def decision-head-benchmarks-test
  (test-suite "Ceiling XXXV Profile-Driven Yuanxu Benchmarks.decision-head Admission & Filter"

    (test-case "REQ-UDEP-5: .make-spec-without excludes BOTH Benchmarks owners while .make-spec-for selects both"
      (let* ((prod-spec   (.call tao3k/kontinuum.init.exports .make-spec-without
                                 mounts: '(Proofs Server Benchmarks Profiles Runtime Reasoning Kernel Models Compiler Scenarios Dev)))
             (bench-spec  (.call tao3k/kontinuum.init.exports .make-spec-for
                                 mounts: '(Benchmarks)))
             (qual        (.get tao3k/kontinuum.init.exports tests qualification))
             (q-sel       (.call qual .select '(tao3k/kontinuum/benchmarks/decision-head/interface)))
             (prod-paths  (%spec-target-strings prod-spec))
             (bench-paths (%spec-target-strings bench-spec))
             (leaked      (filter (lambda (p) (string-prefix? "benchmarks/" p)) prod-paths))
             (sel-dc      (filter (lambda (p) (string-prefix? "benchmarks/decision-collapse/" p)) bench-paths))
             (sel-dh      (filter (lambda (p) (string-prefix? "benchmarks/decision-head/" p)) bench-paths)))
        (check (pair? prod-paths) => #t)
        (check leaked => '())
        (check (>= (length sel-dc) 3) => #t)
        (check (>= (length sel-dh) 3) => #t)
        (check (pair? (.get q-sel spec)) => #t)))

    (test-case "REQ-UDEP-5: Hardware-agnostic DecisionHead composed with Metal & CUDA HardwareProfiles via .mix"
      (check (element? DecisionHeadSuiteContract DecisionHeadBenchmarkSuite.) => #t)
      (check (element? DecisionHeadScenarioContract DecisionHeadPrefixEscalationScenario.) => #t)
      (check (element? DecisionHeadScenarioContract DecisionHeadColdStartHydrationScenario.) => #t)
      ;; Compose the EXACT SAME hardware-agnostic scenario with Apple Metal AND NVIDIA CUDA profiles!
      (let* ((apple-hw (.@ AppleSiliconProProfile. hardware))
             (cuda-hw  (.@ CudaAdaProfile. hardware))
             (apple-sc (bind-decision-head-hardware-profile
                         DecisionHeadColdStartHydrationScenario. apple-hw))
             (cuda-sc  (bind-decision-head-hardware-profile
                         DecisionHeadColdStartHydrationScenario. cuda-hw))
             (esc-sc   (derive-decision-head-scenario
                         (bind-decision-head-hardware-profile
                           DecisionHeadPrefixEscalationScenario. apple-hw)
                         (.o scenario-id: 'decision-head-custom-l2-override
                             escalation-max-tokens: 96)))
             (dir-a    (string-append "/tmp/kont-c35-dh-a-" (number->string (random-integer 1000000000))))
             (dir-c    (string-append "/tmp/kont-c35-dh-c-" (number->string (random-integer 1000000000)))))
        (check (element? DecisionHeadScenarioContract apple-sc) => #t)
        (check (element? DecisionHeadScenarioContract cuda-sc) => #t)
        (check (element? DecisionHeadScenarioContract esc-sc) => #t)
        ;; Verify unified profile-driven `DecisionHeadBackendProfile` resolution (zero per-machine modules!)
        (let* ((bp-apple (resolve-decision-head-backend-profile apple-hw))
               (bp-cuda  (resolve-decision-head-backend-profile cuda-hw))
               (bp-cpu   (resolve-decision-head-backend-profile 'portable-cpu))
               (bp-rocm  (derive-decision-head-backend-profile
                           DecisionHeadBackendProfileBase.
                           (.o profile-id: 'decision-head-backend-rocm
                               backend: 'rocm
                               shader-language: 'hip
                               zero-copy-resident?: #t))))
          (check (element? DecisionHeadBackendProfileContract bp-apple) => #t)
          (check (element? DecisionHeadBackendProfileContract bp-cuda) => #t)
          (check (element? DecisionHeadBackendProfileContract bp-cpu) => #t)
          (check (element? DecisionHeadBackendProfileContract bp-rocm) => #t)
          (check (.@ bp-apple backend) => 'apple-metal)
          (check (.@ bp-apple shader-language) => 'msl)
          (check (> (string-length (.@ bp-apple kernel-source)) 100) => #t)
          (check (.@ bp-cuda backend) => 'cuda)
          (check (.@ bp-cuda shader-language) => 'cuda-ptx)
          (check (.@ bp-cpu backend) => 'portable-cpu)
          (check (.@ bp-rocm backend) => 'rocm))
        (check (.@ (.@ apple-sc hardware-profile) backend) => 'apple-metal)
        (check (.@ (.@ cuda-sc hardware-profile) backend) => 'cuda)
        (check (.@ esc-sc excluded-from-prod-build?) => #t)
        (check (.@ esc-sc escalation-max-tokens) => 96)
        (unwind-protect
          (let ((rec-apple (.call DecisionHeadBenchmarkSuite. run-cold-start-hydration-bench apple-sc dir-a 200))
                (rec-cuda  (.call DecisionHeadBenchmarkSuite. run-cold-start-hydration-bench cuda-sc dir-c 200)))
            (check (element? DecisionHeadReceiptContract rec-apple) => #t)
            (check (element? DecisionHeadReceiptContract rec-cuda) => #t)
            (check (.@ rec-apple backend) => 'apple-metal)
            (check (.@ rec-apple hardware-profile-id) => 'apple8-m2pro-32gb)
            (check (.@ rec-apple silicon-target) => 'apple8-m2pro)
            (check (.@ rec-cuda backend) => 'cuda)
            (check (.@ rec-cuda hardware-profile-id) => 'cuda-sm89-rtx4090-24gb)
            (check (.@ rec-cuda silicon-target) => 'cuda-sm89)
            (check (.@ rec-apple cold-start-hydrated-entries) => 2)
            (check (.@ rec-apple cold-start-req-one-l0-hit?) => #t)
            (check (.@ rec-apple cold-start-req-one-gpu-invoked?) => #f)
            (check (.@ rec-apple l1-to-l2-auto-escalated?) => #t)
            (check (.@ rec-apple l2-sealed-to-l0?) => #f)
            (check (.@ rec-apple cross-plane-retract-blocked?) => #t)
            (check (.@ rec-apple disjoint-cone-preserved?) => #t)
            (check (.@ rec-apple stale-serves) => 0)
            (check (< (.@ rec-apple cold-start-l0-us) 1000.0) => #t))
          (begin
            (%rm-dir-recursive! dir-a)
            (%rm-dir-recursive! dir-c)))))))
