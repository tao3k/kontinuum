;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tri-Backend Hardware-Physics Adaptive Controller
;;; (`server/actor-protocol/features/staging-transport/tri-backend-controller.ss`,
;;;  `48.05` Apple TB5 `librdma`, `48.06` Linux RoCEv2/IB `libibverbs`,
;;;  `48.07` Huawei Ascend DaVinci P2P `UnifiedBus/HIXL/UDMA`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO OS mutexes, `final: #t` structs:
;;;   - Apple TB5 (`REQ-USRF-7`): single static 32 MiB MR (`mrCount == 1`),
;;;     raw `rdma_enX` admission (`bridge0` fail-closed -> IP bypass), and
;;;     hysteresis-guarded Hot-10 UC QP promotion/eviction (`activeUcQps <= 10`).
;;;   - Linux RoCEv2 / InfiniBand (`REQ-USRF-8`): lossy-tolerant UC ECN/RTT/PFC
;;;     congestion pricer with multi-path IP escape (`pfcDeadlocks == 0`),
;;;     chained WR doorbell batching (`1..32` WRs/doorbell, `qpMutexes == 0`),
;;;     and lossless IB `RDMA_WRITE_WITH_IMM` 32-bit slot codec.
;;;   - Huawei Ascend 910B/910C (`REQ-USRF-9`): Plane-F vs UB Plane-M isolation
;;;     (`ubPlaneContention == 0`), 1D-contiguous & 512B Fixpipe alignment guard
;;;     (`sub512Fixpipe == 0`), and `ACL 507015` fail-closed shadow die quarantine
;;;     coupled to Bucket-3 Ping-Pong `Sigma_c` peer hot-takeover.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 staging-bucket-frame-bytes
                 staging-select-bucket-class)
        "./objects.ss"
        "./shannon-channel-policy.ss"
        "./pd-staging-handoff.ss")

(export +tb5-qp-promote-hysteresis+ +roce-max-wr-batch+ +roce-low-rtt-us+
        +roce-high-rtt-us+ +roce-severe-rtt-us+ +roce-recovery-hysteresis+
        +ascend-align-bytes+ +ascend-acl-die-poison-code+
        (struct-out tri-backend-controller) (struct-out tri-backend-dispatch-result)
        create-tri-backend-controller tb5-admit-interface! tb5-session-reload!
        tb5-resolve-peer-qp! roce-record-telemetry! roce-last-rtt-us
        roce-post-doorbell-batch! roce-enqueue-wr-coalesced! roce-flush-pending-doorbell!
        roce-effective-batch-cap ib-encode-write-imm ib-decode-write-imm
        ascend-admit-dma-descriptor! ascend-die-quarantined? ascend-report-die-fault!
        tri-backend-resolve-batch-route! tri-backend-dispatch-pd-kv!
        tri-backend-dispatch-pd-kv-async! tri-backend-controller-snapshot)

(def +tb5-qp-promote-hysteresis+  2)
(def +roce-max-wr-batch+          32)
(def +roce-elevated-wr-batch+     8)
(def +roce-low-rtt-us+            20.0)
(def +roce-high-rtt-us+           40.0)
(def +roce-severe-rtt-us+         100.0)
(def +roce-recovery-hysteresis+   2)
(def +ascend-align-bytes+         512)
(def +ascend-acl-die-poison-code+ 507015)

(defstruct tri-backend-controller
  ((backend-kind                 : :symbol)          ; 'apple-tb5 | 'linux-rocev2 | 'ascend-hixl | 'local-shm
   (qp-limit                     : :fixnum)          ; strictly 1..10
   ;; 48.05 Apple TB5 state
   (tb5-mr-count-af              : AtomicFxBox)      ; strictly 1
   (tb5-bridge-zero-bound-af     : AtomicFxBox)      ; strictly 0
   (tb5-bridge-rejects-af        : AtomicFxBox)
   (tb5-reload-count-af          : AtomicFxBox)
   (tb5-qp-peers                 : :vector)          ; length qp-limit: peer-did string or #f
   (tb5-qp-heat                  : :u32vector)       ; length qp-limit: pinned access heat
   (tb5-cold-heat-ct             : ConcurrentTable)  ; overflow peer-did -> fixnum heat
   (tb5-active-qps-af            : AtomicFxBox)
   (tb5-promotions-af            : AtomicFxBox)
   (tb5-deflections-af           : AtomicFxBox)
   ;; 48.06 Linux RoCEv2 / InfiniBand state
   (roce-pfc-deadlocks-af        : AtomicFxBox)      ; strictly 0
   (roce-qp-mutexes-af           : AtomicFxBox)      ; strictly 0
   (roce-doorbells-af            : AtomicFxBox)
   (roce-wrs-posted-af           : AtomicFxBox)
   (roce-congestion-level-af     : AtomicFxBox)      ; 0=normal, 1=elevated, 2=congested/ip-escape
   (roce-clean-streak-af         : AtomicFxBox)
   (roce-ip-escapes-af           : AtomicFxBox)
   (roce-last-rtt-tenths-af      : AtomicFxBox)      ; round(rtt-us * 10), 0=unmeasured
   (roce-pending-wrs-af          : AtomicFxBox)      ; coalesced WRs awaiting batched MMIO doorbell
   (roce-coalesced-flushes-af    : AtomicFxBox)      ; multi-WR (>= 2) coalesced doorbell flushes
   ;; 48.07 Huawei Ascend DaVinci P2P state
   (ascend-ub-contention-af      : AtomicFxBox)      ; strictly 0
   (ascend-sub512-fixpipe-af     : AtomicFxBox)      ; strictly 0
   (ascend-strided2d-mte2-af     : AtomicFxBox)      ; strictly 0
   (ascend-hixl-rereg-af         : AtomicFxBox)      ; strictly 0
   (ascend-unquarantined-af      : AtomicFxBox)      ; strictly 0
   (ascend-quarantined-dies-af   : AtomicFxBox)
   (ascend-rejects-af            : AtomicFxBox)
   (ascend-quarantined-ct        : ConcurrentTable))
  id: tao3k/kontinuum#tri-backend-controller
  final: #t)

(defstruct tri-backend-dispatch-result
  ((status         : :symbol) ; 'ok | 'ok-ip-escape | 'fail-closed-hardware | 'fail-closed-law3 | 'fail-closed-oversize
   (hardware-route : :symbol) ; 'uc-direct | 'uc-promoted | 'ip-deflect | 'downgrade-ip-bypass | 'roce-batched | 'ip-escape-deflect | 'hixl-plane-f | reject-*
   (peer-slot      : :fixnum)
   (batch-cap      : :fixnum)
   (handoff-result : :t))     ; `pd-staging-handoff-result` or `#f`
  id: tao3k/kontinuum#tri-backend-dispatch-result
  final: #t)

(def (%string-has-prefix? (s : :string) (pfx : :string)) => :boolean
  (let ((slen (string-length s)) (plen (string-length pfx)))
    (and (fx>= slen plen)
         (let lp ((i 0))
           (or (fx>= i plen)
               (and (char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1))))))))

(def (create-tri-backend-controller
       (backend-kind : :symbol := 'apple-tb5)
       (qp-limit : :fixnum := +interconnect-max-uc-qps+)) => tri-backend-controller
  (let ((lim (fxmin +interconnect-max-uc-qps+ (fxmax 1 qp-limit))))
    (make-tri-backend-controller
      backend-kind lim
      ;; TB5
      (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-vector lim #f) (make-u32vector lim 0) (make-concurrent-table)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      ;; RoCEv2/IB
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      ;; Ascend DaVinci
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-concurrent-table))))

;; --- 48.05 Apple TB5 (`librdma` / TN3205) ---

;; Reject bridged Thunderbolt interfaces (`bridge0` -> `EINVAL` RTR trap) fail-closed.
(def (tb5-admit-interface! (ctrl : tri-backend-controller) (iface-name : :string)) => :symbol
  (using (c ctrl :- tri-backend-controller)
    (if (and (fx> (string-length iface-name) 7)
             (%string-has-prefix? iface-name "rdma_en"))
      'admit-raw-rdma
      (begin
        (atomic-fxbox-fetch-add! c.tb5-bridge-rejects-af 1 (memory-order acquire-release))
        'downgrade-ip-bypass))))

;; Reload model/session while strictly reusing the single static 32 MiB MR (`mrCount == 1`).
(def (tb5-session-reload! (ctrl : tri-backend-controller)) => :fixnum
  (using (c ctrl :- tri-backend-controller)
    (atomic-fxbox-fetch-add! c.tb5-reload-count-af 1 (memory-order acquire-release))
    (atomic-fxbox-ref c.tb5-mr-count-af (memory-order acquire))))

;; Hot-10 UC QP table with hysteresis eviction: pins <= 10 hottest peers on UC QPs 0..9,
;; deflects cold peers to IP, and promotes newly hot cold peers cleanly without exceeding 10 QPs.
(def (tb5-resolve-peer-qp! (ctrl : tri-backend-controller) (peer-did : :string))
  (using (c ctrl :- tri-backend-controller)
    (let ((lim c.qp-limit)
          (peers c.tb5-qp-peers)
          (heat c.tb5-qp-heat))
      (let scan ((i 0) (free-i -1) (min-i 0) (min-h #x3FFFFFFF))
        (if (fx< i lim)
          (let ((p (vector-ref peers i)))
            (cond
              ((and (string? p) (string=? (:- p :string) peer-did))
               (u32vector-set! heat i (fx+ (u32vector-ref heat i) 1))
               (values 'uc-direct i))
              ((not p)
               (scan (fx+ i 1) (if (fx< free-i 0) i free-i) min-i min-h))
              (else
               (let ((h (u32vector-ref heat i)))
                 (if (fx< h min-h)
                   (scan (fx+ i 1) free-i i h)
                   (scan (fx+ i 1) free-i min-i min-h))))))
          (if (fx>= free-i 0)
            (begin
              (vector-set! peers free-i peer-did)
              (u32vector-set! heat free-i 1)
              (atomic-fxbox-fetch-add! c.tb5-active-qps-af 1 (memory-order acquire-release))
              (values 'uc-direct free-i))
            (let* ((old-c (concurrent-table-ref c.tb5-cold-heat-ct peer-did 0))
                   (new-c (fx+ (if (fixnum? old-c) (:- old-c :fixnum) 0) 1)))
              (if (fx>= new-c (fx+ min-h +tb5-qp-promote-hysteresis+))
                (let ((evicted (:- (vector-ref peers min-i) :string)))
                  (concurrent-table-set! c.tb5-cold-heat-ct evicted min-h)
                  (concurrent-table-delete! c.tb5-cold-heat-ct peer-did)
                  (vector-set! peers min-i peer-did)
                  (u32vector-set! heat min-i new-c)
                  (atomic-fxbox-fetch-add! c.tb5-promotions-af 1 (memory-order acquire-release))
                  (values 'uc-promoted min-i))
                (begin
                  (concurrent-table-set! c.tb5-cold-heat-ct peer-did new-c)
                  (atomic-fxbox-fetch-add! c.tb5-deflections-af 1 (memory-order acquire-release))
                  (values 'ip-deflect lim))))))))))

;; --- 48.06 Linux RoCEv2 / InfiniBand (`libibverbs`) ---

(def (%roce-level->action (lvl : :fixnum)) => :symbol
  (cond ((fx<= lvl 0) 'normal) ((fx= lvl 1) 'tighten-shannon) (else 'ip-escape-deflect)))

;; Latest measured RoCEv2 RTT in microseconds (falls back to 10.0 us before first sample).
(def (roce-last-rtt-us (ctrl : tri-backend-controller)) => :flonum
  (using (c ctrl :- tri-backend-controller)
    (let ((t (atomic-fxbox-ref c.roce-last-rtt-tenths-af (memory-order acquire))))
      (if (fx> t 0) (fl/ (exact->inexact t) 10.0) 10.0))))

;; Lossy-tolerant ECN/RTT/PFC congestion pricer with hysteresis recovery (`pfcDeadlocks == 0`).
;; Automatically flushes any buffered coalesced WRs on level-2 escalation so zero WRs strand.
(def (roce-record-telemetry!
       (ctrl : tri-backend-controller) (rtt-us : :flonum)
       (ecn-marked? : :boolean) (pfc-pause-us : :fixnum)) => :symbol
  (using (c ctrl :- tri-backend-controller)
    (when (fl> rtt-us 0.0)
      (atomic-fxbox-set! c.roce-last-rtt-tenths-af
        (fxmax 1 (inexact->exact (floor (fl+ (fl* rtt-us 10.0) 0.5)))) (memory-order release)))
    (let ((cur (atomic-fxbox-ref c.roce-congestion-level-af (memory-order acquire))))
      (cond
        ((or (fx> pfc-pause-us 0) (fl> rtt-us +roce-severe-rtt-us+))
         ;; Flush buffered WRs under pre-escalation batch cap BEFORE throttling cap to 1!
         (roce-flush-pending-doorbell! ctrl)
         (atomic-fxbox-set! c.roce-clean-streak-af 0 (memory-order release))
         (atomic-fxbox-set! c.roce-congestion-level-af 2 (memory-order release))
         (atomic-fxbox-fetch-add! c.roce-ip-escapes-af 1 (memory-order acquire-release))
         'ip-escape-deflect)
        ((or ecn-marked? (fl> rtt-us +roce-high-rtt-us+))
         (atomic-fxbox-set! c.roce-clean-streak-af 0 (memory-order release))
         (let ((nxt (fxmin 2 (fx+ cur 1))))
           (when (fx>= nxt 2)
             (roce-flush-pending-doorbell! ctrl)
             (atomic-fxbox-fetch-add! c.roce-ip-escapes-af 1 (memory-order acquire-release)))
           (atomic-fxbox-set! c.roce-congestion-level-af nxt (memory-order release))
           (%roce-level->action nxt)))
        ((fl<= rtt-us +roce-low-rtt-us+)
         (if (fx> cur 0)
           (let ((streak (fx+ (atomic-fxbox-fetch-add! c.roce-clean-streak-af 1 (memory-order acquire-release)) 1)))
             (if (fx>= streak +roce-recovery-hysteresis+)
               (let ((nxt (fx- cur 1)))
                 (atomic-fxbox-set! c.roce-clean-streak-af 0 (memory-order release))
                 (atomic-fxbox-set! c.roce-congestion-level-af nxt (memory-order release))
                 (%roce-level->action nxt))
               (%roce-level->action cur)))
           'normal))
        (else (%roce-level->action cur))))))

(def (roce-effective-batch-cap (ctrl : tri-backend-controller)) => :fixnum
  (using (c ctrl :- tri-backend-controller)
    (let ((lvl (atomic-fxbox-ref c.roce-congestion-level-af (memory-order acquire))))
      (cond ((fx<= lvl 0) +roce-max-wr-batch+) ((fx= lvl 1) +roce-elevated-wr-batch+) (else 1)))))

;; Chained WR doorbell amortization (`1 <= wr-count <= 32`, `mmioDoorbells <= wrsPosted`).
(def (roce-post-doorbell-batch! (ctrl : tri-backend-controller) (wr-count : :fixnum)) => :symbol
  (using (c ctrl :- tri-backend-controller)
    (if (or (fx< wr-count 1) (fx> wr-count +roce-max-wr-batch+))
      'reject-invalid-batch
      (begin
        (atomic-fxbox-fetch-add! c.roce-doorbells-af 1 (memory-order acquire-release))
        (atomic-fxbox-fetch-add! c.roce-wrs-posted-af wr-count (memory-order acquire-release))
        'posted))))

;; Lock-free CAS-conserved RoCEv2 chained-WR coalescing flusher (`posted + pending == submitted`).
(def (%roce-drain-pending! (ctrl : tri-backend-controller) (drain-all? : :boolean)) => :fixnum
  (using (c ctrl :- tri-backend-controller)
    (let ((cap (roce-effective-batch-cap ctrl)))
      (let lp ((flushed 0))
        (let ((cur (atomic-fxbox-ref c.roce-pending-wrs-af (memory-order acquire))))
          (if (or (fx<= cur 0) (and (not drain-all?) (fx< cur cap)))
            flushed
            (let ((chunk (fxmin cur cap)))
              (if (fx= (atomic-fxbox-compare-and-swap!
                         c.roce-pending-wrs-af cur (fx- cur chunk) (memory-order acquire-release))
                       cur)
                (begin
                  (roce-post-doorbell-batch! ctrl chunk)
                  (when (fx>= chunk 2)
                    (atomic-fxbox-fetch-add! c.roce-coalesced-flushes-af 1 (memory-order acquire-release)))
                  (lp (fx+ flushed chunk)))
                (lp flushed)))))))))

(def (roce-flush-pending-doorbell! (ctrl : tri-backend-controller)) => :fixnum
  (%roce-drain-pending! ctrl #t))

(def (roce-enqueue-wr-coalesced!
       (ctrl : tri-backend-controller)
       (wr-count : :fixnum)
       force-flush?: (force-flush? : :boolean := #f)) => :symbol
  (using (c ctrl :- tri-backend-controller)
    (if (fx< wr-count 1)
      'reject-invalid-batch
      (begin
        (atomic-fxbox-fetch-add! c.roce-pending-wrs-af wr-count (memory-order acquire-release))
        (if (fx> (%roce-drain-pending! ctrl force-flush?) 0) 'flushed 'coalesced)))))

;; Lossless InfiniBand `IBV_WR_RDMA_WRITE_WITH_IMM` 32-bit immediate codec: `(bucket << 24) | slot`.
(def (ib-encode-write-imm (bucket-cls : :fixnum) (slot-idx : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (fxand bucket-cls 3) 24) (fxand slot-idx #xFFFFFF)))

(def (ib-decode-write-imm (imm32 : :fixnum))
  (values (fxand (fxarithmetic-shift-right imm32 24) 3) (fxand imm32 #xFFFFFF)))

;; --- 48.07 Huawei Ascend DaVinci P2P (`UnifiedBus / HIXL / UDMA`) ---

(def (ascend-die-quarantined? (ctrl : tri-backend-controller) (die-id : :fixnum)) => :boolean
  (using (c ctrl :- tri-backend-controller)
    (and (concurrent-table-ref c.ascend-quarantined-ct die-id #f) #t)))

;; Pre-flight hardware guard enforcing Plane-F isolation, 1D-contiguous MTE2, 512B Fixpipe, and die health.
(def (ascend-admit-dma-descriptor!
       (ctrl : tri-backend-controller) (die-id : :fixnum) (plane-sym : :symbol)
       (aligned-offset : :fixnum) (frame-bytes : :fixnum) (strided-2d? : :boolean := #f)) => :symbol
  (using (c ctrl :- tri-backend-controller)
    (let ((rej (lambda (sym)
                 (atomic-fxbox-fetch-add! c.ascend-rejects-af 1 (memory-order acquire-release))
                 sym)))
      (cond
        ((ascend-die-quarantined? ctrl die-id)       (rej 'reject-quarantined-die))
        ((not (eq? plane-sym 'hixl-plane-f))         (rej 'reject-ub-plane-contention))
        (strided-2d?                                 (rej 'reject-2d-strided-mte2))
        ((or (fx< aligned-offset 0) (fx<= frame-bytes 0)
             (not (fx= (fxand aligned-offset (fx- +ascend-align-bytes+ 1)) 0))
             (not (fx= (fxand frame-bytes (fx- +ascend-align-bytes+ 1)) 0)))
         (rej 'reject-sub512-fixpipe))
        (else 'admitted)))))

;; Fail-closed `ACL 507015` die quarantine firewall + optional Bucket-3 `Sigma_c` peer hot-takeover.
(def (ascend-report-die-fault!
       (ctrl : tri-backend-controller) (die-id : :fixnum)
       (acl-code : :fixnum := +ascend-acl-die-poison-code+)
       (coord-opt : :t := #f) (min-rev-epoch : :fixnum := 0)) => :list
  (using (c ctrl :- tri-backend-controller)
    (unless (ascend-die-quarantined? ctrl die-id)
      (concurrent-table-set! c.ascend-quarantined-ct die-id acl-code)
      (atomic-fxbox-fetch-add! c.ascend-quarantined-dies-af 1 (memory-order acquire-release)))
    (let ((sigma-st (if (pd-staging-handoff-coordinator? coord-opt)
                      (staging-sigma-recovery-status
                        (pd-staging-takeover-peer-sigma!
                          (:- coord-opt pd-staging-handoff-coordinator) min-rev-epoch))
                      'no-coordinator)))
      `((die-id . ,die-id) (acl-code . ,acl-code) (quarantined . #t) (sigma-status . ,sigma-st)))))

;; --- Unified Tri-Backend Adaptive P/D Handoff Dispatch ---

(def (%tri-backend-resolve-route!
       (ctrl : tri-backend-controller) (peer-did : :string) (raw-len : :fixnum)
       (iface-name : :string) (batch-wrs : :fixnum) (die-id : :fixnum)
       (plane-sym : :symbol) (aligned-offset : :fixnum) (strided-2d? : :boolean))
  (using (c ctrl :- tri-backend-controller)
    (let* ((b-cls (staging-select-bucket-class raw-len))
           (f-bytes (if (fx>= b-cls 0) (staging-bucket-frame-bytes b-cls) 0)))
      (case c.backend-kind
        ((apple-tb5)
         (if (eq? (tb5-admit-interface! ctrl iface-name) 'downgrade-ip-bypass)
           (values #t 'downgrade-ip-bypass c.qp-limit 1)
           (let-values (((rt sl) (tb5-resolve-peer-qp! ctrl peer-did)))
             (values #t rt sl 1))))
        ((linux-rocev2)
         (let ((cap (roce-effective-batch-cap ctrl))
               (lvl (atomic-fxbox-ref c.roce-congestion-level-af (memory-order acquire))))
           (cond
             ((fx>= lvl 2)      (values #t 'ip-escape-deflect c.qp-limit 1))
             ((fx< batch-wrs 1) (values #f 'reject-invalid-batch -1 0))
             ;; Doorbell commit runs POST-Law-3 so rejected capsules emit 0 phantom MMIO doorbells.
             (else              (values #t 'roce-batched 0 cap)))))
        ((ascend-hixl)
         (let ((adm (ascend-admit-dma-descriptor! ctrl die-id plane-sym aligned-offset f-bytes strided-2d?)))
           (if (eq? adm 'admitted) (values #t 'hixl-plane-f 0 1) (values #f adm -1 0))))
        (else (values #t 'local-shm 0 1))))))

(def (%tri-backend-finalize-result
       (res : pd-staging-handoff-result) (hw-route : :symbol) (pslot : :fixnum) (bcap : :fixnum)) => tri-backend-dispatch-result
  (let* ((st (pd-staging-handoff-result-status res))
         (out-st (if (and (eq? st 'ok) (memq hw-route '(ip-deflect downgrade-ip-bypass ip-escape-deflect)))
                   'ok-ip-escape st)))
    (make-tri-backend-dispatch-result out-st hw-route pslot bcap res)))

(def (%tri-backend-physical-route-args (ctrl : tri-backend-controller) (hw-route : :symbol) (pslot : :fixnum))
  (using (c ctrl :- tri-backend-controller)
    (case c.backend-kind
      ((apple-tb5)    (values pslot 0))
      ((linux-rocev2) (values (if (eq? hw-route 'ip-escape-deflect) pslot #f)
                              (atomic-fxbox-ref c.roce-congestion-level-af (memory-order acquire))))
      (else           (values #f 0)))))

;; Resolve physical route, slot override, congestion level & batch cap for authenticated batch dispatch.
(def (tri-backend-resolve-batch-route!
       (ctrl : tri-backend-controller) (peer-did : :string) (raw-len : :fixnum)
       (iface-name : :string) (batch-wrs : :fixnum) (die-id : :fixnum)
       (plane-sym : :symbol) (aligned-offset : :fixnum) (strided-2d? : :boolean))
  (let-values (((ok? hw-route pslot bcap)
                (%tri-backend-resolve-route! ctrl peer-did raw-len iface-name batch-wrs die-id plane-sym aligned-offset strided-2d?)))
    (if (not ok?)
      (values #f hw-route pslot 0 #f 0)
      (let-values (((slot-ov cong-lvl) (%tri-backend-physical-route-args ctrl hw-route pslot)))
        (values #t hw-route pslot bcap slot-ov cong-lvl)))))

(def (%tri-backend-dispatch-common!
       (ctrl : tri-backend-controller) (peer-did : :string) (raw-len : :fixnum)
       (iface-name : :string) (batch-wrs : :fixnum) (die-id : :fixnum)
       (plane-sym : :symbol) (aligned-offset : :fixnum) (strided-2d? : :boolean)
       (flops : :integer) (latency-us : :t) (achieved-gb-s : :t)
       (send-fn : :procedure)) => tri-backend-dispatch-result
  (let-values (((proceed? hw-route pslot bcap)
                (%tri-backend-resolve-route!
                  ctrl peer-did raw-len iface-name batch-wrs die-id plane-sym aligned-offset strided-2d?)))
    (if (not proceed?)
      (make-tri-backend-dispatch-result 'fail-closed-hardware hw-route pslot bcap #f)
      (let-values (((slot-ov cong-lvl) (%tri-backend-physical-route-args ctrl hw-route pslot)))
        (let* ((eff-lat (if (and (number? latency-us) (fl> (exact->inexact latency-us) 0.0))
                          (exact->inexact latency-us)
                          (roce-last-rtt-us ctrl)))
               (eff-gb  (cond
                          ((and (number? achieved-gb-s) (fl> (exact->inexact achieved-gb-s) 0.0))
                           (exact->inexact achieved-gb-s))
                          ((fx> raw-len 0)
                           (flmax 0.1 (fl/ (exact->inexact raw-len) (fl* eff-lat 1000.0))))
                          (else 4.0)))
               (res     (send-fn slot-ov cong-lvl flops eff-lat eff-gb)))
          ;; Post-Law-3 Shannon-channel-driven RoCEv2 chained-WR doorbell commit (0 phantom MMIO on reject).
          (when (and (eq? (tri-backend-controller-backend-kind ctrl) 'linux-rocev2)
                     (eq? hw-route 'roce-batched)
                     (eq? (pd-staging-handoff-result-status res) 'ok))
            (let* ((dmode   (staging-channel-decision-dispatch-mode
                              (pd-staging-handoff-result-channel-decision res)))
                   (eff-wrs (fxmin bcap (fxmax 1 batch-wrs)))
                   (force?  (or (fx> eff-wrs 1) (not (eq? dmode 'coalesce-batch)))))
              (roce-enqueue-wr-coalesced! ctrl eff-wrs force-flush?: force?)))
          (%tri-backend-finalize-result res hw-route pslot bcap))))))

(def (tri-backend-dispatch-pd-kv!
       (ctrl : tri-backend-controller) (coord : pd-staging-handoff-coordinator)
       (peer-did : :string) (actor-name : :string) (block-idx : :fixnum) (slab-u8 : :u8vector)
       (raw-floor-q16 : :fixnum) (fresh? : :boolean) (live-h-mbits : :fixnum)
       (margin-milli : :fixnum) (risk-mnats : :integer)
       iface-name: (iface-name : :string := "rdma_en0") batch-wrs: (batch-wrs : :fixnum := 1)
       die-id: (die-id : :fixnum := 0) plane-sym: (plane-sym : :symbol := 'hixl-plane-f)
       aligned-offset: (aligned-offset : :fixnum := 0) strided-2d?: (strided-2d? : :boolean := #f)
       piggyback-gossip?: (piggyback-gossip? : :boolean := #f)
       flops: (flops : :integer := 1000000) latency-us: (latency-us : :t := #f)
       achieved-gb-s: (achieved-gb-s : :t := #f)) => tri-backend-dispatch-result
  (%tri-backend-dispatch-common!
    ctrl peer-did (u8vector-length slab-u8) iface-name batch-wrs die-id plane-sym aligned-offset strided-2d?
    flops latency-us achieved-gb-s
    (lambda (slot-ov cong-lvl fl lat gb)
      (pd-staging-dispatch-kv-handoff!
        coord peer-did actor-name block-idx slab-u8 raw-floor-q16 fresh? live-h-mbits
        margin-milli risk-mnats fl lat gb piggyback-gossip? slot-ov cong-lvl))))

;; Zero-pinned-carrier SRFI-226 async tri-backend P/D KV dispatch.
(def (tri-backend-dispatch-pd-kv-async!
       (ctrl : tri-backend-controller) (coord : pd-staging-handoff-coordinator)
       (peer-did : :string) (actor-name : :string) (block-idx : :fixnum) (slab-u8 : :u8vector)
       (raw-floor-q16 : :fixnum) (fresh? : :boolean) (live-h-mbits : :fixnum)
       (margin-milli : :fixnum) (risk-mnats : :integer)
       iface-name: (iface-name : :string := "rdma_en0") batch-wrs: (batch-wrs : :fixnum := 1)
       die-id: (die-id : :fixnum := 0) plane-sym: (plane-sym : :symbol := 'hixl-plane-f)
       aligned-offset: (aligned-offset : :fixnum := 0) strided-2d?: (strided-2d? : :boolean := #f)
       piggyback-gossip?: (piggyback-gossip? : :boolean := #f)
       on-ticket-armed: (on-ticket-armed : :t := #f)
       flops: (flops : :integer := 1000000) latency-us: (latency-us : :t := #f)
       achieved-gb-s: (achieved-gb-s : :t := #f)) => tri-backend-dispatch-result
  (%tri-backend-dispatch-common!
    ctrl peer-did (u8vector-length slab-u8) iface-name batch-wrs die-id plane-sym aligned-offset strided-2d?
    flops latency-us achieved-gb-s
    (lambda (slot-ov cong-lvl fl lat gb)
      (pd-staging-dispatch-kv-handoff-async!
        coord peer-did actor-name block-idx slab-u8 raw-floor-q16 fresh? live-h-mbits
        margin-milli risk-mnats fl lat gb piggyback-gossip? on-ticket-armed slot-ov cong-lvl))))

(def (%af-get (b : AtomicFxBox)) => :fixnum (atomic-fxbox-ref b (memory-order acquire)))

(def (tri-backend-controller-snapshot (ctrl : tri-backend-controller)) => :list
  (using (c ctrl :- tri-backend-controller)
    `((backend-kind                   . ,c.backend-kind)
      (qp-limit                       . ,c.qp-limit)
      (tb5-mr-count                   . ,(%af-get c.tb5-mr-count-af))
      (tb5-bridge-zero-bound          . ,(%af-get c.tb5-bridge-zero-bound-af))
      (tb5-bridge-rejects             . ,(%af-get c.tb5-bridge-rejects-af))
      (tb5-reload-count               . ,(%af-get c.tb5-reload-count-af))
      (tb5-active-uc-qps              . ,(%af-get c.tb5-active-qps-af))
      (tb5-qp-promotions              . ,(%af-get c.tb5-promotions-af))
      (tb5-qp-deflections             . ,(%af-get c.tb5-deflections-af))
      (roce-pfc-deadlocks             . ,(%af-get c.roce-pfc-deadlocks-af))
      (roce-qp-mutexes                . ,(%af-get c.roce-qp-mutexes-af))
      (roce-doorbells                 . ,(%af-get c.roce-doorbells-af))
      (roce-wrs-posted                . ,(%af-get c.roce-wrs-posted-af))
      (roce-congestion-level          . ,(%af-get c.roce-congestion-level-af))
      (roce-ip-escapes                . ,(%af-get c.roce-ip-escapes-af))
      (roce-last-rtt-us               . ,(roce-last-rtt-us ctrl))
      (roce-pending-wrs               . ,(%af-get c.roce-pending-wrs-af))
      (roce-coalesced-flushes         . ,(%af-get c.roce-coalesced-flushes-af))
      (ascend-ub-plane-contention     . ,(%af-get c.ascend-ub-contention-af))
      (ascend-sub512-fixpipe          . ,(%af-get c.ascend-sub512-fixpipe-af))
      (ascend-strided2d-mte2          . ,(%af-get c.ascend-strided2d-mte2-af))
      (ascend-hixl-dynamic-rereg      . ,(%af-get c.ascend-hixl-rereg-af))
      (ascend-unquarantined-die-faults . ,(%af-get c.ascend-unquarantined-af))
      (ascend-quarantined-dies        . ,(%af-get c.ascend-quarantined-dies-af))
      (ascend-hardware-rejects        . ,(%af-get c.ascend-rejects-af)))))
