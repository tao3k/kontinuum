;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True 2-OS-Process Distributed TCP `fast-rpc` Single-Active-Big-MoE
;;; Worker & Zero-Leak Live Model Hot-Swap Mesh (`REQ-IDWR-24`, `< 260L`).
;;;   - Open-world `:clan/poo/object` prototypes (`SingleActiveBigMoeHost.`,
;;;     `RemoteMoeWorkerClient.` inheriting `EpistemicEngine.`) — ZERO hardcoded
;;;     model names; profiles supplied dynamically via open registry alist.
;;;   - Fixed 64-byte little-endian binary TCP wire frames (`magic = #x4B4D4F45`,
;;;     opcodes `17=STEP`, `18=SWAP`, `19=STATS`, `20=SHUTDOWN`).
;;;   - Strictly enforces unload-before-load (`active_big_models: 1 -> 0 -> 1`)
;;;     so Coordinator holds `0 MB` GPU weights and Worker never co-loads 2 big MoEs.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/engine-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/sparse-pager
        :tao3k/kontinuum/server/actor-protocol/idwr-markov-moe-mesh
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epoch-burst-decoder
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc
        "remote-moe-worker-client.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-transport-open-tcp-client host-transport-open-tcp-server)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-make host-thread-start!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address host-port-close! host-port-read-subu8vector! host-port-write-subu8vector!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-take! atomic-fxbox-take-flag!))

(export
  (import: "remote-moe-worker-client.ss")
  EpochBurstDecoder.
  make-epoch-burst-decoder
  SingleActiveBigMoeHost.
  make-single-active-big-moe-host
  moe-host-swap!
  moe-host-step!
  moe-host-route-and-step!
  moe-host-e2e-turn!
  moe-host-decode-burst!
  moe-host-stats
  moe-host-close!
  moe-fast-rpc-dispatch-frame!
  spawn-moe-fast-rpc-server!
  stop-moe-fast-rpc-server!
  remote-moe-worker-fault-count
  reset-remote-moe-worker-fault-count!)

;;; ----------------------------------------------------------------------------
;;; 1. Fixed 64-Byte Binary TCP `fast-rpc` Wire Codec (16 x uint32 little-endian)
;;; ----------------------------------------------------------------------------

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

(def (%now-us)
  (inexact->exact (round (* (host-clock-now-s) 1000000.0))))

(def (%mk-layer-eids n-layers seed mod-e)
  (let ((base '(1 5 11 19 27 39 53 71)))
    (let lp ((L 0) (acc '()))
      (if (= L n-layers)
        (reverse acc)
        (lp (+ L 1)
            (cons (map (lambda (e) (modulo (+ e seed (* L 3)) mod-e)) base) acc))))))

;;; ----------------------------------------------------------------------------
;;; 2. Worker-Side Single-Active-Big-MoE Host (Strict Unload-Before-Load)
;;; ----------------------------------------------------------------------------

(.def (SingleActiveBigMoeHost. self [EpistemicEngine.])
  engine-id:        'single-active-big-moe-host
  role:             'moe-worker-host
  profile-registry: '()   ;; (slot . (label gguf kidx nl slab win mod-e [ple-gguf ple-kidx]))
  openjev-slot:     0
  openjev-fn:       #f
  active-slot-box:  #f
  active-spec-box:  #f
  sched-box:        #f
  ple-pager-box:    #f
  full-rt-state:    #f
  swap-cnt-box:     #f
  step-cnt-box:     #f
  close!:           (lambda () (moe-host-close! self)))

(def (make-single-active-big-moe-host p-registry (p-openjev-slot 0) (p-openjev-fn #f))
  (.o (:: @ SingleActiveBigMoeHost.)
    profile-registry: p-registry
    openjev-slot:     p-openjev-slot
    openjev-fn:       p-openjev-fn
    active-slot-box:  (make-atomic-box 0)
    active-spec-box:  (make-atomic-box #f)
    sched-box:        (make-atomic-box #f)
    ple-pager-box:    (make-atomic-box #f)
    full-rt-state:    (make-full-rt-worker-state)
    swap-cnt-box:     (make-atomic-box 0)
    step-cnt-box:     (make-atomic-box 0)))

(def (moe-host-close-sliding-only! host)
  (let ((sc (atomic-box-take! (.@ host sched-box)))
        (pp (atomic-box-take! (.@ host ple-pager-box))))
    (when sc (sliding-moe-close! sc))
    (when pp (idwr-pager-close! pp)))
  (atomic-box-set! (.@ host active-slot-box) 0)
  (atomic-box-set! (.@ host active-spec-box) #f))

(def (moe-host-close! host)
  (moe-host-close-sliding-only! host)
  (let ((fr (.@ host full-rt-state)))
    (when fr (full-rt-worker-close! fr))))

(def (moe-host-swap! host target-slot (slab-override 0) (win-override 0))
  (if (= target-slot 0)
    (let* ((t0 (%now-us))
           (rss-before (quotient (c-kont-idwr-phys-footprint-kb) 1024))
           (_ (moe-host-close! host))
           (rss-after (quotient (c-kont-idwr-phys-footprint-kb) 1024))
           (dt-us (max 1 (- (%now-us) t0))))
      (atomic-box-update! (.@ host swap-cnt-box) (lambda (cur) (+ cur 1)))
      `((active-slot   . 0)
        (active-big    . 0)
        (prev-unloaded . 1)
        (swap-us       . ,dt-us)
        (rss-before-mb . ,rss-before)
        (rss-unload-mb . ,rss-after)
        (rss-after-mb  . ,rss-after)
        (swap-count    . ,(atomic-box-ref (.@ host swap-cnt-box)))))
    (let ((entry (assv target-slot (.@ host profile-registry))))
      (unless entry (error "Unknown big MoE profile slot" target-slot))
      (let* ((t0 (%now-us))
             (rss-before (quotient (c-kont-idwr-phys-footprint-kb) 1024))
             (_ (moe-host-close! host))
             (rss-unloaded (quotient (c-kont-idwr-phys-footprint-kb) 1024))
             (spec (cdr entry))
             (label (list-ref spec 0))
             (gguf  (list-ref spec 1))
             (kidx  (list-ref spec 2))
             (nl    (list-ref spec 3))
             (slab  (if (> slab-override 0) slab-override (list-ref spec 4)))
             (winl  (if (> win-override 0) win-override (list-ref spec 5)))
             (mode  (list-ref spec 6))
             (ple-g (if (> (length spec) 7) (list-ref spec 7) #f))
             (ple-k (if (> (length spec) 8) (list-ref spec 8) ""))
             (sc    (make-sliding-window-moe-scheduler label gguf kidx nl slab 8 8)))
        (sliding-moe-open! sc)
        (when ple-g
          (let-values (((pp _us _hit) (sparse-pager-open-cached ple-g ple-k hot-expert-cap-mb: 0 ple-cap-mb: 64)))
            (atomic-box-set! (.@ host ple-pager-box) pp)))
        (atomic-box-set! (.@ host sched-box) sc)
        (atomic-box-set! (.@ host active-slot-box) target-slot)
        (atomic-box-set! (.@ host active-spec-box) (list label nl slab winl mode (if ple-g 1 0)))
        (atomic-box-update! (.@ host swap-cnt-box) (lambda (cur) (+ cur 1)))
        (let ((rss-after (quotient (c-kont-idwr-phys-footprint-kb) 1024))
              (dt-us (max 1 (- (%now-us) t0))))
          `((active-slot   . ,target-slot)
            (active-big    . 1)
            (prev-unloaded . 1)
            (swap-us       . ,dt-us)
            (rss-before-mb . ,rss-before)
            (rss-unload-mb . ,rss-unloaded)
            (rss-after-mb  . ,rss-after)
            (swap-count    . ,(atomic-box-ref (.@ host swap-cnt-box)))))))))

(def (moe-host-step! host mode-i win-override seed)
  (let ((sc (atomic-box-ref (.@ host sched-box)))
        (spec (atomic-box-ref (.@ host active-spec-box)))
        (slot (atomic-box-ref (.@ host active-slot-box))))
    (unless (and sc spec (> slot 0))
      (error "moe-host-step!: no active big MoE loaded"))
    (let* ((nl (list-ref spec 1))
           (winl (if (> win-override 0) win-override (list-ref spec 3)))
           (mod-e (list-ref spec 4))
           (mode-sym (if (= mode-i 1) 'full-1cb 'sliding))
           (eids (%mk-layer-eids nl seed mod-e))
           (r (sliding-moe-run! sc eids (if (eq? mode-sym 'full-1cb) nl winl) mode-sym)))
      (atomic-box-update! (.@ host step-cnt-box) (lambda (cur) (+ cur 1)))
      (cons (cons 'active-slot slot) r))))

(def (moe-host-route-and-step! host task-kind pressure-arg seed)
  ;; 29 Closed-Loop OpenJev-4B + Real Darwin Kernel Pressure Governor:
  ;;   - pressure-arg == 2 ('auto-kernel): reads live Darwin Mach/sysctl telemetry;
  ;;     uses `seed` as headroom threshold when > 0, else live adaptive OS floor.
  ;;   - pressure-arg == 1: forced high pressure; 0: low pressure.
  (let-values (((oj-slot oj-conf-m)
                (let ((fn (.@ host openjev-fn)))
                  (if fn (fn task-kind) (values (.@ host openjev-slot) 950)))))
    (let* ((headroom (adaptive-desktop-headroom-mib (if (= pressure-arg 2) seed 0)))
           (vm-probe (if (= pressure-arg 2) (darwin-vm-pressure-probe headroom) #f))
           (reg (.@ host profile-registry))
           (n-prof (length reg))
           (target-slot (if (assv task-kind reg)
                          task-kind
                          (car (list-ref reg (modulo (+ oj-slot task-kind) n-prof)))))
           (entry (assv target-slot reg))
           (spec (cdr entry))
           (full-slab (list-ref spec 4))
           (win-l (list-ref spec 5))
           (lean-slab (if (= target-slot 1) 288 256))
           (pressure-high
             (cond
              ((= pressure-arg 2)
               (let ((av (cdr (assq 'avail-ram-mb vm-probe)))
                     (th (cdr (assq 'throttle-high vm-probe))))
                 (if (or th (< av (+ full-slab headroom))) 1 0)))
              ((= pressure-arg 1) 1)
              (else 0)))
           (chosen-mode (if (= pressure-high 1) 0 1))
           (chosen-slab (if (= pressure-high 1) lean-slab full-slab))
           (cur-slot (atomic-box-ref (.@ host active-slot-box)))
           (cur-spec (atomic-box-ref (.@ host active-spec-box)))
           (cur-slab (if cur-spec (list-ref cur-spec 2) 0))
           (need-swap? (or (not (= cur-slot target-slot))
                           (not (= cur-slab chosen-slab))))
           (rss-now (quotient (c-kont-idwr-phys-footprint-kb) 1024))
           (sw (if need-swap?
                 (moe-host-swap! host target-slot chosen-slab win-l)
                 `((rss-before-mb . ,rss-now)
                   (rss-unload-mb . ,rss-now)
                   (rss-after-mb  . ,rss-now)
                   (swap-us       . 0))))
           (st (moe-host-step! host chosen-mode win-l (if (= pressure-arg 2) 0 seed))))
      `((chosen-slot   . ,target-slot)
        (chosen-mode   . ,chosen-mode)
        (chosen-slab   . ,chosen-slab)
        (swapped       . ,(if need-swap? 1 0))
        (rss-before-mb . ,(cdr (assq 'rss-before-mb sw)))
        (rss-unload-mb . ,(cdr (assq 'rss-unload-mb sw)))
        (rss-after-mb  . ,(cdr (assq 'rss-mb st)))
        (wall-us       . ,(inexact->exact (round (* 1000.0 (cdr (assq 'wall-ms st))))))
        (gpu-us        . ,(inexact->exact (round (* 1000.0 (cdr (assq 'gpu-ms st))))))
        (tok-s-x100    . ,(inexact->exact (round (* 100.0 (cdr (assq 'moe-tok-s st))))))
        (nan-inf       . ,(cdr (assq 'nan-inf st)))
        (openjev-conf  . ,oj-conf-m)))))

(def (moe-host-e2e-turn! host token-id task-kind pressure-arg headroom-mb)
  ;; Complete 5-Stage End-to-End Turn:
  ;;   1. OpenJev-4B inline GPU routing -> 2. Real Darwin kernel pressure governor ->
  ;;   3. Instant mmap/munmap hot-swap (if needed) -> 4. F_NOCACHE 256B Cold PLE row lookup
  ;;   (when profile has cold PLE shard) -> 5. Full-Depth 30L/40L zero-copy Metal 3 AMX!
  (let* ((t0 (%now-us))
         (hr (adaptive-desktop-headroom-mib headroom-mb))
         (vm (darwin-vm-pressure-probe hr))
         (tot-ram (cdr (assq 'total-ram-mb vm)))
         (av-ram  (cdr (assq 'avail-ram-mb vm)))
         (kpl     (cdr (assq 'kernel-pressure vm))))
    (let-values (((oj-slot _oj-conf)
                  (let ((fn (.@ host openjev-fn)))
                    (if fn (fn task-kind) (values (.@ host openjev-slot) 950)))))
      (let* ((reg (.@ host profile-registry))
             (target-slot (if (assv task-kind reg)
                            task-kind
                            (car (list-ref reg (modulo (+ oj-slot task-kind) (length reg))))))
             (spec (cdr (assv target-slot reg)))
             (nl (list-ref spec 3))
             (full-slab (list-ref spec 4))
             (win-l (list-ref spec 5))
             (lean-slab (if (= target-slot 1) 288 256))
             (pressure-high
               (cond
                ((= pressure-arg 2)
                 (if (or (cdr (assq 'throttle-high vm)) (< av-ram (+ full-slab hr))) 1 0))
                ((= pressure-arg 1) 1)
                (else 0)))
             (chosen-mode (if (= pressure-high 1) 0 1))
             (chosen-slab (if (= pressure-high 1) lean-slab full-slab))
             (cur-slot (atomic-box-ref (.@ host active-slot-box)))
             (cur-spec (atomic-box-ref (.@ host active-spec-box)))
             (cur-slab (if cur-spec (list-ref cur-spec 2) 0))
             (need-swap? (or (not (= cur-slot target-slot)) (not (= cur-slab chosen-slab))))
             (rss-now (quotient (c-kont-idwr-phys-footprint-kb) 1024))
             (sw (if need-swap?
                   (moe-host-swap! host target-slot chosen-slab win-l)
                   `((rss-before-mb . ,rss-now) (rss-unload-mb . ,rss-now))))
             (reclaimed (max 0 (- (cdr (assq 'rss-before-mb sw)) (cdr (assq 'rss-unload-mb sw)))))
             (pp (atomic-box-ref (.@ host ple-pager-box)))
             (ple-req (if pp 1 0))
             (ple-res (if pp (sparse-pager-lookup-ple-row! pp token-id row-bytes: 256) #f))
             (ple-ok (if (and ple-res (> (cdr (assq 'checksum ple-res)) 0)) 1 0))
             (ple-us (if ple-res (inexact->exact (round (cdr (assq 'us ple-res)))) 0))
             (st (moe-host-step! host chosen-mode win-l 0))
             (total-us (max 1 (- (%now-us) t0)))
             (nan-i (cdr (assq 'nan-inf st)))
             (gov-ok (if (idwr-kernel-pressure-governor-admitted?
                           tot-ram av-ram kpl hr pressure-high chosen-mode chosen-slab 1 nan-i) 1 0)))
        `((chosen-slot   . ,target-slot)
          (chosen-mode   . ,chosen-mode)
          (chosen-slab   . ,chosen-slab)
          (swapped       . ,(if need-swap? 1 0))
          (reclaimed-mb  . ,reclaimed)
          (ple-req       . ,ple-req)
          (ple-ok        . ,ple-ok)
          (ple-us        . ,ple-us)
          (total-layers  . ,nl)
          (moe-wall-us   . ,(inexact->exact (round (* 1000.0 (cdr (assq 'wall-ms st))))))
          (total-turn-us . ,total-us)
          (rss-mb        . ,(cdr (assq 'rss-mb st)))
          (nan-inf       . ,nan-i)
          (gov-ok        . ,gov-ok))))))

(def *default-epoch-burst-decoder* (make-epoch-burst-decoder 4 64))

(def (moe-host-decode-burst! host seed-token task-kind epoch-tokens pressure-arg headroom-mb)
  (epoch-burst-decode-run!
    *default-epoch-burst-decoder* host
    moe-host-swap! moe-host-step! darwin-vm-pressure-probe
    seed-token task-kind epoch-tokens pressure-arg headroom-mb))

(def (moe-host-stats host)
  (let ((slot (atomic-box-ref (.@ host active-slot-box))))
    `((active-slot  . ,slot)
      (active-big   . ,(if (> slot 0) 1 0))
      (rss-mb       . ,(quotient (c-kont-idwr-phys-footprint-kb) 1024))
      (openjev-slot . ,(.@ host openjev-slot))
      (swap-count   . ,(atomic-box-ref (.@ host swap-cnt-box)))
      (step-count   . ,(atomic-box-ref (.@ host step-cnt-box))))))

;;; ----------------------------------------------------------------------------
;;; 3. Binary TCP `fast-rpc` Server & Zero-GPU-Weight Coordinator Client
;;; ----------------------------------------------------------------------------

(def *remote-moe-worker-fault-count* (make-atomic-fxbox 0))
(def (remote-moe-worker-fault-count) => :fixnum (atomic-fxbox-ref *remote-moe-worker-fault-count* (memory-order acquire)))
(def (reset-remote-moe-worker-fault-count!) => :void (atomic-fxbox-set! *remote-moe-worker-fault-count* 0 (memory-order release)) (void))
(def (%remote-moe-worker-record-fault! _e) (atomic-fxbox-fetch-add! *remote-moe-worker-fault-count* 1 (memory-order relaxed)) (void))
(def (%remote-moe-worker-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *remote-moe-worker-fault-count* 1 (memory-order relaxed)) #f)

(def (moe-fast-rpc-dispatch-frame! host conn req op seq run-box) => :boolean
  (let ((shutdown? #f))
    (cond
     ((= op +op-idwr-full-prefill+)
      (full-rt-worker-handle-prefill! host (.@ host full-rt-state) conn req seq
        (lambda () (moe-host-close-sliding-only! host))))
     ((= op +op-idwr-full-step+)
      (full-rt-worker-handle-step! host (.@ host full-rt-state) conn req seq))
     ((= op +op-idwr-full-stream+)
      (full-rt-worker-handle-stream! host (.@ host full-rt-state) conn req seq
        (lambda () (moe-host-close-sliding-only! host))))
     ((= op +op-idwr-full-warm+)
      (full-rt-worker-handle-warm! host (.@ host full-rt-state) conn req seq
        (lambda () (moe-host-close-sliding-only! host))))
     (else
      (let ((rep
              (cond
            ((= op +op-idwr-moe-swap+)
             (let ((r (moe-host-swap! host (%get-u32-le req 4)
                                      (%get-u32-le req 5)
                                      (%get-u32-le req 6))))
               (%encode-frame op seq 1
                 (list (cdr (assq 'active-slot r))
                       (cdr (assq 'active-big r))
                       (cdr (assq 'prev-unloaded r))
                       (cdr (assq 'swap-us r))
                       (cdr (assq 'rss-before-mb r))
                       (cdr (assq 'rss-unload-mb r))
                       (cdr (assq 'rss-after-mb r))
                       (cdr (assq 'swap-count r))))))
            ((= op +op-idwr-moe-step+)
             (let ((r (moe-host-step! host (%get-u32-le req 4)
                                      (%get-u32-le req 5)
                                      (%get-u32-le req 6))))
               (%encode-frame op seq 1
                 (list (cdr (assq 'active-slot r))
                       (cdr (assq 'total-layers r))
                       (cdr (assq 'cmd-buffers r))
                       (inexact->exact (round (* 1000.0 (cdr (assq 'wall-ms r)))))
                       (inexact->exact (round (* 1000.0 (cdr (assq 'gpu-ms r)))))
                       (inexact->exact (round (* 100.0 (cdr (assq 'moe-tok-s r)))))
                       (cdr (assq 'nan-inf r))
                       (cdr (assq 'rss-mb r))
                       (if (cdr (assq 'req23-ok r)) 1 0)))))
            ((= op +op-idwr-moe-stats+)
             (let ((s (moe-host-stats host)))
               (%encode-frame op seq 1
                 (list (cdr (assq 'active-slot s))
                       (cdr (assq 'active-big s))
                       (cdr (assq 'rss-mb s))
                       (cdr (assq 'openjev-slot s))
                       (cdr (assq 'swap-count s))
                       (cdr (assq 'step-count s))))))
            ((= op +op-idwr-moe-route-step+)
             (let ((r (moe-host-route-and-step! host
                        (%get-u32-le req 4)
                        (%get-u32-le req 5)
                        (%get-u32-le req 6))))
               (%encode-frame op seq 1
                 (list (cdr (assq 'chosen-slot r))
                       (cdr (assq 'chosen-mode r))
                       (cdr (assq 'chosen-slab r))
                       (cdr (assq 'swapped r))
                       (cdr (assq 'rss-before-mb r))
                       (cdr (assq 'rss-unload-mb r))
                       (cdr (assq 'rss-after-mb r))
                       (cdr (assq 'wall-us r))
                       (cdr (assq 'gpu-us r))
                       (cdr (assq 'tok-s-x100 r))
                       (cdr (assq 'nan-inf r))
                       (cdr (assq 'openjev-conf r))))))
            ((= op +op-idwr-moe-vm-telemetry+)
             (let* ((hr (adaptive-desktop-headroom-mib (%get-u32-le req 4)))
                    (vm (darwin-vm-pressure-probe hr)))
               (%encode-frame op seq 1
                 (list (cdr (assq 'total-ram-mb vm))
                       (cdr (assq 'avail-ram-mb vm))
                       (cdr (assq 'kernel-pressure vm))
                       (cdr (assq 'proc-rss-mb vm))
                       (if (cdr (assq 'throttle-high vm)) 1 0)))))
            ((= op +op-idwr-moe-e2e-turn+)
             (let ((r (moe-host-e2e-turn! host
                        (%get-u32-le req 4)
                        (%get-u32-le req 5)
                        (%get-u32-le req 6)
                        (%get-u32-le req 7))))
               (%encode-frame op seq 1
                 (list (cdr (assq 'chosen-slot r))
                       (cdr (assq 'chosen-mode r))
                       (cdr (assq 'chosen-slab r))
                       (cdr (assq 'swapped r))
                       (cdr (assq 'reclaimed-mb r))
                       (cdr (assq 'ple-us r))
                       (+ (cdr (assq 'ple-ok r))
                          (* 2 (cdr (assq 'ple-req r))))
                       (cdr (assq 'total-layers r))
                       (cdr (assq 'moe-wall-us r))
                       (cdr (assq 'total-turn-us r))
                       (cdr (assq 'rss-mb r))
                       (+ (cdr (assq 'nan-inf r))
                          (* 65536 (cdr (assq 'gov-ok r))))))))
            ((= op +op-idwr-moe-decode-burst+)
             (let ((r (moe-host-decode-burst! host
                        (%get-u32-le req 4)
                        (%get-u32-le req 5)
                        (%get-u32-le req 6)
                        (%get-u32-le req 7)
                        (%get-u32-le req 8))))
               (%encode-frame op seq 1
                 (list (cdr (assq 'chosen-slot r))
                       (cdr (assq 'chosen-mode r))
                       (cdr (assq 'chosen-slab r))
                       (+ (cdr (assq 'swapped r))
                          (* 2 (cdr (assq 'early-stopped r)))
                          (* 4 (cdr (assq 'ple-req r)))
                          (* 8 (cdr (assq 'ple-ok r)))
                          (* 16 (cdr (assq 'openjev-calls r))))
                       (cdr (assq 'reclaimed-mb r))
                       (+ (cdr (assq 'tokens-generated r))
                          (* 256 (cdr (assq 'ple-lookups r)))
                          (* 65536 (cdr (assq 'gov-checks r))))
                       (cdr (assq 'openjev-us r))
                       (cdr (assq 'ple-total-us r))
                       (cdr (assq 'moe-total-us r))
                       (cdr (assq 'burst-total-us r))
                       (cdr (assq 'peak-rss-mb r))
                       (+ (cdr (assq 'nan-inf r))
                          (* 65536 (modulo (cdr (assq 'last-token-id r)) 65536)))))))
            ((= op +op-idwr-moe-shutdown+)
             (set! shutdown? #t)
             (atomic-fxbox-take-flag! run-box)
             (%encode-frame op seq 1 '(1)))
            (else
             (%encode-frame op seq 2 '(0))))))
        (host-port-write-subu8vector! rep 0 +moe-rpc-frame-bytes+ conn)
        (force-output conn))))
    shutdown?))

(def (spawn-moe-fast-rpc-server! (port-num : :fixnum) host on-shutdown-fn)
  (let* ((srv (host-transport-open-tcp-server (list port-number: port-num
                                     local-address: (host-default-loopback-address)
                                     reuse-address: #t
                                     coalesce: #f)))
         (run-box (make-atomic-fxbox 1))
         (th (host-thread-make
               (lambda ()
                 (let loop ()
                   (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1)
                     (let ((conn (with-catch %remote-moe-worker-record-fault-false! (lambda () (read srv)))))
                       (when (and conn (port? conn))
                         (let ((shutdown? #f))
                           (try
                             (let ((req (%read-exact-frame conn)))
                               (when req
                                 (set! shutdown?
                                   (moe-fast-rpc-dispatch-frame!
                                     host conn req (%get-u32-le req 1) (%get-u32-le req 2) run-box))))
                             (finally (with-catch %remote-moe-worker-record-fault! (lambda () (host-port-close! conn)))))
                           (when shutdown? (on-shutdown-fn)))
                         (when (fx= (atomic-fxbox-ref run-box (memory-order acquire)) 1) (loop)))))))
               (list 'kont-moe-fast-rpc-srv port-num))))
    (host-thread-start! th)
    (vector srv run-box th port-num)))

(def (stop-moe-fast-rpc-server! handle)
  (atomic-fxbox-set! (vector-ref handle 1) 0 (memory-order release))
  (with-catch %remote-moe-worker-record-fault! (lambda () (host-port-close! (vector-ref handle 0)))))
