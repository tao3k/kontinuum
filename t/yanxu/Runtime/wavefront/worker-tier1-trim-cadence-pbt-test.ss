;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Unit Suite for Worker-Hosted `Tier-1` Probe Admission (`WTC-1`),
;;; Monotonic Worker-to-Coordinator Cold-Expert Trim Telemetry Merge (`WTC-2`),
;;; Live Multi-Turn `Bucket-3` Split-Merkle Cadence Driving (`WTC-3`), and
;;; Zero-GPU `KGS4` Cadence Checkpoint Slab Codec.

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export worker-tier1-trim-cadence-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def worker-tier1-trim-cadence-pbt-test
  (test-suite "WTC-1..3 Worker Tier-1 Probe, Monotonic Trim Telemetry & Live Bucket-3 Cadence"
    (test-case "WTC-1 fail-closed worker Tier-1 probe admission prevents interference and cold loads"
      ;; Active foreground turn -> always 0
      (check (qsm.worker-tier1-probe-admission #f #t #t 1 0 32 3 4096 256) => 0)
      ;; Unloaded slot -> always 0 (no unsolicited multi-GB cold load)
      (check (qsm.worker-tier1-probe-admission #f #f #t 0 0 32 3 4096 256) => 0)
      ;; Shutting down -> always 0
      (check (qsm.worker-tier1-probe-admission #t #t #t 0 0 32 3 4096 256) => 0)
      ;; VM pressure > 0 -> always 0
      (check (qsm.worker-tier1-probe-admission #f #t #t 0 1 32 3 4096 256) => 0)
      ;; Empty or oversized UTF-8 payloads -> always 0
      (check (qsm.worker-tier1-probe-admission #f #t #t 0 0 0 3 4096 256) => 0)
      (check (qsm.worker-tier1-probe-admission #f #t #t 0 0 32 0 4096 256) => 0)
      (check (qsm.worker-tier1-probe-admission #f #t #t 0 0 4097 3 4096 256) => 0)
      (check (qsm.worker-tier1-probe-admission #f #t #t 0 0 32 257 4096 256) => 0)
      ;; Idle, loaded, healthy, bounded -> admits (1)
      (check (qsm.worker-tier1-probe-admission #f #t #t 0 0 48 3 4096 256) => 1))

    (test-case "WTC-2 monotonic worker trim snapshot validation rejects regressions and bad sums"
      ;; Initial valid zero or positive snapshot accepted
      (check (qsm.worker-trim-snapshot-accept? 0 0 0 1 1 0 0 640 60) => #t)
      (check (qsm.worker-trim-snapshot-accept? 1 640 60 2 2 0 0 1280 120) => #t)
      (check (qsm.worker-trim-snapshot-accept? 2 1280 120 3 2 1 1 2560 240) => #t)
      ;; Out-of-order regressing trim count -> rejected!
      (check (qsm.worker-trim-snapshot-accept? 3 2560 240 2 2 0 0 2560 240) => #f)
      ;; Regressing bytes_advised_mib -> rejected!
      (check (qsm.worker-trim-snapshot-accept? 3 2560 240 4 3 1 1 2000 300) => #f)
      ;; Inconsistent async + sync != trims -> rejected!
      (check (qsm.worker-trim-snapshot-accept? 0 0 0 5 3 1 0 100 10) => #f)
      ;; urgent > sync -> rejected!
      (check (qsm.worker-trim-snapshot-accept? 0 0 0 3 2 1 2 100 10) => #f))

    (test-case "WTC-3 gateway Bucket-3 cadence step preserves exact Euclidean accounting & CHF-3 health"
      ;; Invalid BFL-2 bounds fail closed (0)
      (check (qsm.gateway-bucket3-cadence-step 0 0 16 8) => 0)
      (check (qsm.gateway-bucket3-cadence-step 0 16 16 8) => 0)
      (check (qsm.gateway-bucket3-cadence-step 0 8 257 8) => 0)
      ;; Randomized 2000-step multi-turn PBT checking inductive CHF-3 preservation
      (let lp ((i 0) (rng 918273) (toks 0) (max-tail 0))
        (when (fx< i 2000)
          (let* ((r1 (:- (%lcg rng) :fixnum))
                 (em (fxmodulo r1 37))
                 (pk (qsm.gateway-bucket3-cadence-step toks 8 16 em)))
            (let-values (((ok? cuts rem) (qsm.gateway-bucket3-cadence-step-unpack pk)))
              (check ok? => #t)
              (check cuts => (fxquotient (fx+ toks em) 8))
              (check rem => (fxmodulo (fx+ toks em) 8))
              (check (fx< rem 8) => #t)
              (let ((nm (fxmax max-tail (if (fx> cuts 0) 8 rem))))
                (check (qsm.bucket3-cadence-telemetry-healthy? 8 16 rem nm) => #t)
                (lp (fx+ i 1) r1 rem nm)))))))

    (test-case "Zero-GPU KGS4 cadence checkpoint slab round-trips header & FNV-64 integrity"
      (let* ((slab (qsm.gpu-cutset-pack-cadence-slab 16 3 2 262144 1024 7))
             (hdr  (qsm.gpu-cutset-parse-slab-header slab)))
        (check (qsm.gpu-cutset-slab-header? hdr) => #t)
        (check (qsm.gpu-cutset-slab-header-slab-idx hdr) => 0)
        (check (qsm.gpu-cutset-slab-header-total-slabs hdr) => 1)
        (check (qsm.gpu-cutset-slab-header-cut-pos hdr) => 16)
        (check (qsm.gpu-cutset-slab-header-dred-epoch hdr) => 3)
        (check (qsm.gpu-cutset-slab-header-plasticity-epoch hdr) => 2)
        (check (qsm.gpu-cutset-slab-header-commit-gen hdr) => 7)
        ;; Corrupted payload byte fails FNV-64 integrity check!
        (u8vector-set! slab 70 (fxxor (u8vector-ref slab 70) #xFF))
        (check (qsm.gpu-cutset-parse-slab-header slab) => #f)))))
