;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Regression Suite for Total Runtime Host-Probe & ISA Capability Port
;;; Decoupling + Unified 25-Slice Total Hermetic World.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/std/contracts/hermetic-world-capability)

(export total-runtime-host-probe-and-isa-decoupling-test)

(def total-runtime-host-probe-and-isa-decoupling-test
  (test-suite "total-runtime-host-probe-and-isa-decoupling"

    (test-case "HostOsProbePortCap. hermetic deterministic telemetry, UMA, RSS, QoS & overrides"
      (let ((hp (make-hermetic-host-os-probe-port
                  'hermetic-probe-custom
                  os-kind:         'macos
                  cpus:            12
                  pcores:          8
                  ecores:          4
                  total-mb:        65536
                  avail-mb:        49152
                  pressure-level:  0
                  rss-kb:          262144
                  peak-rss-kb:     393216
                  majflt:          7
                  cacheline-bytes: 128
                  l2-cache-kb:     16384
                  page-bytes:      16384)))
        (check (host-os-probe-port-capability? hp) => #t)
        (with-host-os-probe-port-capability hp
          (lambda ()
            (check (host-backend-kind) => 1)
            (check (host-hw-pcore-count) => 8)
            (check (host-hw-ecore-count) => 4)
            (check (host-hw-total-cores) => 12)
            (check (host-hw-ram-mb) => 65536)
            (check (host-hw-available-ram-bytes) => (* 49152 1048576))
            (check (host-hw-vm-pressure-level) => 0)
            (check (host-hw-cacheline-bytes) => 128)
            (check (host-hw-l2-cache-kb) => 16384)
            (check (host-process-rss-kb) => 262144)
            (check (host-process-peak-rss-kb) => 393216)
            (check (host-process-majflt) => 7)
            (check (host-os-process-rss-bytes 1234) => (* 262144 1024))
            (check (host-os-process-rss-bytes 0) => 0)
            (check (czw-cap-mask) => 31)
            (check (e2e-cap-mask) => 15)
            (check (tpr-cap-mask) => 15)
            (check (erw-cap-mask) => 31)
            ;; UMA headroom & live pressure vectors
            (let ((uma (make-u32vector 3 0))
                  (prs (make-u32vector 2 0)))
              (check (host-probe-uma-headroom! uma) => 0)
              (check (u32vector-ref uma 0) => 49152)
              (check (u32vector-ref uma 1) => 65536)
              (check (u32vector-ref uma 2) => 0)
              (check (host-live-os-pressure! prs) => 1)
              (check (u32vector-ref prs 0) => 0)
              (check (u32vector-ref prs 1) => 75))
            ;; QoS lane transitions
            (check (host-os-silicon-lane-qos -1) => #x19)
            (check (host-apply-tdp-qos-self! 0) => 1)
            (check (host-os-silicon-lane-qos -1) => #x21)
            (check (host-apply-tdp-qos-self! 1) => 1)
            (check (host-os-silicon-lane-qos -1) => #x09)
            ;; Detailed telemetry struct
            (let ((det (host-os-detailed-memory-telemetry)))
              (check (host-memory-telemetry? det) => #t)
              (check (host-memory-telemetry-total-ram-mib det) => 65536)
              (check (host-memory-telemetry-effective-avail-mib det) => 49152)
              (check (host-memory-telemetry-pcores det) => 8)
              (check (host-memory-telemetry-ecores det) => 4)
              (check (host-memory-telemetry-unified-memory? det) => #t))
            ;; Probe override roundtrip
            (host-os-set-memory-probe-override! (lambda () (values 32768 4096 'critical)))
            (let-values (((tot avail sym) (host-os-memory-headroom-snapshot)))
              (check tot => 32768)
              (check avail => 4096)
              (check sym => 'critical))
            (host-os-set-memory-probe-override! #f)))))

    (test-case "SubstrateIsaCapsPortCap. synthetic ISA bitmask, FNV-64 validation & dynamic CPU tracking"
      (let* ((minimal-mask (fxior +cap-arm64-neon+ +cap-plan-bytecode+ +cap-arm-sdot+))
             (ip (make-hermetic-substrate-isa-caps-port
                   'hermetic-isa-no-i8mm
                   isa-mask:     minimal-mask
                   pool-threads: 6
                   k-tile-blks:  8)))
        (check (substrate-isa-caps-port-capability? ip) => #t)
        (with-substrate-isa-caps-port-capability ip
          (lambda ()
            (let ((caps (active-substrate-caps)))
              (check (substrate-caps? caps) => #t)
              (check (substrate-caps-valid? caps) => #t)
              (check (substrate-caps-policy-bits caps) => 0)
              (check (substrate-caps-pool-threads caps) => 6)
              (check (substrate-caps-k-tile-blks caps) => 8)
              (check (substrate-has-sdot?) => #t)
              (check (substrate-has-i8mm?) => #f)
              (check (substrate-has-emmu-metal-async-ffn?) => #f)
              (check (substrate-framework-boundary-admissible?) => #t))))))

    (test-case "Unified 25-slice TotalHermeticWorldCap. atomic bind, dynamic CPU tracking & nested LIFO unwind"
      (check (length +total-hermetic-world-slice-names+) => 25)
      (let ((outer (make-total-hermetic-world
                     'hermetic-total-outer
                     os-kind:  'linux
                     cpus:     4
                     total-mb: 16384
                     avail-mb: 12288
                     isa-mask: (fxior +cap-plan-bytecode+ +cap-arm-sdot+)))
            (inner (make-total-hermetic-world
                     'hermetic-total-inner
                     os-kind:  'macos
                     cpus:     16
                     total-mb: 98304
                     avail-mb: 65536
                     isa-mask: #xFFFFFFFF)))
        (check (total-hermetic-world? outer) => #t)
        (with-total-hermetic-world outer
          (lambda ()
            (check (total-hermetic-world-all-25-slices-hermetic? outer) => #t)
            (check (host-hw-ram-mb) => 16384)
            (check (host-hw-total-cores) => 4)
            (check (czw-cap-mask) => 17)
            (check (substrate-caps-pool-threads (active-substrate-caps)) => 4)
            (check (substrate-has-i8mm?) => #f)
            (with-total-hermetic-world inner
              (lambda ()
                (check (total-hermetic-world-all-25-slices-hermetic? inner) => #t)
                (check (host-hw-ram-mb) => 98304)
                (check (host-hw-total-cores) => 16)
                (check (czw-cap-mask) => 31)
                (check (substrate-caps-pool-threads (active-substrate-caps)) => 16)
                (check (substrate-has-i8mm?) => #t)
                (let ((snap (total-hermetic-world-snapshot inner)))
                  (check (cdr (assq 'all-25-hermetic? snap)) => #t)
                  (check (cdr (assq 'slice-count snap)) => 25))))
            ;; Exact LIFO unwind back to outer 25-slice world
            (check (total-hermetic-world-all-25-slices-hermetic? outer) => #t)
            (check (host-hw-ram-mb) => 16384)
            (check (host-hw-total-cores) => 4)
            (check (czw-cap-mask) => 17)
            (check (substrate-caps-pool-threads (active-substrate-caps)) => 4)
            (check (substrate-has-i8mm?) => #f)))))))
