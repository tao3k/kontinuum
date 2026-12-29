;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Contract and `:std/interface` verification for the seven converged
;;; epistemic serving bridge, cut policy, layer-stream coherency, egress
;;; broker, kernel staging, quant dispatch, and device wave driver Features.

(import :std/test
        :std/interface
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/types
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/epistemic-serving/interface
                   (Feature EpistemicServingBridgeFeature))
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/types
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/online-cut-policy/interface
                   (Feature OnlineCutPolicyFeature))
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/types
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/interface
                   (Feature LayerStreamCoherencyFeature))
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/types
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/interface
                   (Feature SpecEgressBrokerFeature))
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/types
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/kernel-staging/interface
                   (Feature KernelStagingFeature))
        :tao3k/kontinuum/runtime/residency/features/quant-dispatch/types
        :tao3k/kontinuum/runtime/residency/features/quant-dispatch/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/quant-dispatch/interface
                   (Feature QuantDispatchFeature))
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/types
        :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/objects
        (rename-in :tao3k/kontinuum/runtime/residency/features/device-wave-drivers/interface
                   (Feature DeviceWaveDriversFeature)))

(export runtime-epistemic-bridge-and-compute-leaves-features-pbt-test)

(def runtime-epistemic-bridge-and-compute-leaves-features-pbt-test
  (test-suite "Runtime Epistemic-Serving-Bridge & Pure-Runtime Leaf Yuanxu Features"

    (test-case "All seven Yuanxu Features satisfy their contracts and scope-qualified requires"
      (let* ((rs0 (.o (module := 'residency) (layer := 'runtime)))
             (rs1 (EnableResidencyEpistemicServingBridge rs0))
             (rs2 (EnableResidencyOnlineCutPolicy rs1))
             (rs3 (EnableResidencyDeviceWaveDrivers rs2))
             (rs4 (EnableResidencyLayerStreamCoherency rs3))
             (rs5 (EnableResidencySpecEgressBroker rs4))
             (rs6 (EnableResidencyQuantDispatch rs5))
             (rs7 (EnableResidencyKernelStaging rs6)))
        (check (element? ResidencyEpistemicServingBridgeFeatureContract rs1) => #t)
        (check (element? ResidencyOnlineCutPolicyFeatureContract rs2) => #t)
        (check (element? ResidencyDeviceWaveDriversFeatureContract rs3) => #t)
        (check (element? ResidencyLayerStreamCoherencyFeatureContract rs4) => #t)
        (check (element? ResidencySpecEgressBrokerFeatureContract rs5) => #t)
        (check (element? ResidencyQuantDispatchFeatureContract rs6) => #t)
        (check (element? ResidencyKernelStagingFeatureContract rs7) => #t)
        (check (.@ EpistemicServingBridgeFeature requires)
               => '(residency/frontier-governance residency/wave-arbiter evolution/probationary-distiller))
        (check (.@ OnlineCutPolicyFeature requires)
               => '(residency/memory-governor residency/residency-wave-guard residency/kv-tiering))
        (check (.@ LayerStreamCoherencyFeature requires)
               => '(concurrency/actor-executor residency/memory-governor-policy))
        (check (.@ SpecEgressBrokerFeature requires) => '(residency/serving-session-records))
        (check (.@ KernelStagingFeature requires) => '())
        (check (.@ QuantDispatchFeature requires) => '(concurrency/actor-executor))
        (check (.@ DeviceWaveDriversFeature requires) => '(residency/residency-wave-guard))))

    (test-case "Native :std/interface static accessors work cleanly across all seven Features"
      (let ((eb (make-epistemic-serving-bridge-iface))
            (oc (make-online-cut-policy-iface))
            (ls (make-layer-stream-coherency-iface))
            (se (make-spec-egress-broker-iface))
            (ks (make-kernel-staging-iface))
            (qd (make-quant-dispatch-iface))
            (dw (make-device-wave-drivers-iface)))
        (check (EpistemicServingBridgeIface? eb) => #t)
        (check (boolean? (EpistemicServingBridgeIface-semantic-cone-affected? eb '("sampling.temperature"))) => #t)
        (check (OnlineCutPolicyIface? oc) => #t)
        (check (hash-table? (OnlineCutPolicyIface-metrics oc)) => #t)
        (check (LayerStreamCoherencyIface? ls) => #t)
        (check (boolean? (LayerStreamCoherencyIface-backend-supported? ls "metal")) => #t)
        (check (fixnum? (LayerStreamCoherencyIface-scheduler-swaps ls)) => #t)
        (check (SpecEgressBrokerIface? se) => #t)
        (check (fixnum? (SpecEgressBrokerIface-stream-tail-count se)) => #t)
        (check (hash-table? (SpecEgressBrokerIface-metrics se)) => #t)
        (check (KernelStagingIface? ks) => #t)
        (KernelStagingIface-reset-state! ks)
        (check (hash-table? (KernelStagingIface-health-payload ks)) => #t)
        (check (QuantDispatchIface? qd) => #t)
        (check (fixnum? (QuantDispatchIface-waves-count qd)) => #t)
        (check (DeviceWaveDriversIface? dw) => #t)))

    (test-case "All eleven superseded server engine files are physically deleted"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/scheduler-plane/epistemic-bridge-state.ss"
          "server/scheduler-plane/epistemic-bridge-telemetry.ss"
          "server/scheduler-plane/epistemic-bridge.ss"
          "server/scheduler-plane/epistemic-pipeline.ss"
          "server/scheduler-plane/online-cut-policy.ss"
          "server/scheduler-plane/features/continuation-session/layer-stream-coherency.ss"
          "server/scheduler-plane/features/speculative-cascade/spec-egress-broker.ss"
          "server/compute-plane/kernel-staging.ss"
          "server/compute-plane/quant-dispatch.ss"
          "server/compute-plane/device-stratum-actuator.ss"
          "server/compute-plane/device-mcone-wave-driver.ss")))))
