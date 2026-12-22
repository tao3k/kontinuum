;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(actor-protocol +staging-transport)`
;;; (`48.02`, `48.05`, `48.06`, `48.07`).
;;;
;;; Strictly in `server/actor-protocol/`:
;;;   - Composes:
;;;       * `std/contracts/blind-interconnect-port-capability` (zero-shackle fast path)
;;;       * `kernel/ring-buffer/features/staging-arena` (32 MiB 4-bucket + Ping-Pong)
;;;       * `runtime/concurrency/features/oneshot-io-ticket` (SRFI-226/230 linear tickets)
;;;   - Implements:
;;;       1. Apple TB5 10-QP hardware ceiling automatic zero-error deflection to IP escape
;;;       2. UC silent-drop idempotent retransmit over IP escape preserving `epoch_seq`
;;;       3. Law-3 Fail-Closed firewall (`risk_lcb_mnats <= 105`, FNV-1a-64) isolating Plane A
;;;       4. Bucket-3 8 MiB Ping-Pong crash-safe `SIGKILL` hot-takeover (`memcmp == 0`)
;;;       5. 120Hz VSync bounded `<= 32` CQE zero-alloc harvest quantum

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+
                 +interconnect-max-harvest-budget+
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-ip-escape+
                 +interconnect-status-ok+
                 +interconnect-status-ring-full+
                 +interconnect-status-uc-dropped+
                 +interconnect-status-qp-cap-evict+
                 +interconnect-status-integrity+
                 blind-interconnect-endpoint
                 blind-interconnect-endpoint?
                 blind-interconnect-endpoint-still-buf
                 interconnect-open-endpoint!
                 interconnect-ep-post-doorbell!
                 interconnect-ep-harvest!
                 interconnect-ep-write-slice!
                 interconnect-ep-read-slice!
                 interconnect-ep-close!)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+
                 +staging-kind-sigma-cut+
                 +staging-law3-risk-cap-mnats+
                 +staging-b3-slot0-off+
                 +staging-b3-slot1-off+
                 staging-select-bucket-class
                 staging-bucket-frame-bytes
                 staging-bucket3-pingpong-offset
                 staging-compute-payload-fnv64
                 staging-pack-capsule-header!
                 staging-unpack-capsule-header
                 staging-verify-capsule-frame
                 staging-capsule-hdr
                 staging-capsule-hdr-epoch-seq
                 staging-capsule-hdr-payload-bytes
                 staging-capsule-hdr-commit-gen
                 staging-capsule-hdr-risk-lcb-mnats
                 staging-arena-geometry
                 create-staging-arena-geometry
                 staging-arena-acquire-tx-offset!
                 staging-arena-bucket3-next-write-slot
                 staging-arena-bucket3-commit-slot!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-io-ticket-bank
                 create-oneshot-io-ticket-bank
                 oneshot-ticket-acquire!
                 oneshot-ticket-consume-status!
                 oneshot-ticket-release!
                 oneshot-ticket-harvest-batch!))

(export
  (struct-out staging-transport-endpoint)
  (struct-out staging-tx-receipt)
  (struct-out staging-sigma-recovery)
  create-staging-transport-endpoint
  close-staging-transport-endpoint!
  staging-transport-send-capsule!
  staging-transport-admit-rx-frame!
  staging-transport-publish-sigma-cut!
  staging-transport-recover-sigma-cut
  staging-transport-harvest-quantum!
  staging-transport-stats
  StagingTransportExports
  EnableStagingTransport)

;; Fixed-size power-of-two idempotent `epoch_seq` deduplication ring (0 GC).
(def +dedup-ring-cap+  1024)
(def +dedup-ring-mask+ 1023)

(defstruct staging-transport-endpoint
  ((fast-ep            : blind-interconnect-endpoint)
   (ip-escape-ep       : blind-interconnect-endpoint)
   (geometry           : staging-arena-geometry)
   (ticket-bank        : oneshot-io-ticket-bank)
   (scratch-hdr        : :u8vector)    ; pre-allocated 64B `##still-copy` header scratch
   (dedup-ring         : :u64vector)   ; `##still-copy` 1024-entry idempotent `epoch_seq` set
   (dedup-valid        : :u8vector)    ; `##still-copy` occupancy markers
   (plane-a-bytes-af   : AtomicFxBox)
   (fast-tx-af         : AtomicFxBox)
   (ip-deflect-qp-af   : AtomicFxBox)
   (ip-escape-uc-af    : AtomicFxBox)
   (law3-reject-af     : AtomicFxBox)
   (integrity-rej-af   : AtomicFxBox)
   (dedup-hit-af       : AtomicFxBox)
   (admitted-af        : AtomicFxBox)
   (sigma-commit-af    : AtomicFxBox))
  id: tao3k/kontinuum#staging-transport-endpoint
  final: #t)

(defstruct staging-tx-receipt
  ((status       : :symbol)   ; 'ok-fast | 'ok-ip-deflected | 'ok-ip-escaped | 'fail-closed-*
   (route        : :symbol)   ; 'fast-ring | 'ip-escape | 'rejected
   (bucket-class : :fixnum)
   (arena-offset : :fixnum)
   (frame-bytes  : :fixnum)
   (epoch-seq    : :integer))
  id: tao3k/kontinuum#staging-tx-receipt
  final: #t)

(defstruct staging-sigma-recovery
  ((status      : :symbol)    ; 'recovered | 'no-valid-cut
   (slot-bit    : :fixnum)
   (commit-gen  : :integer)
   (epoch-seq   : :integer)
   (payload-u8  : :t))
  id: tao3k/kontinuum#staging-sigma-recovery
  final: #t)

(def (create-staging-transport-endpoint
       (fast-prov : :fixnum := +interconnect-prov-still-loopback+)
       (path : :t := #f)
       (qp-limit : :fixnum := +interconnect-max-uc-qps+))
  => staging-transport-endpoint
  (let ((fast-ep (interconnect-open-endpoint! fast-prov path qp-limit))
        (ip-ep   (interconnect-open-endpoint! +interconnect-prov-ip-escape+ #f 65535)))
    (unless (and (blind-interconnect-endpoint? fast-ep)
                 (blind-interconnect-endpoint? ip-ep))
      (error "create-staging-transport-endpoint: blind interconnect port unregistered" fast-prov))
    (make-staging-transport-endpoint
      fast-ep
      ip-ep
      (create-staging-arena-geometry)
      (create-oneshot-io-ticket-bank 256)
      (##still-copy (make-u8vector +staging-envelope-bytes+ 0))
      (##still-copy (make-u64vector +dedup-ring-cap+ 0))
      (##still-copy (make-u8vector +dedup-ring-cap+ 0))
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (close-staging-transport-endpoint! (ep : staging-transport-endpoint)) => :void
  (using (e ep :- staging-transport-endpoint)
    (interconnect-ep-close! e.fast-ep)
    (interconnect-ep-close! e.ip-escape-ep))
  (void))

;; Write 64B header + payload directly into `target-ep` at `arena-off` (0-copy when `still-buf`).
(def (%write-capsule-into-endpoint!
       (target-ep : blind-interconnect-endpoint)
       (hdr-scratch : :u8vector)
       (arena-off : :fixnum)
       (bucket-cls : :fixnum) (kind : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (commit-gen : :integer)) => :boolean
  (let* ((fnv (staging-compute-payload-fnv64 payload-u8 0 payload-len))
         (sbuf (blind-interconnect-endpoint-still-buf target-ep)))
    (if (u8vector? sbuf)
      ;; Zero-copy direct write into `##still-copy` arena backing!
      (begin
        (when (fx> payload-len 0)
          (subu8vector-move! payload-u8 0 payload-len sbuf (fx+ arena-off +staging-envelope-bytes+)))
        ;; Header written AFTER payload (release visibility for crash safety).
        (staging-pack-capsule-header!
          sbuf arena-off bucket-cls kind peer-slot payload-len
          ucan-slot epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo fnv commit-gen))
      ;; Cross-process file-backed shared arena: write payload first, header second.
      (and (or (fx= payload-len 0)
               (fx= (interconnect-ep-write-slice! target-ep (fx+ arena-off +staging-envelope-bytes+)
                                                  payload-u8 0 payload-len)
                    0))
           (staging-pack-capsule-header!
             hdr-scratch 0 bucket-cls kind peer-slot payload-len
             ucan-slot epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo fnv commit-gen)
           (fx= (interconnect-ep-write-slice! target-ep arena-off hdr-scratch 0 +staging-envelope-bytes+)
                0)))))

(def (%send-via-ip-escape!
       (e : staging-transport-endpoint)
       (bucket-cls : :fixnum) (kind : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (reason-status : :symbol)) => staging-tx-receipt
  (using (ep e :- staging-transport-endpoint)
    (let* ((off  (staging-arena-acquire-tx-offset! ep.geometry bucket-cls))
           (flen (staging-bucket-frame-bytes bucket-cls)))
      (if (fx< off 0)
        (make-staging-tx-receipt 'fail-closed-ip-write 'rejected bucket-cls off flen epoch-seq)
        (let ((tkt (oneshot-ticket-acquire! ep.ticket-bank)))
          (if (fx< tkt 0)
            (make-staging-tx-receipt 'fail-closed-ip-write 'rejected bucket-cls off flen epoch-seq)
            (if (not (%write-capsule-into-endpoint!
                       ep.ip-escape-ep ep.scratch-hdr off bucket-cls kind peer-slot
                       ucan-slot epoch-seq risk-mnats payload-u8 payload-len
                       merkle-spine-lo merkle-dirty-lo 0))
              (begin
                (oneshot-ticket-release! ep.ticket-bank tkt)
                (make-staging-tx-receipt 'fail-closed-ip-write 'rejected bucket-cls off flen epoch-seq))
              (let ((rc (interconnect-ep-post-doorbell! ep.ip-escape-ep bucket-cls peer-slot off flen tkt)))
                (if (not (fx= rc +interconnect-status-ok+))
                  (begin
                    (oneshot-ticket-release! ep.ticket-bank tkt)
                    (make-staging-tx-receipt 'fail-closed-ip-ring 'rejected bucket-cls off flen epoch-seq))
                  (begin
                    ;; Drain IP escape completion linearly via ticket bank.
                    (oneshot-ticket-harvest-batch!
                      ep.ticket-bank
                      (lambda (lim tkts sts) (interconnect-ep-harvest! ep.ip-escape-ep lim tkts sts))
                      +interconnect-max-harvest-budget+)
                    (let ((cqe (oneshot-ticket-consume-status! ep.ticket-bank tkt)))
                      (if (fx= cqe +interconnect-status-ok+)
                        (make-staging-tx-receipt reason-status 'ip-escape bucket-cls off flen epoch-seq)
                        (begin
                          (oneshot-ticket-release! ep.ticket-bank tkt)
                          (make-staging-tx-receipt 'fail-closed-ip-cqe 'rejected bucket-cls off flen epoch-seq))))))))))))))

;; Top-level Ensemble capsule TX fusing:
;;   Law-3 pre-gate + 10-QP overflow deflection + UC silent-drop idempotent escape.
(def (staging-transport-send-capsule!
       (ep : staging-transport-endpoint)
       (kind : :fixnum) (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum)
       (merkle-spine-lo : :integer := 0) (merkle-dirty-lo : :integer := 0))
  => staging-tx-receipt
  (using (e ep :- staging-transport-endpoint)
    (let ((b-cls (staging-select-bucket-class payload-len)))
      (cond
        ((or (fx< b-cls 0) (fx> payload-len (u8vector-length payload-u8)))
         (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
         (make-staging-tx-receipt 'fail-closed-oversize 'rejected b-cls -1 0 epoch-seq))
        ((> risk-mnats +staging-law3-risk-cap-mnats+)
         (atomic-fxbox-fetch-add! e.law3-reject-af 1 (memory-order relaxed))
         (make-staging-tx-receipt 'fail-closed-law3 'rejected b-cls -1 (staging-bucket-frame-bytes b-cls) epoch-seq))
        (else
         (let* ((flen (staging-bucket-frame-bytes b-cls))
                (off  (staging-arena-acquire-tx-offset! e.geometry b-cls)))
           (if (fx< off 0)
             (begin
               (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
               (%send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                     payload-u8 payload-len merkle-spine-lo merkle-dirty-lo
                                     'ok-ip-deflected))
             (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
               (if (fx< tkt 0)
                 (begin
                   (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                   (%send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                         payload-u8 payload-len merkle-spine-lo merkle-dirty-lo
                                         'ok-ip-deflected))
                 (begin
                   (%write-capsule-into-endpoint!
                     e.fast-ep e.scratch-hdr off b-cls kind peer-slot
                     ucan-slot epoch-seq risk-mnats payload-u8 payload-len
                     merkle-spine-lo merkle-dirty-lo 0)
                   (let ((rc (interconnect-ep-post-doorbell! e.fast-ep b-cls peer-slot off flen tkt)))
                     (cond
                       ((fx= rc +interconnect-status-ok+)
                        (oneshot-ticket-harvest-batch!
                          e.ticket-bank
                          (lambda (lim tkts sts) (interconnect-ep-harvest! e.fast-ep lim tkts sts))
                          +interconnect-max-harvest-budget+)
                        (let ((cqe (oneshot-ticket-consume-status! e.ticket-bank tkt)))
                          (cond
                            ((fx= cqe +interconnect-status-ok+)
                             (atomic-fxbox-fetch-add! e.fast-tx-af 1 (memory-order relaxed))
                             (make-staging-tx-receipt 'ok-fast 'fast-ring b-cls off flen epoch-seq))
                            ;; UC silent frame drop -> idempotent instant escape preserving `epoch_seq`.
                            ((fx= cqe +interconnect-status-uc-dropped+)
                             (atomic-fxbox-fetch-add! e.ip-escape-uc-af 1 (memory-order relaxed))
                             (%send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                                   payload-u8 payload-len merkle-spine-lo merkle-dirty-lo
                                                   'ok-ip-escaped))
                            (else
                             (oneshot-ticket-release! e.ticket-bank tkt)
                             (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                             (make-staging-tx-receipt 'fail-closed-integrity 'rejected b-cls off flen epoch-seq)))))
                       ;; Apple TB5 10-QP overflow (`peer-slot >= 10`) or ring full -> zero-error IP deflection.
                       ((or (fx= rc +interconnect-status-qp-cap-evict+)
                            (fx= rc +interconnect-status-ring-full+))
                        (oneshot-ticket-release! e.ticket-bank tkt)
                        (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                        (%send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                              payload-u8 payload-len merkle-spine-lo merkle-dirty-lo
                                              'ok-ip-deflected))
                       (else
                        (oneshot-ticket-release! e.ticket-bank tkt)
                        (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                        (make-staging-tx-receipt 'fail-closed-integrity 'rejected b-cls off flen epoch-seq))))))))))))))

;; Idempotent RX ingress admission with Law-3 Fail-Closed isolation of Plane A.
(def (staging-transport-admit-rx-frame!
       (ep : staging-transport-endpoint)
       (frame-u8 : :u8vector) (base : :fixnum)) => :symbol
  (using (e ep :- staging-transport-endpoint)
    (let ((vrc (staging-verify-capsule-frame frame-u8 base +staging-law3-risk-cap-mnats+)))
      (cond
        ((eq? vrc 'law3-risk-exceeded)
         (atomic-fxbox-fetch-add! e.law3-reject-af 1 (memory-order relaxed))
         'law3-risk-exceeded)
        ((not (eq? vrc 'ok))
         (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
         vrc)
        (else
         (let* ((hdr (staging-unpack-capsule-header frame-u8 base))
                (eseq (staging-capsule-hdr-epoch-seq hdr))
                (plen (staging-capsule-hdr-payload-bytes hdr))
                (idx  (fxand (bitwise-and eseq #xFFFF) +dedup-ring-mask+)))
           (if (and (fx= (u8vector-ref e.dedup-valid idx) 1)
                    (= (u64vector-ref e.dedup-ring idx) eseq))
             (begin
               (atomic-fxbox-fetch-add! e.dedup-hit-af 1 (memory-order relaxed))
               'duplicate-deduped)
             (begin
               (u64vector-set! e.dedup-ring idx eseq)
               (u8vector-set! e.dedup-valid idx 1)
               (atomic-fxbox-fetch-add! e.plane-a-bytes-af plen (memory-order release))
               (atomic-fxbox-fetch-add! e.admitted-af 1 (memory-order release))
               'admitted))))))))

;; Bucket-3 8 MiB Ping-Pong crash-safe Sigma_c publish (write inactive slot, commit header last).
(def (staging-transport-publish-sigma-cut!
       (ep : staging-transport-endpoint)
       (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (sigma-u8 : :u8vector) (sigma-len : :fixnum)
       (merkle-spine-lo : :integer := 0) (merkle-dirty-lo : :integer := 0)) => :integer
  (using (e ep :- staging-transport-endpoint)
    (if (or (> risk-mnats +staging-law3-risk-cap-mnats+)
            (not (fx= (staging-select-bucket-class sigma-len) 3))
            (fx> sigma-len (u8vector-length sigma-u8)))
      -1
      (let* ((slot-bit (staging-arena-bucket3-next-write-slot e.geometry))
             (off      (staging-bucket3-pingpong-offset slot-bit))
             (gen      (fx+ (atomic-fxbox-ref e.sigma-commit-af (memory-order acquire)) 1)))
        (if (%write-capsule-into-endpoint!
              e.fast-ep e.scratch-hdr off 3 +staging-kind-sigma-cut+ peer-slot
              ucan-slot epoch-seq risk-mnats sigma-u8 sigma-len
              merkle-spine-lo merkle-dirty-lo gen)
          (begin
            (staging-arena-bucket3-commit-slot! e.geometry slot-bit)
            (atomic-fxbox-set! e.sigma-commit-af gen (memory-order release))
            gen)
          -1)))))

;; Crash-safe Bucket-3 Ping-Pong recovery (Process B after Process A `kill -9`):
;; inspects BOTH 8 MiB Ping-Pong slots, validates magic + FNV-1a-64 + Law-3, and
;; returns the intact payload with highest monotonic `commit-gen` (`memcmp == 0`).
(def (staging-transport-recover-sigma-cut (ep : staging-transport-endpoint))
  => staging-sigma-recovery
  (using (e ep :- staging-transport-endpoint)
    (let ((%probe-slot
            (lambda (slot-bit)
              (let* ((off  (staging-bucket3-pingpong-offset slot-bit))
                     (hbuf (make-u8vector +staging-envelope-bytes+ 0)))
                (if (not (fx= (interconnect-ep-read-slice! e.fast-ep off hbuf 0 +staging-envelope-bytes+) 0))
                  #f
                  (let ((hdr (staging-unpack-capsule-header hbuf 0)))
                    (if (not hdr)
                      #f
                      (using (h hdr :- staging-capsule-hdr)
                        (let ((plen h.payload-bytes))
                          (if (or (fx<= plen 0) (fx> plen 8388544) (<= h.commit-gen 0))
                            #f
                            (let ((frame (make-u8vector (fx+ +staging-envelope-bytes+ plen) 0)))
                              (subu8vector-move! hbuf 0 +staging-envelope-bytes+ frame 0)
                              (if (and (fx= (interconnect-ep-read-slice!
                                              e.fast-ep (fx+ off +staging-envelope-bytes+)
                                              frame +staging-envelope-bytes+ plen)
                                            0)
                                       (eq? (staging-verify-capsule-frame frame 0 +staging-law3-risk-cap-mnats+) 'ok))
                                (let ((pay (make-u8vector plen 0)))
                                  (subu8vector-move! frame +staging-envelope-bytes+
                                                     (fx+ +staging-envelope-bytes+ plen) pay 0)
                                  (make-staging-sigma-recovery 'recovered slot-bit h.commit-gen h.epoch-seq pay))
                                #f))))))))))))
      (let ((s0 (%probe-slot 0))
            (s1 (%probe-slot 1)))
        (cond
          ((and (staging-sigma-recovery? s0) (staging-sigma-recovery? s1))
           (let ((r0 (:- s0 staging-sigma-recovery))
                 (r1 (:- s1 staging-sigma-recovery)))
             (if (>= (staging-sigma-recovery-commit-gen r1) (staging-sigma-recovery-commit-gen r0))
               r1 r0)))
          ((staging-sigma-recovery? s0) (:- s0 staging-sigma-recovery))
          ((staging-sigma-recovery? s1) (:- s1 staging-sigma-recovery))
          (else (make-staging-sigma-recovery 'no-valid-cut -1 0 0 #f)))))))

;; 120Hz VSync-bounded zero-alloc harvest quantum (`<= 32` CQEs).
(def (staging-transport-harvest-quantum!
       (ep : staging-transport-endpoint)
       (budget : :fixnum := +interconnect-max-harvest-budget+)) => :fixnum
  (using (e ep :- staging-transport-endpoint)
    (oneshot-ticket-harvest-batch!
      e.ticket-bank
      (lambda (lim tkts sts) (interconnect-ep-harvest! e.fast-ep lim tkts sts))
      budget)))

(def (staging-transport-stats (ep : staging-transport-endpoint)) => :list
  (using (e ep :- staging-transport-endpoint)
    `((fast-tx . ,(atomic-fxbox-ref e.fast-tx-af (memory-order acquire)))
      (ip-deflected-qp . ,(atomic-fxbox-ref e.ip-deflect-qp-af (memory-order acquire)))
      (ip-escaped-uc . ,(atomic-fxbox-ref e.ip-escape-uc-af (memory-order acquire)))
      (law3-rejected . ,(atomic-fxbox-ref e.law3-reject-af (memory-order acquire)))
      (integrity-rejected . ,(atomic-fxbox-ref e.integrity-rej-af (memory-order acquire)))
      (deduped . ,(atomic-fxbox-ref e.dedup-hit-af (memory-order acquire)))
      (admitted . ,(atomic-fxbox-ref e.admitted-af (memory-order acquire)))
      (plane-a-bytes . ,(atomic-fxbox-ref e.plane-a-bytes-af (memory-order acquire)))
      (sigma-commits . ,(atomic-fxbox-ref e.sigma-commit-af (memory-order acquire))))))

(def StagingTransportExports
  (.o (feature := 'staging-transport)
      (max-uc-qps := +interconnect-max-uc-qps+)
      (law3-risk-cap-mnats := +staging-law3-risk-cap-mnats+)
      (create-staging-transport-endpoint := create-staging-transport-endpoint)
      (close-staging-transport-endpoint! := close-staging-transport-endpoint!)
      (staging-transport-send-capsule! := staging-transport-send-capsule!)
      (staging-transport-admit-rx-frame! := staging-transport-admit-rx-frame!)
      (staging-transport-publish-sigma-cut! := staging-transport-publish-sigma-cut!)
      (staging-transport-recover-sigma-cut := staging-transport-recover-sigma-cut)
      (staging-transport-harvest-quantum! := staging-transport-harvest-quantum!)
      (staging-transport-stats := staging-transport-stats)))

(force-object StagingTransportExports)

(def (EnableStagingTransport (inherited :~ object?))
  (let ((obj (.o (:: self inherited)
                 (staging-transport := StagingTransportExports))))
    (force-object obj)
    obj))
