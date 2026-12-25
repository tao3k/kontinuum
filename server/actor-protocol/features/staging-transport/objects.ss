;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(actor-protocol +staging-transport)` (`48.02`, `48.05`-`48.07`).
;;; Composes `blind-interconnect-port-capability` + `staging-arena` + `oneshot-io-ticket`:
;;; 10-QP IP deflection, UC silent-drop idempotent escape, Law-3 Fail-Closed isolation,
;;; Bucket-3 Ping-Pong SIGKILL hot-takeover, and 120Hz VSync <=32 CQE harvest quantum.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability host-hw-cacheline-bytes)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-uc-qps+ +interconnect-max-harvest-budget+
                 +interconnect-post-defer-doorbell+
                 +interconnect-prov-still-loopback+ +interconnect-prov-ip-escape+
                 +interconnect-status-ok+ +interconnect-status-ring-full+
                 +interconnect-status-uc-dropped+ +interconnect-status-qp-cap-evict+
                 +interconnect-status-integrity+
                 blind-interconnect-endpoint blind-interconnect-endpoint?
                 blind-interconnect-endpoint-still-buf
                 interconnect-open-endpoint! interconnect-ep-post-doorbell!
                 interconnect-ep-harvest! interconnect-ep-write-slice!
                 interconnect-ep-read-slice! interconnect-ep-read-doorbell-stats
                 interconnect-ep-close!)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-envelope-bytes+ +staging-kind-sigma-cut+
                 +staging-law3-risk-cap-mnats+ +staging-b3-slot0-off+ +staging-b3-slot1-off+
                 staging-select-bucket-class staging-bucket-frame-bytes
                 staging-bucket3-pingpong-offset staging-compute-payload-fnv64
                 staging-pack-capsule-header! staging-unpack-capsule-header
                 staging-verify-capsule-frame staging-capsule-hdr
                 staging-capsule-hdr-epoch-seq staging-capsule-hdr-payload-bytes
                 staging-capsule-hdr-commit-gen staging-capsule-hdr-risk-lcb-mnats
                 staging-arena-geometry create-staging-arena-geometry
                 staging-arena-acquire-tx-offset! staging-arena-release-tx-offset!
                 staging-arena-inflight-count
                 staging-arena-bucket3-try-acquire-write! staging-arena-bucket3-release-write!
                 staging-arena-bucket3-commit-slot! staging-arena-bucket3-sync-recovered!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 +oneshot-default-bank-cap+
                 oneshot-io-ticket-bank
                 oneshot-ticket-slot
                 create-oneshot-io-ticket-bank
                 oneshot-ticket-acquire!
                 oneshot-ticket-consume-status!
                 oneshot-ticket-release!
                 oneshot-ticket-harvest-batch!
                 oneshot-ticket-inflight-count))

(export
  (struct-out staging-transport-endpoint)
  (struct-out staging-tx-receipt)
  (struct-out staging-sigma-recovery)
  create-staging-transport-endpoint
  close-staging-transport-endpoint!
  staging-transport-send-capsule! staging-transport-send-via-ip-escape!
  staging-transport-admit-rx-frame!
  staging-transport-publish-sigma-cut!
  staging-transport-recover-sigma-cut
  staging-transport-harvest-quantum!
  staging-transport-doorbell-stats
  staging-transport-stats
  staging-write-capsule-into-endpoint!
  StagingTransportExports
  EnableStagingTransport)

;; Topology-derived power-of-two dedup ring & ticket bank cap (`0` hardcoded topology constants).
(def (%ep-pow2-cap (tgt : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((c (fxmax lo (fxmin hi tgt)))) (let lp ((p lo)) (if (##fx>= p c) p (lp (##fxarithmetic-shift-left p 1))))))
(def (%ep-cl-fxbox (init : :fixnum)) => AtomicFxBox
  (let* ((clw (fxmax 8 (fxquotient (fxmax 64 (host-hw-cacheline-bytes)) 8)))
         (cell (##still-copy (make-vector clw init))) (b (##still-copy (make-atomic-fxbox init))))
    (##unchecked-structure-set! b cell 1 #f #f) (:- b AtomicFxBox)))
(def +dedup-ring-cap+     (%ep-pow2-cap (fx* 128 (##current-vm-processor-count)) 1024 4096))
(def +dedup-ring-mask+    (fx- +dedup-ring-cap+ 1))
(def +ticket-bank-cap+    +oneshot-default-bank-cap+)
(def +nm-coop-max-yields+ 65536)

(defstruct staging-transport-endpoint
  ((fast-ep            : blind-interconnect-endpoint)
   (ip-escape-ep       : blind-interconnect-endpoint)
   (fast-harvest-fn    : :procedure)   ; pre-bound 0-alloc fast-ep harvester closure
   (ip-harvest-fn      : :procedure)   ; pre-bound 0-alloc ip-ep harvester closure
   (fast-geometry      : staging-arena-geometry)
   (ip-geometry        : staging-arena-geometry)
   (ticket-bank        : oneshot-io-ticket-bank)
   (hdr-scratch-bank   : :u8vector)    ; `##still-copy` 256 x 64B ticket-indexed headers (16 KiB)
   (sigma-hdr-scratch  : :u8vector)    ; `##still-copy` 64B header guarded by b3-write-busy CAS
   (dedup-cells        : :vector)      ; 1024 x AtomicBox lock-free idempotent `epoch_seq` CAS cells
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

(def (%make-dedup-cells (cap : :fixnum)) => :vector
  (let ((v (make-vector cap #f)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! v i (make-atomic-box #f))
        (lp (fx+ i 1))))
    v))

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
      fast-ep ip-ep
      (lambda (lim tkts sts) (interconnect-ep-harvest! fast-ep lim tkts sts))
      (lambda (lim tkts sts) (interconnect-ep-harvest! ip-ep lim tkts sts))
      (create-staging-arena-geometry) (create-staging-arena-geometry)
      (create-oneshot-io-ticket-bank +ticket-bank-cap+)
      (##still-copy (make-u8vector (fx* +ticket-bank-cap+ +staging-envelope-bytes+) 0))
      (##still-copy (make-u8vector +staging-envelope-bytes+ 0))
      (%make-dedup-cells +dedup-ring-cap+)
      (%ep-cl-fxbox 0) (%ep-cl-fxbox 0) (%ep-cl-fxbox 0)
      (%ep-cl-fxbox 0) (%ep-cl-fxbox 0) (%ep-cl-fxbox 0)
      (%ep-cl-fxbox 0) (%ep-cl-fxbox 0) (%ep-cl-fxbox 0))))

(def (close-staging-transport-endpoint! (ep : staging-transport-endpoint)) => :void
  (using (e ep :- staging-transport-endpoint)
    (interconnect-ep-close! e.fast-ep)
    (interconnect-ep-close! e.ip-escape-ep))
  (void))

;; Write 64B header + payload directly into `target-ep` at `arena-off`.
;; When `payload-off == 64` (Bucket 0/1/2 contiguous headroom), packs `KWAV` at `[0..64)`
;; and performs ONE single `interconnect-ep-write-slice!` FFI call (release doorbell publishes).
(def (staging-write-capsule-into-endpoint!
       (target-ep : blind-interconnect-endpoint)
       (hdr-bank : :u8vector) (hdr-base : :fixnum)
       (arena-off : :fixnum)
       (bucket-cls : :fixnum) (kind : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum) (fnv : :integer)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (commit-gen : :integer)
       (payload-off : :fixnum := 0)) => :boolean
  (let ((sbuf (blind-interconnect-endpoint-still-buf target-ep)))
    (if (fx= payload-off +staging-envelope-bytes+)
      (let ((total (fx+ +staging-envelope-bytes+ payload-len)))
        (and (staging-pack-capsule-header!
               payload-u8 0 bucket-cls kind peer-slot payload-len
               ucan-slot epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo fnv commit-gen)
             (if (u8vector? sbuf)
               (begin (subu8vector-move! payload-u8 0 total sbuf arena-off) #t)
               (fx= (interconnect-ep-write-slice! target-ep arena-off payload-u8 0 total) 0))))
      (if (u8vector? sbuf)
        (begin
          (when (fx> payload-len 0)
            (subu8vector-move! payload-u8 payload-off (fx+ payload-off payload-len)
                               sbuf (fx+ arena-off +staging-envelope-bytes+)))
          (staging-pack-capsule-header!
            sbuf arena-off bucket-cls kind peer-slot payload-len
            ucan-slot epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo fnv commit-gen))
        (and (or (fx= payload-len 0)
                 (fx= (interconnect-ep-write-slice! target-ep (fx+ arena-off +staging-envelope-bytes+)
                                                    payload-u8 payload-off payload-len)
                      0))
             (staging-pack-capsule-header!
               hdr-bank hdr-base bucket-cls kind peer-slot payload-len
               ucan-slot epoch-seq risk-mnats merkle-spine-lo merkle-dirty-lo fnv commit-gen)
             (fx= (interconnect-ep-write-slice! target-ep arena-off hdr-bank hdr-base +staging-envelope-bytes+)
                  0))))))

(def (staging-transport-doorbell-stats (ep : staging-transport-endpoint))
  (using (e ep :- staging-transport-endpoint)
    (interconnect-ep-read-doorbell-stats e.fast-ep)))

(def (%retry-cooperative (max-yields : :fixnum) (thunk : :procedure)) => :fixnum
  (let lp ((attempt 0))
    (let ((v (:- (thunk) :fixnum)))
      (if (or (fx>= v 0) (fx>= attempt max-yields)) v (begin (thread-yield!) (lp (fx+ attempt 1)))))))

;; Cooperative N:M completion waiter (0 OS mutexes, 0 `thread-sleep!`, 0 per-call closures):
;; helps drain the shared MPMC ring and yields cleanly until our ticket is completed.
(def (%await-ticket-completion!
       (bank : oneshot-io-ticket-bank) (harvest-fn : :procedure) (tkt : :fixnum)) => :fixnum
  (let lp ((attempt 0))
    (let ((st1 (oneshot-ticket-consume-status! bank tkt)))
      (if (fx>= st1 0)
        st1
        (begin
          (oneshot-ticket-harvest-batch! bank harvest-fn +interconnect-max-harvest-budget+)
          (let ((st2 (oneshot-ticket-consume-status! bank tkt)))
            (cond
              ((fx>= st2 0) st2)
              ((fx>= attempt +nm-coop-max-yields+) -1)
              (else (thread-yield!) (lp (fx+ attempt 1))))))))))

(def (staging-transport-send-via-ip-escape!
       (e : staging-transport-endpoint)
       (bucket-cls : :fixnum) (kind : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum) (fnv : :integer)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (reason-status : :symbol) (payload-off : :fixnum := 0)) => staging-tx-receipt
  (using (ep e :- staging-transport-endpoint)
    (let* ((off  (%retry-cooperative +nm-coop-max-yields+
                   (lambda () (staging-arena-acquire-tx-offset! ep.ip-geometry bucket-cls))))
           (flen (staging-bucket-frame-bytes bucket-cls)))
      (if (fx< off 0)
        (make-staging-tx-receipt 'fail-closed-ip-write 'rejected bucket-cls off flen epoch-seq)
        (with-cleanup-fast
          (staging-arena-release-tx-offset! ep.ip-geometry bucket-cls off)
          (let ((tkt (%retry-cooperative +nm-coop-max-yields+
                       (lambda () (oneshot-ticket-acquire! ep.ticket-bank)))))
            (if (fx< tkt 0)
              (make-staging-tx-receipt 'fail-closed-ip-write 'rejected bucket-cls off flen epoch-seq)
              (let ((hdr-base (fxarithmetic-shift-left (oneshot-ticket-slot tkt) 6)))
                (if (not (staging-write-capsule-into-endpoint!
                           ep.ip-escape-ep ep.hdr-scratch-bank hdr-base off bucket-cls kind peer-slot
                           ucan-slot epoch-seq risk-mnats payload-u8 payload-len fnv
                           merkle-spine-lo merkle-dirty-lo 0 payload-off))
                  (begin (oneshot-ticket-release! ep.ticket-bank tkt)
                         (make-staging-tx-receipt 'fail-closed-ip-write 'rejected bucket-cls off flen epoch-seq))
                  (let ((rc (interconnect-ep-post-doorbell! ep.ip-escape-ep bucket-cls peer-slot off flen tkt)))
                    (if (not (fx= rc +interconnect-status-ok+))
                      (begin (oneshot-ticket-release! ep.ticket-bank tkt)
                             (make-staging-tx-receipt 'fail-closed-ip-ring 'rejected bucket-cls off flen epoch-seq))
                      (let ((cqe (%await-ticket-completion! ep.ticket-bank ep.ip-harvest-fn tkt)))
                        (if (fx= cqe +interconnect-status-ok+)
                          (make-staging-tx-receipt reason-status 'ip-escape bucket-cls off flen epoch-seq)
                          (begin (oneshot-ticket-release! ep.ticket-bank tkt)
                                 (make-staging-tx-receipt 'fail-closed-ip-cqe 'rejected bucket-cls off flen epoch-seq)))))))))))))))

;; Top-level Ensemble capsule TX fusing:
;;   Law-3 pre-gate + 10-QP overflow deflection + UC silent-drop idempotent escape +
;;   lock-free bitmap slot leasing (0 in-flight DMA aliasing under true N:M SMP).
(def (staging-transport-send-capsule!
       (ep : staging-transport-endpoint)
       (kind : :fixnum) (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum)
       (merkle-spine-lo : :integer := 0) (merkle-dirty-lo : :integer := 0)
       (payload-off : :fixnum := 0))
  => staging-tx-receipt
  (using (e ep :- staging-transport-endpoint)
    (let ((b-cls (staging-select-bucket-class payload-len)))
      (cond
        ((or (fx< b-cls 0) (fx< payload-off 0) (fx> (fx+ payload-off payload-len) (u8vector-length payload-u8)))
         (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
         (make-staging-tx-receipt 'fail-closed-oversize 'rejected b-cls -1 0 epoch-seq))
        ((> risk-mnats +staging-law3-risk-cap-mnats+)
         (atomic-fxbox-fetch-add! e.law3-reject-af 1 (memory-order relaxed))
         (make-staging-tx-receipt 'fail-closed-law3 'rejected b-cls -1 (staging-bucket-frame-bytes b-cls) epoch-seq))
        (else
         ;; Pre-compute FNV-1a-64 outside TX slot lease so all N:M cores hash in parallel.
         (let* ((fnv  (staging-compute-payload-fnv64 payload-u8 payload-off payload-len))
                (flen (staging-bucket-frame-bytes b-cls))
                (off  (staging-arena-acquire-tx-offset! e.fast-geometry b-cls)))
           (if (fx< off 0)
             (begin
               (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
               (staging-transport-send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                     payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                     'ok-ip-deflected payload-off))
             (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
               (if (fx< tkt 0)
                 (begin
                   (staging-arena-release-tx-offset! e.fast-geometry b-cls off)
                   (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                   (staging-transport-send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                         payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                         'ok-ip-deflected payload-off))
                 (let ((hdr-base (fxarithmetic-shift-left (oneshot-ticket-slot tkt) 6))
                       (deflect-status #f))
                   (let ((fast-rcpt
                           (with-cleanup-fast
                             (staging-arena-release-tx-offset! e.fast-geometry b-cls off)
                             (staging-write-capsule-into-endpoint!
                               e.fast-ep e.hdr-scratch-bank hdr-base off b-cls kind peer-slot
                               ucan-slot epoch-seq risk-mnats payload-u8 payload-len fnv
                               merkle-spine-lo merkle-dirty-lo 0 payload-off)
                             (let ((rc (interconnect-ep-post-doorbell! e.fast-ep b-cls peer-slot off flen tkt)))
                               (cond
                                 ((fx= rc +interconnect-status-ok+)
                                  (let ((cqe (%await-ticket-completion! e.ticket-bank e.fast-harvest-fn tkt)))
                                    (cond
                                      ((fx= cqe +interconnect-status-ok+)
                                       (atomic-fxbox-fetch-add! e.fast-tx-af 1 (memory-order relaxed))
                                       (make-staging-tx-receipt 'ok-fast 'fast-ring b-cls off flen epoch-seq))
                                      ;; UC silent frame drop -> idempotent instant escape preserving `epoch_seq`.
                                      ((fx= cqe +interconnect-status-uc-dropped+)
                                       (atomic-fxbox-fetch-add! e.ip-escape-uc-af 1 (memory-order relaxed))
                                       (set! deflect-status 'ok-ip-escaped)
                                       #f)
                                      (else
                                       (oneshot-ticket-release! e.ticket-bank tkt)
                                       (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                                       (make-staging-tx-receipt 'fail-closed-integrity 'rejected b-cls off flen epoch-seq)))))
                                 ;; Apple TB5 10-QP overflow (`peer-slot >= 10`) or ring full -> zero-error IP deflection.
                                 ((or (fx= rc +interconnect-status-qp-cap-evict+)
                                      (fx= rc +interconnect-status-ring-full+))
                                  (oneshot-ticket-release! e.ticket-bank tkt)
                                  (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                                  (set! deflect-status 'ok-ip-deflected)
                                  #f)
                                 (else
                                  (oneshot-ticket-release! e.ticket-bank tkt)
                                  (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                                  (make-staging-tx-receipt 'fail-closed-integrity 'rejected b-cls off flen epoch-seq)))))))
                     (if (staging-tx-receipt? fast-rcpt)
                       (:- fast-rcpt staging-tx-receipt)
                       (staging-transport-send-via-ip-escape! ep b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                             payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                             (:- deflect-status :symbol) payload-off)))))))))))))

;; Linearizable lock-free idempotent RX admission with Law-3 Fail-Closed isolation of Plane A.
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
         (let* ((hdr  (staging-unpack-capsule-header frame-u8 base))
                (eseq (staging-capsule-hdr-epoch-seq hdr))
                (plen (staging-capsule-hdr-payload-bytes hdr))
                (idx  (fxand (bitwise-and eseq #xFFFF) +dedup-ring-mask+))
                (cell (:- (vector-ref e.dedup-cells idx) AtomicBox)))
           (let cas-lp ()
             (let ((prev (atomic-box-ref cell (memory-order acquire))))
               (if (and (integer? prev) (= prev eseq))
                 (begin
                   (atomic-fxbox-fetch-add! e.dedup-hit-af 1 (memory-order relaxed))
                   'duplicate-deduped)
                 (if (eq? (atomic-box-compare-and-swap! cell prev eseq (memory-order acquire-release)) prev)
                   (begin
                     (atomic-fxbox-fetch-add! e.plane-a-bytes-af plen (memory-order release))
                     (atomic-fxbox-fetch-add! e.admitted-af 1 (memory-order release))
                     'admitted)
                   (cas-lp)))))))))))

;; Bucket-3 8 MiB Ping-Pong crash-safe Sigma_c publish (lock-free single-writer CAS guard).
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
      ;; Compute 2..8 MiB FNV-1a-64 outside Bucket-3 writer CAS so N:M cores hash in parallel!
      (let* ((fnv      (staging-compute-payload-fnv64 sigma-u8 0 sigma-len))
             (slot-bit (%retry-cooperative +nm-coop-max-yields+
                         (lambda () (staging-arena-bucket3-try-acquire-write! e.fast-geometry)))))
        (if (fx< slot-bit 0)
          -1
          (with-cleanup-fast
            (staging-arena-bucket3-release-write! e.fast-geometry)
            (let* ((off (staging-bucket3-pingpong-offset slot-bit))
                   (gen (fx+ (atomic-fxbox-ref e.sigma-commit-af (memory-order acquire)) 1)))
              (if (staging-write-capsule-into-endpoint!
                    e.fast-ep e.sigma-hdr-scratch 0 off 3 +staging-kind-sigma-cut+ peer-slot
                    ucan-slot epoch-seq risk-mnats sigma-u8 sigma-len fnv
                    merkle-spine-lo merkle-dirty-lo gen)
                (begin
                  (staging-arena-bucket3-commit-slot! e.fast-geometry slot-bit)
                  (atomic-fxbox-set! e.sigma-commit-af gen (memory-order release))
                  gen)
                -1))))))))

;; Crash-safe Bucket-3 Ping-Pong recovery (Process B after Process A `kill -9`):
;; Reads both 64B headers first, verifies highest `commit-gen` slot first directly into
;; `pay` (0 redundant 8 MiB copy; skips older slot unless newer was torn mid-write),
;; and syncs active slot + monotonic `sigma-commit-af` for lossless multi-gen failover.
(def (staging-transport-recover-sigma-cut (ep : staging-transport-endpoint))
  => staging-sigma-recovery
  (using (e ep :- staging-transport-endpoint)
    (let* ((%read-hdr
             (lambda (slot-bit)
               (let ((hbuf (make-u8vector +staging-envelope-bytes+ 0)))
                 (and (fx= (interconnect-ep-read-slice!
                             e.fast-ep (staging-bucket3-pingpong-offset slot-bit)
                             hbuf 0 +staging-envelope-bytes+) 0)
                      (let ((hdr (staging-unpack-capsule-header hbuf 0)))
                        (and hdr
                             (using (h hdr :- staging-capsule-hdr)
                               (and (fx> h.payload-bytes 0)
                                    (fx<= h.payload-bytes 8388544)
                                    (> h.commit-gen 0)
                                    (<= h.risk-lcb-mnats +staging-law3-risk-cap-mnats+)
                                    hdr))))))))
           (%verify-slot
             (lambda (slot-bit hdr)
               (and hdr
                    (using (h hdr :- staging-capsule-hdr)
                      (let* ((off  (staging-bucket3-pingpong-offset slot-bit))
                             (plen h.payload-bytes)
                             (pay  (make-u8vector plen 0)))
                        (and (fx= (interconnect-ep-read-slice!
                                    e.fast-ep (fx+ off +staging-envelope-bytes+) pay 0 plen) 0)
                             (= (staging-compute-payload-fnv64 pay 0 plen) h.fnv1a-64)
                             (make-staging-sigma-recovery
                               'recovered slot-bit h.commit-gen h.epoch-seq pay)))))))
           (h0 (%read-hdr 0))
           (h1 (%read-hdr 1))
           (g0 (if h0 (staging-capsule-hdr-commit-gen (:- h0 staging-capsule-hdr)) -1))
           (g1 (if h1 (staging-capsule-hdr-commit-gen (:- h1 staging-capsule-hdr)) -1))
           (best (if (>= g1 g0)
                   (or (%verify-slot 1 h1) (%verify-slot 0 h0))
                   (or (%verify-slot 0 h0) (%verify-slot 1 h1)))))
      (if (not (staging-sigma-recovery? best))
        (make-staging-sigma-recovery 'no-valid-cut -1 0 0 #f)
        (let* ((b    (:- best staging-sigma-recovery))
               (rgen (:- (staging-sigma-recovery-commit-gen b) :fixnum)))
          (staging-arena-bucket3-sync-recovered! e.fast-geometry (staging-sigma-recovery-slot-bit b) rgen)
          (let lp ()
            (let ((cur (atomic-fxbox-ref e.sigma-commit-af (memory-order acquire))))
              (when (and (fx< cur rgen)
                         (not (fx= (atomic-fxbox-compare-and-swap!
                                     e.sigma-commit-af cur rgen (memory-order acquire-release)) cur)))
                (lp))))
          b)))))

;; 120Hz VSync-bounded zero-alloc harvest quantum (`<= 32` CQEs).
(def (staging-transport-harvest-quantum!
       (ep : staging-transport-endpoint)
       (budget : :fixnum := +interconnect-max-harvest-budget+)) => :fixnum
  (using (e ep :- staging-transport-endpoint)
    (oneshot-ticket-harvest-batch! e.ticket-bank e.fast-harvest-fn budget)))

(def (staging-transport-stats (ep : staging-transport-endpoint)) => :list
  (using (e ep :- staging-transport-endpoint)
    (let ((inflight-slots
            (fx+ (staging-arena-inflight-count e.fast-geometry 0)
                 (staging-arena-inflight-count e.fast-geometry 1)
                 (staging-arena-inflight-count e.fast-geometry 2)
                 (staging-arena-inflight-count e.fast-geometry 3)
                 (staging-arena-inflight-count e.ip-geometry 0)
                 (staging-arena-inflight-count e.ip-geometry 1)
                 (staging-arena-inflight-count e.ip-geometry 2))))
      `((fast-tx . ,(atomic-fxbox-ref e.fast-tx-af (memory-order acquire)))
        (ip-deflected-qp . ,(atomic-fxbox-ref e.ip-deflect-qp-af (memory-order acquire)))
        (ip-escaped-uc . ,(atomic-fxbox-ref e.ip-escape-uc-af (memory-order acquire)))
        (law3-rejected . ,(atomic-fxbox-ref e.law3-reject-af (memory-order acquire)))
        (integrity-rejected . ,(atomic-fxbox-ref e.integrity-rej-af (memory-order acquire)))
        (deduped . ,(atomic-fxbox-ref e.dedup-hit-af (memory-order acquire)))
        (admitted . ,(atomic-fxbox-ref e.admitted-af (memory-order acquire)))
        (plane-a-bytes . ,(atomic-fxbox-ref e.plane-a-bytes-af (memory-order acquire)))
        (sigma-commits . ,(atomic-fxbox-ref e.sigma-commit-af (memory-order acquire)))
        (inflight-tickets . ,(oneshot-ticket-inflight-count e.ticket-bank))
        (inflight-arena-slots . ,inflight-slots)))))

(def StagingTransportExports
  (.o (feature := 'staging-transport) (max-uc-qps := +interconnect-max-uc-qps+) (law3-risk-cap-mnats := +staging-law3-risk-cap-mnats+)
      (create-staging-transport-endpoint := create-staging-transport-endpoint) (close-staging-transport-endpoint! := close-staging-transport-endpoint!)
      (staging-transport-send-capsule! := staging-transport-send-capsule!) (staging-transport-admit-rx-frame! := staging-transport-admit-rx-frame!)
      (staging-transport-publish-sigma-cut! := staging-transport-publish-sigma-cut!) (staging-transport-recover-sigma-cut := staging-transport-recover-sigma-cut)
      (staging-transport-harvest-quantum! := staging-transport-harvest-quantum!) (staging-transport-stats := staging-transport-stats)))
(force-object StagingTransportExports)
(def (EnableStagingTransport (inherited :~ object?)) (let ((obj (.o (:: self inherited) (staging-transport := StagingTransportExports)))) (force-object obj) obj))
