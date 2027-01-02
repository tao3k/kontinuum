;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Verification Suite for Seven Converged Pure-Runtime
;;; Yuanxu Features (Zero Server Forwarding Shims):
;;;   1. `(continuation +effect-handlers)` (`EffectHandlersIface`)
;;;   2. `(continuation +dual-slot-pipeline)` (`DualSlotPipelineIface`)
;;;   3. `(continuation +dag-effects)` (`DagEffectsIface`)
;;;   4. `(emmu-kv +protocol-registry)` (`ProtocolRegistryIface`)
;;;   5. `(residency +pareto-kdt-governor)` (`ParetoKdtGovernorIface`)
;;;   6. `(residency +pressure-policy)` (`PressurePolicyIface`)
;;;   7. `(residency +oopp-effect-handlers)` (`OoppEffectHandlersIface`)

(import :std/test
        (only-in :clan/poo/object .@ object?)
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/types
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/adapter
        (prefix-in :tao3k/kontinuum/runtime/continuation/features/effect-handlers/interface eh.)
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/types
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        (prefix-in :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/interface dsp.)
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/types
        :tao3k/kontinuum/runtime/continuation/features/dag-effects/effects
        (prefix-in :tao3k/kontinuum/runtime/continuation/features/dag-effects/interface de.)
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/types
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/interface pr.)
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/types
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        (prefix-in :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/interface kdt.)
        :tao3k/kontinuum/runtime/residency/features/pressure-policy/types
        :tao3k/kontinuum/runtime/residency/features/pressure-policy/policy
        (prefix-in :tao3k/kontinuum/runtime/residency/features/pressure-policy/interface pp.)
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/types
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        (prefix-in :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/interface oopp.))

(export runtime-effects-pipeline-kdt-pressure-oopp-registry-features-pbt-test)

(def runtime-effects-pipeline-kdt-pressure-oopp-registry-features-pbt-test
  (test-suite "Runtime seven-feature convergence: effects, dual-slot, dag-effects, registry, pareto-kdt, pressure, oopp"

    (test-case "1. Zero-shim physical deletion of all 9 retired server files"
      (for-each
        (lambda (retired)
          (check (file-exists? retired) => #f))
        '("server/scheduler-plane/features/continuation-session/effect-handlers.ss"
          "server/scheduler-plane/features/continuation-session/effect-syntax.ss"
          "server/scheduler-plane/features/continuation-session/oopp-effect-handlers.ss"
          "server/scheduler-plane/features/continuation-session/oopp-hybrid-wave-effects.ss"
          "server/scheduler-plane/dual-slot-pipeline.ss"
          "server/scheduler-plane/pareto-kdt-governor.ss"
          "server/http-plane/features/microkernel-gateway/dag-effects.ss"
          "server/http-plane/features/microkernel-gateway/pressure-policy.ss"
          "server/http-plane/features/cluster-gateway/protocol-registry.ss")))

    (test-case "2. Yuanxu Feature descriptors expose contracts and dependencies"
      (check (object? eh.Feature) => #t)
      (check (.@ eh.Feature requires) => '())
      (check (object? dsp.Feature) => #t)
      (check (.@ dsp.Feature requires) => '(continuation/effect-handlers))
      (check (object? de.Feature) => #t)
      (check (.@ de.Feature requires) => '(continuation/effect-handlers))
      (check (object? pr.Feature) => #t)
      (check (.@ pr.Feature requires) => '())
      (check (object? kdt.Feature) => #t)
      (check (.@ kdt.Feature requires) => '())
      (check (object? pp.Feature) => #t)
      (check (.@ pp.Feature requires) => '(residency/residency-guard))
      (check (object? oopp.Feature) => #t)
      (check (.@ oopp.Feature requires) => '()))

    (test-case "3. (continuation +effect-handlers) EffectHandlersIface delimited perform/resume and epoch scoping"
      (let* ((iface (make-effect-handlers-iface))
             (tbl   (EffectHandlersIface-make-table
                      iface
                      (list (cons 'pbt/double
                                  (lambda (payload ek)
                                    (resume-effect-k! ek (* 2 payload))))))))
        (let ((res (EffectHandlersIface-with-epoch
                     iface 77
                     (lambda ()
                       (check (EffectHandlersIface-current-epoch iface) => 77)
                       (EffectHandlersIface-with-handlers
                         iface tbl
                         (lambda ()
                           (check (EffectHandlersIface-handler-installed? iface 'pbt/double) => #t)
                           (EffectHandlersIface-perform! iface 'pbt/double 21)))))))
          (check res => 42))
        (check (EffectHandlersIface-try-perform! iface 'pbt/uninstalled 0 (lambda () 'fallback)) => 'fallback)
        (check (hash-table? (EffectHandlersIface-metrics iface)) => #t)))

    (test-case "4. (continuation +dual-slot-pipeline) DualSlotPipelineIface word bijection and lifecycle"
      (let ((iface (make-dual-slot-pipeline-iface)))
        (let ((w (DualSlotPipelineIface-pack-word iface 3 1 42)))
          (check (DualSlotPipelineIface-word-state iface w) => 3)
          (check (DualSlotPipelineIface-word-slot iface w) => 1)
          (check (DualSlotPipelineIface-word-epoch iface w) => 42))
        (let ((p (DualSlotPipelineIface-create-pipeline iface)))
          (check (DualSlotPipelineIface-closed? iface p) => #f)
          (check (DualSlotPipelineIface-slot-state iface p 0) => +SLOT-IDLE+)
          (check (DualSlotPipelineIface-slot-state iface p 1) => +SLOT-IDLE+)
          (check (hash-table? (DualSlotPipelineIface-telemetry iface)) => #t)
          (check (DualSlotPipelineIface-close! iface p) => #t)
          (check (DualSlotPipelineIface-closed? iface p) => #t))))

    (test-case "5. (continuation +dag-effects) DagEffectsIface branch verifier and conjunctive oracle effects"
      (let* ((de-if (make-dag-effects-iface))
             (eh-if (make-effect-handlers-iface))
             (vh    (DagEffectsIface-make-branch-verifier
                      de-if (lambda (bid _tip _meta) (equal? bid "good-branch"))))
             (tbl   (EffectHandlersIface-make-table eh-if (list vh))))
        (let ((ok1 (EffectHandlersIface-with-handlers
                     eh-if tbl
                     (lambda ()
                       (EffectHandlersIface-perform! eh-if 'dag/verify-branch '("good-branch" "cut-1" ())))))
              (ok2 (EffectHandlersIface-with-handlers
                     eh-if tbl
                     (lambda ()
                       (EffectHandlersIface-perform! eh-if 'dag/verify-branch '("bad-branch" "cut-2" ()))))))
          (check ok1 => #t)
          (check ok2 => #f))))

    (test-case "6. (emmu-kv +protocol-registry) ProtocolRegistryIface discovery and descriptor lookup"
      (let* ((iface (make-protocol-registry-iface))
             (reg   (ProtocolRegistryIface-create-registry iface))
             (ids   (ProtocolRegistryIface-ids iface reg)))
        (check (list? ids) => #t)
        (check (> (length ids) 0) => #t)
        (check (>= (ProtocolRegistryIface-version iface reg) 1) => #t)
        (check (hash-table? (ProtocolRegistryIface-discovery-json iface reg)) => #t)))

    (test-case "7. (residency +pareto-kdt-governor) ParetoKdtGovernorIface word packing, admission, and custody switch"
      (let* ((iface (make-pareto-kdt-governor-iface))
             (w     (ParetoKdtGovernorIface-pack-gen-word iface 1 4 19))
             (s0    (ParetoKdtGovernorIface-create-segment iface 1 8192 #t 500))
             (tbl   (ParetoKdtGovernorIface-create-table iface "metal" (vector s0) #t)))
        (check (ParetoKdtGovernorIface-word-custody iface w) => 1)
        (check (ParetoKdtGovernorIface-word-segs iface w) => 4)
        (check (ParetoKdtGovernorIface-word-gen iface w) => 19)
        ;; Reject unverified candidate when audit required; admit faster verified candidate
        (check (ParetoKdtGovernorIface-admit-candidate! iface tbl 0 2 4096 #f 200) => #f)
        (check (ParetoKdtGovernorIface-admit-candidate! iface tbl 0 2 4096 #t 250) => #t)
        (check (ParetoKdtGovernorIface-switch-custody! iface tbl #t) => #t)
        (check (kdt-segment-slot-id (ParetoKdtGovernorIface-active-segment iface tbl 0)) => 2)
        (check (> (ParetoKdtGovernorIface-gen-word iface tbl) 0) => #t)))

    (test-case "8. (residency +pressure-policy) PressurePolicyIface monotonic pressure classification and QoS tiers"
      (let ((iface (make-pressure-policy-iface)))
        (let ((p-hi  (PressurePolicyIface-avail-pct->pressure iface 60))
              (p-mid (PressurePolicyIface-avail-pct->pressure iface 20))
              (p-low (PressurePolicyIface-avail-pct->pressure iface 4)))
          (check (<= p-hi p-mid) => #t)
          (check (<= p-mid p-low) => #t))
        (let-values (((ok? code rep) (PressurePolicyIface-select-tdp-qos-tier iface 50 500)))
          (check ok? => #t)
          (check code => 200)
          (check (hash-table? rep) => #t))
        (check (hash-table? (PressurePolicyIface-sample-host-vm-pressure iface)) => #t)))

    (test-case "9. (residency +oopp-effect-handlers) OoppEffectHandlersIface sparse reverse KL and alarm handler"
      (let* ((iface  (make-oopp-effect-handlers-iface))
             (logits (f32vector 2.0 1.0 0.5 0.1))
             (cids   (u32vector 10 20 30 40))
             (kl     (OoppEffectHandlersIface-compute-reverse-kl iface logits logits 4 0))
             (ah     (OoppEffectHandlersIface-make-epistemic-alarm-handler iface)))
        (check (< (abs kl) 1.0e-5) => #t)
        (check (pair? ah) => #t)
        (check (car ah) => 'epistemic-alarm)))))
