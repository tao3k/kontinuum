;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Coordinator-Side TCP `fast-rpc` Client & Darwin VM Pressure Probe
;;; (`server/http-plane/features/cluster-gateway/remote-moe-worker-client.ss`).
;;;
;;; Strictly 0-MB-GPU Coordinator-Safe:
;;;   - ZERO `full-rt-rpc`, ZERO GPU/Metal, ZERO `models/`, ZERO `runtime/decode/` imports!
;;;   - Enables the Coordinator OS process to boot without loading the Worker's
;;;     1,100+ module GPU model/decode stack.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ force-object)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epoch-burst-decoder
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-transport-open-tcp-client)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-port-close!
                 host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  +moe-rpc-magic+
  +moe-rpc-frame-bytes+
  +op-idwr-moe-step+
  +op-idwr-moe-swap+
  +op-idwr-moe-stats+
  +op-idwr-moe-shutdown+
  +op-idwr-moe-route-step+
  +op-idwr-moe-vm-telemetry+
  +op-idwr-moe-e2e-turn+
  +op-idwr-moe-decode-burst+
  idwr-remote-moe-hotswap-admitted?
  idwr-vm-reclaim-adaptive-route-admitted?
  idwr-kernel-pressure-governor-admitted?
  idwr-unified-e2e-pipeline-admitted?
  idwr-epoch-burst-decode-admitted?
  adaptive-desktop-headroom-mib
  darwin-vm-pressure-probe
  KernelPressureGovernor.
  make-kernel-pressure-governor
  RemoteMoeWorkerClient.
  make-remote-moe-worker-client
  remote-moe-worker-client-fault-count
  reset-remote-moe-worker-client-fault-count!
  remote-moe-swap!
  remote-moe-step!
  remote-moe-route-step!
  remote-moe-e2e-turn!
  remote-moe-decode-burst!
  remote-moe-vm-telemetry
  remote-moe-stats
  remote-moe-shutdown!
  (import: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client))

(def +moe-rpc-magic+           #x4B4D4F45)
(def +moe-rpc-frame-bytes+     64)
(def +op-idwr-moe-step+        17)
(def +op-idwr-moe-swap+        18)
(def +op-idwr-moe-stats+       19)
(def +op-idwr-moe-shutdown+    20)
(def +op-idwr-moe-route-step+  21)
(def +op-idwr-moe-vm-telemetry+ 22)
(def +op-idwr-moe-e2e-turn+    23)
(def +op-idwr-moe-decode-burst+ 24)

(def *remote-moe-worker-client-faults* (make-atomic-fxbox 0))
(def (remote-moe-worker-client-fault-count) => :fixnum
  (atomic-fxbox-ref *remote-moe-worker-client-faults* (memory-order acquire)))
(def (reset-remote-moe-worker-client-fault-count!) => :void
  (atomic-fxbox-set! *remote-moe-worker-client-faults* 0 (memory-order release))
  (void))
(def (%record-client-fault! _e)
  (atomic-fxbox-fetch-add! *remote-moe-worker-client-faults* 1 (memory-order relaxed))
  (void))

(def (idwr-remote-moe-hotswap-admitted? coord-gpu-mb worker-active-big prev-unloaded
                                        opcode seq-match status-ok
                                        worker-rss-mb budget-mb nan-inf)
  (= 1 (c-kont-idwr-remote-hotswap-admitted
         coord-gpu-mb worker-active-big prev-unloaded
         opcode seq-match status-ok worker-rss-mb budget-mb nan-inf)))

(def (idwr-vm-reclaim-adaptive-route-admitted? mmap-anon rss-before rss-after min-reclaim
                                               pressure-high chosen-mode chosen-slab
                                               worker-active coord-gpu nan-inf)
  (= 1 (c-kont-idwr-vm-reclaim-route-admitted
         mmap-anon rss-before rss-after min-reclaim
         pressure-high chosen-mode chosen-slab worker-active coord-gpu nan-inf)))

(def (idwr-kernel-pressure-governor-admitted? total-ram avail-ram klevel min-headroom
                                              throttle-high mode slab active-big nan-inf)
  (= 1 (c-kont-idwr-kernel-gov-admitted
         total-ram avail-ram klevel min-headroom
         throttle-high mode slab active-big nan-inf)))

(def (idwr-unified-e2e-pipeline-admitted? active-big coord-gpu openjev-ok
                                          ple-req ple-ok ple-bytes
                                          moe-layers moe-nan gov-ok rss-mb budget-mb)
  (= 1 (c-kont-idwr-unified-e2e-admitted
         active-big coord-gpu openjev-ok ple-req ple-ok ple-bytes
         moe-layers moe-nan gov-ok rss-mb budget-mb)))

;; Adaptive OS desktop headroom (MiB): resolves dynamically from live OS hardware
;; telemetry (`18.75%` of host RAM refined by `gpu-working-set-cap-mib`, capped at `50%`).
;; Explicit positive override is honored; `0` / omitted probes live host (ZERO hardcoded RAM!).
(def (adaptive-desktop-headroom-mib (explicit-mib 0))
  (if (and (number? explicit-mib) (> explicit-mib 0))
    (inexact->exact explicit-mib)
    (let* ((tel  (host-os-detailed-memory-telemetry))
           (ram  (max 2048 (host-memory-telemetry-total-ram-mib tel)))
           (gcap (host-memory-telemetry-gpu-working-set-cap-mib tel))
           (prop (max 1 (quotient (* ram 1875) 10000)))
           (half (quotient ram 2)))
      (if (and (> gcap 0) (< gcap ram))
        (min half (max prop (- ram gcap)))
        (min half prop)))))

(def (darwin-vm-pressure-probe (min-desktop-headroom-mb 0))
  (let ((hr (adaptive-desktop-headroom-mib min-desktop-headroom-mb))
        (u5 (make-u32vector 5 0)))
    (unless (= 1 (c-kont-idwr-darwin-vm-pressure-probe hr u5))
      (error "kont_idwr_darwin_vm_pressure_probe failed"))
    `((total-ram-mb    . ,(u32vector-ref u5 0))
      (avail-ram-mb    . ,(u32vector-ref u5 1))
      (kernel-pressure . ,(u32vector-ref u5 2))
      (proc-rss-mb     . ,(u32vector-ref u5 3))
      (throttle-high   . ,(= 1 (u32vector-ref u5 4))))))

(.def (KernelPressureGovernor. self [EpistemicEngine.])
  engine-id:              'darwin-kernel-pressure-governor
  role:                   'pressure-governor
  min-desktop-headroom-mb: 0
  probe!:                 (lambda () (darwin-vm-pressure-probe (.@ self min-desktop-headroom-mb))))

(def (make-kernel-pressure-governor (p-headroom-mb 0))
  (.o (:: @ KernelPressureGovernor.)
    min-desktop-headroom-mb: p-headroom-mb))

(def (%put-u32-le! buf idx val)
  (u8-put-u32-le! buf (* idx 4) (inexact->exact (max 0 val))))

(def (%get-u32-le buf idx)
  (u8-ref-u32-le buf (* idx 4)))

(def (%encode-frame op seq status words)
  (let ((buf (make-u8vector +moe-rpc-frame-bytes+ 0)))
    (%put-u32-le! buf 0 +moe-rpc-magic+)
    (%put-u32-le! buf 1 op)
    (%put-u32-le! buf 2 seq)
    (%put-u32-le! buf 3 status)
    (let lp ((xs words) (i 4))
      (when (and (pair? xs) (< i 16))
        (%put-u32-le! buf i (car xs))
        (lp (cdr xs) (+ i 1))))
    buf))

(def (%read-exact-frame port)
  (let ((buf (make-u8vector +moe-rpc-frame-bytes+ 0)))
    (let lp ((got 0))
      (if (= got +moe-rpc-frame-bytes+)
        (if (= (%get-u32-le buf 0) +moe-rpc-magic+) buf #f)
        (let ((n (host-port-read-subu8vector! buf got +moe-rpc-frame-bytes+ port)))
          (if (or (not (number? n)) (<= n 0)) #f (lp (+ got n))))))))

(.def (RemoteMoeWorkerClient. self [EpistemicEngine.])
  engine-id: 'remote-moe-worker-client
  role:      'remote-moe-coordinator
  host-addr: (host-default-loopback-address)
  tcp-port:  19427
  seq-box:   #f)

(def (make-remote-moe-worker-client (p-port 19427) (p-host (host-default-loopback-address)))
  (force-object
    (.o (:: @ RemoteMoeWorkerClient.)
      host-addr: p-host
      tcp-port:  p-port
      seq-box:   (make-atomic-fxbox 100))))

(def (%rpc-call client op words)
  (let* ((seq (fx+ (atomic-fxbox-fetch-add! (.@ client seq-box) 1 (memory-order relaxed)) 1))
         (req (%encode-frame op seq 0 words))
         (conn (host-transport-open-tcp-client (list server-address: (.@ client host-addr)
                                                     port-number: (.@ client tcp-port)
                                                     coalesce: #f))))
    (try
      (host-port-write-subu8vector! req 0 +moe-rpc-frame-bytes+ conn)
      (force-output conn)
      (let ((rep (%read-exact-frame conn)))
        (unless rep (error "remote-moe-rpc: truncated reply" op seq))
        (let ((r-op (%get-u32-le rep 1))
              (r-seq (%get-u32-le rep 2))
              (r-st (%get-u32-le rep 3)))
          (unless (and (= r-op op) (= r-seq seq) (= r-st 1))
            (error "remote-moe-rpc: fail-closed header mismatch" r-op op r-seq seq r-st))
          rep))
      (finally (with-catch %record-client-fault! (lambda () (host-port-close! conn)))))))

(def (remote-moe-swap! client target-slot (slab-override 0) (win-override 0))
  (let ((rep (%rpc-call client +op-idwr-moe-swap+ (list target-slot slab-override win-override))))
    `((active-slot   . ,(%get-u32-le rep 4))
      (active-big    . ,(%get-u32-le rep 5))
      (prev-unloaded . ,(%get-u32-le rep 6))
      (swap-ms       . ,(/ (%get-u32-le rep 7) 1000.0))
      (rss-before-mb . ,(%get-u32-le rep 8))
      (rss-unload-mb . ,(%get-u32-le rep 9))
      (rss-after-mb  . ,(%get-u32-le rep 10))
      (swap-count    . ,(%get-u32-le rep 11))
      (req24-ok      . ,(idwr-remote-moe-hotswap-admitted?
                          0 (%get-u32-le rep 5) (%get-u32-le rep 6)
                          +op-idwr-moe-swap+ 1 1 (%get-u32-le rep 10) (adaptive-desktop-headroom-mib) 0)))))

(def (remote-moe-step! client (mode 'full-1cb) (win-override 0) (seed 0))
  (let* ((mi (if (eq? mode 'full-1cb) 1 0))
         (rep (%rpc-call client +op-idwr-moe-step+ (list mi win-override seed))))
    `((active-slot  . ,(%get-u32-le rep 4))
      (total-layers . ,(%get-u32-le rep 5))
      (cmd-buffers  . ,(%get-u32-le rep 6))
      (wall-ms      . ,(/ (%get-u32-le rep 7) 1000.0))
      (gpu-ms       . ,(/ (%get-u32-le rep 8) 1000.0))
      (moe-tok-s    . ,(/ (%get-u32-le rep 9) 100.0))
      (nan-inf      . ,(%get-u32-le rep 10))
      (rss-mb       . ,(%get-u32-le rep 11))
      (req23-ok     . ,(= 1 (%get-u32-le rep 12)))
      (req24-ok     . ,(idwr-remote-moe-hotswap-admitted?
                         0 1 1 +op-idwr-moe-step+ 1 1
                         (%get-u32-le rep 11) (adaptive-desktop-headroom-mib) (%get-u32-le rep 10))))))

(def (remote-moe-route-step! client task-kind (pressure-mode #f) (seed 0) (min-reclaim-mb 0))
  (let* ((ph (cond ((eq? pressure-mode 'auto-kernel) 2) (pressure-mode 1) (else 0)))
         (rep (%rpc-call client +op-idwr-moe-route-step+ (list task-kind ph seed)))
         (c-slot (%get-u32-le rep 4)) (c-mode (%get-u32-le rep 5)) (c-slab (%get-u32-le rep 6))
         (swapped (%get-u32-le rep 7)) (rss-b (%get-u32-le rep 8)) (rss-u (%get-u32-le rep 9))
         (rss-a (%get-u32-le rep 10)) (nan-i (%get-u32-le rep 14)) (eff-ph (if (= c-mode 0) 1 0)))
    `((chosen-slot   . ,c-slot) (chosen-mode . ,c-mode) (chosen-slab . ,c-slab)
      (swapped       . ,(= swapped 1)) (rss-before-mb . ,rss-b) (rss-unload-mb . ,rss-u)
      (rss-reclaimed . ,(max 0 (- rss-b rss-u))) (rss-after-mb . ,rss-a)
      (wall-ms       . ,(/ (%get-u32-le rep 11) 1000.0))
      (gpu-ms        . ,(/ (%get-u32-le rep 12) 1000.0))
      (moe-tok-s     . ,(/ (%get-u32-le rep 13) 100.0))
      (nan-inf       . ,nan-i) (openjev-conf . ,(/ (%get-u32-le rep 15) 1000.0))
      (req25-ok      . ,(idwr-vm-reclaim-adaptive-route-admitted?
                          1 rss-b rss-u min-reclaim-mb eff-ph c-mode c-slab 1 0 nan-i)))))

(def (remote-moe-e2e-turn! client token-id task-kind (pressure-mode 'auto-kernel) (headroom-mb 0))
  (let* ((hr (adaptive-desktop-headroom-mib headroom-mb))
         (pa (cond ((eq? pressure-mode 'auto-kernel-pinned) 258) ((eq? pressure-mode 'auto-kernel) 2)
                   (pressure-mode 1) (else 0)))
         (rep (%rpc-call client +op-idwr-moe-e2e-turn+ (list token-id task-kind pa hr)))
         (ple-bits (%get-u32-le rep 10)) (ple-ok (bitwise-and ple-bits 1))
         (ple-req (arithmetic-shift ple-bits -1)) (layers (%get-u32-le rep 11))
         (rss-mb (%get-u32-le rep 14)) (nf-gov (%get-u32-le rep 15))
         (nan-i (bitwise-and nf-gov #xFFFF)) (gov-ok (arithmetic-shift nf-gov -16)))
    `((chosen-slot   . ,(%get-u32-le rep 4)) (chosen-mode . ,(%get-u32-le rep 5))
      (chosen-slab   . ,(%get-u32-le rep 6)) (swapped . ,(= 1 (%get-u32-le rep 7)))
      (reclaimed-mb  . ,(%get-u32-le rep 8)) (ple-us . ,(%get-u32-le rep 9))
      (ple-required  . ,(= 1 ple-req)) (ple-ok . ,(= 1 ple-ok)) (total-layers . ,layers)
      (moe-wall-ms   . ,(/ (%get-u32-le rep 12) 1000.0))
      (total-turn-ms . ,(/ (%get-u32-le rep 13) 1000.0))
      (rss-mb        . ,rss-mb) (nan-inf . ,nan-i) (gov-ok . ,(= 1 gov-ok))
      (req27-ok      . ,(idwr-unified-e2e-pipeline-admitted?
                          1 0 1 ple-req ple-ok (if (= 1 ple-req) 256 0)
                          layers nan-i gov-ok rss-mb hr)))))

(def (remote-moe-decode-burst! client seed-token task-kind epoch-tokens
                               (pressure-mode 'auto-kernel) (headroom-mb 0))
  (let* ((hr (adaptive-desktop-headroom-mib headroom-mb))
         (pa (cond ((eq? pressure-mode 'auto-kernel-pinned) 258) ((eq? pressure-mode 'auto-kernel) 2)
                   (pressure-mode 1) (else 0)))
         (rep (%rpc-call client +op-idwr-moe-decode-burst+
                (list seed-token task-kind epoch-tokens pa hr)))
         (flags (%get-u32-le rep 7))
         (swapped (= 1 (bitwise-and flags 1)))
         (early-stop (= 1 (bitwise-and (arithmetic-shift flags -1) 1)))
         (ple-req (bitwise-and (arithmetic-shift flags -2) 1))
         (ple-ok (bitwise-and (arithmetic-shift flags -3) 1))
         (oj-calls (arithmetic-shift flags -4))
         (cnts (%get-u32-le rep 9))
         (toks-gen (bitwise-and cnts #xFF))
         (ple-lk (bitwise-and (arithmetic-shift cnts -8) #xFF))
         (gov-chk (arithmetic-shift cnts -16))
         (oj-us (%get-u32-le rep 10)) (ple-us (%get-u32-le rep 11))
         (moe-us (%get-u32-le rep 12)) (burst-us (%get-u32-le rep 13))
         (peak-rss (%get-u32-le rep 14)) (pend (%get-u32-le rep 15))
         (nan-i (bitwise-and pend #xFFFF)) (last-tk (arithmetic-shift pend -16))
         (burst-ms (/ burst-us 1000.0))
         (ms-per-tok (if (> toks-gen 0) (/ burst-ms toks-gen) 0.0))
         (e2e-tok-s (if (> burst-ms 0.0) (/ (* toks-gen 1000.0) burst-ms) 0.0)))
    `((chosen-slot      . ,(%get-u32-le rep 4)) (chosen-mode . ,(%get-u32-le rep 5))
      (chosen-slab      . ,(%get-u32-le rep 6)) (swapped . ,swapped) (early-stopped . ,early-stop)
      (reclaimed-mb     . ,(%get-u32-le rep 8)) (epoch-tokens . ,epoch-tokens)
      (tokens-generated . ,toks-gen) (openjev-calls . ,oj-calls)
      (openjev-ms       . ,(/ oj-us 1000.0))
      (amortized-oj-ms  . ,(if (> toks-gen 0) (/ (/ oj-us 1000.0) toks-gen) 0.0))
      (ple-required     . ,(= 1 ple-req)) (ple-lookups . ,ple-lk) (ple-ok . ,(= 1 ple-ok))
      (ple-total-ms     . ,(/ ple-us 1000.0)) (moe-total-ms . ,(/ moe-us 1000.0))
      (burst-total-ms   . ,burst-ms) (e2e-ms-per-tok . ,ms-per-tok) (e2e-tok-s . ,e2e-tok-s)
      (peak-rss-mb      . ,peak-rss) (gov-checks . ,gov-chk) (nan-inf . ,nan-i)
      (last-token-id    . ,last-tk)
      (req28-ok         . ,(idwr-epoch-burst-decode-admitted?
                             epoch-tokens toks-gen oj-calls 1 0
                             ple-req ple-lk ple-ok gov-chk nan-i peak-rss hr)))))

(def (remote-moe-vm-telemetry client (min-headroom-mb 0))
  (let ((rep (%rpc-call client +op-idwr-moe-vm-telemetry+
               (list (adaptive-desktop-headroom-mib min-headroom-mb)))))
    `((total-ram-mb    . ,(%get-u32-le rep 4))
      (avail-ram-mb    . ,(%get-u32-le rep 5))
      (kernel-pressure . ,(%get-u32-le rep 6))
      (proc-rss-mb     . ,(%get-u32-le rep 7))
      (throttle-high   . ,(= 1 (%get-u32-le rep 8))))))

(def (remote-moe-stats client)
  (let ((rep (%rpc-call client +op-idwr-moe-stats+ '())))
    `((active-slot  . ,(%get-u32-le rep 4))
      (active-big   . ,(%get-u32-le rep 5))
      (rss-mb       . ,(%get-u32-le rep 6))
      (openjev-slot . ,(%get-u32-le rep 7))
      (swap-count   . ,(%get-u32-le rep 8))
      (step-count   . ,(%get-u32-le rep 9)))))

(def (remote-moe-shutdown! client)
  (let ((rep (%rpc-call client +op-idwr-moe-shutdown+ '())))
    (= 1 (%get-u32-le rep 4))))
