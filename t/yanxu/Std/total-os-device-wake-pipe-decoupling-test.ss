;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic 10-Slice Total Physical-World Port Decoupling Verification Suite
;;; (`t/yanxu/Std/total-os-device-wake-pipe-decoupling-test.ss`).
;;;
;;; Exercises Slices #9 (`HostBlockDeviceCap.`), #10 (`HostWakePipeCap.`),
;;; `HostProcessCap.` CLI argv/exit trapping, and dynamic `HostOsTelemetryCap.`
;;; OS/page-size/backend dispatch — 100% hermetically in-memory with ZERO OS
;;; FDs, ZERO disk files, ZERO OS pipes, ZERO OS flocks, and ZERO VM exits.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/still-arena-ops
        :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend-profiles)

(export total-os-device-wake-pipe-decoupling-test)

(def total-os-device-wake-pipe-decoupling-test
  (test-suite "10-Slice Total Physical-World Port Decoupling"

    (test-case "HostBlockDeviceCap.: hermetic virtual block device open/seek/rw/lock/close"
      (let ((blk-cap (make-hermetic-host-block-device-capability 'test-blk)))
        (check (host-block-device-capability? blk-cap) => #t)
        (with-host-block-device-capability blk-cap
          (lambda ()
            (let ((dev (host-block-device-open "/virtual/slab-0.bin" #t))
                  (wbuf (u8vector 11 22 33 44 55 66 77 88))
                  (rbuf (make-u8vector 8 0)))
              (check (hermetic-block-device-exists? blk-cap "/virtual/slab-0.bin") => #t)
              (check (host-block-device-lock! dev 'exclusive) => #t)
              (check (host-block-device-seek dev 16 'set) => 16)
              (check (host-block-device-write dev wbuf 0 8) => 8)
              (check (host-block-device-seek dev 0 'end) => 24)
              (check (host-block-device-unlock! dev) => #t)
              ;; Re-open via attach mode (create? = #f) from another handle
              (let ((dev2 (host-block-device-open "/virtual/slab-0.bin" #f)))
                (check (host-block-device-lock! dev2 'shared) => #t)
                (check (host-block-device-seek dev2 16 'set) => 16)
                (check (host-block-device-read dev2 rbuf 0 8) => 8)
                (check rbuf => wbuf)
                (check (host-block-device-unlock! dev2) => #t)
                ;; Exact-once close
                (check (host-block-device-close! dev2) => #t)
                (check (host-block-device-close! dev2) => #f)
                ;; Fail-closed read/write after close
                (check (host-block-device-read dev2 rbuf 0 8) => 0)
                (check (host-block-device-write dev2 wbuf 0 8) => 0))
              (check (host-block-device-close! dev) => #t))))))

    (test-case "still-arena-ops file-backed mode 1/0 runs 100% hermetically with zero disk files"
      (let ((blk-cap (make-hermetic-host-block-device-capability 'test-arena-blk))
            (st-cap  (make-hermetic-host-storage-capability '())))
        (with-host-block-device-capability blk-cap
          (lambda ()
            (with-host-storage-capability st-cap
              (lambda ()
                (let ((out1 (make-u64vector 2 0))
                      (out2 (make-u64vector 2 0))
                      (vpath "/hermetic/zero-disk-slab.arena"))
                  (check (still-arena-open vpath 4096 1 out1) => 1)
                  (let ((addr1 (u64vector-ref out1 0))
                        (sz1   (u64vector-ref out1 1)))
                    (check sz1 => 4096)
                    (check (still-arena-slot-open? addr1) => #t)
                    ;; Atomic store/fetch-add/CAS on virtual file-backed slab
                    (check (still-arena-atomic-u64 addr1 64 1 0 100) => 100)
                    (check (still-arena-atomic-u64 addr1 64 3 0 23) => 100)
                    (check (still-arena-atomic-u64 addr1 64 0 0 0) => 123)
                    (check (still-arena-atomic-u64 addr1 64 2 123 777) => 123)
                    (check (still-arena-atomic-u64 addr1 64 0 0 0) => 777)
                    ;; Attach mode 0 sees exact written bytes
                    (check (still-arena-open vpath 0 0 out2) => 1)
                    (let ((addr2 (u64vector-ref out2 0))
                          (payload (u8vector 1 2 3 4 5 6 7 8))
                          (readback (make-u8vector 8 0)))
                      (check (u64vector-ref out2 1) => 4096)
                      (check (still-arena-atomic-u64 addr2 64 0 0 0) => 777)
                      (check (still-arena-copy-u8 addr1 128 payload 0 8 0) => 1)
                      (check (still-arena-copy-u8 addr2 128 readback 0 8 1) => 1)
                      (check readback => payload)
                      (still-arena-close addr2 4096 vpath 0)
                      (check (still-arena-slot-open? addr2) => #f))
                    (still-arena-close addr1 4096 vpath 1)
                    (check (still-arena-slot-open? addr1) => #f)))))))))

    (test-case "HostWakePipeCap.: hermetic completion-backed wake channel (zero OS pipes)"
      (let ((wp-cap (make-hermetic-host-wake-pipe-capability 'test-wake)))
        (check (host-wake-pipe-capability? wp-cap) => #t)
        (with-host-wake-pipe-capability wp-cap
          (lambda ()
            (let-values (((hdl sfd) (host-wake-pipe-open)))
              (check (fixnum? sfd) => #t)
              (check (fx>= sfd 9000) => #t)
              (let ((buf (make-u8vector 16 0)))
                ;; Notify before wait -> wait immediately observes pending event
                (check (host-wake-pipe-notify! hdl) => #t)
                (check (host-wake-pipe-wait-input! hdl 0.01) => #t)
                ;; Drain clears pending events
                (host-wake-pipe-drain! hdl buf)
                (check (host-wake-pipe-wait-input! hdl 0.01) => #f)
                ;; Exact-once close
                (check (host-wake-pipe-close! hdl) => #t)
                (check (host-wake-pipe-close! hdl) => #f)
                (check (host-wake-pipe-notify! hdl) => #f)))))))

    (test-case "HostProcessCap.: hermetic argv & exit trap without halting VM"
      (let ((proc-cap (make-hermetic-host-process-capability 'test-cli
                        pid: 7777
                        cwd: "/virtual/work"
                        argv: '("/virtual/bin/gxi" "--serve" "--port" "8080"))))
        (with-host-process-capability proc-cap
          (lambda ()
            (check (host-process-command-line)
                   => '("/virtual/bin/gxi" "--serve" "--port" "8080"))
            (let ((caught
                   (with-catch
                     (lambda (e)
                       (if (hermetic-process-exit? e)
                         (hermetic-process-exit-code e)
                         -1))
                     (lambda ()
                       (host-process-exit! 2)
                       0))))
              (check caught => 2))))
        (check (atomic-box-ref (.@ proc-cap exits-box) (memory-order acquire))
               => '(2))))

    (test-case "HostOsTelemetryCap.: dynamic OS/page-size/backend dispatch (zero compile-time OS lock-in)"
      (let ((linux-tel (make-hermetic-host-os-telemetry-capability 'sim-linux
                         os-kind: 'linux page-size: 4096 arch-name: 'x86_64))
            (macos-tel (make-hermetic-host-os-telemetry-capability 'sim-macos
                         os-kind: 'macos page-size: 16384 arch-name: 'arm64)))
        (with-host-os-telemetry-capability linux-tel
          (lambda ()
            (check (host-os-name) => "linux")
            (check (host-os-page-bytes) => 4096)
            (check (backend-vendor "auto") => "Portable")
            (let ((dh (resolve-decision-head-backend-profile #f)))
              (check (.@ dh backend) => 'portable-cpu))))
        (with-host-os-telemetry-capability macos-tel
          (lambda ()
            (check (host-os-name) => "darwin")
            (check (host-os-page-bytes) => 16384)
            (check (backend-vendor "auto") => "Apple")
            (let ((dh (resolve-decision-head-backend-profile #f)))
              (check (.@ dh backend) => 'apple-metal))))))))
