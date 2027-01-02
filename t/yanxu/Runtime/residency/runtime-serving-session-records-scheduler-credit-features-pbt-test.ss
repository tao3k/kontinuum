;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(residency +serving-session-records)` (`ServingSessionRecordsIface`)
;;;   2. `(residency +scheduler-credit)` (`SchedulerCreditIface`)
;;;   3. Physical deletion of all seven retired `server/scheduler-plane/` files.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/types
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/objects
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/types
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/objects)

(export runtime-serving-session-records-scheduler-credit-features-pbt-test)

(def runtime-serving-session-records-scheduler-credit-features-pbt-test
  (test-suite "Single-Authority Runtime ServingSessionRecords & SchedulerCredit Yuanxu Features PBT"

    (test-case "1. (residency +serving-session-records) ServingSessionRecordsIface prefix & telemetry"
      (let ((iface (.@ ResidencyServingSessionRecordsExports serving-session-records-iface)))
        (check (ServingSessionRecordsIface? iface) => #t)
        (check (ServingSessionRecordsIface-shared-prefix-len iface #(1 2 3 4) #(1 2 9 4)) => 2)
        (check (ServingSessionRecordsIface-subvector-prefix iface #(10 20 30 40) 2) => #(10 20))
        (check (list? (ServingSessionRecordsIface-egress-stats iface)) => #t)
        (check (list? (ServingSessionRecordsIface-egress-telemetry-snapshot iface)) => #t)
        (check (list? (ServingSessionRecordsIface-ingress-telemetry-snapshot iface)) => #t)
        (check (list? (ServingSessionRecordsIface-req-lifecycle-telemetry-snapshot iface)) => #t)
        (check (list? (ServingSessionRecordsIface-records-telemetry-snapshot iface)) => #t)
        (ServingSessionRecordsIface-reset-shutdown! iface)
        (check (ServingSessionRecordsIface-shutting-down? iface) => #f)
        (check (fx>= (ServingSessionRecordsIface-ingress-registry-size iface) 0) => #t)
        (check (ServingSessionRecordsIface-prefix-stratum-publish-tokens iface 37 16) => 37)))

    (test-case "2. (residency +scheduler-credit) SchedulerCreditIface fastpath counters & metrics"
      (let ((iface (.@ ResidencySchedulerCreditExports scheduler-credit-iface)))
        (check (SchedulerCreditIface? iface) => #t)
        (SchedulerCreditIface-steady-lane-reset! iface)
        (SchedulerCreditIface-record-plain-fast! iface)
        (SchedulerCreditIface-record-dag-skip! iface)
        (SchedulerCreditIface-record-tuner-skip! iface)
        (let ((fm (SchedulerCreditIface-steady-lane-metrics iface)))
          (check (hash-table? fm) => #t))))

    (test-case "3. Zero retired server/scheduler-plane modules remain on disk"
      (for-each
        (lambda (retired)
          (check (file-exists? retired) => #f))
        '("server/scheduler-plane/serve-record-defs.ss"
          "server/scheduler-plane/serve-egress-mailbox.ss"
          "server/scheduler-plane/serve-ingress-lifecycle.ss"
          "server/scheduler-plane/serve-req-lifecycle.ss"
          "server/scheduler-plane/serve-types-records.ss"
          "server/scheduler-plane/serve-types.ss"
          "server/scheduler-plane/scheduler-credit.ss")))))
