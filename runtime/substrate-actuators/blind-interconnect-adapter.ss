;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sole Physical Blind Interconnect Hardware FFI Adapter
;;; (`runtime/substrate-actuators/blind-interconnect-adapter.ss`).
;;;
;;; Symmetric sibling of `runtime/substrate-actuators/blind-gpu-device-adapter.ss`:
;;;   - Together with `blind-gpu-device-adapter.ss`, one of the ONLY two
;;;     production modules outside `csrc/` permitted to import `csrc/ffi-*`
;;;     (enforced mechanically by `dev/check-actuator-boundary.ss`).
;;;   - Docks the 7 blind C11 interconnect hardware primitives from
;;;     `:tao3k/kontinuum/csrc/ffi-interconnect` (`kont_interconnect_actuator.h`)
;;;     onto Tier-1 `BlindInterconnectPortCap.`:
;;;       * Real zero-syscall POSIX `mmap(MAP_SHARED)` / `shm_open` 32 MiB
;;;         cross-process shared staging arena with atomic `init_once` preserving
;;;         live Bucket-3 Ping-Pong `Sigma_c` slots across `SIGKILL`.
;;;       * Real 128B cache-line-isolated C11 Vyukov MPMC SQ/CQ ring (or
;;;         Apple TB5 `-lrdma` / Linux RoCEv2 `-libverbs` / Ascend HIXL P2P
;;;         when compiled with `-DKONTINUUM_HAVE_VERBS` / `ASCEND_P2P`).
;;;       * Zero-fork POSIX `getifaddrs()` + sysfs/dev native capability probe.
;;;   - Supports optional `fault-hook:` sidecar for deterministic UC silent-drop
;;;     chaos injection over the live C11 `mmap` arena without polluting C.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-interconnect
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-arena-total-bytes+
                 +interconnect-max-uc-qps+
                 +interconnect-max-harvest-budget+
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-file-shm+
                 +interconnect-prov-ibverbs-uc+
                 +interconnect-prov-ascend-p2p+
                 +interconnect-prov-ip-escape+
                 +interconnect-status-ok+
                 +interconnect-status-ring-full+
                 +interconnect-status-uc-dropped+
                 +interconnect-status-qp-cap-evict+
                 +interconnect-status-integrity+
                 make-blind-interconnect-endpoint
                 blind-interconnect-endpoint
                 blind-interconnect-slice-valid?
                 make-blind-interconnect-port-capability
                 active-blind-interconnect-port-capability
                 register-blind-interconnect-port-capability!
                 register-interconnect-native-probe!))

(export DefaultBlindInterconnectPortCap.
        probe-native-interconnect-caps
        make-native-blind-interconnect-port-capability
        dock-blind-interconnect-port-capability!)

(def +adapter-ring-cap+  256)
(def +adapter-ring-mask+ 255)

;; Optional chaos/fault-hook sidecar ring riding atop the real C11 mmap arena.
(defstruct %adapter-state
  ((c-handle    : :t)            ; opaque `kont_ic_handle_t*`
   (sq-head-af  : :t)            ; AtomicFxBox (only when fault-hook is active)
   (sq-tail-af  : :t)
   (sq-seqs     : :t)
   (sq-tickets  : :t)
   (sq-offsets  : :t)
   (sq-lengths  : :t)
   (sq-peers    : :t)
   (fault-hook  : :t))
  final: #t)

(def (%make-vyukov-seqs (cap : :fixnum)) => :vector
  (let ((v (make-vector cap #f)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! v i (make-atomic-fxbox i))
        (lp (fx+ i 1))))
    v))

;; Zero-fork native OS interconnect capability probe backed by `c-kont-ic-probe-caps`.
(def (probe-native-interconnect-caps)
  (let* ((buf (make-u8vector 2048 0))
         (n   (c-kont-ic-probe-caps buf)))
    (if (or (not (fixnum? n)) (fx< n 8)
            (not (fx= (u8vector-ref buf 0) 75)) ; 'K'
            (not (fx= (u8vector-ref buf 1) 73)) ; 'I'
            (not (fx= (u8vector-ref buf 2) 80)) ; 'P'
            (not (fx= (u8vector-ref buf 3) 49))) ; '1'
      #f
      (let* ((os-b    (u8vector-ref buf 4))
             (flags   (u8vector-ref buf 5))
             (csv-len (fxior (u8vector-ref buf 6)
                             (fxarithmetic-shift-left (u8vector-ref buf 7) 8)))
             (os-sym  (cond ((fx= os-b 1) 'macos)
                            ((fx= os-b 2) 'linux)
                            (else 'unknown)))
             (ifaces  (if (and (fx> csv-len 0) (fx<= (fx+ 8 csv-len) n))
                        (string-split (utf8->string (subu8vector buf 8 (fx+ 8 csv-len))) #\,)
                        '())))
        `((os-kind            . ,os-sym)
          (flags              . ,flags)
          (have-verbs?        . ,(not (fx= (fxand flags 1) 0)))
          (have-ascend-p2p?   . ,(not (fx= (fxand flags 2) 0)))
          (sysfs-infiniband?  . ,(not (fx= (fxand flags 4) 0)))
          (ascend-npu-present? . ,(not (fx= (fxand flags 8) 0)))
          (ifaces             . ,ifaces))))))

(def (make-native-blind-interconnect-port-capability
       (id : :symbol := 'native-c11-blind-interconnect)
       fault-hook: (fault-hook : :t := #f))
  (let* ((%write!
           (lambda (ep off src src-off nbytes)
             (using (e ep :- blind-interconnect-endpoint)
               (if (or (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                       (not (u8vector? src))
                       (not (blind-interconnect-slice-valid? off nbytes e.arena-bytes))
                       (not (blind-interconnect-slice-valid? src-off nbytes (u8vector-length src))))
                 -1
                 (if (fx= nbytes 0)
                   0
                   (using (st (:- e.handle %adapter-state) :- %adapter-state)
                     (c-kont-ic-write-slice st.c-handle off src src-off nbytes)))))))
         (%read!
           (lambda (ep off dst dst-off nbytes)
             (using (e ep :- blind-interconnect-endpoint)
               (if (or (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                       (not (u8vector? dst))
                       (not (blind-interconnect-slice-valid? off nbytes e.arena-bytes))
                       (not (blind-interconnect-slice-valid? dst-off nbytes (u8vector-length dst))))
                 -1
                 (if (fx= nbytes 0)
                   0
                   (using (st (:- e.handle %adapter-state) :- %adapter-state)
                     (c-kont-ic-read-slice st.c-handle off dst dst-off nbytes)))))))
         (%post!
           (lambda (ep bucket-cls peer-slot off frame-bytes ticket)
             (using (e ep :- blind-interconnect-endpoint)
               (if (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                 +interconnect-status-integrity+
                 (using (st (:- e.handle %adapter-state) :- %adapter-state)
                   (if (not (procedure? st.fault-hook))
                     ;; Production zero-shackle fast path: direct C11 128B-aligned Vyukov MPMC / verbs.
                     (c-kont-ic-post-tx st.c-handle bucket-cls peer-slot off frame-bytes ticket)
                     ;; Chaos/fault-hook sidecar path over the live C11 mmap arena.
                     (if (and (fx>= peer-slot e.qp-limit)
                              (not (fx= e.provider-kind +interconnect-prov-ip-escape+)))
                       +interconnect-status-qp-cap-evict+
                       (if (or (not (blind-interconnect-slice-valid? off frame-bytes e.arena-bytes))
                               (and (fx= e.provider-kind +interconnect-prov-ascend-p2p+)
                                    (or (fx< frame-bytes 512) (not (fx= (fxand off 511) 0)))))
                         +interconnect-status-integrity+
                         (let ((tail-af (:- st.sq-tail-af AtomicFxBox))
                               (seqs    (:- st.sq-seqs :vector))
                               (tkts    (:- st.sq-tickets :u32vector))
                               (offs    (:- st.sq-offsets :u32vector))
                               (lens    (:- st.sq-lengths :u32vector))
                               (peers   (:- st.sq-peers :u32vector)))
                           (let lp ((tries 0))
                             (let* ((pos  (atomic-fxbox-ref tail-af (memory-order relaxed)))
                                    (slot (fxand pos +adapter-ring-mask+))
                                    (sbox (:- (vector-ref seqs slot) AtomicFxBox))
                                    (seq  (atomic-fxbox-ref sbox (memory-order acquire)))
                                    (diff (fx- seq pos)))
                               (cond
                                 ((fx= diff 0)
                                  (if (fx= (atomic-fxbox-compare-and-swap! tail-af pos (fx+ pos 1)
                                             (memory-order acquire-release))
                                           pos)
                                    (begin
                                      (u32vector-set! tkts  slot ticket)
                                      (u32vector-set! offs  slot off)
                                      (u32vector-set! lens  slot frame-bytes)
                                      (u32vector-set! peers slot peer-slot)
                                      (atomic-fxbox-set! sbox (fx+ pos 1) (memory-order release))
                                      +interconnect-status-ok+)
                                    (lp (fx+ tries 1))))
                                 ((fx< diff 0) +interconnect-status-ring-full+)
                                 ((fx>= tries 256) +interconnect-status-integrity+)
                                 (else (lp (fx+ tries 1)))))))))))))))
         (%harvest!
           (lambda (ep budget out-tickets out-statuses)
             (using (e ep :- blind-interconnect-endpoint)
               (if (or (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                       (not (u32vector? out-tickets))
                       (not (u32vector? out-statuses)))
                 -1
                 (using (st (:- e.handle %adapter-state) :- %adapter-state)
                   (if (not (procedure? st.fault-hook))
                     ;; Production zero-shackle fast path: direct C11 bounded <=32 harvest.
                     (c-kont-ic-harvest-cq st.c-handle budget out-tickets out-statuses)
                     (let ((lim     (fxmin (fxmin budget +interconnect-max-harvest-budget+)
                                           (fxmin (u32vector-length out-tickets)
                                                  (u32vector-length out-statuses))))
                           (head-af (:- st.sq-head-af AtomicFxBox))
                           (seqs    (:- st.sq-seqs :vector))
                           (tkts    (:- st.sq-tickets :u32vector))
                           (offs    (:- st.sq-offsets :u32vector))
                           (lens    (:- st.sq-lengths :u32vector))
                           (peers   (:- st.sq-peers :u32vector))
                           (hook    st.fault-hook))
                       (let lp ((cnt 0))
                         (if (fx>= cnt lim)
                           cnt
                           (let* ((pos  (atomic-fxbox-ref head-af (memory-order relaxed)))
                                  (slot (fxand pos +adapter-ring-mask+))
                                  (sbox (:- (vector-ref seqs slot) AtomicFxBox))
                                  (seq  (atomic-fxbox-ref sbox (memory-order acquire)))
                                  (diff (fx- seq (fx+ pos 1))))
                             (cond
                               ((fx= diff 0)
                                (if (fx= (atomic-fxbox-compare-and-swap! head-af pos (fx+ pos 1)
                                           (memory-order acquire-release))
                                         pos)
                                  (let* ((tkt  (u32vector-ref tkts  slot))
                                         (off  (u32vector-ref offs  slot))
                                         (flen (u32vector-ref lens  slot))
                                         (peer (u32vector-ref peers slot)))
                                    (atomic-fxbox-set! sbox (fx+ pos +adapter-ring-cap+) (memory-order release))
                                    (let* ((r  (hook peer off flen tkt))
                                           (rc (if (fixnum? r) r +interconnect-status-ok+)))
                                      (u32vector-set! out-tickets  cnt tkt)
                                      (u32vector-set! out-statuses cnt rc)
                                      (lp (fx+ cnt 1))))
                                  (lp cnt)))
                               ((fx< diff 0) cnt)
                               (else (lp cnt)))))))))))))
         (%close!
           (lambda (ep)
             (using (e ep :- blind-interconnect-endpoint)
               (when (fx= (atomic-fxbox-compare-and-swap! e.closed-af 0 1 (memory-order acquire-release)) 0)
                 (set! e.still-buf #f)
                 (using (st (:- e.handle %adapter-state) :- %adapter-state)
                   (when st.c-handle
                     (c-kont-ic-close st.c-handle)))
                 (set! e.handle #f)))
             (void)))
         (%open!
           (lambda (prov-kind path qp-limit)
             (let* ((eff-prov (if (fixnum? prov-kind) prov-kind +interconnect-prov-still-loopback+))
                    (qpl      (if (and (fixnum? qp-limit) (fx> qp-limit 0)) qp-limit +interconnect-max-uc-qps+))
                    (c-path   (if (and (string? path) (fx> (string-length path) 0)) path ""))
                    (ch       (c-kont-ic-open eff-prov c-path qpl)))
               (if (not ch)
                 #f
                 (let* ((eff-hook  (if (fx= eff-prov +interconnect-prov-ip-escape+) #f fault-hook))
                        (closed-af (make-atomic-fxbox 0)))
                   (if (procedure? eff-hook)
                     (let ((st (make-%adapter-state
                                 ch
                                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                 (%make-vyukov-seqs +adapter-ring-cap+)
                                 (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                 (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                 (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                 (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                 eff-hook)))
                       (make-blind-interconnect-endpoint
                         eff-prov qpl +interconnect-arena-total-bytes+ #f st
                         %post! %harvest! %write! %read! %close!
                         closed-af))
                     ;; Production zero-shackle fast path: captures `ch` & `closed-af` directly
                     ;; with ZERO `using`, ZERO `%adapter-state` indirection, ZERO heap allocation.
                     (let ((st (make-%adapter-state ch #f #f #f #f #f #f #f #f))
                           (fast-post!
                             (lambda (_ep bucket-cls peer-slot off frame-bytes ticket)
                               (if (##fx= (atomic-fxbox-ref closed-af (memory-order acquire)) 1)
                                 +interconnect-status-integrity+
                                 (c-kont-ic-post-tx ch bucket-cls peer-slot off frame-bytes ticket))))
                           (fast-harvest!
                             (lambda (_ep budget out-tickets out-statuses)
                               (if (##fx= (atomic-fxbox-ref closed-af (memory-order acquire)) 1)
                                 -1
                                 (c-kont-ic-harvest-cq ch budget out-tickets out-statuses))))
                           (fast-write!
                             (lambda (_ep off src src-off nbytes)
                               (if (##fx= (atomic-fxbox-ref closed-af (memory-order acquire)) 1)
                                 -1
                                 (c-kont-ic-write-slice ch off src src-off nbytes))))
                           (fast-read!
                             (lambda (_ep off dst dst-off nbytes)
                               (if (##fx= (atomic-fxbox-ref closed-af (memory-order acquire)) 1)
                                 -1
                                 (c-kont-ic-read-slice ch off dst dst-off nbytes)))))
                       (make-blind-interconnect-endpoint
                         eff-prov qpl +interconnect-arena-total-bytes+ #f st
                         fast-post! fast-harvest! fast-write! fast-read! %close!
                         closed-af)))))))))
    (make-blind-interconnect-port-capability
      id %open! %close! %post! %harvest! %write! %read!)))

(def DefaultBlindInterconnectPortCap.
  (make-native-blind-interconnect-port-capability))

(def (dock-blind-interconnect-port-capability! (force? : :boolean := #f)) => :void
  (when (or force? (not (active-blind-interconnect-port-capability)))
    (register-blind-interconnect-port-capability! DefaultBlindInterconnectPortCap.))
  (register-interconnect-native-probe! probe-native-interconnect-caps)
  (void))

(dock-blind-interconnect-port-capability!)
