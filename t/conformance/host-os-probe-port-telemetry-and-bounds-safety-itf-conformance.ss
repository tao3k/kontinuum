;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-os-probe-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (HostOsProbePortTelemetrySpec. @ ConformanceFunflowSpec.)
  target-name:          "host-os-probe-port-telemetry-and-bounds-safety"
  source-path:          "std/contracts/host-os-probe-port-capability.ss"
  boundary-probe-id:    "host-os-probe-port-telemetry-and-bounds-safety:bounds"
  concurrency-probe-id: "host-os-probe-port-telemetry-and-bounds-safety:p8-storm"
  attack-probe-id:      "host-os-probe-port-telemetry-and-bounds-safety:attack:oob-or-false-free"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((tot (cf-jint (cf-jref st "totalMb")))
           (av  (cf-jint (cf-jref st "availMb")))
           (nc  (cf-jint (cf-jref st "cpus")))
           (pc  (cf-jint (cf-jref st "pcores")))
           (ec  (cf-jint (cf-jref st "ecores")))
           (lvl (cf-jint (cf-jref st "pressureLevel")))
           (pct (cf-jint (cf-jref st "freePct")))
           (cap (make-hermetic-host-os-probe-port
                  'replay-probe
                  os-kind: 'macos cpus: nc pcores: pc ecores: ec
                  total-mb: tot avail-mb: av pressure-level: lvl
                  rss-kb: 2048 peak-rss-kb: 4096 cacheline-bytes: 128 page-bytes: 16384)))
      (with-host-os-probe-port-capability cap
        (lambda ()
          (let ((det (host-os-detailed-memory-telemetry))
                (p2  (make-u32vector 2 99))
                (h3  (make-u32vector 3 99)))
            (cf-assert-true! "replay-det-valid" (host-memory-telemetry-valid? det))
            (cf-assert-eq! "replay-det-tot" (host-memory-telemetry-total-ram-mib det) tot)
            (cf-assert-eq! "replay-det-gcap"
              (host-memory-telemetry-gpu-working-set-cap-mib det)
              (if (fx<= tot 36864) (fxquotient (fx* tot 2) 3) (fxquotient (fx* tot 3) 4)))
            (cf-assert-eq! "replay-det-lvl" (host-memory-telemetry-kernel-pressure-level det) lvl)
            (cf-assert-eq! "replay-det-pct" (host-memory-telemetry-kernel-free-pct det) pct)
            (cf-assert-eq! "replay-pressure-rc" (host-os-pressure! p2) 1)
            (cf-assert-eq! "replay-pressure-lvl" (u32vector-ref p2 0) lvl)
            (cf-assert-eq! "replay-pressure-pct" (u32vector-ref p2 1) pct)
            (cf-assert-eq! "replay-uma-rc" (host-probe-uma-headroom! h3) 0)
            (cf-assert-eq! "replay-uma-avail" (u32vector-ref h3 0) av)
            (cf-assert-eq! "replay-uma-tot" (u32vector-ref h3 1) tot)
            (cf-assert-eq! "replay-uma-lvl" (u32vector-ref h3 2) lvl))))))

  boundary-check!:
  (lambda ()
    ;; 1. Domain predicates: pressure level, power-of-two, host-memory-telemetry-valid?
    (for-each (lambda (l) (cf-assert-true! "lvl-ok" (host-probe-pressure-level-valid? l))) '(0 1 2))
    (for-each (lambda (l) (cf-assert-false! "lvl-bad" (host-probe-pressure-level-valid? l))) '(-1 3 'nominal))
    (for-each (lambda (n) (cf-assert-true! "pow2-ok" (host-probe-power-of-two? n))) '(1 64 128 4096 16384))
    (for-each (lambda (n) (cf-assert-false! "pow2-bad" (host-probe-power-of-two? n))) '(-4 0 3 96 3000))

    (let ((good (make-host-memory-telemetry 36864 24576 24576 4096 1024 2048 5120 4096 512 0 66 24576 0 0 0 0 12 8 4 #t)))
      (cf-assert-true! "tel-good" (host-memory-telemetry-valid? good))
      (cf-assert-false! "tel-non-struct" (host-memory-telemetry-valid? 'bad))
      (cf-assert-false! "tel-avail-gt-tot"
        (host-memory-telemetry-valid? (make-host-memory-telemetry 100 200 100 0 0 0 0 0 0 0 50 66 0 0 0 0 4 2 2 #t)))
      (cf-assert-false! "tel-swap-gt-tot"
        (host-memory-telemetry-valid? (make-host-memory-telemetry 100 50 50 0 0 0 0 10 20 0 50 66 0 0 0 0 4 2 2 #t)))
      (cf-assert-false! "tel-bad-lvl"
        (host-memory-telemetry-valid? (make-host-memory-telemetry 100 50 50 0 0 0 0 0 0 3 50 66 0 0 0 0 4 2 2 #t)))
      (cf-assert-false! "tel-bad-pct"
        (host-memory-telemetry-valid? (make-host-memory-telemetry 100 50 50 0 0 0 0 0 0 0 101 66 0 0 0 0 4 2 2 #t)))
      (cf-assert-false! "tel-bad-cores"
        (host-memory-telemetry-valid? (make-host-memory-telemetry 100 50 50 0 0 0 0 0 0 0 50 66 0 0 0 0 4 3 3 #t))))

    ;; 2. Constructor fail-closed rejections on impossible hardware parameters
    (cf-assert-rejects! "bad-os-kind" (lambda () (make-hermetic-host-os-probe-port 'p os-kind: "macos")))
    (cf-assert-rejects! "zero-cpus" (lambda () (make-hermetic-host-os-probe-port 'p cpus: 0)))
    (cf-assert-rejects! "pcores-gt-cpus" (lambda () (make-hermetic-host-os-probe-port 'p cpus: 4 pcores: 5)))
    (cf-assert-rejects! "sum-cores-gt-cpus" (lambda () (make-hermetic-host-os-probe-port 'p cpus: 4 pcores: 3 ecores: 2)))
    (cf-assert-rejects! "neg-total-mb" (lambda () (make-hermetic-host-os-probe-port 'p total-mb: -1)))
    (cf-assert-rejects! "avail-gt-total" (lambda () (make-hermetic-host-os-probe-port 'p total-mb: 1024 avail-mb: 2048)))
    (cf-assert-rejects! "bad-pressure-lvl" (lambda () (make-hermetic-host-os-probe-port 'p pressure-level: 3)))
    (cf-assert-rejects! "rss-gt-peak" (lambda () (make-hermetic-host-os-probe-port 'p rss-kb: 4096 peak-rss-kb: 2048)))
    (cf-assert-rejects! "bad-cacheline" (lambda () (make-hermetic-host-os-probe-port 'p cacheline-bytes: 96)))
    (cf-assert-rejects! "bad-page-bytes" (lambda () (make-hermetic-host-os-probe-port 'p page-bytes: 3000)))
    (cf-assert-rejects! "swap-used-gt-tot" (lambda () (make-hermetic-host-os-probe-port 'p swap-total-mb: 100 swap-used-mb: 200)))
    (cf-assert-rejects! "neg-gpu-cap" (lambda () (make-hermetic-host-os-probe-port 'p gpu-cap-mb: -1)))

    ;; 3. Full facade + vector bounds + zero-RAM 0% free + override validation + OS masks
    (let ((cap-mac (make-hermetic-host-os-probe-port
                     'mac-probe os-kind: 'macos cpus: 12 pcores: 8 ecores: 4
                     total-mb: 65536 avail-mb: 49152 rss-kb: 1024 peak-rss-kb: 2048
                     majflt: 3 cacheline-bytes: 128 l2-cache-kb: 4096 page-bytes: 16384))
          (cap-zero (make-hermetic-host-os-probe-port
                      'zero-probe os-kind: 'linux cpus: 4 pcores: 4 ecores: 0
                      total-mb: 0 avail-mb: 0)))
      (cf-assert-true! "cap-pred" (host-os-probe-port-capability? cap-mac))
      (cf-assert-rejects! "with-non-cap" (lambda () (with-host-os-probe-port-capability 'bad (lambda () 1))))
      (cf-assert-rejects! "reg-non-cap" (lambda () (register-host-os-probe-port-capability! 'bad)))

      (with-host-os-probe-port-capability cap-mac
        (lambda ()
          (let ((short11 (make-u64vector 11 0))
                (full19  (make-u64vector 19 0))
                (p1      (make-u32vector 1 0))
                (h2      (make-u32vector 2 0)))
            (cf-assert-eq! "tel-short11" (host-os-telemetry-u64! short11) 0)
            (cf-assert-eq! "tel-full19" (host-os-telemetry-u64! full19) 1)
            (cf-assert-eq! "tel-page" (u64vector-ref full19 15) 16384)
            (cf-assert-eq! "hw-backend" (host-backend-kind) 1)
            (cf-assert-eq! "hw-pcores" (host-hw-pcore-count) 8)
            (cf-assert-eq! "hw-ecores" (host-hw-ecore-count) 4)
            (cf-assert-eq! "hw-total" (host-hw-total-cores) 12)
            (cf-assert-eq! "hw-ram" (host-hw-ram-mb) 65536)
            (cf-assert-eq! "mac-det-gcap"
              (host-memory-telemetry-gpu-working-set-cap-mib (host-os-detailed-memory-telemetry))
              49152)
            (cf-assert-eq! "hw-avail" (host-hw-available-ram-bytes) (* 49152 1048576))
            (cf-assert-eq! "hw-avail2" (host-avail-ram) (* 49152 1048576))
            (cf-assert-eq! "hw-pres" (host-hw-vm-pressure-level) 0)
            (cf-assert-eq! "hw-cl" (host-hw-cacheline-bytes) 128)
            (cf-assert-eq! "hw-l2" (host-hw-l2-cache-kb) 4096)
            (cf-assert-eq! "hw-rss" (host-process-rss-kb) 1024)
            (cf-assert-eq! "hw-peak" (host-process-peak-rss-kb) 2048)
            (cf-assert-eq! "hw-majflt" (host-process-majflt) 3)
            (cf-assert-eq! "rss-pid0" (host-os-process-rss-bytes 0) 0)
            (cf-assert-eq! "rss-pid1" (host-os-process-rss-bytes 123) (* 1024 1024))
            (cf-assert-eq! "qos-set0" (host-apply-tdp-qos-self! 0) 1)
            (cf-assert-eq! "qos-get0" (host-os-silicon-lane-qos -1) #x21)
            (cf-assert-eq! "qos-set1" (host-os-silicon-lane-qos 1) 1)
            (cf-assert-eq! "qos-get1" (host-os-silicon-lane-qos -1) #x09)
            (cf-assert-eq! "qos-set2" (host-os-silicon-lane-qos 2) 1)
            (cf-assert-eq! "qos-get2" (host-os-silicon-lane-qos -1) #x19)
            (cf-assert-eq! "mac-czw" (czw-cap-mask) 31)
            (cf-assert-eq! "mac-e2e" (e2e-cap-mask) 15)
            (cf-assert-eq! "mac-tpr" (tpr-cap-mask) 15)
            (cf-assert-eq! "mac-erw" (erw-cap-mask) 31)
            (cf-assert-rejects! "pressure-short-vec" (lambda () (host-os-pressure! p1)))
            (cf-assert-rejects! "uma-short-vec" (lambda () (host-probe-uma-headroom! h2)))
            ;; Override validation & round-trip
            (cf-assert-rejects! "mem-ov-bad" (lambda () (host-os-set-memory-probe-override! 'bad)))
            (cf-assert-rejects! "det-ov-bad" (lambda () (host-os-set-detailed-probe-override! 42)))
            (host-os-set-memory-probe-override! (lambda () (values 1000 100 'critical)))
            (let-values (((t a ps) (host-os-memory-headroom-snapshot)))
              (cf-assert-eq! "ov-tot" t 1000)
              (cf-assert-eq! "ov-avail" a 100)
              (cf-assert-eq! "ov-sym" ps 'critical))
            (let ((d (host-os-detailed-memory-telemetry)))
              (cf-assert-true! "ov-det-valid" (host-memory-telemetry-valid? d))
              (cf-assert-eq! "ov-det-lvl" (host-memory-telemetry-kernel-pressure-level d) 2))
            (host-os-set-memory-probe-override! #f)
            (let ((custom (make-host-memory-telemetry 4096 1024 1024 0 0 0 0 0 0 1 25 2730 0 0 0 0 4 2 2 #t)))
              (host-os-set-detailed-probe-override! (lambda () custom))
              (cf-assert-eq! "det-ov-hit" (host-os-detailed-memory-telemetry) custom)
              (host-os-set-detailed-probe-override! #f)))))

      (with-host-os-probe-port-capability cap-zero
        (lambda ()
          (let ((p2 (make-u32vector 2 99)))
            (cf-assert-eq! "zero-pressure-rc" (host-os-pressure! p2) 1)
            (cf-assert-eq! "zero-pressure-lvl" (u32vector-ref p2 0) 2)
            (cf-assert-eq! "zero-pressure-pct-is-0" (u32vector-ref p2 1) 0)
            (cf-assert-eq! "lin-czw" (czw-cap-mask) 17)
            (cf-assert-eq! "lin-e2e" (e2e-cap-mask) 13)
            (cf-assert-eq! "lin-tpr" (tpr-cap-mask) 10)
            (cf-assert-eq! "lin-erw" (erw-cap-mask) 13)
            (let-values (((t a ps) (host-os-memory-headroom-snapshot)))
              (cf-assert-eq! "zero-tot" t 0)
              (cf-assert-eq! "zero-avail" a 0)
              (cf-assert-eq! "zero-crit" ps 'critical)))))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((k (fxmodulo (fx+ tid iter) 3))
           (tot (cond ((fx= k 0) 36864) ((fx= k 1) 16384) (else 0)))
           (av  (cond ((fx= k 0) 24576) ((fx= k 1) 3276) (else 0)))
           (cap (make-hermetic-host-os-probe-port
                  'w-probe os-kind: 'macos cpus: 8 pcores: 4 ecores: 4
                  total-mb: tot avail-mb: av)))
      (with-host-os-probe-port-capability cap
        (lambda ()
          (let ((p2 (make-u32vector 2 0))
                (h3 (make-u32vector 3 0))
                (d  (host-os-detailed-memory-telemetry)))
            (cf-assert-true! "w-det-ok" (host-memory-telemetry-valid? d))
            (cf-assert-eq! "w-p2-rc" (host-os-pressure! p2) 1)
            (cf-assert-eq! "w-h3-rc" (host-probe-uma-headroom! h3) 0)
            (when (fx= tot 0)
              (cf-assert-eq! "w-zero-pct" (u32vector-ref p2 1) 0)))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((tot (cf-jint (cf-jref final-st "totalMb")))
          (av  (cf-jint (cf-jref final-st "availMb")))
          (nc  (cf-jint (cf-jref final-st "cpus")))
          (pc  (cf-jint (cf-jref final-st "pcores")))
          (ec  (cf-jint (cf-jref final-st "ecores")))
          (lvl (cf-jint (cf-jref final-st "pressureLevel"))))
      (cf-assert-rejects! "attack-avail-gt-tot"
        (lambda () (make-hermetic-host-os-probe-port 'atk total-mb: tot avail-mb: av)))
      (cf-assert-rejects! "attack-cores-overflow"
        (lambda () (make-hermetic-host-os-probe-port 'atk cpus: nc pcores: pc ecores: ec)))
      (cf-assert-rejects! "attack-bad-pressure"
        (lambda () (make-hermetic-host-os-probe-port 'atk pressure-level: lvl)))
      (cf-assert-rejects! "attack-oob-vec"
        (lambda () (host-os-pressure! (make-u32vector 1 0)))))))

(def (main . args)
  (conformance-funflow-main! HostOsProbePortTelemetrySpec. args))
