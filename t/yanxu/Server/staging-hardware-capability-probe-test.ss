;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lightweight Mutation-Oracle & Live mTLS Auto-Offer Bootstrap Suite
;;; for `hardware-capability-probe.ss` (`48.05`, `48.06`, `48.07`).
;;;
;;; Intentionally avoids `engine-actor` / `pd-handoff` / `serve-ensemble`
;;; imports so LeanPoo's strict real-code mutator runs well below the 1 GiB
;;; RSS envelope while exercising every single hardware probe branch:
;;;   1. Apple TB5 (`48.05`): raw `rdma_enX` admission skipping `bridge0`,
;;;      explicit TB5 `bridge0`-only fail-closed downgrade (`tb5-bridge0-downgrade`),
;;;      `mr-count == 1`, `qp-limit` clamping (`1..10`), and pre-RTR admission
;;;      yielding `'downgraded-ip` with `tb5-bridge-zero-bound == 0`.
;;;   2. Linux RoCEv2/IB (`48.06`): valid verbs interface selection rejecting
;;;      `lo` and `bridge*`, `gid-index` & `ib-imm-capable?` preservation, and
;;;      missing-verbs fail-safe degradation (`rocev2-no-verbs-device`).
;;;   3. Huawei Ascend (`48.07`): Plane-F (`'hixl-plane-f`) + `die-id` admission,
;;;      Plane-M (`'ub-moe`) fail-closed rejection (`ascend-ub-plane-rejected`),
;;;      and missing-NPU degradation (`ascend-no-npu-device`).
;;;   4. `'auto` topology selection across macOS, Linux, Ascend, and unknown OS
;;;      plus `file-shm` vs `local-shm` fallback and deterministic positive QPNs.
;;;   5. Hermetic `HostEnvCap.` + `HostOsTelemetryCap.` live env collection and
;;;      `open-staging-transport-from-probe`.
;;;   6. Live dual-node Ed25519/UCAN mTLS zero-config `ensemble-bootstrap-staging-peer!`.

(import :std/test
        :std/os/pid
        :std/string/utf8
        :std/time/time
        :std/sync/threads
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-channel-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/hardware-capability-probe
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor)

(export staging-hardware-capability-probe-test)

(def %probe-pass (string->utf8 "kontinuum-staging-hw-probe-pass"))

(def (%alist-ref al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %probe-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%wait-until pred (max-iters : :fixnum := 200))
  (let lp ((i 0))
    (cond
      ((pred) #t)
      ((fx>= i max-iters) #f)
      (else
       (thread-sleep! 0.01)
       (lp (fx+ i 1))))))

(def staging-hardware-capability-probe-test
  (test-suite "Tri-Backend Hardware Interconnect Capability Probe & mTLS Auto-Offer"

    (test-case "1. Apple TB5 (48.05): raw rdma_enX admission, bridge0 fail-closed downgrade & QP clamp"
      ;; Mixed candidate list: skips bridge0 and short "rdma_en", picks raw "rdma_en0".
      (let* ((inp (make-staging-hardware-probe-input
                    'macos 'apple-tb5 '("bridge0" "rdma_en" "en0" "rdma_en0" "rdma_en1")
                    2 #f 0 'none #f #f 64))
             (cap (probe-staging-hardware-from-input inp))
             (snap (staging-hardware-capability-snapshot cap)))
        (check (staging-hardware-capability-selected-backend cap) => 'apple-tb5)
        (check (staging-hardware-capability-profile-name cap) => 'apple-tb5)
        (check (staging-hardware-capability-provider-kind cap) => +interconnect-prov-ibverbs-uc+)
        (check (staging-hardware-capability-iface-name cap) => "rdma_en0")
        (check (staging-hardware-capability-qp-limit cap) => 10)
        (check (staging-hardware-capability-mr-count cap) => 1)
        (check (staging-hardware-capability-gid-index cap) => 2)
        (check (staging-hardware-capability-degraded? cap) => #f)
        (check (staging-hardware-capability-degrade-reason cap) => 'none)
        (check (staging-bucket-offsets-canonical? (staging-hardware-capability-bucket-offsets cap)) => #t)
        (check (%alist-ref snap 'selected-backend) => 'apple-tb5)
        (check (%alist-ref snap 'iface-name) => "rdma_en0")
        (check (%alist-ref snap 'degraded) => #f))

      ;; Explicit TB5 with bridge0-only degrades fail-closed; control-plane admits as 'downgraded-ip with bridgeZeroBound == 0.
      (let* ((inp-b0 (make-staging-hardware-probe-input
                       'macos "apple-tb5" '("bridge0" "en0")
                       -5 #f 0 'none #f #f 6))
             (cap-b0 (probe-staging-hardware-from-input inp-b0))
             (offer  (synthesize-local-staging-offer "did:key:tb5-bridge-node" cap-b0
                                                     ucan-cap-slot: 3 session-epoch: 2))
             (ctrl   (create-tri-backend-controller 'apple-tb5 6))
             (reg    (create-staging-control-plane-registry ctrl)))
        (check (staging-hardware-capability-selected-backend cap-b0) => 'apple-tb5)
        (check (staging-hardware-capability-provider-kind cap-b0) => +interconnect-prov-still-loopback+)
        (check (staging-hardware-capability-iface-name cap-b0) => "bridge0")
        (check (staging-hardware-capability-qp-limit cap-b0) => 6)
        (check (staging-hardware-capability-gid-index cap-b0) => 0)
        (check (staging-hardware-capability-degraded? cap-b0) => #t)
        (check (staging-hardware-capability-degrade-reason cap-b0) => 'tb5-bridge0-downgrade)
        (let-values (((st sess) (staging-handshake-admit-offer! reg offer)))
          (check st => 'downgraded-ip)
          (check (staging-peer-session? sess) => #t)
          (check (staging-peer-session-hardware-route sess) => 'downgrade-ip-bypass)
          (check (%alist-ref (tri-backend-controller-snapshot ctrl) 'tb5-bridge-zero-bound) => 0))))

    (test-case "2. Linux RoCEv2/IB (48.06) & Huawei Ascend (48.07) hardware envelope guards"
      ;; Linux RoCEv2/IB skips lo & bridge0, picks mlx5_0, preserves gid-index & ib-imm-capable?.
      (let* ((inp (make-staging-hardware-probe-input
                    'linux 'linux-rocev2 '("lo" "bridge0" "mlx5_0")
                    3 #t 0 'none #f #f 0))
             (cap (probe-staging-hardware-from-input inp)))
        (check (staging-hardware-capability-selected-backend cap) => 'linux-rocev2)
        (check (staging-hardware-capability-provider-kind cap) => +interconnect-prov-ibverbs-uc+)
        (check (staging-hardware-capability-iface-name cap) => "mlx5_0")
        (check (staging-hardware-capability-gid-index cap) => 3)
        (check (staging-hardware-capability-ib-imm-capable? cap) => #t)
        (check (staging-hardware-capability-qp-limit cap) => 10)
        (check (staging-hardware-capability-degraded? cap) => #f))

      ;; Linux RoCEv2 without any valid verbs device degrades fail-safe to local-shm.
      (let* ((inp (make-staging-hardware-probe-input
                    'linux 'linux-rocev2 '("lo" "bridge1")
                    0 #f 0 'none #f "/tmp/roce-fallback.shm" 8))
             (cap (probe-staging-hardware-from-input inp)))
        (check (staging-hardware-capability-selected-backend cap) => 'local-shm)
        (check (staging-hardware-capability-profile-name cap) => 'file-shm)
        (check (staging-hardware-capability-provider-kind cap) => +interconnect-prov-file-shm+)
        (check (staging-hardware-capability-degraded? cap) => #t)
        (check (staging-hardware-capability-degrade-reason cap) => 'rocev2-no-verbs-device))

      ;; Huawei Ascend DaVinci with NPU + disjoint Plane-F succeeds.
      (let* ((inp (make-staging-hardware-probe-input
                    'linux 'ascend-hixl '()
                    0 #f 3 'hixl-plane-f #t #f 0))
             (cap (probe-staging-hardware-from-input inp)))
        (check (staging-hardware-capability-selected-backend cap) => 'ascend-hixl)
        (check (staging-hardware-capability-provider-kind cap) => +interconnect-prov-ascend-p2p+)
        (check (staging-hardware-capability-iface-name cap) => "hixl0")
        (check (staging-hardware-capability-plane-sym cap) => 'hixl-plane-f)
        (check (staging-hardware-capability-die-id cap) => 3)
        (check (staging-hardware-capability-degraded? cap) => #f))

      ;; Huawei Ascend Plane-M ('ub-moe) rejected fail-closed; missing NPU rejected fail-closed.
      (let* ((cap-ub  (probe-staging-hardware-from-input
                        (make-staging-hardware-probe-input
                          'linux 'ascend-hixl '("hixl0") 0 #f 1 'ub-moe #t #f 0)))
             (cap-nonpu (probe-staging-hardware-from-input
                          (make-staging-hardware-probe-input
                            'linux 'ascend-hixl '("hixl0") 0 #f 1 'hixl-plane-f #f #f 0))))
        (check (staging-hardware-capability-selected-backend cap-ub) => 'local-shm)
        (check (staging-hardware-capability-degraded? cap-ub) => #t)
        (check (staging-hardware-capability-degrade-reason cap-ub) => 'ascend-ub-plane-rejected)
        (check (staging-hardware-capability-selected-backend cap-nonpu) => 'local-shm)
        (check (staging-hardware-capability-degraded? cap-nonpu) => #t)
        (check (staging-hardware-capability-degrade-reason cap-nonpu) => 'ascend-no-npu-device)))

    (test-case "3. Auto topology resolution, deterministic QPNs & hermetic HostEnvCap live probe"
      ;; 'auto across macOS (with/without rdma_en), Linux Ascend, Linux verbs, and unknown OS.
      (let ((c-mac-ok (probe-staging-hardware-from-input
                        (make-staging-hardware-probe-input 'macos 'auto '("rdma_en2") 0 #f 0 'none #f #f 0)))
            (c-mac-fb (probe-staging-hardware-from-input
                        (make-staging-hardware-probe-input 'macos 'auto '("bridge0") 0 #f 0 'none #f #f 0)))
            (c-lin-npu (probe-staging-hardware-from-input
                         (make-staging-hardware-probe-input 'linux 'auto '() 0 #f 2 'hixl-plane-f #t #f 0)))
            (c-lin-ib (probe-staging-hardware-from-input
                        (make-staging-hardware-probe-input 'linux 'auto '("mlx5_1") 1 #t 0 'none #f #f 0)))
            (c-unk    (probe-staging-hardware-from-input
                        (make-staging-hardware-probe-input 'unknown 'auto '() 0 #f 0 'none #f #f 0)))
            (c-loc    (probe-staging-hardware-from-input
                        (make-staging-hardware-probe-input 'macos 'local-shm '() 0 #f 0 'none #f #f -4))))
        (check (staging-hardware-capability-selected-backend c-mac-ok) => 'apple-tb5)
        (check (staging-hardware-capability-selected-backend c-mac-fb) => 'local-shm)
        (check (staging-hardware-capability-degrade-reason c-mac-fb) => 'auto-local-shm-fallback)
        (check (staging-hardware-capability-selected-backend c-lin-npu) => 'ascend-hixl)
        (check (staging-hardware-capability-selected-backend c-lin-ib) => 'linux-rocev2)
        (check (staging-hardware-capability-selected-backend c-unk) => 'local-shm)
        (check (staging-hardware-capability-selected-backend c-loc) => 'local-shm)
        (check (staging-hardware-capability-degraded? c-loc) => #f)
        (check (staging-hardware-capability-qp-limit c-loc) => 10))

      ;; Deterministic positive 23-bit QPNs & explicit override.
      (let ((q1 (derive-deterministic-staging-qpn "did:key:alpha" 1))
            (q2 (derive-deterministic-staging-qpn "did:key:alpha" 1))
            (q3 (derive-deterministic-staging-qpn "did:key:alpha" 2))
            (q4 (derive-deterministic-staging-qpn "did:key:beta"  1)))
        (check (and (fixnum? q1) (fx> q1 0) (fx<= q1 #x7FFFFE)) => #t)
        (check q1 => q2)
        (check (not (fx= q1 q3)) => #t)
        (check (not (fx= q1 q4)) => #t))

      ;; Hermetic HostEnvCap + HostOsTelemetryCap live probe & opt-in transport open.
      (let ((env-off (make-hermetic-host-env-capability 'probe-env-off '()))
            (env-on  (make-hermetic-host-env-capability
                       'probe-env-on
                       '(("KONTINUUM_STAGING_PROFILE"      . "auto")
                         ("KONTINUUM_STAGING_IFACES"       . "lo, bridge0, mlx5_2")
                         ("KONTINUUM_STAGING_GID_INDEX"    . "4")
                         ("KONTINUUM_STAGING_IB_IMM"       . "true")
                         ("KONTINUUM_STAGING_ASCEND_NPU"   . "false")
                         ("KONTINUUM_STAGING_ASCEND_PLANE" . "hixl-plane-f")
                         ("KONTINUUM_STAGING_QP_LIMIT"     . "8"))))
            (os-lin  (make-hermetic-host-os-telemetry-capability 'probe-os-linux os-kind: 'linux)))
        ;; Disabled when env unset -> (values #f #f)
        (with-host-env-capability env-off
          (lambda ()
            (let-values (((tr cap) (open-staging-transport-from-probe "did:key:off")))
              (check tr => #f)
              (check cap => #f))))
        ;; Enabled via hermetic Linux env -> resolves RoCEv2 + IB imm + qp-limit 8
        (with-host-os-telemetry-capability os-lin
          (lambda ()
            (with-host-env-capability env-on
              (lambda ()
                (let-values (((tr cap) (open-staging-transport-from-probe "did:key:lin-node")))
                  (unwind-protect
                    (begin
                      (check (staging-ensemble-wire-transport? tr) => #t)
                      (check (staging-hardware-capability? cap) => #t)
                      (check (staging-hardware-capability-selected-backend cap) => 'linux-rocev2)
                      (check (staging-hardware-capability-iface-name cap) => "mlx5_2")
                      (check (staging-hardware-capability-gid-index cap) => 4)
                      (check (staging-hardware-capability-ib-imm-capable? cap) => #t)
                      (check (staging-hardware-capability-qp-limit cap) => 8)
                      (let ((off (synthesize-local-staging-offer "did:key:lin-node" cap qpn-override: 4242)))
                        (check (staging-handshake-offer-qpn off) => 4242)))
                    (when (staging-ensemble-wire-transport? tr)
                      (close-staging-ensemble-wire-transport! tr))))))))
        ;; Verify non-default KONTINUUM_STAGING_ASCEND_PLANE=ub-moe fails closed in live env probe,
        ;; and KONTINUUM_STAGING_TRANSPORT_PATH alone activates file-shm transport cleanly.
        (let* ((shm-path (string-append "/tmp/kont-hw-probe-shm-" (number->string (getpid)) ".ring"))
               (env-ub   (make-hermetic-host-env-capability
                           'probe-env-ascend-ub
                           '(("KONTINUUM_STAGING_PROFILE"      . "ascend-hixl")
                             ("KONTINUUM_STAGING_ASCEND_NPU"   . "1")
                             ("KONTINUUM_STAGING_ASCEND_PLANE" . "ub-moe"))))
               (env-path (make-hermetic-host-env-capability
                           'probe-env-file-shm
                           `(("KONTINUUM_STAGING_TRANSPORT_PATH" . ,shm-path)))))
          (with-host-os-telemetry-capability os-lin
            (lambda ()
              (with-host-env-capability env-ub
                (lambda ()
                  (let ((cap-ub (probe-local-staging-hardware)))
                    (check (staging-hardware-capability-selected-backend cap-ub) => 'local-shm)
                    (check (staging-hardware-capability-degraded? cap-ub) => #t)
                    (check (staging-hardware-capability-degrade-reason cap-ub) => 'ascend-ub-plane-rejected))))
              (with-host-env-capability env-path
                (lambda ()
                  (let-values (((tr cap) (open-staging-transport-from-probe "did:key:shm-node")))
                    (unwind-protect
                      (begin
                        (check (staging-ensemble-wire-transport? tr) => #t)
                        (check (staging-hardware-capability-profile-name cap) => 'file-shm)
                        (check (staging-hardware-capability-provider-kind cap) => +interconnect-prov-file-shm+))
                      (begin
                        (when (staging-ensemble-wire-transport? tr)
                          (close-staging-ensemble-wire-transport! tr))
                        (when (file-exists? shm-path)
                          (delete-file shm-path))))))))))))

    (test-case "4. Live dual-node mTLS zero-config ensemble-bootstrap-staging-peer!"
      (let* ((root-ks  (make-memory-keystore %probe-pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
        (CapabilityContext-add-root! root-cap root-did)
        (let-values (((ks-a cap-a did-a ehost-a) (%make-mtls-host root-cap root-did expire))
                     ((ks-b cap-b did-b ehost-b) (%make-mtls-host root-cap root-did expire)))
          (let* ((addr-a (ensemble-host-listen! ehost-a (host-transport-string->address "inet4:127.0.0.1:0")))
                 (_c1    (ensemble-host-connect! ehost-b did-a (list addr-a)))
                 (tr-a   (create-staging-ensemble-wire-transport
                           did-a +interconnect-prov-still-loopback+ #f +interconnect-max-uc-qps+
                           #f StagingAppleTb5Policy.))
                 (coord-a (create-pd-staging-handoff-coordinator tr-a))
                 (cp-a    (create-staging-control-plane-for-transport tr-a))
                 (fs-a    (create-staging-federation-session did-a coord-a cp-a 1))
                 (ca-a    (spawn-staging-control-actor! ehost-a fs-a))
                 (hw-b    (probe-staging-hardware-from-input
                            (make-staging-hardware-probe-input
                              'macos 'auto '("bridge0" "rdma_en0") 1 #f 0 'none #f #f 10))))
            (unwind-protect
              (let-values (((sent offer-b)
                            (ensemble-bootstrap-staging-peer!
                              ehost-b (list did-a) did-b hw-b
                              ucan-cap-slot: 9 session-epoch: 4)))
                (check sent => 1)
                (check (staging-handshake-offer-backend-kind offer-b) => 'apple-tb5)
                (check (staging-handshake-offer-iface-name offer-b) => "rdma_en0")
                (check (fx> (staging-handshake-offer-qpn offer-b) 0) => #t)
                (check (%wait-until (lambda () (federation-peer-authenticated? fs-a did-b))) => #t)
                (let ((sess (staging-handshake-peer-session cp-a did-b)))
                  (check (staging-peer-session? sess) => #t)
                  (check (staging-peer-session-hardware-route sess) => 'uc-direct)
                  (check (staging-peer-session-ucan-cap-slot sess) => 9)))
              (begin
                (stop-staging-control-actor! ca-a)
                (close-pd-staging-handoff-coordinator! coord-a)
                (ensemble-host-close! ehost-a)
                (ensemble-host-close! ehost-b)
                (host-ensemble-capability-context-close! cap-a)
                (host-ensemble-capability-context-close! cap-b)
                (host-ensemble-capability-context-close! root-cap)
                (host-ensemble-keystore-close! ks-a)
                (host-ensemble-keystore-close! ks-b)
                (host-ensemble-keystore-close! root-ks)
                (##gc)))))))))
