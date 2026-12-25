;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/substrate/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/substrate/types)

(include "conformance-funflow-runner.ss")

(def (%backend-by-idx i)
  (cond ((fx= i 0) 'cpu)
        ((fx= i 1) 'metal)
        ((fx= i 2) 'cuda)
        ((fx= i 3) 'rocm)
        ((fx= i 4) 'vulkan)
        ((fx= i 5) 'ascend)
        (else 'bogus-backend)))

(.def (KernelSubstrateTypesSpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-substrate-types-and-telemetry-safety"
  source-path:          "kernel/substrate/types.ss"
  boundary-probe-id:    "kernel-substrate-types-and-telemetry-safety:bounds"
  concurrency-probe-id: "kernel-substrate-types-and-telemetry-safety:p8-storm"
  attack-probe-id:      "kernel-substrate-types-and-telemetry-safety:attack:bad-core-or-peak"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bi (cf-jint (cf-jref st "backendIdx")))
           (pc (cf-jint (cf-jref st "pCores")))
           (ec (cf-jint (cf-jref st "eCores")))
           (tc (cf-jint (cf-jref st "totalCores")))
           (cl (cf-jint (cf-jref st "cachelineBytes")))
           (lb (cf-jint (cf-jref st "liveBlocks")))
           (pk (cf-jint (cf-jref st "peakLiveBlocks")))
           (cb (cf-jint (cf-jref st "cowCopyBlocks")))
           (cy (cf-jint (cf-jref st "cowCopyBytes")))
           (bk (%backend-by-idx bi))
           (topo `((p-cores . ,pc)
                   (e-cores . ,ec)
                   (total-cores . ,tc)
                   (ram-mb . 32768)
                   (cacheline-bytes . ,cl)
                   (l2-cache-kb . 4096)
                   (device-working-set-mb . 24576)))
           (cow  `((live-blocks . ,lb)
                   (peak-live-blocks . ,pk)
                   (cow-copy-blocks . ,cb)
                   (cow-copy-bytes . ,cy))))
      (cf-assert-true! "replay-backend" (element? BackendSymbol bk))
      (cf-assert-true! "replay-topo" (element? HardwareTopologyAlist topo))
      (cf-assert-true! "replay-cow" (element? ArenaCowStatsAlist cow))))

  boundary-check!:
  (lambda ()
    ;; 1. Closed 6-backend symbol domain
    (for-each (lambda (b)
                (cf-assert-true! "bk-pred" (substrate-backend-symbol? b))
                (cf-assert-true! "bk-type" (element? BackendSymbol b)))
              '(cpu metal cuda rocm vulkan ascend))
    (cf-assert-false! "bk-bad-sym" (substrate-backend-symbol? 'opencl))
    (cf-assert-false! "bk-bad-str" (substrate-backend-symbol? "metal"))

    ;; 2. Bitwise power-of-two & finite non-negative real helpers
    (for-each (lambda (n) (cf-assert-true! "pow2-ok" (substrate-power-of-two? n))) '(1 2 4 64 128 256))
    (for-each (lambda (n) (cf-assert-false! "pow2-bad" (substrate-power-of-two? n))) '(-64 0 3 6 48 96 "64"))
    (cf-assert-true! "real-zero" (substrate-nonneg-finite-real? 0))
    (cf-assert-true! "real-pos" (substrate-nonneg-finite-real? 12.5))
    (cf-assert-false! "real-neg" (substrate-nonneg-finite-real? -0.01))
    (cf-assert-false! "real-inf" (substrate-nonneg-finite-real? +inf.0))
    (cf-assert-false! "real-nan" (substrate-nonneg-finite-real? +nan.0))
    (cf-assert-false! "real-str" (substrate-nonneg-finite-real? "1.0"))

    ;; 3. Single-pass SubstrateBenchAlist (missing, dup, bad values, extra symbol key)
    (cf-assert-true! "bench-ok"
      (element? SubstrateBenchAlist
        '((ops . 0) (ns-per-op . 0.0) (mops-per-sec . 0.0) (checksum-positive? . #t))))
    (cf-assert-false! "bench-non-list" (substrate-bench-alist-valid? 42))
    (cf-assert-false! "bench-bad-entry" (substrate-bench-alist-valid? '(bad (ops . 1) (ns-per-op . 1.0) (mops-per-sec . 1.0))))
    (cf-assert-false! "bench-missing" (substrate-bench-alist-valid? '((ops . 1) (ns-per-op . 1.0))))
    (cf-assert-false! "bench-dup-ops" (substrate-bench-alist-valid? '((ops . 1) (ops . 2) (ns-per-op . 1.0) (mops-per-sec . 1.0))))
    (cf-assert-false! "bench-dup-ns" (substrate-bench-alist-valid? '((ops . 1) (ns-per-op . 1.0) (ns-per-op . 2.0) (mops-per-sec . 1.0))))
    (cf-assert-false! "bench-dup-mops" (substrate-bench-alist-valid? '((ops . 1) (ns-per-op . 1.0) (mops-per-sec . 1.0) (mops-per-sec . 2.0))))
    (cf-assert-false! "bench-neg-ops" (substrate-bench-alist-valid? '((ops . -1) (ns-per-op . 1.0) (mops-per-sec . 1.0))))
    (cf-assert-false! "bench-nan-ns" (substrate-bench-alist-valid? '((ops . 1) (ns-per-op . +nan.0) (mops-per-sec . 1.0))))
    (cf-assert-false! "bench-neg-mops" (substrate-bench-alist-valid? '((ops . 1) (ns-per-op . 1.0) (mops-per-sec . -1.0))))
    (cf-assert-false! "bench-bad-extra-key" (substrate-bench-alist-valid? '((ops . 1) (ns-per-op . 1.0) (mops-per-sec . 1.0) ("str" . 1))))

    ;; 4. Single-pass HardwareTopologyAlist
    (let ((ok-topo '((p-cores . 0) (e-cores . 0) (total-cores . 1)
                     (ram-mb . 1) (cacheline-bytes . 64) (l2-cache-kb . 1)
                     (device-working-set-mb . 1))))
      (cf-assert-true! "topo-min-ok" (element? HardwareTopologyAlist ok-topo)))
    (cf-assert-false! "topo-under-cores"
      (hardware-topology-alist-valid?
        '((p-cores . 8) (e-cores . 4) (total-cores . 11) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-zero-total"
      (hardware-topology-alist-valid?
        '((p-cores . 0) (e-cores . 0) (total-cores . 0) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-neg-p"
      (hardware-topology-alist-valid?
        '((p-cores . -1) (e-cores . 4) (total-cores . 4) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-neg-e"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (e-cores . -1) (total-cores . 4) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-zero-ram"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (e-cores . 0) (total-cores . 4) (ram-mb . 0) (cacheline-bytes . 64) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-bad-cl"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (e-cores . 0) (total-cores . 4) (ram-mb . 1024) (cacheline-bytes . 48) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-zero-l2"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (e-cores . 0) (total-cores . 4) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 0))))
    (cf-assert-false! "topo-dup-key"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (p-cores . 4) (e-cores . 0) (total-cores . 8) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 512))))
    (cf-assert-false! "topo-missing-key"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (e-cores . 0) (total-cores . 4) (ram-mb . 1024) (cacheline-bytes . 64))))
    (cf-assert-false! "topo-bad-pair"
      (hardware-topology-alist-valid? '(bad)))
    (cf-assert-false! "topo-bad-extra-key"
      (hardware-topology-alist-valid?
        '((p-cores . 4) (e-cores . 0) (total-cores . 4) (ram-mb . 1024) (cacheline-bytes . 64) (l2-cache-kb . 512) ("x" . 1))))

    ;; 5. Single-pass ArenaCowStatsAlist
    (cf-assert-true! "cow-zero-ok"
      (element? ArenaCowStatsAlist
        '((live-blocks . 0) (peak-live-blocks . 0) (cow-copy-blocks . 0) (cow-copy-bytes . 0))))
    (cf-assert-true! "cow-active-ok"
      (element? ArenaCowStatsAlist
        '((live-blocks . 4) (peak-live-blocks . 8) (cow-copy-blocks . 2) (cow-copy-bytes . 8192) (extra . #t))))
    (cf-assert-false! "cow-peak-lt-live"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 9) (peak-live-blocks . 8) (cow-copy-blocks . 0) (cow-copy-bytes . 0))))
    (cf-assert-false! "cow-blks-zero-bytes"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 1) (peak-live-blocks . 1) (cow-copy-blocks . 1) (cow-copy-bytes . 0))))
    (cf-assert-false! "cow-neg-live"
      (arena-cow-stats-alist-valid?
        '((live-blocks . -1) (peak-live-blocks . 0) (cow-copy-blocks . 0) (cow-copy-bytes . 0))))
    (cf-assert-false! "cow-neg-peak"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 0) (peak-live-blocks . -1) (cow-copy-blocks . 0) (cow-copy-bytes . 0))))
    (cf-assert-false! "cow-neg-cblks"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 0) (peak-live-blocks . 0) (cow-copy-blocks . -1) (cow-copy-bytes . 0))))
    (cf-assert-false! "cow-neg-cbytes"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 0) (peak-live-blocks . 0) (cow-copy-blocks . 0) (cow-copy-bytes . -1))))
    (cf-assert-false! "cow-dup-live"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 0) (live-blocks . 0) (peak-live-blocks . 0) (cow-copy-blocks . 0) (cow-copy-bytes . 0))))
    (cf-assert-false! "cow-missing"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 0) (peak-live-blocks . 0) (cow-copy-blocks . 0))))
    (cf-assert-false! "cow-bad-entry"
      (arena-cow-stats-alist-valid? '(bad)))
    (cf-assert-false! "cow-bad-extra-key"
      (arena-cow-stats-alist-valid?
        '((live-blocks . 0) (peak-live-blocks . 0) (cow-copy-blocks . 0) (cow-copy-bytes . 0) (123 . 0)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((bk (%backend-by-idx (fxmodulo (fx+ tid iter) 6)))
           (cl (if (fx= (fxmodulo iter 2) 0) 64 128)))
      (cf-assert-true! "w-bk" (element? BackendSymbol bk))
      (cf-assert-true! "w-topo"
        (hardware-topology-alist-valid?
          `((p-cores . 8) (e-cores . 4) (total-cores . 12) (ram-mb . 32768)
            (cacheline-bytes . ,cl) (l2-cache-kb . 4096))))
      (cf-assert-true! "w-cow"
        (arena-cow-stats-alist-valid?
          `((live-blocks . ,iter) (peak-live-blocks . ,(fx+ iter 2))
            (cow-copy-blocks . 1) (cow-copy-bytes . 4096))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bi (cf-jint (cf-jref final-st "backendIdx")))
          (pc (cf-jint (cf-jref final-st "pCores")))
          (ec (cf-jint (cf-jref final-st "eCores")))
          (tc (cf-jint (cf-jref final-st "totalCores")))
          (cl (cf-jint (cf-jref final-st "cachelineBytes")))
          (lb (cf-jint (cf-jref final-st "liveBlocks")))
          (pk (cf-jint (cf-jref final-st "peakLiveBlocks")))
          (cb (cf-jint (cf-jref final-st "cowCopyBlocks")))
          (cy (cf-jint (cf-jref final-st "cowCopyBytes"))))
      (cf-assert-false! "attack-bad-bk" (substrate-backend-symbol? (%backend-by-idx bi)))
      (cf-assert-false! "attack-bad-topo"
        (hardware-topology-alist-valid?
          `((p-cores . ,pc) (e-cores . ,ec) (total-cores . ,tc)
            (ram-mb . 32768) (cacheline-bytes . ,cl) (l2-cache-kb . 4096))))
      (cf-assert-false! "attack-bad-cow"
        (arena-cow-stats-alist-valid?
          `((live-blocks . ,lb) (peak-live-blocks . ,pk)
            (cow-copy-blocks . ,cb) (cow-copy-bytes . ,cy)))))))

(def (main . args)
  (conformance-funflow-main! KernelSubstrateTypesSpec. args))
