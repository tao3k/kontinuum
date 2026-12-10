;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard Kontinuum Scope Module Facade for `runtime/residency-guard/`
;;; (Platform-Adaptive Residency & OS-Headroom Admission Guardrail, `REQ-EMMU-55`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (prefix-in "memory-floor-governor.ss" floor.)
        (prefix-in "dual-track-residency-plan.ss" plan.)
        (prefix-in "single-active-track-switcher.ss" switcher.)
        (prefix-in "adaptive-circuit-breaker.ss" breaker.))

(export ResidencyGuard)

(.def ResidencyGuard
  identity: 'residency-guard
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.residency-guard
          kontinuum.cap.os-headroom-protection
          kontinuum.cap.single-primary-mutex)
  core:
  (.o admissions: (.o)
      scope-contract: ResidencyGuardScopeType
      exports:
      (.o make-platform-headroom-policy: impl.make-platform-headroom-policy
          make-residency-guard-state: impl.make-residency-guard-state
          make-residency-lease-ledger: impl.make-residency-lease-ledger
          make-residency-telemetry-collector: impl.make-residency-telemetry-collector
          evaluate-residency-admission: impl.evaluate-residency-admission
          admit-model-residency: impl.admit-model-residency
          release-model-residency: impl.release-model-residency
          update-os-memory-pressure: impl.update-os-memory-pressure
          classify-os-pressure-from-avail-pct: impl.classify-os-pressure-from-avail-pct
          apply-os-pressure-sample: impl.apply-os-pressure-sample
          select-tdp-paced-qos-tier: impl.select-tdp-paced-qos-tier
          live-available-ram-admit?: impl.live-available-ram-admit?
          make-memory-floor-governor: floor.make-memory-floor-governor
          floor-governor-admit-model!: floor.floor-governor-admit-model!
          floor-governor-release-model!: floor.floor-governor-release-model!
          floor-governor-acquire-wave-borrow!: floor.floor-governor-acquire-wave-borrow!
          floor-governor-release-wave-borrow!: floor.floor-governor-release-wave-borrow!
          floor-governor-admit-allowed?: floor.floor-governor-admit-allowed?
          floor-governor-closed?: floor.floor-governor-closed?
          floor-governor-register-model-actuator!: floor.floor-governor-register-model-actuator!
          floor-governor-request-aux-hibernate!: floor.floor-governor-request-aux-hibernate!
          make-host-probed-memory-floor-governor: plan.make-host-probed-memory-floor-governor
          dual-track-co-residency-feasible?: plan.dual-track-co-residency-feasible?
          make-single-active-track-switcher: switcher.make-single-active-track-switcher
          track-switcher-register-track!: switcher.track-switcher-register-track!
          track-switcher-activate!: switcher.track-switcher-activate!
          track-switcher-hibernate-active!: switcher.track-switcher-hibernate-active!
          track-switcher-telemetry: switcher.track-switcher-telemetry
          adaptive-os-reserve-mib: breaker.adaptive-os-reserve-mib
          adaptive-gpu-working-set-cap-mib: breaker.adaptive-gpu-working-set-cap-mib
          adaptive-watermarks-mib: breaker.adaptive-watermarks-mib
          make-residency-circuit-breaker: breaker.make-residency-circuit-breaker
          make-host-probed-residency-circuit-breaker: breaker.make-host-probed-residency-circuit-breaker
          circuit-breaker-state: breaker.circuit-breaker-state
          circuit-breaker-snapshot-budget: breaker.circuit-breaker-snapshot-budget
          circuit-breaker-metrics: breaker.circuit-breaker-metrics
          prototypes: (.o base-policy: impl.PlatformHeadroomPolicy.
                          desktop-unified: impl.DesktopUnifiedMemoryPolicy.
                          server-discrete-vram: impl.DedicatedVramServerPolicy.
                          edge-constrained: impl.EdgeConstrainedMemoryPolicy.
                          memory-floor-policy: floor.MemoryFloorPolicy.
                          five-gib-floor: floor.SingleMachineFiveGigFloorPolicy.
                          co-residency-floor: floor.SingleMachineCoResidencyFloorPolicy.
                          adaptive-hardware: breaker.AdaptiveHardwareResidencyPolicy.
                          adaptive-server: breaker.AdaptiveServerResidencyPolicy.
                          tdp-envelope: impl.TdpPowerEnvelopePolicy.
                          desktop-tdp-efficiency: impl.DesktopEfficiencyTdpPolicy.
                          guard: impl.PlatformResidencyGuard.
                          floor-engine: floor.UnifiedMemoryFloorGovernorEngine.)
          contracts: (.o platform-headroom-policy: impl.PlatformHeadroomPolicyContract
                         admission-state: impl.ResidencyAdmissionStateType)))
  features: (.o))
