;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Shackle Physical Blind Interconnect Adapter
;;; (`runtime/substrate-bridge/blind-interconnect-adapter.ss`).
;;;
;;; Symmetric sibling of `runtime/substrate-bridge/blind-gpu-device-adapter.ss`:
;;;   - Docks live zero-FFI `##still-copy` loopback (`+interconnect-prov-still-loopback+`),
;;;     cross-process file-backed shared staging arena (`+interconnect-prov-file-shm+`
;;;     routed through Tier-1 `HostBlockDeviceCap.`, enabling real dual-process
;;;     `SIGKILL` hot-takeover without violating the 13-binding GPU FFI ceiling),
;;;     and fail-closed TB5/RoCEv2/Ascend HIXL hardware slots onto Tier-1
;;;     `BlindInterconnectPortCap.` (`std/contracts/blind-interconnect-port-capability.ss`).
;;;   - Strictly ZERO `csrc/ffi` imports, ZERO protocol/routing/gossip logic,
;;;     ZERO per-frame CLOS overhead (every endpoint returns a `final: #t`
;;;     `blind-interconnect-endpoint` with direct unboxed closures).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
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
                 register-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-block-device-open
                 host-block-device-seek
                 host-block-device-read
                 host-block-device-write
                 host-block-device-close!))

(export DefaultBlindInterconnectPortCap.
        make-native-blind-interconnect-port-capability
        dock-blind-interconnect-port-capability!)

(def +adapter-ring-cap+  256)
(def +adapter-ring-mask+ 255)

(defstruct %adapter-ring-state
  ((mode        : :symbol)       ; 'still | 'file-shm
   (dev         : :t)            ; HostBlockDevice handle when mode == 'file-shm
   (path        : :t)            ; backing path string or #f
   (sq-head-af  : AtomicFxBox)
   (sq-tail-af  : AtomicFxBox)
   (sq-tickets  : :u32vector)
   (sq-offsets  : :u32vector)
   (sq-lengths  : :u32vector)
   (sq-peers    : :u32vector)
   (fault-hook  : :t))
  final: #t)

(def (%read-exact! dev (off : :fixnum) (dst : :u8vector) (dst-off : :fixnum) (nbytes : :fixnum)) => :fixnum
  (host-block-device-seek dev off 'set)
  (let ((tmp (if (and (fx= dst-off 0) (fx= nbytes (u8vector-length dst)))
               dst
               (make-u8vector nbytes 0))))
    (let lp ((done 0))
      (if (fx>= done nbytes)
        (begin
          (unless (eq? tmp dst)
            (subu8vector-move! tmp 0 nbytes dst dst-off))
          0)
        (let ((got (host-block-device-read dev tmp done nbytes)))
          (if (and (fixnum? got) (fx> got 0))
            (lp (fx+ done got))
            -1))))))

(def (%write-exact! dev (off : :fixnum) (src : :u8vector) (src-off : :fixnum) (nbytes : :fixnum)) => :fixnum
  (host-block-device-seek dev off 'set)
  (let ((tmp (if (and (fx= src-off 0) (fx= nbytes (u8vector-length src)))
               src
               (let ((v (make-u8vector nbytes 0)))
                 (subu8vector-move! src src-off (fx+ src-off nbytes) v 0)
                 v))))
    (let lp ((done 0))
      (if (fx>= done nbytes)
        0
        (let ((put (host-block-device-write dev tmp done nbytes)))
          (if (and (fixnum? put) (fx> put 0))
            (lp (fx+ done put))
            -1))))))

(def (make-native-blind-interconnect-port-capability
       (id : :symbol := 'native-pure-scheme-interconnect)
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
                   (let ((buf e.still-buf))
                     (if (u8vector? buf)
                       (begin
                         (subu8vector-move! src src-off (fx+ src-off nbytes) buf off)
                         0)
                       (using (st (:- e.handle %adapter-ring-state) :- %adapter-ring-state)
                         (%write-exact! st.dev off src src-off nbytes)))))))))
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
                   (let ((buf e.still-buf))
                     (if (u8vector? buf)
                       (begin
                         (subu8vector-move! buf off (fx+ off nbytes) dst dst-off)
                         0)
                       (using (st (:- e.handle %adapter-ring-state) :- %adapter-ring-state)
                         (%read-exact! st.dev off dst dst-off nbytes)))))))))
         (%post!
           (lambda (ep _bucket-cls peer-slot off frame-bytes ticket)
             (using (e ep :- blind-interconnect-endpoint)
               (if (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                 +interconnect-status-integrity+
                 (if (and (fx>= peer-slot e.qp-limit)
                          (not (fx= e.provider-kind +interconnect-prov-ip-escape+)))
                   +interconnect-status-qp-cap-evict+
                   (if (or (not (blind-interconnect-slice-valid? off frame-bytes e.arena-bytes))
                           ;; Ascend P2P hardware invariant (48.07): >= 512 B alignment.
                           (and (fx= e.provider-kind +interconnect-prov-ascend-p2p+)
                                (or (fx< frame-bytes 512) (not (fx= (fxand off 511) 0)))))
                     +interconnect-status-integrity+
                     (using (st (:- e.handle %adapter-ring-state) :- %adapter-ring-state)
                       (let* ((tail (atomic-fxbox-ref st.sq-tail-af (memory-order relaxed)))
                              (head (atomic-fxbox-ref st.sq-head-af (memory-order acquire))))
                         (if (fx>= (fx- tail head) +adapter-ring-cap+)
                           +interconnect-status-ring-full+
                           (let ((slot (fxand tail +adapter-ring-mask+)))
                             (u32vector-set! st.sq-tickets slot ticket)
                             (u32vector-set! st.sq-offsets slot off)
                             (u32vector-set! st.sq-lengths slot frame-bytes)
                             (u32vector-set! st.sq-peers   slot peer-slot)
                             (atomic-fxbox-set! st.sq-tail-af (fx+ tail 1) (memory-order release))
                             +interconnect-status-ok+))))))))))
         (%harvest!
           (lambda (ep budget out-tickets out-statuses)
             (using (e ep :- blind-interconnect-endpoint)
               (if (or (fx= (atomic-fxbox-ref e.closed-af (memory-order acquire)) 1)
                       (not (u32vector? out-tickets))
                       (not (u32vector? out-statuses)))
                 -1
                 (let ((lim (fxmin (fxmin budget +interconnect-max-harvest-budget+)
                                   (fxmin (u32vector-length out-tickets)
                                          (u32vector-length out-statuses)))))
                   (using (st (:- e.handle %adapter-ring-state) :- %adapter-ring-state)
                     (let ((sq-t (atomic-fxbox-ref st.sq-tail-af (memory-order acquire)))
                           (hook st.fault-hook))
                       (let lp ((sq-h (atomic-fxbox-ref st.sq-head-af (memory-order relaxed)))
                                (cnt 0))
                         (if (and (fx< sq-h sq-t) (fx< cnt lim))
                           (let* ((slot (fxand sq-h +adapter-ring-mask+))
                                  (tkt  (u32vector-ref st.sq-tickets slot))
                                  (off  (u32vector-ref st.sq-offsets slot))
                                  (flen (u32vector-ref st.sq-lengths slot))
                                  (peer (u32vector-ref st.sq-peers   slot))
                                  (rc   (if (procedure? hook)
                                          (let ((r (hook peer off flen tkt)))
                                            (if (fixnum? r) r +interconnect-status-ok+))
                                          +interconnect-status-ok+)))
                             (u32vector-set! out-tickets  cnt tkt)
                             (u32vector-set! out-statuses cnt rc)
                             (lp (fx+ sq-h 1) (fx+ cnt 1)))
                           (begin
                             (when (fx> cnt 0)
                               (atomic-fxbox-set! st.sq-head-af sq-h (memory-order release)))
                             cnt))))))))))
         (%close!
           (lambda (ep)
             (using (e ep :- blind-interconnect-endpoint)
               (when (fx= (atomic-fxbox-compare-and-swap! e.closed-af 0 1 (memory-order acquire-release)) 0)
                 (set! e.still-buf #f)
                 (using (st (:- e.handle %adapter-ring-state) :- %adapter-ring-state)
                   (when (and (eq? st.mode 'file-shm) st.dev)
                     (host-block-device-close! st.dev)))
                 (set! e.handle #f)))
             (void)))
         (%open!
           (lambda (prov-kind path qp-limit)
             (let ((qpl (if (and (fixnum? qp-limit) (fx> qp-limit 0)) qp-limit +interconnect-max-uc-qps+)))
               (cond
                 ;; Real cross-process file-backed shared 32 MiB staging arena (`HostBlockDeviceCap.`).
                 ((and (fx= prov-kind +interconnect-prov-file-shm+)
                       (string? path) (fx> (string-length path) 0))
                  ;; Attach without O_TRUNC if the shared arena file already exists (crash-safe SIGKILL recovery!).
                  (let* ((dev (host-block-device-open path (not (file-exists? path))))
                         (st  (make-%adapter-ring-state
                                'file-shm dev path
                                (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                fault-hook)))
                    (make-blind-interconnect-endpoint
                      prov-kind qpl +interconnect-arena-total-bytes+ #f st
                      %post! %harvest! %write! %read! %close!
                      (make-atomic-fxbox 0))))
                 ;; Direct zero-copy `##still-copy` 32 MiB loopback / IP-escape / software-verified backend.
                 (else
                  (let* ((buf (##still-copy (make-u8vector +interconnect-arena-total-bytes+ 0)))
                         (st  (make-%adapter-ring-state
                                'still #f #f
                                (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                (##still-copy (make-u32vector +adapter-ring-cap+ 0))
                                fault-hook)))
                    (make-blind-interconnect-endpoint
                      (if (fixnum? prov-kind) prov-kind +interconnect-prov-still-loopback+)
                      qpl +interconnect-arena-total-bytes+ buf st
                      %post! %harvest! %write! %read! %close!
                      (make-atomic-fxbox 0)))))))))
    (make-blind-interconnect-port-capability
      id %open! %close! %post! %harvest! %write! %read!)))

(def DefaultBlindInterconnectPortCap.
  (make-native-blind-interconnect-port-capability))

(def (dock-blind-interconnect-port-capability! (force? : :boolean := #f)) => :void
  (when (or force? (not (active-blind-interconnect-port-capability)))
    (register-blind-interconnect-port-capability! DefaultBlindInterconnectPortCap.))
  (void))

(dock-blind-interconnect-port-capability!)
